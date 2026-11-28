#!/usr/bin/env bash
# Build & run 5-SIPP-AF (RV64GC) under Verilator. Usage: ./build.sh [sim|arch|arch-sim|clean]
set -euo pipefail
cd "$(dirname "$0")"

PYTHON="${PYTHON:-python3}"

if [[ "${1:-sim}" == "clean" ]]; then
  rm -rf sim programs/build *.vcd build/
  echo Cleaned
  exit 0
fi

# ---- RISC-V Architecture Test (riscv-arch-test 2.7.4) ----------------------
if [[ "${1:-}" == "arch" || "${1:-}" == "arch-sim" ]]; then
  mkdir -p sim
  verilator --binary -j 0 \
    -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-LATCH -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    -Irtl/core -Ishared/fpu/rtl \
    rtl/core/five_sipp_af_pkg.sv \
    rtl/core/five_sipp_af_fpu_dp.sv rtl/core/five_sipp_af_fpu_dcmp.sv rtl/core/five_sipp_af_fpu_cvt.sv \
    rtl/core/five_sipp_af_fpu_f2f.sv rtl/core/five_sipp_af_fpu_fma.sv rtl/core/five_sipp_af_fdivsqrt_dp.sv \
    shared/fpu/rtl/five_sipp_af_sp_fpu.sv shared/fpu/rtl/five_sipp_af_sp_fdivsqrt.sv \
    rtl/core/five_sipp_af_alu.sv rtl/core/five_sipp_af_regfile.sv rtl/core/five_sipp_af_fregfile.sv \
    rtl/core/five_sipp_af_decode.sv rtl/core/five_sipp_af_compress.sv rtl/core/five_sipp_af_hazard.sv \
    rtl/core/five_sipp_af_pmp.sv rtl/core/five_sipp_af_csr.sv rtl/core/five_sipp_af_bpred.sv \
    rtl/core/five_sipp_af_div.sv rtl/core/five_sipp_af_mmu.sv rtl/core/five_sipp_af_core.sv \
    tb/tb_five_sipp_af_arch.sv \
    --top-module tb_five_sipp_af_arch --prefix Vtb_five_sipp_af_arch \
    -Mdir sim/arch_obj -o ../tb_five_sipp_af_arch
  [[ "$1" == "arch-sim" ]] && exit 0
  exec "$PYTHON" arch-test/run_arch_test.py
fi

mkdir -p sim programs/build
"$PYTHON" programs/build_smoke.py

if [ ! -f sim/tb_five_sipp_af ] || [ -n "$(find rtl/ tb/ shared/ -newer sim/tb_five_sipp_af 2>/dev/null)" ]; then
  verilator --binary -j 0 \
    -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-LATCH -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN \
    -Irtl/core -Irtl/soc -Ishared/fpu/rtl \
    rtl/core/five_sipp_af_pkg.sv \
    rtl/core/five_sipp_af_fpu_dp.sv \
    rtl/core/five_sipp_af_fpu_dcmp.sv \
    rtl/core/five_sipp_af_fpu_cvt.sv \
    rtl/core/five_sipp_af_fpu_f2f.sv \
    rtl/core/five_sipp_af_fpu_fma.sv \
    rtl/core/five_sipp_af_fdivsqrt_dp.sv \
    shared/fpu/rtl/five_sipp_af_sp_fpu.sv \
    shared/fpu/rtl/five_sipp_af_sp_fdivsqrt.sv \
    rtl/core/five_sipp_af_alu.sv \
    rtl/core/five_sipp_af_regfile.sv \
    rtl/core/five_sipp_af_fregfile.sv \
    rtl/core/five_sipp_af_decode.sv \
    rtl/core/five_sipp_af_compress.sv \
    rtl/core/five_sipp_af_hazard.sv \
    rtl/core/five_sipp_af_pmp.sv \
    rtl/core/five_sipp_af_csr.sv \
    rtl/core/five_sipp_af_bpred.sv \
    rtl/core/five_sipp_af_div.sv \
    rtl/core/five_sipp_af_mmu.sv \
    rtl/core/five_sipp_af_core.sv \
    rtl/soc/five_sipp_af_bram.sv \
    rtl/soc/five_sipp_af_uart.sv \
    rtl/soc/five_sipp_af_clint.sv \
    rtl/soc/five_sipp_af_plic.sv \
    rtl/soc/five_sipp_af_keccak.sv \
    rtl/soc/five_sipp_af_trng.sv \
    rtl/soc/five_sipp_af_ntt.sv \
    rtl/soc/five_sipp_af_soc.sv \
    rtl/core/five_sipp_af_assertions.sv \
    tb/tb_five_sipp_af.sv \
    --top-module tb_five_sipp_af \
    --prefix Vtb_five_sipp_af \
    -Mdir sim \
    -o tb_five_sipp_af
fi

out=$(./sim/tb_five_sipp_af +IMEM=programs/build/smoke.hex 2>&1) || true
echo "$out"
if echo "$out" | grep -q "\[TB\] PASS" && ! echo "$out" | grep -qE "\[TB\] FAIL|ERROR"; then
  echo "== smoke: PASS =="
else
  echo "== smoke: FAIL (no PASS verdict, or FAIL/ERROR reported) =="; exit 1
fi
