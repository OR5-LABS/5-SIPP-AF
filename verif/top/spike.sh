#!/usr/bin/env bash
# spike.sh <spike> <vtop> <gen> <work dir> <first seed> <seeds> <instructions> <features> [vtop options]
# Random programs on af2_top against Spike, instruction by instruction. Stops at the first difference.
set -uo pipefail
S=$1 X=$2 G=$3 W=$4 a=$5 n=$6 N=$7 F=$8; shift 8; mkdir -p "$W"; ok=0; : > "$W/events$F.txt"
for ((s=a; s<a+n; s++)); do "$G" $s $F "$W/p$F.elf" || continue
  o=$("$S" --isa=rv64imafdc_zicsr_zifencei_zicntr --priv=msu --pmpregions=8 --pmpgranularity=4096 --triggers=0 --no-dm -m0x80000000:0x40000 --log-commits --log=/dev/stdout "$W/p$F.elf" 2>/dev/null </dev/null |
      "$X" "$W/p$F.elf" +spike=- +n=$N +max=$((N*60)) "$@" 2>&1); r=$?
  if grep -aq "^VTOP pass" <<<"$o"; then ok=$((ok+1)); grep -a '^VTOP exceptions' <<<"$o" >> "$W/events$F.txt"; else echo "seed $s features $F:"; grep -av "^$" <<<"$o" | tail -14; exit 1; fi
done
echo "features $F seeds $a..$((a+n-1)): $ok programs of $N instructions equal to Spike; $(awk '{k="e"; for(i=3;i<=NF;i++){ if($i ~ /interrupts/){k="i";continue} split($i,a,":"); if(a[2]!="") n[k" "a[1]]+=a[2]+0 }} END{for(x in n) printf "%s:%d ",x,n[x]}' "$W/events$F.txt")"
