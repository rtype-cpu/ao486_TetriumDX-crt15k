# Does the development core take its loop programs from the BIOS file? (devcore1 s8, 61b24a9)
The core has all 17 programs built in, so a BIOS with the same ones shows nothing. `boot0-noduke.rom` replaces them by a set without Duke's loops: if loading works, Duke must become clearly slower while everything else stays.

| file | what |
|---|---|
| boot0-noduke.rom | standard boot0.rom (sha256 5745731581b3...) plus a loader and 11 programs, none of Duke's |
| boot0-all17.rom | the same with all 17 programs |
| PULOAD.COM, NODUKE.IMG, ALL.IMG | the same two sets, loaded from the DOS prompt: `PULOAD NODUKE.IMG` |

1. Standard boot0.rom: Duke E1L1 (known: 57.2 fps), Witchaven slow spot (39.4).
2. boot0-noduke.rom: Duke must fall clearly, Witchaven must stay. Picture right.
3. boot0-all17.rom: Duke as in 1.
4. From DOS, without a restart between: PULOAD NODUKE.IMG, Duke (slow), leave, PULOAD ALL.IMG, Duke (fast). Plain DOS, no memory manager in V86 mode.
Checked in the full PC simulation: after the start of both BIOS files the unit's memories hold word for word what the file says, and the BIOS carries on. PULOAD only in an emulator.
