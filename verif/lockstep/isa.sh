#!/usr/bin/env bash
# isa.sh <riscv-tests checkout> <dir with Vdut objects> <work dir>  (RISCV_PREFIX = compiler prefix)
# Builds the -p- tests of rv64ui/um/ua/uc/mi/si and runs each with and without random waits.
set -uo pipefail
RT=$1 OBJ=$2 W=$3 H="$(cd "$(dirname "$0")" && pwd)"; mkdir -p "$W"
VR=$(verilator --getenv VERILATOR_ROOT)
g++ -O1 -w -I"$OBJ" -I"$VR/include" -I"$VR/include/vltstd" "$H/isa.cpp" "$OBJ"/Vdut__ALL.a "$OBJ"/verilated*.o -o "$W/isa" -pthread || exit 2
p=0 t=0
for s in rv64ui rv64um rv64ua rv64uc rv64mi rv64si; do for S in "$RT"/isa/$s/*.S; do n=$(basename "$S" .S); e="$W/$s-$n"; t=$((t+1))
  if ! "${RISCV_PREFIX}gcc" -march=rv64g_zicsr_zifencei_c -mabi=lp64 -static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles -I"$RT/env/p" -I"$RT/isa/macros/scalar" -T"$RT/env/p/link.ld" "$S" -o "$e" 2> "$e.err"; then echo "$s-$n BUILD FAILED"; continue; fi
  "${RISCV_PREFIX}objcopy" -O binary "$e" "$e.bin"; th=$("${RISCV_PREFIX}nm" "$e" | awk '$3=="tohost"{print $1}')
  a=$("$W/isa" "$e.bin" 200000 "$th"); b=$("$W/isa" "$e.bin" 400000 "$th" 1)
  if [[ $a == PASS* && $b == PASS* ]]; then p=$((p+1)); else echo "$s-$n: $a / with waits: $b"; fi
done; done
echo "riscv-tests: $p of $t passed"
