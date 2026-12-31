#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Random programs around the pieces of the original Doom's rolled loops (rtl/tetrium_decode.sv, "Doom's
rolled loops"): 32-bit protected mode, flat; the wall loop and the two floor loops whole, and their
pieces alone and shuffled, with near misses, prefixes, step constants patched just before (as the game
does), overlapping source / destination, entries in the middle and an interrupt handler.
usage: fogen.py seed > x.s   (tests/fo.sh)"""
import random, sys
R = random.Random(int(sys.argv[1]))
out = []
p = out.append


def by(h):
    h = h.replace(' ', '')
    p('    .byte ' + ','.join('0x' + h[i:i + 2] for i in range(0, len(h), 2)))


def d32(v):
    return (v & 0xFFFFFFFF).to_bytes(4, 'little').hex()


W1A = '8bcd81c5{s}8807c1e9{c}'
W1B = '8bd581c5{s}885f{o}c1ea{c}'
W2 = '8a040e81c7{d}'
S1 = '0fa4e9168a330fa4e906'
S1F = '8a330fa4e9160fa4e906'
S2 = '6689170fa4ea1683c7020fa4ea06'
S3C = '81c5{s}81e1ff0f0000'
S3D = '81c5{s}81e2ff0f0000'
LA, LB, CA, CB, CD = '8a040e', '8a1c16', '8a00', '8a1b', '8a10'
CNT = 'ff0d00f00600'
WALL = [W1A, W1B, W2, LB, CNT, CA, CB]
FLOOR = [S1, S3C, S2, S3D, LA, LB, CNT, CD]
FLOORF = [S1F, S3C, S2, S3D, LA, LB, CNT, CD]
PIECES = [W1A, W1B, W2, S1, S1F, S2, S3C, S3D]


def near(h):
    """another shift count, register field, constant or a prefix: still harmless"""
    b = bytearray.fromhex(h)
    r = R.random()
    if r < .3:
        c = [j for j in range(len(b)) if b[j] in (0x16, 0x06, 0x19)]
        if c:
            b[R.choice(c)] = R.randrange(1, 32)
            return b.hex()
    if r < .5:
        return R.choice(['90', '26', '3e', '64', 'f8', '42', '41']) + h
    if r < .7:
        for a, c in (('ff0f0000', 'ff070000'), ('885f50', '885f10'), ('8807', '881f'), ('0fa4ea06', '0fa4e906'), ('83c702', '83c703')):
            if a in h:
                return h.replace(a, c)
    k = {'8b': 2, '8a': 2, '0f': 4, '66': 3, '81': 6}[h[:2]]       # the first instruction twice
    if h.startswith('8a040e'):
        k = 3
    return h[:2 * k] + h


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
2:  imul $1103515245, %eax, %eax; add $12345, %eax; mov %eax, %edx; shr $11, %edx; mov %edx, (%edi)
    add $4, %edi; dec %ecx; jnz 2b
    mov $0x70000, %esi; mov $0x58c0, %ecx; rep movsl
    sti''')
if R.random() < .5:            # write breakpoints on addresses 0 to 15, as DOS/4G sets them
    p('''    xor %eax, %eax; mov %eax, %db6; mov %eax, %db0; add $4, %al; mov %eax, %db1; add $4, %al; mov %eax, %db2
    add $4, %al; mov %eax, %db3; mov $0xdddd03ff, %eax; mov %eax, %db7''')
for L in range(R.randrange(45, 60)):
    kind = R.randrange(4)
    wall = kind == 0
    alias = R.random() < .3              # written into the texels / colours they are read from
    src = 0x70000 + R.randrange(0x8000)
    col = 0x80000 + (R.randrange(0x30) << 8)
    dst = R.choice([0x84000 + R.randrange(0x3000), 0x71000 + R.randrange(0x7000), col])
    if alias:
        dst = R.choice([src, col]) + R.randrange(16)
    step = R.getrandbits(32) if R.random() < .7 else R.getrandbits(12)
    p(f'    movl ${R.randrange(1, 40)}, 0x6f000')
    p(f'    mov ${src:#x}, %esi; mov ${col + R.randrange(256):#x}, %eax; mov %eax, %ebx; mov ${dst:#x}, %edi')
    p(f'    mov ${R.getrandbits(32):#x}, %ebp; mov ${R.randrange(4096):#x}, %ecx; mov ${R.randrange(4096):#x}, %edx')
    turn = list([WALL, FLOOR, FLOORF, None][kind] or [R.choice(PIECES + [LA, LB, CNT]) for _ in range(R.randrange(3, 12))])
    if kind == 3 and R.random() < .8:    # (EDI runs away otherwise)
        turn.append('81e7ffff0800 81cf00000800')
    adv = R.choice([0xA0, 1, -1, 0x141]) if R.random() < .9 else 0
    shc, off = R.choice([(0x19, 0x50), (0x19, 0x50), (0x1a, 0x60), (0x10, 0x60), (R.randrange(1, 32), R.randrange(256))])
    if shc < 0x13 or R.random() < .1:       # (a wide index: any byte of memory; the source further down)
        p('    mov $0x70000, %esi')
    body, pat = [], []
    pos = 0
    clean = kind < 3 and R.random() < .6     # the loop as it is
    for x in turn:
        h = x.format(s=d32(step), d=d32(adv), c=f'{shc:02x}', o=f'{off:02x}').replace(' ', '')
        r = 1 if clean else R.random()
        if r < .05 and x in PIECES:
            h = near(h)
        elif r < .09:
            h += R.choice(['9c8f0510f00600', '40', '90', 'fc', '9090', '66f7c10100', 'fd', '0fb6da81cb00000800', '01db81e3ff0f000081cb00000800'])
            if h.endswith('40'):
                h = h[:-2] + 'b000'
        if '{s}' in x and h.count(d32(step)) == 1:
            pat.append(pos + h.index(d32(step)) // 2)
        body.append(h)
        pos += len(h) // 2
    if pat and R.random() < .6:          # the game patches the constants, then enters the loop
        p(f'    mov ${R.getrandbits(32):#x}, %ecx')
        for o in R.sample(pat, R.randrange(1, len(pat) + 1)):
            p(f'    movl %ecx, lp{L}+{o}')
        if R.random() < .5:
            p('    mov $' + hex(R.randrange(4096)) + ', %ecx' + '\n    nop' * R.randrange(12))
    ent = R.randrange(len(body)) if R.random() < .4 and not clean else 0
    p(f'    jmp in{L}')
    p(f'    .balign 16\n    .skip {R.randrange(1, 17)}, 0x90')
    p(f'lp{L}:')
    for i, h in enumerate(body):
        if i == ent:
            p(f'in{L}:')
        by(h)
    if clean:                            # (the turn's own count sets the flags)
        p(f'    jne lp{L}')
    else:
        p(f'    decl 0x6f000\n    jg lp{L}')
    e = R.randrange(4)
    if e == 0:
        p('    pushf; pop 0x6f010')
    elif e == 1:
        p(f'    jc f{L}\n    inc %ecx\nf{L}:')
    elif e == 2:
        p('    add %ebx, 0x6f014; mov %ecx, 0x6f018; mov %edx, 0x6f01c; mov %eax, 0x6f020; mov %ebp, 0x6f024; mov %edi, 0x6f028')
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
