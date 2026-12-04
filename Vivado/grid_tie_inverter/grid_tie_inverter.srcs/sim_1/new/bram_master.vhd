library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

use work.pkg.all;

entity bram_master is
  port (
    clk           : in  std_logic;
    rst           : in  std_logic;
    write_request : in  std_logic;
    i_ref         : in  signed(15 downto 0) := (others => '0'); -- fixed point 10
    bram_clk      : out std_logic;
    bram_wrdata   : out std_logic_vector (31 downto 0);
    bram_rddata   : in  std_logic_vector (31 downto 0);
    bram_addr     : out std_logic_vector (13 downto 0);
    bram_we       : out std_logic_vector (3 downto 0);
    bram_en       : out std_logic;
    bram_rst      : out std_logic
  );
end bram_master;

architecture Behavioral of bram_master is

  type state_t is (IDLE, WRITE, READ);
  signal state                   : state_t;
  signal i_addr                  : unsigned(13 downto 0);
  signal prev_addr               : unsigned(13 downto 0);
  signal coeff_register          : t_coeff_register_bank;
  signal processor_data_register : t_processor_data_register_bank;
  signal write_req_d             : std_logic := '0';

  constant Ts          : real    := 1.0 / 50000.0;
  constant SOGI_K_VAL  : real    := 0.25 * sqrt(2.0);
  constant COEFF_WIDTH : integer := 32;

begin

  bram_addr <= std_logic_vector(i_addr);
  bram_clk  <= clk;
  bram_rst  <= rst;

  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        bram_wrdata             <= (others => '0');
        processor_data_register <= (others => (others => '0'));
        bram_en                 <= '0';
        i_addr                  <= to_unsigned(36, 14);
        bram_we                 <= "0000";
        prev_addr               <= to_unsigned(36, 14);
        write_req_d             <= '0';
        state                   <= IDLE;

      else
        prev_addr   <= i_addr;
        write_req_d <= write_request;

        case state is
          when IDLE =>
            bram_en <= '1';
            bram_we <= "0000";
            i_addr  <= to_unsigned(36, 14);
            state   <= READ;

          when WRITE =>
            bram_en <= '1';

            -- Zapis 9 rejestrów coeff_register(0..8) pod adresy 0, 4, 8, 12, 16, 20, 24, 28, 32
            if i_addr < 32 then
              bram_wrdata <= coeff_register(to_integer(i_addr(5 downto 2)) + 1);
              bram_we     <= "1111";
              i_addr      <= i_addr + 4;
            else
              -- Koniec zapisu po wystawieniu adresu 32 (coeff_register(8)), powrót do odczytu od adresu 36
              bram_wrdata <= (others => '0');
              bram_we     <= "0000";
              i_addr      <= to_unsigned(36, 14);
              state       <= READ;
            end if;

          when READ =>
            bram_en <= '1';

            -- Reagujemy tylko na zbocze narastające write_request (1 zapis na żądanie, tak jak w DMA ISR w Vitisie!)
            if write_request = '1' and write_req_d = '0' then
              state       <= WRITE;
              i_addr      <= (others => '0');
              bram_we     <= "1111";
              bram_wrdata <= coeff_register(0);
            else
              -- Cykliczny odczyt 3 rejestrów:
              -- Uwaga: bram_controller ma 1 takt opóźnienia, więc gdy prev_addr = 40, na bram_rddata są dane z adresu 36!
              if i_addr = 36 then
                i_addr <= to_unsigned(40, 14);
                if prev_addr = 44 then
                  processor_data_register(2) <= bram_rddata; -- odebrane z 44
                end if;
              elsif i_addr = 40 then
                i_addr                     <= to_unsigned(44, 14);
                processor_data_register(0) <= bram_rddata;   -- odebrane z 36 (omega)
              elsif i_addr = 44 then
                i_addr                     <= to_unsigned(36, 14);
                processor_data_register(1) <= bram_rddata;   -- odebrane z 40 (vdc & v_grid)
              else
                i_addr <= to_unsigned(36, 14);
              end if;
            end if;

          when others =>
            state <= IDLE;

        end case;
      end if;
    end if;
  end process;

  -- Proces przeliczający współczynniki oraz pakujący i_ref i norm do coeff_register(8)
  process (clk)
    variable w0                              : real;
    variable K_val                           : real := SOGI_K_VAL;
    variable x, y, D, inv_D, ky              : real;
    variable v_b0_alpha, v_b2_alpha          : real;
    variable v_b0_beta, v_b1_beta, v_b2_beta : real;
    variable v_a1, v_a2                      : real;
    constant SCALE_Q28                       : real := 2.0 ** 28;
    variable norm_factor                     : real;
    variable norm_s16                        : signed(15 downto 0);
  begin
    if rising_edge(clk) then
      if rst = '1' then
        coeff_register <= INIT_COEFF;
      else
        w0 := real(to_integer(signed(processor_data_register(0)))) / 2.0 ** 21;

        if w0 < 100.0 or w0 > 600.0 then
          w0 := 2.0 * math_pi * 50.0;
        end if;

        x     := 2.0 * K_val * w0 * Ts;
        y     := (w0 * Ts) ** 2;
        D     := 4.0 + x + y;
        inv_D := 1.0 / D;
        ky    := K_val * y;

        v_b0_alpha := x * inv_D;
        v_b2_alpha := -x * inv_D;
        v_b0_beta  := ky * inv_D;
        v_b1_beta  := 2.0 * ky * inv_D;
        v_b2_beta  := ky * inv_D;
        v_a1       := (8.0 - 2.0 * y) * inv_D;
        v_a2       := -(4.0 - x + y) * inv_D;

        coeff_register(0) <= std_logic_vector(to_signed(integer(v_b0_alpha * SCALE_Q28), 32));
        coeff_register(1) <= std_logic_vector(to_signed(integer(0.0), 32));
        coeff_register(2) <= std_logic_vector(to_signed(integer(v_b2_alpha * SCALE_Q28), 32));
        coeff_register(3) <= std_logic_vector(to_signed(integer(v_b0_beta * SCALE_Q28), 32));
        coeff_register(4) <= std_logic_vector(to_signed(integer(v_b1_beta * SCALE_Q28), 32));
        coeff_register(5) <= std_logic_vector(to_signed(integer(v_b2_beta * SCALE_Q28), 32));
        coeff_register(6) <= std_logic_vector(to_signed(integer(v_a1 * SCALE_Q28), 32));
        coeff_register(7) <= std_logic_vector(to_signed(integer(v_a2 * SCALE_Q28), 32));

        if to_integer(signed(processor_data_register(1)(31 downto 16))) < 256 then
          norm_factor := 512000.0 / 256.0;
        else
          norm_factor := 512000.0 / real(to_integer(signed(processor_data_register(1)(31 downto 16))));
        end if;

        norm_s16 := to_signed(integer(2.0 ** 8 * norm_factor), 16);

        -- Starsze 16 bitów (31 downto 16): i_ref, młodsze 16 bitów (15 downto 0): norm
        coeff_register(8) <= std_logic_vector(i_ref) & std_logic_vector(norm_s16);
      end if;
    end if;
  end process;

end Behavioral;