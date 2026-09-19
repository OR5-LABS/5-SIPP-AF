#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
CROSS=riscv64-linux-gnu
CF="-march=rv64ima -mabi=lp64 -mcmodel=medany -ffreestanding -nostdlib -fno-pie -no-pie -fno-stack-protector -fno-common -O2 -fno-builtin -g"
${CROSS}-gcc $CF -c boot.S   -o boot.o
${CROSS}-gcc $CF -c kernel.c -o kernel.o
${CROSS}-gcc $CF -Wl,-T,link.ld boot.o kernel.o -o ckernel.elf 2>&1 | grep -v build-id || true
${CROSS}-size ckernel.elf
${CROSS}-objcopy -O binary --only-section=.text ckernel.elf ckernel.bin
python3 - ckernel.bin ckernel.hex <<'PY'
import sys
d=open(sys.argv[1],'rb').read()
if len(d)%8: d+=b'\x00'*(8-len(d)%8)
open(sys.argv[2],'w').write(''.join('%016x\n'%int.from_bytes(d[i:i+8],'little') for i in range(0,len(d),8)))
print("words",len(d)//8)
PY
echo BUILT_NOC
