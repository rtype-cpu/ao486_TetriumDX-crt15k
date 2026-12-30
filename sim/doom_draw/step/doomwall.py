#!/usr/bin/env python3
"""Doom's R_RenderSegLoop for the step engine: writes hwstep.h (program, register numbers)."""
import sys
from asm import *
p = Prog()
p.r('zero', 'one', 'm1', 'x', 'x2', 'topfrac', 'botfrac', 'scale', 'cang', 'tan', 'dist', 'off', 'src1', 'src2', 'pixhigh', 'pixlow')
p.r('cc1', 'fc1', 'yl', 'yh', 'a', 'b', 'c', 'd', 'e', 'f', 'g', 'tc', 'h', 'i', 'y1', 'cn')
p.k('topstep', 'botstep', 'scalestep', 'cc', 'fc', 'ctop', 'cbot', 'ftop', 'fbot', 'xtov', 'sh15', 'mask1', 'hgt1', 'mid1',
    'mask2', 'hgt2', 'mid2', 'lights', 'vh', 'stop', 'highstep', 'lowstep', 'ckeep', 'fkeep', 'msk', 'src', 'dst')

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
    p.ld(3 << 2 | W32, 'tan', 'PH')              # (the slowest: last)
    p.mul('dist', 'M'); p.sr16('tc', 'off', 'PM')
    p.div('m1', 'scale'); p.add('scale', 'scale', 'scalestep'); p.out(30, 'h', 'Q')
def tier(n, top, bot):
    p.__getattr__('and')('i', 'tc', 'mask%d' % n); p.mul('i', 'hgt%d' % n); p.out(1, 'src%d' % n, 'PL')
    p.pkb('i', top, bot); p.pk('i', 'x', 'i')
def next_(l):
    p.add('x', 'x', 1); p.add('x2', 'x2', 2); p.cltg('x', 'stop'); p.br(l, when='G')

# one-sided wall. Before it: unit register 3 = the texture's position
p.label('solid'); clip(); texture(); tier(1, 'yl', 'yh')
p.clt('yh', 'yl'); p.out(0, 'zero', 'i', when=False)
p.add('a', 'x2', 'cc'); p.st(4 << 2 | H16, 'a', 'vh'); p.add('b', 'x2', 'fc'); p.st(5 << 2 | H16, 'b', 'm1')
next_('solid'); p.label('e1'); p.stop()

# two-sided: upper and lower part, either may be missing (pixhigh far above, pixlow far below).
# top: without a lower part; before it, unit register 3 as for solid
def two(l, tex, bot=True):
    p.label(l); clip()
    if tex: texture()
    p.min('b', 'cn', 'ckeep'); p.add('d', 'cc1', -1); p.max('cn', 'b', 'd')
    if tex:
        p.sr12('a', 'pixhigh', 0); p.sub('pixhigh', 'pixhigh', 'highstep'); p.min('a', 'a', 'fc1')
        tier(1, 'yl', 'a'); p.clt('a', 'yl')
        p.out(3, 'zero', 'mid1', when=False) if bot else 0; p.out(0, 'zero', 'i', when=False); p.add('cn', 'a', 0, when=False)
    p.max('e', 'y1', 'fkeep'); p.add('f', 'fc1', 1); p.min('e', 'e', 'f')
    if tex:
      if bot:
        p.sr12('b', 'pixlow', 4095); p.sub('pixlow', 'pixlow', 'lowstep'); p.add('c', 'cn', 1); p.max('b', 'b', 'c')
        tier(2, 'b', 'yh'); p.clt('yh', 'b')
        p.out(3, 'zero', 'mid2', when=False); p.out(0, 'zero', 'i', when=False); p.add('e', 'b', 0, when=False)
      p.add('g', 'x2', 'msk'); p.st(6 << 2 | H16, 'g', 'tc')
    p.add('a', 'x2', 'cc'); p.st(4 << 2 | H16, 'a', 'cn'); p.add('b', 'x2', 'fc'); p.st(5 << 2 | H16, 'b', 'e')
    next_(l); p.label(l + '_e'); p.stop()
two('two', True); two('top', True, False); two('plain', False)

# copy 16-bit values: K src, dst from R x2 (twice the first index); R x and K stop count
p.label('copy'); p.ld(5 << 2 | H16, 'x2', 'src'); p.add('a', 'x2', 'dst'); p.st(7 << 2 | H16, 'a', 'M'); next_('copy'); p.label('e4'); p.stop()

w = p.assemble()
with open(sys.argv[1] if len(sys.argv) > 1 else 'hwstep.h', 'w') as f:
    f.write('// made by doomwall.py: the wall program for the drawing unit\'s step engine\n#define HWSTEP_LEN %d\n' % len(w))
    for n in ('solid', 'two', 'top', 'plain', 'copy'): f.write('#define HWP_%s %d\n' % (n.upper(), p.labels[n]))
    for n, i in p.R.items(): f.write('#define HWR_%s %d\n' % (n.upper(), 32 + i))
    for n, i in p.K.items(): f.write('#define HWK_%s %d\n' % (n.upper(), 64 + i))
    f.write('static const unsigned int hwstep_prog[HWSTEP_LEN] = {\n' + ''.join('    0x%08Xu,\n' % x for x in w) + '};\n')
if len(sys.argv) > 2: print(p.listing())
print(len(w), {k: v for k, v in p.labels.items()})
