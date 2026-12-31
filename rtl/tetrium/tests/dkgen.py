#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Random programs around the pieces of the Build engine's drawing loops (rtl/tetrium_decode.sv, "Build's
loops"): 32-bit protected mode, flat; the four loops whole, and their pieces alone, shuffled and with near
misses, prefixes, constants patched just before (as the games do), entries in the middle, overlapping
source / destination and an interrupt handler.
usage: dkgen.py seed > x.s   (tests/dk.sh)"""
import random, sys
R = random.Random(int(sys.argv[1]))
out = []
p = out.append


def by(h):
    h = h.replace(' ', '')
    p('    .byte ' + ','.join('0x' + h[i:i + 2] for i in range(0, len(h), 2)))


def d32(v):
    return (v & 0xFFFFFFFF).to_bytes(4, 'little').hex()


# {t}: a texture's address, {p}: a palette's, {m}: a mask, {i}: any constant, {n}: a right shift, {r}: a rotation, {b}: a byte, {o}: a store's
V1, V2 = 'c1e9{n} 8bde 81e3{m}', '81c2{i} 81d6{i}'
V3, V5 = '8a9b{t} 8bc5 c1e8{n}', '8bdd c1e110 81e3{m} 80c2{b}'
V6, V7, V8 = '8a80{t} 80d6{b}', '8a9b{t} 81d5{i}', '898f{o} 81c7{a}'
H1, H2, H3 = '891f c1c0{r} 25{m}', '81ee{i} 81da{i}', '83ef04 8a88{t}'
H4, H5, H5L = '8bc2 c1c0{r} 25{m}', '8a88{t} 8bc2 c1c0{r}', '8a88{t} 8bc2 c1c0{r} 25{m}'
H6, H7, H8, H9 = '8a99{p} 25{m}', 'c1e310 81ee{i} 81da{i}', '8a88{t} 8bc2 83ed04', '90 8a99{p}'
M1, M2 = '8bc5 8bde c1e8{n} c1eb{n}', '81c5{i} 81c6{i}'
M3, M3B = '3cff 12d2', '80fbff 12d2'
M4, M6 = '8bc2 c1e8{n} c1e310', '8ab8{p} 8bc1 c1e8{n}'
M7, M8 = '81c1{i} 8a80{t}', 'c0e204 33c0 81c7{a}'
V8L = V8 + ' 8bce'
S1, S2 = 'c1eb{n} 03f1 c1ea{n} 81e3{m}', '03f8 81c5{a}'
S3, S4 = '8b9c24{k} 83ec04', '8bde 884500 8bd7'
PIECES = [V1, V2, V3, V5, V6, V7, V8, H1, H2, H3, H4, H5, H5L, H6, H7, H8, H9, M1, M2, M3, M3B, M4, M6, M7, M8, S1, S2, S3, S4, V8L]
WALL = [V1, V2, '8a89{t}', V3, '8a89{p}', '8aab{p}', V5, V6, V7, '8a88{p}', '8aab{p}', V8L]
FLOOR = [H1, H2, H3, H4, H2, '8ab9{p}', H5, H6, H7, H5L, H2, '8ab9{p}', H8, H9]
HOLES = [M1, M2, '8a80{t}', '8a9b{t}', M3, M3B, '8a9b{p}', '8ab8{p}', M4, '8a80{t}', M3, '81c2{i}', M6, M7, M3, '8a98{p}', M8, '8ac2', '05{i}']
SLOPE = [S1, S2, '8a9413{t}', S3, '8a0413', S4]
SINGLE = ['8a89{t}', '8aab{p}', '8ab9{p}', '8a9413{p}', '8a0413', '8bce', '8ac2', '05{b}000000', 'c1e310', '9c 8f0510f00600', '40', '90', '66f7c10100',
          '01db', '8bde', '8bc2', '8bc5', 'f9', 'f8', 'fc', 'fd', '80d601', '81d503000000', '01c1', '8b1c24', '87f1', '86e0', '8915' + d32(0x6F040)]
# (addresses must stay in the program's memory: the registers they use are masked first)
BASE = {'8a80': 'eax', '8a88': 'eax', '8ab8': 'eax', '8a98': 'eax', '8a89': 'ecx', '8a99': 'ecx', '8ab9': 'ecx', '8a9b': 'ebx', '8aab': 'ebx'}


def fill(h):
    f = {'t': lambda: d32(0x70000 + R.randrange(0x800)), 'p': lambda: d32(0x78000 + R.randrange(0x100)),
         'm': lambda: d32(R.choice([0x7F, 0xFF, 0x1FF, 0x1FFF, 0x3FFF])), 'i': lambda: d32(R.getrandbits(32) if R.random() < .7 else R.choice([0, 1, 0xFFFFFFFF, 0x80000000, 0x1000000])),
         'n': lambda: '%02x' % R.choice([19, 20, 23, 24, 25, 26, 0xF3, 0xF9]), 'r': lambda: '%02x' % R.choice([6, 7, 7, 8, 5, 31, 2]),
         'b': lambda: '%02x' % R.getrandbits(8), 'o': lambda: d32(R.randrange(0x40)), 'a': lambda: d32(R.choice([1, 0x140, 0xFFFFFFFF, 4])), 'k': lambda: d32(R.randrange(8) * 4)}
    while '{' in h:
        i = h.index('{')
        h = h[:i] + f[h[i + 1]]() + h[i + 3:]
    return h.replace(' ', '')


def near(h):
    """another count, constant or register, a prefix, the first instruction again: still harmless"""
    b = bytearray.fromhex(h)
    r = R.random()
    if r < .3:
        return R.choice(['90', '3e', '26', '64', 'f8', '42']) + h
    if r < .6:
        for a, c in (('c1e310', 'c1e311'), ('c1e110', 'c1e10f'), ('c0e204', 'c0e203'), ('3cff12d2', '3cff12f2'), ('3cff', '3cfe'), ('80fbff', '80fb00'),
                     ('8bc2c1c0', '8bc2c1c8'), ('83ec04', '83c404'), ('83ef04', '83ef01'), ('8bc5c1', '8bc6c1'), ('8bde', '8bdf'), ('33c0', '31c0'), ('03f1', '03f2')):
            if a in h:
                return h.replace(a, c, 1)
    if r < .8:                      # a count of 0 to 9
        for a in ('c1e8', 'c1e9', 'c1eb', 'c1ea', 'c1c0'):
            if a in h:
                i = h.index(a) + 4
                return h[:i] + '%02x' % R.randrange(10) + h[i + 2:]
    return R.choice(['c1e310', '8bde', '8bc2', '3cff', '12d2', '12f2', '12f6', '83d500']) + h


p('.code32\n.text\n.globl _start\n_start:')
p('''    mov $0x10, %eax
    mov %ax, %ds; mov %ax, %es; mov %ax, %fs; mov %ax, %gs; mov %ax, %ss
    mov $0x9fff0, %esp
    cld
    mov $0x60000, %edi; mov $isr, %eax; mov %eax, %edx; mov $0x00080000, %eax; mov %dx, %ax
    and $0xffff0000, %edx; or $0x8e00, %edx
    mov $32, %ecx
1:  mov %eax, (%edi); mov %edx, 4(%edi); add $8, %edi; loop 1b
    lidt idtr
    mov $0x70000, %edi; mov $0x740, %ecx; mov $0x12345, %eax
2:  imul $1103515245, %eax, %eax; add $12345, %eax; mov %eax, %edx; shr $11, %edx; test $3, %dl; jnz 3f; or $0xff00ff, %edx
3:  mov %edx, (%edi)
    add $4, %edi; dec %ecx; jnz 2b
    mov $0x70000, %esi; mov $0x58c0, %ecx; rep movsl
    sti''')
if R.random() < .5:            # write breakpoints on addresses 0 to 15, as DOS/4G sets them
    p('''    xor %eax, %eax; mov %eax, %db6; mov %eax, %db0; add $4, %al; mov %eax, %db1; add $4, %al; mov %eax, %db2
    add $4, %al; mov %eax, %db3; mov $0xdddd03ff, %eax; mov %eax, %db7''')
for L in range(R.randrange(25, 40)):
    kind = R.randrange(6)
    clean = kind < 4 and R.random() < .6
    turn = list([WALL, FLOOR, HOLES, SLOPE][kind] if kind < 4 else [R.choice(PIECES if R.random() < .7 else SINGLE) for _ in range(R.randrange(3, 14))])
    dst = R.choice([0x84000 + R.randrange(0x3000), 0x71000 + R.randrange(0x6000), 0x78000 + R.randrange(256)])
    p(f'    movl ${R.randrange(1, 40)}, 0x6f000')
    p(f'    mov $0x9ff00, %esp; mov ${R.getrandbits(32):#x}, %esi; mov ${R.getrandbits(32):#x}, %edx; mov ${dst:#x}, %edi')
    p(f'    mov ${R.getrandbits(32):#x}, %ebp; mov ${R.getrandbits(32):#x}, %ecx; mov ${R.getrandbits(13):#x}, %eax; mov ${R.getrandbits(8):#x}, %ebx')
    if kind == 3 or kind > 3:
        p(f'    mov ${dst + 0x800:#x}, %ebp')
    body, pat = [], []
    pos = 0
    for x in turn:
        h = fill(x)
        r = 1 if clean else R.random()
        if r < .06 and x in PIECES:
            h = near(h)
        elif r < .1:
            h += fill(R.choice(SINGLE))
        pre = ''
        if kind > 3 or h[:2] == '64' or not clean:       # (keep the addresses inside)
            j = next((b for a, b in BASE.items() if a in h), None)
            if (kind > 3 or R.random() < .1) and j:
                pre = {'eax': '25ff3f0000', 'ecx': '81e1ff3f0000', 'ebx': '81e3ff3f0000'}[j]
                if '81c1' in h:
                    pre = ''
        if kind == 3 and x == S1:
            pre += '81e2ffff0000' if R.random() < .2 and not clean else ''
        z = ''.join('0' * (2 if c[0] in 'nrb' else 8) + c[2:] if k else c for k, c in enumerate(x.replace(' ', '').split('{')))
        for key in ('81c2', '81d6', '81ee', '81da', '81d5', '81c5', '81c6'):
            if key in z and kind < 3 and h.startswith(z[:4]) and len(h) == len(z):
                pat.append(pos + (len(pre) + z.index(key)) // 2 + 2)
        body.append(pre + h)
        pos += len(pre + h) // 2
    if pat and R.random() < .6:          # the game patches the constants, then enters the loop
        p(f'    mov ${R.getrandbits(32):#x}, %ecx')
        for o in R.sample(pat, R.randrange(1, len(pat) + 1)):
            p(f'    movl %ecx, lp{L}+{o}')
        if R.random() < .5:
            p('    mov $' + hex(R.randrange(4096)) + ', %ecx' + '\n    nop' * R.randrange(12))
    ent = R.randrange(len(body)) if R.random() < .4 and not clean and kind < 4 else 0
    p(f'    clc\n    jmp in{L}')
    p(f'    .balign 16\n    .skip {R.randrange(1, 17)}, 0x90')
    p(f'lp{L}:')
    if kind > 3:                         # (EDI, EBP and ESP run away otherwise)
        by('81e7ffff0800 81cf00000800')
        p(f'    mov ${dst + 0x800:#x}, %ebp; mov $0x9ff00, %esp')
    elif kind == 3:
        p('    and $0x7f, %eax')
        p(f'    mov ${dst:#x}, %edi; mov ${dst + 0x800:#x}, %ebp; mov $0x9ff00, %esp')
    for i, h in enumerate(body):
        if i == ent:
            p(f'in{L}:')
        by(h)
    if clean and kind == 0:
        p('    pushf; pop 0x6f030')
    p(f'    decl 0x6f000\n    jg lp{L}')
    e = R.randrange(4)
    if e == 0:
        p('    pushf; pop 0x6f010')
    elif e == 1:
        p(f'    jc f{L}\n    inc %ecx\nf{L}:')
    elif e == 2:
        p('    add %ebx, 0x6f014; mov %ecx, 0x6f018; mov %edx, 0x6f01c; mov %eax, 0x6f020; mov %ebp, 0x6f024; mov %edi, 0x6f028; mov %esi, 0x6f02c')
    p('    cld')
p('''    cli
    hlt
    jmp .
isr: push %eax; push %edx
    incl 0x6f100
    pushf; pop %eax; mov %eax, 0x6f104
    pop %edx; pop %eax
    iret
idtr: .word 255
    .long 0x60000''')
print('\n'.join(out))
