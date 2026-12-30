#!/bin/bash
# unit test of rtl/soc/doom_draw.sv (Verilator)
set -e
cd "$(dirname "$0")/../.."
O=build/doom_draw; mkdir -p $O
verilator --cc --exe --build -j 4 -O3 -Wno-fatal -Wno-WIDTH --top-module tb_top --Mdir $O rtl/soc/doom_draw.sv sim/doom_draw/tb_top.sv "$(realpath sim/doom_draw/tb.cpp)" > $O/build.log 2>&1 || { grep -A4 Error $O/build.log; exit 1; }
grep -E "%Warning" $O/build.log || true
for a in "1 0 0 25" "2 30 0 25" "3 30 40 9" "4 80 80 40"; do $O/Vtb_top $a; done
