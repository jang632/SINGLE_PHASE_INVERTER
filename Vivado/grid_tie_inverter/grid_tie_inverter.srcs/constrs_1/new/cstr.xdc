create_clock -period 20.000 -name bram_clk -waveform {0.000 10.000} [get_ports bram_clk]
create_clock -period 10.000 -name clk -waveform {0.000 5.000} [get_ports clk]

## 2. Przelaczniki suwakowe (Switches: SW0, SW1)
set_property -dict { PACKAGE_PIN M20    IOSTANDARD LVCMOS33 } [get_ports { btn_run_inverter_0 }]; # Sch=SW0
set_property -dict { PACKAGE_PIN M19    IOSTANDARD LVCMOS33 } [get_ports { btn_GRID_ON_0 }];      # Sch=SW1

## 3. Przycisk chwilowy (Button: BTN0)
set_property -dict { PACKAGE_PIN D19    IOSTANDARD LVCMOS33 } [get_ports { btn_hard_fault_rst_0 }]; # Sch=BTN0

## 4. Diody diagnostyczne LED (LD0..LD3 + czerwona dioda RGB LD4_R dla dc_uv)
set_property -dict { PACKAGE_PIN R14    IOSTANDARD LVCMOS33 } [get_ports { inverter_enabled_0 }];       # Sch=LED0
set_property -dict { PACKAGE_PIN P14    IOSTANDARD LVCMOS33 } [get_ports { grid_switch_on_enabled_0 }]; # Sch=LED1
set_property -dict { PACKAGE_PIN N16    IOSTANDARD LVCMOS33 } [get_ports { grid_soft_fault_diode_0 }];  # Sch=LED2
set_property -dict { PACKAGE_PIN M14    IOSTANDARD LVCMOS33 } [get_ports { grid_hard_fault_diode_0 }];  # Sch=LED3
set_property -dict { PACKAGE_PIN N15    IOSTANDARD LVCMOS33 } [get_ports { dc_uv_0 }];                  # Sch=LED4_R (Czerwona RGB)

set_property -dict { PACKAGE_PIN W14   IOSTANDARD LVCMOS33 } [get_ports { miso_0 }]; #IO_L8P_T1_34 Sch=JB1_P (Pin 1)
set_property -dict { PACKAGE_PIN Y14   IOSTANDARD LVCMOS33 } [get_ports { sclk_0 }]; #IO_L8N_T1_34 Sch=JB1_N (Pin 2)
set_property -dict { PACKAGE_PIN T11   IOSTANDARD LVCMOS33 } [get_ports { ss_n_0[0] }]; #IO_L1P_T0_34 Sch=JB2_P (Pin 3)
set_property -dict { PACKAGE_PIN T10   IOSTANDARD LVCMOS33 } [get_ports { mosi_0 }]; #IO_L1N_T0_34 Sch=JB2_N (Pin 4)

### 6. Przekazniki (Relays) -> Pmod Header JA (Dolny rzad: Piny 7-9)
#set_property -dict { PACKAGE_PIN U18    IOSTANDARD LVCMOS33 } [get_ports { relay_dc_0 }];   # Sch=JA3_P (Pin 7)
#set_property -dict { PACKAGE_PIN U19    IOSTANDARD LVCMOS33 } [get_ports { relay_dcpc_0 }]; # Sch=JA3_N (Pin 8)
#set_property -dict { PACKAGE_PIN W18    IOSTANDARD LVCMOS33 } [get_ports { relay_grid_0 }]; # Sch=JA4_P (Pin 9)

set_property -dict { PACKAGE_PIN Y18   IOSTANDARD LVCMOS33 } [get_ports { pwm_a_high_0 }]; #IO_L17P_T2_34 Sch=JA1_P (Pin 1)
set_property -dict { PACKAGE_PIN Y19   IOSTANDARD LVCMOS33 } [get_ports { pwm_a_low_0 }]; #IO_L17N_T2_34 Sch=JA1_N (Pin 2)
set_property -dict { PACKAGE_PIN Y16   IOSTANDARD LVCMOS33 } [get_ports { pwm_b_high_0 }]; #IO_L7P_T1_34 Sch=JA2_P (Pin 3)
set_property -dict { PACKAGE_PIN Y17   IOSTANDARD LVCMOS33 } [get_ports { pwm_b_low_0 }]; #IO_L7N_T1_34 Sch=JA2_N (Pin 4)
set_property -dict { PACKAGE_PIN U18   IOSTANDARD LVCMOS33 } [get_ports { relay_dc_0 }]; #IO_L12P_T1_MRCC_34 Sch=JA3_P (Pin 7)
set_property -dict { PACKAGE_PIN W18   IOSTANDARD LVCMOS33 } [get_ports { relay_dcpc_0 }]; #IO_L22P_T3_34 Sch=JA4_P (Pin 9)
set_property -dict { PACKAGE_PIN W19   IOSTANDARD LVCMOS33 } [get_ports { relay_grid_0 }]; #IO_L22N_T3_34 Sch=JA4_N (Pin 10)
