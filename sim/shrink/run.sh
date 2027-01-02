#!/bin/bash
# The parts rewritten to save space, old against new: run.sh [-o old commit] [part ...]
cd "$(dirname "$0")/../.."; O=22bc71c; [ "$1" = -o ] && { O=$2; shift 2; }; B=/tmp/shrink; mkdir -p $B
V="verilator --binary -O3 -CFLAGS -O2 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN --x-initial 0 -j 2 --top-module tb"
old() { git show $O:$1 | sed -E "s/\b($2)\b/\1_old/g"; }          # a source of the old commit, its modules renamed
noinit() { sed -E '/^\t+reg /s/ = [01]([,;])/\1/g'; }               # (Verilator takes no start value for a block's own registers)
go() { local n=$1; shift; rm -rf $B/$n.d; $V --Mdir $B/$n.d "$@" > $B/$n.log 2>&1 || { grep -m8 %Error $B/$n.log; return 1; }; $B/$n.d/Vtb; }
dma() {
  old rtl/soc/dma.v "dma|i8237|i8237_chan" > $B/dma_old.v
  { echo '`define ROUNDS '${ROUNDS:-400}; for w in new old; do echo "\`define DUT dma$([ $w = old ] && echo _old)"; sed -n '/^module dev/,/^endmodule/p' sim/shrink/tb_dma.sv | sed "s/^module dev/module dev_$w/; s/#() u/u/"; done
    sed -n '/^module tb/,$p' sim/shrink/tb_dma.sv; } > $B/tb_dma.sv
  go dma $B/tb_dma.sv $B/dma_old.v rtl/soc/dma.v rtl/tetrium/rtl/tetrium_prims.sv; }
saa() {
  old rtl/soc/sound/saa1099.sv "saa1099|saa1099_triplet|saa1099_tone|saa1099_noise|saa1099_amp|saa1099_mul_env|saa1099_output_mixer" | tr -d '\r' | sed -E "s,^wire( .*(phases|env|levels)\[[0-9].*=),logic\1," > $B/saa_old.sv
  local f; for f in 1 0; do { echo "\`define ROUNDS ${ROUNDS:-100}"; echo '`define LEN 60000'; cat sim/shrink/tb_saa.sv; } > $B/tb_saa$f.sv; go saa$f -GNF3=$f $B/tb_saa$f.sv $B/saa_old.sv rtl/soc/sound/saa1099_x2.sv rtl/tetrium/rtl/tetrium_prims.sv & done; wait; }
rate() { go rate sim/shrink/tb_rate.sv rtl/common/rate_ce.v; }
audio() {
  { old sys/audio_out.sv "audio_out|aud_mix_top"; old sys/iir_filter.v "IIR_filter|iir_filter_tap|DC_blocker"; } | sed -E 's/\b(IIR_filter|DC_blocker)( #| dcb|$)/\1_old\2/' | noinit | sed -E 's,(flt_ce|mclk_ce) = ([01]);,\1 <= \2;,' > $B/audio_old.sv; cat sys/audio_out.sv | noinit > $B/audio_new.sv
  { echo '`define WARM 9000000'; cat sim/shrink/tb_audio.sv; } > $B/tb_audio.sv
  local r; for r in 0 1; do go audio$r -GSR=$r $B/tb_audio.sv $B/audio_old.sv $B/audio_new.sv sys/iir_filter.v sys/i2s.v sys/spdif.v sys/sigma_delta_dac.v & done; wait; }
joy() { old rtl/soc/joystick.v joystick > $B/joy_old.v; go joy sim/shrink/tb_joy.sv $B/joy_old.v rtl/soc/joystick.v rtl/common/rate_ce.v; }
misc() { old sys/alsa.sv alsa | noinit > $B/alsa_old.sv; noinit < sys/alsa.sv > $B/alsa_new.sv; local c='/^module video_calc/,/^endmodule/p'
  { old sys/hps_io.sv video_calc | sed -n "$c"; sed -n "$c" sys/hps_io.sv; } | noinit > $B/calc.sv
  go misc --timescale 1ns/1ps $B/alsa_old.sv $B/alsa_new.sv $B/calc.sv sim/shrink/tb_misc.sv; }
rtc() { old rtl/soc/rtc.v rtc | noinit | sed -E 's,(ce_8[0-9]+hz) = ([01]);,\1 <= \2;,' > $B/rtc_old.v; { echo "\`define ROUNDS ${ROUNDS:-1500}"; cat sim/shrink/tb_rtc.sv; } > $B/tb_rtc.sv
  go rtc $B/tb_rtc.sv $B/rtc_old.v rtl/soc/rtc.v rtl/common/rate_ce.v rtl/common/simple_ram.v; }
mix() { local c='/^module (mix_dc_block|acompr)/,/^endmodule/p'; { old ao486.sv "mix_dc_block|acompr" | tr -d '\r' | sed -nE "${c//|acompr/_old|acompr_old}"; tr -d '\r' < ao486.sv | sed -nE "$c"; old sys/video_freak.sv "video_freak|video_scale_int"; cat sys/video_freak.sv; } | sed "s,hinteger = mul,hinteger <= mul," > $B/mix.sv
  go mix --timescale 1ns/1ps sim/shrink/tb_mix.sv $B/mix.sv sys/math.sv; }
for p in ${@:-dma saa rate audio joy misc rtc mix}; do $p; done
