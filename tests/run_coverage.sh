#!/usr/bin/env bash
# ==============================================================================
# tests/run_coverage.sh — Aggregated RTL Line Coverage for 5-SIPP-AF (Verilator)
# ==============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."

COVDIR="sim/cov"
mkdir -p "$COVDIR/dats"
rm -f "$COVDIR"/dats/*.dat

CELLS=(
  rtl/core/five_sipp_af_pkg.sv
  rtl/core/five_sipp_af_fpu_dp.sv
  rtl/core/five_sipp_af_fpu_dcmp.sv
  rtl/core/five_sipp_af_fpu_cvt.sv
  rtl/core/five_sipp_af_fpu_f2f.sv
  rtl/core/five_sipp_af_fpu_fma.sv
  rtl/core/five_sipp_af_fdivsqrt_dp.sv
  shared/fpu/rtl/five_sipp_af_sp_fpu.sv
  shared/fpu/rtl/five_sipp_af_sp_fdivsqrt.sv
  rtl/core/five_sipp_af_alu.sv
  rtl/core/five_sipp_af_regfile.sv
  rtl/core/five_sipp_af_fregfile.sv
  rtl/core/five_sipp_af_decode.sv
  rtl/core/five_sipp_af_compress.sv
  rtl/core/five_sipp_af_hazard.sv
  rtl/core/five_sipp_af_pmp.sv
  rtl/core/five_sipp_af_csr.sv
  rtl/core/five_sipp_af_bpred.sv
  rtl/core/five_sipp_af_div.sv
  rtl/core/five_sipp_af_mmu.sv
  rtl/core/five_sipp_af_core.sv
  rtl/soc/five_sipp_af_bram.sv
  rtl/soc/five_sipp_af_uart.sv
  rtl/soc/five_sipp_af_clint.sv
  rtl/soc/five_sipp_af_plic.sv
  rtl/soc/five_sipp_af_keccak.sv
  rtl/soc/five_sipp_af_trng.sv
  rtl/soc/five_sipp_af_ntt.sv
  rtl/soc/five_sipp_af_axi4lite.sv
  rtl/soc/five_sipp_af_l1icache.sv
  rtl/soc/five_sipp_af_l1dcache.sv
  rtl/soc/five_sipp_af_soc.sv
)

VFLAGS="-Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNOPTFLAT -Wno-LATCH -Wno-TIMESCALEMOD -Wno-MULTIDRIVEN -Irtl/core -Irtl/soc -Ishared/fpu/rtl --binary --coverage-line -j 0"

echo "[COV-BUILD] Compiling coverage simulators..."
verilator $VFLAGS "${CELLS[@]}" tb/tb_five_sipp_af.sv \
  --top-module tb_five_sipp_af -Mdir "$COVDIR/obj_soc" -o "../tb_soc" > /dev/null

verilator $VFLAGS "${CELLS[@]}" rtl/soc/five_sipp_af_smp.sv tb/tb_five_sipp_af_smp.sv \
  --top-module tb_five_sipp_af_smp -Mdir "$COVDIR/obj_smp" -o "../tb_smp" > /dev/null

verilator $VFLAGS rtl/core/five_sipp_af_compress.sv tb/tb_five_sipp_af_compress.sv \
  --top-module tb_five_sipp_af_compress -Mdir "$COVDIR/obj_compress" -o "../tb_compress" > /dev/null

verilator $VFLAGS rtl/core/five_sipp_af_pkg.sv rtl/core/five_sipp_af_alu.sv tb/tb_five_sipp_af_alu.sv \
  --top-module tb_five_sipp_af_alu -Mdir "$COVDIR/obj_alu" -o "../tb_alu" > /dev/null
verilator $VFLAGS rtl/core/five_sipp_af_pkg.sv rtl/core/five_sipp_af_decode.sv tb/tb_five_sipp_af_decode.sv \
  --top-module tb_five_sipp_af_decode -Mdir "$COVDIR/obj_decode" -o "../tb_decode" > /dev/null
verilator $VFLAGS rtl/core/five_sipp_af_fpu_dp.sv tb/tb_fpu_dp.sv \
  --top-module tb_fpu_dp -Mdir "$COVDIR/obj_fpu_dp" -o "../tb_fpu_dp" > /dev/null
verilator $VFLAGS shared/fpu/rtl/five_sipp_af_sp_fdivsqrt.sv tb/tb_five_sipp_af_sp_fdivsqrt.sv \
  --top-module tb_five_sipp_af_sp_fdivsqrt -Mdir "$COVDIR/obj_sp_div" -o "../tb_sp_div" > /dev/null
verilator $VFLAGS rtl/soc/five_sipp_af_uart.sv rtl/soc/five_sipp_af_plic.sv tb/tb_five_sipp_af_soc_periph.sv \
  --top-module tb_five_sipp_af_soc_periph -Mdir "$COVDIR/obj_periph" -o "../tb_periph" > /dev/null

# FPU standalone unit simulators
python3 tests/fpu/gen_divsqrt.py > /dev/null
python3 tests/fpu/gen_mul.py > /dev/null
python3 tests/fpu/gen_dp.py > /dev/null

verilator $VFLAGS tests/fpu/tb_ds.sv rtl/core/five_sipp_af_fdivsqrt_dp.sv \
  --top-module tb_ds -Mdir "$COVDIR/obj_ds" -o "../tb_ds" > /dev/null

verilator $VFLAGS shared/fpu/rtl/five_sipp_af_sp_fpu.sv rtl/core/five_sipp_af_fpu_dp.sv tests/fpu/tb_mul.sv \
  --top-module tb_mul -Mdir "$COVDIR/obj_mul" -o "../tb_mul" > /dev/null

verilator $VFLAGS rtl/core/five_sipp_af_fpu_dp.sv rtl/core/five_sipp_af_fpu_fma.sv rtl/core/five_sipp_af_fpu_f2f.sv tests/fpu/tb_dp.sv \
  --top-module tb_dp -Mdir "$COVDIR/obj_dp" -o "../tb_dp" > /dev/null

echo "[COV-BUILD] Compiling test software..."
PYTHON="${PYTHON:-python3}"
"$PYTHON" programs/build_smoke.py > /dev/null
"$PYTHON" programs/build_smp.py > /dev/null
"$PYTHON" programs/build_protokernel.py > /dev/null
"$PYTHON" programs/build_sbi.py > /dev/null
"$PYTHON" programs/build_bench.py > /dev/null

echo "[COV-RUN] Running unit testbenches..."
./"$COVDIR"/tb_compress +verilator+coverage+file+"$COVDIR"/dats/compress.dat > /dev/null
./"$COVDIR"/tb_alu +verilator+coverage+file+"$COVDIR"/dats/alu.dat > /dev/null
./"$COVDIR"/tb_decode +verilator+coverage+file+"$COVDIR"/dats/decode.dat > /dev/null
./"$COVDIR"/tb_fpu_dp +verilator+coverage+file+"$COVDIR"/dats/tb_fpu_dp.dat > /dev/null
./"$COVDIR"/tb_sp_div +verilator+coverage+file+"$COVDIR"/dats/sp_div.dat > /dev/null
./"$COVDIR"/tb_periph +verilator+coverage+file+"$COVDIR"/dats/periph.dat > /dev/null
./"$COVDIR"/tb_dp +verilator+coverage+file+"$COVDIR"/dats/fpu_dp.dat > /dev/null
./"$COVDIR"/tb_ds +vec=build/fpu/divsqrt_ext_vec.txt +verilator+coverage+file+"$COVDIR"/dats/fpu_ds1.dat > /dev/null
./"$COVDIR"/tb_ds +verilator+coverage+file+"$COVDIR"/dats/fpu_ds2.dat > /dev/null
./"$COVDIR"/tb_mul +verilator+coverage+file+"$COVDIR"/dats/fpu_mul.dat > /dev/null

echo "[COV-RUN] Running SoC programs..."
./"$COVDIR"/tb_soc "+IMEM=programs/build/smoke.hex" +verilator+coverage+file+"$COVDIR"/dats/smoke.dat > /dev/null 2>&1 || true
./"$COVDIR"/tb_smp "+IMEM=programs/build/smp.hex" +verilator+coverage+file+"$COVDIR"/dats/smp.dat > /dev/null 2>&1 || true
./"$COVDIR"/tb_soc "+IMEM=programs/build/protokernel.hex" +verilator+coverage+file+"$COVDIR"/dats/protokernel.dat > /dev/null 2>&1 || true
./"$COVDIR"/tb_soc "+IMEM=programs/build/sbi.hex" +verilator+coverage+file+"$COVDIR"/dats/sbi.dat > /dev/null 2>&1 || true
./"$COVDIR"/tb_soc "+IMEM=programs/build/bench.hex" +verilator+coverage+file+"$COVDIR"/dats/bench.dat > /dev/null 2>&1 || true

echo "[COV-RUN] Running FP test suites..."
for hex in build/fp/*.hex; do
  [ -f "$hex" ] || continue
  tname=$(basename "$hex" .hex)
  ./"$COVDIR"/tb_soc +IMEM="$hex" +verilator+coverage+file+"$COVDIR/dats/fp_${tname}.dat" > /dev/null 2>&1 || true
done

echo "[COV-RUN] Running Berkeley ISA test suites..."
for hex in build/isa/*.hex; do
  [ -f "$hex" ] || continue
  tname=$(basename "$hex" .hex)
  ./"$COVDIR"/tb_soc +IMEM="$hex" +verilator+coverage+file+"$COVDIR/dats/isa_${tname}.dat" > /dev/null 2>&1 || true
done

echo "[COV-REPORT] Generating annotated coverage report..."
rm -rf "$COVDIR/ann_all"
mkdir -p "$COVDIR/ann_all"
verilator_coverage --annotate "$COVDIR/ann_all" --annotate-min 1 --annotate-all "$COVDIR"/dats/*.dat > /dev/null

python3 - << 'PY'
import os, glob, re

files = glob.glob("sim/cov/ann_all/*")
mod_stats = {}
core_hit = 0
core_total = 0

cov_re = re.compile(r"^(\s*\d+|%[0-9a-fA-F]+)\s")

for f in sorted(files):
    bn = os.path.basename(f)
    if not (bn.endswith(".sv") or bn.endswith(".v")): continue
    if bn.startswith("tb_") or "assert" in bn or "ram" in bn: continue
    hit = 0
    total = 0
    with open(f, "r", errors="ignore") as fp:
        for line in fp:
            if "verilator_coverage:" in line: continue
            m = cov_re.match(line)
            if m:
                token = m.group(1).strip()
                total += 1
                if not token.startswith("%"):
                    hit += 1
    if total > 0:
        mod_stats[bn] = (hit, total, (hit/total)*100)
        core_hit += hit
        core_total += total

print(f"\n=================================================================")
print(f"       5-SIPP-AF AGGREGATE RTL LINE COVERAGE: {core_hit/core_total*100:.2f}% ({core_hit}/{core_total})")
print(f"=================================================================\n")
for m, (h, t, p) in sorted(mod_stats.items(), key=lambda x: x[1][2], reverse=True):
    print(f"{m:32s}: {h:4d} / {t:4d} ({p:6.2f}%)")
print("-" * 55)
PY
