library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity spwm is
  generic (
    WIDTH  : integer := 16
  );
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;
    counter : in  signed(WIDTH - 1 downto 0);
    v_ref   : in  signed(WIDTH - 1 downto 0);
    a_low   : out std_logic;
    a_high  : out std_logic;
    b_low   : out std_logic;
    b_high  : out std_logic
  );
end entity spwm;

architecture Behavioral of spwm is

  signal v_ref_pos   : signed(WIDTH - 1 downto 0) := (others => '0');
  signal v_ref_minus : signed(WIDTH - 1 downto 0) := (others => '0');
              
begin

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        v_ref_pos   <= (others => '0');
        v_ref_minus <= (others => '0');
      else
        if counter = to_signed(-2000,16) and v_ref > to_signed(-1800,16) and v_ref < to_signed(1800,16) then
            v_ref_pos   <= v_ref;
            v_ref_minus <= -v_ref;
        end if;
      end if;
    end if;
  end process;

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        a_low  <= '0';
        a_high <= '0';
      else
        if counter > v_ref_pos then
          a_high <= '1';
          a_low  <= '0';
        else
          a_high <= '0';
          a_low  <= '1';
        end if;
      end if;
    end if;
  end process;

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        b_low  <= '0';
        b_high <= '0';
      else
        if counter > v_ref_minus then
          b_high <= '1';
          b_low  <= '0';
        else
          b_high <= '0';
          b_low  <= '1';
        end if;
      end if;
    end if;
  end process;

end architecture Behavioral;