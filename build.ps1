# build.ps1 — Build & run Trishul under Icarus Verilog 12+ on Windows.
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
    "rtl\core\trishul_pkg.sv",
    "rtl\core\trishul_fpu_dp.sv",
    "rtl\core\trishul_fpu_dcmp.sv",
    "rtl\core\trishul_fpu_cvt.sv",
    "rtl\core\trishul_fpu_f2f.sv",
    "rtl\core\trishul_fpu_fma.sv",
    "rtl\core\trishul_fdivsqrt_dp.sv",
    "shared\fpu\rtl\nandaka_fpu.sv",
    "shared\fpu\rtl\nandaka_fdivsqrt.sv",
    "rtl\core\trishul_alu.sv",
    "rtl\core\trishul_regfile.sv",
    "rtl\core\trishul_fregfile.sv",
    "rtl\core\trishul_decode.sv",
    "rtl\core\trishul_compress.sv",
    "rtl\core\trishul_hazard.sv",
    "rtl\core\trishul_pmp.sv",
    "rtl\core\trishul_csr.sv",
    "rtl\core\trishul_bpred.sv",
    "rtl\core\trishul_div.sv",
    "rtl\core\trishul_mmu.sv",
    # trishul_fpu.sv excluded from build: iverilog 12 lacks $bitstoshortreal.
    # Module compiles separately; reintegrate when moved to Verilator or a
    # hand-coded IEEE-754 fpu replaces the $real-based functional model.
    "rtl\core\trishul_core.sv",
    "rtl\soc\trishul_bram.sv",
    "rtl\soc\trishul_uart.sv",
    "rtl\soc\trishul_clint.sv",
    "rtl\soc\trishul_plic.sv",
    "rtl\soc\trishul_axi4lite.sv",
    "rtl\soc\trishul_l1icache.sv",
    "rtl\soc\trishul_l1dcache.sv",
    "rtl\soc\trishul_keccak.sv",
    "rtl\soc\trishul_trng.sv",
    "rtl\soc\trishul_ntt.sv",
    "rtl\soc\trishul_soc.sv",
    "rtl\core\trishul_assertions.sv",
    "tb\tb_trishul.sv"
)

Write-Host "Compiling..."
& $IVL -g2012 -I rtl\core -I rtl\soc -o sim\tb_trishul @srcs
if ($LASTEXITCODE -ne 0) { throw "iverilog failed" }

Write-Host "Running..."
$plusargs = @("+IMEM=programs\build\smoke.hex")
if ($Action -eq "trace") { $plusargs += "+TRACE=1" }
# tb_trishul always ends with $finish (vvp exits 0), so judge the verdict from
# its output: require the PASS line and no FAIL/assertion ERROR lines.
$out = & $VVP sim\tb_trishul @plusargs 2>&1
$outstr = $out -join "`n"
Write-Host $outstr
if (($outstr -match "\[TB\] PASS") -and -not ($outstr -match "\[TB\] FAIL|ERROR")) {
    Write-Host "== smoke: PASS =="
    exit 0
}
Write-Host "== smoke: FAIL (no PASS verdict, or FAIL/ERROR reported) =="
exit 1
