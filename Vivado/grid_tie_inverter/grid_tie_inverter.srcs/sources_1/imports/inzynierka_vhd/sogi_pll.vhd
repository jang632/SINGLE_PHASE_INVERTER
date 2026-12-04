library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sogi_pll is
  port (
    clk      : in std_logic;
    rst      : in std_logic;
    ce       : in std_logic;
    v        : in signed(31 downto 0); -- fixed point 28
    qv       : in signed(31 downto 0);
    v_grid   : in signed(15 downto 0);
    omega    : out signed(31 downto 0); -- fixed point 20
    phase    : out signed(31 downto 0); -- fixed point 28
    error    : out signed(31 downto 0)
  );
end sogi_pll;

architecture Behavioral of sogi_pll is

  -- signal v  : signed(31 downto 0); -- fixed point 28
  -- signal qv : signed(31 downto 0); -- fixed point 28

begin

  inst_pll : entity work.pll
    port map
    (
      clk   => clk,
      rst   => rst,
      ce    => ce,
      v     => v, -- fixed point 28
      qv    => qv, -- fixed point 28
      error => error, -- fixed point 24
      phase => phase -- fixed point 28
    );

  inst_fll : entity work.fll
    port map
    (
      clk   => clk,
      rst   => rst,
      ce    => ce,
      v     => v, -- fixed point 28
      qv    => qv, -- fixed point 28
      v_n   => v_grid, -- fixed point 6
      omega => omega -- fixed point 21
    );

end Behavioral;
