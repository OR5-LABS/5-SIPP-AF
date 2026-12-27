#!/usr/bin/env bash
# build.sh <output dir>: simulator for complete programs on rtl/v2 (one compile job unless JOBS is set)
set -euo pipefail
cd "$(dirname "$0")"; O=$1 R=../../rtl/v2; mkdir -p "$O"
verilator --cc --exe --build -j "${JOBS:-1}" -O3 --x-assign fast --x-initial fast -CFLAGS "-O1 -w" -Wno-fatal -Wno-lint -Wno-style -I$R \
  $R/af2_pkg.sv $R/af2_fpu_pkg.sv $R/af2_{decode,rvc,alu,div,mul,csr,tage,core,tcm}.sv vtop.sv "$PWD/vtop.cpp" --top-module vtop --Mdir "$O" -o vtop
