library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

library xpm;
use xpm.vcomponents.all;

use work.pkg.all;

entity bram_controller is
  port (
    rst_global              : in std_logic;
    rst_10M                 : in std_logic;
    clk                     : in std_logic;
    processor_data_register : in t_processor_data_register_bank;
    bram_clk                : in std_logic;
    bram_din                : in std_logic_vector (31 downto 0);
    bram_dout               : out std_logic_vector (31 downto 0);
    bram_addr               : in std_logic_vector (13 downto 0);
    bram_we                 : in std_logic_vector (3 downto 0);
    bram_en                 : in std_logic;
    bram_rst                : in std_logic;
    coeff_register          : out t_coeff_register_bank
  );
end bram_controller;

architecture Behavioral of bram_controller is

  signal addr             : unsigned(5 downto 0);
  signal latch_en         : std_logic;
  signal latch_en_sync    : std_logic;
  signal r_coeff_register : t_coeff_register_bank := INIT_COEFF;

  constant OMEGA_ADDRESS_INDEX       : unsigned(5 downto 0) := to_unsigned(9, 6);
  constant VOLTAGE_DIAG_ADDRESS_INDEX       : unsigned(5 downto 0) := to_unsigned(10, 6);
  constant CURRENT_DIAG_ADDRESS_INDEX       : unsigned(5 downto 0) := to_unsigned(11, 6);
  constant LAST_COEFF_ADDRESS_INDEX : unsigned(5 downto 0) := to_unsigned(8, 6);

begin

  addr <= unsigned(bram_addr(7 downto 2));

  u_shadow_buffer : entity work.shadow_buffer
    port map
    (
      rst       => rst_global,
      bram_clk  => bram_clk,
      bram_addr => bram_addr(7 downto 2),
      bram_we   => bram_we,
      bram_en   => bram_en,
      latch_en  => latch_en
    );

xpm_cdc_pulse_inst : xpm_cdc_pulse
    generic map (
      DEST_SYNC_FF   => 2,
      INIT_SYNC_FF   => 0,
      REG_OUTPUT     => 1,
      RST_USED       => 1,
      SIM_ASSERT_CHK => 0
    )
    port map (
      src_clk    => bram_clk,
      src_rst    => rst_global,
      src_pulse  => latch_en,
      dest_clk   => clk,
      dest_rst   => rst_10M,
      dest_pulse => latch_en_sync
    );

  process (bram_clk)
  begin
    if rising_edge(bram_clk) then
      if bram_rst = '1' or rst_global = '1' then
        bram_dout        <= (others => '0');
        r_coeff_register <= INIT_COEFF;
      else

        if bram_en = '1' then

          if addr <= LAST_COEFF_ADDRESS_INDEX then
            if bram_we = "1111" then
              r_coeff_register(to_integer(addr)) <= bram_din(31 downto 0);
            end if;
          end if;
          
          if addr <= LAST_COEFF_ADDRESS_INDEX then
            bram_dout <= r_coeff_register(to_integer(addr));
          elsif addr = OMEGA_ADDRESS_INDEX then
            bram_dout <= processor_data_register(0);
          elsif addr = VOLTAGE_DIAG_ADDRESS_INDEX then 
            bram_dout <= processor_data_register(1);
          elsif addr = CURRENT_DIAG_ADDRESS_INDEX then 
            bram_dout <= processor_data_register(2);
          else
            bram_dout <= (others => '1');
          end if;

        end if;
      end if;
    end if;
  end process;

  process (clk)
  begin
    if rising_edge(clk) then
      if rst_10M = '1' then
        coeff_register <= INIT_COEFF;
      else
        if latch_en_sync = '1' then
          coeff_register <= r_coeff_register;
        end if;
      end if;
    end if;
  end process;

end Behavioral;
