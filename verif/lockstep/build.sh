#!/usr/bin/env bash
# build.sh <output dir> : lockstep simulator for rtl/v2
set -euo pipefail
cd "$(dirname "$0")"; O="${1:-/tmp/af2_lockstep}"; R=../../rtl/v2; mkdir -p "$O"
verilator --cc --exe --build -j "${JOBS:-2}" -O3 --x-assign fast --x-initial fast --public-flat-rw -CFLAGS "-O1 -w" -Wno-fatal -Wno-lint -Wno-style -I$R \
  $R/af2_pkg.sv $R/af2_fpu_pkg.sv $R/af2_{decode,rvc,alu,div,mul,csr,tage,core,tcm}.sv dut.sv "$PWD/cosim.cpp" --top-module dut --Mdir "$O" -o cosim
