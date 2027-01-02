#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Random programs around the pieces of Quake's depth and lighting loops (rtl/tetrium_decode.sv, "Build's
loops"): 32-bit protected mode, flat; the loops whole, and their pieces alone, shuffled and with near misses,
entries in the middle, constants patched just before, byte loads that still wait when BH / CH are written,
stores into the texels, interrupts.
usage: qkgen.py seed > x.s   (tests/qk.sh)"""
import random, sys
R = random.Random(int(sys.argv[1]))
out = []
p = out.append


def by(h):
    h = h.replace(' ', '')
    p('    .byte ' + ','.join('0x' + h[i:i + 2] for i in range(0, len(h), 2)))


def d32(v):
    return (v & 0xFFFFFFFF).to_bytes(4, 'little').hex()


# {t}: a table's address, {m}: a mask, {n}: a right shift, {o}: a byte displacement, {a}: EDI's step
D1, D2, D3 = '89d0 01da c1e8{n} 89d6', '01da 81e6{m} 09f0 89d5', '8907 01da c1ed{n} 89d6'
D4, D5 = '01da 81e6{m} 09f5', '896f04 83c7{a}'
L1, L2, L3 = '8a4e{o} 88f7 01ea c1c810', '88f5 01ea 8aa3{t}', '8947{o} 88f7 01ea 88f5'
L4, L6, L7 = '01ea 8aa3{t}', '8a0e 88f7 01ea c1c810', '88f5 8aa3{t}'
BL, AL, CL = '8a5e{o}', '8a81{t}', '8a4e{o}'
W1, W2, WA, WL = '0315{w} 19c9', '8847{o} 01eb', '13348d{v}', '8a06'
WALL = [W1, W2, WL, WA]
PIECES = [W1, W2, WA, D1, D2, D3, D4, D5, L1, L2, L3, L4, L6, L7]
DEPTH = [D1, D2, D3, D4, D5]
L4P = [L1, L2, BL, AL, CL, L3, L4, BL, AL]
TAIL = [L6, L7, AL, '8907']
LIGHT = lambda n: [CL, '88f7 8a5e{o}', L2, BL, AL] + L4P * n + (TAIL if R.random() < .9 else [])
SINGLE = [BL, AL, CL, '88f7', '88f5', '01da', '01ea', '89d0', '89d6', 'c1c810', '8b06', '8b5e04 81e3ffff0000', '8b0e 81e1ffff0000', '8a7e01', '8a6e02', '31d2', 'f9', 'f8', '90',
          '9c 8f0510f00600', '0fb61e', '8d5301 81e3ffff0000', '6689d3', '8d4c2a03 81e1ffff0000', '86e0', '8915' + d32(0x6F040), '43 81e3ffff0000', '11d8', 'c1e810', '8807', '80c701', '89c8']
SPOIL = ('8b5e', '8b0e', '8d', '43')


def fill(h):
    f = {'w': lambda: d32(0x6F044 + R.randrange(3) * 4), 'v': lambda: d32(R.choice([0x6F05C, 0x6F05C, 0x6F05D])), 't': lambda: d32(0x70000 + R.randrange(0x800)), 'm': lambda: d32(R.choice([0xFFFF0000] * 3 + [R.getrandbits(32)])),
         'n': lambda: '%02x' % R.choice([16, 16, 16, 17, 24, 31, 0xF0]), 'o': lambda: '%02x' % R.choice([0, 1, 1, 2, 7, 12, 14, 15, 0xFC]), 'a': lambda: '%02x' % R.choice([8, 8, 8, 0xF8, 4])}
    while '{' in h:
        i = h.index('{')
        h = h[:i] + f[h[i + 1]]() + h[i + 3:]
    return h.replace(' ', '')


def near(h):
    """another count, constant or register, a prefix, the first instruction again: still harmless"""
    r = R.random()
    if r < .3:
        return R.choice(['90', '3e', '26', '64', 'f8', '42']) + h
    if r < .7:
        for a, c in R.sample([('c1c810', 'c1c80f'), ('c1c810', 'c1c010'), ('01ea', '01da'), ('01da', '01ea'), ('88f5', '88f1'), ('88f7', '88d7'), ('88f7', '88f3'), ('09f0', '31f0'), ('09f5', '01f5'),
                              ('89d6', '89de'), ('89d5', '89c5'), ('8907', '8807'), ('896f', '8957'), ('8aa3', '8a83'), ('8aa3', '8aa1'), ('01da', '29da'), ('8a4e', '8a5e'), ('19c9', '19c1'), ('19c9', '19d2'), ('19c9', '11c9'), ('01eb', '01e9'), ('8847', '8867'), ('0315', '031d')], 23):
            if a in h:
                return h.replace(a, c, 1)
    if r < .8:                      # a count of 0 to 9
        for a in ('c1e8', 'c1ed'):
            if a in h:
                i = h.index(a) + 4
                return h[:i] + '%02x' % R.randrange(10) + h[i + 2:]
    return R.choice(['89d0', '01da', '88f5', '88f7', '01ea', '8a0e']) + h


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
    kind = R.choice([0, 1, 2, 3, 4, 4])     # depth, lighting, a mixture (2, 3), wall pixels
    clean = kind in (0, 1, 4) and R.random() < .6
    turn = DEPTH if kind == 0 else LIGHT(R.choice([0, 1, 3])) if kind == 1 else WALL * R.choice([1, 2, 5]) if kind == 4 else [R.choice(PIECES if R.random() < .6 else SINGLE) for _ in range(R.randrange(3, 16))]
    dst = R.choice([0x84000 + R.randrange(0x800) * 4, 0x71000 + R.randrange(0x6000), 0x78000 + R.randrange(256)])
    src = R.choice([dst, dst + 8, 0x72000 + R.randrange(0x2000)])      # (texels the loop itself writes, too)
    p(f'    movl ${R.randrange(1, 40)}, 0x6f000')
    for a in (0x6F044, 0x6F048, 0x6F04C):       # the wall's step constants: fractions, then steps
        p(f'    movl ${R.getrandbits(32):#x}, {a:#x}')
    for a in (0x6F058, 0x6F05C, 0x6F060, 0x6F064, 0x6F068):
        p(f'    movl ${R.randrange(40)}, {a:#x}')
    p(f'    mov ${src:#x}, %esi; mov ${R.getrandbits(32):#x}, %edx; mov ${dst:#x}, %edi')
    p(f'    mov ${R.getrandbits(32 if R.random() < .5 else 14):#x}, %ebp; mov ${R.getrandbits(16):#x}, %ecx; mov ${R.getrandbits(32):#x}, %eax; mov ${R.getrandbits(16 if kind else 32):#x}, %ebx')
    body, pat, pos = [], [], 0
    for x in turn:
        h = fill(x)
        r = 1 if clean else R.random()
        if r < .06 and x in PIECES:
            h = near(h)
        elif r < .1:
            h += fill(R.choice(SINGLE))
        pre = ''
        if kind in (2, 3) and '13348d' in h:   # (ECX: mostly SBB's 0 or -1, else small)
            pre = R.choice(['19c9', '83e103', '83e1ff 19c9'.replace(' ', '')])
        if kind and not clean:               # (keep the addresses inside)
            if '8aa3' in h or '8a83' in h:
                pre = '81e3ffff0000' if R.random() < .25 or kind > 1 and R.random() < .5 or '88f7' not in ''.join(body[-6:]) else ''
            if h[:4] in ('8a81', '8aa1') or '8aa1' in h:
                pre = '81e1ffff0000' if R.random() < .25 else ''
        if '8aa3' in h and h.endswith(h[h.index('8aa3'):][:12]) and len(h) >= 12 and kind < 2 and h == fill(x)[:len(h) - 8] + h[-8:]:
            pat.append(pos + (len(pre) + h.index('8aa3')) // 2 + 2)
        body.append(pre + h)
        pos += len(pre + h) // 2
    if pat and R.random() < .5:          # the game patches the table's address, then enters the loop
        p(f'    push %ecx; mov ${0x70000 + R.randrange(0x800):#x}, %ecx')
        for o in R.sample(pat, R.randrange(1, len(pat) + 1)):
            p(f'    movl %ecx, lp{L}+{{o}}'.replace('{o}', str(o + (22 if kind else 0))))
        p('    pop %ecx' + '\n    nop' * R.randrange(12))
    ent = R.randrange(len(body)) if R.random() < .4 and not clean and kind in (0, 1, 4) else 0
    p(f'    clc\n    jmp in{L}')
    p(f'    .balign 16\n    .skip {R.randrange(1, 17)}, 0x90')
    p(f'lp{L}:')
    if kind:                             # (the bases run away otherwise)
        by(f'be{d32(src)} bf{d32(dst)} 81e3ffff0000 81e1ffff0000')
    if kind == 4:                        # (ESI: the steps are small; ECX as an index before the first SBB)
        by('31c9')
    for i, h in enumerate(body):
        if i == ent:
            p(f'in{L}:')
        by(h)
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
