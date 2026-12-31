# SPDX-License-Identifier: GPL-3.0-or-later
# shgen.py <seed> <loops>: random shifts and rotates by a constant right after the instruction that makes the
# value, and users of their results and flags.  Real mode .COM source, run by tests/sh.sh
import random,sys
random.seed(int(sys.argv[1])); R=['eax','ebx','ecx','edx','esi','edi']; R16=['ax','bx','cx','dx','si','di']
print(".intel_syntax noprefix\n.code16\n.org 0x100\n mov bp,%d\n mov esi,0x12345678\n mov edi,0x9abcdef1\n mov eax,0xdeadbeef\n mov ebx,0x13579bdf\n mov ecx,0x80000001\n mov edx,0x7fffffff\nouter:"%int(sys.argv[2]))
for i in range(700):
    a,b=random.sample(range(6),2); k=random.random()
    mk=["add %s,%s"%(R[a],R[b]),"xor %s,%s"%(R[a],R[b]),"mov %s,%s"%(R[a],R[b]),"mov %s,[buf+%d]"%(R[a],random.randrange(0,60)),"imul %s,%s"%(R[a],R[b]),"xchg %s,%s"%(R[a],R[b]),
        "sub %s,%d"%(R[a],random.randrange(1<<31)),"adc %s,%s"%(R16[a],R16[b]),"inc %s"%R[a],"neg %s"%R[a],"mov %s,%d"%(R[a],random.randrange(1<<32)),"mov %s,%d"%(['al','bl','cl','dl'][a%4],random.randrange(256)),
        "movsx %s,%s"%(R[a],R16[b]),"shl %s,cl"%R[a],"bswap %s"%R[a],"mov [buf+%d],%s"%(random.randrange(0,60),R[a]),"lea %s,[%s+%s*4+5]"%(R[a],R[b],R[a]),"cdq","add %s,[buf+%d]"%(R[a],random.randrange(60)),"xadd %s,%s"%(R[b],R[a])]
    print(" "+random.choice(mk))
    if k<.1: print(" nop")
    for _ in range(random.choice([1,1,1,2,3])):
        r=R[a] if random.random()<.85 else R16[a]; print(" %s %s,%d"%(random.choice(['shl','shr','sar','sar','shr','rol','ror']),r,random.choice([1,2,3,4,8,16,24,31,0,33,random.randrange(32)])))
    c=random.random()
    if c<.25: print(" adc %s,%s"%(R[b],R[a]))
    elif c<.4: print(" pushf\n pop word ptr [buf+%d]"%random.randrange(60))
    elif c<.5: print(" shld %s,%s,%d"%(R[b],R[a],random.randrange(1,32)))
    elif c<.6: print(" j%s 1f\n inc %s\n1:"%(random.choice(['z','c','s','o','p','g']),R[b]))
print(" dec bp\n jnz outer\n hlt\n.align 4\nbuf: .space 80,0x5a")
