# Fast CLI Vivado XSim Verification Script for TBMM Speech Timer
# Runs xvhdl -> xelab -> xsim inside sim/xsim_work using Windows 8.3 short paths
# so non-ASCII/space characters in parent directories never break Vivado tools.

$ErrorActionPreference = "Stop"

$VivadoBin = "C:\AMDDesignTools\2026.2\Vivado\bin"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RootDir   = Split-Path -Parent $ScriptDir
$WorkDir   = Join-Path $ScriptDir "xsim_work"

if (!(Test-Path $WorkDir)) {
    New-Item -ItemType Directory -Path $WorkDir | Out-Null
}

# Resolve 8.3 short path for safe Vivado CLI invocation
$fso = New-Object -ComObject Scripting.FileSystemObject
$ShortWorkDir = $fso.GetFolder($WorkDir).ShortPath

Push-Location $ShortWorkDir
try {
    Write-Host "=== [1/3] Compiling VHDL with Vivado xvhdl ===" -ForegroundColor Cyan
    & "$VivadoBin\xvhdl.bat" ..\..\rtl\tbmm_speech_timer.vhd ..\..\tb\tb_tbmm_speech_timer.vhd
    if ($LASTEXITCODE -ne 0) { throw "xvhdl failed with exit code $LASTEXITCODE" }

    Write-Host "=== [2/3] Elaborating with Vivado xelab ===" -ForegroundColor Cyan
    & "$VivadoBin\xelab.bat" -debug typical work.tb_tbmm_speech_timer -s tb_tbmm_speech_timer_sim
    if ($LASTEXITCODE -ne 0) { throw "xelab failed with exit code $LASTEXITCODE" }

    Write-Host "=== [3/3] Running Simulation with Vivado xsim ===" -ForegroundColor Cyan
    & "$VivadoBin\xsim.bat" tb_tbmm_speech_timer_sim -runall
    if ($LASTEXITCODE -ne 0) { throw "xsim failed with exit code $LASTEXITCODE" }
}
finally {
    Pop-Location
}
