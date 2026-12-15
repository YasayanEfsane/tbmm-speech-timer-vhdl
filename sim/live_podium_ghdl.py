#!/usr/bin/env python3
"""
Interactive Hardware-in-the-Loop TBMM Speech Timer Podium (GHDL Co-Simulation).

Compiles rtl/tbmm_speech_timer.vhd and sim/tb_live_podium_bridge.vhd using GHDL,
drives the live VHDL DUT over stdin/stdout pipes, and serves a clickable browser
podium UI on localhost (or runs an automated smoke test with --self-test).
"""

from __future__ import annotations

import argparse
import ctypes
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def short_path(path: Path) -> str:
    """Return Windows 8.3 short path when available so GHDL handles non-ASCII dirs."""
    resolved = str(path.resolve())
    if os.name == "nt":
        buf = ctypes.create_unicode_buffer(1024)
        ret = ctypes.windll.kernel32.GetShortPathNameW(resolved, buf, len(buf))
        if ret > 0:
            return buf.value
    return resolved


class GhdlPodiumEngine:
    """Thread-safe controller wrapping a live GHDL tb_live_podium_bridge process."""

    def __init__(self, root_dir: Path) -> None:
        self.root_dir = root_dir
        self.rtl_file = root_dir / "rtl" / "tbmm_speech_timer.vhd"
        self.bridge_file = root_dir / "sim" / "tb_live_podium_bridge.vhd"
        if not self.rtl_file.exists() or not self.bridge_file.exists():
            raise FileNotFoundError(
                f"Missing VHDL sources: {self.rtl_file} or {self.bridge_file}"
            )

        self.work_dir = Path(tempfile.mkdtemp(prefix="tbmm_ghdl_"))
        self.short_work = short_path(self.work_dir)
        self.lock = threading.Lock()
        self.proc: subprocess.Popen[str] | None = None
        self.last_state: dict[str, object] = {}

        self._compile_and_launch()

    def _compile_and_launch(self) -> None:
        rtl_s = short_path(self.rtl_file)
        bridge_s = short_path(self.bridge_file)

        subprocess.run(
            ["ghdl", "-a", "--std=08", f"--workdir={self.short_work}", rtl_s, bridge_s],
            cwd=self.short_work,
            check=True,
        )
        subprocess.run(
            ["ghdl", "-e", "--std=08", f"--workdir={self.short_work}", "tb_live_podium_bridge"],
            cwd=self.short_work,
            check=True,
        )
        self.proc = subprocess.Popen(
            ["ghdl", "-r", "--std=08", f"--workdir={self.short_work}", "tb_live_podium_bridge"],
            cwd=self.short_work,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
        )
        # Initial synchronous reset into ST_IDLE
        self.step(rst=1, start=0, pause=0, stop=0, ext_time=0, cycles=2)
        self.step(rst=0, start=0, pause=0, stop=0, ext_time=0, cycles=0)

    def step(
        self,
        rst: int = 0,
        start: int = 0,
        pause: int = 0,
        stop: int = 0,
        ext_time: int = 0,
        cycles: int = 1,
    ) -> dict[str, object]:
        with self.lock:
            if self.proc is None or self.proc.poll() is not None:
                raise RuntimeError("GHDL bridge process is not running.")
            assert self.proc.stdin is not None and self.proc.stdout is not None

            cmd = f"{int(bool(rst))} {int(bool(start))} {int(bool(pause))} {int(bool(stop))} {int(bool(ext_time))} {max(0, int(cycles))}\n"
            self.proc.stdin.write(cmd)
            self.proc.stdin.flush()

            while True:
                line = self.proc.stdout.readline()
                if not line:
                    raise RuntimeError("GHDL bridge terminated unexpectedly.")
                line = line.strip()
                if line.startswith("S "):
                    parts = line.split()
                    if len(parts) != 12:
                        raise RuntimeError(f"Malformed GHDL state line: {line}")
                    mic_on, warn_out, l5m, l30s, lext, lpaused, mt, mo, st, so, cyc = (
                        int(x) for x in parts[1:]
                    )
                    if l5m:
                        fsm = "ST_MAIN_5M"
                    elif l30s:
                        fsm = "ST_AUTO_30S"
                    elif lext:
                        fsm = "ST_EXT_TIME"
                    elif cyc > 0 and (rst == 0):
                        fsm = "ST_IDLE / ST_FINISHED"
                    else:
                        fsm = "ST_IDLE"

                    rem_sec = ((mt * 10 + mo) * 60) + (st * 10 + so)
                    self.last_state = {
                        "mic_on": mic_on,
                        "warn_out": warn_out,
                        "led_5m": l5m,
                        "led_30s": l30s,
                        "led_ext": lext,
                        "led_paused": lpaused,
                        "bcd_min_tens": mt,
                        "bcd_min_ones": mo,
                        "bcd_sec_tens": st,
                        "bcd_sec_ones": so,
                        "mmss": f"{mt}{mo}:{st}{so}",
                        "mmss_hex": f"0x{mt}{mo}{st}{so}",
                        "rem_sec": rem_sec,
                        "cycle_cnt": cyc,
                        "fsm_label": fsm,
                    }
                    return self.last_state

    def close(self) -> None:
        with self.lock:
            if self.proc is not None and self.proc.poll() is None:
                try:
                    assert self.proc.stdin is not None
                    self.proc.stdin.write("Q\n")
                    self.proc.stdin.flush()
                    self.proc.wait(timeout=3)
                except Exception:
                    self.proc.kill()
            self.proc = None
        shutil.rmtree(self.work_dir, ignore_errors=True)


HTML_PAGE = r"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>TBMM Live Podium — GHDL VHDL Co-Simulation</title>
  <style>
    :root {
      --bg: #0f172a;
      --card: #1e293b;
      --border: #334155;
      --text: #f8fafc;
      --muted: #94a3b8;
      --primary: #3b82f6;
      --success: #22c55e;
      --warning: #f59e0b;
      --error: #ef4444;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      padding: 24px;
      font-family: system-ui, -apple-system, Segoe UI, Roboto, sans-serif;
      background: var(--bg);
      color: var(--text);
      display: flex;
      justify-content: center;
    }
    .wrap { width: 100%; max-width: 780px; display: flex; flex-direction: column; gap: 16px; }
    .card {
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 16px;
    }
    .row { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 10px; }
    .mono { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }
    .badge {
      padding: 4px 10px;
      border-radius: 999px;
      border: 1px solid var(--border);
      font-size: 13px;
      font-weight: 600;
    }
    .timer {
      font-size: 72px;
      font-weight: 800;
      letter-spacing: 3px;
      line-height: 1;
      font-variant-numeric: tabular-nums;
      margin: 12px 0;
    }
    .leds { display: grid; grid-template-columns: repeat(auto-fit, minmax(140px, 1fr)); gap: 10px; }
    .led {
      display: flex;
      align-items: center;
      gap: 8px;
      padding: 10px 12px;
      border-radius: 8px;
      border: 1px solid var(--border);
      color: var(--muted);
      font-size: 13px;
    }
    .dot { width: 10px; height: 10px; border-radius: 50%; background: currentColor; }
    .controls { display: flex; flex-wrap: wrap; gap: 10px; }
    button, select {
      font: inherit;
      font-size: 14px;
      font-weight: 600;
      padding: 10px 16px;
      border-radius: 8px;
      border: 1px solid var(--border);
      background: #0f172a;
      color: var(--text);
      cursor: pointer;
    }
    button:hover { opacity: 0.9; }
    button.primary { background: var(--primary); border-color: var(--primary); }
    button.danger { border-color: var(--error); color: var(--error); }
    .log {
      font-size: 12px;
      color: var(--muted);
      max-height: 140px;
      overflow-y: auto;
      line-height: 1.5;
    }
  </style>
</head>
<body>
  <div class="wrap">
    <div class="card row">
      <div>
        <div style="font-size: 18px; font-weight: 700;">TBMM Live Podium (GHDL VHDL Hardware-in-the-Loop)</div>
        <div style="font-size: 13px; color: var(--muted);">Directly executing <span class="mono">rtl/tbmm_speech_timer.vhd</span> (<span class="mono">CLK_FREQ = 4</span>)</div>
      </div>
      <div style="display:flex; gap:8px; flex-wrap:wrap; align-items:center;">
        <span id="fsmBadge" class="badge mono">ST_IDLE</span>
        <span id="micBadge" class="badge mono">MIC OFF</span>
        <span id="warnBadge" class="badge mono">WARN 0</span>
      </div>
    </div>

    <div class="card">
      <div class="row" style="font-size:13px; color: var(--muted);">
        <span>BCD Output Ports (<span class="mono">MM:SS</span>)</span>
        <span id="bcdHex" class="mono">mmss_bcd = 0x0000 | clk = 0</span>
      </div>
      <div id="timeDisplay" class="timer mono">00:00</div>
      <div id="nibbles" class="mono" style="font-size:13px; color:var(--muted);">0000 0000 : 0000 0000</div>
    </div>

    <div class="card leds">
      <div id="led5m" class="led mono"><span class="dot"></span><span>led_5m</span></div>
      <div id="led30s" class="led mono"><span class="dot"></span><span>led_30s</span></div>
      <div id="ledExt" class="led mono"><span class="dot"></span><span>led_ext</span></div>
      <div id="ledPaused" class="led mono"><span class="dot"></span><span>led_paused</span></div>
    </div>

    <div class="card" style="display:flex; flex-direction:column; gap:12px;">
      <div class="controls">
        <button id="btnStart" class="primary">start (05:00)</button>
        <button id="btnPause">pause: OFF</button>
        <button id="btnExt">ext_time (+02:30)</button>
        <button id="btnStop" class="danger">stop (Cutoff)</button>
        <button id="btnRst">rst</button>
      </div>
      <div class="row">
        <div class="controls">
          <select id="speedSel">
            <option value="1">Speed: 1x (4 clk/s)</option>
            <option value="10" selected>Speed: 10x (40 clk/s)</option>
            <option value="40">Speed: 40x (160 clk/s)</option>
            <option value="0">Speed: Manual</option>
          </select>
          <button id="btnStep1">+1 clk</button>
          <button id="btnSkip3">Skip to 00:03</button>
        </div>
        <span id="statusLine" class="mono" style="font-size:12px; color:var(--muted);">GHDL ready.</span>
      </div>
    </div>

    <div class="card">
      <div style="font-size:13px; font-weight:600; margin-bottom:6px;">Live GHDL Event Log</div>
      <div id="logBox" class="log mono"></div>
    </div>
  </div>

  <script>
    let pauseLevel = 0;
    let speed = 10;
    let ticker = null;
    let busy = false;
    let lastState = null;

    function addLog(msg) {
      const box = document.getElementById("logBox");
      const line = document.createElement("div");
      line.textContent = msg;
      box.prepend(line);
      while (box.children.length > 30) box.removeChild(box.lastChild);
    }

    function bin4(n) { return n.toString(2).padStart(4, "0"); }

    function styleLed(id, on, color) {
      const el = document.getElementById(id);
      el.style.borderColor = on ? color : "var(--border)";
      el.style.color = on ? color : "var(--muted)";
      el.style.fontWeight = on ? "700" : "400";
    }

    function render(s) {
      lastState = s;
      document.getElementById("fsmBadge").textContent = s.fsm_label;
      const micEl = document.getElementById("micBadge");
      micEl.textContent = s.mic_on ? "MIC ON" : "MIC OFF";
      micEl.style.color = s.mic_on ? "var(--success)" : "var(--muted)";
      micEl.style.borderColor = s.mic_on ? "var(--success)" : "var(--border)";

      const warnEl = document.getElementById("warnBadge");
      warnEl.textContent = s.warn_out ? "WARN 1" : "WARN 0";
      warnEl.style.color = s.warn_out ? "var(--warning)" : "var(--muted)";
      warnEl.style.borderColor = s.warn_out ? "var(--warning)" : "var(--border)";

      const tEl = document.getElementById("timeDisplay");
      tEl.textContent = s.mmss;
      tEl.style.color = s.led_paused ? "var(--muted)" : (s.warn_out ? "var(--warning)" : (s.mic_on ? "var(--text)" : "var(--muted)"));

      document.getElementById("bcdHex").textContent = `mmss_bcd = ${s.mmss_hex} | clk = ${s.cycle_cnt}`;
      document.getElementById("nibbles").textContent =
        `${bin4(s.bcd_min_tens)} ${bin4(s.bcd_min_ones)} : ${bin4(s.bcd_sec_tens)} ${bin4(s.bcd_sec_ones)}`;

      styleLed("led5m", s.led_5m, "var(--success)");
      styleLed("led30s", s.led_30s, "var(--warning)");
      styleLed("ledExt", s.led_ext, "var(--primary)");
      styleLed("ledPaused", s.led_paused, "var(--warning)");

      const btnPause = document.getElementById("btnPause");
      btnPause.textContent = pauseLevel ? "pause: ON (Frozen)" : "pause: OFF";
      btnPause.style.borderColor = pauseLevel ? "var(--warning)" : "var(--border)";
    }

    async function sendStep(payload, note) {
      if (busy) return;
      busy = true;
      try {
        const res = await fetch("/api/step", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            rst: payload.rst || 0,
            start: payload.start || 0,
            pause: pauseLevel,
            stop: payload.stop || 0,
            ext_time: payload.ext_time || 0,
            cycles: payload.cycles !== undefined ? payload.cycles : 1
          })
        });
        const data = await res.json();
        render(data);
        if (note) {
          document.getElementById("statusLine").textContent = note;
          addLog(`[clk=${data.cycle_cnt}] ${note} -> ${data.mmss} (${data.fsm_label})`);
        }
      } finally {
        busy = false;
      }
    }

    function restartTicker() {
      if (ticker) clearInterval(ticker);
      ticker = null;
      if (speed === 0) return;
      const intervalMs = speed === 1 ? 250 : 50;
      const cyclesPerTick = speed === 1 ? 1 : (speed === 10 ? 2 : 8);
      ticker = setInterval(() => {
        if (!busy && lastState && (lastState.led_5m || lastState.led_30s || lastState.led_ext) && !pauseLevel) {
          sendStep({ cycles: cyclesPerTick });
        }
      }, intervalMs);
    }

    document.getElementById("btnStart").onclick = () => sendStep({ start: 1, cycles: 1 }, "start=1");
    document.getElementById("btnPause").onclick = () => {
      pauseLevel = pauseLevel ? 0 : 1;
      sendStep({ cycles: 0 }, `pause=${pauseLevel}`);
    };
    document.getElementById("btnExt").onclick = () => sendStep({ ext_time: 1, cycles: 1 }, "ext_time=1");
    document.getElementById("btnStop").onclick = () => sendStep({ stop: 1, cycles: 1 }, "stop=1");
    document.getElementById("btnRst").onclick = () => {
      pauseLevel = 0;
      sendStep({ rst: 1, cycles: 1 }, "rst=1");
    };
    document.getElementById("btnStep1").onclick = () => sendStep({ cycles: 1 }, "+1 clk");
    document.getElementById("btnSkip3").onclick = () => {
      if (!lastState || (!lastState.led_5m && !lastState.led_30s && !lastState.led_ext) || pauseLevel) return;
      const cyclesToSkip = Math.max(0, (lastState.rem_sec - 3) * 4);
      if (cyclesToSkip > 0) sendStep({ cycles: cyclesToSkip }, `Fast-forwarded ${cyclesToSkip} clks`);
    };
    document.getElementById("speedSel").onchange = (e) => {
      speed = parseInt(e.target.value, 10);
      restartTicker();
    };

    sendStep({ cycles: 0 }, "Connected to live GHDL bridge");
    restartTicker();
  </script>
</body>
</html>
"""


def make_handler(engine: GhdlPodiumEngine):
    class PodiumHandler(BaseHTTPRequestHandler):
        def log_message(self, format: str, *args: object) -> None:
            return

        def do_GET(self) -> None:
            if self.path == "/" or self.path == "/index.html":
                body = HTML_PAGE.encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            elif self.path == "/api/state":
                body = json.dumps(engine.last_state).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            else:
                self.send_error(404)

        def do_POST(self) -> None:
            if self.path != "/api/step":
                self.send_error(404)
                return
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length) if length > 0 else b"{}"
            payload = json.loads(raw.decode("utf-8"))
            state = engine.step(
                rst=int(payload.get("rst", 0)),
                start=int(payload.get("start", 0)),
                pause=int(payload.get("pause", 0)),
                stop=int(payload.get("stop", 0)),
                ext_time=int(payload.get("ext_time", 0)),
                cycles=int(payload.get("cycles", 1)),
            )
            body = json.dumps(state).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    return PodiumHandler


def run_self_test(engine: GhdlPodiumEngine) -> None:
    s0 = engine.last_state
    assert s0["mmss"] == "00:00" and s0["mic_on"] == 0, f"Unexpected IDLE: {s0}"

    s1 = engine.step(start=1, cycles=1)
    assert s1["mmss"] == "05:00" and s1["mic_on"] == 1 and s1["led_5m"] == 1 and s1["warn_out"] == 0, f"Unexpected MAIN_5M: {s1}"

    s2 = engine.step(cycles=1200)
    assert s2["mmss"] == "00:30" and s2["led_30s"] == 1 and s2["warn_out"] == 1, f"Unexpected AUTO_30S: {s2}"

    s3 = engine.step(cycles=72)
    assert s3["mmss"] == "00:12" and s3["led_30s"] == 1, f"Unexpected 00:12: {s3}"

    s4 = engine.step(ext_time=1, cycles=1)
    assert s4["mmss"] == "02:42" and s4["led_ext"] == 1 and s4["warn_out"] == 0, f"Unexpected EXT_TIME: {s4}"

    s5 = engine.step(pause=1, cycles=0)
    assert s5["mic_on"] == 0 and s5["led_paused"] == 1 and s5["mmss"] == "02:42", f"Unexpected pause: {s5}"

    s6 = engine.step(pause=1, stop=1, cycles=1)
    assert s6["mmss"] == "00:00" and s6["mic_on"] == 0 and s6["warn_out"] == 0 and s6["led_paused"] == 0 and s6["led_ext"] == 0, f"Unexpected stop: {s6}"

    print("GHDL LIVE PODIUM SELF-TEST PASSED")


def main() -> int:
    parser = argparse.ArgumentParser(description="TBMM Live Podium GHDL Co-Simulation Server")
    parser.add_argument("--port", type=int, default=8765, help="HTTP port (default: 8765)")
    parser.add_argument("--no-browser", action="store_true", help="Do not auto-open browser")
    parser.add_argument("--self-test", action="store_true", help="Run automated GHDL bridge smoke test and exit")
    args = parser.parse_args()

    root_dir = Path(__file__).resolve().parent.parent
    engine = GhdlPodiumEngine(root_dir)
    try:
        if args.self_test:
            run_self_test(engine)
            return 0

        handler_cls = make_handler(engine)
        try:
            server = ThreadingHTTPServer(("127.0.0.1", args.port), handler_cls)
        except OSError:
            server = ThreadingHTTPServer(("127.0.0.1", 0), handler_cls)

        url = f"http://127.0.0.1:{server.server_port}/"
        print(f"TBMM GHDL Live Podium running at {url}")
        print("Press Ctrl+C to stop.")
        if not args.no_browser:
            webbrowser.open(url)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            print("\nShutting down live podium...")
        finally:
            server.server_close()
    finally:
        engine.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
