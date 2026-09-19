#!/usr/bin/env bash
# Build & run Trishul (RV64GC) under Icarus Verilog. Usage: ./build.sh [sim|clean]
# Note: trishul_fpu.sv is excluded (iverilog 12 lacks $bitstoshortreal); RV64G
# is exercised as RV64IMAC in simulation.
set -euo pipefail
cd "$(dirname "$0")"
IVL="${IVERILOG:-iverilog}"; VVP="${VVP:-vvp}"
if [[ "${1:-sim}" == "clean" ]]; then rm -rf sim programs/build *.vcd; echo Cleaned; exit 0; fi
mkdir -p sim programs/build
python programs/build_smoke.py
"$IVL" -g2012 -I rtl/core -I rtl/soc -o sim/tb_trishul \
  rtl/core/trishul_pkg.sv rtl/core/trishul_fpu_dp.sv rtl/core/trishul_fpu_dcmp.sv rtl/core/trishul_fpu_cvt.sv rtl/core/trishul_fpu_f2f.sv rtl/core/trishul_fpu_fma.sv rtl/core/trishul_fdivsqrt_dp.sv shared/fpu/rtl/nandaka_fpu.sv shared/fpu/rtl/nandaka_fdivsqrt.sv rtl/core/trishul_alu.sv \
  rtl/core/trishul_regfile.sv rtl/core/trishul_fregfile.sv \
  rtl/core/trishul_decode.sv rtl/core/trishul_compress.sv rtl/core/trishul_hazard.sv \
  rtl/core/trishul_pmp.sv rtl/core/trishul_csr.sv rtl/core/trishul_bpred.sv \
  rtl/core/trishul_div.sv rtl/core/trishul_mmu.sv rtl/core/trishul_core.sv \
  rtl/soc/trishul_bram.sv rtl/soc/trishul_uart.sv rtl/soc/trishul_clint.sv \
  rtl/soc/trishul_plic.sv rtl/soc/trishul_axi4lite.sv rtl/soc/trishul_l1icache.sv \
  rtl/soc/trishul_l1dcache.sv rtl/soc/trishul_keccak.sv rtl/soc/trishul_trng.sv \
  rtl/soc/trishul_ntt.sv rtl/soc/trishul_soc.sv rtl/core/trishul_assertions.sv \
  tb/tb_trishul.sv
# tb_trishul always ends with $finish (vvp exits 0), so judge the verdict from
# its output: require the PASS line and no FAIL/assertion ERROR lines.
out=$("$VVP" sim/tb_trishul +IMEM=programs/build/smoke.hex 2>&1) || true
echo "$out"
if echo "$out" | grep -q "\[TB\] PASS" && ! echo "$out" | grep -qE "\[TB\] FAIL|ERROR"; then
  echo "== smoke: PASS =="
else
  echo "== smoke: FAIL (no PASS verdict, or FAIL/ERROR reported) =="; exit 1
fi
