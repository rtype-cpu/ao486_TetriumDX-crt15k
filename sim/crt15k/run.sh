#!/bin/sh
# Verilator checks of the 15 kHz TV stage. Needs verilator 5. Run from the repository root:
#   sh sim/crt15k/run.sh        mode 13h / 400-line rasters: line rate, lines, frame rate
#   sh sim/crt15k/run.sh text   mode 03h, 8x8 TV text font, Interlace selected: stays progressive; ASCII dump of the output
set -e
D=sim/crt15k
TB=$D/tb.sv; [ "$1" = "text" ] && TB=$D/tb_text.sv
# Verilator re-runs initialisers of block-local regs every cycle; strip them for simulation.
sed -E "s/^(\s+reg\s+(\[[^]]+\]\s*)?[a-z_0-9]+)\s*=\s*[0-9]+'d0(\s*,\s*[a-z_0-9]+)?;/\1\3;/" rtl/soc/vga.v > $D/vga_sim.v
rm -rf $D/obj_dir
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-BLKANDNBLK --Mdir $D/obj_dir \
	--top-module tb -o tbsim $TB $D/dpram_stub.sv $D/vga_sim.v rtl/soc/vga_tv15.sv sys/video_cleaner.sv
$D/obj_dir/tbsim | grep -v '^ce=\|^dbg'
