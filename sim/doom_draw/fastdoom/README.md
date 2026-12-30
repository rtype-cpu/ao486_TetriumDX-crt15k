# FastDoom test build for the drawing unit

Test files only. FastDoom is by Victor Nieto and contributors, GPL v2 (github.com/viti95/FastDoom).
`FDOOM.EXE` is commit 0f8e734 plus `fastdoom-hwdraw.patch`; the .WAD and .BIN files are that commit's own data files.

It uses the unit when it finds one and paging is off (no EMM386), at high detail. `-nohwdraw` forces normal drawing.

Copy `TEXT`, `LEVELS`, `DATA` and `FONTH.WAD` next to the program as they are here. This version expects Ultimate Doom's data as `DOOMU.WAD`.
