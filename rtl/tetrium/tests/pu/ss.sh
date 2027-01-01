#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# the drawing unit's look at a new loop is no instruction: MOV SS as the first instruction of every loop
# still holds off interrupts for one instruction.  Programs of tests/addrgen.py with it put in, in lockstep.
# usage: tests/pu/ss.sh [programs] [jobs]     (SIM= simulator with PU=1 and programs that do no loop here)
cd "$(dirname "$0")/../.."
export SIM=${SIM:-build/sim_pu/Vtetrium_core} D=build/ss
mkdir -p $D
one() {
  s=$1; x='movw sssel, %ss'
  python3 -I tests/addrgen.py $s | awk -v x="$x" '{print} /^top[0-9]+:/ {print "    " x} END {print ".align 4\nsssel: .word 16, 0"}' > $D/$s.s
  as --32 -o $D/$s.o $D/$s.s && ld -m elf_i386 -Ttext 0x30000 -o $D/$s.elf $D/$s.o && objcopy -O binary $D/$s.elf $D/$s.bin &&
    python3 -I tools/flat2img.py $D/$s.bin $D/$s.com || { echo "$s: build FAILED"; exit; }
  for a in "-l 4 -i 127" "-l 4 -i 151" "-rb -i 139" "-rb -i 211"; do { timeout 240 $SIM -k $a $D/$s.com 2>&1 || echo "$s.com TIMEOUT"; } | grep -v "^LT" | head -1 | cut -c1-300 | sed "s/^/[$a] /"; done
}
export -f one
seq 1 ${1:-8} | xargs -P ${2:-4} -I{} bash -c 'one {}' > $D/res.txt
grep -v "LOCK OK" $D/res.txt | head
echo "loops that start with MOV SS OK: $(grep -c 'LOCK OK' $D/res.txt) / $((${1:-8} * 4))"
