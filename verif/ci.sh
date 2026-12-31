#!/usr/bin/env bash
# ci.sh [work directory]: the checks of rtl/v2 that take a few minutes: lint, random lockstep of the core with interrupts and faults,
# directed privilege test on the whole design. Needs Verilator 5 and a bare-metal compiler (RISCV_PREFIX, default riscv64-unknown-elf-).
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd) R=$D/../rtl/v2 W=$(realpath -m "${1:-/tmp/af2_ci}"); mkdir -p "$W"; export RISCV_PREFIX=${RISCV_PREFIX:-riscv64-unknown-elf-} JOBS=${JOBS:-2}
echo "== lint"; verilator --version
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME -Wno-PINCONNECTEMPTY -I"$R" "$R"/af2_{pkg,fpu_pkg,mem_pkg}.sv \
  "$R"/af2_{decode,rvc,alu,div,mul,csr,tage,fpu_lzc,fpu,core}.sv $(ls "$R"/af2_mem_*.sv | grep -v _pkg) "$R"/af2_top.sv --top-module af2_top
echo "== lockstep"; bash "$D"/lockstep/build.sh "$W"/lockstep > "$W"/lockstep.log 2>&1 || { tail -20 "$W"/lockstep.log; exit 1; }
for f in 0x1FF 0x1F9 0x1D0; do "$W"/lockstep/cosim 1 20 5000 $f; done
echo "== directed privilege test on af2_top"; bash "$D"/top/build.sh "$W"/top > "$W"/top.log 2>&1 || { tail -20 "$W"/top.log; exit 1; }
bash "$D"/top/priv.sh "$W"/top/vtop "$W"/priv 2>&1 | grep -v "RWX permissions"
echo "== all checks passed"
