//------------------------------------------------------------------------------
// TBMM (Turkish Parliament) Speech Timer — Native Compiled Hardware Podium
// Toolchain : rtl/tbmm_speech_timer.vhd -> GHDL --synth -> Verilator C++ -> Win32
// Description:
//   Standalone native Windows GUI executable driving the actual synthesized
//   VHDL hardware model (Vtbmm_speech_timer, CLK_FREQ = 4) compiled into C++
//   by Verilator. Zero Python, zero PowerShell, zero external DLL dependencies.
//   Pass --self-test on the command line for automated headless verification.
//------------------------------------------------------------------------------

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <string>

#include <verilated.h>
#include "Vtbmm_speech_timer.h"

double sc_time_stamp() { return 0.0; }

namespace {

enum ControlId : int {
    ID_BTN_START = 101,
    ID_BTN_PAUSE = 102,
    ID_BTN_EXT   = 103,
    ID_BTN_STOP  = 104,
    ID_BTN_RST   = 105,
    ID_BTN_SPD1  = 201,
    ID_BTN_SPD10 = 202,
    ID_BTN_SPD30 = 203,
    ID_BTN_SPD0  = 204,
    ID_BTN_STEP1 = 205,
    ID_BTN_SKIP3 = 206,
    ID_TIMER_TICK = 301
};

struct PodiumHardware {
    VerilatedContext ctx;
    Vtbmm_speech_timer dut;
    uint64_t clk_cycles = 0;
    int sub_sec_phase = 0;   // Tracks 0..3 active divider phase for visual bar
    bool ever_started = false;
    uint8_t pause_level = 0;
    std::string trace_msg;

    PodiumHardware() : ctx(), dut(&ctx) {
        dut.clk = 0;
        dut.rst = 1;
        dut.start = 0;
        dut.pause = 0;
        dut.stop = 0;
        dut.ext_time = 0;
        dut.eval();
        hardReset();
    }

    void evalComb() {
        dut.pause = pause_level;
        dut.eval();
    }

    void stepOneEdge() {
        const bool was_active_unpaused = isActiveState() && (pause_level == 0) && (dut.stop == 0) && (dut.rst == 0);
        dut.pause = pause_level;
        dut.eval();

        dut.clk = 1;
        dut.eval();
        dut.clk = 0;
        dut.eval();
        clk_cycles += 1;

        if (dut.rst || !isActiveState()) {
            sub_sec_phase = 0;
        } else if (was_active_unpaused) {
            sub_sec_phase = (sub_sec_phase + 1) & 3;
        }
    }

    void stepCycles(int n) {
        for (int i = 0; i < n; ++i) {
            stepOneEdge();
        }
    }

    void hardReset() {
        pause_level = 0;
        dut.rst = 1;
        dut.start = 0;
        dut.pause = 0;
        dut.stop = 0;
        dut.ext_time = 0;
        stepCycles(2);
        dut.rst = 0;
        evalComb();
        ever_started = false;
        sub_sec_phase = 0;
        trace_msg = "Ready in ST_IDLE (00:00). Click START (05:00) or press [S].";
    }

    bool isActiveState() const {
        return (dut.led_5m != 0) || (dut.led_30s != 0) || (dut.led_ext != 0);
    }

    const char* fsmStateName() const {
        if (dut.led_5m)  return "ST_MAIN_5M";
        if (dut.led_30s) return "ST_AUTO_30S";
        if (dut.led_ext) return "ST_EXT_TIME";
        return ever_started ? "ST_FINISHED" : "ST_IDLE";
    }

    uint16_t mmssHex() const {
        return static_cast<uint16_t>(
            ((dut.bcd_min_tens & 0xF) << 12) |
            ((dut.bcd_min_ones & 0xF) << 8)  |
            ((dut.bcd_sec_tens & 0xF) << 4)  |
            (dut.bcd_sec_ones & 0xF)
        );
    }

    int remainingSeconds() const {
        int mins = (dut.bcd_min_tens & 0xF) * 10 + (dut.bcd_min_ones & 0xF);
        int secs = (dut.bcd_sec_tens & 0xF) * 10 + (dut.bcd_sec_ones & 0xF);
        return mins * 60 + secs;
    }

    void formatMmss(char out_buf[8]) const {
        std::snprintf(
            out_buf, 8, "%u%u:%u%u",
            static_cast<unsigned>(dut.bcd_min_tens & 0xF),
            static_cast<unsigned>(dut.bcd_min_ones & 0xF),
            static_cast<unsigned>(dut.bcd_sec_tens & 0xF),
            static_cast<unsigned>(dut.bcd_sec_ones & 0xF)
        );
    }

    void pulseStart() {
        const bool was_active = isActiveState();
        const char* prev = fsmStateName();
        dut.start = 1;
        stepCycles(1);
        dut.start = 0;
        evalComb();
        if (!was_active) {
            ever_started = true;
            sub_sec_phase = 0;
            char buf[160];
            std::snprintf(buf, sizeof(buf), "[clk=%llu] start=1 in %s -> Loaded 05:00 in ST_MAIN_5M, mic_on=1.",
                          static_cast<unsigned long long>(clk_cycles), prev);
            trace_msg = buf;
        } else {
            char buf[160];
            std::snprintf(buf, sizeof(buf), "[clk=%llu] start=1 ignored in %s (only valid in ST_IDLE / ST_FINISHED).",
                          static_cast<unsigned long long>(clk_cycles), prev);
            trace_msg = buf;
        }
    }

    void togglePause() {
        pause_level = pause_level ? 0 : 1;
        evalComb();
        char buf[160];
        if (isActiveState()) {
            char tbuf[8];
            formatMmss(tbuf);
            if (pause_level) {
                std::snprintf(buf, sizeof(buf), "[clk=%llu] pause=1 -> Froze timer at %s (phase %d/4), forced mic_on=0.",
                              static_cast<unsigned long long>(clk_cycles), tbuf, sub_sec_phase);
            } else {
                std::snprintf(buf, sizeof(buf), "[clk=%llu] pause=0 -> Resumed countdown from %s (phase %d/4), mic_on=1.",
                              static_cast<unsigned long long>(clk_cycles), tbuf, sub_sec_phase);
            }
        } else {
            std::snprintf(buf, sizeof(buf), "[clk=%llu] pause=%u (inactive in %s).",
                          static_cast<unsigned long long>(clk_cycles),
                          static_cast<unsigned>(pause_level), fsmStateName());
        }
        trace_msg = buf;
    }

    void pulseExt() {
        const bool was_30s = (dut.led_30s != 0);
        const char* prev = fsmStateName();
        char before_mmss[8];
        formatMmss(before_mmss);

        dut.ext_time = 1;
        stepCycles(1);
        dut.ext_time = 0;
        evalComb();

        char after_mmss[8];
        formatMmss(after_mmss);
        char buf[180];
        if (was_30s && pause_level == 0 && dut.led_ext != 0) {
            std::snprintf(buf, sizeof(buf),
                          "[clk=%llu] ext_time=1 in ST_AUTO_30S -> Added +02:30 (%s -> %s) in ST_EXT_TIME!",
                          static_cast<unsigned long long>(clk_cycles), before_mmss, after_mmss);
        } else if (pause_level != 0) {
            std::snprintf(buf, sizeof(buf),
                          "[clk=%llu] ext_time=1 ignored while pause=1.",
                          static_cast<unsigned long long>(clk_cycles));
        } else {
            std::snprintf(buf, sizeof(buf),
                          "[clk=%llu] ext_time=1 ignored in %s (valid ONLY in ST_AUTO_30S, never latched).",
                          static_cast<unsigned long long>(clk_cycles), prev);
        }
        trace_msg = buf;
    }

    void pulseStop() {
        const bool was_active = isActiveState();
        const char* prev = fsmStateName();
        dut.stop = 1;
        stepCycles(1);
        dut.stop = 0;
        evalComb();
        char buf[160];
        if (was_active) {
            ever_started = true;
            std::snprintf(buf, sizeof(buf),
                          "[clk=%llu] stop=1 in %s -> Immediate cutoff to ST_FINISHED (00:00, mic_on=0).",
                          static_cast<unsigned long long>(clk_cycles), prev);
        } else {
            std::snprintf(buf, sizeof(buf),
                          "[clk=%llu] stop=1 in %s (already stopped).",
                          static_cast<unsigned long long>(clk_cycles), prev);
        }
        trace_msg = buf;
    }

    void skipToThreeSeconds() {
        if (!isActiveState() || pause_level != 0) {
            trace_msg = isActiveState()
                ? "Cannot fast-forward while pause=1."
                : "Start a speech session first before fast-forwarding.";
            return;
        }
        const uint8_t start_5m  = dut.led_5m;
        const uint8_t start_30s = dut.led_30s;
        const uint8_t start_ext = dut.led_ext;
        int stepped = 0;
        while (remainingSeconds() > 3 &&
               dut.led_5m == start_5m &&
               dut.led_30s == start_30s &&
               dut.led_ext == start_ext &&
               stepped < 2000) {
            stepOneEdge();
            stepped += 1;
        }
        char tbuf[8];
        formatMmss(tbuf);
        char buf[160];
        std::snprintf(buf, sizeof(buf),
                      "[clk=%llu] Fast-forwarded %d clock edges to %s in %s.",
                      static_cast<unsigned long long>(clk_cycles), stepped, tbuf, fsmStateName());
        trace_msg = buf;
    }
};

//------------------------------------------------------------------------------
// Automated Headless Self-Test (--self-test)
//------------------------------------------------------------------------------
int runSelfTest() {
    auto writeOut = [](const char* text) {
        HANDLE hOut = GetStdHandle(STD_OUTPUT_HANDLE);
        if (hOut && hOut != INVALID_HANDLE_VALUE) {
            DWORD written = 0;
            WriteFile(hOut, text, static_cast<DWORD>(std::strlen(text)), &written, nullptr);
        }
        std::printf("%s", text);
        std::fflush(stdout);
    };

    PodiumHardware hw;
    auto fail = [&](const char* msg, const PodiumHardware& h) -> int {
        char buf[256];
        std::snprintf(buf, sizeof(buf),
                      "SELF-TEST FAIL: %s (mmss=0x%04X mic=%u warn=%u l5m=%u l30=%u lext=%u lpau=%u clk=%llu)\r\n",
                      msg, h.mmssHex(), h.dut.mic_on, h.dut.warn_out,
                      h.dut.led_5m, h.dut.led_30s, h.dut.led_ext, h.dut.led_paused,
                      static_cast<unsigned long long>(h.clk_cycles));
        writeOut(buf);
        return 1;
    };

    // 1. IDLE check
    if (hw.mmssHex() != 0x0000 || hw.dut.mic_on != 0 || hw.dut.warn_out != 0 || hw.isActiveState()) {
        return fail("Expected 00:00 and all outputs 0 in ST_IDLE", hw);
    }

    // 2. Start -> 05:00 in MAIN_5M
    hw.pulseStart();
    if (hw.mmssHex() != 0x0500 || hw.dut.mic_on != 1 || hw.dut.led_5m != 1 || hw.dut.warn_out != 0) {
        return fail("Expected 05:00, mic_on=1, led_5m=1 after start", hw);
    }

    // 3. Premature ext_time in MAIN_5M (uses 1 of 1200 cycles of MAIN_5M)
    hw.pulseExt();
    if (hw.mmssHex() != 0x0500 || hw.dut.led_5m != 1 || hw.dut.led_ext != 0) {
        return fail("Premature ext_time in ST_MAIN_5M must be ignored", hw);
    }

    // 4. Advance 1198 cycles -> final cycle of 00:01 in MAIN_5M
    hw.stepCycles(1198);
    if (hw.mmssHex() != 0x0001 || hw.dut.led_5m != 1 || hw.dut.warn_out != 0) {
        return fail("Expected 00:01 on cycle 1199 of ST_MAIN_5M", hw);
    }

    // 5. Next 1 cycle -> direct jump 00:01 -> 00:30 in AUTO_30S (zero 00:00 stall)
    hw.stepCycles(1);
    if (hw.mmssHex() != 0x0030 || hw.dut.led_30s != 1 || hw.dut.led_5m != 0 || hw.dut.warn_out != 1) {
        return fail("Expected direct transition 00:01 -> 00:30 into ST_AUTO_30S", hw);
    }

    // 6. Advance 72 cycles (18s) -> 00:12, then press ext_time -> 02:42
    hw.stepCycles(72);
    if (hw.mmssHex() != 0x0012 || hw.dut.led_30s != 1) {
        return fail("Expected 00:12 after 18s in ST_AUTO_30S", hw);
    }
    hw.pulseExt();
    if (hw.mmssHex() != 0x0242 || hw.dut.led_ext != 1 || hw.dut.led_30s != 0 || hw.dut.warn_out != 0) {
        return fail("Expected immediate additive 00:12 + 02:30 = 02:42 in ST_EXT_TIME", hw);
    }

    // 7. Second ext_time in EXT_TIME must be ignored
    hw.pulseExt();
    if (hw.mmssHex() != 0x0242 || hw.dut.led_ext != 1) {
        return fail("Second ext_time in ST_EXT_TIME must be ignored", hw);
    }

    // 8. Level-sensitive pause freezes countdown & divider and forces mic_on=0
    hw.togglePause();
    if (hw.dut.mic_on != 0 || hw.dut.led_paused != 1 || hw.mmssHex() != 0x0242) {
        return fail("pause=1 must immediately drop mic_on and assert led_paused", hw);
    }
    hw.stepCycles(10);
    if (hw.mmssHex() != 0x0242 || hw.dut.mic_on != 0 || hw.dut.led_paused != 1) {
        return fail("Timer must stay frozen while pause=1", hw);
    }

    // 9. Early cutoff stop=1 overrides pause=1 -> ST_FINISHED (00:00)
    hw.pulseStop();
    if (hw.mmssHex() != 0x0000 || hw.dut.mic_on != 0 || hw.dut.warn_out != 0 ||
        hw.dut.led_ext != 0 || hw.dut.led_paused != 0) {
        return fail("stop=1 while paused must immediately enter ST_FINISHED (00:00)", hw);
    }

    writeOut("NATIVE VERILATED EXE SELF-TEST PASSED\r\n");
    return 0;
}

//------------------------------------------------------------------------------
// Win32 GUI Application State & Rendering
//------------------------------------------------------------------------------
PodiumHardware* g_hw = nullptr;
int g_speed = 10; // 1, 10, 30, or 0 (manual)
HWND g_btnPause = nullptr;
HWND g_btnSpd1  = nullptr;
HWND g_btnSpd10 = nullptr;
HWND g_btnSpd30 = nullptr;
HWND g_btnSpd0  = nullptr;
HFONT g_fontUi  = nullptr;

void bin4Str(uint8_t val, char out[5]) {
    out[0] = (val & 8) ? '1' : '0';
    out[1] = (val & 4) ? '1' : '0';
    out[2] = (val & 2) ? '1' : '0';
    out[3] = (val & 1) ? '1' : '0';
    out[4] = '\0';
}

void updateSpeedTimer(HWND hwnd, int new_speed) {
    g_speed = new_speed;
    KillTimer(hwnd, ID_TIMER_TICK);
    if (g_speed == 1) {
        SetTimer(hwnd, ID_TIMER_TICK, 250, nullptr); // 4 clk/s = exact 1.0 Hz
    } else if (g_speed == 10 || g_speed == 30) {
        SetTimer(hwnd, ID_TIMER_TICK, 25, nullptr);  // 40 clk/s or 120 clk/s
    }

    SetWindowTextA(g_btnSpd1,  g_speed == 1  ? "[1x Real-Time]" : "1x Real-Time");
    SetWindowTextA(g_btnSpd10, g_speed == 10 ? "[10x Speed]"    : "10x Speed");
    SetWindowTextA(g_btnSpd30, g_speed == 30 ? "[30x Speed]"    : "30x Speed");
    SetWindowTextA(g_btnSpd0,  g_speed == 0  ? "[Manual Clk]"   : "Manual Clk");
}

void syncButtonLabels() {
    if (g_btnPause && g_hw) {
        SetWindowTextA(g_btnPause, g_hw->pause_level ? "PAUSE: ON (Frozen)" : "PAUSE: OFF");
    }
}

void drawRoundBox(HDC hdc, int x1, int y1, int x2, int y2, COLORREF fill, COLORREF border) {
    HBRUSH br = CreateSolidBrush(fill);
    HPEN pen = CreatePen(PS_SOLID, 1, border);
    HGDIOBJ oldBr = SelectObject(hdc, br);
    HGDIOBJ oldPen = SelectObject(hdc, pen);
    RoundRect(hdc, x1, y1, x2, y2, 10, 10);
    SelectObject(hdc, oldBr);
    SelectObject(hdc, oldPen);
    DeleteObject(br);
    DeleteObject(pen);
}

void drawLedPill(HDC hdc, HFONT font, int x1, int y1, int x2, int y2,
                 const char* label, bool on, COLORREF activeColor) {
    const COLORREF bg     = on ? RGB(23, 37, 62) : RGB(22, 30, 46);
    const COLORREF border = on ? activeColor     : RGB(51, 65, 85);
    const COLORREF txt    = on ? activeColor     : RGB(120, 136, 158);
    drawRoundBox(hdc, x1, y1, x2, y2, bg, border);

    // Indicator circle
    HBRUSH dotBr = CreateSolidBrush(on ? activeColor : RGB(60, 74, 96));
    HPEN dotPen  = CreatePen(PS_SOLID, 1, on ? activeColor : RGB(60, 74, 96));
    HGDIOBJ ob = SelectObject(hdc, dotBr);
    HGDIOBJ op = SelectObject(hdc, dotPen);
    int cy = (y1 + y2) / 2;
    Ellipse(hdc, x1 + 12, cy - 5, x1 + 22, cy + 5);
    SelectObject(hdc, ob);
    SelectObject(hdc, op);
    DeleteObject(dotBr);
    DeleteObject(dotPen);

    HGDIOBJ of = SelectObject(hdc, font);
    SetTextColor(hdc, txt);
    RECT rc = { x1 + 28, y1, x2 - 6, y2 };
    DrawTextA(hdc, label, -1, &rc, DT_SINGLELINE | DT_VCENTER | DT_LEFT);
    SelectObject(hdc, of);
}

void paintDashboard(HWND hwnd, HDC targetDc) {
    RECT client;
    GetClientRect(hwnd, &client);
    const int w = client.right - client.left;
    const int h = client.bottom - client.top;

    HDC memDc = CreateCompatibleDC(targetDc);
    HBITMAP memBmp = CreateCompatibleBitmap(targetDc, w, h);
    HGDIOBJ oldBmp = SelectObject(memDc, memBmp);

    // Background fill
    HBRUSH bgBr = CreateSolidBrush(RGB(15, 23, 42));
    FillRect(memDc, &client, bgBr);
    DeleteObject(bgBr);

    SetBkMode(memDc, TRANSPARENT);

    HFONT fTitle = CreateFontA(-19, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE,
                               DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                               CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, "Segoe UI");
    HFONT fSub   = CreateFontA(-13, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                               DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                               CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_MODERN, "Consolas");
    HFONT fMonoB = CreateFontA(-13, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE,
                               DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                               CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_MODERN, "Consolas");
    HFONT fDigit = CreateFontA(-74, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE,
                               DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                               CLEARTYPE_QUALITY, FIXED_PITCH | FF_MODERN, "Consolas");

    // Header
    HGDIOBJ of = SelectObject(memDc, fTitle);
    SetTextColor(memDc, RGB(248, 250, 252));
    RECT rcTitle = { 20, 12, w - 20, 36 };
    DrawTextA(memDc, "TBMM PARLIAMENTARY SPEECH TIMER  (Native Compiled VHDL EXE)", -1, &rcTitle, DT_SINGLELINE | DT_LEFT);

    SelectObject(memDc, fSub);
    SetTextColor(memDc, RGB(148, 163, 184));
    RECT rcSub = { 20, 36, w - 20, 56 };
    DrawTextA(memDc, "Pipeline: rtl/tbmm_speech_timer.vhd -> GHDL Synth -> Verilator C++ -> Native Win32 x64", -1, &rcSub, DT_SINGLELINE | DT_LEFT);

    const COLORREF cGreen = RGB(34, 197, 94);
    const COLORREF cAmber = RGB(245, 158, 11);
    const COLORREF cBlue  = RGB(56, 189, 248);
    const COLORREF cMuted = RGB(148, 163, 184);

    // Left Card: BCD MM:SS Readout
    drawRoundBox(memDc, 20, 64, 452, 224, RGB(30, 41, 59), RGB(51, 65, 85));

    SelectObject(memDc, fMonoB);
    SetTextColor(memDc, cMuted);
    RECT rcLbl = { 34, 74, 280, 94 };
    DrawTextA(memDc, "BCD PORTS (MM:SS)", -1, &rcLbl, DT_SINGLELINE | DT_LEFT);

    // FSM Badge inside BCD Card
    COLORREF stColor = cMuted;
    if (g_hw->dut.led_5m) stColor = cGreen;
    else if (g_hw->dut.led_30s || g_hw->dut.warn_out) stColor = cAmber;
    else if (g_hw->dut.led_ext) stColor = cBlue;
    SetTextColor(memDc, stColor);
    RECT rcFsm = { 260, 74, 438, 94 };
    DrawTextA(memDc, g_hw->fsmStateName(), -1, &rcFsm, DT_SINGLELINE | DT_RIGHT);

    // Big MM:SS digits
    char mmss[8];
    g_hw->formatMmss(mmss);
    COLORREF digitColor = RGB(248, 250, 252);
    if (g_hw->dut.led_paused) digitColor = cMuted;
    else if (g_hw->dut.warn_out) digitColor = cAmber;
    else if (g_hw->dut.mic_on) digitColor = (g_hw->dut.led_ext ? cBlue : cGreen);
    else digitColor = cMuted;

    SelectObject(memDc, fDigit);
    SetTextColor(memDc, digitColor);
    RECT rcTime = { 34, 96, 438, 188 };
    DrawTextA(memDc, mmss, -1, &rcTime, DT_SINGLELINE | DT_LEFT | DT_VCENTER);

    // Raw BCD nibbles & hex line
    char b0[5], b1[5], b2[5], b3[5], busLine[128];
    bin4Str(g_hw->dut.bcd_min_tens, b0);
    bin4Str(g_hw->dut.bcd_min_ones, b1);
    bin4Str(g_hw->dut.bcd_sec_tens, b2);
    bin4Str(g_hw->dut.bcd_sec_ones, b3);
    std::snprintf(busLine, sizeof(busLine), "0x%04X  |  %s %s : %s %s  |  clk: %llu",
                  g_hw->mmssHex(), b0, b1, b2, b3,
                  static_cast<unsigned long long>(g_hw->clk_cycles));
    SelectObject(memDc, fSub);
    SetTextColor(memDc, cMuted);
    RECT rcBus = { 34, 194, 442, 216 };
    DrawTextA(memDc, busLine, -1, &rcBus, DT_SINGLELINE | DT_LEFT);

    // Right Card: 6 Hardware Status LEDs
    drawRoundBox(memDc, 464, 64, w - 20, 224, RGB(30, 41, 59), RGB(51, 65, 85));
    int rx1 = 476;
    int rxMid = (476 + (w - 32)) / 2;
    int rx2 = w - 32;
    drawLedPill(memDc, fMonoB, rx1,       76,  rxMid - 5, 116, "mic_on",     g_hw->dut.mic_on != 0,     cGreen);
    drawLedPill(memDc, fMonoB, rxMid + 5, 76,  rx2,       116, "warn_out",   g_hw->dut.warn_out != 0,   cAmber);
    drawLedPill(memDc, fMonoB, rx1,       124, rxMid - 5, 164, "led_5m",     g_hw->dut.led_5m != 0,     cGreen);
    drawLedPill(memDc, fMonoB, rxMid + 5, 124, rx2,       164, "led_30s",    g_hw->dut.led_30s != 0,    cAmber);
    drawLedPill(memDc, fMonoB, rx1,       172, rxMid - 5, 212, "led_ext",    g_hw->dut.led_ext != 0,    cBlue);
    drawLedPill(memDc, fMonoB, rxMid + 5, 172, rx2,       212, "led_paused", g_hw->dut.led_paused != 0, cAmber);

    // Fractional 1 Hz Divider Bar (CLK_FREQ = 4)
    drawRoundBox(memDc, 20, 234, w - 20, 274, RGB(30, 41, 59), RGB(51, 65, 85));
    SelectObject(memDc, fSub);
    SetTextColor(memDc, cMuted);
    RECT rcDivLbl = { 32, 240, 250, 268 };
    DrawTextA(memDc, "1 Hz Divider (CLK_FREQ = 4):", -1, &rcDivLbl, DT_SINGLELINE | DT_VCENTER | DT_LEFT);

    const bool active = g_hw->isActiveState();
    int segStart = 256;
    int segTotalW = (w - 36) - segStart;
    int segW = (segTotalW - 24) / 4;
    for (int i = 0; i < 4; ++i) {
        int sx1 = segStart + i * (segW + 8);
        int sx2 = sx1 + segW;
        bool lit = active && (i <= g_hw->sub_sec_phase);
        COLORREF fill = lit ? (g_hw->dut.led_paused ? cAmber : cBlue) : RGB(15, 23, 42);
        COLORREF brd  = lit ? (g_hw->dut.led_paused ? cAmber : cBlue) : RGB(51, 65, 85);
        drawRoundBox(memDc, sx1, 244, sx2, 264, fill, brd);
    }

    // Trace Feedback Bar
    drawRoundBox(memDc, 20, 282, w - 20, 316, RGB(22, 30, 46), RGB(51, 65, 85));
    SelectObject(memDc, fSub);
    SetTextColor(memDc, RGB(226, 232, 240));
    RECT rcTrace = { 32, 284, w - 32, 314 };
    DrawTextA(memDc, g_hw->trace_msg.c_str(), -1, &rcTrace, DT_SINGLELINE | DT_VCENTER | DT_LEFT | DT_END_ELLIPSIS);

    // Keyboard shortcut hint footer
    SetTextColor(memDc, RGB(100, 116, 139));
    RECT rcHint = { 20, 422, w - 20, 444 };
    DrawTextA(memDc, "Shortcuts: [S] Start   [P/Space] Pause   [E] +02:30 Ext   [X] Stop   [R] Reset   [C] +1 clk   [F] Skip->00:03",
              -1, &rcHint, DT_SINGLELINE | DT_VCENTER | DT_LEFT);

    SelectObject(memDc, of);
    DeleteObject(fTitle);
    DeleteObject(fSub);
    DeleteObject(fMonoB);
    DeleteObject(fDigit);

    BitBlt(targetDc, 0, 0, w, h, memDc, 0, 0, SRCCOPY);
    SelectObject(memDc, oldBmp);
    DeleteObject(memBmp);
    DeleteDC(memDc);
}

void refreshUi(HWND hwnd) {
    syncButtonLabels();
    InvalidateRect(hwnd, nullptr, FALSE);
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_CREATE: {
            g_fontUi = CreateFontA(-13, 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
                                   DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                                   CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, "Segoe UI");

            auto mkBtn = [&](const char* text, int id, int x, int y, int bw, int bh) -> HWND {
                HWND b = CreateWindowExA(0, "BUTTON", text,
                                         WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON,
                                         x, y, bw, bh, hwnd,
                                         reinterpret_cast<HMENU>(static_cast<intptr_t>(id)),
                                         GetModuleHandleA(nullptr), nullptr);
                SendMessageA(b, WM_SETFONT, reinterpret_cast<WPARAM>(g_fontUi), TRUE);
                return b;
            };

            // Row 1: Parliamentary Controls
            mkBtn("START (05:00)",    ID_BTN_START, 20,  328, 140, 38);
            g_btnPause = mkBtn("PAUSE: OFF", ID_BTN_PAUSE, 168, 328, 156, 38);
            mkBtn("+02:30 EXT",       ID_BTN_EXT,   332, 328, 140, 38);
            mkBtn("STOP (Cutoff)",    ID_BTN_STOP,  480, 328, 140, 38);
            mkBtn("RESET (rst)",      ID_BTN_RST,   628, 328, 116, 38);

            // Row 2: Clock Speed & Stepping Controls
            g_btnSpd1  = mkBtn("1x Real-Time",  ID_BTN_SPD1,  20,  376, 116, 34);
            g_btnSpd10 = mkBtn("[10x Speed]",   ID_BTN_SPD10, 144, 376, 112, 34);
            g_btnSpd30 = mkBtn("30x Speed",     ID_BTN_SPD30, 264, 376, 112, 34);
            g_btnSpd0  = mkBtn("Manual Clk",    ID_BTN_SPD0,  384, 376, 112, 34);
            mkBtn("+1 clk",           ID_BTN_STEP1, 504, 376, 100, 34);
            mkBtn("Skip -> 00:03",    ID_BTN_SKIP3, 612, 376, 132, 34);

            updateSpeedTimer(hwnd, 10);
            return 0;
        }

        case WM_COMMAND: {
            const int id = LOWORD(wParam);
            switch (id) {
                case ID_BTN_START: g_hw->pulseStart(); refreshUi(hwnd); break;
                case ID_BTN_PAUSE: g_hw->togglePause(); refreshUi(hwnd); break;
                case ID_BTN_EXT:   g_hw->pulseExt(); refreshUi(hwnd); break;
                case ID_BTN_STOP:  g_hw->pulseStop(); refreshUi(hwnd); break;
                case ID_BTN_RST:   g_hw->hardReset(); refreshUi(hwnd); break;
                case ID_BTN_SPD1:  updateSpeedTimer(hwnd, 1);  g_hw->trace_msg = "Speed set to 1x (4 clk/s = real-time 1.0 Hz)."; refreshUi(hwnd); break;
                case ID_BTN_SPD10: updateSpeedTimer(hwnd, 10); g_hw->trace_msg = "Speed set to 10x (40 clk/s)."; refreshUi(hwnd); break;
                case ID_BTN_SPD30: updateSpeedTimer(hwnd, 30); g_hw->trace_msg = "Speed set to 30x (120 clk/s)."; refreshUi(hwnd); break;
                case ID_BTN_SPD0:  updateSpeedTimer(hwnd, 0);  g_hw->trace_msg = "Manual clock mode: click +1 clk or press [C]."; refreshUi(hwnd); break;
                case ID_BTN_STEP1: {
                    g_hw->stepCycles(1);
                    char tbuf[8], buf[160];
                    g_hw->formatMmss(tbuf);
                    std::snprintf(buf, sizeof(buf), "[clk=%llu] Stepped +1 rising clk edge -> %s (%s).",
                                  static_cast<unsigned long long>(g_hw->clk_cycles), tbuf, g_hw->fsmStateName());
                    g_hw->trace_msg = buf;
                    refreshUi(hwnd);
                    break;
                }
                case ID_BTN_SKIP3:
                    g_hw->skipToThreeSeconds();
                    refreshUi(hwnd);
                    break;
                default:
                    break;
            }
            SetFocus(hwnd);
            return 0;
        }

        case WM_KEYDOWN: {
            switch (wParam) {
                case 'S': g_hw->pulseStart(); refreshUi(hwnd); break;
                case 'P':
                case VK_SPACE: g_hw->togglePause(); refreshUi(hwnd); break;
                case 'E': g_hw->pulseExt(); refreshUi(hwnd); break;
                case 'X': g_hw->pulseStop(); refreshUi(hwnd); break;
                case 'R': g_hw->hardReset(); refreshUi(hwnd); break;
                case 'C': SendMessageA(hwnd, WM_COMMAND, ID_BTN_STEP1, 0); break;
                case 'F': g_hw->skipToThreeSeconds(); refreshUi(hwnd); break;
                default: break;
            }
            return 0;
        }

        case WM_TIMER: {
            if (wParam == ID_TIMER_TICK && g_hw && g_hw->isActiveState() && g_hw->pause_level == 0) {
                const int steps = (g_speed == 30) ? 3 : 1;
                const char* beforeState = g_hw->fsmStateName();
                g_hw->stepCycles(steps);
                const char* afterState = g_hw->fsmStateName();
                if (std::strcmp(beforeState, afterState) != 0) {
                    char tbuf[8], buf[160];
                    g_hw->formatMmss(tbuf);
                    std::snprintf(buf, sizeof(buf), "[clk=%llu] Automatic transition %s -> %s (%s).",
                                  static_cast<unsigned long long>(g_hw->clk_cycles),
                                  beforeState, afterState, tbuf);
                    g_hw->trace_msg = buf;
                }
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            return 0;
        }

        case WM_ERASEBKGND:
            return 1; // Prevent flicker; double-buffered in WM_PAINT

        case WM_PAINT: {
            PAINTSTRUCT ps;
            HDC hdc = BeginPaint(hwnd, &ps);
            paintDashboard(hwnd, hdc);
            EndPaint(hwnd, &ps);
            return 0;
        }

        case WM_DESTROY:
            KillTimer(hwnd, ID_TIMER_TICK);
            if (g_fontUi) {
                DeleteObject(g_fontUi);
                g_fontUi = nullptr;
            }
            PostQuitMessage(0);
            return 0;
    }
    return DefWindowProcA(hwnd, msg, wParam, lParam);
}

} // namespace

int WINAPI WinMain(HINSTANCE hInstance, HINSTANCE, LPSTR lpCmdLine, int nCmdShow) {
    if (lpCmdLine && std::strstr(lpCmdLine, "--self-test") != nullptr) {
        return runSelfTest();
    }

    PodiumHardware hw;
    g_hw = &hw;

    WNDCLASSEXA wc = {};
    wc.cbSize        = sizeof(wc);
    wc.style         = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc   = WndProc;
    wc.hInstance     = hInstance;
    wc.hCursor       = LoadCursor(nullptr, IDC_ARROW);
    wc.hIcon         = LoadIcon(nullptr, IDI_APPLICATION);
    wc.lpszClassName = "TbmmVerilatedPodiumWnd";
    RegisterClassExA(&wc);

    RECT wr = { 0, 0, 764, 454 };
    const DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
    AdjustWindowRect(&wr, style, FALSE);

    HWND hwnd = CreateWindowExA(
        0,
        wc.lpszClassName,
        "TBMM Speech Timer — Native Compiled VHDL Hardware (GHDL + Verilator)",
        style,
        CW_USEDEFAULT, CW_USEDEFAULT,
        wr.right - wr.left, wr.bottom - wr.top,
        nullptr, nullptr, hInstance, nullptr
    );
    if (!hwnd) {
        return 1;
    }

    ShowWindow(hwnd, nCmdShow);
    UpdateWindow(hwnd);

    MSG msg;
    while (GetMessageA(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageA(&msg);
    }
    g_hw = nullptr;
    return static_cast<int>(msg.wParam);
}
