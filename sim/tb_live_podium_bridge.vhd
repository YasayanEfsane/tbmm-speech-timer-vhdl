--------------------------------------------------------------------------------
-- Design Name  : TBMM Speech Timer Interactive GHDL Co-Simulation Bridge
-- Module Name  : tb_live_podium_bridge
-- Standard     : IEEE VHDL-2008 (for std.textio.flush on interactive pipes)
-- Description  :
--   Interactive simulation bridge wrapping the unmodified synthesizable
--   tbmm_speech_timer RTL (CLK_FREQ => 4). Reads control commands from stdin:
--     <rst> <start> <pause> <stop> <ext_time> <cycles>
--   or 'Q' to quit, drives the DUT clock, and flushes live output state to
--   stdout so sim/live_podium_ghdl.py provides a real VHDL-driven web podium.
--------------------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use STD.TEXTIO.ALL;

entity tb_live_podium_bridge is
end entity tb_live_podium_bridge;

architecture sim of tb_live_podium_bridge is

    constant CLK_FREQ_SIM : integer := 4;

    signal clk          : std_logic := '0';
    signal rst          : std_logic := '1';
    signal start        : std_logic := '0';
    signal pause        : std_logic := '0';
    signal stop         : std_logic := '0';
    signal ext_time     : std_logic := '0';
    signal mic_on       : std_logic;
    signal warn_out     : std_logic;
    signal led_5m       : std_logic;
    signal led_30s      : std_logic;
    signal led_ext      : std_logic;
    signal led_paused   : std_logic;
    signal bcd_min_tens : std_logic_vector(3 downto 0);
    signal bcd_min_ones : std_logic_vector(3 downto 0);
    signal bcd_sec_tens : std_logic_vector(3 downto 0);
    signal bcd_sec_ones : std_logic_vector(3 downto 0);

    function sl_to_int(s : std_logic) return integer is
    begin
        if s = '1' then
            return 1;
        else
            return 0;
        end if;
    end function sl_to_int;

    function int_to_sl(v : integer) return std_logic is
    begin
        if v /= 0 then
            return '1';
        else
            return '0';
        end if;
    end function int_to_sl;

begin

    uut : entity work.tbmm_speech_timer
        generic map (
            CLK_FREQ => CLK_FREQ_SIM
        )
        port map (
            clk          => clk,
            rst          => rst,
            start        => start,
            pause        => pause,
            stop         => stop,
            ext_time     => ext_time,
            mic_on       => mic_on,
            warn_out     => warn_out,
            led_5m       => led_5m,
            led_30s      => led_30s,
            led_ext      => led_ext,
            led_paused   => led_paused,
            bcd_min_tens => bcd_min_tens,
            bcd_min_ones => bcd_min_ones,
            bcd_sec_tens => bcd_sec_tens,
            bcd_sec_ones => bcd_sec_ones
        );

    p_bridge : process
        variable in_line   : line;
        variable out_line  : line;
        variable v_rst     : integer;
        variable v_start   : integer;
        variable v_pause   : integer;
        variable v_stop    : integer;
        variable v_ext     : integer;
        variable v_cycles  : integer;
        variable cycle_cnt : integer := 0;
        variable mt, mo, st, so : integer;
    begin
        -- Allow initial delta-cycle elaboration to settle
        wait for 1 ns;

        while not endfile(input) loop
            readline(input, in_line);
            if in_line = null or in_line'length = 0 then
                next;
            end if;

            if in_line(in_line'left) = 'Q' or in_line(in_line'left) = 'q' then
                exit;
            end if;

            read(in_line, v_rst);
            read(in_line, v_start);
            read(in_line, v_pause);
            read(in_line, v_stop);
            read(in_line, v_ext);
            read(in_line, v_cycles);

            rst      <= int_to_sl(v_rst);
            start    <= int_to_sl(v_start);
            pause    <= int_to_sl(v_pause);
            stop     <= int_to_sl(v_stop);
            ext_time <= int_to_sl(v_ext);
            wait for 1 ns;

            if v_cycles > 0 then
                for i in 1 to v_cycles loop
                    clk <= '1';
                    wait for 5 ns;
                    clk <= '0';
                    wait for 5 ns;
                    cycle_cnt := cycle_cnt + 1;
                end loop;
            end if;

            mt := to_integer(unsigned(bcd_min_tens));
            mo := to_integer(unsigned(bcd_min_ones));
            st := to_integer(unsigned(bcd_sec_tens));
            so := to_integer(unsigned(bcd_sec_ones));

            write(out_line, string'("S "));
            write(out_line, sl_to_int(mic_on));     write(out_line, ' ');
            write(out_line, sl_to_int(warn_out));   write(out_line, ' ');
            write(out_line, sl_to_int(led_5m));     write(out_line, ' ');
            write(out_line, sl_to_int(led_30s));    write(out_line, ' ');
            write(out_line, sl_to_int(led_ext));    write(out_line, ' ');
            write(out_line, sl_to_int(led_paused)); write(out_line, ' ');
            write(out_line, mt);                    write(out_line, ' ');
            write(out_line, mo);                    write(out_line, ' ');
            write(out_line, st);                    write(out_line, ' ');
            write(out_line, so);                    write(out_line, ' ');
            write(out_line, cycle_cnt);
            writeline(output, out_line);
            flush(output);
        end loop;

        wait;
    end process p_bridge;

end architecture sim;
