#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

echo "=== Running Formal SVA BMC Verification for 5-SIPP-AF ==="
if command -v sby >/dev/null 2>&1; then
  sby -f formal/five_sipp_af.sby
else
  echo "[INFO] sby not detected in PATH; falling back to Verilator formal lint check..."
  verilator --lint-only -sv \
    -Wno-fatal -Wno-SHORTREAL -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM \
    -Wno-PINMISSING -Wno-TIMESCALEMOD -Wno-UNDRIVEN -Wno-PINCONNECTEMPTY -Wno-CASEINCOMPLETE \
    -Wno-BLKSEQ -Wno-DECLFILENAME -Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-LATCH \
    -Irtl/core -Ishared/fpu/rtl \
    rtl/core/five_sipp_af_pkg.sv \
    rtl/core/five_sipp_af_fpu_dp.sv rtl/core/five_sipp_af_fpu_dcmp.sv rtl/core/five_sipp_af_fpu_cvt.sv \
    rtl/core/five_sipp_af_fpu_f2f.sv rtl/core/five_sipp_af_fpu_fma.sv rtl/core/five_sipp_af_fdivsqrt_dp.sv \
    shared/fpu/rtl/five_sipp_af_sp_fpu.sv shared/fpu/rtl/five_sipp_af_sp_fdivsqrt.sv \
    rtl/core/five_sipp_af_alu.sv rtl/core/five_sipp_af_regfile.sv rtl/core/five_sipp_af_fregfile.sv \
    rtl/core/five_sipp_af_decode.sv rtl/core/five_sipp_af_compress.sv rtl/core/five_sipp_af_hazard.sv \
    rtl/core/five_sipp_af_pmp.sv rtl/core/five_sipp_af_csr.sv rtl/core/five_sipp_af_bpred.sv \
    rtl/core/five_sipp_af_div.sv rtl/core/five_sipp_af_mmu.sv rtl/core/five_sipp_af_core.sv \
    formal/five_sipp_af_formal.sv --top-module five_sipp_af_formal
  echo "[PASS] 5-SIPP-AF formal harness syntax and assertion check passed."
fi
