#!/usr/bin/env bash
# run_fpu_units.sh — module-level reference tests for the FPU datapaths:
#   * FDIV.D / FSQRT.D (five_sipp_af_fdivsqrt_dp) vs Python exact arithmetic,
#     all five rounding modes for sqrt
#   * FMUL.S (shared/fpu) and FMUL.D (five_sipp_af_fpu_dp) vs numpy, including
#     subnormal operands (normal results only: subnormal results are FTZ)
#   * binary64 add/sub/mul, fused multiply-add, fcvt.s.d and FDIV.D/FSQRT.D vs an exact
#     rational model (tests/fpu/gen_dp.py): all five rounding modes, subnormal operands
#     and results, flags
# Exits non-zero on any mismatch.
set -uo pipefail
cd "$(dirname "$0")"

mkdir -p build/fpu
# Serialize concurrent runs: the generators rewrite build/fpu/*vec.txt and the
# testbench binaries in place, so overlapping runs can read half-written files.
exec 9>build/fpu/.lock
flock 9
rm -f build/fpu/divsqrt_vec.txt
python3 tests/fpu/gen_divsqrt.py > /dev/null
python3 tests/fpu/gen_mul.py > /dev/null

if [ ! -f build/fpu/tb_ds ] || [ -n "$(find tests/fpu/ rtl/core/five_sipp_af_fdivsqrt_dp.sv -newer build/fpu/tb_ds 2>/dev/null)" ]; then
  verilator --binary -j 0 -Wno-fatal tests/fpu/tb_ds.sv rtl/core/five_sipp_af_fdivsqrt_dp.sv --top-module tb_ds -Mdir build/fpu/sim_ds -o tb_ds >/dev/null 2>&1
  cp build/fpu/sim_ds/tb_ds build/fpu/tb_ds.new && mv -f build/fpu/tb_ds.new build/fpu/tb_ds
fi

if [ ! -f build/fpu/tb_mul ] || [ -n "$(find tests/fpu/ shared/fpu/ rtl/core/five_sipp_af_fpu_dp.sv -newer build/fpu/tb_mul 2>/dev/null)" ]; then
  verilator --binary -j 0 -Wno-fatal shared/fpu/rtl/five_sipp_af_sp_fpu.sv rtl/core/five_sipp_af_fpu_dp.sv tests/fpu/tb_mul.sv --top-module tb_mul -Mdir build/fpu/sim_mul -o tb_mul >/dev/null 2>&1
  cp build/fpu/sim_mul/tb_mul build/fpu/tb_mul.new && mv -f build/fpu/tb_mul.new build/fpu/tb_mul
fi

python3 tests/fpu/gen_dp.py > /dev/null
if [ ! -f build/fpu/tb_dp ] || [ -n "$(find tests/fpu/ rtl/core/five_sipp_af_fpu_dp.sv rtl/core/five_sipp_af_fpu_fma.sv rtl/core/five_sipp_af_fpu_f2f.sv -newer build/fpu/tb_dp 2>/dev/null)" ]; then
  verilator --binary -j 2 -Wno-fatal rtl/core/five_sipp_af_fpu_dp.sv rtl/core/five_sipp_af_fpu_fma.sv rtl/core/five_sipp_af_fpu_f2f.sv tests/fpu/tb_dp.sv --top-module tb_dp -Mdir build/fpu/sim_dp -o tb_dp >/dev/null 2>&1
  cp build/fpu/sim_dp/tb_dp build/fpu/tb_dp.new && mv -f build/fpu/tb_dp.new build/fpu/tb_dp
fi

status=0
out=$(./build/fpu/tb_dp); echo "$out" | head -9 | grep -v "^-"
echo "$out" | grep -q "checked=10000 errors=0" && echo "FPU binary64 add/mul/fma/cvt vs exact model: PASS" || { echo "FPU binary64 add/mul/fma/cvt vs exact model: FAIL"; status=1; }
out=$(./build/fpu/tb_ds +vec=build/fpu/divsqrt_ext_vec.txt); echo "$out" | head -9 | grep -v "^-"
echo "$out" | grep -q "checked=2500 errors=0" && echo "FPU fdiv/fsqrt vs exact model: PASS" || { echo "FPU fdiv/fsqrt vs exact model: FAIL"; status=1; }
out=$(./build/fpu/tb_ds); echo "$out" | tail -4
echo "$out" | grep -q "checked=1110 errors=0" && echo "FPU divsqrt: PASS" || { echo "FPU divsqrt: FAIL"; status=1; }
out=$(./build/fpu/tb_mul); echo "$out" | tail -4
echo "$out" | grep -q "single: checked=600 errors=0 | double: checked=600 errors=0" && echo "FPU mul: PASS" || { echo "FPU mul: FAIL"; status=1; }
exit $status
