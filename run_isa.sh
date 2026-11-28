#!/usr/bin/env bash
# run_isa.sh -- build & run the OFFICIAL riscv-tests integer/privileged suites
# on 5-SIPP-AF: rv64ui rv64um rv64ua rv64uc rv64mi rv64si (rv64uf/rv64ud run in
# run_fp.sh), plus "rv64ud-rvc": the rv64ud sources assembled for RV64GC so
# the assembler emits compressed FP loads/stores (C.FLD/C.FSD/...), which the
# plain rv64uc test does not cover, and "local": 5-SIPP-AF directed tests in
# tests/isa for behavior the official sources do not reach (C.FSD/C.FLDSP/
# C.FSDSP, divider special-case back-to-back, sstatus.SUM).
# Tests are built against the riscv-tests
# "p" environment adapted to the 5-SIPP-AF SoC (third_party/compliance/env_p:
# image linked at 0x0 in IRAM, result written to the tohost register at
# 0x2000_0000) and run on the unmodified tb/tb_five_sipp_af.sv + five_sipp_af_soc.
# PASS = tohost write of 1 with no testbench FAIL/assertion ERROR line.
#
# Tests that cannot run on this core/harness are listed in SKIP below with the
# reason and reported as SKIP -- never dropped silently.
#
# Usage: ./run_isa.sh [suite ...]      (default: all suites above)
# Exits non-zero if any test fails to build or does not PASS.
set -uo pipefail
cd "$(dirname "$0")"
if [ -z "${GCC:-}" ]; then
  for tuple in riscv-none-elf riscv64-unknown-elf riscv64-elf riscv-elf; do
    if command -v "${tuple}-gcc" &>/dev/null; then
      GCC="${tuple}-gcc"
      OBJCOPY="${tuple}-objcopy"
      break
    fi
  done
fi
GCC="${GCC:-riscv-none-elf-gcc}"
OBJCOPY="${OBJCOPY:-riscv-none-elf-objcopy}"
VVP="${VVP:-vvp}"
CMP=third_party/compliance; ENV=$CMP/env_p
SUITES="${*:-rv64ui rv64um rv64ua rv64uc rv64mi rv64si rv64ud-rvc local}"
OUT=build/isa
mkdir -p $OUT sim

# suite/test -> reason it cannot run here (reported as SKIP).
declare -A SKIP=(
  [rv64si/dirty]="needs mstatus.MPRV (not implemented, read-only 0) and the test image at DRAM_BASE 0x80000000; 5-SIPP-AF executes from IRAM at 0x0"
  [rv64si/icache-alias]="needs the test image at DRAM_BASE 0x80000000: it remaps virtual pages 0x0/0x1000, which overlap this image linked at 0x0"
  [rv64ui/ma_data]="needs misaligned load/store in hardware or a trap-and-emulate handler; 5-SIPP-AF raises address-misaligned exceptions instead, as rv64mi ma_addr and *-misaligned check"
)

echo "== Compiling tb_five_sipp_af (build.sh) =="
bash build.sh > $OUT/build.log 2>&1 || { echo "build.sh failed (see $OUT/build.log)"; exit 1; }

pass=0; fail=0; skip=0; failed=""
for d in $SUITES; do
  # riscv-tests builds the C suite with rv64gc and every other suite with rv64g.
  case "$d" in
    rv64uc|*-rvc|local) MARCH=rv64imafdc_zicsr_zifencei ;;
    *)                  MARCH=rv64imafd_zicsr_zifencei ;;
  esac
  case "$d" in local) SRCDIR=tests/isa ;; *) SRCDIR=$CMP/riscv-tests/isa/${d%-rvc} ;; esac
  for src in $SRCDIR/*.S; do
    [ -f "$src" ] || continue
    t=$(basename "$src" .S)
    if [ -n "${SKIP[$d/$t]+x}" ]; then
      printf "  %-24s SKIP (%s)\n" "$d/$t" "${SKIP[$d/$t]}"; skip=$((skip+1)); continue
    fi
    if ! $GCC -march=$MARCH -mabi=lp64 -static -mcmodel=medany -fvisibility=hidden \
         -nostdlib -nostartfiles -Wl,--no-relax -I $ENV -I $CMP/riscv-tests/isa/macros/scalar \
         -T $ENV/link.ld "$src" -o $OUT/$d-$t.elf 2>$OUT/$d-$t.cc.log; then
      printf "  %-24s FAIL [build error, see %s]\n" "$d/$t" "$OUT/$d-$t.cc.log"
      fail=$((fail+1)); failed="$failed $d/$t"; continue
    fi
    $OBJCOPY -O binary $OUT/$d-$t.elf $OUT/$d-$t.bin
    python3 tools/bin2hex64.py $OUT/$d-$t.bin $OUT/$d-$t.hex >/dev/null
    res=$(./sim/tb_five_sipp_af +IMEM=$OUT/$d-$t.hex 2>&1); vrc=$?
    echo "$res" > $OUT/$d-$t.sim.log
    if echo "$res" | grep -q "\[TB\] PASS" && ! echo "$res" | grep -qE "\[TB\] FAIL|ERROR"; then
      printf "  %-24s PASS\n" "$d/$t"; pass=$((pass+1))
    else
      why=$(echo "$res" | grep -oE "tohost write: 0x[0-9a-f]+|timeout|HALTED|ERROR.*" | head -1)
      printf "  %-24s FAIL [%s; vvp exit %s; last line: %s]\n" "$d/$t" "${why:-no verdict}" \
        "$vrc" "$(echo "$res" | tail -n 1)"
      fail=$((fail+1)); failed="$failed $d/$t"
    fi
  done
done
echo "  rv64*-v-* variants        SKIP (virtual-memory env: riscv-tests env/v (vm.c) is not vendored; the p-env runs above execute the same test bodies)"
echo "==== ISA: $pass passed, $fail failed, $skip skipped of $((pass+fail+skip)) (p env) ===="

# Negative control: rv64ui/add with test 2's expected sum corrupted (0 -> 1)
# must be reported by the core as failing test 2 (tohost = (2<<1)|1 = 5).
# This proves the harness really executes the test bodies (a broken
# environment that jumps straight to RVTEST_PASS would be caught here).
neg_ok=0
sed 's/TEST_RR_OP( 2,  add, 0x00000000, 0x00000000, 0x00000000 )/TEST_RR_OP( 2,  add, 0x00000001, 0x00000000, 0x00000000 )/' \
  $CMP/riscv-tests/isa/rv64ui/add.S > $OUT/neg_add.S
if ! cmp -s $OUT/neg_add.S $CMP/riscv-tests/isa/rv64ui/add.S &&
   $GCC -march=rv64imafd_zicsr_zifencei -mabi=lp64 -static -mcmodel=medany -fvisibility=hidden \
     -nostdlib -nostartfiles -Wl,--no-relax -I $ENV -I $CMP/riscv-tests/isa/macros/scalar \
     -T $ENV/link.ld $OUT/neg_add.S -o $OUT/neg_add.elf 2>$OUT/neg_add.cc.log; then
  $OBJCOPY -O binary $OUT/neg_add.elf $OUT/neg_add.bin
  python3 tools/bin2hex64.py $OUT/neg_add.bin $OUT/neg_add.hex >/dev/null
  ./sim/tb_five_sipp_af +IMEM=$OUT/neg_add.hex > $OUT/neg_add.sim.log 2>&1
  grep -q "tohost write: 0x0000000000000005 " $OUT/neg_add.sim.log && neg_ok=1
fi
if [ $neg_ok = 1 ]; then
  echo "negative control (corrupted rv64ui/add test 2): correctly reported tohost=5"
else
  echo "negative control UNEXPECTED: corrupted rv64ui/add was not reported as test 2 failing"
  failed="$failed negative-control"
fi

if [ -n "$failed" ]; then echo "FAILED:$failed"; exit 1; fi
[ "$pass" -gt 0 ] || { echo "no tests ran"; exit 1; }
exit 0
