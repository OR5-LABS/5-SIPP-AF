#!/bin/bash
# lat.sh <rtl dir> <build dir> [bus latencies] : builds and runs the latency measurement
set -e
H=$(cd "$(dirname "$0")" && pwd); R=$1; B=$2; shift 2
verilator --cc --exe --build -j 1 -O3 -CFLAGS "-O2 -w" --top af2_mem_top -I"$R" -Wno-fatal -Wno-lint --Mdir "$B" -o tb_lat \
  "$R"/af2_mem_pkg.sv $(ls "$R"/af2_mem_*.sv | grep -v _pkg) "$H/tb_lat.cpp" > "$B.log" 2>&1 || { grep -m5 -i error "$B.log"; exit 1; }
"$B"/tb_lat "$@"
