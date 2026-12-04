/*
 * ZYNQ PS - lwIP UDP Server + AXI DMA + SOGI Coeff & Inverter Control
 */

#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <math.h>
#include "xparameters.h"
#include "netif/xadapter.h"
#include "platform.h"
// #include "platform_config.h"
#include "lwipopts.h"
#include "xil_printf.h"
#include "sleep.h"
#include "lwip/priv/tcp_priv.h"
#include "lwip/init.h"
#include "lwip/inet.h"
#include "lwip/udp.h"
#include "xil_cache.h"
#include "xil_io.h"
#include "xstatus.h"
#include "xaxidma.h"
#include "xscugic.h"
#include "xinterrupt_wrap.h"
#include "xemacps.h"

#if LWIP_DHCP==1
#include "lwip/dhcp.h"
extern volatile int dhcp_timoutcntr;
#endif

extern volatile int TcpFastTmrFlag;
extern volatile int TcpSlowTmrFlag;

#define DEFAULT_IP_ADDRESS  "192.168.1.10"
#define DEFAULT_IP_MASK     "255.255.255.0"
#define DEFAULT_GW_ADDRESS  "192.168.1.1"

#define PC_IP_ADDRESS       "192.168.1.100"
#define PC_UDP_PORT         5001

#define PLATFORM_EMAC_BASEADDR XPAR_XEMACPS_0_BASEADDR

struct netif server_netif;
struct udp_pcb *udp_data_pcb;
ip_addr_t pc_ipaddr;

/* =========================================================================
 * MAPA REJESTROW BRAM (zgodna z bram_controller.vhd i register_handler.vhd)
 * addr = bram_addr(7 downto 2) -> offset bajtowy = addr * 4
 * ========================================================================= */
#define BRAM_BASE_ADDR          0x40000000U

/* Rejestry zapisu (PS -> PL): addr 0..8 (LAST_COEFF_ADDRESS_INDEX = 8) */
#define BRAM_COEFF_B0_ALPHA     (BRAM_BASE_ADDR + 0x00U) /* addr 0 */
#define BRAM_COEFF_B1_ALPHA     (BRAM_BASE_ADDR + 0x04U) /* addr 1 */
#define BRAM_COEFF_B2_ALPHA     (BRAM_BASE_ADDR + 0x08U) /* addr 2 */
#define BRAM_COEFF_B0_BETA      (BRAM_BASE_ADDR + 0x0CU) /* addr 3 */
#define BRAM_COEFF_B1_BETA      (BRAM_BASE_ADDR + 0x10U) /* addr 4 */
#define BRAM_COEFF_B2_BETA      (BRAM_BASE_ADDR + 0x14U) /* addr 5 */
#define BRAM_COEFF_A1           (BRAM_BASE_ADDR + 0x18U) /* addr 6 */
#define BRAM_COEFF_A2           (BRAM_BASE_ADDR + 0x1CU) /* addr 7 */
#define BRAM_COEFF_IREF_NORM    (BRAM_BASE_ADDR + 0x20U) /* addr 8: [31:16] i_ref (Q10), [15:0] norm (Q8) */

/* Rejestry odczytu (PL -> PS): addr 9..11 */
#define OMEGA_OFFSET            0x24U                    /* addr 9:  processor_data_register(0) */
#define VOLTAGE_DIAG_OFFSET     0x28U                    /* addr 10: [31:16] vdc_filtered, [15:0] v_grid */
#define CURRENT_DIAG_OFFSET     0x2CU                    /* addr 11: [31:16] i_meas,       [15:0] i_cap  */

#define BRAM_OMEGA_ADDR         (BRAM_BASE_ADDR + OMEGA_OFFSET)
#define BRAM_VOLTAGE_DIAG_ADDR  (BRAM_BASE_ADDR + VOLTAGE_DIAG_OFFSET)
#define BRAM_CURRENT_DIAG_ADDR  (BRAM_BASE_ADDR + CURRENT_DIAG_OFFSET)

/* Konfiguracja AXI DMA i bufora 90 probek x 128 bit (1440 bajtow) */
#define DMA_DEVICE_ID           XPAR_XAXIDMA_0_BASEADDR
#define DMA_RX_INTR_ID          XPAR_FABRIC_AXI_DMA_0_INTR

#define SAMPLES_PER_PACKET      90U
#define WORDS_PER_SAMPLE        4U
#define BYTES_PER_WORD          4U
#define RX_BUFFER_SIZE          (SAMPLES_PER_PACKET * WORDS_PER_SAMPLE * BYTES_PER_WORD)

static XAxiDma AxiDma;
extern XScuGic Intc;

static uint8_t RxBuffer[RX_BUFFER_SIZE] __attribute__((aligned(64)));

/* Struktura pojedynczej probki 128-bit zgodna z nowym fifo_loader.vhd:
 * data <= v_dc & vdc_filtered & omega & phase & i_meas & v_grid;
 */
typedef struct __attribute__((packed)) {
    int16_t v_grid;        /* bity [15:0]   (Q10) */
    int16_t i_meas;        /* bity [31:16]  (Q10) */
    int32_t phase;         /* bity [63:32]  (Q29) */
    int32_t omega;         /* bity [95:64]  (Q21) */
    int16_t vdc_filtered;  /* bity [111:96] (Q8)  */
    int16_t v_dc;          /* bity [127:112](Q8)  */
} fifo_sample_t;

static volatile int dma_rx_done = 0;
static volatile int dma_rx_error = 0;

int packet_counter = 0;

#define TS_SOGI         (1.0f / 50000.0f)
#define SCALE_Q28       (268435456.0f) /* 2^28 */
#define SCALE_Q21       (2097152.0f)   /* 2^21 */
#define SCALE_Q10       (1024.0f)      /* 2^10 */
#define SCALE_Q8        (256.0f)       /* 2^8  */
#define MATH_PI_F       (3.14159265358979f)

/* Domyslny prad zadany (w Amperach) - mozna zmieniac w locie przez UDP z PC */
static volatile float target_i_ref_A = 2.0f;

/* Obliczenie wspolczynnikow SOGI oraz zatrzasniecie ich w PL zapisem pod addr 8 (0x20) */
static void update_sogi_and_control_regs(float omega_rad_s, float i_ref_amp, int16_t norm_q8)
{
    float K_val = 1.0f / sqrtf(2.0f);

    if (omega_rad_s < 100.0f || omega_rad_s > 600.0f) {
        omega_rad_s = 2.0f * MATH_PI_F * 50.0f;
    }

    float x     = 2.0f * K_val * omega_rad_s * TS_SOGI;
    float y     = (omega_rad_s * TS_SOGI) * (omega_rad_s * TS_SOGI);
    float D     = 4.0f + x + y;
    float inv_D = 1.0f / D;
    float ky    = K_val * y;

    float v_b0_alpha =  x * inv_D;
    float v_b2_alpha = -x * inv_D;
    float v_b0_beta  =  ky * inv_D;
    float v_b1_beta  =  2.0f * ky * inv_D;
    float v_b2_beta  =  ky * inv_D;
    float v_a1       =  (8.0f - 2.0f * y) * inv_D;
    float v_a2       = -(4.0f - x + y) * inv_D;

    /* Zabezpieczenie zakresu pradu zadanego (np. 0.0 .. 6.0 A) */
    if (i_ref_amp < 0.0f) i_ref_amp = 0.0f;
    if (i_ref_amp > 6.0f) i_ref_amp = 6.0f;

    int16_t i_ref_q10 = (int16_t)(i_ref_amp * SCALE_Q10);
    uint32_t reg8_iref_norm = ((uint32_t)((uint16_t)i_ref_q10) << 16) | ((uint32_t)((uint16_t)norm_q8));

    /* Zapis rejestrow 0..7 */
    Xil_Out32(BRAM_COEFF_B0_ALPHA,  (uint32_t)((int32_t)(v_b0_alpha * SCALE_Q28)));
    Xil_Out32(BRAM_COEFF_B1_ALPHA,  0U);
    Xil_Out32(BRAM_COEFF_B2_ALPHA,  (uint32_t)((int32_t)(v_b2_alpha * SCALE_Q28)));
    Xil_Out32(BRAM_COEFF_B0_BETA,   (uint32_t)((int32_t)(v_b0_beta  * SCALE_Q28)));
    Xil_Out32(BRAM_COEFF_B1_BETA,   (uint32_t)((int32_t)(v_b1_beta  * SCALE_Q28)));
    Xil_Out32(BRAM_COEFF_B2_BETA,   (uint32_t)((int32_t)(v_b2_beta  * SCALE_Q28)));
    Xil_Out32(BRAM_COEFF_A1,        (uint32_t)((int32_t)(v_a1       * SCALE_Q28)));
    Xil_Out32(BRAM_COEFF_A2,        (uint32_t)((int32_t)(v_a2       * SCALE_Q28)));

    /* Zapis pod addr 8 (0x20) MUSI byc ostatni - wyzwala latch_en w shadow_buffer! */
    Xil_Out32(BRAM_COEFF_IREF_NORM, reg8_iref_norm);
}

/* Opcjonalny odbior nowego pradu zadanego i_ref (4-bajtowy float w Amperach) z PC po UDP */
static void udp_cmd_recv_cb(void *arg, struct udp_pcb *pcb, struct pbuf *p,
                            const ip_addr_t *addr, u16_t port)
{
    (void)arg; (void)pcb; (void)addr; (void)port;
    if (p != NULL) {
        if (p->len >= sizeof(float)) {
            float new_iref = 0.0f;
            memcpy(&new_iref, p->payload, sizeof(float));
            if (new_iref >= 0.0f && new_iref <= 6.0f) {
                target_i_ref_A = new_iref;
            }
        }
        pbuf_free(p);
    }
}

static void dma_rx_isr(void *CallbackRef)
{
    XAxiDma *AxiDmaInst = (XAxiDma *)CallbackRef;
    uint32_t IrqStatus;

    IrqStatus = XAxiDma_IntrGetIrq(AxiDmaInst, XAXIDMA_DEVICE_TO_DMA);
    XAxiDma_IntrAckIrq(AxiDmaInst, IrqStatus, XAXIDMA_DEVICE_TO_DMA);

    if (!(IrqStatus & XAXIDMA_IRQ_ALL_MASK)) return;

    if (IrqStatus & XAXIDMA_IRQ_ERROR_MASK) {
        dma_rx_error = 1;
        return;
    }

    if (IrqStatus & XAXIDMA_IRQ_IOC_MASK) {
        dma_rx_done = 1;
    }
}

static int setup_dma_interrupts(void)
{
    XAxiDma_Config *cfg = XAxiDma_LookupConfig(DMA_DEVICE_ID);
    if (!cfg) return XST_FAILURE;

    if (XAxiDma_CfgInitialize(&AxiDma, cfg) != XST_SUCCESS) return XST_FAILURE;

    XAxiDma_IntrDisable(&AxiDma, XAXIDMA_IRQ_ALL_MASK, XAXIDMA_DEVICE_TO_DMA);

    int Status = XSetupInterruptSystem(&AxiDma,
                                       (Xil_InterruptHandler)dma_rx_isr,
                                       DMA_RX_INTR_ID,
                                       cfg->IntrParent,
                                       XINTERRUPT_DEFAULT_PRIORITY);
    if (Status != XST_SUCCESS) return XST_FAILURE;

    XAxiDma_IntrEnable(&AxiDma, (XAXIDMA_IRQ_IOC_MASK | XAXIDMA_IRQ_ERROR_MASK), XAXIDMA_DEVICE_TO_DMA);

    return XST_SUCCESS;
}

static void setup_udp_pc_connection(void)
{
    udp_data_pcb = udp_new();
    if (!udp_data_pcb) {
        xil_printf("[UDP] Blad tworzenia PCB!\r\n");
        return;
    }

    /* Nasluch na porcie 5001 na ewentualne komendy zmiany i_ref z PC */
    udp_bind(udp_data_pcb, IP_ADDR_ANY, PC_UDP_PORT);
    udp_recv(udp_data_pcb, udp_cmd_recv_cb, NULL);

    inet_aton(PC_IP_ADDRESS, &pc_ipaddr);

    if (udp_connect(udp_data_pcb, &pc_ipaddr, PC_UDP_PORT) == ERR_OK) {
        xil_printf("[UDP] Skonfigurowano wysylke na %s:%d\r\n", PC_IP_ADDRESS, PC_UDP_PORT);
    }
}

void platform_enable_interrupts(void);

static void assign_default_ip(ip_addr_t *ip, ip_addr_t *mask, ip_addr_t *gw) {
    inet_aton(DEFAULT_IP_ADDRESS, ip);
    inet_aton(DEFAULT_IP_MASK, mask);
    inet_aton(DEFAULT_GW_ADDRESS, gw);
}

int main(void)
{
    struct netif *netif = &server_netif;
    unsigned char mac_ethernet_address[] = { 0x00, 0x0a, 0x35, 0x00, 0x01, 0x02 };

    init_platform();

    xil_printf("\r\n\r\n----- lwIP UDP Server + Grid-Tie Inverter Control -----\r\n");

    if (setup_dma_interrupts() != XST_SUCCESS) {
        xil_printf("[!] Blad konfiguracji DMA/Przerwan.\r\n");
        return -1;
    }

    XEmacPs MacInst;
    XEmacPs_Config *MacCfg = XEmacPs_LookupConfig(XPAR_XEMACPS_0_BASEADDR);
    XEmacPs_CfgInitialize(&MacInst, MacCfg, MacCfg->BaseAddress);
    u32 PhyAddr = 1;
    u16 PhyRegData = 0;
    XEmacPs_PhyRead(&MacInst, PhyAddr, 17, &PhyRegData);

    lwip_init();
    if (!xemac_add(netif, NULL, NULL, NULL, mac_ethernet_address, PLATFORM_EMAC_BASEADDR)) return -1;
    netif_set_default(netif);

#ifndef SDT
    platform_enable_interrupts();
#endif

    netif_set_up(netif);
    assign_default_ip(&(netif->ip_addr), &(netif->netmask), &(netif->gw));

    setup_udp_pc_connection();

    xil_printf("Inicjalizacja wspolczynnikow SOGI (50 Hz) i rejestrow sterowania...\r\n");
    /* 10667 odpowiada (2000 / 48.0 V) * 2^8 = 10666.67 w Q8 */
    update_sogi_and_control_regs(2.0f * MATH_PI_F * 50.0f, target_i_ref_A, 10667);

    Xil_DCacheInvalidateRange((UINTPTR)RxBuffer, RX_BUFFER_SIZE);
    XAxiDma_SimpleTransfer(&AxiDma, (UINTPTR)RxBuffer, RX_BUFFER_SIZE, XAXIDMA_DEVICE_TO_DMA);

    while (1) {
        if (TcpFastTmrFlag) { tcp_fasttmr(); TcpFastTmrFlag = 0; }
        if (TcpSlowTmrFlag) { tcp_slowtmr(); TcpSlowTmrFlag = 0; }
        xemacif_input(netif);

        if (dma_rx_error) {
            dma_rx_error = 0;
            XAxiDma_Reset(&AxiDma);
            while (!XAxiDma_ResetIsDone(&AxiDma));
            setup_dma_interrupts();

            Xil_DCacheInvalidateRange((UINTPTR)RxBuffer, RX_BUFFER_SIZE);
            XAxiDma_SimpleTransfer(&AxiDma, (UINTPTR)RxBuffer, RX_BUFFER_SIZE, XAXIDMA_DEVICE_TO_DMA);
        }

        if (dma_rx_done) {
            dma_rx_done = 0;

            Xil_DCacheInvalidateRange((UINTPTR)RxBuffer, RX_BUFFER_SIZE);

            packet_counter++;

            /* 1. Odczyt omega z BRAM (addr 9 -> offset 0x24) */
            int32_t raw_omega = (int32_t)Xil_In32(BRAM_OMEGA_ADDR);
            float current_omega = ((float)raw_omega) / SCALE_Q21;

            /* 2. Odczyt vdc_filtered z BRAM (addr 10 -> offset 0x28, bity [31:16])
             *    i przeliczenie norm_q8 dokladnie wg wzoru dla MAX_COUNT = 2000:
             */
            uint32_t raw_v_diag  = Xil_In32(BRAM_VOLTAGE_DIAG_ADDR);
            int16_t raw_vdc_filt = (int16_t)(raw_v_diag >> 16);

            float norm_factor;
            if (raw_vdc_filt < 256) {
                norm_factor = 512000.0f / 256.0f;
            } else {
                norm_factor = 512000.0f / (float)raw_vdc_filt;
            }

            // Tymczasowa kompensacja do testu:
            // Zacznij od 0.25f (sprawdza przesuniecie o 2 bity).
            // Jesli w zamknietej petli nadal natychmiast dobija do nasycenia, sprawdz -0.25f (odwraca znak SPWM).
            const float TEST_GAIN = 1.0f;

            int32_t norm_temp = (int32_t)(SCALE_Q8 * norm_factor * TEST_GAIN);
            if (norm_temp > 32767) {
                norm_temp = 32767;
            } else if (norm_temp < -32768) {
                norm_temp = -32768;
            }
            int16_t norm_q8 = (int16_t)norm_temp;

            /* 3. Aktualizacja wspolczynnikow SOGI (0x00..0x1C) + zatrzasniecie przez 0x20 */
            update_sogi_and_control_regs(current_omega, target_i_ref_A, norm_q8);

            /* 4. Wysylka pakietu 1440 B (90 probek x 16 B) po UDP do PC */
            struct pbuf *p = pbuf_alloc(PBUF_TRANSPORT, RX_BUFFER_SIZE, PBUF_RAM);
            if (p != NULL) {
                memcpy(p->payload, RxBuffer, RX_BUFFER_SIZE);
                udp_send(udp_data_pcb, p);
                pbuf_free(p);
            }

            /* 5. Uzbrojenie kolejnego transferu AXI DMA */
            Xil_DCacheInvalidateRange((UINTPTR)RxBuffer, RX_BUFFER_SIZE);
            XAxiDma_SimpleTransfer(&AxiDma, (UINTPTR)RxBuffer, RX_BUFFER_SIZE, XAXIDMA_DEVICE_TO_DMA);
        }
    }

    cleanup_platform();
    return 0;
}