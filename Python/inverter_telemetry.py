import socket
import struct
import threading
import time
from datetime import datetime
import numpy as np
import matplotlib.pyplot as plt
from matplotlib.widgets import Slider, Button

# =============================================================================
# KONFIGURACJA SIECI I PAKIETOW
# =============================================================================
LISTEN_IP = "0.0.0.0"
UDP_PORT = 5001
ZYNQ_IP = "192.168.1.10"

SAMPLES_PER_PACKET = 90
BYTES_PER_SAMPLE = 16
PACKET_SIZE = SAMPLES_PER_PACKET * BYTES_PER_SAMPLE

FS_HZ = 50000.0
WINDOW_SAMPLES = 2500   # 50 ms na wykresie (2.5 okresu 50 Hz)
BUF_SAMPLES    = 4000   # 80 ms bufora wewnetrznego (zapas dla triggera)
RMS_SAMPLES    = 2000   # 2 pelne okresy 50 Hz (40 ms)
REC_SAMPLES    = int(FS_HZ)  # 50 000 probek = dokladnie 1.0 s

# Skale staloprzecinkowe
INV_SCALE_Q10 = 1.0 / 1024.0
INV_SCALE_Q28 = 1.0 / (536870912.0 / 2.0)
INV_SCALE_Q21 = 1.0 / 2097152.0
INV_SCALE_Q8  = 1.0 / 256.0
INV_2PI       = 1.0 / (2.0 * np.pi)

SAMPLE_DTYPE = np.dtype([
    ('v_grid',       '<i2'),
    ('i_meas',       '<i2'),
    ('phase',        '<i4'),
    ('omega',        '<i4'),
    ('vdc_filtered', '<i2'),
    ('v_dc',         '<i2'),
])

# =============================================================================
# SZYBKIE BUFORY NUMPY
# =============================================================================
buf_v_grid = np.zeros(BUF_SAMPLES, dtype=np.float32)
buf_i_meas = np.zeros(BUF_SAMPLES, dtype=np.float32)
buf_phase  = np.zeros(BUF_SAMPLES, dtype=np.float32)
buf_freq   = np.zeros(BUF_SAMPLES, dtype=np.float32)
buf_vdc_f  = np.zeros(BUF_SAMPLES, dtype=np.float32)
buf_vdc    = np.zeros(BUF_SAMPLES, dtype=np.float32)

# Bufory robocze do kopiowania pod lockiem
vg_work  = np.zeros(BUF_SAMPLES, dtype=np.float32)
im_work  = np.zeros(BUF_SAMPLES, dtype=np.float32)
ph_work  = np.zeros(BUF_SAMPLES, dtype=np.float32)
fr_work  = np.zeros(BUF_SAMPLES, dtype=np.float32)
vdf_work = np.zeros(BUF_SAMPLES, dtype=np.float32)
vd_work  = np.zeros(BUF_SAMPLES, dtype=np.float32)

# Bufory do zapisu 1-sekundowego okna CSV
rec_v_grid = np.zeros(REC_SAMPLES, dtype=np.float32)
rec_phase  = np.zeros(REC_SAMPLES, dtype=np.float32)
rec_omega  = np.zeros(REC_SAMPLES, dtype=np.float32)

data_lock = threading.Lock()
running = True
paused = False
trigger_enabled = True
pkt_count = 0

rec_active = False
rec_idx = 0
rec_ui_reset = False

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 * 1024 * 1024)
sock.bind((LISTEN_IP, UDP_PORT))
sock.settimeout(0.2)


def save_csv_async(vg, ph, om):
    global rec_ui_reset
    fname = f"pll_capture_{datetime.now().strftime('%Y%m%d_%H%M%S')}.csv"
    t_s = np.arange(REC_SAMPLES, dtype=np.float64) / FS_HZ
    data_out = np.column_stack((t_s, vg, ph, om))
    try:
        np.savetxt(
            fname,
            data_out,
            delimiter=",",
            header="t_s,v_grid,phase,omega",
            comments="",
            fmt="%.6f"
        )
        print(f"[CSV] Zapisano {REC_SAMPLES} probek do pliku: {fname}")
    except Exception as e:
        print(f"[CSV] Blad zapisu: {e}")
    finally:
        rec_ui_reset = True


def udp_receiver_thread():
    global pkt_count, running, rec_active, rec_idx
    n = SAMPLES_PER_PACKET

    while running:
        try:
            data, _ = sock.recvfrom(2048)

            if len(data) != PACKET_SIZE or paused:
                continue

            raw = np.frombuffer(data, dtype=SAMPLE_DTYPE)

            v_grid_val = raw['v_grid'].astype(np.float32) * INV_SCALE_Q8
            i_meas_val = raw['i_meas'].astype(np.float32) * INV_SCALE_Q10
            phase_val  = raw['phase'].astype(np.float32) * INV_SCALE_Q28
            omega_val  = raw['omega'].astype(np.float32) * INV_SCALE_Q21
            freq_val   = omega_val * INV_2PI
            vdc_f_val  = raw['vdc_filtered'].astype(np.float32) * INV_SCALE_Q8
            vdc_val    = raw['v_dc'].astype(np.float32) * INV_SCALE_Q8

            with data_lock:
                buf_v_grid[:-n] = buf_v_grid[n:]; buf_v_grid[-n:] = v_grid_val
                buf_i_meas[:-n] = buf_i_meas[n:]; buf_i_meas[-n:] = i_meas_val
                buf_phase[:-n]  = buf_phase[n:];  buf_phase[-n:]  = phase_val
                buf_freq[:-n]   = buf_freq[n:];   buf_freq[-n:]   = freq_val
                buf_vdc_f[:-n]  = buf_vdc_f[n:];  buf_vdc_f[-n:]  = vdc_f_val
                buf_vdc[:-n]    = buf_vdc[n:];    buf_vdc[-n:]    = vdc_val
                pkt_count += 1

                if rec_active:
                    rem = REC_SAMPLES - rec_idx
                    take = min(n, rem)
                    rec_v_grid[rec_idx:rec_idx + take] = v_grid_val[:take]
                    rec_phase[rec_idx:rec_idx + take]  = phase_val[:take]
                    rec_omega[rec_idx:rec_idx + take]  = omega_val[:take]
                    rec_idx += take

                    if rec_idx >= REC_SAMPLES:
                        rec_active = False
                        threading.Thread(
                            target=save_csv_async,
                            args=(rec_v_grid.copy(), rec_phase.copy(), rec_omega.copy()),
                            daemon=True
                        ).start()

        except socket.timeout:
            continue

        except Exception as e:
            if running:
                print(f"[UDP] Blad odbioru: {e}")


rx_thread = threading.Thread(target=udp_receiver_thread, daemon=True)
rx_thread.start()

# =============================================================================
# KONFIGURACJA WYKRESOW (Z BLITTINGIEM)
# =============================================================================
t_ms = np.arange(WINDOW_SAMPLES, dtype=np.float32) * (1000.0 / FS_HZ)

fig, axs = plt.subplots(4, 1, figsize=(12, 8), sharex=True)

plt.subplots_adjust(
    left=0.07,
    right=0.92,
    top=0.93,
    bottom=0.16,
    hspace=0.28
)

fig.canvas.manager.set_window_title(
    "Arty Z7 Grid-Tie Inverter - Live UDP Scope"
)

# 1. Napiecie sieci i prad
ax_vi = axs[0]
ax_i = ax_vi.twinx()

line_vgrid, = ax_vi.plot(
    t_ms, np.zeros(WINDOW_SAMPLES),
    color='tab:blue', lw=1.3, label='v_grid [V]', animated=True
)
line_imeas, = ax_i.plot(
    t_ms, np.zeros(WINDOW_SAMPLES),
    color='tab:red', lw=1.3, label='i_meas [A]', animated=True
)

ax_vi.axhline(0, color='gray', lw=0.7, ls='--', alpha=0.5)
ax_vi.set_ylabel("v_grid [V]", color='tab:blue')
ax_i.set_ylabel("i_meas [A]", color='tab:red')
ax_vi.set_ylim(-15, 15)
ax_i.set_ylim(-8, 8)
ax_vi.grid(True, alpha=0.4)

# 2. Szyna DC
ax_vdc = axs[1]

line_vdc, = ax_vdc.plot(
    t_ms, np.zeros(WINDOW_SAMPLES),
    color='lightgray', lw=1.0, label='v_dc raw [V]', animated=True
)
line_vdc_f, = ax_vdc.plot(
    t_ms, np.zeros(WINDOW_SAMPLES),
    color='tab:green', lw=1.5, label='vdc_filtered [V]', animated=True
)

ax_vdc.set_ylabel("UDC [V]")
ax_vdc.set_ylim(0, 90)
ax_vdc.legend(loc="upper right", fontsize=8)
ax_vdc.grid(True, alpha=0.4)

# 3. Faza PLL
ax_ph = axs[2]

line_phase, = ax_ph.plot(
    t_ms, np.zeros(WINDOW_SAMPLES),
    color='tab:purple', lw=1.3, label='phase [rad]', animated=True
)

ax_ph.set_ylabel("Phase [rad]")
ax_ph.set_ylim(-0.5, 7.0)
ax_ph.grid(True, alpha=0.4)

# 4. Czestotliwosc PLL
ax_fr = axs[3]

line_freq, = ax_fr.plot(
    t_ms, np.zeros(WINDOW_SAMPLES),
    color='tab:orange', lw=1.5, label='f_grid [Hz]', animated=True
)

ax_fr.axhline(50.0, color='gray', lw=0.7, ls='--', alpha=0.5)
ax_fr.set_ylabel("Freq [Hz]")
ax_fr.set_xlabel("Czas w oknie [ms]")
ax_fr.set_ylim(45.0, 55.0)
ax_fr.grid(True, alpha=0.4)

# Pasek statusu
ax_status = fig.add_axes([0.07, 0.945, 0.86, 0.04])
ax_status.axis('off')
status_text = ax_status.text(
    0.0, 0.2,
    "Oczekiwanie na pakiety UDP na porcie 5001...",
    fontsize=9.5, fontweight='bold', animated=True
)

# =============================================================================
# MECHANIZM BLITTINGU
# =============================================================================
backgrounds = {}
blit_axes = [ax_vi, ax_vdc, ax_ph, ax_fr, ax_status]


def capture_backgrounds(event=None):
    for ax in blit_axes:
        backgrounds[ax] = fig.canvas.copy_from_bbox(ax.bbox)


fig.canvas.mpl_connect('draw_event', capture_backgrounds)

# =============================================================================
# KONTROLKI
# =============================================================================
ax_slider = plt.axes([0.10, 0.05, 0.34, 0.03])

slider_iref = Slider(
    ax_slider,
    'i_ref [A]: ',
    0.0, 6.0,
    valinit=2.0,
    valstep=0.1
)


def send_iref_to_zynq(val):
    payload = struct.pack('<f', float(val))
    try:
        sock.sendto(payload, (ZYNQ_IP, UDP_PORT))
    except Exception as e:
        print(f"[UDP TX] Blad wysylania i_ref: {e}")


slider_iref.on_changed(send_iref_to_zynq)

# Trigger ON/OFF
ax_btn_trig = plt.axes([0.46, 0.045, 0.11, 0.04])
btn_trig = Button(ax_btn_trig, 'Trigger: ON')


def toggle_trigger(event):
    global trigger_enabled
    trigger_enabled = not trigger_enabled
    btn_trig.label.set_text('Trigger: ON' if trigger_enabled else 'Trigger: OFF')
    fig.canvas.draw_idle()


btn_trig.on_clicked(toggle_trigger)

# Pauza
ax_btn_pause = plt.axes([0.58, 0.045, 0.11, 0.04])
btn_pause = Button(ax_btn_pause, 'Pauza / Start')


def toggle_pause(event):
    global paused
    paused = not paused


btn_pause.on_clicked(toggle_pause)

# Autoskalowanie
ax_btn_scale = plt.axes([0.70, 0.045, 0.11, 0.04])
btn_scale = Button(ax_btn_scale, 'Auto-skala Y')


def autoscale_y(event):
    for ax in [ax_vi, ax_i, ax_vdc, ax_ph, ax_fr]:
        ax.relim()
        ax.autoscale_view(scalex=False, scaley=True)
    fig.canvas.draw()


btn_scale.on_clicked(autoscale_y)

# Zapis 1s CSV
ax_btn_csv = plt.axes([0.82, 0.045, 0.12, 0.04])
btn_csv = Button(ax_btn_csv, 'Zapisz 1s CSV')


def start_csv_capture(event):
    global rec_active, rec_idx
    if rec_active:
        return
    with data_lock:
        rec_idx = 0
        rec_active = True
    btn_csv.label.set_text('Nagrywanie...')
    fig.canvas.draw_idle()


btn_csv.on_clicked(start_csv_capture)

# =============================================================================
# GLOWNA PETLA ODSWIEZANIA WYKRESOW (BLITTING + TRIGGER)
# =============================================================================
frame_idx = 0
last_t = time.perf_counter()
last_pkts = 0
pkt_rate = 0.0

timer = fig.canvas.new_timer(interval=10)


def update_plot():
    global frame_idx, last_t, last_pkts, pkt_rate, rec_ui_reset

    if rec_ui_reset:
        rec_ui_reset = False
        btn_csv.label.set_text('Zapisz 1s CSV')
        fig.canvas.draw_idle()

    if not backgrounds:
        fig.canvas.draw()
        return

    with data_lock:
        np.copyto(vg_work, buf_v_grid)
        np.copyto(im_work, buf_i_meas)
        np.copyto(ph_work, buf_phase)
        np.copyto(fr_work, buf_freq)
        np.copyto(vdf_work, buf_vdc_f)
        np.copyto(vd_work, buf_vdc)
        pkts = pkt_count

    # Wyznaczanie punktu wyzwalania (zbocze narastajace v_grid przez 0 V)
    start_idx = BUF_SAMPLES - WINDOW_SAMPLES
    if trigger_enabled:
        search_area = vg_work[:BUF_SAMPLES - WINDOW_SAMPLES]
        crossings = np.flatnonzero((search_area[:-1] < 0.0) & (search_area[1:] >= 0.0))
        if crossings.size > 0:
            start_idx = int(crossings[-1])

    end_idx = start_idx + WINDOW_SAMPLES

    vg_view  = vg_work[start_idx:end_idx]
    im_view  = im_work[start_idx:end_idx]
    ph_view  = ph_work[start_idx:end_idx]
    fr_view  = fr_work[start_idx:end_idx]
    vdf_view = vdf_work[start_idx:end_idx]
    vd_view  = vd_work[start_idx:end_idx]

    line_vgrid.set_ydata(vg_view)
    line_imeas.set_ydata(im_view)
    line_vdc.set_ydata(vd_view)
    line_vdc_f.set_ydata(vdf_view)
    line_phase.set_ydata(ph_view)
    line_freq.set_ydata(fr_view)

    fig.canvas.restore_region(backgrounds[ax_vi])
    ax_vi.draw_artist(line_vgrid)
    ax_i.draw_artist(line_imeas)
    fig.canvas.blit(ax_vi.bbox)

    fig.canvas.restore_region(backgrounds[ax_vdc])
    ax_vdc.draw_artist(line_vdc)
    ax_vdc.draw_artist(line_vdc_f)
    fig.canvas.blit(ax_vdc.bbox)

    fig.canvas.restore_region(backgrounds[ax_ph])
    ax_ph.draw_artist(line_phase)
    fig.canvas.blit(ax_ph.bbox)

    fig.canvas.restore_region(backgrounds[ax_fr])
    ax_fr.draw_artist(line_freq)
    fig.canvas.blit(ax_fr.bbox)

    frame_idx += 1
    if pkts > 0 and frame_idx % 5 == 0:
        now = time.perf_counter()
        dt = now - last_t
        if dt >= 0.5:
            pkt_rate = (pkts - last_pkts) / dt
            last_t = now
            last_pkts = pkts

        vgrid_rms = np.sqrt(np.mean(np.square(vg_work[-RMS_SAMPLES:])))
        vgrid_pk  = np.max(np.abs(vg_work[-RMS_SAMPLES:]))
        imeas_rms = np.sqrt(np.mean(np.square(im_work[-RMS_SAMPLES:])))

        status_text.set_text(
            f"Pkt: {pkts} ({pkt_rate:.0f}/s)  |  "
            f"Vdc: {vdf_work[-1]:.2f} V  |  "
            f"Vgrid: {vgrid_rms:.2f} Vrms ({vgrid_pk:.2f} Vpk)  |  "
            f"Imeas: {imeas_rms:.2f} Arms  |  "
            f"f_PLL: {fr_work[-1]:.2f} Hz  "
            f"{'[PAUZA]' if paused else ''}"
        )
        fig.canvas.restore_region(backgrounds[ax_status])
        ax_status.draw_artist(status_text)
        fig.canvas.blit(ax_status.bbox)


timer.add_callback(update_plot)
timer.start()

# =============================================================================
# START
# =============================================================================
try:
    plt.show()
finally:
    running = False
    sock.close()