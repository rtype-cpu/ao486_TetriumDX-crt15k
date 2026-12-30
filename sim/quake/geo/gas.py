#!/usr/bin/env python3
# Assembler for quake_geo.sv:  gas.py in.gas out.h [name]   (C array of program words)
import re,sys,struct
OPS='NOP ADD SUB AND OR XOR ADDI LUI MIN MAX FKEY ROT FTOI LD LDH ST STH FADD FSUB FMUL BEQ BNE BLT BGE BLTU BGEU JAL JR MRD MWR MWAIT SYS'.split()
N={o:i for i,o in enumerate(OPS)}
def asm(text):
    regs={'r%d'%i:i for i in range(64)}; con={}; lab={}; out=[]; src=[]
    def reg(x):
        if x not in regs: raise SystemExit('register? %s in line: %s'%(x,cur))
        return regs[x]
    def val(x):
        x=x.strip()
        m=re.fullmatch(r'f\((.*)\)',x)
        if m: return struct.unpack('<I',struct.pack('<f',float(eval(m[1],{},con))))[0]
        return int(eval(x,{},con))
    def emit(op,rd=0,ra=0,rb=0,lo=0): out.append((N[op]<<27|rd<<21|ra<<15|rb<<9|(lo&511)))
    def emiti(op,rd,ra,imm):
        assert -16384<=imm<32768,(cur,imm)
        out.append(N[op]<<27|rd<<21|ra<<15|(imm&32767))
    def rot(rd,ra,sh,lo,hi): emiti('ROT',rd,ra,(sh&31)<<10|lo<<5|hi)
    fix=[]
    for cur in text.split('\n'):
        l=cur.split(';')[0].strip()
        if not l: continue
        m=re.match(r'\.reg\s+(.*)',l)
        if m:
            for d in m[1].split():
                n,v=d.split('='); regs[n]=int(v)
            continue
        m=re.match(r'\.def\s+(\w+)\s+(.*)',l)
        if m: con[m[1]]=val(m[2]); continue
        m=re.match(r'(\w+):\s*(.*)',l)
        if m:
            assert m[1] not in lab,m[1]
            lab[m[1]]=len(out); l=m[2]
            if not l: continue
        o,_,a=l.partition(' '); o=o.lower(); a=[x.strip() for x in re.split(r',(?![^(]*\))',a)] if a.strip() else []
        src.append((len(out),cur.strip()))
        likely=o.endswith('.l'); o=o[:-2] if likely else o; U=o.upper()
        if o in('add','sub','and','or','xor','min','max','fadd','fsub','fmul'): emit(U,reg(a[0]),reg(a[1]),reg(a[2]))
        elif o=='addi': emiti('ADDI',reg(a[0]),reg(a[1]),val(a[2]))
        elif o=='mov': emiti('ADDI',reg(a[0]),reg(a[1]),0)
        elif o=='li':
            v=val(a[1])&0xFFFFFFFF; s=v-(1<<32) if v>>31 else v
            if -16384<=s<16384: emiti('ADDI',reg(a[0]),0,s)
            else:
                lo=v&0x7FF; out.append(N['LUI']<<27|reg(a[0])<<21|(v>>11))
                if lo: emiti('ADDI',reg(a[0]),reg(a[0]),lo)
        elif o=='fkey': emit(U,reg(a[0]),reg(a[1]))
        elif o=='sll': n=val(a[2]); rot(reg(a[0]),reg(a[1]),32-n,n,31)
        elif o=='srl': n=val(a[2]); rot(reg(a[0]),reg(a[1]),n,0,31-n)
        elif o=='ext': rot(reg(a[0]),reg(a[1]),val(a[2]),0,val(a[3])-1)
        elif o=='rot': rot(reg(a[0]),reg(a[1]),val(a[2]),val(a[3]),val(a[4]))
        elif o in('ftoi','ceil','ftrunc'): emiti('FTOI',reg(a[0]),reg(a[1]),(val(a[2])&63)|{'ftoi':0,'ceil':64,'ftrunc':128}[o])
        elif o in('ld','ldh'): emiti(U,reg(a[0]),reg(a[1]),val(a[2]))
        elif o in('st','sth'):          # st value, base, offset
            v=val(a[2]); assert -16384<=v<32768; v&=32767; emit(U,v>>9,reg(a[1]),reg(a[0]),v)
        elif o in('beq','bne','blt','bge','bltu','bgeu'): fix.append((len(out),a[2],likely)); emit(U,0,reg(a[0]),reg(a[1]))
        elif o in('jal','j'): fix.append((len(out),a[0],False)); emit('JAL')
        elif o=='jr': emit(U,0,reg(a[0]))
        elif o in('mrd','mwr'): emit(U,0,reg(a[0]),reg(a[1]),val(a[2]))
        elif o=='mwait' or o=='nop': emit(U)
        elif o=='wp': emit('SYS',reg(a[0]),0,0,0)
        elif o=='link': emit('SYS',reg(a[0]),0,0,2)
        elif o=='ring': emit('SYS',reg(a[0]),0,0,4)
        elif o=='done': emit('SYS',0,reg(a[0]),0,1)
        elif o=='out': emit('SYS',0,reg(a[1]),0,9|val(a[0])<<4)
        elif o=='dbusy': emit('SYS',reg(a[0]),0,0,32)
        elif o=='scw': emit('SYS',0,reg(a[1]),0,257|val(a[0])<<4)
        elif o=='scr': emit('SYS',reg(a[0]),0,0,256|val(a[1])<<4)
        elif o=='imul': emit('FMUL',reg(a[0]),reg(a[1]),reg(a[2]),1)
        else: raise SystemExit('op? '+cur)
    for p,t,lk in fix:
        if t not in lab: raise SystemExit('label? '+t)
        a=lab[t]; out[p]|=(a>>4&63)<<21|(a&15)<<5|(a>>10)<<3|(16 if lk else 0)
    assert len(out)<=2048,len(out)
    return out,lab,src
import os
def load(f):
    return re.sub(r'(?m)^\.include (\S+)',lambda m:load(os.path.join(os.path.dirname(f),m[1])),open(f).read())
if __name__=='__main__':
    o,lab,src=asm(load(sys.argv[1])); n=sys.argv[3] if len(sys.argv)>3 else 'geo_program'
    open(sys.argv[2],'w').write('/* made by gas.py from %s */\nstatic const unsigned %s[%d] = {\n'%(sys.argv[1].split('/')[-1],n,len(o))+''.join('\t'+' '.join('0x%08X,'%x for x in o[i:i+8])+'\n' for i in range(0,len(o),8))+'};\n')
    if len(sys.argv)>4: open(sys.argv[4],'w').write(''.join('%d %s\n'%x for x in sorted((v,k) for k,v in lab.items())))
    print(len(o),'words')
