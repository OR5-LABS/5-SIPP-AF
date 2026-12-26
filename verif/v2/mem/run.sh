#!/bin/bash
# run.sh <build dir> <first seed> <last seed> <cycles> [jobs] : prints failures, totals and coverage; exit 1 on a failure
D=$1/out; rm -rf "$D"; mkdir -p "$D"
seq "$2" "$3" | xargs -P "${5:-2}" -I{} sh -c "$1/tb_mem {} $4 > $D/{} 2>&1 || echo CRASH >> $D/{}"
grep -L '^PASS' "$D"/* | while read -r f; do echo "$(basename "$f"): $(grep -h FAIL "$f" || echo no result)"; done
echo "runs passed: $(cat "$D"/* | grep -c '^PASS') of $(ls "$D" | wc -l)"
cat "$D"/* | awk '/^PASS/{for(i=4;i<NF;i+=2)t[$i]+=$(i+1)} /^COV/{c[$2]+=$3} END{for(k in t)print "TOTAL",k,t[k]; for(k in c)print "COV",k,c[k]}' | sort -k1,1r -k2,2
[ "$(cat "$D"/* | grep -c '^PASS')" = "$(ls "$D" | wc -l)" ]
