#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# shifts by a constant of values just made (tests/shgen.py) in lockstep with the model
# usage: tests/sh.sh [programs] [jobs]      (SIM= simulator)
cd "$(dirname "$0")/.."
export SIM=${SIM:-build/sim/Vtetrium_core} D=${SHD:-build/sh}
NS=${1:-12}; JOBS=${2:-$(nproc)}
mkdir -p "$D"
for s in $(seq 1 "$NS"); do
  python3 -I tests/shgen.py $s 12 > $D/$s.s && as --32 -o $D/$s.o $D/$s.s && objcopy -O binary $D/$s.o $D/$s.com || exit 1
done
for s in $(seq 1 "$NS"); do for a in "-l 1" "-l 5" "-rb"; do echo "$s|$a"; done; done |
  xargs -P "$JOBS" -d '\n' -I{} bash -c 'IFS="|" read -r s a <<< "{}"; timeout 300 $SIM -k $a $D/$s.com 2>&1 | head -1 | cut -c1-300 | sed "s/^/[$a] /"' > "$D/res.txt"
grep -v "LOCK OK" "$D/res.txt" | head
echo "shift runs OK: $(grep -c 'LOCK OK' "$D/res.txt") / $((NS * 3))"
