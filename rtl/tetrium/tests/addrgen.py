#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Random programs for the late base (rtl/tetrium_agu.sv): 32-bit protected mode, flat; registers
loaded or computed right before they are used as an address, in every addressing form, with cache
misses, store forwarding, partial registers, segments that are not flat, page faults, an interrupt
handler.  Odd seeds run with paging on.   usage: addrgen.py seed > x.s   (tests/addr.sh)"""
import random, sys
seed = int(sys.argv[1]); R = random.Random(seed); PG = seed & 1
p = print
N = ['a', 'c', 'd', 'b']                                    # registers with byte parts
A = ['eax', 'ecx', 'edx', 'ebx', 'ebp', 'esi', 'edi']       # each holds 0 .. 1FFF between the items
T, D = 0x70000, 0x7c000                                     # table of values 0 .. 1FFC / scratch for stores
lab = 0
reg = lambda: R.choice(A)
lo = lambda r: '%' + r[1] + 'l'
def ea(x, base=T, y=None):
    """an address made with register x"""
    y = y or reg(); d = base + R.randrange(-64, 256) * R.choice([1, 4])
    f = [f'{d}(%{x})'] * 5 + [f'{d}(%{x},%{y})', f'{d}(%{y},%{x})', f'{d}(%{y},%{x})', f'{d}(%{x},%{x})', f'{d}(%{x},%{y},2)', f'{d}(%{y},%{x},2)', f'{d}(,%{x},4)']
    return R.choice(f)
def seg():
    return R.choice([''] * 12 + ['%es:', '%ss:', '%cs:', '%ds:'])
def make(x):
    """instructions that leave a small value in x, the last one writing it"""
    y, z = reg(), reg(); b = x[1] in 'acdb' and x[2] == 'x'; yb = y[1] in 'acdb' and y[2] == 'x'
    k = R.randrange(26)
    if k < 6: return [f'mov {seg()}{ea(y)}, %{x}' if R.random() < .5 else f'mov {T + R.randrange(0x7000)}(%{y}), %{x}', f'and $0x1fff, %{x}'][:1 if R.random() < .8 else 2], 1
    if k == 6: return [f'mov {ea(y)}, %{x[1:]}'], 1
    if k == 7 and b: return [f'mov {ea(y)}, {lo(x)}'], 0
    if k == 8: return [f'movzbl {ea(y)}, %{x}'], 0
    if k == 9: return [f'movzwl {ea(y)}, %{x}'], 1
    if k == 10: return [f'{R.choice(["add", "xor", "or", "sub", "and"])} {ea(y)}, %{x}'], 1
    if k == 11: return [f'{R.choice(["xor", "or", "sub", "and", "adc", "sbb", "add"])} %{y}, %{x}'], 1
    if k == 12: return [f'and $0x{R.randrange(1, 0x2000):x}, %{x}'], 0
    if k == 13: return [f'{R.choice(["shr", "sar"])} ${R.randrange(1, 12)}, %{x}'], 0
    if k == 14: return [f'shl ${R.randrange(1, 4)}, %{x}'], 1
    if k == 15: return [f'imul ${R.randrange(1, 5)}, %{y}, %{x}'], 1
    if k == 16 and yb: return [f'movzbl {lo(y)}, %{x}'], 0
    if k == 17 and b and yb: return [f'{R.choice(["mov", "xor", "add", "and"])} {lo(y)}, {lo(x)}'], 0
    if k == 18 and b: return [f'mov {ea(y)}, %{x[1]}h'], 1
    if k == 19: return [f'neg %{x}'] if R.random() < .5 else [f'not %{x}', f'not %{x}'], 1
    if k == 20: return [f'push %{y}', f'pop %{x}'], 1
    if k == 21: return [f'mov %{y}, {ea(z, D)}', f'mov {D + R.randrange(0x100)}(%{z}), %{x}', f'and $0x1ffc, %{x}'], 0
    if k == 22: return [f'movl $0x{R.randrange(0x2000):x}, {T + 0x6000}', f'mov {T + 0x6000}, %{x}'], 0
    if k == 23: return [f'lea {R.randrange(-50, 200)}(%{y}), %{x}'], 1
    if k == 24: return [f'{R.choice(["shld", "shrd"])} ${R.randrange(1, 4)}, %{y}, %{x}'], 1
    if k == 25 and y != x: return [f'xchg %{y}, %{x}'], 1
    return [f'mov {T + 4 * R.randrange(0x600)}(,%{y},4), %{x}'], 1
def use(x):
    s = seg(); k = R.randrange(20); v = reg(); q = '%' + v; e = ea(x)
    if k < 7: return [f'mov {s}{e}, {q}'], v
    if k == 7: return [f'movzbl {s}{e}, {q}'], v
    if k == 8: return [f'add {s}{e}, {q}'], v
    if k == 9: return [f'mov {q}, {ea(x, D)}'], None
    if k == 10: return [f'mov {lo(v) if v[2] == "x" and v[1] in "acdb" else q}, {ea(x, D)}'], None
    if k == 11: return [f'{R.choice(["add", "xor", "sub"])} {q}, {ea(x, D)}'], None
    if k == 12: return [f'incl {ea(x, D)}', f'cmpb $5, {e}'], None
    if k == 13: return [f'push {e}', f'pop {q}'], v
    if k == 14: return [f'lea {e}, {q}', f'sub $0x{T:x}, {q}'], v
    if k == 15: return [f'btl {q}, {e}'], None
    if k == 16: return [f'flds {e}', f'fstps {D + 0x3000}'], None
    if k == 17: return [f'cmp {s}{e}, {q}', 'setb %al'], None
    if k == 18: return [f'xchg {q}, {ea(x, D)}'], v
    return [f'mov %fs:{R.randrange(256)}(%{x}), {q}'], v
def filler(x):
    r = R.choice([a for a in A if a != x])
    return R.choice([f'inc %{r}', f'mov %{r}, %{r}', 'nop', f'mov {T + 4 * R.randrange(0x1000)}, %{r}', f'test %{r}, %{r}', f'xor %{r}, %{r}', 'cld', f'imul $3, %{r}, %{r}', f'imul $3, %{r}, %{r}', f'incl {D + 0x2f00}', f'shr %cl, %{r}'])
p('''.code32
.text
.globl _start
_start:
    lgdt gdtr
    ljmp $8, $1f
1:  mov $0x10, %eax
    mov %ax, %ds; mov %ax, %es; mov %ax, %gs; mov %ax, %ss
    mov $0x18, %eax; mov %ax, %fs
    mov $0x9fff0, %esp
    cld
    mov $0x60000, %edi; mov $isr, %eax; mov %eax, %edx; mov $0x00080000, %eax; mov %dx, %ax
    and $0xffff0000, %edx; or $0x8e00, %edx
    mov $256, %ecx
1:  mov %eax, (%edi); mov %edx, 4(%edi); add $8, %edi; loop 1b
    mov $pgf, %eax; mov %ax, 0x60070; shr $16, %eax; mov %ax, 0x60076
    mov $gpf, %eax; mov %ax, 0x60068; shr $16, %eax; mov %ax, 0x6006e
    lidt idtr
    fninit
    mov $0x70000, %edi; mov $0x800, %ecx; mov $0x12345, %eax
2:  imul $1103515245, %eax, %eax; add $12345, %eax; mov %eax, %edx; shr $7, %edx; and $0x1ffc, %edx; mov %edx, (%edi)
    add $4, %edi; dec %ecx; jnz 2b
    mov $0x72000, %edi; mov $0x5400, %ecx; xor %eax, %eax; rep stosl''')
if PG:
    p('''    mov $0x50000, %edi; mov $0x400, %ecx; mov $0x51007, %eax; rep stosl
    mov $0x51000, %edi; mov $7, %eax
3:  mov %eax, (%edi); add $4, %edi; add $0x1000, %eax; cmp $0x52000, %edi; jb 3b
    mov $0x50000, %eax; mov %eax, %cr3; mov %cr0, %eax; or $0x80000000, %eax; mov %eax, %cr0; jmp 4f
4:''')
for i, a in enumerate(A): p(f'    mov ${R.randrange(0x2000)}, %{a}')
p('    sti')
for blk in range(40):
    lab += 1; L = lab; flat = True
    p(f'    movl ${R.randrange(4, 14)}, 0x6f000\n    movl $end{L}, 0x6f200\ntop{L}:')
    for i in range(R.randrange(4, 14)):
        x = reg(); r = R.random()
        if r < .03:
            s = R.choice(['ds', 'es', 'ss']); sel = 0x10 if s == 'ss' else R.choice([0x10, 0x20, 0x28])
            sr = R.choice(['eax', 'ecx', 'edx']); p(f'    mov ${sel}, %{sr}; mov %{sr[1:]}, %{s}')
        if PG and r > .95:
            p(f'    andl $~1, 0x{0x51000 + 4 * R.choice([0x70, 0x71, 0x72, 0x7c, 0x7d]):x}; mov %cr3, %eax; mov %eax, %cr3; mov $0x{R.randrange(0x2000):x}, %eax')
        if R.random() < .05:                                  # around the end of the address space: #GP if beyond it
            o = R.randrange(1, 9); d = R.choice([0, 0, -8, 4]); q = reg()
            p(f'    mov ${-o - d}, %{q}; mov %{q}, 0x6f300; ' + R.choice([f'mov 0x6f300, %{x}', f'mov %{q}, %{x}; xor $0, %{x}', f'mov 0x6f300, %{x}; nop']))
            p(f'    {R.choice(["movb", "movw", "movl", "movl", "addl"])} $5, {d}(%{x})' if PG and R.random() < .3 else f'    {R.choice(["mov", "movzbl", "movzwl", "cmp"])} {d}(%{x}), %{q}')
        m, wide = make(x)
        u, v = use(x)
        if wide and any(str(k) in ' '.join(u) for k in range(D - 256, D + 1024)): m.append(f'and $0x1fff, %{x}')
        if any(str(k) in ' '.join(m + u) for k in range(D - 256, D + 1024)):          # stores stay in the scratch area
            for r_ in A: p(f'    and $0x1fff, %{r_}')
        for z in m: p('    ' + z)
        for z in range(R.choice([0, 0, 0, 0, 1, 1, 2])): p('    ' + filler(x))
        for z in u: p('    ' + z)
        for r_ in {x, v} - {None}: p(f'    and $0x1fff, %{r_}')
        for r_ in A:
            if r_ != x and r_ != v and R.random() < .15: p(f'    and $0x1fff, %{r_}')
    p(f'end{L}: mov $0x9fff0, %esp')
    for r_ in A: p(f'    and $0x1fff, %{r_}')
    p(f'    mov $0x10, %eax; mov %ax, %ds; mov %ax, %es; mov $0x{R.randrange(0x2000):x}, %eax\n    decl 0x6f000\n    jnz top{L}')
p('''    cli
    hlt
    jmp .
isr: push %eax; push %edx; push %ds
    mov $0x10, %eax; mov %ax, %ds
    incl 0x6f100
    pop %ds; pop %edx; pop %eax
    iret
gpf: mov $0x10, %eax; mov %ax, %ds; incl 0x6f108
    mov 0x6f200, %eax; mov %eax, 4(%esp); add $4, %esp
    iret
pgf: push %eax; push %ds; mov $0x10, %eax; mov %ax, %ds
    mov %cr2, %eax; shr $12, %eax; and $0x3ff, %eax; orl $1, 0x51000(,%eax,4)
    incl 0x6f10c
    pop %ds; pop %eax
    add $4, %esp
    iret
idtr: .word 0x7ff
    .long 0x60000
gdtr: .word 47
    .long gdt
    .balign 8
gdt: .quad 0, 0x00cf9b000000ffff, 0x00cf93000000ffff, 0x004093070000ffff, 0x00cf93001000ffff, 0x004d93000000ffff''')
