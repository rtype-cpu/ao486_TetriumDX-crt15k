# ao486 TetriumDX crt15k: native 15 kHz output for arcade CRTs

This repository is the ao486 TetriumDX core (see `README.md`) with a 15 kHz
TV/arcade output added, instead of squeezing the 31 kHz VGA picture through the scaler.

## How it works

A VGA card draws 200-line modes (mode 13h, CGA/EGA modes) with every line twice,
at 31.5 kHz. The new stage (`rtl/soc/vga_tv15.sv`, from
[janisc/z486_MiSTer](https://github.com/janisc/z486_MiSTer), BSD) keeps one line
in two and plays it over two line times, so the analog port gets 15.73 kHz:

- 320x200 / 320x240 games: true 240p, nothing lost.
- Text mode (80x25, 9x16 font): drawn with an 8x8 font in TV mode, like CGA text,
  so it is complete and sharp at 240p.
- 640x350/400/480 graphics modes: every other row (Line drop) or two
  interlaced fields (Interlace).
- SVGA hi-colour framebuffer modes, and anything else that can't become 15 kHz:
  a steady dark-green 15.73 kHz / 60 Hz screen, so the monitor never gets an
  out-of-range signal.

The emulated VGA chip itself is unchanged, apart from the optional 60 Hz padding.

## Menu (Audio & Video)

| Option | Values | Notes |
| --- | --- | --- |
| Analog output | **TV 15kHz**, VGA (scaler) | TV 15kHz is the default (status bit 64 = 0) |
| TV frame rate | **60Hz**, Native | 60Hz pads 70 Hz modes to 524 rows (262 lines, 60.05 Hz). Games that count frames run 60/70 speed. Native keeps 70 Hz for monitors that lock to it |
| TV hi-res modes | **Line drop**, Interlace | Only affects 350/400/480-line modes |
| TV H position | 0 ... -3us | Picture left edge |
| TV V position | 0, +4 ... -12 | Picture vertical position |
| TV text font | **8x8 (sharp)**, Squeezed, VGA 9x16 | For 16-row text (DOS prompt, BIOS, setup screens, text-mode games). 8x8 draws it with the BIOS's 8x8 font, each font row on two scanlines: complete and sharp at 15 kHz, but custom fonts loaded by a program are not shown. Squeezed uses the loaded 9x16 font and merges each pair of font rows into one scanline, so custom fonts stay and no strokes are lost (letters look a little bold). VGA 9x16 is the plain font, cut by Line drop or shown whole with Interlace |
| TV picture | **Normal**, Fill | Fill stretches 200-line modes to 240 lines (every 5th line twice) to fill the screen height like the scaler does |

In TV mode the HDMI output shows the 15 kHz picture through the scaler.

## MiSTer.ini

```ini
[ao486]
vga_scaler=0       ; the analog port must carry the core's own raster
direct_video=0
composite_sync=1   ; if your monitor wants sync on one line (most arcade/SCART setups)
```

## 0MHz DOS collection

The core keeps the name `AO486`, the same disk slots (VHD slot 2, CHD slot 4)
and every existing setting bit, so 0MHz MGLs and its `AO486.CFG` work as is.
New options live in status bits 64-75, where zero means 15 kHz on.

MiSTer loads the `_Computer/ao486*` file whose name sorts last, so install the
build as `_Computer/ao486_tdx15k_YYYYMMDD.rbf`: it sorts after the official
dated releases and every 0MHz game launches it. Delete it to go back.

## Building

Quartus 17.0 (`theypsilon/quartus-lite-c5:17.0.2` in Docker):
`quartus_sh --flow compile ao486`.

`ao486.qsf` holds the settings of the 2026-12-19 build
(`ao486_tdx15k_20261219.rbf`, md5 `c0e8f5af7d3599f57189e104f9ca22e4`): seed 11,
which passes all timing (CPU at 75 MHz and HDMI included), and the HDMI pixel
clock PLL counter pinned to X0_Y5, which custom `video_mode` clocks need. The
chip is about 94% full and only about 1 seed in 12 passes, so expect to sweep
seeds again after any change to the design. The seed 1 mentioned in `README.md`
is for the original TetriumDX release, without the 15 kHz output.

## Simulation

`sh sim/crt15k/run.sh` (Verilator 5) programs mode 13h and a 400-line mode into
the VGA model and measures the 15 kHz output: line rate, lines per frame,
picture lines and frame rate in each mode (including Fill).
`sh sim/crt15k/run.sh text` sets up 80x25 text and prints ASCII dumps of the
15 kHz output with each text font option.
