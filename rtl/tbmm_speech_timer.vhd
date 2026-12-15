--------------------------------------------------------------------------------
-- Company      : TBMM Parliament Audio/Timer System (Simulation Reference)
-- Engineer     : FPGA/RTL Design Engineer
-- Design Name  : TBMM (Grand National Assembly of Turkey) Speech Timer
-- Module Name  : tbmm_speech_timer
-- Standard     : IEEE VHDL-93 / VHDL-2002 (AMD/Xilinx Vivado Compatible)
-- Description  :
--   Synthesizable, cycle-accurate speech timer implementing TBMM parliamentary
--   speaking rules:
--     1. IDLE     : 00:00, mic_on='0', all status LEDs and warn_out='0'.
--     2. MAIN_5M  : 05:00 (300s) countdown; ext_time ignored; transitions directly
--                   from 00:01 on tick_1hz to AUTO_30S (00:30) with zero stall.
--     3. AUTO_30S : 00:30 (30s) grace period with warn_out='1'; ext_time valid
--                   only here (when pause='0' and stop='0'), immediately adding
--                   02:30 (150s) and transitioning to EXT_TIME.
--     4. EXT_TIME : One-time extension countdown; ext_time ignored; warn_out='1'
--                   when 0 < rem_sec <= 30.
--     5. FINISHED : 00:00, mic_on='0', warn_out='0'; restarts on start='1' or
--                   returns to IDLE on rst='1'.
--   Chair Controls:
--     - pause : Level-sensitive freeze of both rem_sec and 1Hz divider; forces
--               mic_on='0' and led_paused='1' in active states.
--     - stop  : Immediate cutoff/mute to FINISHED in any active state (even
--               when pause='1').
--------------------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity tbmm_speech_timer is
    generic (
        CLK_FREQ : integer := 100_000_000  -- Clock cycles per 1 second (>= 1)
    );
    port (
        clk          : in  std_logic;
        rst          : in  std_logic;
        start        : in  std_logic;
        pause        : in  std_logic;
        stop         : in  std_logic;
        ext_time     : in  std_logic;
        mic_on       : out std_logic;
        warn_out     : out std_logic;
        led_5m       : out std_logic;
        led_30s      : out std_logic;
        led_ext      : out std_logic;
        led_paused   : out std_logic;
        bcd_min_tens : out std_logic_vector(3 downto 0);
        bcd_min_ones : out std_logic_vector(3 downto 0);
        bcd_sec_tens : out std_logic_vector(3 downto 0);
        bcd_sec_ones : out std_logic_vector(3 downto 0)
    );
end entity tbmm_speech_timer;

architecture rtl of tbmm_speech_timer is

    constant MAIN_DURATION_SEC : integer := 300;  -- 05:00
    constant GRACE_DURATION_SEC : integer := 30;  -- 00:30
    constant EXT_ADD_SEC       : integer := 150;  -- 02:30

    type state_t is (ST_IDLE, ST_MAIN_5M, ST_AUTO_30S, ST_EXT_TIME, ST_FINISHED);

    signal state   : state_t := ST_IDLE;
    signal div_cnt : integer range 0 to CLK_FREQ - 1 := 0;
    signal rem_sec : integer range 0 to MAIN_DURATION_SEC := 0;

    signal is_active : std_logic;
    signal tick_1hz  : std_logic;

begin

    -- Active speaking states flag
    is_active <= '1' when (state = ST_MAIN_5M or state = ST_AUTO_30S or state = ST_EXT_TIME) else '0';

    -- 1-clock-cycle-wide 1 Hz enable pulse generated every CLK_FREQ unpaused cycles
    tick_1hz <= '1' when (is_active = '1' and pause = '0' and stop = '0' and div_cnt = CLK_FREQ - 1) else '0';

    -- Main synchronous FSM, 1 Hz clock divider, and countdown registers
    p_timer_fsm : process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state   <= ST_IDLE;
                div_cnt <= 0;
                rem_sec <= 0;
            else
                case state is
                    when ST_IDLE =>
                        div_cnt <= 0;
                        rem_sec <= 0;
                        if start = '1' then
                            state   <= ST_MAIN_5M;
                            rem_sec <= MAIN_DURATION_SEC;
                            div_cnt <= 0;
                        end if;

                    when ST_MAIN_5M =>
                        if stop = '1' then
                            state   <= ST_FINISHED;
                            rem_sec <= 0;
                            div_cnt <= 0;
                        elsif pause = '1' then
                            -- Freeze both countdown and fractional-second divider
                            null;
                        else
                            -- Advance 1 Hz divider
                            if div_cnt = CLK_FREQ - 1 then
                                div_cnt <= 0;
                            else
                                div_cnt <= div_cnt + 1;
                            end if;

                            -- ext_time is strictly ignored in MAIN_5M
                            if tick_1hz = '1' then
                                if rem_sec = 1 then
                                    -- Direct transition 00:01 -> 00:30 (zero stall on 00:00)
                                    state   <= ST_AUTO_30S;
                                    rem_sec <= GRACE_DURATION_SEC;
                                else
                                    rem_sec <= rem_sec - 1;
                                end if;
                            end if;
                        end if;

                    when ST_AUTO_30S =>
                        if stop = '1' then
                            state   <= ST_FINISHED;
                            rem_sec <= 0;
                            div_cnt <= 0;
                        elsif pause = '1' then
                            -- Freeze both counters; ext_time ignored while paused
                            null;
                        else
                            if ext_time = '1' then
                                -- Keep 1 Hz divider continuous across immediate additive extension
                                if div_cnt = CLK_FREQ - 1 then
                                    div_cnt <= 0;
                                else
                                    div_cnt <= div_cnt + 1;
                                end if;

                                state <= ST_EXT_TIME;
                                -- Account for simultaneous 1 Hz tick if ext_time aligns with end of second
                                if tick_1hz = '1' then
                                    rem_sec <= rem_sec + (EXT_ADD_SEC - 1);
                                else
                                    rem_sec <= rem_sec + EXT_ADD_SEC;
                                end if;
                            else
                                if div_cnt = CLK_FREQ - 1 then
                                    div_cnt <= 0;
                                else
                                    div_cnt <= div_cnt + 1;
                                end if;

                                if tick_1hz = '1' then
                                    if rem_sec = 1 then
                                        state   <= ST_FINISHED;
                                        rem_sec <= 0;
                                        div_cnt <= 0;
                                    else
                                        rem_sec <= rem_sec - 1;
                                    end if;
                                end if;
                            end if;
                        end if;

                    when ST_EXT_TIME =>
                        if stop = '1' then
                            state   <= ST_FINISHED;
                            rem_sec <= 0;
                            div_cnt <= 0;
                        elsif pause = '1' then
                            -- Freeze both countdown and fractional-second divider
                            null;
                        else
                            if div_cnt = CLK_FREQ - 1 then
                                div_cnt <= 0;
                            else
                                div_cnt <= div_cnt + 1;
                            end if;

                            -- Strict one-time extension rule: ext_time ignored here
                            if tick_1hz = '1' then
                                if rem_sec = 1 then
                                    state   <= ST_FINISHED;
                                    rem_sec <= 0;
                                    div_cnt <= 0;
                                else
                                    rem_sec <= rem_sec - 1;
                                end if;
                            end if;
                        end if;

                    when ST_FINISHED =>
                        div_cnt <= 0;
                        rem_sec <= 0;
                        if start = '1' then
                            state   <= ST_MAIN_5M;
                            rem_sec <= MAIN_DURATION_SEC;
                            div_cnt <= 0;
                        end if;

                end case;
            end if;
        end if;
    end process p_timer_fsm;

    -- Status LEDs, microphone enable, and warning indicator outputs
    mic_on     <= '1' when (is_active = '1' and pause = '0') else '0';
    led_paused <= '1' when (is_active = '1' and pause = '1') else '0';
    led_5m     <= '1' when (state = ST_MAIN_5M) else '0';
    led_30s    <= '1' when (state = ST_AUTO_30S) else '0';
    led_ext    <= '1' when (state = ST_EXT_TIME) else '0';
    warn_out   <= '1' when (state = ST_AUTO_30S) or
                           (state = ST_EXT_TIME and rem_sec <= GRACE_DURATION_SEC and rem_sec > 0) else '0';

    -- Division-free synthesizable Binary-to-BCD decoder (MM:SS for rem_sec in 0..300)
    p_bin_to_bcd : process(rem_sec)
        variable min_val      : integer range 0 to 5;
        variable sec_val      : integer range 0 to 59;
        variable sec_tens_val : integer range 0 to 5;
        variable sec_ones_val : integer range 0 to 9;
    begin
        min_val      := 0;
        sec_val      := 0;
        sec_tens_val := 0;
        sec_ones_val := 0;

        if rem_sec >= 300 then
            min_val := 5;
            sec_val := rem_sec - 300;
        elsif rem_sec >= 240 then
            min_val := 4;
            sec_val := rem_sec - 240;
        elsif rem_sec >= 180 then
            min_val := 3;
            sec_val := rem_sec - 180;
        elsif rem_sec >= 120 then
            min_val := 2;
            sec_val := rem_sec - 120;
        elsif rem_sec >= 60 then
            min_val := 1;
            sec_val := rem_sec - 60;
        else
            min_val := 0;
            sec_val := rem_sec;
        end if;

        if sec_val >= 50 then
            sec_tens_val := 5;
            sec_ones_val := sec_val - 50;
        elsif sec_val >= 40 then
            sec_tens_val := 4;
            sec_ones_val := sec_val - 40;
        elsif sec_val >= 30 then
            sec_tens_val := 3;
            sec_ones_val := sec_val - 30;
        elsif sec_val >= 20 then
            sec_tens_val := 2;
            sec_ones_val := sec_val - 20;
        elsif sec_val >= 10 then
            sec_tens_val := 1;
            sec_ones_val := sec_val - 10;
        else
            sec_tens_val := 0;
            sec_ones_val := sec_val;
        end if;

        bcd_min_tens <= "0000";
        bcd_min_ones <= std_logic_vector(to_unsigned(min_val, 4));
        bcd_sec_tens <= std_logic_vector(to_unsigned(sec_tens_val, 4));
        bcd_sec_ones <= std_logic_vector(to_unsigned(sec_ones_val, 4));
    end process p_bin_to_bcd;

end architecture rtl;
