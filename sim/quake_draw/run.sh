#!/bin/bash
# unit test of rtl/soc/quake_draw.sv (Verilator)
set -e
cd "$(dirname "$0")/../.."
O=build/quake_draw; mkdir -p $O
verilator --cc --exe --build -j 4 -O3 --assert -Wno-fatal -Wno-WIDTH --top-module tb_top --Mdir $O rtl/soc/quake_draw.sv sim/quake_draw/tb_top.sv "$(realpath sim/quake_draw/tb.cpp)" > $O/build.log 2>&1 || { grep -A4 -i error $O/build.log; exit 1; }
[ -n "$NORUN" ] || for a in "1 60" "2 60 -busy 30" "3 60 -busy 30 -cpu 10 -lat 20" "4 60 -cpu 40 -lat 40"; do $O/Vtb_top random $a; done
