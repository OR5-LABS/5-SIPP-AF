#!/usr/bin/env bash
# ============================================================================
# run_protokernel.sh — Build & run the OR5 multi-stage PROTO-KERNEL boot.
# ============================================================================
set -uo pipefail
cd "$(dirname "$0")"

PYTHON="${PYTHON:-python3}"
mkdir -p sim programs/build

echo "== Building proto-kernel (protokernel.hex, protokernel_neg.hex) =="
"$PYTHON" programs/build_protokernel.py

echo "== Compiling tb_protokernel =="
if [ ! -f sim/tb_protokernel ] || [ -n "$(find rtl/ tb/ shared/ -newer sim/tb_protokernel 2>/dev/null)" ]; then
  verilator --binary -j 0 \
    -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-LATCH -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    -Irtl/core -Irtl/soc -Ishared/fpu/rtl \
    rtl/core/five_sipp_af_pkg.sv rtl/core/five_sipp_af_fpu_dp.sv rtl/core/five_sipp_af_fpu_dcmp.sv rtl/core/five_sipp_af_fpu_cvt.sv rtl/core/five_sipp_af_fpu_f2f.sv rtl/core/five_sipp_af_fpu_fma.sv rtl/core/five_sipp_af_fdivsqrt_dp.sv shared/fpu/rtl/five_sipp_af_sp_fpu.sv shared/fpu/rtl/five_sipp_af_sp_fdivsqrt.sv rtl/core/five_sipp_af_alu.sv \
    rtl/core/five_sipp_af_regfile.sv rtl/core/five_sipp_af_fregfile.sv \
    rtl/core/five_sipp_af_decode.sv rtl/core/five_sipp_af_compress.sv rtl/core/five_sipp_af_hazard.sv \
    rtl/core/five_sipp_af_pmp.sv rtl/core/five_sipp_af_csr.sv rtl/core/five_sipp_af_bpred.sv \
    rtl/core/five_sipp_af_div.sv rtl/core/five_sipp_af_mmu.sv rtl/core/five_sipp_af_core.sv \
    rtl/soc/five_sipp_af_bram.sv rtl/soc/five_sipp_af_uart.sv rtl/soc/five_sipp_af_clint.sv \
    rtl/soc/five_sipp_af_plic.sv rtl/soc/five_sipp_af_keccak.sv rtl/soc/five_sipp_af_trng.sv \
    rtl/soc/five_sipp_af_ntt.sv rtl/soc/five_sipp_af_soc.sv tb/tb_protokernel.sv \
    --top-module tb_protokernel -Mdir sim/sim_protokernel -o tb_protokernel >/dev/null 2>&1
  cp sim/sim_protokernel/tb_protokernel sim/tb_protokernel
fi

rc=0

echo
echo "===================== HAPPY PATH (expect PASS) ========================="
out=$(./sim/tb_protokernel +IMEM=programs/build/protokernel.hex 2>&1)
echo "$out" | grep -E "^\[UART\]|virtual-fetch|Transcript|tohost|PASS|FAIL"
if echo "$out" | grep -q "PASS - full proto-kernel boot"; then
  echo ">> happy path OK (booted through virtual stage, tick, poweroff)"
else
  echo ">> happy path UNEXPECTED (should PASS)"; rc=1
fi

echo
echo "=================== NEGATIVE CONTROL (expect FAIL) ====================="
out=$(./sim/tb_protokernel +IMEM=programs/build/protokernel_neg.hex 2>&1)
echo "$out" | grep -E "mismatch|Transcript|PASS|FAIL"
if echo "$out" | grep -q "FAIL - transcript byte mismatch"; then
  echo ">> negative control OK (correctly FAILED on the virtual-stage marker)"
else
  echo ">> negative control UNEXPECTED (should FAIL)"; rc=1
fi

echo
[ $rc -eq 0 ] && echo "== PROTO-KERNEL BOOT OK ==" || echo "== PROTO-KERNEL CHECKS FAILED =="
exit $rc
