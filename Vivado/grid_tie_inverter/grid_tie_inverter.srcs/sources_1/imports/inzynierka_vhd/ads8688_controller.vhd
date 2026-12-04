library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

use work.pkg.all;

entity ads8688_controller is
  generic (
    clk_freq   : integer          := 100;
    data_rate  : std_logic_vector := "0100";
    data_range : std_logic_vector := "00"
  );
  port (
    clk         : in std_logic;
    reset_n     : in std_logic;
    adc_trigger : in std_logic;
    miso        : in std_logic;
    sclk        : buffer std_logic;
    ss_n        : buffer std_logic_vector(0 downto 0);
    mosi        : out std_logic;
--    config_done : out std_logic;
    v_grid      : out std_logic_vector(15 downto 0);
    i_meas      : out std_logic_vector(15 downto 0);
    i_pwm       : out std_logic_vector(15 downto 0);
    v_dc        : out std_logic_vector(15 downto 0);
    i_cap       : out std_logic_vector(15 downto 0)
  );
end ads8688_controller;

architecture behavioral of ads8688_controller is

  type machine is (start, pause, configure, read_data, output_result);
  signal state : machine := start;

  signal my_parameter   : integer range 0 to 7;
  signal parameter_data : std_logic_vector(15 downto 0);

  signal spi_busy_prev : std_logic;
  signal spi_busy      : std_logic;
  signal spi_ena       : std_logic;
  signal spi_cont      : std_logic;
  signal spi_tx_data   : std_logic_vector(15 downto 0);
  signal spi_rx_data   : std_logic_vector(15 downto 0);

  signal v_grid_int : std_logic_vector(15 downto 0);
  signal i_meas_int : std_logic_vector(15 downto 0);
  signal i_pwm_int  : std_logic_vector(15 downto 0);
  signal v_dc_int   : std_logic_vector(15 downto 0);
  signal i_cap_int  : std_logic_vector(15 downto 0);

  -- Input Range Register Addresses
  constant CH0_INPUT_RANGE_ADDR : std_logic_vector(7 downto 0) := x"05";
  constant CH1_INPUT_RANGE_ADDR : std_logic_vector(7 downto 0) := x"06";
  constant CH2_INPUT_RANGE_ADDR : std_logic_vector(7 downto 0) := x"07";
  constant CH4_INPUT_RANGE_ADDR : std_logic_vector(7 downto 0) := x"09";
  constant CH7_INPUT_RANGE_ADDR : std_logic_vector(7 downto 0) := x"0C";

  constant AUTO_SEQ_EN_ADDR : std_logic_vector(7 downto 0) := x"01";
  constant CH_POWER_DOWN_ADDR : std_logic_vector(7 downto 0) := x"02";
  constant AUTO_RST_COMMAND : std_logic_vector(15 downto 0) := x"A000";

  constant INPUT_RANGE_CONFIG_CURRENT : std_logic_vector(3 downto 0) := "0110";
  constant INPUT_RANGE_CONFIG_VGRID   : std_logic_vector(3 downto 0) := "0110";
  constant INPUT_RANGE_CONFIG_VDC     : std_logic_vector(3 downto 0) := "0101";

  constant AUTO_SEQ_EN_CONFIG : std_logic_vector(7 downto 0) := "10010111";

  constant CH_POWER_DOWN_CONFIG : std_logic_vector(7 downto 0) := "01101000";

  signal debug : integer;
  signal config_done : std_logic;

begin

  spi_master_0 : entity work.spi_master
    generic map(
      slaves  => 1,
      d_width => 16
    )
    port map
    (
      clock   => clk,
      reset_n => reset_n,
      enable  => spi_ena,
      cpol    => '0',
      cpha    => '1',
      cont    => spi_cont,
      clk_div => clk_freq / 33,
      addr    => 0,
      tx_data => spi_tx_data,
      miso    => miso,
      sclk    => sclk,
      ss_n    => ss_n,
      mosi    => mosi,
      busy    => spi_busy,
      rx_data => spi_rx_data
    );

  process (clk)
    variable count : integer := 0;
  begin

    if reset_n = '0' then
      spi_busy_prev <= '0';
      spi_ena       <= '0';
      spi_cont      <= '0';
      spi_tx_data   <= (others => '0');

      v_grid_int <= (others => '0');
      v_grid     <= (others => '0');
      i_meas_int <= (others => '0');
      i_pwm_int  <= (others => '0');
      v_dc_int   <= (others => '0');
      i_cap_int  <= (others => '0');

      v_grid <= (others => '0');
      v_dc   <= (others => '0');
      i_meas <= (others => '0');
      i_cap <= (others => '0');
      i_pwm <= (others => '0');

      config_done <= '0';
      state       <= start;

    elsif rising_edge(clk) then
      debug <= count;

      case state is

        when start =>
          count := 0;
          my_parameter <= 0;
          state        <= pause;

        when pause =>
          if spi_busy = '0' then
            if count < clk_freq / 5 then
              count := count + 1;
              state <= pause;
            else
              count := 0;

              case my_parameter is
                when 0 =>
                  my_parameter   <= my_parameter + 1;
                  parameter_data <= CH0_INPUT_RANGE_ADDR(6 downto 0) & '1' & "0000" & INPUT_RANGE_CONFIG_CURRENT;
                  state          <= configure;
                when 1 =>
                  my_parameter   <= my_parameter + 1;
                  parameter_data <= CH1_INPUT_RANGE_ADDR(6 downto 0) & '1' & "0000" & INPUT_RANGE_CONFIG_CURRENT;
                  state          <= configure;
                when 2 =>
                  my_parameter   <= my_parameter + 1;
                  parameter_data <= CH2_INPUT_RANGE_ADDR(6 downto 0) & '1' & "0000" & INPUT_RANGE_CONFIG_CURRENT;
                  state          <= configure;
                when 3 =>
                  my_parameter   <= my_parameter + 1;
                  parameter_data <= CH4_INPUT_RANGE_ADDR(6 downto 0) & '1' & "0000" & INPUT_RANGE_CONFIG_VDC;
                  state          <= configure;
                when 4 =>
                  my_parameter   <= my_parameter + 1;
                  parameter_data <= CH7_INPUT_RANGE_ADDR(6 downto 0) & '1' & "0000" & INPUT_RANGE_CONFIG_VGRID;
                  state          <= configure;
                when 5 =>
                  my_parameter   <= my_parameter + 1;
                  parameter_data <= AUTO_SEQ_EN_ADDR(6 downto 0) & '1' & AUTO_SEQ_EN_CONFIG;
                  state          <= configure;
                when 6 =>
                  my_parameter   <= my_parameter + 1;
                  parameter_data <= AUTO_RST_COMMAND;
                  state          <= configure;
                when 7 =>
                  config_done <= '1';
                when others =>
                  null;
              end case;
            end if;
          end if;

          if adc_trigger = '1' and config_done = '1' then
            state <= read_data;
            count := 0;
          end if;

        when configure =>
          spi_busy_prev <= spi_busy;
          if spi_busy_prev = '1' and spi_busy = '0' then
            count := count + 1;
          end if;

          case count is
            when 0 =>
              if spi_busy = '0' then
                spi_cont    <= '1';
                spi_ena     <= '1';
                spi_tx_data <= parameter_data;
              else
                spi_tx_data <= "0000000000000000";
              end if;
            when 1 =>
              spi_cont <= '0';
              spi_ena  <= '0';
              count := 0;
              state <= pause;
            when others =>
              null;
          end case;

        when read_data =>
          spi_busy_prev <= spi_busy;
          if spi_busy_prev = '1' and spi_busy = '0' then
            count := count + 1;
          end if;

          case count is
            when 0 =>
              if spi_busy = '0' then
                spi_cont    <= '1';
                spi_ena     <= '1';
                spi_tx_data <= "0000000000000000";
              else
                spi_tx_data <= "0000000000000000";
              end if;
            when 1 =>
              spi_cont <= '0';
              spi_ena  <= '1';
            when 2 =>
              spi_cont   <= '1';
              spi_ena    <= '1';
              i_pwm_int <= spi_rx_data;
            when 3 =>
              spi_cont <= '0';
              spi_ena  <= '1';
            when 4 =>
              spi_cont   <= '1';
              spi_ena    <= '1';
              i_cap_int <= spi_rx_data;
            when 5 =>
              spi_cont <= '0';
              spi_ena  <= '1';
            when 6 =>
              spi_cont  <= '1';
              spi_ena   <= '1';
              i_meas_int <= spi_rx_data;
            when 7 =>
              spi_cont <= '0';
              spi_ena  <= '1';
            when 8 =>
              spi_cont <= '1';
              spi_ena  <= '1';
              v_dc_int <= spi_rx_data;
            when 9 =>
              spi_cont <= '0';
              spi_ena  <= '1';
            when 10 =>
              spi_cont  <= '0';
              spi_ena   <= '0';
              v_grid_int <= spi_rx_data;
              count := 0;
              state <= output_result;
            when others =>
              null;
          end case;

        when output_result =>
          v_grid     <= v_grid_int;
          i_meas     <= i_meas_int;
          i_pwm      <= i_pwm_int;
          v_dc       <= v_dc_int;
          i_cap      <= i_cap_int;
--          v_grid(15) <= not v_grid_int(15);
--          i_meas(15) <= not i_meas_int(15);
--          i_pwm(15)  <= not i_pwm_int(15);
--          v_dc(15)   <= not v_dc_int(15);
--          i_cap(15)  <= not i_cap_int(15);

          state <= pause;

        when others =>
          state <= start;

      end case;
    end if;
  end process;

end behavioral;