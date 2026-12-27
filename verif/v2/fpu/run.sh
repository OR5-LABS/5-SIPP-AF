#!/bin/bash
# TestFloat regression of af2_fpu.
#   TF=<dir of testfloat_gen, built with SPECIALIZE_TYPE=RISCV> OBJ=<build dir> run.sh [level] [jobs] [seed] [function filter]
set -u
here=$(cd "$(dirname "$0")" && pwd); rtl=${RTL:-$here/../../../rtl/v2}; OBJ=${OBJ:-$PWD/obj_fpu}
level=${1:-1}; jobs=${2:-2}; seed=${3:-1}; filt=${4:-.}
mkdir -p "$OBJ"
verilator --cc --exe --build -j 1 -O3 --x-assign unique --x-initial unique -CFLAGS -O2 -MAKEFLAGS "OPT_FAST=-O3 OPT_SLOW=-O1 OPT_GLOBAL=-O2" -Wno-fatal --top-module af2_fpu --Mdir "$OBJ" \
  "$rtl/af2_fpu_pkg.sv" "$rtl/af2_fpu_lzc.sv" "$rtl/af2_fpu.sv" "$here/tb_fpu.cpp" -o tb_fpu > "$OBJ/build.log" 2>&1 || { tail -20 "$OBJ/build.log"; exit 1; }
rms=(near_even minMag min max near_maxMag)
one() { # function rm variant
  f=$1; r=$2; v=$3; x=; case $f in *_to_i*|*_to_ui*) x=-exact;; esac
  "$TF/testfloat_gen" -level $level -seed $seed -tininessafter -r${rms[$r]} $x $f 2>/dev/null | thin $f | "$OBJ/tb_fpu" tf $f $r $v kill
}
# STRIDE=n keeps every n-th fma vector (the level 1 set has 6,133,248 for each run)
thin() { case $1 in *mulAdd) [ "${STRIDE:-1}" -gt 1 ] && { awk -v n=$STRIDE 'NR%n==1'; return; };; esac; cat; }
export -f one thin; export STRIDE=${STRIDE:-1}; export TF OBJ level seed; export RMS="${rms[*]}"
list=$OBJ/runs.txt; : > "$list"
for p in f32 f64; do
  o=f64; [ $p = f64 ] && o=f32
  for r in 0 1 2 3 4; do
    for f in add sub mul div sqrt; do echo ${p}_$f $r 0; done
    for i in i32 ui32 i64 ui64; do echo ${p}_to_$i $r 0; echo ${i}_to_$p $r 0; done
    echo ${p}_to_$o $r 0
    for v in 0 1 2 3; do echo ${p}_mulAdd $r $v; done
  done
  for f in eq le lt; do echo ${p}_$f 0 0; done
done | grep -E "$filt" > "$list"
out=${OUT:-$OBJ/level$level.seed$seed.txt}
xargs -a "$list" -P $jobs -L 1 bash -c 'rms=($RMS); one "$@"' _ > "$out" 2>&1
[ "$filt" = . ] && "$OBJ/tb_fpu" misc 4000000 >> "$out" 2>&1
grep -E 'FAIL|unknown' "$out" | head -40
awk -v want=$(wc -l < "$list") '/ vectors /{n++; for(i=1;i<=NF;i++){ if($i=="vectors"){v+=$(i+1); if($(i+1)==0) e++} if($i=="failures"){f+=$(i+1)} if($i=="kills")k+=$(i+1)}} /^misc/{print}
  END{printf "TestFloat: %d of %d runs, %d empty, %.0f vectors, %.0f failures, %.0f killed operations\n",n,want,e,v,f,k; exit (n!=want||e||f)}' "$out"
