library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

use work.pkg.all;

entity fifo_loader is
  port (
    rst : in std_logic;
    clk : in std_logic;

    new_sample   : in std_logic;
    omega        : in signed(31 downto 0);
    phase        : in signed(31 downto 0);
    v_grid       : in signed(15 downto 0);
    i_meas       : in signed(15 downto 0) := (others => '0');
    v_dc         : in signed(15 downto 0) := (others => '0');
    vdc_filtered : in signed(15 downto 0);

    data  : out std_logic_vector(127 downto 0);
    keep  : out std_logic_vector(15 downto 0);
    last  : out std_logic;
    ready : in std_logic;
    valid : out std_logic
  );
end fifo_loader;

architecture Behavioral of fifo_loader is

  type t_state is (IDLE, WAITING_FOR_SAMPLES, LOADING_DATA);

  type t_data_packet is record
    omega        : std_logic_vector(31 downto 0);
    phase        : std_logic_vector(31 downto 0);
    v_grid       : std_logic_vector(15 downto 0);
    i_meas       : std_logic_vector(15 downto 0);
    vdc_filtered : std_logic_vector(15 downto 0);
    v_dc         : std_logic_vector(15 downto 0);
  end record;

  signal data_packet : t_data_packet;
  signal state       : t_state;

  signal counter : unsigned(7 downto 0) := (others => '0');

begin

  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        counter <= (others => '0');
        data    <= (others => '0');
        keep    <= (others => '0');
        last    <= '0';
        valid   <= '0';
        state   <= IDLE;
      else
        case state is
          when IDLE =>
            valid   <= '0';
            last    <= '0';
            keep    <= x"FFFF";
            counter <= (others => '0');
            state   <= WAITING_FOR_SAMPLES;

          when WAITING_FOR_SAMPLES =>
            valid <= '0';
            last  <= '0';
            if new_sample = '1' then
              data_packet.omega        <= std_logic_vector(omega);
              data_packet.phase        <= std_logic_vector(phase);
              data_packet.v_grid       <= std_logic_vector(v_grid);
              data_packet.i_meas       <= std_logic_vector(i_meas);
              data_packet.vdc_filtered <= std_logic_vector(vdc_filtered);
              data_packet.v_dc         <= std_logic_vector(v_dc);
              state                    <= LOADING_DATA;
            end if;

          when LOADING_DATA =>
            if valid = '0' then
              if counter < 89 then
                valid <= '1';
                data  <= data_packet.v_dc & data_packet.vdc_filtered & data_packet.omega & data_packet.phase & data_packet.i_meas & data_packet.v_grid;
              else
                valid <= '1';
                last  <= '1';
                data  <= data_packet.v_dc & data_packet.vdc_filtered & data_packet.omega & data_packet.phase & data_packet.i_meas & data_packet.v_grid;
              end if;
            elsif valid = '1' then
              if ready = '1' then
                valid <= '0';
                last  <= '0';
                if counter = 89 then
                  counter <= (others => '0');
                else
                  counter <= counter + 1;
                end if;
                state <= WAITING_FOR_SAMPLES;
              end if;
            end if;
        end case;
      end if;
    end if;
  end process;
end Behavioral;