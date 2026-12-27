#!/usr/bin/env bash
# priv.sh <vtop> <work dir> [spike]: directed privilege test on af2_top, and on Spike to check the test itself
set -uo pipefail
D=$(cd "$(dirname "$0")" && pwd) X=$1 W=$2 S=${3:-}; mkdir -p "$W"; r=0
"${RISCV_PREFIX}gcc" -march=rv64gc_zicsr_zifencei -mabi=lp64d -nostdlib -nostartfiles -static -Wl,-T,"$D/priv.ld" -Wl,--build-id=none "$D/priv_test.S" -o "$W/priv.elf" || exit 2
if [ -n "$S" ]; then timeout 20 "$S" --isa=rv64imafdc_zicsr_zifencei_zicntr --priv=msu --pmpregions=8 --pmpgranularity=4096 --triggers=0 "$W/priv.elf" > "$W/priv.spike" 2>&1; s=$?; echo "Spike: exit $s ($([ $s = 0 ] && echo pass || echo "failed test $s"))"; fi
for l in 2 30; do o=$("$X" "$W/priv.elf" +max=400000 +lat=$l 2>&1) && echo "af2_top, delay $l: pass" || { r=1; echo "af2_top, delay $l: $(grep -a 'tohost\|TIMEOUT' <<<"$o" | tr '\n' ' ')"; }; done; exit $r
