#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ -d "/opt/riscv/bin" && ":$PATH:" != *":/opt/riscv/bin:"* ]]; then
  export PATH="/opt/riscv/bin:$PATH"
fi

find_gcc() {
  local pfx
  for pfx in "${RISCV_TC:+$RISCV_TC/}riscv64-unknown-elf" "${RISCV_TC:+$RISCV_TC/}riscv-none-elf" "${RISCV_TC:+$RISCV_TC/}riscv64-elf" riscv64-unknown-elf riscv-none-elf riscv64-elf; do
    if command -v "$pfx-gcc" > /dev/null 2>&1; then echo "$pfx"; return 0; fi
  done
  return 1
}
TCP=$(find_gcc) || { echo "ERROR: no 64-bit RISC-V GCC found (set RISCV_TC)"; exit 1; }
GCC="${GCC:-$TCP-gcc}"
OBJCOPY="${OBJCOPY:-$TCP-objcopy}"

FLAGS="-O2 -march=rv64imac_zicsr -mabi=lp64 -nostartfiles -nostdlib -fno-builtin-memset -fno-builtin-memcpy -fno-pic -Wl,--no-relax -mcmodel=medany"
INCLUDES="-I. -Ibarebones"

ITERATIONS="${1:-10}"
LDSCRIPT="${LDSCRIPT:-link.ld}"

echo "Compiling CoreMark for 5-SIPP-AF (${ITERATIONS} iterations)..."

"$GCC" $FLAGS $INCLUDES -T "$LDSCRIPT" \
    -DITERATIONS=$ITERATIONS -DFLAGS_STR="\"$FLAGS\"" \
    -DPERFORMANCE_RUN=1 \
    start.S \
    core_portme.c \
    core_list_join.c \
    core_main.c \
    core_matrix.c \
    core_state.c \
    core_util.c \
    barebones/ee_printf.c \
    -lgcc \
    -o coremark.elf

echo "Generating hex file..."
"$OBJCOPY" -O binary coremark.elf coremark.bin
python3 -c '
import sys
d = open(sys.argv[1], "rb").read()
if len(d) % 8: d += b"\x00" * (8 - len(d) % 8)
words = ["%016x" % int.from_bytes(d[i:i+8], "little") for i in range(0, len(d), 8)]
open(sys.argv[2], "w").write("\n".join(words) + "\n")
print(f"{sys.argv[2]}: {len(words)} 64-bit words ({len(words)*8} bytes)")
' coremark.bin coremark.hex
echo "Done. coremark.hex is ready."
