library IEEE;
use IEEE.STD_LOGIC_1164.all;
use IEEE.NUMERIC_STD.all;

entity adc_sampling_scheduler is
  generic (
    MAX_COUNT : signed(15 downto 0);
    MIN_COUNT : signed(15 downto 0)
  );
  port (
    clk          : in std_logic;
    rst          : in std_logic;
    counter      : in signed(15 downto 0);
    v_ref        : in signed(15 downto 0);
    calc_trigger : out std_logic;
    adc_trigger  : out std_logic
  );
end adc_sampling_scheduler;

architecture Behavioral of adc_sampling_scheduler is

  signal trigger_mode             : std_logic; -- when '1' then adc acitve on counter = 0, else counter = max
  signal adc_pulse_gen            : std_logic;
  signal calc_pulse_gen           : std_logic;
  signal adc_count                : unsigned(5 downto 0);
  signal calc_count               : unsigned(5 downto 0);
  constant TRIGGER_MODE_THRESHOLD : signed(15 downto 0) := to_signed(1000, 16);

begin

  trigger_mode <= '1' when v_ref > TRIGGER_MODE_THRESHOLD or v_ref <- TRIGGER_MODE_THRESHOLD
    else
    '0';

  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        adc_pulse_gen  <= '0';
        calc_pulse_gen <= '0';
        calc_trigger   <= '0';
      else

        adc_pulse_gen  <= '0';
        calc_trigger <= '0';

        if counter = MAX_COUNT or counter = MIN_COUNT then
          adc_pulse_gen <= '1';
        end if;

        if counter = 0 then
          calc_trigger <= '1';
        end if;

      end if;
    end if;
  end process;

  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        adc_count    <= (others => '0');
        calc_count   <= (others => '0');
        adc_trigger  <= '0';
      else
        if adc_pulse_gen = '1' then
          adc_count   <= (others => '0');
        end if;

        if adc_count < 9 then
          adc_count   <= adc_count + 1;
          adc_trigger <= '1';
        else
          adc_trigger <= '0';
        end if;

      end if;
    end if;
  end process;

end Behavioral;
