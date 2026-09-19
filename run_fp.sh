#!/usr/bin/env bash
# run_fp.sh — Build & run the OFFICIAL riscv-tests rv64ud / rv64uf on Trishul.
# Tests are relinked to 0x0 (Trishul IRAM) and run on the existing tb_trishul.
# PASS = tohost writes 1.  Usage: ./run_fp.sh [rv64ud rv64uf ...]
set -uo pipefail
cd "$(dirname "$0")"
TC="${RISCV_TC:-$(dirname "$(command -v riscv-none-elf-gcc || echo /opt/riscv/bin/riscv-none-elf-gcc)")}"
GCC="$TC/riscv-none-elf-gcc"; OBJCOPY="$TC/riscv-none-elf-objcopy"
VVP="${VVP:-vvp}"; CMP=third_party/compliance
DIRS="${*:-rv64ud rv64uf}"
mkdir -p build/fp
[ -x sim/tb_trishul ] || { echo "build sim first (bash build.sh)"; exit 1; }
pass=0; fail=0; failed=""
for d in $DIRS; do
  for src in $CMP/riscv-tests/isa/$d/*.S; do
    [ -f "$src" ] || continue
    t=$(basename "$src" .S)
    if ! $GCC -march=rv64imafd -mabi=lp64d -nostdlib -nostartfiles -static -fno-pic \
         -Wl,--no-relax -I compliance -I $CMP/env -I $CMP/riscv-tests/isa/macros/scalar \
         -T compliance/link0.ld "$src" -o build/fp/$t.elf 2>build/fp/$t.log; then
      printf "  %-16s BUILD-ERR\n" "$d/$t"; fail=$((fail+1)); failed="$failed $t(b)"; continue; fi
    $OBJCOPY -O binary build/fp/$t.elf build/fp/$t.bin
    python tools/bin2hex64.py build/fp/$t.bin build/fp/$t.hex >/dev/null
    res=$($VVP sim/tb_trishul +IMEM=build/fp/$t.hex 2>/dev/null)
    if echo "$res" | grep -qE "tohost write: 0x0*1$|tohost write: 0x0+1 "; then
      printf "  %-16s PASS\n" "$d/$t"; pass=$((pass+1))
    else
      fw=$(echo "$res" | grep -oE "tohost write: 0x[0-9a-f]+" | head -1)
      printf "  %-16s FAIL [%s]\n" "$d/$t" "${fw:-no-tohost}"; fail=$((fail+1)); failed="$failed $t"
    fi
  done
done
echo "==== $pass passed, $fail failed of $((pass+fail)) ===="
if [ -n "$failed" ]; then echo "FAILED:$failed"; exit 1; fi
[ "$pass" -gt 0 ] || { echo "no tests found"; exit 1; }
exit 0
