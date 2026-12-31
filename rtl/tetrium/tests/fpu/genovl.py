#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Dense x87 sequences for the overlapped FADD / FSUB / FMUL (tests/fpu.sh overlap): back-to-back register and
memory arithmetic, FXCH, loads, compares, stores and moves with dependences at every distance, mostly ordinary
operands (close ones too: cancellation, exact zeros, borrows), some zeros and special values, every precision and
rounding, exceptions masked (a few programs: some unmasked, errors by #MF).  Idle gaps let the testbench compare
the whole x87 state.
    python3 tests/fpu/genovl.py [seed] > x.s        (real mode .COM, lockstep with the DX build)"""
import random
import struct
import sys

seed = int(sys.argv[1]) if len(sys.argv) > 1 else 1
r = random.Random(seed)
special = r.random() < 0.25
unmask = seed % 8 == 7
NS = 24
CWS = [0x037F, 0x027F, 0x007F, 0x077F, 0x0B7F, 0x0F7F, 0x0E7F, 0x047F, 0x007F, 0x027F]
if unmask:
    CWS += [0x0360, 0x027E, 0x005F, 0x037B]
o = []
w = o.append
w('.intel_syntax noprefix\n.code16\n.org 0x100\nstart:')
if unmask:
    w('    cli\n    xor ax, ax\n    mov es, ax\n    mov word ptr es:[64], offset hfe\n    mov word ptr es:[66], cs')
    w('    push cs\n    pop es\n    mov eax, cr0\n    or eax, 0x20\n    mov cr0, eax')
w('    fninit')
d = 0


def val():
    k = r.random()
    if k < 0.08:
        return 0.0 if r.random() < 0.7 else -0.0
    if special and k < 0.16:
        return r.choice([float('inf'), float('-inf'), float('nan'), 1e-42, 1e-310, 1e300, 3e38, 1e-38])
    if k < 0.5:
        return r.choice([1, -1]) * (1 + r.choice([0, 2, 3, 5, 64]) * 2.0 ** -r.choice([1, 2, 5, 22, 23])) * 2.0 ** r.randint(-2, 2)
    return r.uniform(-1, 1) * 2.0 ** r.randint(-12, 12)


def f32(v):
    try:
        return struct.pack('<f', v)
    except OverflowError:
        return struct.pack('<f', 1.5)


def mem(pre, n=None):
    s = r.randrange(NS)
    return '%s ptr ds:[%s+%d]' % (('dword', 'tab32', 4 * s) if pre == 32 else ('qword', 'tab64', 8 * s))


def fill():
    global d
    while d < r.randint(3, 6):
        w('    fld ' + mem(r.choice([32, 32, 64])))
        d += 1


AR = ['fadd', 'fsub', 'fsubr', 'fmul', 'fmul', 'fadd']
nc = 0
for blk in range(150):
    if blk % 12 == 0:
        w('    fldcw word ptr ds:[cws+%d]' % (2 * r.randrange(len(CWS))))
    fill()
    mix = r.choice([(6, 3, 1, 1, 1, 1, 1), (5, 5, 0, 0, 0, 0, 0), (3, 1, 3, 1, 1, 1, 1), (8, 1, 1, 2, 0, 0, 1), (3, 3, 3, 0, 2, 2, 0)])
    for _ in range(r.randint(3, 22)):
        k = r.choices(range(7), mix)[0]
        i = r.randint(1, max(1, d - 1))
        if d < 2:
            k = 2
        if k == 0:
            a = r.choice(AR)
            f = r.random()
            if f < 0.25:
                w('    %s %s' % (a, mem(r.choice([32, 32, 64]))))
            elif f < 0.55:
                w('    %s st, st(%d)' % (a, r.choice([i, i, 0]) if r.random() < 0.9 else r.randint(0, 7)))
            elif f < 0.75 or d < 3:
                w('    %s st(%d), st' % (a, i))
            else:
                w('    %sp st(%d), st' % (a, i))
                d -= 1
        elif k == 1:
            w('    fxch st(%d)' % i)
        elif k == 2:
            if d < 7 or r.random() < 0.03:
                w('    fld ' + (mem(r.choice([32, 32, 64])) if r.random() < 0.7 or d == 0 else 'st(%d)' % r.randint(0, d - 1)))
                d = min(d + 1, 8)
        elif k == 3:
            f = r.random()
            if f < 0.5 or d < 4:
                w('    fcom ' + (mem(32) if f < 0.2 else 'st(%d)' % i))
            elif f < 0.8:
                w('    fcomp st(%d)' % i)
                d -= 1
            else:
                w('    fcompp')
                d -= 2
            if r.random() < 0.4:
                w('    fnstsw ax\n    mov word ptr ds:[sws], ax')
        elif k == 4:
            f = r.random()
            if f < 0.4 or d < 3:
                w('    fst ' + mem(r.choice([32, 64])))
            else:
                w('    fstp ' + mem(r.choice([32, 32, 64])))
                d -= 1
        elif k == 5:
            f = r.random()
            if f < 0.3 or d < 3:
                w('    fst st(%d)' % i)
            elif f < 0.6:
                w('    fstp st(%d)' % r.randint(0, i))
                d -= 1
            else:
                w('    ' + r.choice(['fchs', 'fabs']))
        else:
            f = r.randrange(7)
            if f == 0:
                w('    fdiv st, st(%d)' % i)
            elif f == 1 and d < 7:
                w('    fild word ptr ds:[ints+%d]' % (2 * r.randrange(8)))
                d += 1
            elif f == 2:
                w('    fist word ptr ds:[outi+%d]' % (2 * r.randrange(8)))
            elif f == 3 and d < 7:
                w('    ' + r.choice(['fld1', 'fldz', 'fldpi']))
                d += 1
            elif f == 4:
                w('    fiadd word ptr ds:[ints+%d]' % (2 * r.randrange(8)))
            elif f == 5:
                w('    ' + r.choice(['frndint', 'ftst', 'fxam', 'fsqrt']))
            else:
                w('    fnstsw ax')
        if r.random() < 0.12:
            w('    ' + r.choice(['inc cx', 'nop', 'add bx, 3', 'mov dx, bx', 'xor si, cx']))
    if r.random() < 0.7:            # an idle gap: the state is compared
        nc += 1
        w('    mov cx, %d\n1:  dec cx\n    jnz 1b' % r.choice([8, 30]))
    if r.random() < 0.15:
        w('    fninit\n    fldcw word ptr ds:[cws+%d]' % (2 * r.randrange(len(CWS))))
        d = 0
    if r.random() < 0.5:            # fresh operands
        for _ in range(2):
            s = r.randrange(NS)
            w('    mov dword ptr ds:[tab32+%d], 0x%08x' % (4 * s, struct.unpack('<I', f32(val()))[0]))
w('    fwait\n    fnstsw ax\n    hlt')
if unmask:
    w('hfe: push ax\n    fnstsw ax\n    mov word ptr ds:[sws+2], ax\n    fnclex\n    pop ax\n    iret')
w('.balign 16\ncws: .word ' + ','.join('0x%04x' % c for c in CWS))
w('sws: .word 0,0,0\nints: .word 1,2,-3,0,100,-32768,77,5\nouti: .space 16\n.balign 8')
w('tab32: .long ' + ','.join('0x%08x' % struct.unpack('<I', f32(val()))[0] for _ in range(NS)))
w('tab64: .quad ' + ','.join('0x%016x' % struct.unpack('<Q', struct.pack('<d', val()))[0] for _ in range(NS)))
print('\n'.join(o))
