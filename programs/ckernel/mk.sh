#!/usr/bin/env bash
# mk.sh <cfile> <hexout> [march]  — build a ckernel image from boot.S + <cfile>.
set -euo pipefail
cd "$(dirname "$0")"
CFILE="$1"; HEX="$2"; MARCH="${3:-rv64ima}"
CROSS=riscv64-linux-gnu
CF="-march=${MARCH} -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-pie -no-pie -fno-stack-protector -fno-common -O2 -fno-builtin -g"
${CROSS}-gcc $CF -c boot.S  -o boot.o
${CROSS}-gcc $CF -c "$CFILE" -o obj.o
${CROSS}-gcc $CF -Wl,-T,link.ld boot.o obj.o -o out.elf 2>&1 | grep -v build-id || true
${CROSS}-objcopy -O binary --only-section=.text out.elf out.bin
python3 - out.bin "$HEX" <<'PY'
import sys
d=open(sys.argv[1],'rb').read()
if len(d)%8: d+=b'\x00'*(8-len(d)%8)
open(sys.argv[2],'w').write(''.join('%016x\n'%int.from_bytes(d[i:i+8],'little') for i in range(0,len(d),8)))
print("words",len(d)//8)
PY
