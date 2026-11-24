#!/usr/bin/env bash
# build_dhrystone.sh — compile Dhrystone 2.1 for 5-SIPP-AF simulation.
# Usage: ./build_dhrystone.sh [NUMBER_OF_RUNS]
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

RUNS="${1:-1000}"
LDSCRIPT="${LDSCRIPT:-link.ld}"

FLAGS="-O2 -march=rv64imac_zicsr -mabi=lp64 -nostartfiles -nostdlib -fno-builtin-memset -fno-builtin-memcpy -fno-pic -Wl,--no-relax -mcmodel=medany"
INCLUDES="-I."

echo "Compiling Dhrystone for 5-SIPP-AF (${RUNS} runs)..."

"$GCC" $FLAGS $INCLUDES -T "$LDSCRIPT" \
    -DNUMBER_OF_RUNS="${RUNS}" \
    -DCLK_FREQ_HZ=50000000 \
    start.S \
    dhry_1.c \
    dhry_2.c \
    dhry_port.c \
    ee_printf.c \
    -lgcc \
    -o dhrystone.elf

echo "Generating hex..."
"$OBJCOPY" -O binary dhrystone.elf dhrystone.bin
python3 -c '
import sys
d = open(sys.argv[1], "rb").read()
if len(d) % 8: d += b"\x00" * (8 - len(d) % 8)
words = ["%016x" % int.from_bytes(d[i:i+8], "little") for i in range(0, len(d), 8)]
open(sys.argv[2], "w").write("\n".join(words) + "\n")
print(f"{sys.argv[2]}: {len(words)} 64-bit words ({len(words)*8} bytes)")
' dhrystone.bin dhrystone.hex
echo "Done. dhrystone.hex is ready."
