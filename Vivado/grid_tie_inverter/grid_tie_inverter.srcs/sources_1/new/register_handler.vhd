library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

use work.pkg.all;

entity register_handler is
  port (
    clk                     : in std_logic;
    rst                     : in std_logic;
    coeff_register          : in t_coeff_register_bank;
    omega                   : in signed(31 downto 0);
    vdc_filtered            : in signed(15 downto 0);
    v_grid                  : in signed(15 downto 0);
    i_meas                  : in signed(15 downto 0);
    i_cap                   : in signed(15 downto 0);
    b0_alpha                : out signed(31 downto 0); -- fixed point 28
    b1_alpha                : out signed(31 downto 0); -- fixed point 28
    b2_alpha                : out signed(31 downto 0); -- fixed point 28
    b0_beta                 : out signed(31 downto 0); -- fixed point 28
    b1_beta                 : out signed(31 downto 0); -- fixed point 28
    b2_beta                 : out signed(31 downto 0); -- fixed point 28
    a1                      : out signed(31 downto 0); -- fixed point 28
    a2                      : out signed(31 downto 0); -- fixed point 28
    norm                    : out signed(15 downto 0);
    i_ref                   : out signed(15 downto 0);
    processor_data_register : out t_processor_data_register_bank
  );

end register_handler;

architecture Behavioral of register_handler is

  constant OMEGA_INIT : signed(31 downto 0) := x"274518b4";

begin

  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        b0_alpha                   <= signed(INIT_COEFF(0));
        b1_alpha                   <= signed(INIT_COEFF(1));
        b2_alpha                   <= signed(INIT_COEFF(2));
        b0_beta                    <= signed(INIT_COEFF(3));
        b1_beta                    <= signed(INIT_COEFF(4));
        b2_beta                    <= signed(INIT_COEFF(5));
        a1                         <= signed(INIT_COEFF(6));
        a2                         <= signed(INIT_COEFF(7));
        i_ref                      <= (others => '0');
        norm                       <= to_signed(13333, 16); -- 52 in fp 8
        processor_data_register(0) <= std_logic_vector(OMEGA_INIT);
        processor_data_register(1) <= (others => '0');
        processor_data_register(2) <= (others => '0');
      else

        b0_alpha <= signed(coeff_register(0));
        b1_alpha <= signed(coeff_register(1));
        b2_alpha <= signed(coeff_register(2));
        b0_beta  <= signed(coeff_register(3));
        b1_beta  <= signed(coeff_register(4));
        b2_beta  <= signed(coeff_register(5));
        a1       <= signed(coeff_register(6));
        a2       <= signed(coeff_register(7));
        norm     <= signed(coeff_register(8)(15 downto 0));
        i_ref    <= signed(coeff_register(8)(31 downto 16));

        processor_data_register(0) <= std_logic_vector(omega);
        processor_data_register(1) <= std_logic_vector(vdc_filtered) & std_logic_vector(v_grid);
        processor_data_register(2) <= std_logic_vector(i_meas) & std_logic_vector(i_cap);
        
      end if;
    end if;
  end process;
end Behavioral;