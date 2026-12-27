#!/usr/bin/env bash
# build.sh <output dir>: simulator for af2_top (JOBS compile jobs, default 1)
set -euo pipefail
cd "$(dirname "$0")"; O=$1 R=../../rtl/v2; mkdir -p "$O"
verilator --cc --exe --build -j "${JOBS:-1}" -O3 --x-assign fast --x-initial fast -CFLAGS "-O2 -w" -Wno-fatal -Wno-lint -Wno-style -I$R \
  $R/af2_{pkg,fpu_pkg,mem_pkg}.sv $R/af2_{decode,rvc,alu,div,mul,csr,tage,fpu_lzc,fpu,core}.sv $R/af2_mem_{ram,tlb,pmp,walker,icache,dcache,top}.sv \
  $R/af2_top.sv vtop.sv "$PWD/vtop.cpp" --top-module vtop --Mdir "$O" -o vtop
