#!/usr/bin/env bash
# Known failure of the single-precision unit: results that are subnormal in IEEE 754.
# Exits non-zero while any of the five directed cases is wrong.
set -euo pipefail
cd "$(dirname "$0")/../.."
O="${OUT:-build/fpu/sp_subnormal}"; mkdir -p "$O"
verilator --binary -j 1 -Wno-fatal -Wno-lint -Wno-style shared/fpu/rtl/five_sipp_af_sp_fpu.sv tests/fpu/tb_sp_subnormal.sv \
  --top-module tb_sp_subnormal -Mdir "$O" > "$O/build.log" 2>&1
out=$("$O/Vtb_sp_subnormal" | grep -v '^-'); echo "$out"
echo "$out" | grep -q 'wrong: 0 of 5'
