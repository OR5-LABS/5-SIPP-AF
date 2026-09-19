#!/usr/bin/env bash
# ============================================================================
# run_sbi.sh — Build & run the AstraV SBI runtime + S-mode mini-OS demo.
#
# Proves the Linux-relied-upon runtime stack end to end on Trishul (RV64):
#   M-mode SBI firmware <-> S-mode supervisor <-> Sv39 paging <-> UART
#                       <-> supervisor timer (Sstc, delegated cause-5 interrupt)
#
# Runs the happy path (expects transcript PASS + clean SBI shutdown) and the
# negative control (expects transcript FAIL — proves the UART byte assertion is
# load-bearing).  Exits non-zero if either verdict is unexpected.
#
# Usage:  bash run_sbi.sh          (from astrav-cores/trishul)
#         PATH must include iverilog/vvp, e.g. export PATH=/c/iverilog/bin:$PATH
# ============================================================================
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"

mkdir -p sim programs/build

echo "== Building SBI program (sbi_os.hex, sbi_os_neg.hex) =="
python programs/build_sbi.py

echo "== Compiling tb_sbi =="
"$IVL" -g2012 -I rtl/core -I rtl/soc -o sim/tb_sbi \
  rtl/core/trishul_pkg.sv rtl/core/trishul_fpu_dp.sv rtl/core/trishul_fpu_dcmp.sv rtl/core/trishul_fpu_cvt.sv rtl/core/trishul_fpu_f2f.sv rtl/core/trishul_fpu_fma.sv rtl/core/trishul_fdivsqrt_dp.sv shared/fpu/rtl/nandaka_fpu.sv shared/fpu/rtl/nandaka_fdivsqrt.sv rtl/core/trishul_alu.sv \
  rtl/core/trishul_regfile.sv rtl/core/trishul_fregfile.sv \
  rtl/core/trishul_decode.sv rtl/core/trishul_compress.sv rtl/core/trishul_hazard.sv \
  rtl/core/trishul_pmp.sv rtl/core/trishul_csr.sv rtl/core/trishul_bpred.sv \
  rtl/core/trishul_div.sv rtl/core/trishul_mmu.sv rtl/core/trishul_core.sv \
  rtl/soc/trishul_bram.sv rtl/soc/trishul_uart.sv rtl/soc/trishul_clint.sv \
  rtl/soc/trishul_plic.sv rtl/soc/trishul_axi4lite.sv rtl/soc/trishul_l1icache.sv \
  rtl/soc/trishul_l1dcache.sv rtl/soc/trishul_keccak.sv rtl/soc/trishul_trng.sv \
  rtl/soc/trishul_ntt.sv rtl/soc/trishul_soc.sv \
  tb/tb_sbi.sv 2>&1 | grep -iE "error" && { echo "COMPILE ERROR"; exit 1; } || true

rc=0

echo
echo "======================= HAPPY PATH (expect PASS) ======================="
out=$("$VVP" sim/tb_sbi +IMEM=programs/build/sbi_os.hex 2>&1)
echo "$out" | grep -E "^\[UART\]|Transcript|PASS|FAIL|tohost"
if echo "$out" | grep -q "PASS — banner + tick"; then
  echo ">> happy path OK"
else
  echo ">> happy path UNEXPECTED (should PASS)"; rc=1
fi

echo
echo "=================== NEGATIVE CONTROL (expect FAIL) ====================="
out=$("$VVP" sim/tb_sbi +IMEM=programs/build/sbi_os_neg.hex 2>&1)
echo "$out" | grep -E "Transcript|mismatch|PASS|FAIL"
if echo "$out" | grep -q "FAIL — transcript byte mismatch"; then
  echo ">> negative control OK (correctly FAILED)"
else
  echo ">> negative control UNEXPECTED (should FAIL)"; rc=1
fi

echo
[ $rc -eq 0 ] && echo "== ALL SBI CHECKS OK ==" || echo "== SBI CHECKS FAILED =="
exit $rc
