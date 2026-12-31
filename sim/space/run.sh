#!/bin/bash
# Same results before and after the space savings: run.sh [old commit, default a62fc40]
cd "$(dirname "$0")/../.."; O=${1:-a62fc40}; B=/tmp/space; rm -rf $B/osrc; mkdir -p $B/osrc
git archive $O rtl/soc/sound/opl3 sys/osd.v rtl/common | tar x -C $B/osrc
V="verilator --cc --exe --build -O3 -j 2 -Wno-fatal -Wno-lint -Wno-style --x-initial 0 -CFLAGS -O2"
for w in old new; do D=.; [ $w = old ] && D=$B/osrc; D=$(realpath $D)
  $V --top-module opl3 --Mdir $B/opl_$w $D/rtl/soc/sound/opl3/opl3_pkg.sv $D/rtl/common/synchronizer.sv $D/rtl/common/cdc_vector_handshake_continuous.sv $(ls $D/rtl/soc/sound/opl3/*.sv $D/rtl/soc/sound/opl3/*.v | grep -v _pkg) $PWD/sim/space/tb_opl.cpp > $B/opl_$w.log 2>&1 || { grep %Error $B/opl_$w.log | head -5; exit 1; }
  sed 's/cnt = 0;/cnt;/' $D/sys/osd.v > $B/osd_$w.v      # (Verilator takes no start value here)
  $V --top-module osd --Mdir $B/osd_$w $B/osd_$w.v $PWD/sim/space/tb_osd.cpp > $B/osd_$w.log 2>&1 || { grep %Error $B/osd_$w.log | head -5; exit 1; }
done
cmpr() { local x=$1; shift; "$B/${x}_old/V$T" "$@" > $B/$x.$$.o & "$B/${x}_new/V$T" "$@" > $B/$x.$$.n; wait
  echo "$x $*: $(cmp -s $B/$x.$$.o $B/$x.$$.n && echo same || echo "DIFFERENT, $(diff $B/$x.$$.o $B/$x.$$.n | grep -c '^<')") of $(wc -l < $B/$x.$$.o), $(cut -d' ' -f2- $B/$x.$$.o | sort -u | wc -l) different values$([ $x = osd ] && echo ", menu in $(awk '$3 > 0' $B/$x.$$.o | wc -l)")"; }
T=opl3; for m in 0 1 2 3; do cmpr opl 1 $m ${NS:-8000}; done
T=osd                                              # width, line, lines, all lines: 15 kHz TV, line doubled, 480, 720p, 1080p, small
for g in "2048 2540 224 262" "640 800 400 449" "640 800 480 525" "1280 1650 720 750" "1920 2200 1080 1125" "320 400 200 262"; do cmpr osd 1 $g ${NP:-24} 0; done
cmpr osd 2 1280 1650 720 750 ${NP:-24} 1
