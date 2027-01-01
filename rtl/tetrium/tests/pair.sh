#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# pairs (tetrium_pair.svh): random programs of simple instructions (tests/pairgen.py) in lockstep
# with the model, at several bus speeds and interrupt rates.  LOCK OK pairs=n: n pairs ran
# usage: tests/pair.sh [programs] [jobs]      (SIM= simulator)
cd "$(dirname "$0")/.."
export SIM=${SIM:-build/sim/Vtetrium_core} D=build/pair
NS=${1:-24}; JOBS=${2:-$(nproc)}
mkdir -p "$D"
cp tests/pairtf.s "$D/0.s"                       # (directed: TF set by POPF in front of a pair)
for s in $(seq 0 "$NS"); do
  { [ $s = 0 ] || python3 -I tests/pairgen.py $s > $D/$s.s; } && as --32 -o $D/$s.o $D/$s.s && ld -m elf_i386 -Ttext 0x30000 -o $D/$s.elf $D/$s.o &&
    objcopy -O binary $D/$s.elf $D/$s.bin && python3 -I tools/flat2img.py $D/$s.bin $D/$s.com || exit 1
done
for s in $(seq 0 "$NS"); do for a in "-l 1" "-l 4 -i 97" "-rb -i 211" "-l 7"; do echo "$s|$a"; done; done |
  xargs -P "$JOBS" -d '\n' -I{} bash -c 'IFS="|" read -r s a <<< "{}"; timeout 300 $SIM -k $a $D/$s.com 2>&1 | head -1 | cut -c1-400 | sed "s/^/[$a] /"' > "$D/res.txt"
grep -v "LOCK OK" "$D/res.txt" | head
echo "pair runs OK: $(grep -c 'LOCK OK' "$D/res.txt") / $((NS * 4 + 4))"
