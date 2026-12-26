#!/bin/bash
# build.sh <rtl dir> <build dir> : Verilator model of the memory system with the random test bench
set -e
H=$(cd "$(dirname "$0")" && pwd)
verilator --cc --exe --build -j 2 -O3 --public-flat-rw --x-initial unique -CFLAGS "-O2 -w" --top af2_mem_top -I"$1" \
  -Wno-fatal -Wno-lint --Mdir "$2" -o tb_mem "$1"/af2_mem_pkg.sv $(ls "$1"/af2_mem_*.sv | grep -v _pkg) "$H/tb_mem.cpp" > "$2.log" 2>&1 || { grep -m5 -i error "$2.log"; exit 1; }
