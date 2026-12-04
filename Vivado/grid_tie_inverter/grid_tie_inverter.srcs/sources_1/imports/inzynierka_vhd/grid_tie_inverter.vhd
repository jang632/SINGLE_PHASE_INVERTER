library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
library xpm;
use xpm.vcomponents.all;

entity grid_tie_inverter is
  port (
    clk_10M            : in std_logic;
    clk_200M           : in std_logic;
    rst_10M_sync       : in std_logic;
    rst_200M_sync      : in std_logic;
    ce                 : in std_logic;
    calc_trigger       : in std_logic;
    btn_run_inverter   : in std_logic;
    btn_hard_fault_rst : in std_logic;
    btn_GRID_ON        : in std_logic;
    i_ref              : in signed(15 downto 0);
    counter            : in signed(15 downto 0);
    v_dc               : in signed(15 downto 0);
    v_ref              : in signed(31 downto 0);
    v_grid             : in signed(15 downto 0);
    i_meas             : in signed(15 downto 0);
    i_cap              : in signed(15 downto 0);
    b0_alpha           : in signed(31 downto 0);
    b1_alpha           : in signed(31 downto 0);
    b2_alpha           : in signed(31 downto 0);
    b0_beta            : in signed(31 downto 0);
    b1_beta            : in signed(31 downto 0);
    b2_beta            : in signed(31 downto 0);
    a1                 : in signed(31 downto 0);
    a2                 : in signed(31 downto 0);
    norm               : in signed(15 downto 0);
    relay_dc           : out std_logic;
    relay_dcpc         : out std_logic;
    relay_grid         : out std_logic;
    omega              : out signed(31 downto 0);
    grid_fault         : out std_logic;
    dc_fault           : out std_logic;
    vdc_filtered       : out signed(15 downto 0);
    v_out              : out signed(47 downto 0);
    grid_phase         : out signed(31 downto 0);
    dc_uv              : out std_logic;
    dc_ov              : out std_logic;
    pwm_a_low          : out std_logic;
    pwm_a_high         : out std_logic;
    pwm_b_low          : out std_logic;
    pwm_b_high         : out std_logic;
    grid_hard_fault_diode : out std_logic;
    grid_soft_fault_diode : out std_logic
  );
end grid_tie_inverter;

architecture Behavioral of grid_tie_inverter is

  signal sogi_v  : signed(31 downto 0);
  signal sogi_qv : signed(31 downto 0);

  signal phase     : signed(31 downto 0);
  signal pll_error : signed(31 downto 0);

  signal ce_pwm_200M : std_logic;
  signal dc_error_uv : std_logic;
  signal dc_error_ov : std_logic;

  signal data_in_200mhz : signed(47 downto 0);
  signal cascade_out    : signed(47 downto 0);

  signal v_pwm_shift : signed(47 downto 0);
  signal v_pwm_slice : signed(15 downto 0);
  signal v_pwm_norm  : signed(31 downto 0);
  signal v_pwm       : signed(15 downto 0);

  signal rst_pwm : std_logic;

  signal grid_hard_fault    : std_logic;
  signal grid_soft_fault    : std_logic;

  signal pwm_enable         : std_logic;
  signal controller_active  : std_logic;
  signal grid_voltage_sync  : std_logic;
  signal soft_power_off     : std_logic;
  signal output_current_off : std_logic;

  signal i_rst_cascade      : std_logic;
  signal i_ce_cascade       : std_logic;

begin

  grid_hard_fault_diode <= grid_hard_fault;
  grid_soft_fault_diode <= grid_soft_fault;

  dc_uv      <= dc_error_uv;
  dc_ov      <= dc_error_ov;
  dc_fault   <= dc_error_uv or dc_error_ov;
  grid_fault <= grid_hard_fault or grid_soft_fault;
  v_out      <= cascade_out;
  rst_pwm    <= not ce_pwm_200M;

  process (clk_200M)
  begin
    if rising_edge(clk_200M) then
      if rst_200M_sync = '1' or ce_pwm_200M = '0' then
        data_in_200mhz <= (others => '0');
        v_pwm_shift    <= (others => '0');
        v_pwm_slice    <= (others => '0');
        v_pwm_norm     <= (others => '0');
        v_pwm          <= (others => '0');
      elsif ce = '1' then
        data_in_200mhz <= cascade_out;
        v_pwm_shift    <= shift_left(data_in_200mhz, 11);
        v_pwm_slice    <= v_pwm_shift(47 downto 32);
        v_pwm_norm     <= v_pwm_slice * norm;
        v_pwm          <= v_pwm_norm(31 downto 16);
      end if;
    end if;
  end process;

  xpm_cdc_single_inst : xpm_cdc_single
  generic map(
    DEST_SYNC_FF   => 2,
    INIT_SYNC_FF   => 0,
    SIM_ASSERT_CHK => 0,
    SRC_INPUT_REG  => 1
  )
  port map
  (
    src_clk  => clk_10M,
    src_in   => pwm_enable,
    dest_clk => clk_200M,
    dest_out => ce_pwm_200M
  );

  u_adaptive_sogi : entity work.adaptive_sogi
    generic map(
      WIDTH => 16
    )
    port map
    (
      clk      => clk_10M,
      rst      => rst_10M_sync,
      ce       => calc_trigger,
      b0_alpha => b0_alpha,
      b1_alpha => b1_alpha,
      b2_alpha => b2_alpha,
      b0_beta  => b0_beta,
      b1_beta  => b1_beta,
      b2_beta  => b2_beta,
      a1       => a1,
      a2       => a2,
      v_n      => v_grid,
      v        => sogi_v,
      qv       => sogi_qv
    );

  u_sogi_pll : entity work.sogi_pll
    port map
    (
      clk    => clk_10M,
      rst    => rst_10M_sync,
      ce     => calc_trigger,
      v      => sogi_v,
      qv     => sogi_qv,
      v_grid => v_grid,
      omega  => omega,
      phase  => phase,
      error  => pll_error
    );

  u_spwm : entity work.spwm
    port map
    (
      clk     => clk_200M,
      rst     => rst_pwm,
      counter => counter,
      v_ref   => v_pwm,
      a_low   => pwm_a_low,
      a_high  => pwm_a_high,
      b_low   => pwm_b_low,
      b_high  => pwm_b_high
    );

  u_maf_filter : entity work.maf_filter
    generic map(
      DATA_WIDTH    => 16,
      WINDOW_LENGTH => 500,
      FIXED_POINT   => 8
    )
    port map
    (
      clk      => clk_10M,
      rst      => rst_10M_sync,
      ce       => calc_trigger,
      data_in  => v_dc,
      data_out => vdc_filtered
    );
    
  grid_phase <= phase;

  i_rst_cascade <= rst_10M_sync or (not (controller_active or grid_voltage_sync));
  i_ce_cascade  <= calc_trigger and (controller_active or grid_voltage_sync);

  u_fault_monitoring : entity work.fault_monitoring
    port map (
      clk             => clk_10M,
      rst             => rst_10M_sync,
      ce              => calc_trigger,
      i_meas          => i_meas,
      v_dc            => v_dc,
      pll_error       => pll_error,
      v               => sogi_v,
      qv              => sogi_qv,
      grid_hard_fault => grid_hard_fault,
      grid_soft_fault => grid_soft_fault,
      dc_error_uv     => dc_error_uv,
      dc_error_ov     => dc_error_ov
    );

  u_inverter_controller : entity work.inverter_controller
    port map (
      clk                => clk_10M,
      rst                => rst_10M_sync,
      ce                 => calc_trigger,
      btn_run_inverter   => btn_run_inverter,
      btn_hard_fault_rst => btn_hard_fault_rst,
      btn_GRID_ON        => btn_GRID_ON,
      phase              => phase,
      output_current_off => output_current_off,
      grid_hard_fault    => grid_hard_fault,
      grid_soft_fault    => grid_soft_fault,
      dc_error_uv        => dc_error_uv,
      dc_error_ov        => dc_error_ov,
      pwm_enable         => pwm_enable,
      controller_active  => controller_active,
      grid_relay         => relay_grid,
      dc_relay           => relay_dc,
      precharge_relay    => relay_dcpc,
      grid_voltage_sync  => grid_voltage_sync,
      soft_power_off     => soft_power_off
    );

  u_cascade_control : entity work.cascade_control
    port map (
      clk                => clk_10M,
      rst                => i_rst_cascade,
      ce                 => i_ce_cascade,
      soft_power_off     => soft_power_off,
      grid_voltage_sync  => grid_voltage_sync,
      phase              => phase,
      i_ref              => i_ref,
      v_dc               => v_dc,
      v_ref              => v_ref,
      v_grid             => v_grid,
      i_meas             => i_meas,
      i_cap              => i_cap,
      v_out              => cascade_out,
      output_current_off => output_current_off
    );

end Behavioral;