# Step engine: whole walls from one command

`rtl/soc/draw_step.sv` sits between the drawing unit's command queue and the unit. A game loads a
short program into it once, then sends the numbers of one wall and a start command; the engine
steps the columns, reads and writes the game's tables in DDR3 and gives the unit its draw
commands, while the CPU goes on. The same hardware serves Doom and Build games: only the program
differs.

- `asm.py`: assembler (reorders instructions to hide waits). The instruction set is in the header
  of `draw_step.sv`.
- `doomwall.py` makes `hwstep.h`: FastDoom's `R_RenderSegLoop` (one-sided, two-sided, without
  textures), a copy for the sprites' clipping tables, `R_DrawPlanes` for one floor or ceiling and
  `R_DrawSky` for one sky, and a list of single columns (sprites) that waits in memory instead of the
  unit's queue.
- `dukewall.py` makes `hwdstep.h`: Build's `wallscan` / `maskwallscan`.
- `../run.sh` tests all of it against C models: every pixel, and for Doom every byte of memory.

## Using it
All are 32-bit writes to CD000h + 4 * n, as for the unit (see `doom_draw.sv`):

1. After switching the unit on: 28 = 0, then every program word to 27. Constants that never change.
2. Per wall: the `HWR_` / `HWK_` (Build: `HWDR_` / `HWDK_`) registers that changed. They keep
   their values, except the loop variables R, which the program steps.
3. 26 = the program's start (`HWP_SOLID`, ...). Commands stay in order.

Port D0D1h bit 0 is clear once every program is done and its results are in memory (also for the
CPU's caches); drawing may still go on. Port D0D0h bit 0 waits for the drawing too.

- Tables the engine reads must not change until it is done (D0D1h), and the CPU must not read
  what it writes before that.
- A core without the engine ignores all this: check by running a small copy (see FastDoom's
  `HW_WallInit`).
- The program store holds 512 instructions. Doom's programs take 427, Build's 51.
- To wait for the walls while floors are still being drawn, run `HWP_MARK` after the walls: it makes
  all results so far known to the CPU's caches and then writes a number to memory, which the CPU can
  poll (see FastDoom's `HW_Fence`).

## Floors and skies
Once per picture: `VA` = viewangle, `VX` = viewx, `VY` = viewyneg, `BXS` / `BYS` = basexscale / baseyscale << 10,
`START` = spanstart, `YSLOPE`. `TDIST` = a table of 16 bytes per screen column (distscale, cosine and
sine of that column's angle, one unused), `TCOS` = `TDIST` + 4, `TSIN` = `TDIST` + 8: the game fills it when the view
turns, so a strip needs one memory read instead of four. Per plane: see FastDoom's `R_DrawPlanesHW`.

## Build walls (`dukewall.py`)
Per wall, before the start: unit register 16 (V size and page; U size 0) and 18 = 0, and
`UM DM UWAL DWAL SWAL LWAL` = table addresses of x = 0 (umost or startumost, ...), `X` = x1, `X2` = 2 * x1,
`STOP` = x2 + 1, `WY` = 0 or windowy1, `XPAN`, `SHADE` = globalshade, `VIS` = globvis << 8,
`MAXSHADE` = numpalookups - 1, `TSIZX`, `TSIZY` in texels (any width), `YSCALE`, `ZD` = globalzd,
`HORIZ` = globalhoriz - 1, `SRC` = waloff, `ROW0` = the frame's offset in the page,
`GO` = 4000h, + 8000h if colour 255 is transparent. `C320` = 320, `C512` = 512, `ZERO` = 0 once.
