library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity inverter_controller is
  port (
    clk                : in std_logic;
    rst                : in std_logic;
    ce                 : in std_logic;
    btn_run_inverter   : in std_logic;
    btn_hard_fault_rst : in std_logic;
    btn_GRID_ON        : in std_logic;
    phase              : in signed(31 downto 0);
    output_current_off : in std_logic;
    grid_hard_fault    : in std_logic;
    grid_soft_fault    : in std_logic;
    dc_error_uv        : in std_logic;
    dc_error_ov        : in std_logic;
    pwm_enable         : out std_logic;
    controller_active  : out std_logic;
    grid_relay         : out std_logic;
    dc_relay           : out std_logic;
    precharge_relay    : out std_logic;
    grid_voltage_sync  : out std_logic;
    soft_power_off     : out std_logic
  );
end inverter_controller;

architecture Behavioral of inverter_controller is

  type machine_st is (FAULT_LATCH, IDLE, PRE_SYNC, RELAY_SETTLE, RUNNING, SOFT_SHUTDOWN);
  signal state : machine_st := FAULT_LATCH;

  signal timer_tick  : std_logic             := '0';
  signal timer_count : unsigned(15 downto 0) := (others => '0');
  signal delay_count : unsigned(15 downto 0) := (others => '0');

  signal latch_after_stop : std_logic := '0';
  signal hard_fault_now   : std_logic;

  signal pwm_en_reg     : std_logic := '0';
  signal ctrl_act_reg   : std_logic := '0';
  signal grid_relay_reg : std_logic := '0';
  signal dc_relay_reg   : std_logic := '0';
  signal precharge_reg  : std_logic := '0';

begin

  hard_fault_now <= rst or grid_hard_fault or dc_error_ov;

  pwm_enable        <= pwm_en_reg and (not hard_fault_now);
  controller_active <= ctrl_act_reg and (not hard_fault_now);
  grid_relay        <= grid_relay_reg and (not hard_fault_now);
  dc_relay          <= dc_relay_reg and (not hard_fault_now);
  precharge_relay   <= precharge_reg and (not hard_fault_now);

  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        timer_tick  <= '0';
        timer_count <= (others => '0');
      elsif ce = '1' then
        if timer_count < to_unsigned(49, 16) then
          timer_tick  <= '0';
          timer_count <= timer_count + 1;
        else
          timer_tick  <= '1';
          timer_count <= (others => '0');
        end if;
      end if;
    end if;
  end process;

  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        state             <= IDLE;
        pwm_en_reg        <= '0';
        ctrl_act_reg      <= '0';
        grid_relay_reg    <= '0';
        dc_relay_reg      <= '0';
        precharge_reg     <= '0';
        grid_voltage_sync <= '0';
        soft_power_off    <= '0';
        latch_after_stop  <= '0';
        delay_count       <= (others => '0');
      else
        if hard_fault_now = '1' then
          state             <= FAULT_LATCH;
          pwm_en_reg        <= '0';
          ctrl_act_reg      <= '0';
          grid_relay_reg    <= '0';
          dc_relay_reg      <= '0';
          precharge_reg     <= '0';
          grid_voltage_sync <= '0';
          soft_power_off    <= '0';
          latch_after_stop  <= '0';
          delay_count       <= (others => '0');

        elsif ce = '1' then
          case state is

            when FAULT_LATCH =>
              pwm_en_reg        <= '0';
              ctrl_act_reg      <= '0';
              grid_relay_reg    <= '0';
              dc_relay_reg      <= '0';
              precharge_reg     <= '0';
              grid_voltage_sync <= '0';
              soft_power_off    <= '0';
              delay_count       <= (others => '0');

              if btn_hard_fault_rst = '1' and btn_run_inverter = '0' and grid_hard_fault = '0' and dc_error_ov = '0' and grid_soft_fault = '0' then
                state <= IDLE;
              end if;

            when IDLE =>
              pwm_en_reg        <= '0';
              ctrl_act_reg      <= '0';
              grid_relay_reg    <= '0';
              grid_voltage_sync <= '0';
              soft_power_off    <= '0';
              latch_after_stop  <= '0';
              dc_relay_reg      <= '1';

              if dc_error_uv = '1' then
                precharge_reg <= '0';
                delay_count   <= (others => '0');
              else
                precharge_reg <= '1';
                if delay_count < to_unsigned(5, 16) then
                  if timer_tick = '1' then
                    delay_count <= delay_count + 1;
                  end if;
                else
                  if grid_soft_fault = '0' and btn_run_inverter = '1' and phase = 0 then
                    delay_count <= (others => '0');
                    state       <= PRE_SYNC;
                  end if;
                end if;
              end if;

            when PRE_SYNC =>
              pwm_en_reg        <= '1';
              ctrl_act_reg      <= '0';
              grid_relay_reg    <= '0';
              grid_voltage_sync <= '1';
              soft_power_off    <= '0';

              if grid_soft_fault = '1' then
                delay_count <= (others => '0');
                state       <= FAULT_LATCH;
              elsif dc_error_uv = '1' or btn_run_inverter = '0' then
                delay_count <= (others => '0');
                state       <= IDLE;
              else
                if delay_count < to_unsigned(10, 16) then
                  if timer_tick = '1' then
                    delay_count <= delay_count + 1;
                  end if;
                elsif btn_GRID_ON = '1' then
                  delay_count <= (others => '0');
                  state       <= RELAY_SETTLE;
                end if;
              end if;

            when RELAY_SETTLE =>
              pwm_en_reg        <= '1';
              ctrl_act_reg      <= '0';
              grid_relay_reg    <= '1';
              grid_voltage_sync <= '1';
              soft_power_off    <= '0';

              if grid_soft_fault = '1' then
                delay_count      <= (others => '0');
                latch_after_stop <= '1';
                state            <= SOFT_SHUTDOWN;
              elsif dc_error_uv = '1' or btn_run_inverter = '0' or btn_GRID_ON = '0' then
                delay_count      <= (others => '0');
                latch_after_stop <= '0';
                state            <= SOFT_SHUTDOWN;
              else
                if delay_count < to_unsigned(17, 16) then
                  if timer_tick = '1' then
                    delay_count <= delay_count + 1;
                  end if;
                else
                  delay_count <= (others => '0');
                  state       <= RUNNING;
                end if;
              end if;

            when RUNNING =>
              pwm_en_reg        <= '1';
              ctrl_act_reg      <= '1';
              grid_relay_reg    <= '1';
              grid_voltage_sync <= '0';
              soft_power_off    <= '0';
              delay_count       <= (others => '0');

              if grid_soft_fault = '1' then
                latch_after_stop <= '1';
                state            <= SOFT_SHUTDOWN;
              elsif dc_error_uv = '1' or btn_run_inverter = '0' or btn_GRID_ON = '0' then
                latch_after_stop <= '0';
                state            <= SOFT_SHUTDOWN;
              end if;

            when SOFT_SHUTDOWN =>
              soft_power_off <= '1';

              if output_current_off = '1' then
                grid_relay_reg    <= '0';
                ctrl_act_reg      <= '1';
                grid_voltage_sync <= '0';
                pwm_en_reg        <= '1';

                if delay_count < to_unsigned(12, 16) then
                  if timer_tick = '1' then
                    delay_count <= delay_count + 1;
                  end if;
                else
                  pwm_en_reg        <= '0';
                  grid_voltage_sync <= '0';
                  delay_count       <= (others => '0');
                  if latch_after_stop = '1' then
                    state <= FAULT_LATCH;
                  else
                    state <= IDLE;
                  end if;
                end if;
              else
                pwm_en_reg        <= '1';
                ctrl_act_reg      <= '1';
                grid_relay_reg    <= '1';
                grid_voltage_sync <= '0';
                delay_count       <= (others => '0');
              end if;

          end case;
        end if;
      end if;
    end if;
  end process;

end Behavioral;