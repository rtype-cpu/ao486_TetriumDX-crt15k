#!/usr/bin/env python3
"""Assembler for the drawing unit's step engine (rtl/soc/draw_step.sv).

A program is a list of blocks. Each block is a straight run of instructions that ends with a
branch, a stop or nothing; the assembler reorders a block to hide the waits (D is ready two
instructions later, a load after about three, a product after four, a quotient after 34) and
fills the two places after a branch, which are always executed."""
OPS = {n: i for i, n in enumerate("nop add sub min max and pk pkb sr12 sr16 clt ld st mul mulu div out br stop".split())}
RES = dict(M=0, PL=1, PM=2, PH=3, Q=4)
B8, H16, W32, H16I = 0, 1, 2, 3

class Block:
    def __init__(s, name): s.name, s.ins = name, []

class Prog:
    def __init__(s): s.blocks, s.R, s.K = [], {}, {}
    def r(s, *n):
        for x in n: s.R.setdefault(x, len(s.R))
        assert len(set(s.R.values())) <= 32, s.R
    def k(s, *n):
        for x in n: s.K.setdefault(x, len(s.K))
        assert len(set(s.K.values())) <= 32, s.K
    def alias(s, **names):                    # other names for registers
        for n, o in names.items():
            t = s.R if o in s.R else s.K
            assert n not in s.R and n not in s.K, n
            t[n] = t[o]
    def label(s, n): s.blocks.append(Block(n))
    def __getattr__(s, op):
        if op not in OPS and op != 'cltg': raise AttributeError(op)
        return lambda *a, **k: s.blocks[-1].ins.append((op, a, k.get('when')))

    # -- one instruction: what it reads and writes, its bits
    def info(s, i):
        op, a, w = i; rd, wr = [], []
        def B(x):
            if isinstance(x, str):
                if x in RES: rd.append('#' + ('P' if x[0] == 'P' else x))
                elif x in s.R: rd.append(x)
                elif x not in s.K and not x.startswith('@'): raise KeyError(x)
        if op in ('add', 'sub', 'min', 'max', 'and', 'pk', 'pkb', 'sr12', 'sr16'): wr = [a[0]]; rd = [a[1]]; B(a[2])
        elif op in ('clt', 'cltg'): rd = [a[0]]; B(a[1]); wr = ['#F' if op == 'clt' else '#G']
        elif op == 'ld': rd = [a[1]]; B(a[2]); wr = ['#M']         # ld stream|size, A, B
        elif op == 'st': rd = [a[1]]; B(a[2]); wr = ['#S']         # st stream|size, address, data
        elif op in ('mul', 'mulu'): rd = [a[0]]; B(a[1]); wr = ['#P']
        elif op == 'div': rd = [a[0]]; B(a[1]); wr = ['#Q']
        elif op == 'out': rd = [a[1]]; B(a[2]); wr = ['#O']
        if w is not None:
            rd.append('#G' if w == 'G' else '#F')
            if op not in ('st', 'out', 'br'): rd += wr             # keeps the old value
        for x in rd + wr: assert x[0] == '#' or x in s.R, x
        return rd, wr
    def bits(s, i, labels):
        op, a, w = i; D = A = 0; b = 0
        def B(x):
            if isinstance(x, int): assert -4096 <= x < 4096, x; return 3 << 13 | x & 0x1FFF
            if x in RES: return 2 << 13 | RES[x] << 8
            if x in s.K: return 1 << 13 | s.K[x] << 8
            if x.startswith('@'): return 3 << 13 | labels[x[1:]]
            return s.R[x] << 8
        if op in ('add', 'sub', 'min', 'max', 'and', 'pk', 'pkb', 'sr12', 'sr16'): D, A, b = s.R[a[0]], s.R[a[1]], B(a[2])
        elif op in ('clt', 'cltg', 'mul', 'mulu', 'div'): D, A, b = op == 'cltg', s.R[a[0]], B(a[1])
        if op == 'cltg': op = 'clt'
        elif op in ('ld', 'st', 'out'): D, A, b = a[0], s.R[a[1]], B(a[2])
        elif op == 'br': b = B('@' + a[0])
        return OPS[op] << 27 | {None: 0, 'G': 1, False: 2, True: 3}[w] << 25 | D << 20 | A << 15 | b
    SLOW = {'tan': 26, 'tdist': 16}              # loads (by base) that often go to the memory
    LAT = {'#F': 1, '#G': 1, '#M': 3, '#P': 3, '#Q': 34, '#S': 1, '#O': 1}

    def schedule(s, ins):
        end = ins.pop() if ins and ins[-1][0] in ('br', 'stop') else None
        n = len(ins); I = [s.info(i) for i in ins]; dep = [dict() for _ in ins]
        for j in range(n):
            for i in range(j):
                ri, wi = I[i]; rj, wj = I[j]; d = None
                for x in wi:
                    if x in rj: d = max(d or 0, s.SLOW.get(ins[i][1][-1] if ins[i][1][1:2] != ('tan',) else 'tan', 3) if x == '#M' else s.LAT.get(x, 2))
                    if x in wj: d = max(d or 0, 1)
                for x in ri:
                    if x in wj: d = max(d or 0, 1 if x[0] == '#' and x not in ('#F', '#G') else 0 if x not in ('#F', '#G') else 1, 1)
                if d is not None: dep[j][i] = d
        # a result's readers stay between its own producer and the next one (deps above do that)
        need = [0] * n
        for i in reversed(range(n)):
            need[i] = 1 + max([need[j] - 1 + dep[j][i] for j in range(n) if i in dep[j]], default=0)
        at, out, t = {}, [], 0
        g = [j for j in range(n) if ins[j][0] == 'cltg']           # the loop's test: as early as possible
        loopv = {i for j in g for i, d in dep[j].items() if d > 1}
        while len(at) < n:
            rdy = [j for j in range(n) if j not in at and all(i in at and at[i] + d <= t for i, d in dep[j].items())]
            hard = lambda j: all(i in at and (at[i] + d <= t or I[i][1][0] in ('#M', '#P', '#Q')) for i, d in dep[j].items())
            if not rdy:                    # the engine waits for M, P, Q itself; only D needs a gap
                w = [j for j in range(n) if j not in at and hard(j)]
                if w: j = max(w, key=lambda j: need[j]); at[j] = t; out.append(ins[j]); t += 1; continue
                out.append(('nop', (), None)); t += 1; continue
            j = max(rdy, key=lambda j: (ins[j][0] == 'cltg' or j in loopv, need[j], -j)); at[j] = t; out.append(ins[j]); t += 1
        if end:
            if end[0] == 'br':
                fl = [k for k, i in enumerate(out) if s.info(end)[0][-1] in s.info(i)[1]] if end[2] is not None else []
                k = len(out) - 2
                if end[2] is not None and fl: k = max(k, fl[-1] + 1)
                k = max(k, 0); out.insert(k, end)
                while len(out) < k + 3: out.append(('nop', (), None))
            else: out.append(end)
        return out
    def assemble(s):
        lab, out = {}, []
        code = [s.schedule(list(b.ins)) for b in s.blocks]
        first = {b.name: c[0] for b, c in zip(s.blocks, code)}
        for c in code:                        # the last place after a branch: nothing the target reads at once
            if len(c) >= 3 and c[-3][0] == 'br':
                (r1, w1), (r2, w2) = s.info(c[-2]), s.info(c[-1])
                if w2 and w2[0] in s.info(first[c[-3][1][0]])[0]:
                    assert not set(w1) & set(r2 + w2) and not set(w2) & set(r1), c[-3:]
                    c[-2], c[-1] = c[-1], c[-2]
        for b, c in zip(s.blocks, code): lab[b.name] = len(out); out += c
        for n, i in enumerate(out):          # D of a block's last instruction, read by the next one's first
            nx = [n + 1] if n + 1 < len(out) else []
            if n >= 2 and out[n - 2][0] == 'br': nx = [lab[out[n - 2][1][0]]] + (nx if out[n - 2][2] is not None else [])
            for m in nx:
                w = s.info(i)[1]; assert not (w and w[0][0] != '#' and w[0] in s.info(out[m])[0]), (n, i, out[m])
        s.code = out; s.labels = lab
        assert len(out) <= 512, len(out)
        return [s.bits(i, lab) for i in out]
    def listing(s):
        inv = {v: k for k, v in s.labels.items()}; r = ''
        for n, i in enumerate(s.code):
            if n in inv: r += inv[n] + ':\n'
            r += '  %3d  %-5s %s%s\n' % (n, i[0], ', '.join(map(str, i[1])), {None: '', 'G': '   when G', True: '   when F', False: '   when not F'}[i[2]])
        return r
