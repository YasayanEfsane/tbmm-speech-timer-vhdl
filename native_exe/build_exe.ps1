#-------------------------------------------------------------------------------
# Industry-Standard VHDL -> Native Windows .EXE Build Pipeline
#   1. GHDL (--synth --out=verilog) : Synthesizes rtl/tbmm_speech_timer.vhd
#   2. Verilator (--cc)             : Compiles RTL netlist into C++ hardware class
#   3. MinGW-w64 g++ (-static)      : Compiles & links standalone tbmm_podium.exe
#   4. Self-Test (--self-test)      : Verifies compiled hardware binary
#-------------------------------------------------------------------------------

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir   = Split-Path -Parent $ScriptDir
$SynthDir  = Join-Path $ScriptDir "synth"

if (!(Test-Path $SynthDir)) {
    New-Item -ItemType Directory -Path $SynthDir | Out-Null
}

# Resolve Windows 8.3 short paths so non-ASCII / space dirs work cleanly across tools
$fso = New-Object -ComObject Scripting.FileSystemObject
$ShortRoot   = $fso.GetFolder($RootDir).ShortPath
$ShortNative = $fso.GetFolder($ScriptDir).ShortPath
$ShortSynth  = $fso.GetFolder($SynthDir).ShortPath

$MsysBash = "C:\msys64\usr\bin\bash.exe"
if (!(Test-Path $MsysBash)) {
    throw "MSYS2 bash not found at $MsysBash. Install MSYS2 + mingw-w64-ucrt-x86_64-verilator first."
}

Push-Location $ShortRoot
try {
    Write-Host "=== [1/4] Synthesizing VHDL RTL to Verilog Netlist (GHDL --synth) ===" -ForegroundColor Cyan
    $verilogLines = & ghdl --synth --out=verilog -gCLK_FREQ=4 "rtl\tbmm_speech_timer.vhd" -e tbmm_speech_timer
    if ($LASTEXITCODE -ne 0) { throw "ghdl --synth failed with exit code $LASTEXITCODE" }
    $synthFile = Join-Path $ShortSynth "tbmm_speech_timer_synth.v"
    [System.IO.File]::WriteAllLines($synthFile, $verilogLines, [System.Text.Encoding]::ASCII)
    Write-Host "Generated synthesized netlist: $synthFile ($($verilogLines.Count) lines)"

    Write-Host "=== [2/4] Compiling Hardware Netlist to C++ (Verilator) ===" -ForegroundColor Cyan
    $objDir = Join-Path $ShortNative "obj_dir"
    if (Test-Path $objDir) {
        Remove-Item -Recurse -Force $objDir
    }
    $msysNativeDir = ($ShortNative -replace '\\', '/') -replace '^([A-Za-z]):', '/$1'
    $verilateCmd = "export MSYSTEM=UCRT64; export PATH=/ucrt64/bin:/usr/bin:`$PATH; cd '$msysNativeDir' && verilator --cc --no-timing -Wno-fatal --Mdir obj_dir --prefix Vtbmm_speech_timer synth/tbmm_speech_timer_synth.v"
    & $MsysBash -lc $verilateCmd
    if ($LASTEXITCODE -ne 0) { throw "Verilator C++ generation failed with exit code $LASTEXITCODE" }

    Write-Host "=== [3/4] Compiling & Statically Linking Standalone Win32 GUI tbmm_podium.exe ===" -ForegroundColor Cyan
    $linkCmd = @"
export MSYSTEM=UCRT64
export PATH=/ucrt64/bin:/usr/bin:`$PATH
cd '$msysNativeDir'
VROOT=`$(verilator --getenv VERILATOR_ROOT)
g++ -O2 -std=c++17 -static -mwindows \
  -Iobj_dir -I"`$VROOT/include" -I"`$VROOT/include/vltstd" \
  win32_podium_main.cpp \
  obj_dir/*.cpp \
  "`$VROOT/include/verilated.cpp" \
  "`$VROOT/include/verilated_threads.cpp" \
  -lgdi32 -luser32 -lpthread \
  -o ../tbmm_podium.exe
"@
    & $MsysBash -lc ($linkCmd -replace "`r", "")
    if ($LASTEXITCODE -ne 0) { throw "g++ linking failed with exit code $LASTEXITCODE" }

    Write-Host "=== [4/4] Running Compiled Hardware Binary Self-Test (tbmm_podium.exe --self-test) ===" -ForegroundColor Cyan
    $testOut = & (Join-Path $ShortRoot "tbmm_podium.exe") --self-test
    Write-Host $testOut
    if ($LASTEXITCODE -ne 0) { throw "tbmm_podium.exe --self-test failed with exit code $LASTEXITCODE" }

    Write-Host "SUCCESS: Standalone executable ready at $(Join-Path $RootDir 'tbmm_podium.exe')" -ForegroundColor Green
}
finally {
    Pop-Location
}
