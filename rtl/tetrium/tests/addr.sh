#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# late base: random programs that use values as addresses right after making them (tests/addrgen.py),
# in lockstep with the model, at several bus speeds and interrupt rates
# usage: tests/addr.sh [programs] [jobs] [first seed]     (SIM= simulator)
cd "$(dirname "$0")/.."
export SIM=${SIM:-build/sim/Vtetrium_core} D=build/addr
NS=${1:-24}; JOBS=${2:-$(nproc)}; S0=${3:-1}
mkdir -p "$D"
one() {
  s=$1
  python3 -I tests/addrgen.py $s > $D/$s.s && as --32 -o $D/$s.o $D/$s.s && ld -m elf_i386 -Ttext 0x30000 -o $D/$s.elf $D/$s.o &&
    objcopy -O binary $D/$s.elf $D/$s.bin && python3 -I tools/flat2img.py $D/$s.bin $D/$s.com || { echo "seed $s: build FAILED"; exit; }
  for a in "-l 1" "-l 4 -i 97" "-rb -i 211" "-l 7"; do { timeout 240 $SIM -k $a $D/$s.com 2>&1 || echo "$s.com TIMEOUT"; } | grep -v "^LT" | head -1 | cut -c1-400 | sed "s/^/[$a] /"; done
}
export -f one
seq $S0 $((S0 + NS - 1)) | xargs -P "$JOBS" -I{} bash -c 'one {}' > "$D/res.txt"
grep -v "LOCK OK" "$D/res.txt" | head
echo "address runs OK: $(grep -c 'LOCK OK' "$D/res.txt") / $((NS * 4))"
