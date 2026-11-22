# build.ps1 — Build & run 5-SIPP-AF under Icarus Verilog 12+ on Windows.
param([string]$Action = "sim")

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root

$IVL = "C:\iverilog\bin\iverilog.exe"
$VVP = "C:\iverilog\bin\vvp.exe"

if ($Action -eq "clean") {
    if (Test-Path "sim")            { Remove-Item -Recurse -Force "sim" }
    if (Test-Path "programs\build") { Remove-Item -Recurse -Force "programs\build" }
    Get-ChildItem -Filter "*.vcd"   -ErrorAction SilentlyContinue | Remove-Item
    Write-Host "Cleaned."
    return
}

New-Item -ItemType Directory -Force -Path "sim" | Out-Null
New-Item -ItemType Directory -Force -Path "programs\build" | Out-Null

python programs\build_smoke.py
if ($LASTEXITCODE -ne 0) { throw "build_smoke.py failed" }

$srcs = @(
    "rtl\core\five_sipp_af_pkg.sv",
    "rtl\core\five_sipp_af_fpu_dp.sv",
    "rtl\core\five_sipp_af_fpu_dcmp.sv",
    "rtl\core\five_sipp_af_fpu_cvt.sv",
    "rtl\core\five_sipp_af_fpu_f2f.sv",
    "rtl\core\five_sipp_af_fpu_fma.sv",
    "rtl\core\five_sipp_af_fdivsqrt_dp.sv",
    "shared\fpu\rtl\nandaka_fpu.sv",
    "shared\fpu\rtl\nandaka_fdivsqrt.sv",
    "rtl\core\five_sipp_af_alu.sv",
    "rtl\core\five_sipp_af_regfile.sv",
    "rtl\core\five_sipp_af_fregfile.sv",
    "rtl\core\five_sipp_af_decode.sv",
    "rtl\core\five_sipp_af_compress.sv",
    "rtl\core\five_sipp_af_hazard.sv",
    "rtl\core\five_sipp_af_pmp.sv",
    "rtl\core\five_sipp_af_csr.sv",
    "rtl\core\five_sipp_af_bpred.sv",
    "rtl\core\five_sipp_af_div.sv",
    "rtl\core\five_sipp_af_mmu.sv",
    # five_sipp_af_fpu.sv excluded from build: iverilog 12 lacks $bitstoshortreal.
    # Module compiles separately; reintegrate when moved to Verilator or a
    # hand-coded IEEE-754 fpu replaces the $real-based functional model.
    "rtl\core\five_sipp_af_core.sv",
    "rtl\soc\five_sipp_af_bram.sv",
    "rtl\soc\five_sipp_af_uart.sv",
    "rtl\soc\five_sipp_af_clint.sv",
    "rtl\soc\five_sipp_af_plic.sv",
    "rtl\soc\five_sipp_af_axi4lite.sv",
    "rtl\soc\five_sipp_af_l1icache.sv",
    "rtl\soc\five_sipp_af_l1dcache.sv",
    "rtl\soc\five_sipp_af_keccak.sv",
    "rtl\soc\five_sipp_af_trng.sv",
    "rtl\soc\five_sipp_af_ntt.sv",
    "rtl\soc\five_sipp_af_soc.sv",
    "rtl\core\five_sipp_af_assertions.sv",
    "tb\tb_five_sipp_af.sv"
)

Write-Host "Compiling..."
& $IVL -g2012 -I rtl\core -I rtl\soc -o sim\tb_five_sipp_af @srcs
if ($LASTEXITCODE -ne 0) { throw "iverilog failed" }

Write-Host "Running..."
$plusargs = @("+IMEM=programs\build\smoke.hex")
if ($Action -eq "trace") { $plusargs += "+TRACE=1" }
# tb_five_sipp_af always ends with $finish (vvp exits 0), so judge the verdict from
# its output: require the PASS line and no FAIL/assertion ERROR lines.
$out = & $VVP sim\tb_five_sipp_af @plusargs 2>&1
$outstr = $out -join "`n"
Write-Host $outstr
if (($outstr -match "\[TB\] PASS") -and -not ($outstr -match "\[TB\] FAIL|ERROR")) {
    Write-Host "== smoke: PASS =="
    exit 0
}
Write-Host "== smoke: FAIL (no PASS verdict, or FAIL/ERROR reported) =="
exit 1
