#!/usr/bin/env bash
# mkrom.sh <bootrom.mem>: assembles bootrom.S into 64-bit hex words for $readmemh
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd) X=${CROSS:-riscv64-linux-gnu-}; T=$(mktemp -d); trap 'rm -rf $T' EXIT
${X}gcc -march=rv64ima_zicsr_zifencei -mabi=lp64 -nostdlib -nostartfiles -static -fno-pic -Wl,-Ttext=0x10000 -Wl,--build-id=none -Wl,--no-relax "$D/bootrom.S" -o $T/r.elf
! ${X}readelf -S $T/r.elf | grep -q '\.got' || { echo 'the ROM must not need an address table'; exit 1; }
${X}objcopy -O binary -j .text $T/r.elf $T/r.bin
python3 -c 'import sys,struct;d=open(sys.argv[1],"rb").read();assert len(d)<=16384;d+=b"\0"*(16384-len(d));open(sys.argv[2],"w").write("".join("%016x\n"%w for (w,) in struct.iter_unpack("<Q",d)));print("boot ROM ok")' $T/r.bin "$1"
