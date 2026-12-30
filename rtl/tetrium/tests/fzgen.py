#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Random programs around the fused texture pixels (rtl/tetrium_decode.sv): 32-bit protected mode,
flat; the four pixel forms in runs of random length, alignment and displacement, entered in the
middle, with near misses, prefixes, overlapping source / destination, and an interrupt handler.
usage: fzgen.py seed > x.s   (tests/fz.sh)"""
import random, sys
R = random.Random(int(sys.argv[1]))
out = []
p = out.append
lab = 0


def by(h):
    p('    .byte ' + ','.join('0x' + h[i:i + 2] for i in range(0, len(h), 2)))


def d32(v):
    return (v & 0xFFFFFFFF).to_bytes(4, 'little').hex()


def pixel(k, d):
    s8 = '8847' + f'{d & 255:02x}' if -128 <= d < 128 else '8887' + d32(d)
    if k == 0:
        return '01ca8a041e89d38a00c1eb198887' + d32(d)
    if k == 1:
        return '8a041e03d18a008bdac1eb198887' + d32(d)
    if k == 2:
        return '8a041e0fa4cb168a000fa4cb06' + s8 + '21eb01d1'
    return '8a041e0fa4cb160fa4cb068a0023dd03ca' + s8


def near(h):
    b = bytearray.fromhex(h)
    i = R.randrange(len(b))
    # a harmless change: another shift count, displacement, or register field of a mov / add
    c = [j for j in range(len(b)) if (b[j] in (0x16, 0x06, 0x19))]
    if c and R.random() < .8:
        i = R.choice(c)
        b[i] = R.randrange(1, 32)
        return b.hex()
    return R.choice(['90', '26', '3e', '64']) + h if R.random() < .5 else (h[:4] if h[:4] == '01ca' else h[:6]) + h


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
for blk in range(R.randrange(50, 70)):
    kind = R.randrange(4)
    col = kind < 2
    p(f'    movl ${R.randrange(1, 5)}, 0x6f000')
    lab += 1
    L = lab
    p(f'top{L}:')
    # (alias: the pixels are written into the few texels they are read from)
    alias = R.random() < .3
    src = 0x70000 + R.randrange(0x8000)
    p(f'    mov ${src:#x}, %esi')
    p(f'    mov ${0x80000 + (R.randrange(0x40) << 8) + R.randrange(256):#x}, %eax')
    dst = R.choice([0x84000 + R.randrange(0x3000), 0x71000 + R.randrange(0x7000), 0x80000 + R.randrange(0x3000)])
    if alias:
        dst = src + R.randrange(16)
    p(f'    mov ${dst:#x}, %edi')
    p(f'    mov ${R.getrandbits(32):#x}, %edx')
    p(f'    mov ${R.getrandbits(32) if R.random() < .7 else R.getrandbits(20):#x}, %ecx')
    p(f'    mov ${7 if alias else R.choice([0xfff, 0xffff & R.getrandbits(16), 0x3f, 0]):#x}, %ebp')
    p(f'    mov ${R.randrange(4096):#x}, %ebx')
    if R.random() < .3:
        p('    ' + R.choice(['std', 'stc', 'cmp %eax, %edx', 'mov 0x70010, %edx', 'mov 0x70014, %ecx', 'mov 0x70018, %dl',
                            'mov 0x7001c, %al', 'add $7, %ecx', 'inc %edx', 'lea 5(%ecx), %ecx', 'mov %ecx, %edx', 'add %ecx, %edx',
                            'and $0xfff, %ebx\n    and $0xff, %ebx', 'movb $5, %ch', 'imul %ecx, %edx', 'xadd %ecx, %edx']))
    n = R.choice([1, 2, 3, 5, 8, 20, 40])
    if R.random() < .5:
        p(f'    jmp in{L}')
        by('cc' * R.randrange(1, 9))
    else:
        by('90' * R.randrange(1, 9))
    ent = R.randrange(n)
    d = R.choice([0, 100, -60, 0x1000, -0x500])
    st = R.choice([1, -1, 80, -80, 4, 320])
    if alias:
        d, st = 0, R.choice([0, 0, 1, -1])
    for i in range(n):
        if i == ent:
            p(f'in{L}:')
        x = pixel(kind if R.random() < .97 else R.randrange(2) + (0 if col else 2), d)
        r = R.random()
        if r < .04:
            x = near(x)
        elif r < .08:
            x += R.choice(['9c5a5289f8', '9c5b', '31c0', '40', '90', '9090', '25ffffff00' if 0 else '43', '66f7c10100', '0fb6db', '8d1c0b' if 0 else '01db'])
            if x.endswith('9c5a5289f8'):
                x = x[:-10] + '9c5a'                       # pushf; pop edx
            elif x.endswith('31c0'):
                x = x[:-4] + 'b000'                       # mov al, 0
            elif x.endswith('01db') or x.endswith('43') or x.endswith('9c5b'):
                x += '81e3ff0f0000'
        by(x)
        if x.endswith('40'):
            pass
        d += st
        d = max(-0x2000, min(0x2000, d))
    e = R.randrange(5)
    if e == 0:
        p('    pushf; pop 0x6f010')
    elif e == 1:
        p(f'    jc f{L}\n    inc %ebx\nf{L}:')
    elif e == 2:
        p(f'    call s{L}\n    jmp f{L}\ns{L}: ret\nf{L}:')
    elif e == 3:
        p('    add %ebx, 0x6f014; mov %ecx, 0x6f018; mov %edx, 0x6f01c; mov %eax, 0x6f020')
    p('    cld')
    p(f'    decl 0x6f000\n    jnz top{L}')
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
