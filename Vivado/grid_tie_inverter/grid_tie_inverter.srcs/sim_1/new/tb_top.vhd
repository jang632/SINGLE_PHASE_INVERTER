-- ============================================================================
-- tb_top_realistic.vhd
-- Testbench falownika jednofazowego z filtrem LCL i synchronizacja z siecia.
--
-- Scenariusz:
--   * 0..520 ms   : Normalny start, zmiany obciazenia (1.5A -> 3.5A -> 5.0A -> 2.0A)
--                   i bezpieczne wygaszanie (SOFT_SHUTDOWN).
--   * 520..1100 ms: Ponowny start oraz testy reakcji na zaklocenia sieci
--                   (49.7 Hz, skok fazy +8 deg, slaba siec, zapad UV, nadnapiecie OV)
--                   wraz z kasowaniem zatrzasku bledow (btn_hard_fault_rst).
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use std.env.finish;

entity tb_top is
end entity tb_top;

architecture Behavioral of tb_top is

  -- Zegary DUT
  constant CLK_10M_PERIOD  : time := 100 ns;
  constant CLK_100M_PERIOD : time := 10 ns;
  constant CLK_200M_PERIOD : time := 5 ns;
  constant CLK_BRAM_PERIOD : time := 20 ns;

  -- Obiekt analogowy: integracja 1 us, probkowanie sterownika 50 kHz.
  constant TS_S                : real := 1.0 / 50000.0;
  constant PLANT_DT            : time := 1 us;
  constant PLANT_DT_S          : real := 1.0E-6;
  constant SUBSTEPS_PER_SAMPLE : integer := integer((TS_S * 1.0 sec) / PLANT_DT);
  constant MS_ITER             : integer := 50;

  -- Filtr LCL oraz siec (wartosci nominalne).
  constant L1_NOM     : real := 220.0E-6;
  constant R1         : real := 0.10;
  constant L2_NOM     : real := 210.0E-6;
  constant R2         : real := 0.10;
  constant L_GRID_NOM : real := 50.0E-6;
  constant R_GRID_NOM : real := 0.15;
  constant CF         : real := 4.7E-6;
  constant RD         : real := 2.50;

  -- DC-link i zasilanie.
  constant C_DC               : real := 3.75E-3;
  constant NOMINAL_VDC        : real := 48.0;
  constant R_PRECHARGE        : real := 10.0;
  constant R_SOURCE_DC        : real := 0.25;
  constant I_SOURCE_MAX       : real := 15.0;
  constant DC_SOURCE_RIPPLE_V : real := 0.15;

  -- Siec jednofazowa (34 V amplitudy).
  constant GRID_V_PEAK_NOM  : real := 33.0;
  constant GRID_FREQ_NOM_HZ : real := 50.12;
  constant GRID_DC_OFFSET_V : real := 0.10;
  constant GRID_H3_PU       : real := 0.020;
  constant GRID_H5_PU       : real := 0.015;
  constant GRID_H7_PU       : real := 0.008;

  -- Usredniony model mostka H.
  constant PWM_FREQ_HZ        : real := 25.0E3;
  constant DEADTIME_S         : real := 100.0E-9;
  constant RDS_ON_BRIDGE      : real := 0.040;
  constant V_BODY_DIODE       : real := 0.80;
  constant I_DEADTIME_BLEND_A : real := 0.020;
  constant R_CONTACT          : real := 0.020;
  constant R_CONTACT_ARC      : real := 1.50;
  constant I_CONTACT_OPEN_A   : real := 0.060;

  -- Nasycanie dlawikow: L(I)=L0/(1+k*abs(I)).
  constant L_SAT_K : real := 0.045;

  -- Pomiary: analogowe pasmo czujnikow + RC antyaliasingowy.
  constant HALL_FC_HZ          : real := 100.0E3;
  constant VOLTAGE_FC_HZ       : real := 30.0E3;
  constant ADC_ANTIALIAS_FC_HZ : real := 18.0E3;
  constant VDC_SENSOR_FC_HZ    : real := 5.0E3;
  constant ADC_NOISE_LSB       : real := 1.5;

  constant HALL_OFFSET_IMEAS_A : real := 0.080;
  constant HALL_OFFSET_IPWM_A  : real := -0.060;
  constant HALL_OFFSET_ICAP_A  : real := 0.040;

  constant TWO_PI        : real := 2.0 * math_pi;
  constant HALL_ALPHA    : real := 1.0 - exp(-TWO_PI * HALL_FC_HZ * PLANT_DT_S);
  constant VOLTAGE_ALPHA : real := 1.0 - exp(-TWO_PI * VOLTAGE_FC_HZ * PLANT_DT_S);
  constant AA_ALPHA      : real := 1.0 - exp(-TWO_PI * ADC_ANTIALIAS_FC_HZ * PLANT_DT_S);
  constant VDC_ALPHA     : real := 1.0 - exp(-TWO_PI * VDC_SENSOR_FC_HZ * PLANT_DT_S);

  signal clk_10M  : std_logic := '0';
  signal clk_100M : std_logic := '0';
  signal clk_200M : std_logic := '0';
  signal rst      : std_logic := '1';

  signal btn_run_inverter   : std_logic := '0';
  signal btn_hard_fault_rst : std_logic := '0';
  signal btn_GRID_ON        : std_logic := '0';
  signal i_ref              : signed(15 downto 0) := (others => '0');

  signal miso : std_logic := '0';
  signal sclk : std_logic;
  signal ss_n : std_logic_vector(0 downto 0);
  signal mosi : std_logic;

  signal bram_clk      : std_logic := '0';
  signal bram_wrdata   : std_logic_vector(31 downto 0) := (others => '0');
  signal bram_rddata   : std_logic_vector(31 downto 0) := (others => '0');
  signal bram_addr     : std_logic_vector(13 downto 0) := (others => '0');
  signal bram_we       : std_logic_vector(3 downto 0) := (others => '0');
  signal bram_en       : std_logic := '0';
  signal bram_rst      : std_logic := '0';
  signal write_request : std_logic := '0';

  signal pwm_a_low  : std_logic;
  signal pwm_a_high : std_logic;
  signal pwm_b_low  : std_logic;
  signal pwm_b_high : std_logic;

  signal tdata      : std_logic_vector(127 downto 0);
  signal tkeep      : std_logic_vector(15 downto 0);
  signal tlast      : std_logic;
  signal tready     : std_logic := '1';
  signal tvalid     : std_logic;
  signal s_axis_clk : std_logic;

  signal adc_raw_v_grid : std_logic_vector(15 downto 0) := std_logic_vector(to_unsigned(32000, 16));
  signal adc_raw_i_meas : std_logic_vector(15 downto 0) := std_logic_vector(to_unsigned(32000, 16));
  signal adc_raw_i_pwm  : std_logic_vector(15 downto 0) := std_logic_vector(to_unsigned(32000, 16));
  signal adc_raw_v_dc   : std_logic_vector(15 downto 0) := (others => '0');
  signal adc_raw_i_cap  : std_logic_vector(15 downto 0) := std_logic_vector(to_unsigned(32000, 16));

  signal dc_uv : std_logic;
  signal v_out : signed(47 downto 0) := (others => '0');

  signal relay_dc_s   : std_logic;
  signal relay_dcpc_s : std_logic;
  signal relay_grid_s : std_logic;

  signal relay_dc_delayed   : std_logic := '0';
  signal relay_dcpc_delayed : std_logic := '0';
  signal relay_grid_delayed : std_logic := '0';

  signal grid_hard_fault_diode  : std_logic;
  signal grid_soft_fault_diode  : std_logic;
  signal inverter_enabled       : std_logic;
  signal grid_switch_on_enabled : std_logic;

  -- Diagnostyka analogowa do przebiegow symulacyjnych.
  signal dc_bus_voltage_V        : real := 0.0;
  signal dc_source_current_A     : real := 0.0;
  signal dc_source_power_W       : real := 0.0;
  signal grid_current_A          : real := 0.0;
  signal inv_current_A           : real := 0.0;
  signal cap_voltage_V           : real := 0.0;
  signal grid_voltage_V          : real := 0.0;
  signal inv_voltage_V           : real := 0.0;
  signal grid_frequency_model_Hz : real := GRID_FREQ_NOM_HZ;
  signal grid_phase_model_rad    : real := 0.0;
  signal bridge_voltage_model_V  : real := 0.0;
  signal v_out_command_V         : real := 0.0;
  signal grid_contact_model      : std_logic := '0';
  signal P_IN_S                  : signed(15 downto 0) := (others => '0');

  function to_ads8688_raw(
    val_phys   : real;
    adc_range  : real;
    multiplier : real;
    has_bias   : boolean;
    noise_lsb  : real
  ) return std_logic_vector is
    variable v_pin   : real;
    variable raw_int : integer;
  begin
    if has_bias then
      v_pin := 2.5 + (val_phys / multiplier);
    else
      v_pin := val_phys / multiplier;
    end if;

    raw_int := integer(round((v_pin / adc_range) * 65536.0 + noise_lsb));

    if raw_int > 65535 then
      raw_int := 65535;
    elsif raw_int < 0 then
      raw_int := 0;
    end if;

    return std_logic_vector(to_unsigned(raw_int, 16));
  end function;

begin

  assert not (pwm_a_high = '1' and pwm_a_low = '1')
    report "SHOOT-THROUGH: jednoczesne zalaczenie PWM A high i low" severity failure;
  assert not (pwm_b_high = '1' and pwm_b_low = '1')
    report "SHOOT-THROUGH: jednoczesne zalaczenie PWM B high i low" severity failure;

  assert SUBSTEPS_PER_SAMPLE > 0
    report "SUBSTEPS_PER_SAMPLE musi byc wieksze od zera" severity failure;

  uut : entity work.top_sim
    port map (
      rst                    => rst,
      clk_10M                => clk_10M,
      clk_100M               => clk_100M,
      clk_200M               => clk_200M,
      btn_run_inverter       => btn_run_inverter,
      btn_hard_fault_rst     => btn_hard_fault_rst,
      btn_GRID_ON            => btn_GRID_ON,
      v_out                  => v_out,
      dc_uv                  => dc_uv,
      miso                   => miso,
      sclk                   => sclk,
      ss_n                   => ss_n,
      mosi                   => mosi,
      bram_clk               => bram_clk,
      bram_din               => bram_wrdata,
      bram_dout              => bram_rddata,
      bram_addr              => bram_addr,
      bram_we                => bram_we,
      bram_en                => bram_en,
      bram_rst               => bram_rst,
      pwm_a_low              => pwm_a_low,
      pwm_a_high             => pwm_a_high,
      pwm_b_low              => pwm_b_low,
      pwm_b_high             => pwm_b_high,
      relay_dc               => relay_dc_s,
      relay_dcpc             => relay_dcpc_s,
      relay_grid             => relay_grid_s,
      tdata                  => tdata,
      tkeep                  => tkeep,
      tlast                  => tlast,
      tready                 => tready,
      tvalid                 => tvalid,
      s_axis_clk             => s_axis_clk,
      grid_hard_fault_diode  => grid_hard_fault_diode,
      grid_soft_fault_diode  => grid_soft_fault_diode,
      inverter_enabled       => inverter_enabled,
      grid_switch_on_enabled => grid_switch_on_enabled
    );

  u_bram_master : entity work.bram_master
    port map (
      clk           => bram_clk,
      rst           => rst,
      write_request => write_request,
      i_ref         => i_ref,
      bram_clk      => open,
      bram_wrdata   => bram_wrdata,
      bram_rddata   => bram_rddata,
      bram_addr     => bram_addr,
      bram_we       => bram_we,
      bram_en       => bram_en,
      bram_rst      => bram_rst
    );

  relay_dc_delayed   <= relay_dc_s   after 3 ms;
  relay_dcpc_delayed <= relay_dcpc_s after 3 ms;
  relay_grid_delayed <= '1' after 15 ms when relay_grid_s = '1' else
                        '0' after 10 ms;

  clk_10M_process : process
  begin
    clk_10M <= '0';
    wait for CLK_10M_PERIOD / 2;
    clk_10M <= '1';
    wait for CLK_10M_PERIOD / 2;
  end process;

  clk_100M_process : process
  begin
    clk_100M <= '0';
    wait for CLK_100M_PERIOD / 2;
    clk_100M <= '1';
    wait for CLK_100M_PERIOD / 2;
  end process;

  clk_200M_process : process
  begin
    clk_200M <= '0';
    wait for CLK_200M_PERIOD / 2;
    clk_200M <= '1';
    wait for CLK_200M_PERIOD / 2;
  end process;

  bram_clk_process : process
  begin
    bram_clk <= '1';
    wait for CLK_BRAM_PERIOD / 2;
    bram_clk <= '0';
    wait for CLK_BRAM_PERIOD / 2;
  end process;

  adc_mock_proc : process
    variable mosi_is_zero : boolean;
    variable tx_data      : std_logic_vector(15 downto 0);
    variable ch_idx       : integer range 0 to 4 := 0;
  begin
    miso <= '0';
    loop
      if rst = '1' then
        ch_idx := 0;
        wait until rst = '0' or ss_n(0) = '0';
      else
        wait until ss_n(0) = '0' or rst = '1';
      end if;

      if rst = '1' then
        next;
      end if;

      mosi_is_zero := true;
      for i in 1 to 16 loop
        wait until falling_edge(sclk) or ss_n(0) = '1' or rst = '1';
        exit when ss_n(0) = '1' or rst = '1';
        if mosi = '1' then
          mosi_is_zero := false;
        end if;
      end loop;

      if ss_n(0) = '0' and rst = '0' and mosi_is_zero then
        case ch_idx is
          when 0 => tx_data := adc_raw_i_pwm;
          when 1 => tx_data := adc_raw_i_cap;
          when 2 => tx_data := adc_raw_i_meas;
          when 3 => tx_data := adc_raw_v_dc;
          when 4 => tx_data := adc_raw_v_grid;
        end case;
        ch_idx := (ch_idx + 1) mod 5;

        for i in 15 downto 0 loop
          wait until rising_edge(sclk) or ss_n(0) = '1' or rst = '1';
          exit when ss_n(0) = '1' or rst = '1';
          miso <= tx_data(i);
        end loop;
      end if;

      if ss_n(0) = '0' and rst = '0' then
        wait until ss_n(0) = '1' or rst = '1';
      end if;
      miso <= '0';
    end loop;
  end process;

  stim_proc : process
    function to_real_scaled(val : signed(47 downto 0); scale : real) return real is
      variable tmp : real := 0.0;
    begin
      for i in 0 to 46 loop
        if val(i) = '1' then
          tmp := tmp + (2.0 ** i);
        end if;
      end loop;
      if val(47) = '1' then
        tmp := tmp - (2.0 ** 47);
      end if;
      return tmp / scale;
    end function;

    variable n                     : integer := 0;
    variable sim_time              : time := 0 ns;
    variable elapsed_s             : real := 0.0;

    -- Stany fizyczne LCL.
    variable i_l1                  : real := 0.0;
    variable i_l2                  : real := 0.0;
    variable v_cf                  : real := 0.0;
    variable l1_eff                : real := L1_NOM;
    variable l2_eff                : real := L2_NOM + L_GRID_NOM;
    variable r2_eff                : real := R2 + R_GRID_NOM;

    -- Stany mostka / obwodu DC.
    variable v_dc                  : real := 0.0;
    variable v_dc_source           : real := NOMINAL_VDC;
    variable i_source              : real := 0.0;
    variable i_source_to_bus       : real := 0.0;
    variable i_load                : real := 0.0;
    variable p_source              : real := 0.0;
    variable p_bridge              : real := 0.0;
    variable r_dc_path             : real := R_PRECHARGE + R_SOURCE_DC;
    variable v_dc_next             : real := 0.0;

    variable u_inv_command         : real := 0.0;
    variable u_bridge_eff          : real := 0.0;
    variable bridge_active         : boolean := false;
    variable v_dead_drop           : real := 0.0;
    variable v_branch              : real := 0.0;

    -- Zmienne do calkowania metoda midpoint (RK2).
    variable di1_k1                : real := 0.0;
    variable di2_k1                : real := 0.0;
    variable dvc_k1                : real := 0.0;
    variable di1_mid               : real := 0.0;
    variable di2_mid               : real := 0.0;
    variable dvc_mid               : real := 0.0;
    variable i1_mid                : real := 0.0;
    variable i2_mid                : real := 0.0;
    variable vc_mid                : real := 0.0;
    variable l1_mid                : real := L1_NOM;
    variable l2_mid                : real := L2_NOM + L_GRID_NOM;
    variable r2_mid                : real := R2 + R_GRID_NOM;
    variable u_mid                 : real := 0.0;
    variable v_branch_mid          : real := 0.0;

    -- Model sieci: faza jest calkowana z chwilowej czestotliwosci.
    variable theta                 : real := 0.0;
    variable theta_step            : real := 0.0;
    variable grid_freq             : real := GRID_FREQ_NOM_HZ;
    variable grid_amp              : real := GRID_V_PEAK_NOM;
    variable grid_v                : real := 0.0;
    variable grid_l                : real := L_GRID_NOM;
    variable grid_r                : real := R_GRID_NOM;
    variable phase_jump_applied    : boolean := false;
    variable grid_contact_closed   : boolean := false;
    variable contact_arc_active    : boolean := false;

    -- Filtry torow pomiarowych.
    variable i_meas_filt           : real := 0.0;
    variable i_pwm_filt            : real := 0.0;
    variable i_cap_filt            : real := 0.0;
    variable v_grid_filt           : real := 0.0;
    variable v_dc_filt             : real := 0.0;
    variable i_meas_adc            : real := 0.0;
    variable i_pwm_adc             : real := 0.0;
    variable i_cap_adc             : real := 0.0;
    variable v_grid_adc            : real := 0.0;

    -- Generator szumu: stale ziarna daja powtarzalne wyniki regresji.
    variable seed1                 : positive := 13579;
    variable seed2                 : positive := 24680;
    variable rand_val              : real := 0.0;
    variable noise_vgrid           : real := 0.0;
    variable noise_imeas           : real := 0.0;
    variable noise_ipwm            : real := 0.0;
    variable noise_icap            : real := 0.0;
    variable noise_vdc             : real := 0.0;

    variable i_ref_prev            : signed(15 downto 0) := (others => '0');
    variable v_out_diag            : real := 0.0;

  begin
    rst                <= '1';
    write_request      <= '0';
    btn_run_inverter   <= '0';
    btn_hard_fault_rst <= '0';
    btn_GRID_ON        <= '0';
    i_ref              <= (others => '0');

    wait for 50 us;
    wait until rising_edge(clk_100M);
    rst <= '0';

    while n < 1100 * MS_ITER loop

      -- Wyzwalanie zapisu BRAM co 90 probek lub bezposrednio po zmianie i_ref.
      if (n mod 90 = 0) or (i_ref /= i_ref_prev) then
        write_request <= '1';
      else
        write_request <= '0';
      end if;
      i_ref_prev := i_ref;

      -- =========================================================================
      -- CZESC 1 (0 .. 520 ms): Normalny start, praca na roznych obciazeniach
      --                        oraz normalne wygaszanie (SOFT_SHUTDOWN)
      -- =========================================================================
      if n = 5 * MS_ITER then
        btn_hard_fault_rst <= '1'; -- Odblokowanie startu / pre-charge DC
      elsif n = 10 * MS_ITER then
        btn_hard_fault_rst <= '0';
      elsif n = 70 * MS_ITER then
        i_ref            <= to_signed(0, 16);
        btn_run_inverter <= '1';   -- Wejscie w PRE_SYNC
        btn_GRID_ON      <= '0';
      elsif n = 105 * MS_ITER then
        btn_GRID_ON      <= '1';   -- Zalaczenie przekaznika sieci przy 0 A
      elsif n = 140 * MS_ITER then
        i_ref <= to_signed(integer(1.5 * 1024.0), 16);
      elsif n = 200 * MS_ITER then
        i_ref <= to_signed(integer(3.5 * 1024.0), 16);
      elsif n = 270 * MS_ITER then
        i_ref <= to_signed(integer(5.0 * 1024.0), 16);
      elsif n = 340 * MS_ITER then
        i_ref <= to_signed(integer(2.0 * 1024.0), 16);
      elsif n = 410 * MS_ITER then
        btn_run_inverter <= '0';   -- Normalne zakonczenie pracy -> SOFT_SHUTDOWN
      elsif n = 470 * MS_ITER then
        btn_GRID_ON      <= '0';   -- Przelacznik sieci w pozycje OFF po wygaszeniu
        i_ref            <= to_signed(0, 16);

      -- =========================================================================
      -- CZESC 2 (520 .. 1100 ms): Ponowny start, testy zaklocen i bledow sieci
      --                           oraz kasowanie zatrzasku bledow (fault rst)
      -- =========================================================================
      elsif n = 520 * MS_ITER then
        i_ref            <= to_signed(integer(3.0 * 1024.0), 16);
        btn_run_inverter <= '1';
        btn_GRID_ON      <= '1';

      -- Reakcja na zapad UV (740..790 ms) -> wyjscie z fault latch w 810 ms
      elsif n = 810 * MS_ITER then
        btn_hard_fault_rst <= '1';
      elsif n = 820 * MS_ITER then
        btn_hard_fault_rst <= '0';
        i_ref              <= to_signed(integer(2.5 * 1024.0), 16);

      -- Reakcja na przepiecie OV (900..930 ms) -> wyjscie z fault latch w 950 ms
      elsif n = 950 * MS_ITER then
        btn_hard_fault_rst <= '1';
      elsif n = 960 * MS_ITER then
        btn_hard_fault_rst <= '0';
        i_ref              <= to_signed(integer(2.0 * 1024.0), 16);

      -- Koncowe bezpieczne wylaczenie calego ukladu
      elsif n = 1030 * MS_ITER then
        btn_run_inverter <= '0';
      elsif n = 1080 * MS_ITER then
        btn_GRID_ON      <= '0';
        i_ref            <= to_signed(0, 16);
      end if;

      -- Integracja obiektu przez 20 x 1 us = 20 us na jedna probke ADC.
      for sub in 1 to SUBSTEPS_PER_SAMPLE loop
        wait for PLANT_DT;
        sim_time  := sim_time + PLANT_DT;
        elapsed_s := elapsed_s + PLANT_DT_S;

        -- 1) Profil sieci: 0..580 ms siec nominalna, od 590 ms testy zaklocen i bledow.
        grid_freq := GRID_FREQ_NOM_HZ;
        grid_amp  := GRID_V_PEAK_NOM;
        grid_l    := L_GRID_NOM;
        grid_r    := R_GRID_NOM;

        -- Odchylka czestotliwosci sieci: 49.70 Hz w oknie 590..640 ms.
        if sim_time >= 590 ms and sim_time < 640 ms then
          grid_freq := 49.70;
        end if;

        -- Jednorazowy skok fazy +8 stopni w 620 ms.
        if (sim_time >= 620 ms) and (not phase_jump_applied) then
          theta              := theta + (8.0 * math_pi / 180.0);
          phase_jump_applied := true;
        end if;

        -- Slaba siec (5x Lgrid i 3x Rgrid) w oknie 660..720 ms.
        if sim_time >= 660 ms and sim_time < 720 ms then
          grid_l := 5.0 * L_GRID_NOM;
          grid_r := 3.0 * R_GRID_NOM;
        end if;

        -- Blad UV2: gleboki zapad napiecia -25% (25.5 V < 27 V) w oknie 740..790 ms.
        if sim_time >= 740 ms and sim_time < 790 ms then
          grid_amp := 0.75 * GRID_V_PEAK_NOM;
        end if;

        -- Blad OV2: przepiecie sieciowe +18% (40.1 V > 39 V) w oknie 900..930 ms.
        if sim_time >= 900 ms and sim_time < 930 ms then
          grid_amp := 1.18 * GRID_V_PEAK_NOM;
        end if;

        theta_step := TWO_PI * grid_freq * PLANT_DT_S;
        theta      := theta + theta_step;
        if theta >= TWO_PI then
          theta := theta - TWO_PI;
        elsif theta < 0.0 then
          theta := theta + TWO_PI;
        end if;

        grid_v := grid_amp * (
                    sin(theta)
                    + GRID_H3_PU * sin(3.0 * theta)
                    - GRID_H5_PU * sin(5.0 * theta)
                    - GRID_H7_PU * sin(7.0 * theta)
                  ) + GRID_DC_OFFSET_V;

        -- 2) Przekaznik sieci
        if relay_grid_delayed = '1' then
          grid_contact_closed := true;
          contact_arc_active  := false;
        elsif grid_contact_closed then
          if abs(i_l2) <= I_CONTACT_OPEN_A then
            grid_contact_closed := false;
            contact_arc_active  := false;
            i_l2                := 0.0;
          else
            contact_arc_active  := true;
          end if;
        end if;

        -- 3) Usredniony model mostka H
        v_out_diag    := to_real_scaled(v_out, 2.0 ** 29);
        u_inv_command := v_out_diag;

        if u_inv_command > v_dc then
          u_inv_command := v_dc;
        elsif u_inv_command < -v_dc then
          u_inv_command := -v_dc;
        end if;

        bridge_active := (pwm_a_high = '1' or pwm_a_low = '1' or pwm_b_high = '1' or pwm_b_low = '1') and (v_dc >= 5.0);
        v_dead_drop   := 2.0 * v_dc * PWM_FREQ_HZ * DEADTIME_S;

        if bridge_active then
          if i_l1 > I_DEADTIME_BLEND_A then
            u_bridge_eff := u_inv_command - v_dead_drop - i_l1 * RDS_ON_BRIDGE;
          elsif i_l1 < -I_DEADTIME_BLEND_A then
            u_bridge_eff := u_inv_command + v_dead_drop - i_l1 * RDS_ON_BRIDGE;
          else
            u_bridge_eff := u_inv_command - (i_l1 / I_DEADTIME_BLEND_A) * v_dead_drop
                            - i_l1 * RDS_ON_BRIDGE;
          end if;
        else
          if i_l1 > I_DEADTIME_BLEND_A then
            u_inv_command := -v_dc - 2.0 * V_BODY_DIODE;
          elsif i_l1 < -I_DEADTIME_BLEND_A then
            u_inv_command := v_dc + 2.0 * V_BODY_DIODE;
          else
            u_inv_command := 0.0;
          end if;
          u_bridge_eff := u_inv_command;
        end if;

        -- 5) Parametry LCL zalezne od chwilowego pradu i impedancji sieci.
        l1_eff := L1_NOM / (1.0 + L_SAT_K * abs(i_l1));
        l2_eff := (L2_NOM + grid_l) / (1.0 + L_SAT_K * abs(i_l2));
        r2_eff := R2 + grid_r + R_CONTACT;
        if contact_arc_active then
          r2_eff := r2_eff + R_CONTACT_ARC;
        end if;

        -- Pierwszy polkrok metody midpoint.
        v_branch := v_cf + RD * (i_l1 - i_l2);
        di1_k1   := (u_bridge_eff - R1 * i_l1 - v_branch) / l1_eff;
        if grid_contact_closed then
          di2_k1 := (v_branch - r2_eff * i_l2 - grid_v) / l2_eff;
        else
          di2_k1 := 0.0;
        end if;
        dvc_k1 := (i_l1 - i_l2) / CF;

        i1_mid := i_l1 + 0.5 * PLANT_DT_S * di1_k1;
        i2_mid := i_l2 + 0.5 * PLANT_DT_S * di2_k1;
        vc_mid := v_cf + 0.5 * PLANT_DT_S * dvc_k1;

        if bridge_active then
          if i1_mid > I_DEADTIME_BLEND_A then
            u_mid := u_inv_command - v_dead_drop - i1_mid * RDS_ON_BRIDGE;
          elsif i1_mid < -I_DEADTIME_BLEND_A then
            u_mid := u_inv_command + v_dead_drop - i1_mid * RDS_ON_BRIDGE;
          else
            u_mid := u_inv_command - (i1_mid / I_DEADTIME_BLEND_A) * v_dead_drop
                     - i1_mid * RDS_ON_BRIDGE;
          end if;
        else
          u_mid := u_inv_command;
        end if;
        l1_mid := L1_NOM / (1.0 + L_SAT_K * abs(i1_mid));
        l2_mid := (L2_NOM + grid_l) / (1.0 + L_SAT_K * abs(i2_mid));
        r2_mid := R2 + grid_r + R_CONTACT;
        if contact_arc_active then
          r2_mid := r2_mid + R_CONTACT_ARC;
        end if;
        v_branch_mid := vc_mid + RD * (i1_mid - i2_mid);

        di1_mid := (u_mid - R1 * i1_mid - v_branch_mid) / l1_mid;
        if grid_contact_closed then
          di2_mid := (v_branch_mid - r2_mid * i2_mid - grid_v) / l2_mid;
        else
          di2_mid := 0.0;
        end if;
        dvc_mid := (i1_mid - i2_mid) / CF;

        i_l1 := i_l1 + PLANT_DT_S * di1_mid;
        if grid_contact_closed then
          i_l2 := i_l2 + PLANT_DT_S * di2_mid;
        else
          i_l2 := 0.0;
        end if;
        v_cf := v_cf + PLANT_DT_S * dvc_mid;

        -- 6) Aktualne srednie napiecie mostka po aktualizacji pradu.
        if bridge_active then
          if i_l1 > I_DEADTIME_BLEND_A then
            u_bridge_eff := u_inv_command - v_dead_drop - i_l1 * RDS_ON_BRIDGE;
          elsif i_l1 < -I_DEADTIME_BLEND_A then
            u_bridge_eff := u_inv_command + v_dead_drop - i_l1 * RDS_ON_BRIDGE;
          else
            u_bridge_eff := u_inv_command - (i_l1 / I_DEADTIME_BLEND_A) * v_dead_drop
                            - i_l1 * RDS_ON_BRIDGE;
          end if;
        else
          if i_l1 > I_DEADTIME_BLEND_A then
            u_bridge_eff := -v_dc - 2.0 * V_BODY_DIODE;
          elsif i_l1 < -I_DEADTIME_BLEND_A then
            u_bridge_eff := v_dc + 2.0 * V_BODY_DIODE;
          else
            u_bridge_eff := 0.0;
          end if;
        end if;

        -- 7) DC-link
        v_dc_source := NOMINAL_VDC + DC_SOURCE_RIPPLE_V * sin(TWO_PI * 100.0 * elapsed_s);
        p_bridge    := u_bridge_eff * i_l1;
        if abs(v_dc) > 2.0 then
          i_load := p_bridge / v_dc;
        else
          i_load := p_bridge / 2.0;
        end if;

        i_source        := 0.0;
        i_source_to_bus := 0.0;
        p_source        := 0.0;

        if relay_dc_delayed = '1' then
          if relay_dcpc_delayed = '1' then
            r_dc_path := R_SOURCE_DC;
          else
            r_dc_path := R_PRECHARGE + R_SOURCE_DC;
          end if;

          if v_dc < v_dc_source then
            i_source_to_bus := (v_dc_source - v_dc) / r_dc_path;
            if i_source_to_bus > I_SOURCE_MAX then
              i_source_to_bus := I_SOURCE_MAX;
            end if;
            i_source := i_source_to_bus;
          end if;
        end if;

        v_dc_next := v_dc + ((i_source_to_bus - i_load) / C_DC) * PLANT_DT_S;
        if v_dc_next < 0.0 then
          v_dc_next := 0.0;
        end if;
        v_dc     := v_dc_next;
        p_source := v_dc_source * i_source;

        -- 8) Ciagle filtry analogowe
        i_meas_filt := i_meas_filt + HALL_ALPHA * (i_l2 - i_meas_filt);
        i_pwm_filt  := i_pwm_filt  + HALL_ALPHA * (i_l1 - i_pwm_filt);
        i_cap_filt  := i_cap_filt  + HALL_ALPHA * ((i_l1 - i_l2) - i_cap_filt);
        v_grid_filt := v_grid_filt + VOLTAGE_ALPHA * (grid_v - v_grid_filt);
        v_dc_filt   := v_dc_filt   + VDC_ALPHA * (v_dc - v_dc_filt);

        i_meas_adc := i_meas_adc + AA_ALPHA * (i_meas_filt - i_meas_adc);
        i_pwm_adc  := i_pwm_adc  + AA_ALPHA * (i_pwm_filt  - i_pwm_adc);
        i_cap_adc  := i_cap_adc  + AA_ALPHA * (i_cap_filt  - i_cap_adc);
        v_grid_adc := v_grid_adc + AA_ALPHA * (v_grid_filt - v_grid_adc);

        -- 9) Diagnostyka przebiegow
        dc_bus_voltage_V        <= v_dc;
        dc_source_current_A     <= i_source;
        dc_source_power_W       <= p_source;
        grid_current_A          <= i_l2;
        inv_current_A           <= i_l1;
        cap_voltage_V           <= v_cf;
        grid_voltage_V          <= grid_v;
        inv_voltage_V           <= u_bridge_eff;
        bridge_voltage_model_V  <= u_bridge_eff;
        v_out_command_V         <= v_out_diag;
        grid_frequency_model_Hz <= grid_freq;
        grid_phase_model_rad    <= theta;
        if grid_contact_closed then
          grid_contact_model <= '1';
        else
          grid_contact_model <= '0';
        end if;

        if p_source > 2047.0 then
          P_IN_S <= to_signed(32767, 16);
        elsif p_source < -2048.0 then
          P_IN_S <= to_signed(-32768, 16);
        else
          P_IN_S <= to_signed(integer(16.0 * p_source), 16);
        end if;

      end loop;

      -- 10) ADC
      uniform(seed1, seed2, rand_val);
      noise_vgrid := (rand_val - 0.5) * 2.0 * ADC_NOISE_LSB;
      uniform(seed1, seed2, rand_val);
      noise_imeas := (rand_val - 0.5) * 2.0 * ADC_NOISE_LSB;
      uniform(seed1, seed2, rand_val);
      noise_ipwm := (rand_val - 0.5) * 2.0 * ADC_NOISE_LSB;
      uniform(seed1, seed2, rand_val);
      noise_icap := (rand_val - 0.5) * 2.0 * ADC_NOISE_LSB;
      uniform(seed1, seed2, rand_val);
      noise_vdc := (rand_val - 0.5) * 2.0 * ADC_NOISE_LSB;

      adc_raw_v_grid <= to_ads8688_raw(v_grid_adc, 5.12, 22.5, true, noise_vgrid);
      adc_raw_i_meas <= to_ads8688_raw(-i_meas_adc + HALL_OFFSET_IMEAS_A, 5.12, 10.0, true, noise_imeas);
      adc_raw_i_pwm  <= to_ads8688_raw(-i_pwm_adc  + HALL_OFFSET_IPWM_A,  5.12, 10.0, true, noise_ipwm);
      adc_raw_i_cap  <= to_ads8688_raw(-i_cap_adc  + HALL_OFFSET_ICAP_A,  5.12, 10.0, true, noise_icap);
      adc_raw_v_dc   <= to_ads8688_raw(v_dc_filt, 10.24, 8.0, false, noise_vdc);

      n := n + 1;
    end loop;

    finish;
    wait;
  end process;

end architecture Behavioral;