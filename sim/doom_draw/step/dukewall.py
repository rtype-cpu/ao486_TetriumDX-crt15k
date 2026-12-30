#!/usr/bin/env python3
"""Build's (Duke Nukem 3D) wallscan / maskwallscan for the step engine: writes hwdstep.h."""
import sys
from asm import *
p = Prog()
p.r('zero', 'x', 'x2', 'm1', 'xpan', 'shade', 'src', 'zd', 'row0', 'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'sh', 'one')
p.k('um', 'dm', 'uwal', 'dwal', 'swal', 'lwal', 'wy', 'stop', 'vis', 'maxshade', 'tsizx', 'tsizy', 'yscale', 'horiz', 'c320', 'c512', 'go')
# before it: unit registers 16 (size and page), 18 (0)
p.label('wall')
p.ld(0 << 2 | H16, 'x2', 'um'); p.sub('a', 'zero', 'wy'); p.add('a', 'a', 'M')
p.ld(1 << 2 | H16, 'x2', 'dm'); p.sub('b', 'zero', 'wy'); p.add('b', 'b', 'M')
p.ld(2 << 2 | H16, 'x2', 'uwal'); p.max('a', 'a', 'M')           # first line
p.ld(3 << 2 | H16, 'x2', 'dwal'); p.min('b', 'b', 'M')           # line after the last
p.add('c', 'x2', 'x2'); p.ld(4 << 2 | W32, 'c', 'swal'); p.add('d', 'zero', 'M')
p.ld(5 << 2 | W32, 'c', 'lwal'); p.add('e', 'xpan', 'M')
p.div('e', 'tsizx'); p.add('f', 'zero', 'Q'); p.mul('f', 'tsizx'); p.sub('e', 'e', 'PL')
p.mul('e', 'tsizy'); p.out(1, 'src', 'PL')
p.mul('d', 'vis'); p.add('sh', 'shade', 'PH'); p.max('sh', 'sh', 'zero'); p.min('sh', 'sh', 'maxshade')
p.mul('d', 'yscale'); p.add('g', 'zero', 'PL'); p.out(6, 'zero', 'g')
p.sub('h', 'a', 'horiz'); p.mul('h', 'g'); p.out(5, 'zd', 'PL')  # horiz: the game's globalhoriz - 1
p.mul('a', 'c320'); p.add('h', 'row0', 'PL'); p.add('h', 'h', 'x')
p.sub('g', 'b', 'a'); p.add('g', 'g', -1); p.add('g', 'g', 'go')
p.mul('sh', 'c512'); p.add('g', 'g', 'PL'); p.pk('h', 'h', 'g')
p.clt('a', 'b'); p.out(19, 'zero', 'h', when=True)
p.add('x', 'x', 1); p.add('x2', 'x2', 2); p.clt('x', 'stop'); p.br('wall', when=True)
p.label('end'); p.stop()
w = p.assemble()
with open(sys.argv[1] if len(sys.argv) > 1 else 'hwdstep.h', 'w') as f:
    f.write('// made by dukewall.py: the wall program for the drawing unit\'s step engine\n#define HWDSTEP_LEN %d\n#define HWDP_WALL %d\n' % (len(w), p.labels['wall']))
    for n, i in p.R.items(): f.write('#define HWDR_%s %d\n' % (n.upper(), 32 + i))
    for n, i in p.K.items(): f.write('#define HWDK_%s %d\n' % (n.upper(), 64 + i))
    f.write('static const unsigned int hwdstep_prog[HWDSTEP_LEN] = {\n' + ''.join('    0x%08X,\n' % x for x in w) + '};\n')
if len(sys.argv) > 2: print(p.listing())
print(len(w))
