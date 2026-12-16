#!/bin/sh
# Verilator check of the 15 kHz TV stage on a mode 13h / 400-line raster.
# Needs verilator 5. Run from the repository root: sh sim/crt15k/run.sh
set -e
D=sim/crt15k
# Verilator re-runs initialisers of block-local regs every cycle; strip them for simulation.
sed -E "s/^(\s+reg\s+(\[[^]]+\]\s*)?[a-z_0-9]+)\s*=\s*[0-9]+'d0(\s*,\s*[a-z_0-9]+)?;/\1\3;/" rtl/soc/vga.v > $D/vga_sim.v
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-BLKANDNBLK --Mdir $D/obj_dir \
	--top-module tb -o tbsim $D/tb.sv $D/dpram_stub.sv $D/vga_sim.v rtl/soc/vga_tv15.sv sys/video_cleaner.sv
$D/obj_dir/tbsim | grep -v '^ce=\|^dbg'
