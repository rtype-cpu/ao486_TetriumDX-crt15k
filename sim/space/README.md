# Same behaviour after the space savings

`run.sh [old commit]` builds the OPL3 and the menu (OSD) from the old commit and from the working tree, feeds both the same random
register writes, commands and pictures (15 kHz TV up to 1080p) and compares every sample and every dot.

Not compared: a menu command from the ARM in the last few dots before a picture (it counts some dots later now), the OPL3 across a
reset (held notes end now), and 4-operator voices of the second bank with bits 2 and 5 of register 104h unlike (the old chip mixed
them up). The keyboard and mouse port has its own test, `sim/ps2/run.sh`.
