library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

use work.pkg.all;

entity raw_binary_to_fixed_point is
  generic (
    FIXED_POINT       : integer   := 8;
    SYMMETRICAL_RANGE : std_logic := '0';
    ADC_RANGE         : real      := 10.24;
    MULTIPLIER        : real      := 8.0;
    OFFSET            : integer   := 32000;
    SHIFT             : integer   := 4;
    INVERT            : std_logic := '1'
  );
  port (
    clk        : in std_logic;
    rst        : in std_logic;
    raw_binary : in std_logic_vector(15 downto 0);
    data_out   : out signed(15 downto 0)
  );
end raw_binary_to_fixed_point;

architecture Behavioral of raw_binary_to_fixed_point is

  constant normalization_factor : signed(17 downto 0) := to_signed(integer(MULTIPLIER * 2.0 ** FIXED_POINT * ADC_RANGE), 18); -- fp 16
  signal mult_reg               : signed(35 downto 0) := (others => '0');
  signal shift_reg              : signed(35 downto 0) := (others => '0');
  signal diff_reg               : signed(16 downto 0) := (others => '0');
begin

  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        data_out  <= (others => '0');
        mult_reg  <= (others => '0');
        shift_reg <= (others => '0');
        diff_reg  <= (others => '0');
      else
        if SYMMETRICAL_RANGE = '1' then
          diff_reg  <= signed('0' & raw_binary) - to_signed(OFFSET, 17);
          mult_reg  <= resize(diff_reg, 18) * normalization_factor;
          shift_reg <= shift_left(mult_reg, SHIFT);
          if INVERT = '1' then
            data_out  <= -shift_reg(35 downto 20);
          else
            data_out  <= shift_reg(35 downto 20);
          end if;
        else
          mult_reg  <= resize(signed('0' & raw_binary), 18) * normalization_factor;
          shift_reg <= shift_left(mult_reg, SHIFT);
          data_out  <= shift_reg(35 downto 20);
        end if;
      end if;
    end if;
  end process;

end Behavioral;