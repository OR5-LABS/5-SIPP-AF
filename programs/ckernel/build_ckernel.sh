#!/usr/bin/env bash
# ============================================================================
# build_ckernel.sh — compile the 5-SIPP-AF C-runtime supervisor and pack it into
# the +IMEM hex format the 5-SIPP-AF TB / Verilator sim expects (one 64-bit word
# per line, little-endian).  Run under WSL (riscv64-linux-gnu-gcc):
#   MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' wsl -u root bash \
#     -c "cd /mnt/d/.../five_sipp_af && bash programs/ckernel/build_ckernel.sh"
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")"
HERE=$(pwd)
OUT="$HERE"

CROSS=riscv64-linux-gnu
CFLAGS="-march=rv64imac -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib \
        -fno-pie -no-pie -fno-stack-protector -fno-common -O2 -Wall -Wextra \
        -fno-builtin -g"

echo "== assembling boot.S =="
${CROSS}-gcc $CFLAGS -c boot.S    -o "$OUT/boot.o"
echo "== compiling kernel.c =="
${CROSS}-gcc $CFLAGS -c kernel.c  -o "$OUT/kernel.o"
echo "== linking =="
${CROSS}-gcc $CFLAGS -Wl,-T,link.ld -Wl,-Map,"$OUT/ckernel.map" \
        "$OUT/boot.o" "$OUT/kernel.o" -o "$OUT/ckernel.elf"

echo "== sizes =="
${CROSS}-size "$OUT/ckernel.elf"

# Extract ONLY the loadable IRAM image (.text/.rodata/.data live at 0x0).
${CROSS}-objcopy -O binary --only-section=.text "$OUT/ckernel.elf" "$OUT/ckernel.bin"

# Pack the binary into one 64-bit hex word per line (little-endian), matching
# $readmemh into a [63:0] mem word-addressed by byte/8.  Pad to a multiple of 8.
python3 - "$OUT/ckernel.bin" "$OUT/ckernel.hex" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
data = open(src, "rb").read()
if len(data) % 8:
    data += b"\x00" * (8 - len(data) % 8)
with open(dst, "w") as f:
    for i in range(0, len(data), 8):
        w = int.from_bytes(data[i:i+8], "little")
        f.write(f"{w:016x}\n")
print(f"  wrote {dst}: {len(data)} bytes = {len(data)//8} words")
PY

echo "== BUILT: $OUT/ckernel.hex =="
