#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# mouse port test (Verilator, about a minute).   usage: sim/ps2/run.sh [old]
# old: the HPS read clears a byte that arrives in the same cycle; about 1 mouse reset in 400 then hangs the BIOS
cd "$(dirname "$0")"; B=build${1:+_$1}; mkdir -p $B
sed -n '/^module ps2_device/,/^endmodule/p' ../../sys/hps_io.sv > $B/ps2_device.sv
verilator --cc --exe --build -O3 -Wno-fatal -Wno-lint -Wno-style ${1:+-DOLD} --Mdir $B/obj --top-module top top.sv $B/ps2_device.sv \
  ../../rtl/soc/ps2.v ../../rtl/common/simple_fifo.v "$PWD/tb.cpp" -o t > $B/log.txt 2>&1 || { tail $B/log.txt; exit 1; }
P=()
for x in "2000 200 60 1" "2000 400 60 2" "2000 200 30 3" "2000 700 14 4"; do $B/obj/t $x & P+=($!); done
r=0; for p in "${P[@]}"; do wait $p || r=1; done; exit $r
