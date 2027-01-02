#!/bin/bash
# The parts rewritten to save space, old against new: run.sh [-o old commit] [part ...]
cd "$(dirname "$0")/../.."; O=22bc71c; [ "$1" = -o ] && { O=$2; shift 2; }; B=/tmp/shrink; mkdir -p $B
V="verilator --binary -O3 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN --x-initial 0 -j 2 --top-module tb"
old() { git show $O:$1 | sed -E "s/\b($2)\b/\1_old/g"; }          # a source of the old commit, its modules renamed
go() { local n=$1; shift; rm -rf $B/$n.d; $V --Mdir $B/$n.d "$@" > $B/$n.log 2>&1 || { grep -m8 %Error $B/$n.log; return 1; }; $B/$n.d/Vtb; }
dma() {
  old rtl/soc/dma.v "dma|i8237|i8237_chan" > $B/dma_old.v
  { echo '`define ROUNDS '${ROUNDS:-400}; for w in new old; do echo "\`define DUT dma$([ $w = old ] && echo _old)"; sed -n '/^module dev/,/^endmodule/p' sim/shrink/tb_dma.sv | sed "s/^module dev/module dev_$w/; s/#() u/u/"; done
    sed -n '/^module tb/,$p' sim/shrink/tb_dma.sv; } > $B/tb_dma.sv
  go dma $B/tb_dma.sv $B/dma_old.v rtl/soc/dma.v rtl/tetrium/rtl/tetrium_prims.sv; }
for p in ${@:-dma}; do $p; done
