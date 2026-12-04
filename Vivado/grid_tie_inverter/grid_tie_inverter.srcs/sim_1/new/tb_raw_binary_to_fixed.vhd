library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.finish;

entity tb_raw_binary_to_fixed_point is
end entity tb_raw_binary_to_fixed_point;

architecture sim of tb_raw_binary_to_fixed_point is

  constant CLK_PERIOD : time := 10 ns;

  signal clk : std_logic := '0';
  signal rst : std_logic := '1';

  -- =========================================================================
  -- TOR 1: NAPIĘCIE V_DC (ADC: 0..10.24V, dzielnik 8:1, OFFSET = 0, format Q8.8)
  -- =========================================================================
  signal vdc_raw_binary : std_logic_vector(15 downto 0) := x"0000";
  signal vdc_data_out   : signed(15 downto 0);
  signal vdc_ideal_out  : signed(15 downto 0) := (others => '0'); -- Porównuj z vdc_data_out

  -- =========================================================================
  -- TOR 2: NAPIĘCIE V_GRID (ADC: 0..5.12V, 2.5V=0V -> OFFSET=32000, dzielnik 16:1, format Q8.8)
  -- =========================================================================
  signal vgrid_raw_binary : std_logic_vector(15 downto 0) := std_logic_vector(to_unsigned(32000, 16));
  signal vgrid_data_out   : signed(15 downto 0);
  signal vgrid_ideal_out  : signed(15 downto 0) := (others => '0'); -- Porównuj z vgrid_data_out

begin

  -- Instancja 1: Pomiar V_DC
  uut_vdc : entity work.raw_binary_to_fixed_point
    generic map (
      FIXED_POINT       => 8,     -- Format Q8.8 (mnożnik 2^8 = 256)
      SYMMETRICAL_RANGE => '0',   -- Zakres unipolarny 0..10.24 V
      ADC_RANGE         => 10.24, -- Zakres przetwornika ADS8688
      MULTIPLIER        => 8.0,   -- Dzielnik napięcia 8:1
      OFFSET            => 0,      -- 0 V = kod 0
      SHIFT             => 2
    )
    port map (
      clk        => clk,
      rst        => rst,
      raw_binary => vdc_raw_binary,
      data_out   => vdc_data_out
    );

  -- Instancja 2: Pomiar V_GRID (oscylacja wokół 2.50 V w zakresie 0..5.12 V, dzielnik 16:1)
  uut_vgrid : entity work.raw_binary_to_fixed_point
    generic map (
      FIXED_POINT       => 10,     -- Format Q8.8 (mnożnik 2^8 = 256)
      SYMMETRICAL_RANGE => '1',   -- Zakres z offsetem środkowym (0..5.12 V wokół 2.50 V)
      ADC_RANGE         => 5.12,  -- Zakres przetwornika ADS8688
      MULTIPLIER        => 16.0,  -- Dzielnik napięcia 16:1 (1 V na ADC = 16 V w sieci)
      OFFSET            => 32000,  -- 2.50 V (0 V AC) = kod 32000
      SHIFT             => 2
    )
    port map (
      clk        => clk,
      rst        => rst,
      raw_binary => vgrid_raw_binary,
      data_out   => vgrid_data_out
    );

  -- Zegar 100 MHz
  clk <= not clk after CLK_PERIOD / 2;

  stim_proc : process
  begin
    rst <= '1';
    wait for 50 ns;
    wait until rising_edge(clk);
    rst <= '0';

    -- =======================================================================
    -- KROK 1: Wartości zerowe (0 V na DC-Linku, 0 V w sieci AC)
    -- =======================================================================
    vdc_raw_binary   <= std_logic_vector(to_unsigned(0, 16));     -- Pin ADC = 0.0000 V -> V_DC   =   0.0 V
    vdc_ideal_out    <= to_signed(0, 16);                         -- 0.0 V * 256 = 0

    vgrid_raw_binary <= std_logic_vector(to_unsigned(32000, 16)); -- Pin ADC = 2.5000 V -> V_GRID =   0.0 V
    vgrid_ideal_out  <= to_signed(0, 16);                         -- 0.0 V * 256 = 0
    wait for 100 ns;
    wait until rising_edge(clk);

    -- =======================================================================
    -- KROK 2: V_DC = 12.0 V, V_GRID = +16.0 V
    -- =======================================================================
    vdc_raw_binary   <= std_logic_vector(to_unsigned(9600, 16));  -- Pin ADC = 1.5000 V -> V_DC   = +12.0 V
    vdc_ideal_out    <= to_signed(3072, 16);                      -- 12.0 V * 256 = 3072

    vgrid_raw_binary <= std_logic_vector(to_unsigned(44800, 16)); -- Pin ADC = 3.5000 V -> V_GRID = +16.0 V
    vgrid_ideal_out  <= to_signed(4096, 16);                      -- +16.0 V * 256 = 4096
    wait for 100 ns;
    wait until rising_edge(clk);

    -- =======================================================================
    -- KROK 3: V_DC = 24.0 V, V_GRID = -16.0 V
    -- =======================================================================
    vdc_raw_binary   <= std_logic_vector(to_unsigned(19200, 16)); -- Pin ADC = 3.0000 V -> V_DC   = +24.0 V
    vdc_ideal_out    <= to_signed(6144, 16);                      -- 24.0 V * 256 = 6144

    vgrid_raw_binary <= std_logic_vector(to_unsigned(19200, 16)); -- Pin ADC = 1.5000 V -> V_GRID = -16.0 V
    vgrid_ideal_out  <= to_signed(-4096, 16);                     -- -16.0 V * 256 = -4096
    wait for 100 ns;
    wait until rising_edge(clk);

    -- =======================================================================
    -- KROK 4: V_DC = 48.0 V (nominalne), V_GRID = +32.0 V
    -- =======================================================================
    vdc_raw_binary   <= std_logic_vector(to_unsigned(38400, 16)); -- Pin ADC = 6.0000 V -> V_DC   = +48.0 V
    vdc_ideal_out    <= to_signed(12288, 16);                     -- 48.0 V * 256 = 12288

    vgrid_raw_binary <= std_logic_vector(to_unsigned(57600, 16)); -- Pin ADC = 4.5000 V -> V_GRID = +32.0 V
    vgrid_ideal_out  <= to_signed(8192, 16);                      -- +32.0 V * 256 = 8192
    wait for 100 ns;
    wait until rising_edge(clk);

    -- =======================================================================
    -- KROK 5: V_DC = 60.0 V, V_GRID = -32.0 V
    -- =======================================================================
    vdc_raw_binary   <= std_logic_vector(to_unsigned(48000, 16)); -- Pin ADC = 7.5000 V -> V_DC   = +60.0 V
    vdc_ideal_out    <= to_signed(15360, 16);                     -- 60.0 V * 256 = 15360

    vgrid_raw_binary <= std_logic_vector(to_unsigned(6400, 16));  -- Pin ADC = 0.5000 V -> V_GRID = -32.0 V
    vgrid_ideal_out  <= to_signed(-8192, 16);                     -- -32.0 V * 256 = -8192
    wait for 100 ns;
    wait until rising_edge(clk);

    -- =======================================================================
    -- KROK 6: V_DC = 80.0 V (max), V_GRID = +39.0 V (dodatnia amplituda sieci)
    -- =======================================================================
    vdc_raw_binary   <= std_logic_vector(to_unsigned(64000, 16)); -- Pin ADC = 10.000 V -> V_DC   = +80.0 V
    vdc_ideal_out    <= to_signed(20480, 16);                     -- 80.0 V * 256 = 20480

    vgrid_raw_binary <= std_logic_vector(to_unsigned(63200, 16)); -- Pin ADC = 4.9375 V -> V_GRID = +39.0 V
    vgrid_ideal_out  <= to_signed(9984, 16);                      -- +39.0 V * 256 = 9984
    wait for 100 ns;
    wait until rising_edge(clk);

    -- =======================================================================
    -- KROK 7: V_GRID = -39.0 V (ujemna amplituda sieci) oraz -40.0 V (0.00V na ADC)
    -- =======================================================================
    vgrid_raw_binary <= std_logic_vector(to_unsigned(800, 16));   -- Pin ADC = 0.0625 V -> V_GRID = -39.0 V
    vgrid_ideal_out  <= to_signed(-9984, 16);                     -- -39.0 V * 256 = -9984
    wait for 100 ns;
    wait until rising_edge(clk);

    vgrid_raw_binary <= std_logic_vector(to_unsigned(0, 16));     -- Pin ADC = 0.0000 V -> V_GRID = -40.0 V
    vgrid_ideal_out  <= to_signed(-10240, 16);                    -- -40.0 V * 256 = -10240
    wait for 100 ns;

    finish;
    wait;
  end process;

end architecture sim;