# Quake build (experimental)
`ao486_quake.qsf`: the TetriumDX core with the Quake units (`rtl/soc/quake`) in place of the Doom / Duke drawing unit. Only a
patched Quake uses them. To make room, this build has no Ultrasound, Game Blaster, second IDE channel, COM2, MPU-401, MT32-pi and CD
audio. The HDMI scaler, OPL3 and the Sound Blaster stay. The ordinary build (`ao486.qsf`) is not changed: everything is behind
`QUAKE_DRAW`.

Build: copy `ao486_quake.qsf` over `ao486.qsf` in a separate folder, then `quartus_sh --flow compile ao486`.

- `quake_draw.sv`, `quake_geo.sv`, `quake_scan.sv`: the same as in the version for the Pentium-PC core.
- `quake_port.sv`: their memory port here. No L2 cache: they share the DDR3 port with the CPU. L1 is write-through, so reads need no
  snoop; a written line is dropped from L1 only if the CPU has read it since the last time.
- `geo/`: the geometry unit's program (part of the patched game) and its assembler.

Simulated (Verilator, whole core, no DOS, no sound): the pictures equal the Pentium core's dot for dot in three scenes of demo1, and they
are the same at 180 and 333 ns memory delay.
