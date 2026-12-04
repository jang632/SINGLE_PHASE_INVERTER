--! PIT-RADWAR, RSS, Jan Grabowski <br>
--! Module Name: shadow_buffer - Behavioral <br>
--! Description: Moduł buforujący dane z magistrali BRAM, po zapełnieniu całego bufora wystawia flagę latch_en.

library IEEE;
use IEEE.STD_LOGIC_1164.all;
use IEEE.NUMERIC_STD.all;

entity shadow_buffer is
  generic (
    START_ADDRESS : integer := 0; --! Indeks pierwszego adresu w naszym rejestrze, aby sekwencja była poprawna.
    END_ADDRESS   : integer := 8  --! Indeks ostatniego adresu w naszym rejestrze, aby sekwencja była poprawna.
  );
  port (
    rst       : in std_logic; --! Reset synchroniczny aktywowany zerem.
    bram_clk  : in std_logic; --! Zegar interfejsu BRAM 50MHz.
    bram_addr : in std_logic_vector (5 downto 0); --! Numer adresu podzielony przez ilość bajtów.
    bram_we   : in std_logic_vector (3 downto 0); --! Szyna interfejsu BRAM odpowiadająca za zapis.
    bram_en   : in std_logic; --! Flaga "enable" dla całego interfejsu BRAM, ustawiana podczas operacji.
    latch_en  : out std_logic --! Flaga mówiąca o tym, że cały rejestr został poprawnie zapisany.
  );
end shadow_buffer;

architecture Behavioral of shadow_buffer is

  --! Następny spodziewany adres w sekwencji adresów wystawianych przez kontroler BRAM.
  signal expected_addr : unsigned(7 downto 0);

begin

  --! W procesie sprawdzane jest czy bufor został wypełniony w poprawnej sekwencji. W przypadku błędu sekwencja jest resetowana.
  buffer_write_seq_proc : process (bram_clk)
  begin
    if rising_edge(bram_clk) then
      if rst = '1' then
        latch_en      <= '0';
        expected_addr <= to_unsigned(START_ADDRESS, 8);
      else

        latch_en <= '0';

        if bram_we /= "0000" and bram_en = '1' then
          if unsigned(bram_addr) = START_ADDRESS then
            expected_addr <= to_unsigned(START_ADDRESS + 1, 8);
          elsif unsigned(bram_addr) = expected_addr then
            if expected_addr = END_ADDRESS then
              latch_en      <= '1';
              expected_addr <= to_unsigned(START_ADDRESS, 8);
            else
              expected_addr <= expected_addr + 1;
            end if;
          else
            expected_addr <= to_unsigned(START_ADDRESS, 8);
          end if;
        end if;

      end if;
    end if;
  end process;

end Behavioral;