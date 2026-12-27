#!/usr/bin/env bash
# build_fw.sh <opensbi source> <kernel Image> <output dir> [memory size, default 0x10000000] [arguments for init]
# CLK_HZ (environment, default 50000000): core clock of the bitstream, which is also the time base
# OpenSBI with the kernel as payload at 0x8020_0000: fw.elf (simulation) and fw.bin (board, load at 0x8000_0000)
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd) S=$(realpath "$1") I=$(realpath "$2") O=$3 MEM=${4:-0x10000000} ARGS=${5:-}; mkdir -p "$O"; O=$(realpath "$O")
sed "s/TIMEBASE/${CLK_HZ:-50000000}/; s/MEM_SIZE/$MEM/; s/ INIT_ARGS/${ARGS:+ -- $ARGS}/" "$D/af2.dts" > "$O/af2.dts"; dtc -q -I dts -O dtb -o "$O/af2.dtb" "$O/af2.dts"
make -s -C "$S" O="$O/sbi" PLATFORM=generic CROSS_COMPILE="${CROSS:-riscv64-linux-gnu-}" PLATFORM_RISCV_ISA=rv64imafdc_zicsr_zifencei PLATFORM_RISCV_ABI=lp64d \
  FW_FDT_PATH="$O/af2.dtb" FW_PAYLOAD=y FW_PAYLOAD_PATH="$I" FW_JUMP=n FW_DYNAMIC=n -j"${JOBS:-2}"
cp "$O/sbi/platform/generic/firmware/fw_payload.elf" "$O/fw.elf"; cp "$O/sbi/platform/generic/firmware/fw_payload.bin" "$O/fw.bin"; ls -la "$O"/fw.*
