# TBMM (Grand National Assembly of Turkey) Speech Timer — VHDL (Vivado Simulation)

A synthesizable, cycle-accurate **TBMM Parliamentary Speech Timer** implemented in IEEE **VHDL-93 / VHDL-2002** (`IEEE.STD_LOGIC_1164` & `IEEE.NUMERIC_STD`) and verified end-to-end in **AMD/Xilinx Vivado 2026.2 (`xsim`)** and **GHDL 6.0.0 (`--std=93c`)**.

---

## 1. Repository Structure

| Path | Purpose |
| :--- | :--- |
| [rtl/tbmm_speech_timer.vhd](rtl/tbmm_speech_timer.vhd) | Synthesizable RTL module (`tbmm_speech_timer`) implementing the 1 Hz divider, 5-state parliamentary FSM, chair controls, and division-free `MM:SS` BCD encoder. |
| [tb/tb_tbmm_speech_timer.vhd](tb/tb_tbmm_speech_timer.vhd) | Self-checking testbench (`tb_tbmm_speech_timer`) with `CLK_FREQ => 4` speedup, continuous protocol invariant monitor, and 6 verification scenarios. |
| [sim/tb_tbmm_speech_timer_behav.wcfg](sim/tb_tbmm_speech_timer_behav.wcfg) | Vivado XSim waveform configuration grouping Clock/Reset, Chair Controls, `MM:SS` BCD outputs, Audio/LEDs, and DUT internal state (`state`, `rem_sec`, `div_cnt`, `tick_1hz`). |
| [sim/create_vivado_project.tcl](sim/create_vivado_project.tcl) | Portable Tcl script that generates [vivado_proj/tbmm_speech_timer.xpr](vivado_proj/tbmm_speech_timer.xpr) and optionally runs batch verification (`-tclargs -verify`). |
| [sim/run_xsim_cli.ps1](sim/run_xsim_cli.ps1) | Fast PowerShell CLI script executing `xvhdl` -> `xelab` -> `xsim -runall` using Windows 8.3 short paths. |
| [sim/tb_live_podium_bridge.vhd](sim/tb_live_podium_bridge.vhd) | Interactive VHDL-2008 GHDL stdin/stdout co-simulation bridge wrapping `tbmm_speech_timer` (`CLK_FREQ => 4`). |
| [sim/live_podium_ghdl.py](sim/live_podium_ghdl.py) | Local web podium UI & HTTP bridge driving `rtl/tbmm_speech_timer.vhd` live inside GHDL (`--self-test` supported). |
| [vivado_proj/tbmm_speech_timer.xpr](vivado_proj/tbmm_speech_timer.xpr) | Pre-generated AMD Vivado 2026.2 project ready for immediate GUI opening and waveform inspection. |
| [tbmm_podium.exe](tbmm_podium.exe) | Standalone native 64-bit Windows GUI desktop program compiled directly from `rtl/tbmm_speech_timer.vhd` (`GHDL --synth` -> `Verilator` C++ -> `MinGW-w64 g++ -static -mwindows`). |
| [native_exe/win32_podium_main.cpp](native_exe/win32_podium_main.cpp) | Native Win32 GDI desktop GUI host and headless `--self-test` harness driving Verilator's `Vtbmm_speech_timer` hardware class. |
| [native_exe/build_exe.ps1](native_exe/build_exe.ps1) | Automated native build script (`GHDL --synth` -> `Verilator` -> `g++` -> `tbmm_podium.exe`). |

---

## 2. System Architecture & Block Diagram

```mermaid
flowchart LR
    CLK["clk / rst"] --> DIV["Parametric 1 Hz Divider<br/>(div_cnt: 0 .. CLK_FREQ-1)<br/>Freezes on pause='1'"]
    CTRL["start, pause, stop, ext_time"] --> FSM["Parliamentary FSM<br/>(ST_IDLE, ST_MAIN_5M,<br/>ST_AUTO_30S, ST_EXT_TIME,<br/>ST_FINISHED)"]
    DIV -->|"tick_1hz (1-cycle enable)"| FSM
    FSM -->|"rem_sec (0..300)"| BCD["Division-Free<br/>Binary-to-BCD Decoder"]
    FSM --> OUT["mic_on, warn_out,<br/>led_5m, led_30s,<br/>led_ext, led_paused"]
    BCD --> DISP["bcd_min_tens, bcd_min_ones,<br/>bcd_sec_tens, bcd_sec_ones"]
```

### Entity Interface (`tbmm_speech_timer`)

#### Generic
| Generic | Type | Default | Description |
| :--- | :--- | :--- | :--- |
| `CLK_FREQ` | `integer` | `100_000_000` | Number of `clk` cycles per 1 simulated/real second (`>= 1`). Overridden to `4` in `tb_tbmm_speech_timer`. |

#### Ports
| Port | Direction | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk` | `in` | `1` | Synchronous system clock (rising-edge triggered). |
| `rst` | `in` | `1` | Synchronous active-high reset; returns timer to `ST_IDLE` (`00:00`, all outputs `'0'`). |
| `start` | `in` | `1` | Loads `05:00` (`300` s) and enters `ST_MAIN_5M` from `ST_IDLE` or `ST_FINISHED`. |
| `pause` | `in` | `1` | Level-sensitive pause/resume in active states; freezes `rem_sec` and `div_cnt`, forces `mic_on = '0'`, and asserts `led_paused = '1'`. |
| `stop` | `in` | `1` | Immediate cutoff/mute in any active state (even while `pause = '1'`), forcing `00:00`, `mic_on = '0'`, `warn_out = '0'`, and `ST_FINISHED`. |
| `ext_time` | `in` | `1` | One-time `+02:30` (`+150` s) additive extension; honored **only** in `ST_AUTO_30S` when `pause = '0'` and `stop = '0'`. |
| `mic_on` | `out` | `1` | `'1'` when in an active speaking state (`ST_MAIN_5M`, `ST_AUTO_30S`, `ST_EXT_TIME`) and `pause = '0'`. |
| `warn_out` | `out` | `1` | `'1'` throughout `ST_AUTO_30S`, and in `ST_EXT_TIME` when `0 < rem_sec <= 30`. |
| `led_5m` | `out` | `1` | `'1'` in `ST_MAIN_5M`. |
| `led_30s` | `out` | `1` | `'1'` in `ST_AUTO_30S`. |
| `led_ext` | `out` | `1` | `'1'` in `ST_EXT_TIME`. |
| `led_paused` | `out` | `1` | `'1'` in any active state when `pause = '1'`. |
| `bcd_min_tens` | `out` | `4` | BCD minutes tens digit (`0`). |
| `bcd_min_ones` | `out` | `4` | BCD minutes ones digit (`0`–`5`). |
| `bcd_sec_tens` | `out` | `4` | BCD seconds tens digit (`0`–`5`). |
| `bcd_sec_ones` | `out` | `4` | BCD seconds ones digit (`0`–`9`). |

---

## 3. FSM State Diagram & Priority Rules

```mermaid
stateDiagram-v2
    [*] --> ST_IDLE : "rst='1'"
    ST_IDLE --> ST_MAIN_5M : "start='1' / rem_sec<=300"
    ST_MAIN_5M --> ST_AUTO_30S : "tick_1hz='1' & rem_sec=1 / rem_sec<=30"
    ST_MAIN_5M --> ST_FINISHED : "stop='1' / rem_sec<=0"
    ST_AUTO_30S --> ST_EXT_TIME : "ext_time='1' & pause='0' / rem_sec+=150 (or +149 on tick)"
    ST_AUTO_30S --> ST_FINISHED : "stop='1' OR (tick_1hz='1' & rem_sec=1)"
    ST_EXT_TIME --> ST_FINISHED : "stop='1' OR (tick_1hz='1' & rem_sec=1)"
    ST_FINISHED --> ST_MAIN_5M : "start='1' / rem_sec<=300"
    ST_FINISHED --> ST_IDLE : "rst='1'"
```

### Synchronous Control Priority (Per Clock Edge)
1. **`rst = '1'` (Highest Priority):** Resets `state <= ST_IDLE`, `rem_sec <= 0`, `div_cnt <= 0`.
2. **`stop = '1'` (Active States):** Overrides `pause` and `ext_time`; clears `rem_sec <= 0`, `div_cnt <= 0`, and enters `ST_FINISHED`.
3. **`pause = '1'` (Active States):** Freezes both `rem_sec` and `div_cnt`, suppresses `tick_1hz`, ignores `ext_time`, drops `mic_on <= '0'`, and asserts `led_paused <= '1'`.
4. **`ext_time = '1'` (`ST_AUTO_30S` only, `pause = '0'`):** Ignored in `ST_IDLE`, `ST_MAIN_5M`, `ST_EXT_TIME`, and `ST_FINISHED` (never latched).

---

## 4. Cycle-Accurate Timing & Design Guarantees

### Exact Second Accuracy (Zero Off-by-One)
- `div_cnt` counts `0, 1, ..., CLK_FREQ - 1` inside active unpaused states.
- `tick_1hz` is generated combinationally:
  `tick_1hz <= '1' when (is_active = '1' and pause = '0' and stop = '0' and div_cnt = CLK_FREQ - 1) else '0';`
- When `start = '1'` transitions into `ST_MAIN_5M`, `rem_sec` loads `300` (`05:00`) and `div_cnt` loads `0`. Thus every second stays visible for **exact `CLK_FREQ` unpaused cycles**.
- When `rem_sec = 1` (`00:01`) and `tick_1hz = '1'` in `ST_MAIN_5M`, the FSM transitions **directly** to `ST_AUTO_30S` with `rem_sec <= 30` (`00:30`), avoiding any `00:00` stall cycle (`300 * CLK_FREQ` cycles total for `ST_MAIN_5M`).

### Seamless Additive Extension (`+150` s) & Fractional-Second Preservation
- When `ext_time = '1'` in `ST_AUTO_30S` (`pause = '0'`), `div_cnt` continues uninterrupted into `ST_EXT_TIME`:
  - If `tick_1hz = '0'`, `rem_sec <= rem_sec + 150` (e.g., `00:12 -> 02:42`, `00:30 -> 03:00`).
  - If `tick_1hz = '1'` on the exact cycle `ext_time = '1'` is sampled, `rem_sec <= rem_sec + 149` (accounting for the `-1` second that just elapsed plus `+150`, e.g., rescuing `00:01` to `02:30`).
- Consequently, **any** extended speech lasts **exact `480 * CLK_FREQ` active clock cycles** (`8` minutes total).

### Division-Free Synthesizable Binary-to-BCD (`MM:SS`)
- `p_bin_to_bcd` maps `rem_sec` (`0..300`) to `bcd_min_tens`, `bcd_min_ones`, `bcd_sec_tens`, and `bcd_sec_ones` using threshold comparisons and subtraction (`>= 300, >= 240, ...` and `>= 50, >= 40, ...`) without `/` or `mod` operators, synthesizing cleanly with zero inferred latches.

### Simulation Speedup Math
| Configuration | `CLK_FREQ` | Clock Period | 1 Simulated Second | Full 8-Minute Extended Speech |
| :--- | :---: | :---: | :---: | :---: |
| Real Hardware (100 MHz) | `100_000_000` | `10 ns` | `1.0 s` | `480.0 s` (`4.8e10` cycles) |
| Vivado Simulation (`tb`) | `4` | `10 ns` | `40 ns` | `19.2 us` (`1920` cycles) |

---

## 5. Verification Results (Observed Runs)

All 6 testbench scenarios plus continuous cycle-by-cycle invariant monitors (`mic_on` vs `led_paused` exclusion, phase LED one-hot mutual exclusion, BCD bounds `<= 300`, `warn_out` window, and exact cycle counters) were executed and verified:

| Scenario | Verified Behavior | Expected Active Cycles | Observed Result |
| :--- | :--- | :---: | :---: |
| **1. Reset & IDLE Immunity** | `00:00`, all outputs `'0'`, `pause`/`stop`/`ext_time` ignored in `ST_IDLE`. | `0` | **PASS (0 errors)** |
| **2. Full Unextended Speech** | `05:00` -> `00:01` -> direct `00:30` (no `00:00` stall) -> `00:00` `ST_FINISHED`; premature `ext_time` at `04:00` & `00:20` ignored. | `1200 + 120 = 1320` | **PASS (0 errors)** |
| **3. Restart & Additive Ext.** | Direct `start` from `ST_FINISHED`; `00:12 + 02:30 = 02:42`; repeat `ext_time` ignored at `02:00` & `00:15`; `warn_out` asserts at `00:30..00:01`. | `1920` | **PASS (0 errors)** |
| **4. Boundary Extensions** | **4A:** `00:30 + 02:30 = 03:00` max display. **4B:** Final-tick `00:01` rescue to `02:30`. | `1920` (4B) | **PASS (0 errors)** |
| **5. Chair `pause` Freeze** | Mid-second `pause` freezes `rem_sec` & `div_cnt` (resumes in exact remaining fractional cycles); `ext_time` ignored while paused on `div_cnt = CLK_FREQ - 1`. | Exact fractional match | **PASS (0 errors)** |
| **6. Chair `stop` & `rst`** | Immediate `stop` cutoff in `ST_EXT_TIME`, `ST_MAIN_5M`, and paused `ST_AUTO_30S`; synchronous `rst` returns to `ST_IDLE`. | Immediate `00:00` | **PASS (0 errors)** |

### Tool Verification Summary
- **AMD Vivado 2026.2 Simulator (`xvhdl`, `xelab`, `xsim`):** Passed at `88397 ns` with `ALL TBMM SPEECH TIMER VERIFICATION TESTS PASSED (0 ERRORS)`.
- **AMD Vivado 2026.2 Project-Mode (`launch_simulation -mode behavioral` + `.wcfg`):** Passed at `88397 ns` with `0` errors.
- **AMD Vivado 2026.2 RTL Elaboration (`synth_design -rtl -top tbmm_speech_timer -part xc7a100tcsg324-1`):** Completed with `0` errors, `0` critical warnings, and `0` inferred latches (run via ASCII short path due to Windows non-ASCII parent folder name).
- **GHDL 6.0.0 (`--std=93c`):** Compiled and passed at `@88397ns` with `0` errors and `0` warnings.

---

## 6. How to Run in AMD Vivado

### Option A: Open Pre-Built Project in Vivado GUI
1. Launch **Vivado 2026.2** and open [vivado_proj/tbmm_speech_timer.xpr](vivado_proj/tbmm_speech_timer.xpr).
2. In the Flow Navigator, click **Simulation -> Run Simulation -> Run Behavioral Simulation**.
3. The waveform viewer automatically opens [sim/tb_tbmm_speech_timer_behav.wcfg](sim/tb_tbmm_speech_timer_behav.wcfg) showing `mmss_bcd` (`0500` .. `0030` .. `0242` .. `0000`) alongside all controls, LEDs, and internal DUT signals.

### Option B: Fast Command-Line Simulation (`xsim`)
From PowerShell:
```powershell
powershell -ExecutionPolicy Bypass -File sim\run_xsim_cli.ps1
```

### Option C: Regenerate Project & Verify in Batch Mode
From PowerShell (using short path if the parent path contains spaces/non-ASCII characters):
```powershell
C:\AMDDesignTools\2026.2\Vivado\bin\vivado.bat -mode batch -nolog -nojournal -source sim/create_vivado_project.tcl -tclargs -verify
```

### Option D: Interactive Clickable Live Podium (GHDL Hardware-in-the-Loop)
Launch a local clickable podium in your browser whose clock ticks, BCD outputs, LEDs, and chair controls execute [rtl/tbmm_speech_timer.vhd](rtl/tbmm_speech_timer.vhd) live inside GHDL:
```powershell
python sim\live_podium_ghdl.py
```
To run the automated GHDL co-simulation smoke test without opening a browser:
```powershell
python sim\live_podium_ghdl.py --self-test
```

### Option E: Standalone Native Windows Desktop Program (`tbmm_podium.exe`)
Double-click [tbmm_podium.exe](tbmm_podium.exe) directly in Windows File Explorer — **no Python, no PowerShell, no browser, and no external DLLs required**.

- **Compilation Pipeline:** `rtl/tbmm_speech_timer.vhd` -> `ghdl --synth --out=verilog -gCLK_FREQ=4` -> `verilator --cc` (`Vtbmm_speech_timer`) -> `g++ -O2 -std=c++17 -static -mwindows` ([native_exe/win32_podium_main.cpp](native_exe/win32_podium_main.cpp)).
- **To rebuild `tbmm_podium.exe` after any VHDL edit:**
  ```powershell
  powershell -ExecutionPolicy Bypass -File native_exe\build_exe.ps1
  ```
- **To run the built-in compiled hardware self-test:**
  ```powershell
  .\tbmm_podium.exe --self-test
  ```
