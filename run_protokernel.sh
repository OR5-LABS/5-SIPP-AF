#!/usr/bin/env bash
# ============================================================================
# run_protokernel.sh — Build & run the AstraV multi-stage PROTO-KERNEL boot.
#
# Boots the smallest supervisor that walks the SAME early-boot stages as a real
# Linux/RISC-V kernel (arch/riscv/kernel/head.S) on Trishul (RV64), as far as is
# practical in the iverilog sim:
#
#   Stage 0  M-mode SBI firmware (OpenSBI/ZSBL analog): PMP, delegate S-timer,
#            install SBI vector, mret -> S-mode.
#   Stage 1  S-mode _start (MMU off): install early stvec, build the Sv39
#            swapper_pg_dir INCLUDING a high-VA kernel window (PAGE_OFFSET
#            analog), csrw satp + sfence to enable paging, then JUMP INTO THE
#            VIRTUAL address space (head.S's `la a2,va; jr a2`).
#   Stage 2  kmain at the HIGH virtual PC (start_kernel analog): install the
#            real high-VA trap vector, print the boot banner via SBI, arm one
#            supervisor timer tick (Sstc), enable interrupts, idle (wfi).
#   Stage 3  S-timer IRQ (scause 5, delegated) -> scheduler-tick analog: print
#            "tick", then SBI shutdown = clean poweroff (tohost=1).
#
# tb/tb_protokernel.sv captures the UART transcript and asserts it byte-exact,
# AND directly observes the pipeline fetching from the high virtual window
# (pc_if in 0x00C0_xxxx translated to low IRAM) — proving the jump-to-virtual
# actually executed on RTL.
#
# Runs the happy path (expect PASS) and the negative control (expect FAIL —
# the virtual-stage marker is corrupted, proving the transcript check is
# load-bearing on the virtual execution stage).  Exits non-zero on any
# unexpected verdict.
#
# Usage:  bash run_protokernel.sh      (from astrav-cores/trishul)
#         PATH must include iverilog/vvp: export PATH=/c/iverilog/bin:$PATH
# ============================================================================
set -uo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"

mkdir -p sim programs/build

echo "== Building proto-kernel (protokernel.hex, protokernel_neg.hex) =="
python programs/build_protokernel.py

echo "== Compiling tb_protokernel =="
"$IVL" -g2012 -I rtl/core -I rtl/soc -o sim/tb_protokernel \
  rtl/core/trishul_pkg.sv rtl/core/trishul_fpu_dp.sv rtl/core/trishul_fpu_dcmp.sv rtl/core/trishul_fpu_cvt.sv rtl/core/trishul_fpu_f2f.sv rtl/core/trishul_fpu_fma.sv rtl/core/trishul_fdivsqrt_dp.sv shared/fpu/rtl/nandaka_fpu.sv shared/fpu/rtl/nandaka_fdivsqrt.sv rtl/core/trishul_alu.sv \
  rtl/core/trishul_regfile.sv rtl/core/trishul_fregfile.sv \
  rtl/core/trishul_decode.sv rtl/core/trishul_compress.sv rtl/core/trishul_hazard.sv \
  rtl/core/trishul_pmp.sv rtl/core/trishul_csr.sv rtl/core/trishul_bpred.sv \
  rtl/core/trishul_div.sv rtl/core/trishul_mmu.sv rtl/core/trishul_core.sv \
  rtl/soc/trishul_bram.sv rtl/soc/trishul_uart.sv rtl/soc/trishul_clint.sv \
  rtl/soc/trishul_plic.sv rtl/soc/trishul_axi4lite.sv rtl/soc/trishul_l1icache.sv \
  rtl/soc/trishul_l1dcache.sv rtl/soc/trishul_keccak.sv rtl/soc/trishul_trng.sv \
  rtl/soc/trishul_ntt.sv rtl/soc/trishul_soc.sv \
  tb/tb_protokernel.sv 2>&1 | grep -iE "error" && { echo "COMPILE ERROR"; exit 1; } || true

rc=0

echo
echo "===================== HAPPY PATH (expect PASS) ========================="
out=$("$VVP" sim/tb_protokernel +IMEM=programs/build/protokernel.hex 2>&1)
echo "$out" | grep -E "^\[UART\]|virtual-fetch|Transcript|tohost|PASS|FAIL"
if echo "$out" | grep -q "PASS - full proto-kernel boot"; then
  echo ">> happy path OK (booted through virtual stage, tick, poweroff)"
else
  echo ">> happy path UNEXPECTED (should PASS)"; rc=1
fi

echo
echo "=================== NEGATIVE CONTROL (expect FAIL) ====================="
out=$("$VVP" sim/tb_protokernel +IMEM=programs/build/protokernel_neg.hex 2>&1)
echo "$out" | grep -E "mismatch|Transcript|PASS|FAIL"
if echo "$out" | grep -q "FAIL - transcript byte mismatch"; then
  echo ">> negative control OK (correctly FAILED on the virtual-stage marker)"
else
  echo ">> negative control UNEXPECTED (should FAIL)"; rc=1
fi

echo
[ $rc -eq 0 ] && echo "== PROTO-KERNEL BOOT OK ==" || echo "== PROTO-KERNEL CHECKS FAILED =="
exit $rc
