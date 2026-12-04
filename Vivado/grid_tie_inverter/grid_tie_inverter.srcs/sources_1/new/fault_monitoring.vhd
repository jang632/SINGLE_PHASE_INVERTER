library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity fault_monitoring is
  port(
    clk             : in  std_logic;
    rst             : in  std_logic;
    ce              : in  std_logic;
    i_meas          : in  signed(15 downto 0);
    v_dc            : in  signed(15 downto 0);
    pll_error       : in  signed(31 downto 0);
    v               : in  signed(31 downto 0);
    qv              : in  signed(31 downto 0);
    grid_hard_fault : out std_logic;
    grid_soft_fault : out std_logic;
    dc_error_uv     : out std_logic;
    dc_error_ov     : out std_logic
  );
end fault_monitoring;

architecture Behavioral of fault_monitoring is

  signal magnitude     : signed(31 downto 0);
  signal magnitude_raw : signed(31 downto 0);

  type pll_machine_t is (PLL_LOCKING, PLL_LOCKED);
  signal pll_state : pll_machine_t;

  signal ov1_flag, ov2_flag : std_logic;
  signal uv1_flag, uv2_flag : std_logic;
  signal pll_fault          : std_logic;
  signal oc_hard_flag       : std_logic;
  signal oc_soft_flag       : std_logic;

  signal count       : unsigned(15 downto 0);
  signal timer_count : unsigned(15 downto 0);
  signal timer_tick  : std_logic;

  signal ov1_count, uv1_count       : unsigned(15 downto 0);
  signal ov2_count, uv2_count       : unsigned(15 downto 0);
  signal vdc_uv_count, vdc_ov_count : unsigned(15 downto 0);
  signal oc_hard_cnt                : unsigned(3 downto 0);
  signal oc_soft_cnt                : unsigned(15 downto 0);

  constant FIXED_POINT : integer := 2**19;

  constant OV1_TRIP  : signed(31 downto 0) := to_signed(37 * FIXED_POINT, 32);
  constant OV1_RESET : signed(31 downto 0) := to_signed(36 * FIXED_POINT, 32);
  constant UV1_TRIP  : signed(31 downto 0) := to_signed(5 * FIXED_POINT, 32);
  constant UV1_RESET : signed(31 downto 0) := to_signed(4 * FIXED_POINT, 32);

  constant OV2_TRIP  : signed(31 downto 0) := to_signed(39 * FIXED_POINT, 32);
  constant OV2_RESET : signed(31 downto 0) := to_signed(38 * FIXED_POINT, 32);
  constant UV2_TRIP  : signed(31 downto 0) := to_signed(3 * FIXED_POINT, 32);
  constant UV2_RESET : signed(31 downto 0) := to_signed(2 * FIXED_POINT, 32);

  constant MAG_EMA   : signed(31 downto 0) := to_signed(34 * FIXED_POINT, 32);

  constant OC_HARD_TRIP  : signed(15 downto 0) := to_signed(8 * 2**10, 16);
  constant OC_HARD_RESET : signed(15 downto 0) := to_signed(6 * 2**10, 16);
  constant OC_SOFT_TRIP  : signed(15 downto 0) := to_signed(5 * 2**10, 16);

  constant VDC_TRIP_UV   : signed(15 downto 0) := shift_left(to_signed(42, 16), 8);
  constant VDC_RESET_UV  : signed(15 downto 0) := shift_left(to_signed(44, 16), 8);
  constant VDC_TRIP_OV   : signed(15 downto 0) := shift_left(to_signed(62, 16), 8);
  constant VDC_RESET_OV  : signed(15 downto 0) := shift_left(to_signed(56, 16), 8);

  constant VDC_UV_TICKS  : unsigned(15 downto 0) := to_unsigned(10, 16);
  constant VDC_OV_TICKS  : unsigned(15 downto 0) := to_unsigned(10, 16);

  constant PHASE_TRIP    : signed(31 downto 0) := x"000a3d71";
  constant PHASE_RESET   : signed(31 downto 0) := x"000f5c29";

begin

  u_cordic_mag : entity work.cordic_mag
    generic map ( ITERATIONS => 16 )
    port map (
      clk       => clk,
      reset     => rst,
      ce        => ce,
      x         => v,
      y         => qv,
      magnitude => magnitude_raw
    );

  u_ema_filter : entity work.ema_filter
    generic map (
      INIT     => MAG_EMA,
      STRENGTH => 7
    )
    port map (
      clk      => clk,
      reset    => rst,
      ce       => ce,
      data_in  => magnitude_raw,
      data_out => magnitude
    );

  process(clk)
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

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        oc_hard_flag <= '0';
        oc_hard_cnt  <= (others => '0');
        oc_soft_flag <= '0';
        oc_soft_cnt  <= (others => '0');
      elsif ce = '1' then
        if abs(i_meas) > OC_HARD_TRIP then
          if oc_hard_cnt < 3 then
            oc_hard_cnt <= oc_hard_cnt + 1;
          else
            oc_hard_flag <= '1';
          end if;
        elsif abs(i_meas) < OC_HARD_RESET then
          oc_hard_flag <= '0';
          if oc_hard_cnt > 0 then
            oc_hard_cnt <= oc_hard_cnt - 1;
          end if;
        end if;

        if abs(i_meas) > OC_SOFT_TRIP then
          if oc_soft_cnt < to_unsigned(1500, 16) then
            oc_soft_cnt <= oc_soft_cnt + 2;
          else
            oc_soft_flag <= '1';
          end if;
        else
          if oc_soft_cnt > 0 then
            oc_soft_cnt <= oc_soft_cnt - 1;
          else
            oc_soft_flag <= '0';
          end if;
        end if;
      end if;
    end if;
  end process;

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        dc_error_uv  <= '1';
        dc_error_ov  <= '0';
        vdc_uv_count <= VDC_UV_TICKS; -- start z pełnego wiaderka, żeby po resecie musiał odliczyć do 0
        vdc_ov_count <= (others => '0');
      elsif ce = '1' then

        if v_dc < VDC_TRIP_UV then
          if vdc_uv_count < VDC_UV_TICKS then
            if timer_tick = '1' then
              vdc_uv_count <= vdc_uv_count + 1;
            end if;
          else
            dc_error_uv <= '1';
          end if;
        elsif v_dc > VDC_RESET_UV then
          if vdc_uv_count > 0 then
            if timer_tick = '1' then
              vdc_uv_count <= vdc_uv_count - 1;
            end if;
          else
            dc_error_uv <= '0';
          end if;
        end if;

        if v_dc > VDC_TRIP_OV then
          if vdc_ov_count < VDC_OV_TICKS then
            if timer_tick = '1' then
              vdc_ov_count <= vdc_ov_count + 1;
            end if;
          else
            dc_error_ov <= '1';
          end if;
        elsif v_dc < VDC_RESET_OV then
          if vdc_ov_count > 0 then
            if timer_tick = '1' then
              vdc_ov_count <= vdc_ov_count - 1;
            end if;
          else
            dc_error_ov <= '0';
          end if;
        end if;
      end if;
    end if;
  end process;

  process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        pll_state <= PLL_LOCKING;
        pll_fault <= '1';
        count     <= (others => '0');
      elsif ce = '1' then
        case pll_state is
          when PLL_LOCKING =>
            pll_fault <= '1';
            if abs(pll_error) < PHASE_RESET then
              if count > to_unsigned(200, 16) then
                pll_state <= PLL_LOCKED;
                count     <= (others => '0');
              elsif timer_tick = '1' then
                count <= count + 1;
              end if;
            else
              count <= (others => '0');
            end if;

          when PLL_LOCKED =>
            pll_fault <= '0';
            if abs(pll_error) > PHASE_TRIP then
              if count > to_unsigned(20, 16) then
                pll_state <= PLL_LOCKING;
                count     <= (others => '0');
              elsif timer_tick = '1' then
                count <= count + 1;
              end if;
            else
              count <= (others => '0');
            end if;
        end case;
      end if;
    end if;
  end process;

process(clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        uv1_flag  <= '1';
        uv2_flag  <= '0';
        ov1_flag  <= '0';
        ov2_flag  <= '0';
        ov1_count <= (others => '0');
        ov2_count <= (others => '0');
        uv1_count <= to_unsigned(2000, 16);
        uv2_count <= (others => '0');
      elsif ce = '1' then
        if pll_fault = '0' then
          if magnitude > OV1_TRIP then
            if ov1_count < to_unsigned(2000, 16) then
              if timer_tick = '1' then ov1_count <= ov1_count + 1; end if;
            else
              ov1_flag <= '1';
            end if;
          elsif magnitude < OV1_RESET then
            if ov1_count > 0 then
              if timer_tick = '1' then ov1_count <= ov1_count - 1; end if;
            else
              ov1_flag <= '0';
            end if;
          end if;

          if magnitude > OV2_TRIP then
            if ov2_count < to_unsigned(10, 16) then
              if timer_tick = '1' then ov2_count <= ov2_count + 1; end if;
            else
              ov2_flag <= '1';
            end if;
          elsif magnitude < OV2_RESET then
            if ov2_count > 0 then
              if timer_tick = '1' then ov2_count <= ov2_count - 1; end if;
            else
              ov2_flag <= '0';
            end if;
          end if;

          if magnitude < UV1_TRIP then
            if uv1_count < to_unsigned(2000, 16) then
              if timer_tick = '1' then uv1_count <= uv1_count + 1; end if;
            else
              uv1_flag <= '1';
            end if;
          elsif magnitude > UV1_RESET then
            if uv1_count > 0 then
              if timer_tick = '1' then uv1_count <= uv1_count - 1; end if;
            else
              uv1_flag <= '0';
            end if;
          end if;

          if magnitude < UV2_TRIP then
            if uv2_count < to_unsigned(10, 16) then
              if timer_tick = '1' then uv2_count <= uv2_count + 1; end if;
            else
              uv2_flag <= '1';
            end if;
          elsif magnitude > UV2_RESET then
            if uv2_count > 0 then
              if timer_tick = '1' then uv2_count <= uv2_count - 1; end if;
            else
              uv2_flag <= '0';
            end if;
          end if;
        end if;
      end if;
    end if;
  end process;

  grid_hard_fault <= ov2_flag or uv2_flag or oc_hard_flag;
  grid_soft_fault <= '0' when (ov2_flag = '1' or uv2_flag = '1' or oc_hard_flag = '1') 
                     else (ov1_flag or uv1_flag or pll_fault or oc_soft_flag);

end Behavioral;