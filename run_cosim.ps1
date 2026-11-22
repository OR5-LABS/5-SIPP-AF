# run_cosim.ps1 — Co-simulation runner: run each 5-SIPP-AF hex on both the
# SV testbench and the Python golden reference, then diff their traces.
#
# Reports PASS / FAIL / DIFF per test, plus a summary at the end.
#
# Layout (vs run_suite.ps1):
#   * Same iverilog/vvp invocation for the SV side.
#   * Adds the Python golden run (-m common.golden.golden_cli).
#   * Adds compare_trace.py between the two .jsonl outputs.
#
# Status conventions:
#   PASS  : SV says tohost==1  AND golden says tohost==1  AND traces match
#   DIFF  : both PASS individually, but traces disagree
#   FAIL  : either side did not reach tohost==1

param([switch]$Verbose)

$ErrorActionPreference = "Stop"
$root  = Split-Path -Parent $MyInvocation.MyCommand.Path
$shakti_root = Split-Path -Parent $root
Set-Location $root

$VVP    = "C:\iverilog\bin\vvp.exe"
$PYTHON = "python"

# Re-build SV sim binary if missing
if (-not (Test-Path "sim\tb_five_sipp_af")) {
    Write-Host "Building sim binary..."
    & "$root\build.ps1" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "build failed" }
}

# Re-build the test hex suite if not already done
if (-not (Test-Path "programs\build\rv64m.hex")) {
    & $PYTHON programs\build_suite.py
    if ($LASTEXITCODE -ne 0) { throw "build_suite.py failed" }
}

# Per-test traces live under tmp/cosim/<name>/{sv,gold}.jsonl
$traceDir = Join-Path $root "tmp\cosim"
if (-not (Test-Path $traceDir)) { New-Item -ItemType Directory -Force -Path $traceDir | Out-Null }

$tests   = Get-ChildItem "programs\build" -Filter "*.hex" | Sort-Object Name
$results = @()
$pass    = 0
$fail    = 0
$diff    = 0

foreach ($t in $tests) {
    $name = $t.BaseName
    if ($name -eq "smoke") { continue }
    $hexpath = "programs\build\$($t.Name)"

    $testTraceDir = Join-Path $traceDir $name
    if (-not (Test-Path $testTraceDir)) {
        New-Item -ItemType Directory -Force -Path $testTraceDir | Out-Null
    }
    $svTrace  = Join-Path $testTraceDir "sv.jsonl"
    $goldTrace= Join-Path $testTraceDir "gold.jsonl"

    # ── 1. SV side ────────────────────────────────────────────────────────────
    $svOut = & $VVP sim\tb_five_sipp_af "+IMEM=$hexpath" 2>&1
    $svOutStr = $svOut -join "`n"
    $svPassed = $svOutStr -match "tohost write: 0x0+1\b"

    # ── 2. Python golden side ────────────────────────────────────────────────
    Push-Location $shakti_root
    try {
        $goldArgs = @(
            "-m", "common.golden.golden_cli",
            "--xlen", "64",
            "--hex",   (Join-Path $root $hexpath),
            "--trace", $goldTrace,
            "--max-cycles", "100000",
            "--quiet"
        )
        & $PYTHON @goldArgs | Out-Null
        $goldExit = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    $goldPassed = ($goldExit -eq 0)

    # ── 3. Diff traces (only if both sides passed) ───────────────────────────
    $tracesMatch = $false
    if ($svPassed -and $goldPassed -and (Test-Path $svTrace)) {
        Push-Location $shakti_root
        try {
            & $PYTHON -m common.golden.compare_trace $svTrace $goldTrace --quiet | Out-Null
            $tracesMatch = ($LASTEXITCODE -eq 0)
        } finally {
            Pop-Location
        }
    }

    # ── 4. Classify ──────────────────────────────────────────────────────────
    if (-not $svPassed -or -not $goldPassed) {
        $status = "FAIL"; $fail++
    } elseif (-not $tracesMatch) {
        $status = "DIFF"; $diff++
    } else {
        $status = "PASS"; $pass++
    }

    $results += [pscustomobject]@{
        Test      = $name
        SV        = if ($svPassed)    { "ok" } else { "X" }
        Golden    = if ($goldPassed)  { "ok" } else { "X" }
        TraceDiff = if ($tracesMatch) { "match" } else { "differ" }
        Status    = $status
    }

    if ($Verbose -and ($status -ne "PASS")) {
        Write-Host "----- $name -----"
        Write-Host "SV stdout:"
        Write-Host $svOutStr
        Write-Host "----- end -----"
    }
}

Write-Host ""
$results | Format-Table -AutoSize
Write-Host ""

$total = $pass + $fail + $diff
$color = if ($fail -eq 0 -and $diff -eq 0) { "Green" } else { "Yellow" }
Write-Host "Co-sim summary: $pass PASS, $diff DIFF, $fail FAIL  (of $total)" -ForegroundColor $color
if ($fail -gt 0 -or $diff -gt 0 -or $pass -eq 0) { exit 1 }
exit 0
