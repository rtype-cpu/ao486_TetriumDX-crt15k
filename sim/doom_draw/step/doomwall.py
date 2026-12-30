#!/usr/bin/env python3
"""Doom's R_RenderSegLoop, R_DrawPlanes and R_DrawSky for the step engine: writes hwstep.h (program, register numbers)."""
import sys
from asm import *
p = Prog()
p.r('zero', 'one', 'm1', 'x', 'x2', 'topfrac', 'botfrac', 'scale', 'cang', 'tan', 'dist', 'off', 'src1', 'src2', 'pixhigh', 'pixlow')
p.r('cc1', 'fc1', 'yl', 'yh', 'a', 'b', 'c', 'd', 'e', 'f', 'g', 'tc', 'h', 'i', 'y1', 'cn')
p.k('topstep', 'botstep', 'scalestep', 'cc', 'fc', 'ctop', 'cbot', 'ftop', 'fbot', 'xtov', 'sh15', 'mask1', 'hgt1', 'mid1',
    'mask2', 'hgt2', 'mid2', 'lights', 'vh', 'stop', 'highstep', 'lowstep', 'ckeep', 'fkeep', 'msk', 'src', 'dst', 'tdist', 'tcos', 'tsin')

def clip():                                    # yl, yh and the floor / ceiling marks
    p.ld(0 << 2 | H16, 'x2', 'cc'); p.add('cc1', 'one', 'M')
    p.ld(1 << 2 | H16, 'x2', 'fc'); p.add('fc1', 'm1', 'M')
    p.sr12('yl', 'topfrac', 4095); p.sub('topfrac', 'topfrac', 'topstep'); p.max('yl', 'yl', 'cc1')
    p.add('cn', 'yl', -1); p.min('b', 'cn', 'fc1')
    p.add('c', 'x', 'ctop'); p.add('d', 'x', 'cbot')
    p.clt('b', 'cc1'); p.st(0 << 2 | B8, 'c', 'cc1', when=False); p.st(1 << 2 | B8, 'd', 'b', when=False)
    p.sr12('yh', 'botfrac', 0); p.sub('botfrac', 'botfrac', 'botstep'); p.min('yh', 'yh', 'fc1')
    p.add('y1', 'yh', 1); p.max('a', 'y1', 'cc1')
    p.add('e', 'x', 'ftop'); p.add('f', 'x', 'fbot')
    p.clt('fc1', 'a'); p.st(2 << 2 | B8, 'e', 'a', when=False); p.st(3 << 2 | B8, 'f', 'fc1', when=False)
def texture():                                 # texture column, light, step per line
    p.add('g', 'x2', 'x2'); p.ld(2 << 2 | W32, 'g', 'xtov'); p.add('g', 'cang', 'M'); p.mulu('g', 'sh15')
    p.sr12('h', 'scale', 0); p.min('h', 'h', 47); p.add('h', 'h', 'h'); p.ld(4 << 2 | H16, 'h', 'lights'); p.pk('h', 'zero', 'M')
    p.ld(3 << 2 | W32, 'tan', 'PH')              # (the slowest: used as late as possible)
    p.div('m1', 'scale'); p.add('scale', 'scale', 'scalestep')
def column():
    p.mul('dist', 'M'); p.sr16('tc', 'off', 'PM'); p.out(30, 'h', 'Q')
def source(n):
    p.__getattr__('and')('i', 'tc', 'mask%d' % n); p.mul('i', 'hgt%d' % n); p.out(1, 'src%d' % n, 'PL')
def tier(n, top, bot):
    source(n)
    p.pkb('i', top, bot); p.pk('i', 'x', 'i')
def next_(l):
    p.add('x', 'x', 1); p.add('x2', 'x2', 2); p.cltg('x', 'stop'); p.br(l, when='G')

# one-sided wall. Before it: unit register 3 = the texture's position
p.label('solid'); clip(); texture()
p.add('a', 'x2', 'cc'); p.st(4 << 2 | H16, 'a', 'vh'); p.add('b', 'x2', 'fc'); p.st(5 << 2 | H16, 'b', 'm1')
column(); tier(1, 'yl', 'yh')
p.clt('yh', 'yl'); p.out(0, 'zero', 'i', when=False)
next_('solid'); p.label('e1'); p.stop()

# two-sided: upper and lower part, either may be missing (pixhigh far above, pixlow far below).
# top: without a lower part; before it, unit register 3 as for solid
def two(l, tex, bot=True):
    p.label(l); clip()
    if tex: texture()
    p.min('b', 'cn', 'ckeep'); p.add('d', 'cc1', -1); p.max('cn', 'b', 'd')
    if tex:
        p.sr12('a', 'pixhigh', 0); p.sub('pixhigh', 'pixhigh', 'highstep'); p.min('a', 'a', 'fc1')
        p.pkb('d', 'yl', 'a'); p.pk('d', 'x', 'd'); p.clt('a', 'yl'); p.add('cn', 'a', 0, when=False)
    p.max('e', 'y1', 'fkeep'); p.add('f', 'fc1', 1); p.min('e', 'e', 'f')
    if tex and bot:
        p.sr12('b', 'pixlow', 4095); p.sub('pixlow', 'pixlow', 'lowstep'); p.add('c', 'cn', 1); p.max('b', 'b', 'c')
        p.pkb('g', 'b', 'yh'); p.pk('g', 'x', 'g'); p.clt('yh', 'b'); p.add('e', 'b', 0, when=False)
    p.add('f', 'x2', 'cc'); p.st(4 << 2 | H16, 'f', 'cn'); p.add('f', 'x2', 'fc'); p.st(5 << 2 | H16, 'f', 'e')
    if tex:
        column(); p.add('f', 'x2', 'msk'); p.st(6 << 2 | H16, 'f', 'tc')
        source(1); p.clt('a', 'yl')
        p.out(3, 'zero', 'mid1', when=False) if bot else 0; p.out(0, 'zero', 'd', when=False)
        if bot:
            source(2); p.clt('yh', 'b')
            p.out(3, 'zero', 'mid2', when=False); p.out(0, 'zero', 'g', when=False)
    next_(l); p.label(l + '_e'); p.stop()
two('two', True); two('top', True, False); two('plain', False)

# copy 16-bit values: K src, dst from R x2 (twice the first index); R x and K stop count
p.label('copy'); p.ld(5 << 2 | H16, 'x2', 'src'); p.add('a', 'x2', 'dst'); p.st(7 << 2 | H16, 'a', 'M'); next_('copy'); p.label('e4'); p.stop()

# fence: moves every store stream to a scratch line (x2), so all lines written before are told to the CPU's
# cache, then the mark i to address a
p.label('mark')
for s in range(7): p.st(s << 2 | H16, 'x2', 'zero')
p.st(7 << 2 | H16, 'a', 'i'); p.st(7 << 2 | H16, 'x2', 'zero'); p.label('mark_e'); p.stop()

# a list of single columns in memory, from x to stop: texture, map and step (unit register 30), position, x and rows
p.label('list')
for a, u in ((0, 1), (4, 30), (8, 3), (12, 0)): p.ld(0 << 2 | W32, 'x', a); p.out(u, 'zero', 'M')
p.add('x', 'x', 16); p.cltg('x', 'stop'); p.br('list', when='G'); p.label('list_e'); p.stop()

# ---- floors and ceilings: R_DrawPlanes, one plane. Unit register 1 = the flat, x = minx, stop = maxx + 2
# (the column after the last one is empty and closes what is open), t1 = 255, b1 = 0
p.alias(t1='topfrac', b1='botfrac', t2='scale', b2='cang', vx='src1', vy='src2', va='pixhigh',
        xe='pixlow', y='cc1', en='fc1', yb='yl', eb='yh')
p.alias(start='topstep', yslope='botstep', bxs='hgt1', bys='mask1', height='mid1')
def ranges(a1, a2, b1, b2, out):               # rows a1..a2 and b1..b2 one after the other in y..en; none: go to out
    p.add('y', a1, 0); p.add('en', a2, 0); p.clt(a2, a1)
    p.add('y', b1, 0, when=True); p.add('en', b2, 0, when=True); p.add('yb', 'zero', 999, when=True)
    p.cltg('en', 'y'); p.br(out, when='G')
def nextrow(l):
    p.add('y1', 'y', 1); p.clt('en', 'y1'); p.add('y', 'y1', 0)
    p.add('y', 'yb', 0, when=True); p.add('en', 'eb', 0, when=True); p.add('yb', 'zero', 999, when=True)
    p.clt('en', 'y'); p.br(l, when=False)
p.label('plane')
p.ld(0 << 2 | B8, 'x', 'ctop'); p.add('t2', 'zero', 'M'); p.ld(1 << 2 | B8, 'x', 'cbot'); p.add('b2', 'zero', 'M')
p.add('a', 't2', -1); p.min('a', 'a', 'b1'); p.add('c', 't1', 0)                     # t1..min(t2 - 1, b1)
p.add('b', 'b1', 1); p.min('b', 't2', 'b'); p.max('t1', 't1', 'b')
p.add('d', 'b2', 1); p.max('yb', 'd', 't1'); p.add('eb', 'b1', 0)                    # max(b2 + 1, t1)..b1
p.add('e', 't1', -1); p.max('e', 'b2', 'e'); p.min('b1', 'b1', 'e')
p.add('g', 'x', -1); p.add('g', 'g', 'g'); p.pk('xe', 'zero', 'g')
ranges('c', 'a', 'yb', 'eb', 'open')
p.label('span')
p.add('g', 'y', 'y'); p.ld(2 << 2 | H16, 'g', 'start'); p.add('i', 'zero', 'M')      # x1
p.add('g', 'g', 'g'); p.ld(3 << 2 | W32, 'g', 'yslope'); p.add('d', 'zero', 'M'); p.mul('d', 'height'); p.add('d', 'zero', 'PM')
p.mul('d', 'bxs'); p.add('a', 'zero', 'PH'); p.mul('d', 'bys'); p.add('b', 'zero', 'PH'); p.pk('a', 'b', 'a'); p.out(6, 'zero', 'a')
p.sr12('h', 'd', 0); p.mul('h', 512); p.add('h', 'zero', 'PM'); p.min('h', 'h', 255); p.ld(7 << 2 | H16, 'h', 'lights'); p.pk('h', 'zero', 'M'); p.out(30, 'zero', 'h')
p.mul('i', 16); p.add('c', 'zero', 'PL')                                            # a line of the table: distscale, cos, sin
p.ld(5 << 2 | W32, 'c', 'tdist'); p.mul('d', 'M'); p.add('d', 'zero', 'PM')          # length
p.ld(5 << 2 | W32, 'c', 'tcos'); p.mul('d', 'M'); p.add('e', 'vx', 'PM')
p.ld(5 << 2 | W32, 'c', 'tsin'); p.mul('d', 'M'); p.sub('f', 'vy', 'PM')
p.mul('e', 1024); p.add('e', 'zero', 'PM'); p.mul('f', 1024); p.add('f', 'zero', 'PM'); p.pk('e', 'f', 'e'); p.out(5, 'zero', 'e')
p.mul('y', 512); p.add('g', 'xe', 'PL'); p.out(7, 'g', 'i')
nextrow('span')
p.label('open')                                # rows that start in this column
p.add('a', 't1', -1); p.min('a', 'a', 'b2'); p.add('c', 't2', 0)                     # t2..min(t1 - 1, b2)
p.add('b', 'b2', 1); p.min('b', 't1', 'b'); p.max('d', 't2', 'b')
p.add('e', 'b1', 1); p.max('yb', 'e', 'd'); p.add('eb', 'b2', 0)                     # max(b1 + 1, t2)..b2
p.add('t1', 't2', 0); p.add('b1', 'b2', 0)
ranges('c', 'a', 'yb', 'eb', 'col')
p.label('row'); p.add('g', 'y', 'y'); p.add('g', 'g', 'start'); p.st(2 << 2 | H16I, 'g', 'x'); nextrow('row')
p.label('col'); p.add('x', 'x', 1); p.cltg('x', 'stop'); p.br('plane', when='G')
p.label('plane_e'); p.stop()

# the sky: R_DrawSky. Unit registers 2, 3, 4 before it; src2, mask2, hgt2 = the texture
p.label('sky')
p.ld(0 << 2 | B8, 'x', 'ctop'); p.add('a', 'zero', 'M'); p.ld(1 << 2 | B8, 'x', 'cbot'); p.add('b', 'zero', 'M')
p.add('g', 'x', 'x'); p.add('g', 'g', 'g'); p.ld(4 << 2 | W32, 'g', 'xtov'); p.add('g', 'va', 'M'); p.mulu('g', 1024); p.add('tc', 'zero', 'PH')
tier(2, 'a', 'b'); p.clt('b', 'a'); p.out(0, 'zero', 'i', when=False)
p.add('x', 'x', 1); p.cltg('x', 'stop'); p.br('sky', when='G'); p.label('sky_e'); p.stop()

w = p.assemble()
with open(sys.argv[1] if len(sys.argv) > 1 else 'hwstep.h', 'w') as f:
    f.write('// made by doomwall.py: the wall program for the drawing unit\'s step engine\n#define HWSTEP_LEN %d\n' % len(w))
    for n in ('solid', 'two', 'top', 'plain', 'copy', 'mark', 'list', 'plane', 'sky'): f.write('#define HWP_%s %d\n' % (n.upper(), p.labels[n]))
    for n, i in p.R.items(): f.write('#define HWR_%s %d\n' % (n.upper(), 32 + i))
    for n, i in p.K.items(): f.write('#define HWK_%s %d\n' % (n.upper(), 64 + i))
    f.write('static const unsigned int hwstep_prog[HWSTEP_LEN] = {\n' + ''.join('    0x%08Xu,\n' % x for x in w) + '};\n')
if len(sys.argv) > 2: print(p.listing())
print(len(w), {k: v for k, v in p.labels.items()})
