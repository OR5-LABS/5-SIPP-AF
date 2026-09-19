#!/usr/bin/env bash
# run_fpu_units.sh — module-level reference tests for the FPU datapaths:
#   * FDIV.D / FSQRT.D (trishul_fdivsqrt_dp) vs Python exact arithmetic,
#     all five rounding modes for sqrt
#   * FMUL.S (shared/fpu) and FMUL.D (trishul_fpu_dp) vs numpy, including
#     subnormal operands (normal results only: subnormal results are FTZ)
# Exits non-zero on any mismatch.
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
mkdir -p build/fpu
rm -f build/fpu/divsqrt_vec.txt
python3 tests/fpu/gen_divsqrt.py > /dev/null
python3 tests/fpu/gen_mul.py > /dev/null
"$IVL" -g2012 -o build/fpu/tb_ds tests/fpu/tb_ds.sv rtl/core/trishul_fdivsqrt_dp.sv
"$IVL" -g2012 -o build/fpu/tb_mul shared/fpu/rtl/nandaka_fpu.sv rtl/core/trishul_fpu_dp.sv tests/fpu/tb_mul.sv 2>&1 | grep -viE "sorry|padding|warning" || true
status=0
out=$("$VVP" build/fpu/tb_ds); echo "$out" | tail -4
echo "$out" | grep -q "checked=1110 errors=0$" && echo "FPU divsqrt: PASS" || { echo "FPU divsqrt: FAIL"; status=1; }
out=$("$VVP" build/fpu/tb_mul); echo "$out" | tail -4
echo "$out" | grep -q "single: checked=600 errors=0 | double: checked=600 errors=0" && echo "FPU mul: PASS" || { echo "FPU mul: FAIL"; status=1; }
exit $status
