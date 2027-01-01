#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Random programs for pairs (rtl/tetrium_pair.svh): 32-bit protected mode, flat; dense simple
instructions with and without dependences, memory operands, partial registers, stack, short and
near branches (loops, so that the predictor learns them), faults (#GP) in the first instruction of
a pair, self-modified immediates and jump targets, an interrupt handler.
Even seeds: a code segment with a base and a limit, and code that runs up to the limit of another one
(segment 20), with taken and not taken jumps beyond it; the #GP goes on in the wide one.
usage: pairgen.py seed > x.s   (tests/pair.sh)"""
import random, sys
R = random.Random(int(sys.argv[1]))
BASE = R.choice([0x10000, 0x20000, 0x2f000, 0xf0000000]) if int(sys.argv[1]) % 2 == 0 else 0
out = []
p = out.append
G = ['%eax', '%ecx', '%edx', '%ebx', '%ebp']
B = ['%al', '%cl', '%dl', '%bl', '%ah', '%ch', '%dh', '%bh']
W = ['%ax', '%cx', '%dx', '%bx', '%bp']
ALU = ['add', 'or', 'and', 'sub', 'xor', 'cmp']
CC = ['o', 'no', 'b', 'ae', 'e', 'ne', 'be', 'a', 's', 'ns', 'p', 'np', 'l', 'ge', 'le', 'g']
lab = 0
g = lambda: R.choice(G)
few = R.random() < .4                     # few registers: many dependences
if few:
    G = R.sample(G, 2)
def imm():
    return R.choice([0, 1, -1, 2, 127, -128, 0x7fffffff, -0x80000000, R.getrandbits(32) - (1 << 31), R.randrange(-128, 128)])
def mem():
    b = R.choice(['%esi', '%edi'])
    return R.choice([f'({b})', f'{R.randrange(-64, 64)}({b})', f'{R.randrange(-400, 400)}({b})', f'0x{0x70000 + R.randrange(4096):x}', '4(%esp)'])
def rider():
    k = R.randrange(9)
    if k < 3: return f'{R.choice(ALU)} {g()}, {g()}'
    if k == 3: return f'{R.choice(ALU)} ${imm()}, {g()}'
    if k == 4: return f'{R.choice(["inc", "dec"])} {g()}'
    if k == 5: return f'test {g()}, {g()}' if R.random() < .7 else f'test ${imm()}, %eax'
    if k == 6: return f'mov ${imm()}, {g()}'
    if k == 7: return '.byte 0x%02x,0x%02x' % (R.choice([0x89, 0x8b, 0x01, 0x03, 0x3b, 0x33]), 0xC0 | R.choice([0, 1, 2, 3, 5]) << 3 | R.choice([0, 1, 2, 3, 5]))
    return f'mov {g()}, {g()}'
def lead():
    k = R.randrange(20)
    if k < 4: return f'mov {mem()}, {g()}'
    if k == 4: return f'mov {g()}, {mem()}'
    if k == 5: return f'{R.choice(ALU + ["adc", "sbb"])} {mem()}, {g()}'
    if k == 6: return f'{R.choice(ALU + ["adc", "sbb"])} {g()}, {mem()}'
    if k == 7: return f'{R.choice(ALU + ["adc", "sbb"])} {R.choice(B)}, {R.choice(B)}'
    if k == 8: return f'movb {mem()}, {R.choice(B)}' if R.random() < .6 else f'movb {R.choice(B)}, {mem()}'
    if k == 9: return f'{R.choice(["shl", "shr", "sar", "rol", "ror", "rcl", "rcr"])} ${R.choice([1, 2, 3, 8, 31, 0])}, {R.choice([g(), g(), R.choice(B)])}'
    if k == 10: return f'push {g()}\n    pop {g()}' if R.random() < .5 else f'push {g()}\n    {rider()}\n    pop {g()}'
    if k == 11: return f'movz{R.choice("bw")}l {mem()}, {g()}'
    if k == 12: return f'movs{"bl"} {R.choice(B)}, {g()}'
    if k == 13: return f'lea {R.randrange(-300, 300)}({g()},{g()},{R.choice([1, 2, 4, 8])}), {g()}'
    if k == 14: return f'{R.choice(["neg", "not"])}{R.choice(["l " + g(), "b " + R.choice(B), "l " + mem()])}'
    if k == 15: return f'{R.choice(["incl", "decl", "incb", "decb"])} {mem()}'
    if k == 16: return f'{R.choice(ALU + ["adc", "sbb"])}{R.choice(["b", "l"])} ${R.randrange(-100, 100)}, {mem()}'
    if k == 17: return f'{R.choice(ALU)} {R.choice(W)}, {R.choice(W)}'
    if k == 18: return R.choice([f'imul {g()}, {g()}', f'xchg {g()}, {g()}', 'cltd', f'set{R.choice(CC)} {R.choice(B)}', 'pushf\n    pop %eax\n    and $0xfff, %eax', 'stc', 'cmc', f'bswap {g()}', 'nop', f'shl %cl, {g()}'])
    return f'mov ${imm()}, {mem().join(["", ""])}'.replace('mov ', 'movl ')
def fault():                                          # #GP at the first instruction of a pair: the handler sets EBP right
    return (f'mov $0x{0x10000 + R.randrange(0xffff):x}, %ebp\n    {R.choice(["add", "mov", "cmp", "sub"])} %fs:(%ebp), %eax\n    {R.choice(["inc %ecx", "add %edx, %ecx", "cmp %edx, %ecx", "mov %edx, %ecx"])}'
            if R.random() < .6 else f'mov $0x{0x10000 + R.randrange(0xffff):x}, %ebp\n    cmpl $5, %fs:(%ebp)\n    jne 7f\n    inc %edx\n7:')
p(f'.set BASE, {BASE}')
p('.code32\n.text\n.globl _start\n_start:')
p(f'''    lgdt gdtr
    ljmp $8, $1f - {BASE}''')
p('''1:  mov $0x10, %eax
    mov %ax, %ds; mov %ax, %es; mov %ax, %gs; mov %ax, %ss
    mov $0x18, %eax; mov %ax, %fs
    mov $0x9fff0, %esp
    cld
    mov $0x60000, %edi; mov $isr - BASE, %eax; mov %eax, %edx; mov $0x00080000, %eax; mov %dx, %ax
    and $0xffff0000, %edx; or $0x8e00, %edx
    mov $256, %ecx
1:  mov %eax, (%edi); mov %edx, 4(%edi); add $8, %edi; loop 1b
    mov $gpf - BASE, %eax; mov %ax, 0x60068; shr $16, %eax; mov %ax, 0x6006e
    lidt idtr
    mov $0x70000, %edi; mov $0x800, %ecx; mov $0x12345, %eax
2:  imul $1103515245, %eax, %eax; add $12345, %eax; mov %eax, (%edi)
    add $4, %edi; dec %ecx; jnz 2b
    xor %ebp, %ebp; xor %ebx, %ebx
    sti''')
for blk in range(R.randrange(20, 30) if BASE else R.randrange(40, 60)):
    lab += 1
    L = lab
    p(f'    movl ${R.randrange(1, 9)}, 0x6f000')
    p(f'    mov $0x{0x70000 + R.randrange(400, 7000):x}, %esi\n    mov $0x{0x70000 + R.randrange(400, 7000):x}, %edi')
    p('    .byte ' + ','.join(['0x90'] * R.randrange(1, 9)))
    p(f'top{L}:')
    n = R.randrange(4, 40)
    fwd = []
    for i in range(n):
        for t in [t for t in fwd if t[1] == i]:
            p(f'{t[0]}:'); fwd.remove(t)
        r = R.random()
        if r < .42: p('    ' + rider())
        elif r < .80: p('    ' + lead())
        elif r < .96:
            lab += 1
            t = f'l{lab}'
            near = R.random() < .3
            if R.random() < .8: p('    ' + R.choice([lambda: f'cmp {g()}, {g()}', lambda: f'cmpl ${R.randrange(-9, 9)}, {g()}', lambda: f'test {g()}, {g()}', lambda: f'dec {g()}', lambda: f'cmpb {R.choice(B)}, {R.choice(B)}', lambda: f'cmp {mem()}, {g()}', lambda: f'and ${R.randrange(9)}, {g()}', lambda: f'testb $1, {mem()}', lambda: f'neg {g()}'])())
            c = R.choice(CC)
            p(f'    .byte 0x0f,0x{0x80 + CC.index(c):02x}\n    .long {t} - . - 4' if near else f'    j{c} {t}')
            fwd.append((t, i + R.randrange(1, 4) if i + 4 < n else n))
        elif r < .98: p('    ' + fault())
        else:                                         # patch the immediate of a later instruction, then jump
            lab += 1
            p(f'    mov %al, m{lab}+1\n    jmp n{lab}\n    nop\nn{lab}: inc %ecx\nm{lab}: mov $5, %edx')
    for t in fwd: p(f'{t[0]}:')
    e = R.randrange(4)
    if e == 0: p('    pushf; pop 0x6f010')
    elif e == 1: p(f'    call s{L}\n    jmp f{L}\ns{L}: add %eax, %ebx\n    ret\nf{L}:')
    # a taken Jcc whose target changes every turn: the predictor's target is the old one
    if L % 2: p(f'    xorb $3, j{L}+1\n    jmp k{L}\nk{L}: nop\n    test %esp, %esp\nj{L}: .byte 0x75, 1\n    inc %eax\n    inc %ebx\n    inc %ecx')
    p(f'    decl 0x6f000\n    jnz top{L}')
def limits():
    for v in range(R.randrange(2, 5)):
        n = R.randrange(24, 90)
        far = R.random() < .5                 # the limit a page later: only the long jumps are beyond it
        p(f'''    jmp lim{v}
    .balign 4096, 0x90
    .space {4096 - n - 7}, 0x90
lim{v}a: ljmp $0x20, $1f - BASE
1:''')
        fwd = []
        for i in range(n // 2 + 8):
            r = R.random()
            if r < .5: p('    ' + rider())
            elif r < .72: p('    ' + lead())
            else:
                c = R.choice(CC)
                p(f'    .byte 0x0f,0x{0x80 + CC.index(c):02x}\n    .long end{v} - . - 4' if R.random() < (.7 if far else .3) else f'    j{c} lx{v}_{i}')
                if '.byte' not in out[-1]: fwd.append((f'lx{v}_{i}', i + R.randrange(1, 9)))
            for t in [t for t in fwd if t[1] <= i]: p(t[0] + ':'); fwd.remove(t)
        for t in fwd: p(t[0] + ':')
        p(f'''    .space {4200 if far else 90}, 0x90
end{v}: nop
    decl 0x6f000
    jnz lim{v}a
    jmp out{v}
lim{v}: movl ${R.randrange(3, 9)}, 0x6f000
    mov $0x{0x70000 + R.randrange(400, 7000):x}, %esi; mov $0x{0x70000 + R.randrange(400, 7000):x}, %edi
    mov $lim{v}a + {n + 7 - (0 if far else 4096)} - BASE, %eax; shr $12, %eax
    mov %ax, gdt+0x20; shr $16, %eax; or $0xc0, %al; mov %al, gdt+0x26
    jmp lim{v}a
out{v}: nop''')
if BASE: limits()
p('''    cli
    hlt
    jmp .
isr: push %eax; push %edx
    incl 0x6f100
    pushf; pop %eax; mov %eax, 0x6f104
    pop %edx; pop %eax
isrx: iret
gpf: incl 0x6f108
    cmpw $0x20, 8(%esp)
    jne 1f
    movl $8, 8(%esp)
    incl 0x6f10c
    add $4, %esp
    iret
1:  cmpl $isrx - BASE, 4(%esp)      # the interrupt came just past the limit: its IRET faults
    jne 1f
    movl $8, 20(%esp)
1:  and $0xfff, %ebp
    add $4, %esp
    iret
idtr: .word 0x7ff
    .long 0x60000
gdtr: .word 39
    .long gdt
    .balign 8
gdt: .quad 0''')
b = (BASE >> 24 << 56) | (BASE & 0xffffff) << 16
p(f'    .quad 0x{(0x00cf9b000000ffff if not BASE else 0x00c09b0000000000 | (0xffff if BASE < 1 << 31 else 0) | (0 if BASE < 1 << 31 else 0xf << 48 | 0xffff)) | b:x}, 0x00cf93000000ffff, 0x004093070000ffff, 0x{0x00c09b0000000000 | b:x}')
print('\n'.join(out))
