#!/usr/bin/env bash
# isa.sh <riscv-tests checkout> <vtop> <work dir>: the -p- tests of RV64GC on af2_top (RISCV_PREFIX = compiler prefix)
set -uo pipefail
RT=$1 X=$2 W=$3; mkdir -p "$W"; p=0 t=0
for s in ${SUITES:-rv64ui rv64um rv64ua rv64uc rv64uf rv64ud rv64mi rv64si}; do for S in "$RT"/isa/$s/*.S; do n=$(basename "$S" .S); e="$W/$s-$n"; t=$((t+1))
  [ -s "$e" ] || "${RISCV_PREFIX}gcc" -march=rv64g_zicsr_zifencei_c -mabi=lp64 -static -mcmodel=medany -fvisibility=hidden -nostdlib -nostartfiles -I"$RT/env/p" -I"$RT/isa/macros/scalar" -T"$RT/env/p/link.ld" "$S" -o "$e" 2> "$e.err" || { echo "$s-$n BUILD FAILED"; continue; }
  o=$("$X" "$e" +max=3000000 +lat=${LAT:-20} +jit=8 2>&1) && p=$((p+1)) || echo "$s-$n: $(grep -aE 'tohost|TIMEOUT last|HANG' <<<"$o" | head -2 | tr '\n' ' ')"
done; done
echo "riscv-tests on af2_top: $p of $t passed"
