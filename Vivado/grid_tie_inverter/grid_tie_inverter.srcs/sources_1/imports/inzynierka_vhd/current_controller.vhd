library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

library work;
use work.pkg.all;

entity current_controller is
  port (
    clk                : in  std_logic;
    rst                : in  std_logic;
    ce                 : in  std_logic;
    soft_power_off     : in  std_logic;
    grid_voltage_sync  : in  std_logic;
    theta              : in  signed(31 downto 0);
    i_ref              : in  signed(15 downto 0);
    v_dc               : in  signed(15 downto 0);
    v_ref              : in  signed(31 downto 0);
    v_grid             : in  signed(15 downto 0);
    i_meas             : in  signed(15 downto 0);
    i_cap              : in  signed(15 downto 0);
    v_out              : out signed(47 downto 0);
    output_current_off : out std_logic
  );
end entity current_controller;

architecture Behavioral of current_controller is

  signal i_ref_sliced : signed(15 downto 0);

  constant I_REF_STEP : signed(31 downto 0) := to_signed(1, 32);

  signal i_ref_ramped : signed(31 downto 0);
  signal sin_val      : signed(15 downto 0);

begin

  u_cordic_sin_cos : entity work.cordic_sin_cos
    generic map(
      ITERATIONS => 16,
      WIDTH      => 16,
      OUT_FP     => 14
    )
    port map
    (
      clk       => clk,
      reset     => rst,
      ce        => ce,
      theta     => theta,
      sin_value => sin_val,
      cos_value => open
    );

  u_inner_current_loop : entity work.inner_current_loop
    port map
    (
      clk               => clk,
      rst               => rst,
      ce                => ce,
      grid_voltage_sync => grid_voltage_sync,
      i_ref             => i_ref_sliced,
      i_meas            => i_meas,
      i_cap             => i_cap,
      v_grid            => v_grid,
      v_out             => v_out
    );

  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        i_ref_ramped       <= (others => '0');
        output_current_off <= '0';
      elsif ce = '1' then
      
        if soft_power_off = '0' then
          output_current_off <= '0';
          if i_ref_ramped < resize(i_ref,32) then
            i_ref_ramped <= i_ref_ramped + I_REF_STEP;
          elsif i_ref_ramped > resize(i_ref,32) then
            i_ref_ramped <= i_ref_ramped - I_REF_STEP;
          else
            i_ref_ramped <= resize(i_ref,32);
          end if;
        else
          if i_ref_ramped > 0 then
            i_ref_ramped       <= i_ref_ramped - I_REF_STEP;
            output_current_off <= '0';
          else
            i_ref_ramped       <= (others => '0');
            output_current_off <= '1';
          end if;
        end if;
        
        if grid_voltage_sync = '1' then 
          i_ref_ramped       <= (others => '0');
        end if;  
        
      end if;
    end if;
  end process;

  process (clk)
    variable i_ref_mult : signed(47 downto 0);
  begin
    if rising_edge(clk) then
      if rst = '1' or grid_voltage_sync = '1' then
        i_ref_sliced <= (others => '0');
        i_ref_mult   := (others => '0');
      elsif ce = '1' then
        i_ref_mult   := shift_left(i_ref_ramped * sin_val, 18);
        i_ref_sliced <= i_ref_mult(47 downto 32);
      end if;
    end if;
  end process;

end architecture Behavioral;