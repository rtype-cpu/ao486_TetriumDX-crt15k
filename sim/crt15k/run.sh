#!/bin/sh
# Verilator checks of the 15 kHz TV stage. Needs verilator 5. Run from the repository root:
#   sh sim/crt15k/run.sh        mode 13h / 400-line rasters: line rate, lines, frame rate
#   sh sim/crt15k/run.sh text   mode 03h: 8x8 (Interlace selected, stays progressive), Squeezed and VGA 9x16 fonts; ASCII dumps
#   sh sim/crt15k/run.sh svga   the automatic switch to the scaler in SVGA modes (rtl/soc/svga_switch.sv)
set -e
if [ "$1" = "svga" ]; then
	verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style --Mdir sim/crt15k/obj_dir --top-module tb -o tbsim sim/crt15k/tb_svga.sv rtl/soc/svga_switch.sv > /dev/null
	exec sim/crt15k/obj_dir/tbsim
fi
D=sim/crt15k
TB=$D/tb.sv; [ "$1" = "text" ] && TB=$D/tb_text.sv; [ "$1" = "lines" ] && TB=$D/tb_lines.sv
#   sh sim/crt15k/run.sh lines  every line of the analog output through mode changes, 640x480 and SVGA modes
# Verilator re-runs initialisers of block-local regs every cycle; strip them for simulation.
sed -E "s/^(\s+reg\s+(\[[^]]+\]\s*)?[a-z_0-9]+)\s*=\s*[0-9]+'d0(\s*,\s*[a-z_0-9]+)?;/\1\3;/" rtl/soc/vga.v > $D/vga_sim.v
# ce_video is set with blocking assignments in a clocked block: a register in synthesis, a race in
# Verilator. Give it a non-blocking update for simulation.
perl -0pi -e 's/ce_video = 1\x27d0;/ce_nx = 1\x27d0;/; s/ce_video = 1\x27d1;\n(\s*)end\nend/ce_nx = 1\x27d1;\n$1end\n\tce_video <= ce_nx;\nend/; s/(reg \[27:0\] sum;)/$1 reg ce_nx;/' $D/vga_sim.v
rm -rf $D/obj_dir
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-BLKANDNBLK --Mdir $D/obj_dir \
	--top-module tb -o tbsim $TB $D/dpram_stub.sv $D/vga_sim.v rtl/soc/vga_tv15.sv sys/video_cleaner.sv
$D/obj_dir/tbsim | grep -v '^ce=\|^dbg'
