library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

library xpm;
use xpm.vcomponents.all;

use work.pkg.all;

entity top is
  port (
    rst : in std_logic;

--    clk_10M  : in std_logic;
--    clk_100M : in std_logic;
--    clk_200M : in std_logic;
    clk : in std_logic;


    btn_run_inverter   : in std_logic;
    btn_hard_fault_rst : in std_logic;
    btn_GRID_ON        : in std_logic;

--    v_out    : out signed(47 downto 0);
    dc_uv    : out std_logic;

    miso : in std_logic;
    sclk : buffer std_logic;
    ss_n : buffer std_logic_vector(0 downto 0);
    mosi : out std_logic;

    bram_clk  : in std_logic;
    bram_din  : in std_logic_vector (31 downto 0);
    bram_dout : out std_logic_vector (31 downto 0);
    bram_addr : in std_logic_vector (13 downto 0);
    bram_we   : in std_logic_vector (3 downto 0);
    bram_en   : in std_logic;
    bram_rst  : in std_logic;

    pwm_a_low  : out std_logic;
    pwm_a_high : out std_logic;
    pwm_b_low  : out std_logic;
    pwm_b_high : out std_logic;

    relay_dc   : out std_logic;
    relay_dcpc : out std_logic;
    relay_grid : out std_logic;

    tdata      : out std_logic_vector(127 downto 0);
    tkeep      : out std_logic_vector(15 downto 0);
    tlast      : out std_logic;
    tready     : in std_logic;
    tvalid     : out std_logic;
    s_axis_clk : out std_logic;
    
    grid_hard_fault_diode : out std_logic;
    grid_soft_fault_diode : out std_logic;
    
    inverter_enabled : out std_logic;
    grid_switch_on_enabled : out std_logic
  );
end top;

architecture Behavioral of top is

  constant W0          : std_logic_vector(31 downto 0) := x"274518b4";
  constant NOMINAL_VDC : real                          := 48.0;
  constant v_ref       : signed(31 downto 0)           := to_signed(integer(NOMINAL_VDC * 2.0 ** 16), 32);

  signal b0_alpha : signed(31 downto 0);
  signal b1_alpha : signed(31 downto 0);
  signal b2_alpha : signed(31 downto 0);
  signal b0_beta  : signed(31 downto 0);
  signal b1_beta  : signed(31 downto 0);
  signal b2_beta  : signed(31 downto 0);
  signal a1       : signed(31 downto 0);
  signal a2       : signed(31 downto 0);
  
  signal clk_10M : std_logic;
  signal clk_100M : std_logic;
  signal clk_200M : std_logic;
  
  signal v_out : signed(47 downto 0);

  signal processor_data_register      : t_processor_data_register_bank;
  signal processor_data_register_sync : t_processor_data_register_bank;
  signal coeff_register               : t_coeff_register_bank;

  signal v_grid : std_logic_vector(15 downto 0);
  signal i_meas : std_logic_vector(15 downto 0);
  signal i_pwm  : std_logic_vector(15 downto 0);
  signal v_dc   : std_logic_vector(15 downto 0);
  signal i_cap  : std_logic_vector(15 downto 0);

  signal v_grid_sync   : signed(15 downto 0);
  signal i_meas_sync   : signed(15 downto 0);
  signal i_pwm_sync    : signed(15 downto 0);
  signal v_dc_sync     : signed(15 downto 0);
  signal i_cap_sync    : signed(15 downto 0);
  signal v_grid_scaled : signed(15 downto 0);
  signal i_meas_scaled : signed(15 downto 0);
  signal i_pwm_scaled  : signed(15 downto 0);
  signal v_dc_scaled   : signed(15 downto 0);
  signal i_cap_scaled  : signed(15 downto 0);

  signal enable           : std_logic;
  signal ff1_adc_trigger  : std_logic;
  signal ff2_adc_trigger  : std_logic;
  signal adc_trigger      : std_logic;
  signal adc_trigger_sync : std_logic;
  signal omega            : signed(31 downto 0);
  signal phase            : signed(31 downto 0) := (others => '0');

  signal config_done : std_logic;
  signal load_fifo   : std_logic;

  signal locked : std_logic := '0';

  signal rst_100M_meta, rst_100M_sync : std_logic := '1';
  signal rst_100M_sync_n              : std_logic := '0';
  signal rst_10M_meta, rst_10M_sync   : std_logic := '1';
  signal rst_200M_meta, rst_200M_sync : std_logic := '1';
  signal safe_rst                     : std_logic := '1';

  signal btn_run_meta, btn_run_sync       : std_logic := '0';
  signal btn_rst_meta, btn_rst_sync       : std_logic := '0';
  signal btn_grid_meta, btn_grid_sync     : std_logic := '0';

  signal norm         : signed(15 downto 0);
  signal vdc_filtered : signed(15 downto 0);
  signal i_ref        : signed(15 downto 0);

  signal counter : signed(15 downto 0);

  signal calc_trigger      : std_logic;
  signal calc_trigger_sync : std_logic;
  signal calc_trigger_sync1 : std_logic;

  attribute ASYNC_REG                                     : string;
  attribute ASYNC_REG of rst_100M_meta, rst_100M_sync     : signal is "TRUE";
  attribute ASYNC_REG of rst_10M_meta, rst_10M_sync       : signal is "TRUE";
  attribute ASYNC_REG of rst_200M_meta, rst_200M_sync     : signal is "TRUE";
  attribute ASYNC_REG of ff1_adc_trigger, ff2_adc_trigger : signal is "TRUE";
  attribute ASYNC_REG of btn_run_meta, btn_run_sync       : signal is "TRUE";
  attribute ASYNC_REG of btn_rst_meta, btn_rst_sync       : signal is "TRUE";
  attribute ASYNC_REG of btn_grid_meta, btn_grid_sync     : signal is "TRUE";

  attribute X_INTERFACE_INFO                    : string;
  attribute X_INTERFACE_PARAMETER               : string;
  attribute X_INTERFACE_PARAMETER of s_axis_clk : signal is "ASSOCIATED_BUSIF interface_axis";

  component clk_wiz_0
    port (
      clk_out1 : out std_logic;
      clk_out2 : out std_logic;
      clk_out3 : out std_logic;
      reset    : in std_logic;
      locked   : out std_logic;
      clk_in1  : in std_logic
    );
  end component;

begin

  u_clk_wiz_0 : clk_wiz_0
  port map (
    clk_out1 => clk_100M,
    clk_out2 => clk_10M,
    clk_out3 => clk_200M,
    reset    => rst,
    locked   => locked,
    clk_in1  => clk
  );


  inverter_enabled <= btn_run_sync;
  grid_switch_on_enabled <= btn_grid_sync;

  safe_rst        <= not locked or rst;
  s_axis_clk      <= clk_10M;
  rst_100M_sync_n <= not rst_100M_sync;

  process (clk_100M)
  begin
    if rising_edge(clk_100M) then
      rst_100M_meta <= safe_rst;
      rst_100M_sync <= rst_100M_meta;
    end if;
  end process;

  process (clk_200M)
  begin
    if rising_edge(clk_200M) then
      rst_200M_meta <= safe_rst;
      rst_200M_sync <= rst_200M_meta;
    end if;
  end process;

  process (clk_10M)
  begin
    if rising_edge(clk_10M) then
      rst_10M_meta  <= safe_rst;
      rst_10M_sync  <= rst_10M_meta;

      btn_run_meta  <= btn_run_inverter;
      btn_run_sync  <= btn_run_meta;

      btn_rst_meta  <= btn_hard_fault_rst;
      btn_rst_sync  <= btn_rst_meta;

      btn_grid_meta <= btn_GRID_ON;
      btn_grid_sync <= btn_grid_meta;
    end if;
  end process;

  process (clk_10M)
  begin
    if rising_edge(clk_10M) then
      if rst_10M_sync = '1' then
        v_grid_sync <= (others => '0');
        v_dc_sync   <= (others => '0');
        i_meas_sync <= (others => '0');
        i_cap_sync  <= (others => '0');
        i_pwm_sync  <= (others => '0');
        load_fifo   <= '0';
      else
        v_grid_sync <= v_grid_scaled;
        v_dc_sync   <= v_dc_scaled;
        i_meas_sync <= i_meas_scaled;
        i_cap_sync  <= i_cap_scaled;
        i_pwm_sync  <= i_pwm_scaled;
        load_fifo   <= calc_trigger_sync;
      end if;
    end if;
  end process;

  process (bram_clk)
  begin
    if rising_edge(bram_clk) then
      if rst = '1' then
        processor_data_register_sync(0) <= W0;
        processor_data_register_sync(1) <= (others => '0');
        processor_data_register_sync(2) <= (others => '0');
      else
        processor_data_register_sync <= processor_data_register;
      end if;
    end if;
  end process;

u_fifo_loader : entity work.fifo_loader
    port map
    (
      rst => rst_10M_sync,
      clk => clk_10M,

      new_sample   => load_fifo,
      omega        => omega,
      phase        => phase,
      v_grid       => v_grid_sync,
      i_meas       => i_meas_sync,
      v_dc         => v_dc_sync,
      vdc_filtered => vdc_filtered,

      data  => tdata,
      keep  => tkeep,
      last  => tlast,
      ready => tready,
      valid => tvalid
    );

  u1_raw_binary_to_fixed_point : entity work.raw_binary_to_fixed_point
    generic map(
      FIXED_POINT       => 10,
      SYMMETRICAL_RANGE => '1',
      ADC_RANGE         => 5.12,
      MULTIPLIER        => 22.2227,
      OFFSET            => 32000,
      SHIFT             => 2,
      INVERT            => '0'
    )
    port map
    (
      clk        => clk_100M,
      rst        => rst_100M_sync,
      raw_binary => v_grid,
      data_out   => v_grid_scaled
    );

  u2_raw_binary_to_fixed_point : entity work.raw_binary_to_fixed_point
    generic map(
      FIXED_POINT       => 10,
      SYMMETRICAL_RANGE => '1',
      ADC_RANGE         => 5.12,
      MULTIPLIER        => 10.0,
      OFFSET            => 32000,
      SHIFT             => 4
    )
    port map
    (
      clk        => clk_100M,
      rst        => rst_100M_sync,
      raw_binary => i_meas,
      data_out   => i_meas_scaled
    );

  u3_raw_binary_to_fixed_point : entity work.raw_binary_to_fixed_point
    generic map(
      FIXED_POINT       => 10,
      SYMMETRICAL_RANGE => '1',
      ADC_RANGE         => 5.12,
      MULTIPLIER        => 10.0,
      OFFSET            => 32000,
      SHIFT             => 4
    )
    port map
    (
      clk        => clk_100M,
      rst        => rst_100M_sync,
      raw_binary => i_cap,
      data_out   => i_cap_scaled
    );

  u4_raw_binary_to_fixed_point : entity work.raw_binary_to_fixed_point
    generic map(
      FIXED_POINT       => 8,
      SYMMETRICAL_RANGE => '0',
      ADC_RANGE         => 10.24,
      MULTIPLIER        => 8.0,
      OFFSET            => 0,
      SHIFT             => 4,
      INVERT            => '0'
    )
    port map
    (
      clk        => clk_100M,
      rst        => rst_100M_sync,
      raw_binary => v_dc,
      data_out   => v_dc_scaled
    );

  u_up_down_counter : entity work.up_down_counter
  generic map(
    WIDTH => 16
  )
  port map
  (
    clk    => clk_200M,
    rst    => rst_200M_sync,
    output => counter
  );

  u_adc_sampling_scheduler : entity work.adc_sampling_scheduler
    generic map(
      MAX_COUNT => to_signed(2000, 16),
      MIN_COUNT => to_signed(-2000, 16)
    )
    port map
    (
      clk          => clk_200M,
      rst          => rst_200M_sync,
      counter      => counter,
      v_ref        => x"0000",
      calc_trigger => calc_trigger,
      adc_trigger  => adc_trigger
    );

  u1_xpm_cdc_pulse : xpm_cdc_pulse
    generic map (
      DEST_SYNC_FF   => 2,
      INIT_SYNC_FF   => 1,
      REG_OUTPUT     => 1,
      RST_USED       => 1,
      SIM_ASSERT_CHK => 0
    )
    port map (
      src_clk    => clk_200M,
      src_rst    => rst_200M_sync,
      src_pulse  => calc_trigger,
      dest_clk   => clk_10M,
      dest_rst   => rst_10M_sync,
      dest_pulse => calc_trigger_sync
    );

  u2_xpm_cdc_pulse : xpm_cdc_pulse
    generic map (
      DEST_SYNC_FF   => 2,
      INIT_SYNC_FF   => 1,
      REG_OUTPUT     => 1,
      RST_USED       => 1,
      SIM_ASSERT_CHK => 0
    )
    port map (
      src_clk    => clk_200M,
      src_rst    => rst_200M_sync,
      src_pulse  => adc_trigger,
      dest_clk   => clk_100M,
      dest_rst   => rst_100M_sync,
      dest_pulse => adc_trigger_sync
    );

  u_bram_controller : entity work.bram_controller
    port map
    (
      rst_global              => rst,
      rst_10M                 => rst_10M_sync,
      clk                     => clk_10M,
      processor_data_register => processor_data_register_sync,
      bram_clk                => bram_clk,
      bram_din                => bram_din,
      bram_dout               => bram_dout,
      bram_addr               => bram_addr,
      bram_we                 => bram_we,
      bram_en                 => bram_en,
      bram_rst                => bram_rst,
      coeff_register          => coeff_register
    );

  u_register_handler : entity work.register_handler
    port map
    (
      clk                     => clk_10M,
      rst                     => rst_10M_sync,
      coeff_register          => coeff_register,
      omega                   => omega,
      vdc_filtered            => vdc_filtered,
      v_grid                  => v_grid_sync,
      i_meas                  => i_meas_sync,
      i_cap                   => i_cap_sync,
      b0_alpha                => b0_alpha,
      b1_alpha                => b1_alpha,
      b2_alpha                => b2_alpha,
      b0_beta                 => b0_beta,
      b1_beta                 => b1_beta,
      b2_beta                 => b2_beta,
      a1                      => a1,
      a2                      => a2,
      norm                    => norm,
      i_ref                   => i_ref,
      processor_data_register => processor_data_register
    );

  u_grid_tie_inverter : entity work.grid_tie_inverter
    port map
    (
      clk_10M            => clk_10M,
      clk_200M           => clk_200M,
      rst_10M_sync       => rst_10M_sync,
      rst_200M_sync      => rst_200M_sync,
      ce                 => '1',
      calc_trigger       => calc_trigger_sync,
      btn_run_inverter   => btn_run_sync,
      btn_hard_fault_rst => btn_rst_sync,
      btn_GRID_ON        => btn_grid_sync,
      i_ref              => i_ref,
      counter            => counter,
      v_dc               => v_dc_sync,
      v_ref              => v_ref,
      v_grid             => v_grid_sync,
      i_meas             => i_meas_sync,
      i_cap              => i_cap_sync,
      b0_alpha           => b0_alpha,
      b1_alpha           => b1_alpha,
      b2_alpha           => b2_alpha,
      b0_beta            => b0_beta,
      b1_beta            => b1_beta,
      b2_beta            => b2_beta,
      a1                 => a1,
      a2                 => a2,
      norm               => norm,
      relay_dc           => relay_dc,
      relay_dcpc         => relay_dcpc,
      relay_grid         => relay_grid,
      omega              => omega,
      grid_fault         => open,
      dc_fault           => open,
      vdc_filtered       => vdc_filtered,
      v_out              => v_out,
      grid_phase         => phase,
      dc_uv              => dc_uv,
      dc_ov              => open,
      pwm_a_low          => pwm_a_low,
      pwm_a_high         => pwm_a_high,
      pwm_b_low          => pwm_b_low,
      pwm_b_high         => pwm_b_high,
      grid_hard_fault_diode => grid_hard_fault_diode,
      grid_soft_fault_diode => grid_soft_fault_diode
    );

  u_ads8688_controller : entity work.ads8688_controller
    generic map(
      clk_freq   => 100,
      data_rate  => "0100",
      data_range => "00"
    )
    port map
    (
      clk         => clk_100M,
      reset_n     => rst_100M_sync_n,
      adc_trigger => adc_trigger_sync,
      miso        => miso,
      sclk        => sclk,
      ss_n        => ss_n,
      mosi        => mosi,
      v_grid      => v_grid,
      i_meas      => i_meas,
      i_pwm       => i_pwm,
      v_dc        => v_dc,
      i_cap       => i_cap
    );

end Behavioral;