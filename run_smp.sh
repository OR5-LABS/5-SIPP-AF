#!/usr/bin/env bash
# run_smp.sh — Build & run the dual-core (2-hart) SMP test for 5-SIPP-AF.
set -uo pipefail
cd "$(dirname "$0")"

PYTHON="${PYTHON:-python3}"
mkdir -p sim programs/build

CORE="rtl/core/five_sipp_af_pkg.sv rtl/core/five_sipp_af_fpu_dp.sv rtl/core/five_sipp_af_fpu_dcmp.sv rtl/core/five_sipp_af_fpu_cvt.sv rtl/core/five_sipp_af_fpu_f2f.sv rtl/core/five_sipp_af_fpu_fma.sv rtl/core/five_sipp_af_fdivsqrt_dp.sv shared/fpu/rtl/five_sipp_af_sp_fpu.sv shared/fpu/rtl/five_sipp_af_sp_fdivsqrt.sv rtl/core/five_sipp_af_alu.sv \
  rtl/core/five_sipp_af_regfile.sv rtl/core/five_sipp_af_fregfile.sv rtl/core/five_sipp_af_decode.sv \
  rtl/core/five_sipp_af_compress.sv rtl/core/five_sipp_af_hazard.sv rtl/core/five_sipp_af_pmp.sv \
  rtl/core/five_sipp_af_csr.sv rtl/core/five_sipp_af_bpred.sv rtl/core/five_sipp_af_div.sv \
  rtl/core/five_sipp_af_mmu.sv rtl/core/five_sipp_af_core.sv"

"$PYTHON" programs/build_smp.py

echo "=== POSITIVE (coherent LR/SC, snoop ON) ==="
if [ ! -f sim/tb_smp ] || [ -n "$(find rtl/ tb/ shared/ -newer sim/tb_smp 2>/dev/null)" ]; then
  verilator --binary -j 0 \
    -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-LATCH -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    -Irtl/core -Irtl/soc -Ishared/fpu/rtl \
    $CORE rtl/soc/five_sipp_af_bram.sv rtl/soc/five_sipp_af_clint.sv rtl/soc/five_sipp_af_smp.sv tb/tb_five_sipp_af_smp.sv \
    --top-module tb_five_sipp_af_smp -Mdir sim/sim_smp -o tb_smp >/dev/null 2>&1
  cp sim/sim_smp/tb_smp sim/tb_smp
fi

pos=$(./sim/tb_smp +IMEM=programs/build/smp.hex 2>&1 | grep -viE "^VCD|Not enough")
echo "$pos"
rc=0
if echo "$pos" | grep -q "\[TB\] PASS - both harts ran"; then
  echo ">> positive OK (coherent LR/SC passed)"
else
  echo ">> positive UNEXPECTED (should PASS)"; rc=1
fi

echo
echo "=== NEGATIVE control (snoop OFF: -DFIVE_SIPP_AF_SMP_NOSNOOP) ==="
if [ ! -f sim/tb_smp_ns ] || [ -n "$(find rtl/ tb/ shared/ -newer sim/tb_smp_ns 2>/dev/null)" ]; then
  verilator --binary -j 0 -DFIVE_SIPP_AF_SMP_NOSNOOP \
    -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-LATCH -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    -Irtl/core -Irtl/soc -Ishared/fpu/rtl \
    $CORE rtl/soc/five_sipp_af_bram.sv rtl/soc/five_sipp_af_clint.sv rtl/soc/five_sipp_af_smp.sv tb/tb_five_sipp_af_smp.sv \
    --top-module tb_five_sipp_af_smp -Mdir sim/sim_smp_ns -o tb_smp_ns >/dev/null 2>&1
  cp sim/sim_smp_ns/tb_smp_ns sim/tb_smp_ns
fi

neg=$(./sim/tb_smp_ns +IMEM=programs/build/smp.hex 2>&1 | grep -viE "^VCD|Not enough")
echo "$neg"
if echo "$neg" | grep -q "\[TB\] FAIL - tohost==0x0000000000000002"; then
  echo ">> negative control OK (correctly FAILED with lost updates)"
else
  echo ">> negative control UNEXPECTED (should FAIL with tohost=2)"; rc=1
fi

echo
[ $rc -eq 0 ] && echo "== SMP CHECKS OK ==" || echo "== SMP CHECKS FAILED =="
exit $rc
