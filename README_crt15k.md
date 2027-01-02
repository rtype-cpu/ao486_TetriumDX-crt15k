# ao486 TetriumDX crt15k: native 15 kHz output for arcade CRTs

This repository is the ao486 TetriumDX core (see `README.md`) with a 15 kHz
TV/arcade output added, instead of squeezing the 31 kHz VGA picture through the scaler.
It is a minor update to the original authors' work, meant as a drop-in for 0MHz DOS
users with a 15 kHz screen. To install it, see [README.md](README.md#install).

## The install script

The script:

- downloads the latest build, checks it, and puts it in `_Computer` as `ao486_tdx15k_<date>.rbf`.
  MiSTer launches the ao486 core whose name sorts last, which is how the 0MHz games find it. The
  regular ao486 core stays where it is.
- updates `boot0.rom` in `games/ao486` (and in the `ao486-<name>` folders a few 0MHz games use) if
  it is an official version up to 2026-11-20. This core can hang with the older ones. With the one of
  2026-11-20 games can freeze when the SD card is slow to save (see [The BIOS](#the-bios)). The
  old file is kept as `boot0.rom.before-crt15k`. A custom BIOS is left alone.
- adds `boot0.rom` and `boot1.rom` if they are missing.
- checks `MiSTer.ini` and tells you if a setting blocks the 15 kHz picture. It doesn't edit the file.

### Update or remove

Run the script again and choose **Check for an update** or **Remove the core**. From a shell, use
`install_ao486_crt15k.sh install` or `install_ao486_crt15k.sh uninstall`. After removal the 0MHz
games go back to the ao486 core you had before.

### Install by hand

Copy the `.rbf` from [releases/crt15k](releases/crt15k) to `_Computer`, and
[boot0.rom](releases/boot0.rom) to `games/ao486`.

## Known limits

- The default 60 Hz output makes games that time themselves by counting frames run about 14% slow.
  If your screen locks to 70 Hz, set **TV frame rate** to **Native**.
- SVGA games, such as Heroes of Might and Magic II, show a plain dark green screen. To play them,
  see [SVGA games](#svga-games).
- The 15 kHz picture has been tested on one arcade monitor so far.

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
| Scaler for SVGA | **Off**, Auto | Auto gives the analog output to the scaler while a game uses an SVGA mode, and takes it back afterwards. Only for setups whose `MiSTer.ini` makes the scaler send 15 kHz for ao486 (see [SVGA games](#svga-games)): otherwise the screen gets 31 kHz or more. The picture drops out briefly at each switch. 640x480 in 16 colours is not SVGA and stays on the 15 kHz output |
| TV frame rate | **60Hz**, Native | 60Hz pads 70 Hz modes to 524 rows (262 lines, 60.05 Hz). Games that count frames run 60/70 speed. Native keeps 70 Hz for monitors that lock to it |
| TV hi-res modes | **Line drop**, Interlace | Only affects 350/400/480-line modes |
| TV H position | 0 ... -3us | Picture left edge |
| TV V position | 0, +4 ... -12 | Picture vertical position |
| TV text font | **8x8 (sharp)**, Squeezed, VGA 9x16 | For 16-row text (DOS prompt, BIOS, setup screens, text-mode games). 8x8 draws it with the BIOS's 8x8 font, each font row on two scanlines: complete and sharp at 15 kHz, but custom fonts loaded by a program are not shown. Squeezed uses the loaded 9x16 font and merges each pair of font rows into one scanline, so custom fonts stay and no strokes are lost (letters look a little bold). VGA 9x16 is the plain font, cut by Line drop or shown whole with Interlace |
| TV picture | **Normal**, Fill | Fill stretches 200-line modes to 240 lines (every 5th line twice) to fill the screen height like the scaler does |

In TV mode the HDMI output shows the 15 kHz picture through the scaler.

## The BIOS

`releases/boot0.rom` is the official BIOS of 2026-11-20 with one change: it waits about 34 seconds for a disk's
data instead of half a second. The official one counts turns of a loop, so the wait gets shorter on a faster CPU: 1.6 s
with ao486, 0.5 s with TetriumDX. When a card took longer to write, DOS reported `General failure writing drive C` and
the game stood still. The source is `disk_wait` in `sw/sysbios/rombios.c`; built with bcc 0.16.17 and the build date
set to 11/16/26 it gives this exact file. The regular ao486 core uses the same `boot0.rom`, and the longer wait applies
there too.

If an update of MiSTer's own files puts the official BIOS back, run the install script again.

## Drawing unit

The CPU contains a small programmable drawing unit (`rtl/tetrium/rtl/tetrium_pu.sv`). It recognises the drawing loops of
some games (Duke Nukem 3D, Blood, DOOM.EXE, Dark Forces, Quake's depth values) in the unmodified programs and runs them
itself. There is nothing to switch on. It takes the place of the older unit at I/O port D0D0h, which only worked with
patched games (`CPU_ONLY` in `ao486.qsf` leaves that one out).

## MiSTer.ini

```ini
[ao486]
vga_scaler=0       ; the analog port must carry the core's own raster
direct_video=0
composite_sync=1   ; if your monitor wants sync on one line (most arcade/SCART setups)
```

Add this at the end of the file if the picture doesn't sync.

### SVGA games

SVGA modes can't be turned into 15 kHz, so those games show the dark green screen. The
scaler can show them instead, squeezed to 240 lines:

1. Give the scaler a 15 kHz mode for this core in `MiSTer.ini`. This one works on the
   arcade monitor the core was tested on:

   ```ini
   [ao486]
   video_mode=640,30,60,70,240,4,4,14,12587
   ```

2. Start the game, open the OSD (Win+F12), and under Audio & Video set **Analog output**
   to **VGA (scaler)** and **Aspect ratio** to **Full Screen**.
3. Don't save the settings, so other games keep the sharper TV 15kHz output.

Or let the core switch by itself: after step 1, leave **Analog output** on **TV 15kHz**, set **Scaler for SVGA**
to **Auto** and save the settings. Don't do this without step 1: the scaler would send 31 kHz or more.

With this mode set, HDMI also shows 240 lines while ao486 runs.

## 0MHz DOS collection

The core keeps the name `AO486`, the same disk slots (VHD slot 2, CHD slot 4)
and every existing setting bit, so 0MHz MGLs and its `AO486.CFG` work as is.
New options live in status bits 64-76, where zero means 15 kHz on and no automatic switch.

MiSTer loads the `_Computer/ao486*` file whose name sorts last, so install the
build as `_Computer/ao486_tdx15k_YYYYMMDD.rbf`: it sorts after the official
dated releases and every 0MHz game launches it. Delete it to go back.
`install_ao486_crt15k.sh` does this for users.

To release a new build, add its `.rbf` to `releases/crt15k`, remove the old one, and
update `releases/crt15k/SHA256SUMS`. The install script reads the build's name and
checksum from that file on `main`, so the script itself doesn't need to change.

## Building

Quartus 17.0 (`theypsilon/quartus-lite-c5:17.0.2` in Docker):
`quartus_sh --flow compile ao486`.

`ao486.qsf` holds the settings of the 2027-01-01 build
(`releases/crt15k/ao486_tdx15k_20270101.rbf`, md5 `d9ba30c0d84ef11a0f3fbc6a26d67849`, built on 2026-12-31 from
commit 91fb9b6): seed 11, which passes all timing (worst setup slack +0.153 ns on the 75 MHz CPU clock,
+0.141 ns on HDMI), and the HDMI pixel clock PLL counter pinned to X0_Y5, which custom `video_mode`
clocks need. It uses 38,583 ALMs (92%) and 532 RAM blocks (96%). Only 2 of 12 seeds (11 and 12) passed
everything, most of the others missed only HDMI, so expect to sweep seeds again after any change to the
design. The seed 6 mentioned in `README.md` is for the original TetriumDX release, without the 15 kHz output.

## Simulation

`sh sim/crt15k/run.sh` (Verilator 5) programs mode 13h and a 400-line mode into
the VGA model and measures the 15 kHz output: line rate, lines per frame,
picture lines and frame rate in each mode (including Fill).
`sh sim/crt15k/run.sh text` sets up 80x25 text and prints ASCII dumps of the
15 kHz output with each text font option.
