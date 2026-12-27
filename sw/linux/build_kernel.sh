#!/usr/bin/env bash
# build_kernel.sh <linux source> <output dir> [init argument]: Image with init.c as its root file system
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd) L=$(realpath "$1") O=$2 ARG=${3:-}; mkdir -p "$O/root"; O=$(realpath "$O"); X=${CROSS:-riscv64-linux-gnu-}
${X}gcc -O2 -static -march=rv64gc -mabi=lp64d "$D/init.c" -o "$O/root/init" -lm; ${X}strip "$O/root/init"
printf 'dir /dev 755 0 0\nnod /dev/console 600 0 0 c 5 1\nfile /init %s 755 0 0\n' "$O/root/init" > "$O/root.list"
M="make -s -C $L O=$O/k ARCH=riscv CROSS_COMPILE=$X"; mkdir -p "$O/k"; $M tinyconfig
{ cat "$D/kernel.config"; echo "CONFIG_INITRAMFS_SOURCE=\"$O/root.list\""; } > "$O/frag"
(cd "$L" && KCONFIG_CONFIG=$O/k/.config bash scripts/kconfig/merge_config.sh -m -O "$O/k" "$O/k/.config" "$O/frag" > "$O/merge.log"); $M olddefconfig
while read -r l; do case "$l" in CONFIG_*=n) grep -q "^${l%=n}=" "$O/k/.config" && echo "not applied: $l";; CONFIG_*) grep -qxF "$l" "$O/k/.config" || echo "not applied: $l";; esac; done < "$O/frag" || true
nice -n 10 $M -j"${JOBS:-2}" Image; ls -la "$O/k/arch/riscv/boot/Image"
