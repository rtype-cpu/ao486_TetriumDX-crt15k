#!/bin/bash
# unit tests of rtl/soc/doom_draw.sv and draw_step.sv (Verilator)
set -e
cd "$(dirname "$0")/../.."
S=sim/doom_draw
python3 $S/step/doomwall.py $S/step/hwstep.h > /dev/null
python3 $S/step/dukewall.py $S/step/hwdstep.h > /dev/null
one() {
  O=build/doom_draw_$1; mkdir -p $O
  verilator --cc --exe --build -j 2 -O3 -Wno-fatal -Wno-WIDTH --top-module tb_top --Mdir $O rtl/soc/doom_draw.sv rtl/soc/draw_step.sv $S/tb_top.sv "$(realpath $S/$1.cpp)" -CFLAGS "-I$(realpath $S)" > $O/build.log 2>&1 || { grep -A4 Error $O/build.log; return 1; }
  grep -E "%Warning" $O/build.log || true
  for a in "1 0 0 25" "2 30 0 25" "3 30 40 9" "4 80 80 40"; do $O/Vtb_top $a || return 1; done
}
P=""; for t in tb tb_wall tb_duke tb_floor; do one $t & P="$P $!"; done
for p in $P; do wait $p; done
