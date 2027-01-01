# ao486 crt15k

A small fork of the ao486 TetriumDX core for 15 kHz CRT users who want a drop-in core for
[0MHz DOS](https://github.com/0mhz-net/0mhz-collection). It adds native 15 kHz video on the MiSTer's
VGA port. The 0MHz games work as they are.

**All credit goes to the authors of the original cores:**

- [ao486](https://github.com/alfikpl/ao486): Aleksander Osman
- [ao486 for MiSTer](https://github.com/MiSTer-devel/ao486_MiSTer): Sorgelig (Alexey Melnikov) and contributors
- [ao486 TetriumDX](https://github.com/ZbuntowanyKamulec/ao486_TetriumDX_MiSTer): ZbuntowanyKamulec
- [z486 for MiSTer](https://github.com/janisc/z486_MiSTer), the source of the 15 kHz output: janisc
- [P2i Lab's z486 for MiSTer](https://github.com/P2i-Lab/z486_MiSTer), the source of the smaller menu, keyboard and
  FM sound circuits, based on [z486](https://github.com/nand2mario/z486): P2i Lab and nand2mario
- [opl3_fpga](https://github.com/gtaylormb/opl3_fpga), the FM sound: Greg Taylor

Thanks also to the [0MHz DOS](https://github.com/0mhz-net/0mhz-collection) team and contributors, who
made the ready-to-play DOS collection this core is meant for. This fork is not affiliated with 0MHz.

## Install

Only install this if your screen accepts 15 kHz. A normal VGA monitor can't show the picture.

1. Copy [install_ao486_crt15k.sh](install_ao486_crt15k.sh) to the `Scripts` folder on the SD card.
   Or, from a shell on the MiSTer:

   ```sh
   curl --cacert /etc/ssl/certs/cacert.pem -fL -o /media/fat/Scripts/install_ao486_crt15k.sh \
     https://raw.githubusercontent.com/rtype-cpu/ao486_TetriumDX-crt15k/main/install_ao486_crt15k.sh
   ```

2. Run **install_ao486_crt15k** from **Scripts** in the MiSTer menu, then start any 0MHz game.

Run the script again to update or remove the core.

## New in the 2027-01-01 build

- **Faster**, see the table below. The CPU recognises the drawing loops of Doom, FastDoom, Heretic and Hexen and runs
  them faster. The games are not changed.
- **No more freeze on quitting.** Some games, Doom among them, could hang now and then when you quit to DOS.
- **No more freeze on saving to a slow SD card.** This fix is in `boot0.rom`, which the install script updates for you.
- **HDMI picture in TV mode.** 320x200 games could look scrambled over HDMI while the VGA port was in TV 15kHz mode.
- It has the newer TetriumDX CPU (2026-12-20), with its author's fixes.

Frames per second on the same MiSTer, with unmodified games and the same `boot0.rom`:

| Game | 2026-12-19 build | 2027-01-01 build | Gain |
|---|---|---|---|
| FastDoom, `FDOOM13H.EXE` (the one 0MHz starts), demo3 | 59.3 | 120.3 | +103% |
| FastDoom, `FDOOM.EXE`, demo3 | 65.9 | 106.5 | +62% |
| Original Doom, `DOOM.EXE`, demo3, screen size 10, no sound | 50.4 | 65.9 | +31% |
| Heretic, demo1 | 41.1 | 63.9 | +56% |
| Hexen, demo1 | 26.8 | 37.1 | +38% |

Everything the last build had is still there, and your settings stay as they are.

If you already have an older build, download the install script again (step 1) before you run it. The older script
updates the core but not `boot0.rom`.

## DOS text is readable

The DOS prompt, setup screens and text-mode games are now sharp and easy to read at 15 kHz. The core
draws standard 80x25 text with a font made for this resolution, so no lines are missing from the
letters. If a program uses its own special characters and they look wrong, open the OSD (**Win+F12**)
and change **Audio & Video > TV text font** to **Squeezed**.

## Some games need an OSD setting

SVGA games, such as Heroes of Might and Magic II, show only a plain dark green or grey screen at
first. To play them:

1. Once only, add this to the end of `MiSTer.ini`, so the MiSTer's scaler also outputs 15 kHz:

   ```ini
   [ao486]
   video_mode=640,30,60,70,240,4,4,14,12587
   ```

2. Start the game and open the OSD (**Win+F12**).
3. Under **Audio & Video**, set **Analog output** to **VGA (scaler)** and **Aspect ratio** to
   **Full Screen**.
4. Don't save the settings. Other games then go back to the sharper **TV 15kHz** output.

The picture is softer than in other games, because 480 lines are squeezed into 240.

## More information

For the other picture options, known limits and what the script changes, see
[README_crt15k.md](README_crt15k.md). Please report problems with this
fork here, not to the original authors.

---

# Original README

*Everything below is the original ao486 TetriumDX README, unchanged.*

# ao486 TetriumDX for MiSTer

ao486 with its CPU replaced by [Tetrium](https://github.com/ZbuntowanyKamulec/Tetrium): about
2-3x as fast as regular ao486 in most programs, with an x87 FPU, like a 486DX. Everything else
(BIOS, VGA, sound, disks, OSD) is ao486's, and the ao486 README below still applies.

## Installation

- Copy `ao486_TetriumDX_<date>.rbf` from `releases/stable` (or the overclocked
  `ao486_TetriumDX_OC_<date>.rbf` from `releases/oc`) to `_Computer` on the SD card.
- Copy [boot0.rom](releases/boot0.rom) to `games/ao486`. The BIOS must be from 2026-11-20 or
  newer: with an older one, programs that use the BIOS wait function hang (e.g. Windows 98 boot).

The core uses ao486's folder and settings file, but keeps its own CPU Clock setting, so
regular ao486's settings are not affected.

The older `ao486_TetriumSX_*` builds in the same folders have no FPU.

## Settings

- CPU Clock (main menu): 75, 37, 19 or 9.4 MHz

For games that need a slower PC than 9.4 MHz, or L1 cache off, use regular ao486.

## Overclocked build

`releases/oc` has builds that run the CPU at 90 MHz instead of 75 MHz (CPU Clock: 90, 45, 22 or
11 MHz; the older TetriumSX OC builds: 82 MHz). They do not meet Quartus timing, so
they may be unstable on some boards. Try the stable build before reporting a problem.

## Performance

Regular ao486, the stable build (CPU 75 MHz) and the overclocked build (CPU 90 MHz) on the same
MiSTer. Perf gain: stable build vs ao486, the OC build in brackets.

| Program | ao486 (90 MHz) | TetriumDX (75 MHz) | TetriumDX OC (90 MHz) | Perf gain (OC) |
|---|---|---|---|---|
| 3DBench 1.0c | 43.6 FPS | 110.7 FPS | 132.6 FPS | 2.5× (3.0×) |
| PC Player Benchmark, 320×200 | 10.7 FPS | 22.6 FPS | 26.9 FPS | 2.1× (2.5×) |
| Doom 1.9, `-timedemo demo3`, max settings | 20.92 FPS | 50.57 FPS | 60.14 FPS | 2.4× (2.9×) |
| Duke Nukem 3D, 320×200, high | 16 FPS | 36 FPS | 45 FPS | 2.3× (2.8×) |
| Quake 1.06, timedemo, 320×200 | - | 16.5 FPS | 19.7 FPS | – |
| System Information (Norton Utilities), CPU speed index | 69.0 | 324.0 | 388.8 | 4.7× (5.6×) |
| CPU-Z 1.04 Vintage Edition, Windows 98 SE: integer (Pentium 75: 98.0) | 35.4 | 110.3 | 133.7 | 3.1× (3.8×) |
| CPU-Z 1.04 Vintage Edition, Windows 98 SE: FPU (Pentium 75: 425.0) | - | 325.1 | 391.3 | – |

## Reporting bugs

Open an issue here only if the problem happens on the stable build and regular ao486
handles the same program correctly (same BIOS, disk image and settings). If regular ao486 fails
too, it's an ao486 issue: report it to [ao486_MiSTer](https://github.com/MiSTer-devel/ao486_MiSTer/issues).

## Source

- `rtl/tetrium`: the CPU, a subtree of the [Tetrium](https://github.com/ZbuntowanyKamulec/Tetrium)
  repository. CPU fixes are made there and pulled in with
  `git subtree pull --prefix=rtl/tetrium https://github.com/ZbuntowanyKamulec/Tetrium main --squash`
- `rtl/tetrium_ao486.sv`: connects the CPU to the ao486 system, with the PC/AT board's x87
  error logic (`FERR#` raises IRQ 13; `OUT F0h` clears it and, while `FERR#` is active, sets
  `IGNNE#`). `HAS_FPU=1` in `files.qip` builds TetriumDX (0: TetriumSX, no FPU).
- `rtl/cache/ram_direct.v` replaces ao486's L2 cache: the CPU's 64-bit memory port goes
  straight to DDR3 (a critical-word-first line fill that wraps around its line is two DDR3
  reads).
- `sim/tetrium`: Verilator simulation of the whole system.
- The CPU runs on its own clock, twice the system clock (`clk_cpu`, PLL output 3, edges aligned
  with `clk_sys`, PLL output 0): 75 / 37.5 MHz.
- The PLL's clocks are fixed (no reconfiguration): CPU Clock divides the CPU clock with a clock
  enable, and `rtl/common/clk_switch.v` switches COM1 between 1.844 MHz (up to 115200 baud) and
  50 MHz (Turbo 115200).
- The OC build differs only in those two PLL outputs (`rtl/pll/pll_0002.v`: c0 hi/lo 10/10,
  45 MHz; c3 hi/lo 5/5, 90 MHz) and the system clock rate (`cur_rate`, 45000000) and CPU Clock
  names in `ao486.sv`. Release builds: seed 6 (`ao486.qsf`) for the stable build, seed 1 for the
  OC build.

Build with Quartus 17.0, see "Building core" below.

## FPGA resources

Stable release build (DE10-Nano, Cyclone V 5CSEBA6, Quartus 17.0, seed 6). All clocks meet
timing: worst setup slack +0.061 ns (HDMI), +0.803 ns on the 75 MHz CPU clock.

| | Whole core | TetriumDX CPU | of which the FPU |
|---|---|---|---|
| Logic (ALMs) | 34,556 / 41,910 (82%) | 17,177 | 3,432 |
| Registers | 36,905 | 12,983 | 1,849 |
| RAM blocks (M10K) | 519 / 553 (94%) | 131 | 16 |
| DSP blocks | 50 / 112 (45%) | 12 | 9 |

The CPU column includes its caches, TLBs, microcode ROMs, the FPU and the bus bridge;
`ram_direct` (177 ALMs, no RAM blocks) is part of the system. The OC build (seed 1) uses
35,814 ALMs.

## Credits and license

ao486 by Aleksander Osman, MiSTer port by Sorgelig and contributors. Tetrium by
ZbuntowanyKamulec, written largely with Claude (Anthropic) and verified by lockstep testing
against 86Box and on hardware. The core is distributed under GPL-3.0-or-later; see `LICENSE`.

Space savings in this fork come from [P2i Lab's z486 for MiSTer](https://github.com/P2i-Lab/z486_MiSTer), a core based on
nand2mario's [z486](https://github.com/nand2mario/z486): the menu drawn with one adder (`sys/osd.v`), the keyboard and mouse
queues in MLABs (`sys/hps_io.sv`), and the OPL3's registers in memory blocks (`rtl/soc/sound/opl3`; its one memory for all banks
is nand2mario's). Two OPL3 corrections that came with them are by Greg Taylor
([opl3_fpga](https://github.com/gtaylormb/opl3_fpga)).

---

# ao486 port for MiSTer by Sorgelig.

MiSTer port of the ao486 core originally written by Aleksander Osman, which has been greatly reworked with many new features and performance added.

Original Core [repository](https://github.com/alfikpl/ao486)

## Features:
* TetriumDX CPU at 75 MHz (90 MHz in the OC build) with an x87 FPU, about 2-3x the speed of ao486's CPU.
* 256MB RAM
* SVGA with up to 1280x1024@256, 1024x768@64K, 640x480@16M resolutions
* Sound Blaster 16 (DSP v4.05) and Sound Blaster Pro (DSP v3.02) with OPL3 and C/MS
* High speed UART (3Mbps) internet connection
* MIDI port (dumb and fake-smart modes)
* External MIDI device support (MT32-pi and generic MIDI)
* 4 HDDs with up to 137GB each
* 2 CD-ROMs
* Shared folder support

## How to install

* Copy the .rbf to the _Computer folder on your SD card (see Installation at the top).
* Create games/ao486/ directory on SD card and copy [boot0.rom](releases/boot0.rom), [boot1.rom](releases/boot1.rom) there.
* For CD images, the typical location is games/ao486/cd/ and you can either have the game folders, or CHD, IMG, ISO, BIN/CUE files in the root for mounting.  The imgset command can be used in DOS to mount/unmount images placed here by passing the exact path.
* For floppy: copy desired floppy raw image with extension **img** to games/ao486/floppy/ directory.  The imgset command can be used in DOS to mount/unmount images placed here by passing the exact path.
* For HDD: create an empty file of desired size with extension **vhd** in ao486 directory (or prepare .vhd file separately with any tool supporting .vhd or hard disk .img files and copy to games/ao486/ folder)
* Boot ao486 and in OSD choose desired floppy, hdd, cd, and boot order.  A valid DOS or supported OS boot is required for the core to boot an OS.  Typical use cases: DOS Install disks on floppy with a clean VHD mounted for HDD. Pre-configured VHDs with OS and programs, Boot CDs, etc.
* Save settings and press "Reset and apply HDD"
* Optional shared folder can be used in conjuction with [MisterFS.exe](https://github.com/MiSTer-devel/ao486_MiSTer/blob/master/releases/drv/misterfs.exe) running as a TSR in your DOS image to exchange files between games/ao486/shared from inside DOS.

HDD image is a raw image with MBR. It can be opened in Windows/Linux by many applications,
so it's possible to prepare a HDD in windows/linux (in most cases you need to work with .img files, then just rename it to .vhd extension)

### Core Speed and Options and Drivers
The default CPU clock is 75MHz (OC build: 90MHz).  Some games, especially older games, are sensitive to speed so you can change the CPU clock to fit the game.
Optionally you can use the sysctl.exe program to automatically change these settings before launching your game.  This is especially useful for batch scripts where you want to change those options and then set it back after the game exits.

Core options:
* CPU Clock (main menu): 75MHz, 37MHz, 19MHz, 9.4MHz (75MHz); OC build: 90MHz, 45MHz, 22MHz, 11MHz (90MHz)
* RAM Size (Hardware): 256MB, 16MB (256MB)

Optional programs and drivers:  https://github.com/MiSTer-devel/ao486_MiSTer/tree/master/releases/drv
* MISTERFB.DRV/INF: Windows Video Driver
* imgset.exe: Used for mounting fdd, cd, and ide drives. Run 'imgset' for options.
* misterfs.exe:  You will need to copy this file to a VHD and run it using, "misterfs LETTER" where letter is the drive letter you want to mount the shared folder to.  Create a /games/ao486/shared folder and copy files named to the 8.3 filename standard (SFN - short filename). This allows for file copy from the shared folder and accessable from within dos on a mounted drive.  The tool is basic so it should be mainly used for file copy and not for running programs.
* modem9x.inf: Used for Windows modem setup.
* mpuctl.exe: tool for sending commands to the optional mt32-pi baremetal synth.  See reference below.
* sbctl.exe: set Sound Blaster configs.  Supported: I5,I7,I10,H5,H1,T4,T6
* sysctl.exe: Used for setting core options and cache referenced above from command line. Usage: SYSCTL SYS/MENU 90Mhz/56Mhz/30Mhz/15Mhz L1+/L1- L2+/L2-  (with TetriumDX: 90/56/30/15 select a CPU clock of 75/37/19/9.4 MHz, OC build 90/45/22/11 MHz; L1 and L2 have no effect)

### Gravis UltraSound
Default config: baseport=240, IRQ1=7, IRQ2=7, DMA1=7, DMA2=7. (SET ULTRASND=240,7,7,7,7)
If you changed(sbctl.exe tool) SB IRQ to 7, GUS IRQ1&2 changed to 5.
Supported GUS 1MB DRAM(required SDRAM module). Any CPU clock setting.

### Sound Blaster
Default config: A220 I5 D1 H5 T6
Supported alternative configs with IRQ 7 or 10 and/or no-HDMA (16bit DMA through 8bit DMA).
Standard SB16 config (diagnose) can be used to set alternative settings, or included sbctl util. Windows driver manages alternative settings by itself when manually configured.

Current implementation supports SoundBlaster Pro specific commands (not available in SB16 originally) as well. Compatible config for SBPro is "A220 I5 D1 T4" in case if some game will require it.

ASP/CSP is not implemented, but some specific commands with dummy replies are added to let Windows driver work.

Simple volume (only master volume) is implemented in mixer so windows volume can be used in additional to standard MiSTer volume control.

### C/MS Audio
C/MS (dual SAA1099) can be enabled in OSD. When enabled it prevents OPL2/3 access on ports 220-223. OPL2/3 still can be accessed on ports 388-38B (AdLib).

### OPL2/3 (Adlib)
OPL2/3 can be accessed as a part of Sound Blaster board at ports 220-223 (if C/MS is not enabled) and 228-229(OPL2 only). However it's recommended to use AdLib ports 388-38B instead.

### MIDI settings:
* address: 330h
* IRQ: 9

### MT32-pi support:
[MT32-pi](https://github.com/dwhinham/mt32-pi) connection is supported through USER I/O port. MT32-pi is automatically detected.
Supported straight and crossed RX<->TX cables.

MT32-pi config and settings are [here](https://github.com/dwhinham/mt32-pi/wiki/MiSTer-FPGA-user-port-connection).

MT32-pi interface board is on [Hardware repository](https://github.com/MiSTer-devel/Hardware_MiSTer)

LCD and buttons are for convenience but not required. Basically only USER I/O connector is required, so it can be assembled without interface board.

### Note:
* Press **WIN+F12** to access **OSD on ao486 core**. F12 alone acts as generic F12 PC key.

### CD-ROM
Currently only data portion of CD is supported. Best image format is ISO, but BIN/CUE and CHD format discs still can be mounted. You just need to mount bin file or if it's multi-file image, then usually first track is data which you need to mount.

IDE 1-0 has special function - it's a placeholder for CD. So you can hot-swap CD images in this drive. Regardless special function this drive also supports HDD images. Once HDD image is loaded upon reboot this drive loses CD placeholder feature.

### Hard Disk and CD-ROM in Windows
Core supports up to 4 HDD images up to 137GB each. Up to 2 CD-ROMs are supported.

Currently due to unknown source of issue Windows works with IDE devices through BIOS. Most likely some BIOS function doesn't supply correct info for Windows drivers.
It doesn't prevent windows from working but you need to keep in mind some specifics:
* Hard disks mounted on Primary IDE (0-0/0-1) need no attentions. They simply work.
* Driver for Secondary IDE (1-0/1-1) have yellow mark. It's recommended to delete this device from device list - it's not used anyway but will be installed every time you start automatic HW detection procedure.
* CD-ROM needs oakcdrom.sys and mscdex.exe added to config.sys and autoexec.bat respectively (you may find them on bootable Window98 CD). Windows will use it to access CD-ROM.
* CD-ROM autostart won't be automatically triggered (because work through BIOS). After replacing image file in CD-ROM you need to refresh the folder with drives (F5) and icon of CD will be changed if provided by image. Autostart will be triggered when you click on CD icon.

### Building core
* Quartus 17.0 doesn't install properly on newer Linux distros, so use Docker instead. Install Docker for your dist https://docs.docker.com/engine/install/
* Download Docker image containing Quartus Lite Edition 17.0 from https://github.com/raetro/sdk-docker-fpga:

        docker pull ghcr.io/raetro/quartus:mister

* Build project
    * After cloning this repo and changing to the directory:

            docker run -it --rm -v $(pwd):/build ghcr.io/raetro/quartus:mister quartus_sh --flow compile ao486.qpf

* Access GUI

        docker run --rm -ti --net=host --ipc=host -e DISPLAY=$DISPLAY -v /tmp/.X11-unix:/tmp/.X11-unix --env="QT_X11_NO_MITSHM=1" -v $(pwd):/build ghcr.io/raetro/quartus:mister quartus
