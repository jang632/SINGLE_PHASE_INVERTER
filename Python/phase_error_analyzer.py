import sys
import numpy as np
import matplotlib.pyplot as plt
from scipy.signal import butter, sosfiltfilt, hilbert

# Konfiguracja
CSV_FILE = sys.argv[1] if len(sys.argv) > 1 else "pll_capture_20261203_190922.csv"
TRIM_MS = 300.0       # odrzucenie brzegow okna (efekt brzegowy filtra i Hilberta)
ZOOM_PERIODS = 80    # liczba okresow na 1. wykresie (wpisz None, aby pokazac cale okno)


def analyze(csv_path):
    data = np.loadtxt(csv_path, delimiter=",", skiprows=1)
    t = data[:, 0]
    v_grid = data[:, 1]
    phase_pll = data[:, 2]
    omega = data[:, 3]

    fs = 1.0 / np.mean(np.diff(t))
    freq_pll = omega / (2.0 * np.pi)

    # Automatyczne wykrycie czestotliwosci podstawowej v_grid
    v_ac = v_grid - np.mean(v_grid)
    freqs = np.fft.rfftfreq(len(v_ac), d=1.0 / fs)
    f0 = freqs[np.argmax(np.abs(np.fft.rfft(v_ac)))]

    print(f"phase_pll min/max: {np.min(phase_pll):.4f} / {np.max(phase_pll):.4f} (oczekiwane: 0.0 / 6.2832)")
    print(f"f_vgrid (FFT):     {f0:.2f} Hz  |  f_PLL (omega): {np.mean(freq_pll):.2f} Hz")

    # 1. Stabilny numerycznie filtr pasmowy (SOS) dopasowany do f0
    low = max(1.0, 0.7 * f0)
    high = min(0.45 * fs, 1.3 * f0)
    sos = butter(2, [low, high], btype="band", fs=fs, output="sos")
    v_fund = sosfiltfilt(sos, v_ac)

    # 2. Faza referencyjna i obwiednia amplitudy z transformaty Hilberta
    analytic = hilbert(v_fund)
    phase_ref = np.mod(np.angle(analytic) + np.pi / 2.0, 2.0 * np.pi)
    amp_env = np.abs(analytic)

    # 3. Blad fazy zawiniety do [-pi, pi]
    err_rad = np.angle(np.exp(1j * (phase_pll - phase_ref)))
    err_deg = np.degrees(err_rad)

    # 4. Odrzucenie brzegow
    trim = int((TRIM_MS / 1000.0) * fs)
    t_c = t[trim:-trim]
    vg_c = v_grid[trim:-trim]
    ph_c = phase_pll[trim:-trim]
    fr_c = freq_pll[trim:-trim]
    amp_c = amp_env[trim:-trim]
    err_deg_c = err_deg[trim:-trim]
    err_rad_c = err_rad[trim:-trim]

    # 5. Statystyki dla calego przycietego okna
    n_periods_total = (t_c[-1] - t_c[0]) * f0
    mean_deg = np.mean(err_deg_c)
    std_deg = np.std(err_deg_c)
    rms_deg = np.sqrt(np.mean(err_deg_c ** 2))
    max_deg = np.max(np.abs(err_deg_c))
    mean_freq = np.mean(fr_c)

    # Dokladna liczba probek dla calkowitej liczby okresow (do DC offsetu i RMS)
    n_int_periods = max(1, int(np.floor(n_periods_total)))
    n_int_samples = min(len(vg_c), int(round((n_int_periods / f0) * fs)))
    vg_int = vg_c[:n_int_samples]

    vgrid_amp_mean = np.mean(amp_c)
    vgrid_amp_std = np.std(amp_c)
    vgrid_rms = np.sqrt(np.mean(vg_int ** 2))
    vgrid_dc = np.mean(vg_int)

    print(f"=== Analiza pliku: {csv_path} ===")
    print(f"Probkowanie:        {fs:.1f} Hz | Okno: {(t_c[-1] - t_c[0])*1000:.1f} ms (~{n_periods_total:.1f} okresow)")
    print(f"v_grid amplituda:   {vgrid_amp_mean:.3f} Vpk (std: {vgrid_amp_std:.3f} V)")
    print(f"v_grid RMS:         {vgrid_rms:.3f} Vrms")
    print(f"v_grid DC offset:   {vgrid_dc:+.4f} V (z {n_int_periods} pelnych okresow)")
    print(f"Srednia f_PLL:      {mean_freq:.4f} Hz (std: {np.std(fr_c):.4f} Hz)")
    print(f"Blad sredni (DC):   {mean_deg:+.4f} deg ({np.mean(err_rad_c):+.5f} rad)")
    print(f"Odch. std (jitter): {std_deg:.4f} deg")
    print(f"Blad RMS:           {rms_deg:.4f} deg")
    print(f"Blad max |e|:       {max_deg:.4f} deg")

    # 6. Wykresy
    fig, axs = plt.subplots(3, 1, figsize=(12, 8.5))
    fig.suptitle(f"Analiza bledu fazy PLL - {csv_path}", fontsize=12, fontweight="bold")

    # Wykres 1: v_grid [V] oraz phase_PLL [rad] z Ethernetu
    if ZOOM_PERIODS is None:
        n_zoom = len(t_c)
        title_zoom = f"v_grid ({vgrid_amp_mean:.2f} Vpk / {vgrid_rms:.2f} Vrms, DC: {vgrid_dc:+.2f} V) i faza z Ethernetu (~{n_periods_total:.0f} okresow)"
    else:
        n_zoom = min(len(t_c), int((ZOOM_PERIODS / max(f0, 1.0)) * fs))
        title_zoom = f"v_grid ({vgrid_amp_mean:.2f} Vpk / {vgrid_rms:.2f} Vrms, DC: {vgrid_dc:+.2f} V) i faza z Ethernetu ({ZOOM_PERIODS} okresow)"

    ax0_v = axs[0]
    ax0_p = ax0_v.twinx()

    l1, = ax0_v.plot(t_c[:n_zoom] * 1000, vg_c[:n_zoom], color="tab:blue", lw=1.3, label="v_grid [V]")
    l2, = ax0_p.plot(t_c[:n_zoom] * 1000, ph_c[:n_zoom], color="tab:purple", lw=1.2, alpha=0.85, label="phase_PLL [rad] (ETH)")

    ax0_v.axhline(0, color="gray", lw=0.7, ls="--", alpha=0.5)
    ax0_v.set_ylabel("v_grid [V]", color="tab:blue")
    ax0_p.set_ylabel("phase_PLL [rad]", color="tab:purple")
    ax0_p.set_ylim(-0.3, 6.6)
    ax0_v.set_xlabel("Czas [ms]")
    ax0_v.set_title(title_zoom)
    ax0_v.legend(handles=[l1, l2], loc="upper right")
    ax0_v.grid(True, alpha=0.4)

    # Wykres 2: Blad fazy w czasie (cale okno)
    axs[1].plot(t_c * 1000, err_deg_c, color="tab:red", lw=0.9)
    axs[1].axhline(mean_deg, color="black", ls="--", lw=1.0, label=f"Srednia: {mean_deg:+.3f} deg")
    axs[1].set_ylabel("Blad fazy [deg]")
    axs[1].set_xlabel("Czas [ms]")
    axs[1].set_title(f"Blad fazy (RMS = {rms_deg:.3f} deg, Max = {max_deg:.3f} deg)")
    axs[1].legend(loc="upper right")
    axs[1].grid(True, alpha=0.4)

    # Wykres 3: Czestotliwosc z omegi (cale okno)
    axs[2].plot(t_c * 1000, fr_c, color="tab:orange", lw=1.0)
    axs[2].axhline(mean_freq, color="black", ls="--", lw=1.0, label=f"Srednia: {mean_freq:.3f} Hz")
    axs[2].set_ylabel("f_PLL [Hz]")
    axs[2].set_xlabel("Czas [ms]")
    axs[2].set_title("Czestotliwosc estymowana przez PLL (omega / 2pi)")
    axs[2].legend(loc="upper right")
    axs[2].grid(True, alpha=0.4)

    plt.tight_layout()
    plt.show()


if __name__ == "__main__":
    analyze(CSV_FILE)