#!/usr/bin/env bash
# run_smp.sh — Build & run the dual-core (2-hart) SMP test for Trishul.
#
# Runs two configurations:
#   POSITIVE (coherent LR/SC)  -> counter must reach 2*N, tohost=1 (PASS)
#   NEGATIVE (snoop disabled)  -> lost updates, counter < 2*N, tohost=2 (FAIL)
# The negative control is load-bearing: it proves the cross-hart snoop is what
# makes LR/SC coherent, not decoration.  A run is "good" iff POSITIVE passes AND
# NEGATIVE fails.
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
mkdir -p sim programs/build

CORE="rtl/core/trishul_pkg.sv rtl/core/trishul_fpu_dp.sv rtl/core/trishul_fpu_dcmp.sv rtl/core/trishul_fpu_cvt.sv rtl/core/trishul_fpu_f2f.sv rtl/core/trishul_fpu_fma.sv rtl/core/trishul_fdivsqrt_dp.sv shared/fpu/rtl/nandaka_fpu.sv shared/fpu/rtl/nandaka_fdivsqrt.sv rtl/core/trishul_alu.sv \
  rtl/core/trishul_regfile.sv rtl/core/trishul_fregfile.sv rtl/core/trishul_decode.sv \
  rtl/core/trishul_compress.sv rtl/core/trishul_hazard.sv rtl/core/trishul_pmp.sv \
  rtl/core/trishul_csr.sv rtl/core/trishul_bpred.sv rtl/core/trishul_div.sv \
  rtl/core/trishul_mmu.sv rtl/core/trishul_core.sv"

python programs/build_smp.py

echo "=== POSITIVE (coherent LR/SC, snoop ON) ==="
$IVL -g2012 -I rtl/core -I rtl/soc -o sim/tb_smp \
  $CORE rtl/soc/trishul_smp.sv tb/tb_trishul_smp.sv 2>&1 | grep -viE "warning|sorry" || true
pos=$($VVP sim/tb_smp +IMEM=programs/build/smp.hex 2>&1 | grep -viE "^VCD|Not enough")
echo "$pos"
rc=0
if echo "$pos" | grep -q "\[TB\] PASS - both harts ran"; then
  echo ">> positive OK (coherent LR/SC passed)"
else
  echo ">> positive UNEXPECTED (should PASS)"; rc=1
fi

echo
echo "=== NEGATIVE control (snoop OFF: -DTRISHUL_SMP_NOSNOOP) ==="
$IVL -g2012 -DTRISHUL_SMP_NOSNOOP -I rtl/core -I rtl/soc -o sim/tb_smp_ns \
  $CORE rtl/soc/trishul_smp.sv tb/tb_trishul_smp.sv 2>&1 | grep -viE "warning|sorry" || true
neg=$($VVP sim/tb_smp_ns +IMEM=programs/build/smp.hex 2>&1 | grep -viE "^VCD|Not enough")
echo "$neg"
# The control must fail specifically by losing updates (tohost=2), not by
# timing out or failing to build.
if echo "$neg" | grep -q "\[TB\] FAIL - tohost==0x0000000000000002"; then
  echo ">> negative control OK (correctly FAILED with lost updates)"
else
  echo ">> negative control UNEXPECTED (should FAIL with tohost=2)"; rc=1
fi

echo
[ $rc -eq 0 ] && echo "== SMP CHECKS OK ==" || echo "== SMP CHECKS FAILED =="
exit $rc
