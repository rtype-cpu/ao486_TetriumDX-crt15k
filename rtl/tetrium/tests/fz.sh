#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# fused texture pixels (tetrium_decode.sv): random programs around them (tests/fzgen.py) in lockstep
# with the model, at several bus speeds and interrupt rates.  LOCK OK fused=a/b: a of b pixels fused
# usage: tests/fz.sh [programs] [jobs]      (SIM= simulator)
cd "$(dirname "$0")/.."
export SIM=${SIM:-build/sim/Vtetrium_core} D=build/fz
NS=${1:-24}; JOBS=${2:-$(nproc)}
mkdir -p "$D"
for s in $(seq 1 "$NS"); do
  python3 -I tests/fzgen.py $s > $D/$s.s && as --32 -o $D/$s.o $D/$s.s && ld -m elf_i386 -Ttext 0x30000 -o $D/$s.elf $D/$s.o &&
    objcopy -O binary $D/$s.elf $D/$s.bin && python3 -I tools/flat2img.py $D/$s.bin $D/$s.com || exit 1
done
for s in $(seq 1 "$NS"); do for a in "-l 1" "-l 4 -i 97" "-rb -i 211" "-l 7"; do echo "$s|$a"; done; done |
  xargs -P "$JOBS" -d '\n' -I{} bash -c 'IFS="|" read -r s a <<< "{}"; timeout 300 $SIM -k $a $D/$s.com 2>&1 | head -1 | cut -c1-400 | sed "s/^/[$a] /"' > "$D/res.txt"
grep -v "LOCK OK" "$D/res.txt" | head
echo "fused pixel runs OK: $(grep -c 'LOCK OK' "$D/res.txt") / $((NS * 4))"
