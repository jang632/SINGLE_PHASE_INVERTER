library IEEE;
use IEEE.STD_LOGIC_1164.all;
use IEEE.NUMERIC_STD.all;

package pkg is
  type t_array is array (natural range <>) of signed;
  type t_coeff_register_bank is array (0 to 8) of std_logic_vector(31 downto 0);
  type t_processor_data_register_bank is array (0 to 2) of std_logic_vector(31 downto 0);

  constant INIT_COEFF : t_coeff_register_bank := (
  0 => x"00048B5F",
  1 => x"00000000",
  2 => x"FFFB74A1",
  3 => x"000003A8",
  4 => x"0000074F",
  5 => x"000003A8",
  6 => x"1FF5B5DF",
  7 => x"F00913CE",
  8 => x"00000000"
  );

end package;

package body pkg is
end package body;