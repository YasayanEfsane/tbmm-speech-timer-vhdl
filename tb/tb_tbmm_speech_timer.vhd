--------------------------------------------------------------------------------
-- Design Name  : TBMM Speech Timer Self-Checking Testbench
-- Module Name  : tb_tbmm_speech_timer
-- Standard     : IEEE VHDL-93 / VHDL-2002 (AMD/Xilinx Vivado Compatible)
-- Description  :
--   Comprehensive, self-checking verification testbench for tbmm_speech_timer
--   with generic CLK_FREQ => 4 (1 simulated second = 40 ns at 100 MHz clk).
--   Verifies all 6 parliamentary timing, extension, pause, stop, and reset
--   scenarios plus continuous cycle-by-cycle BCD and LED protocol invariants.
--------------------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity tb_tbmm_speech_timer is
end entity tb_tbmm_speech_timer;

architecture sim of tb_tbmm_speech_timer is

    constant CLK_FREQ_SIM : integer := 4;
    constant CLK_PERIOD   : time    := 10 ns;

    -- DUT interface signals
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

    -- Waveform convenience signals for MM:SS inspection in Vivado (Hex radix)
    signal mm_bcd   : std_logic_vector(7 downto 0);
    signal ss_bcd   : std_logic_vector(7 downto 0);
    signal mmss_bcd : std_logic_vector(15 downto 0);

    -- Simulation control & accounting
    signal sim_done          : boolean := false;
    signal monitor_en        : boolean := false;
    signal err_cnt           : integer := 0;
    signal active_mic_cycles : integer := 0;
    signal phase_5m_cycles   : integer := 0;
    signal phase_30s_cycles  : integer := 0;
    signal phase_ext_cycles  : integer := 0;

    -- Convert 4-digit BCD outputs to total integer seconds for checking
    function bcd_to_sec(
        min_t : std_logic_vector(3 downto 0);
        min_o : std_logic_vector(3 downto 0);
        sec_t : std_logic_vector(3 downto 0);
        sec_o : std_logic_vector(3 downto 0)
    ) return integer is
        variable mt : integer;
        variable mo : integer;
        variable st : integer;
        variable so : integer;
    begin
        mt := to_integer(unsigned(min_t));
        mo := to_integer(unsigned(min_o));
        st := to_integer(unsigned(sec_t));
        so := to_integer(unsigned(sec_o));
        return ((mt * 10 + mo) * 60) + (st * 10 + so);
    end function bcd_to_sec;

begin

    -- Instantiate DUT with fast simulation generic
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

    -- Grouped MM:SS waveform signals
    mm_bcd   <= bcd_min_tens & bcd_min_ones;
    ss_bcd   <= bcd_sec_tens & bcd_sec_ones;
    mmss_bcd <= bcd_min_tens & bcd_min_ones & bcd_sec_tens & bcd_sec_ones;

    -- Clock generator (halts cleanly when sim_done = true)
    p_clk : process
    begin
        while not sim_done loop
            clk <= '0';
            wait for CLK_PERIOD / 2;
            clk <= '1';
            wait for CLK_PERIOD / 2;
        end loop;
        wait;
    end process p_clk;

    -- Watchdog to prevent infinite hang on regression failure
    p_watchdog : process
    begin
        wait on sim_done for 2 ms;
        if not sim_done then
            assert false
                report "WATCHDOG TIMEOUT: Simulation did not complete within 2 ms."
                severity failure;
        end if;
        wait;
    end process p_watchdog;

    -- Continuous protocol invariant & active cycle monitor on every rising edge
    p_monitor : process(clk)
        variable led_sum : integer;
        variable mt, mo, st, so : integer;
        variable total_s : integer;
    begin
        if rising_edge(clk) then
            if monitor_en and rst = '0' then
                -- 1. Phase LED mutual exclusion
                led_sum := 0;
                if led_5m = '1' then led_sum := led_sum + 1; end if;
                if led_30s = '1' then led_sum := led_sum + 1; end if;
                if led_ext = '1' then led_sum := led_sum + 1; end if;
                assert led_sum <= 1
                    report "INVARIANT FAIL: Multiple phase LEDs asserted simultaneously."
                    severity error;

                -- 2. Microphone cannot be active while paused
                assert not (mic_on = '1' and led_paused = '1')
                    report "INVARIANT FAIL: mic_on and led_paused asserted simultaneously."
                    severity error;

                -- 3. Valid BCD range check
                mt := to_integer(unsigned(bcd_min_tens));
                mo := to_integer(unsigned(bcd_min_ones));
                st := to_integer(unsigned(bcd_sec_tens));
                so := to_integer(unsigned(bcd_sec_ones));
                total_s := ((mt * 10 + mo) * 60) + (st * 10 + so);
                assert (mt = 0 and mo <= 5 and st <= 5 and so <= 9 and total_s <= 300)
                    report "INVARIANT FAIL: Invalid BCD output value detected."
                    severity error;

                -- 4. warn_out consistency check
                if led_5m = '1' then
                    assert warn_out = '0'
                        report "INVARIANT FAIL: warn_out must be '0' in MAIN_5M."
                        severity error;
                elsif led_30s = '1' then
                    assert warn_out = '1'
                        report "INVARIANT FAIL: warn_out must be '1' in AUTO_30S."
                        severity error;
                elsif led_ext = '1' then
                    if total_s <= 30 and total_s > 0 then
                        assert warn_out = '1'
                            report "INVARIANT FAIL: warn_out must be '1' in EXT_TIME when <= 00:30."
                            severity error;
                    else
                        assert warn_out = '0'
                            report "INVARIANT FAIL: warn_out must be '0' in EXT_TIME when > 00:30."
                            severity error;
                    end if;
                else
                    assert warn_out = '0' and mic_on = '0' and led_paused = '0'
                        report "INVARIANT FAIL: Outputs must be '0' in IDLE/FINISHED."
                        severity error;
                end if;

                -- 5. Active cycle accounting (reset when start='1' in non-active state)
                if led_sum = 0 and start = '1' then
                    active_mic_cycles <= 0;
                    phase_5m_cycles   <= 0;
                    phase_30s_cycles  <= 0;
                    phase_ext_cycles  <= 0;
                elsif mic_on = '1' then
                    active_mic_cycles <= active_mic_cycles + 1;
                    if led_5m = '1' then
                        phase_5m_cycles <= phase_5m_cycles + 1;
                    elsif led_30s = '1' then
                        phase_30s_cycles <= phase_30s_cycles + 1;
                    elsif led_ext = '1' then
                        phase_ext_cycles <= phase_ext_cycles + 1;
                    end if;
                end if;
            end if;
        end if;
    end process p_monitor;

    -- Main stimulus & self-checking sequence
    p_stim : process

        procedure check_cond(cond : boolean; msg : string) is
        begin
            if not cond then
                err_cnt <= err_cnt + 1;
                assert false report "FAIL: " & msg severity error;
            end if;
        end procedure check_cond;

        procedure step_cycles(n : integer) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
            end loop;
            wait for 1 ns;
        end procedure step_cycles;

        procedure pulse_start is
        begin
            start <= '1';
            step_cycles(1);
            start <= '0';
        end procedure pulse_start;

        procedure pulse_stop is
        begin
            stop <= '1';
            step_cycles(1);
            stop <= '0';
        end procedure pulse_stop;

        procedure pulse_ext is
        begin
            ext_time <= '1';
            step_cycles(1);
            ext_time <= '0';
        end procedure pulse_ext;

    begin
        -- Initialize and release synchronous reset
        rst        <= '1';
        start      <= '0';
        pause      <= '0';
        stop       <= '0';
        ext_time   <= '0';
        monitor_en <= false;
        step_cycles(3);
        rst        <= '0';
        monitor_en <= true;
        wait for 1 ns;

        ------------------------------------------------------------------------
        -- SCENARIO 1: Reset & IDLE Immunity
        ------------------------------------------------------------------------
        report "=== Running Scenario 1: Reset & IDLE Immunity ===" severity note;
        check_cond(mmss_bcd = x"0000", "S1: IDLE must display 00:00");
        check_cond(mic_on = '0' and warn_out = '0', "S1: IDLE mic_on/warn_out must be 0");
        check_cond(led_5m = '0' and led_30s = '0' and led_ext = '0' and led_paused = '0',
                   "S1: IDLE LEDs must be 0");

        -- Assert pause, stop, ext_time in IDLE (should have no effect)
        pause    <= '1';
        stop     <= '1';
        ext_time <= '1';
        step_cycles(4);
        pause    <= '0';
        stop     <= '0';
        ext_time <= '0';
        check_cond(mmss_bcd = x"0000" and mic_on = '0' and led_paused = '0',
                   "S1: Controls in IDLE must not alter state or outputs");

        ------------------------------------------------------------------------
        -- SCENARIO 2: Full Unextended Speech (MAIN_5M -> AUTO_30S -> FINISHED)
        --             and Premature ext_time Rejection
        ------------------------------------------------------------------------
        report "=== Running Scenario 2: Full Unextended Speech & Premature ext_time Rejection ===" severity note;
        pulse_start;
        check_cond(mmss_bcd = x"0500", "S2: Initial load must be 05:00");
        check_cond(led_5m = '1' and mic_on = '1' and warn_out = '0',
                   "S2: MAIN_5M flags incorrect at start");

        -- Advance 60 seconds (to 04:00) and pulse ext_time prematurely
        step_cycles(60 * CLK_FREQ_SIM);
        check_cond(mmss_bcd = x"0400", "S2: After 60s timer must read 04:00");
        pulse_ext;  -- 1 cycle spent here (now at 03:59, 3 cycles left in that second)
        check_cond(led_5m = '1' and led_ext = '0', "S2: ext_time at 04:00 must be ignored");

        -- Advance remaining 219 seconds + 3 cycles to reach 00:20
        step_cycles(219 * CLK_FREQ_SIM + (CLK_FREQ_SIM - 1));
        check_cond(mmss_bcd = x"0020" and warn_out = '0',
                   "S2: At 00:20 in MAIN_5M warn_out must remain 0");

        -- Pulse ext_time again during last 30s of MAIN_5M (must NOT be latched!)
        pulse_ext;
        check_cond(led_5m = '1' and led_ext = '0', "S2: ext_time at 00:20 in MAIN_5M must be ignored");

        -- Advance remaining 19 seconds + 2 cycles to reach last cycle of 00:01
        step_cycles(19 * CLK_FREQ_SIM + (CLK_FREQ_SIM - 2));
        check_cond(mmss_bcd = x"0001" and led_5m = '1',
                   "S2: Must hold 00:01 right before 300th second tick");

        -- Next 1 cycle finishes 300th second -> direct transition to AUTO_30S (00:30)
        step_cycles(1);
        check_cond(mmss_bcd = x"0030", "S2: Must transition directly from 00:01 to 00:30 without 00:00 stall");
        check_cond(led_30s = '1' and led_5m = '0' and led_ext = '0' and warn_out = '1' and mic_on = '1',
                   "S2: AUTO_30S entry flags incorrect");
        check_cond(phase_5m_cycles = 300 * CLK_FREQ_SIM,
                   "S2: MAIN_5M duration must equal exact 300 * CLK_FREQ cycles");

        -- Let AUTO_30S count all 30 seconds down to 00:01 then FINISHED
        step_cycles(29 * CLK_FREQ_SIM + (CLK_FREQ_SIM - 1));
        check_cond(mmss_bcd = x"0001" and led_30s = '1' and warn_out = '1',
                   "S2: AUTO_30S must hold 00:01 on last cycle");
        step_cycles(1);
        check_cond(mmss_bcd = x"0000" and mic_on = '0' and warn_out = '0' and led_30s = '0',
                   "S2: Must transition to FINISHED at 00:00 with mic_on=0");
        check_cond(phase_30s_cycles = 30 * CLK_FREQ_SIM,
                   "S2: AUTO_30S duration must equal exact 30 * CLK_FREQ cycles");
        check_cond(active_mic_cycles = 330 * CLK_FREQ_SIM,
                   "S2: Total unextended speech must equal exact 330 * CLK_FREQ cycles");

        ------------------------------------------------------------------------
        -- SCENARIO 3: Restart from FINISHED, Additive Extension (00:12->02:42),
        --             One-Time Rule & EXT_TIME Warning Window
        ------------------------------------------------------------------------
        report "=== Running Scenario 3: Restart from FINISHED, Additive Extension (00:12->02:42) ===" severity note;
        -- Hold in FINISHED for 5 cycles first
        step_cycles(5);
        check_cond(mmss_bcd = x"0000" and mic_on = '0', "S3: Must hold 00:00 in FINISHED");

        -- Direct restart from FINISHED without rst
        pulse_start;
        check_cond(mmss_bcd = x"0500" and led_5m = '1' and mic_on = '1',
                   "S3: start from FINISHED must launch new 05:00 session");

        -- Run through all 300s of MAIN_5M into AUTO_30S
        step_cycles(300 * CLK_FREQ_SIM);
        check_cond(mmss_bcd = x"0030" and led_30s = '1', "S3: Expected AUTO_30S at 00:30");

        -- Advance 18 seconds in AUTO_30S to reach 00:12
        step_cycles(18 * CLK_FREQ_SIM);
        check_cond(mmss_bcd = x"0012" and led_30s = '1' and warn_out = '1',
                   "S3: Expected 00:12 in AUTO_30S");

        -- Assert ext_time -> immediate additive 00:12 + 02:30 = 02:42
        pulse_ext;
        check_cond(mmss_bcd = x"0242", "S3: Expected immediate load of 02:42 (00:12 + 02:30)");
        check_cond(led_ext = '1' and led_30s = '0' and warn_out = '0' and mic_on = '1',
                   "S3: EXT_TIME flags incorrect after extension");

        -- Try second extension at 02:00 (must be ignored!)
        step_cycles(41 * CLK_FREQ_SIM + (CLK_FREQ_SIM - 1));
        check_cond(mmss_bcd = x"0200" and warn_out = '0', "S3: Expected 02:00 in EXT_TIME");
        pulse_ext;  -- 1 cycle used (3 cycles remain in 02:00)
        check_cond(mmss_bcd = x"0200" and led_ext = '1',
                   "S3: Second ext_time in EXT_TIME must be ignored");
        step_cycles(CLK_FREQ_SIM - 1);
        check_cond(mmss_bcd = x"0159" and led_ext = '1',
                   "S3: Expected 01:59 after finishing 02:00");

        -- Advance from 01:59 (119s) to 00:31 (31s) = 88 seconds
        step_cycles(88 * CLK_FREQ_SIM);
        check_cond(mmss_bcd = x"0031" and warn_out = '0',
                   "S3: warn_out must still be 0 at 00:31 in EXT_TIME");

        -- Next second -> 00:30, warn_out must turn ON
        step_cycles(CLK_FREQ_SIM);
        check_cond(mmss_bcd = x"0030" and warn_out = '1',
                   "S3: warn_out must assert at 00:30 in EXT_TIME");

        -- Try another ext_time during warning window at 00:15 (must be ignored!)
        step_cycles(15 * CLK_FREQ_SIM);
        check_cond(mmss_bcd = x"0015" and warn_out = '1', "S3: Expected 00:15 in EXT_TIME");
        pulse_ext;  -- 1 cycle used (3 cycles remain in 00:15)
        check_cond(led_ext = '1' and bcd_to_sec(bcd_min_tens, bcd_min_ones, bcd_sec_tens, bcd_sec_ones) = 15,
                   "S3: Second ext_time during warning window must be ignored");

        -- Finish remaining (CLK_FREQ - 1) cycles of 00:15 plus 14 full seconds to FINISHED
        step_cycles(14 * CLK_FREQ_SIM + (CLK_FREQ_SIM - 1));
        check_cond(mmss_bcd = x"0000" and mic_on = '0' and warn_out = '0' and led_ext = '0',
                   "S3: Expected FINISHED after EXT_TIME countdown");
        check_cond(active_mic_cycles = 480 * CLK_FREQ_SIM,
                   "S3: Total extended speech must equal exact 480 * CLK_FREQ cycles");

        ------------------------------------------------------------------------
        -- SCENARIO 4: Boundary Extensions (Max 03:00 and Last-Tick 00:01 Rescue)
        ------------------------------------------------------------------------
        report "=== Running Scenario 4: Boundary Extensions (03:00 Max & 00:01 Rescue) ===" severity note;
        -- 4A: Immediate extension at 00:30 -> 03:00
        pulse_start;
        step_cycles(300 * CLK_FREQ_SIM);
        check_cond(mmss_bcd = x"0030" and led_30s = '1', "S4A: Expected 00:30 in AUTO_30S");
        pulse_ext;
        check_cond(mmss_bcd = x"0300" and led_ext = '1' and warn_out = '0',
                   "S4A: Extension at 00:30 must produce max value 03:00");
        pulse_stop;
        check_cond(mmss_bcd = x"0000" and mic_on = '0', "S4A: stop must return to FINISHED");

        -- 4B: Extension coinciding with final tick of AUTO_30S (00:01, tick_1hz='1')
        pulse_start;
        step_cycles(300 * CLK_FREQ_SIM);
        step_cycles(29 * CLK_FREQ_SIM + (CLK_FREQ_SIM - 1));
        check_cond(mmss_bcd = x"0001" and led_30s = '1',
                   "S4B: Expected 00:01 on final cycle of AUTO_30S");
        pulse_ext;
        check_cond(mmss_bcd = x"0230" and led_ext = '1' and warn_out = '0',
                   "S4B: Extension on final tick of 00:01 must rescue to 02:30");
        step_cycles(150 * CLK_FREQ_SIM);
        check_cond(mmss_bcd = x"0000" and mic_on = '0', "S4B: Expected FINISHED after 02:30");
        check_cond(active_mic_cycles = 480 * CLK_FREQ_SIM,
                   "S4B: Total rescued extended speech must equal exact 480 * CLK_FREQ cycles");

        ------------------------------------------------------------------------
        -- SCENARIO 5: Chair Pause (Fractional-Second Freeze & Paused ext_time)
        ------------------------------------------------------------------------
        report "=== Running Scenario 5: Chair Pause Fractional-Second Freeze ===" severity note;
        pulse_start;
        -- Run 1 full second + 2 fractional cycles into 04:59
        step_cycles(CLK_FREQ_SIM + 2);
        check_cond(mmss_bcd = x"0459", "S5: Expected 04:59 before mid-second pause");

        -- Pause for 11 clock cycles
        pause <= '1';
        wait for 1 ns;
        check_cond(mic_on = '0' and led_paused = '1' and led_5m = '1',
                   "S5: pause=1 must immediately drop mic_on and assert led_paused");
        step_cycles(11);
        check_cond(mmss_bcd = x"0459" and mic_on = '0' and led_paused = '1',
                   "S5: Timer must stay frozen at 04:59 during pause");

        -- Release pause: 2 remaining cycles in fractional second must complete 04:59 -> 04:58
        pause <= '0';
        wait for 1 ns;
        check_cond(mic_on = '1' and led_paused = '0',
                   "S5: Releasing pause must immediately restore mic_on and clear led_paused");
        step_cycles(1);
        check_cond(mmss_bcd = x"0459", "S5: Must still be 04:59 after 1 resumed cycle");
        step_cycles(1);
        check_cond(mmss_bcd = x"0458", "S5: Must decrement to 04:58 after exact 2 remaining fractional cycles");

        -- Finish MAIN_5M (remaining 298 seconds) to reach AUTO_30S
        step_cycles(298 * CLK_FREQ_SIM);
        check_cond(mmss_bcd = x"0030" and led_30s = '1', "S5: Expected AUTO_30S at 00:30");

        -- Pause on critical div_cnt = CLK_FREQ - 1 cycle and attempt ext_time while paused
        step_cycles(CLK_FREQ_SIM - 1);
        pause    <= '1';
        ext_time <= '1';
        step_cycles(3);
        check_cond(mmss_bcd = x"0030" and led_30s = '1' and led_ext = '0' and mic_on = '0',
                   "S5: Must freeze on div_cnt=CLK_FREQ-1 and ignore ext_time while paused");
        ext_time <= '0';
        pause    <= '0';
        step_cycles(1);
        check_cond(mmss_bcd = x"0029" and led_30s = '1' and mic_on = '1',
                   "S5: Resuming from div_cnt=CLK_FREQ-1 must complete second in 1 cycle");

        -- Extend while unpaused, then test pause in EXT_TIME
        pulse_ext;
        check_cond(mmss_bcd = x"0259" and led_ext = '1',
                   "S5: Expected 02:59 after extension at 00:29 (tick_1hz=0)");
        pause <= '1';
        step_cycles(5);
        check_cond(mmss_bcd = x"0259" and mic_on = '0' and led_paused = '1' and led_ext = '1',
                   "S5: Pause in EXT_TIME must freeze timer and mute mic");
        pause <= '0';

        ------------------------------------------------------------------------
        -- SCENARIO 6: Chair Stop Cutoff (Unpaused & Paused) & Mid-Speech Reset
        ------------------------------------------------------------------------
        report "=== Running Scenario 6: Chair Stop Cutoff & Mid-Speech Reset ===" severity note;
        -- Stop while unpaused in EXT_TIME
        pulse_stop;
        check_cond(mmss_bcd = x"0000" and mic_on = '0' and warn_out = '0' and
                   led_5m = '0' and led_30s = '0' and led_ext = '0' and led_paused = '0',
                   "S6: stop in EXT_TIME must cleanly terminate to FINISHED");

        -- Start new session, stop while unpaused in MAIN_5M
        pulse_start;
        step_cycles(5 * CLK_FREQ_SIM);
        pulse_stop;
        check_cond(mmss_bcd = x"0000" and mic_on = '0' and led_5m = '0',
                   "S6: stop in MAIN_5M must cleanly terminate to FINISHED");

        -- Start new session, reach AUTO_30S, pause, then assert stop while paused
        pulse_start;
        step_cycles(300 * CLK_FREQ_SIM);
        check_cond(led_30s = '1' and warn_out = '1', "S6: Expected AUTO_30S before paused stop");
        pause <= '1';
        step_cycles(2);
        check_cond(led_paused = '1' and mic_on = '0' and warn_out = '1',
                   "S6: Expected paused state in AUTO_30S");
        pulse_stop;
        pause <= '0';
        wait for 1 ns;
        check_cond(mmss_bcd = x"0000" and mic_on = '0' and warn_out = '0' and
                   led_30s = '0' and led_paused = '0',
                   "S6: stop while paused in AUTO_30S must clear all outputs and enter FINISHED");

        -- Start new session and verify synchronous mid-speech reset -> IDLE
        pulse_start;
        step_cycles(2 * CLK_FREQ_SIM);
        rst <= '1';
        step_cycles(1);
        rst <= '0';
        wait for 1 ns;
        check_cond(mmss_bcd = x"0000" and mic_on = '0' and warn_out = '0' and
                   led_5m = '0' and led_30s = '0' and led_ext = '0' and led_paused = '0',
                   "S6: Synchronous rst mid-speech must return to IDLE");

        ------------------------------------------------------------------------
        -- Final Result Summary
        ------------------------------------------------------------------------
        if err_cnt = 0 then
            report "==============================================================" severity note;
            report "ALL TBMM SPEECH TIMER VERIFICATION TESTS PASSED (0 ERRORS)" severity note;
            report "==============================================================" severity note;
        else
            assert false
                report "VERIFICATION FAILED WITH " & integer'image(err_cnt) & " ERROR(S)"
                severity failure;
        end if;

        sim_done <= true;
        wait;
    end process p_stim;

end architecture sim;
