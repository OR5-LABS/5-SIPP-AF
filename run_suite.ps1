# run_suite.ps1 — Run every test in programs/build/*.hex and tabulate results.
param([switch]$Verbose)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root

$VVP = "C:\iverilog\bin\vvp.exe"
$IVL = "C:\iverilog\bin\iverilog.exe"

# Build sim binary if missing
if (-not (Test-Path "sim\tb_five_sipp_af")) {
    Write-Host "Building sim binary..."
    & "$root\build.ps1" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "build failed" }
}

# Build the suite (separate from the default smoke build)
python programs\build_suite.py
if ($LASTEXITCODE -ne 0) { throw "build_suite.py failed" }

$tests = Get-ChildItem "programs\build" -Filter "*.hex" | Sort-Object Name

$results = @()
$pass = 0
$fail = 0

foreach ($t in $tests) {
    $name = $t.BaseName
    $hexpath = "programs\build\$($t.Name)"
    # Skip the default smoke.hex and the dual-hart SMP image (smp.hex is run by
    # run_smp.sh against the 2-hart tb, not the single-hart suite tb).
    if ($name -eq "smoke" -or $name -eq "smp") { continue }
    $out = & $VVP sim\tb_five_sipp_af "+IMEM=$hexpath" 2>&1
    $outstr = $out -join "`n"
    if ($outstr -match "tohost write: 0x0+1\b") {
        $cyc = if ($outstr -match "at cycle (\d+)") { $matches[1] } else { "?" }
        $results += [pscustomobject]@{Test=$name; Result="PASS"; Cycles=$cyc}
        $pass++
    } else {
        $cyc = if ($outstr -match "at cycle (\d+)") { $matches[1] } else { "?" }
        $msg = if ($outstr -match "FAIL[^\n]*") { $matches[0] } else { "no PASS message" }
        $results += [pscustomobject]@{Test=$name; Result="FAIL"; Cycles=$cyc; Detail=$msg}
        $fail++
        if ($Verbose) { Write-Host "----- $name -----`n$outstr`n----- end -----" }
    }
}

Write-Host ""
$results | Format-Table -AutoSize
Write-Host ""
$color = if ($fail -eq 0) { "Green" } else { "Yellow" }
Write-Host "Summary: $pass passed, $fail failed, $($pass + $fail) total" -ForegroundColor $color
if ($fail -gt 0 -or $pass -eq 0) { exit 1 }
exit 0
