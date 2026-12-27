#!/usr/bin/env bash
# build.sh <output dir>: simulator for af2_linux_soc; the boot ROM image bootrom.mem must be in the working directory at run time
set -euo pipefail
cd "$(dirname "$0")"; O=$1 R=../../rtl/v2 S=../../fpga/arty_linux/rtl; mkdir -p "$O"
verilator --cc --exe --build -j "${JOBS:-1}" -O3 --x-assign fast --x-initial fast --noassert -CFLAGS "-O2 -w" -Wno-fatal -Wno-lint -Wno-style -I$R \
  $R/af2_{pkg,fpu_pkg,mem_pkg}.sv $R/af2_{decode,rvc,alu,div,mul,csr,tage,fpu_lzc,fpu,core}.sv $(ls $R/af2_mem_*.sv | grep -v -e _pkg -e _top) $R/af2_mem_top.sv \
  $R/af2_top.sv $S/af2_uart16550.sv $S/af2_plic.sv $S/af2_linux_soc.sv tb_soc.sv "$PWD/tb_soc.cpp" --top-module tb_soc --Mdir "$O" -o tb_soc
