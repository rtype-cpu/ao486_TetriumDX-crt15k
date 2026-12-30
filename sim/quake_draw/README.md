# Quake drawing unit (experimental)

`rtl/soc/quake_draw.sv` draws Quake's walls and floors and their depth values into the main memory while the CPU
goes on. The register and command list format is at the top of that file. It is off until a patched Quake switches it on.

- `run.sh`: unit test on made-up surfaces, every pixel and depth value compared with D_DrawSpans16 / D_DrawZSpans.
- `quake/`: the patch for id's WinQuake source (`quake-hwdraw.patch`, `hwdraw.c`, `hwdraw.h`). It was run without DOS
  and without paging only. A DOS build still has to put the command list, picture, depth buffer and surface cache in
  one physically contiguous block (`hw_physofs`).

Simulated, never built with Quartus. Free for later steps: command codes 2 and up (monster spans and triangles, lighting).
