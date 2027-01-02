# random runs of every loop: reference in plain arithmetic, unit in Verilator; compares memory and registers, counts clocks
import random,struct,sys,subprocess,os
import progs
from progs import AX,CX,DX,BX,SP,BP,SI,DI
from asm import assemble,PKV,PRV
from fields import pack
M=0xffffffff; HEAD=0x30005; TEX=0x40000; PAL=0x60000; DST=0x80000; SIZE=0x100000
ror=lambda v,n:((v>>n)|(v<<(32-n)))&M if n else v
def ref(name,g,c,m,N):
    """runs the loop's own instructions; returns registers (None: not compared)"""
    g=list(g); b=lambda a:m[a&M]; d=lambda a:struct.unpack_from('<I',m,a&M)[0]
    def w(a,v,n):
        for i in range(n): m[(a+i)&M]=(v>>(8*i))&255
    lo=lambda r,v:(r&~0xff&M)|v
    hi=lambda r,v:(r&~0xff00&M)|v<<8
    t=0
    while True:
        t+=1; ax,cx,dx,bx,sp,bp,si,di=g
        if name=='duke wall':
            cx>>=c['n']; bx=si&c['m']; s=dx+c['i1']; dx=s&M; si=(si+c['i2']+(s>>32))&M
            cx=lo(cx,b(cx+c['t1'])); bx=lo(bx,b(bx+c['t2'])); ax=bp>>c['n2']; cx=lo(cx,b(cx+c['p1'])); cx=hi(cx,b(bx+c['p2'])); bx=bp; cx=cx<<16&M; bx&=c['m2']
            s=(dx&255)+c['bl']; dx=lo(dx,s&255); ax=lo(ax,b(ax+c['t3'])); s=(dx>>8&255)+c['bh']+(s>>8); dx=hi(dx,s&255); bx=lo(bx,b(bx+c['t4'])); bp=(bp+c['i3']+(s>>8))&M
            cx=lo(cx,b(ax+c['p3'])); cx=hi(cx,b(bx+c['p4'])); w(di+c['o'],cx,4); s=di+c['a']; di=s&M; end=s>>32; cx=si
        elif name=='duke floor':
            w(di,bx,4); L=[]; r=lambda v:ror(v,32-c['n'])&c['m']
            def step(dx,si): s=si-c['ilo']; return (dx-c['ihi']-(s<0))&M,s&M
            ax=r(ax); dx,si=step(dx,si); di=(di-c['s4'])&M; cx=lo(cx,b(ax+c['t'])); ax=r(dx); dx,si=step(dx,si); bx=hi(bx,b(cx+c['p']))
            cx=lo(cx,b(ax+c['t'])); ax=r(dx); bx=lo(bx,b(cx+c['p'])); bx=bx<<16&M; dx,si=step(dx,si); cx=lo(cx,b(ax+c['t'])); ax=r(dx); dx,si=step(dx,si); bx=hi(bx,b(cx+c['p']))
            cx=lo(cx,b(ax+c['t'])); ax=dx; end=bp<c['s5']; bp=(bp-c['s5'])&M; bx=lo(bx,b(cx+c['p']))
        elif name=='duke holes':
            T=[b((v>>c['n'])+c[f't{i}']) for i,v in ((1,bp),(2,si),(3,dx),(4,cx))]; U=[v>>c['n'] for v in (bp,si,dx,cx)]; Q=[b(lo(U[i],T[i])+c[f'p{i+1}']) for i in range(4)]
            bp=(bp+c['i1'])&M; si=(si+c['i2'])&M; dx=(dx+c['i3'])&M; cx=(cx+c['i4'])&M
            for i,l in ((0,3),(1,2),(2,1),(3,0)):
                if T[i]!=255: m[(di+c['o']+l)&M]=Q[i]
            s=di+c['a']; di=s&M; end=s>>32; bx=Q[0]<<24|Q[1]<<16|Q[2]<<8|Q[3]; ax=dx_=None
        elif name=='duke slope':
            bx=(bx>>c['n']); si=(si+cx)&M; dx>>=c['n2']; bx&=c['m']; di=(di+ax)&M; bp=(bp+c['a'])&M; dx=lo(dx,b(bx+dx+c['t'])); bx=d(sp+c['d']); sp=(sp-4)&M; ax=lo(ax,b(bx+dx)); bx=si; m[bp]=ax&255; dx=di; n=d(c['ca'])-1; w(c['ca'],n,4); end=n==0
        elif name=='doom wall':
            cx=bp; bp=(bp+c['s'])&M; m[di]=ax&255; cx>>=c['c']; dx=bp; bp=(bp+c['s'])&M; m[di+c['o']]=bx&255; dx>>=c['c']; ax=lo(ax,b(si+cx)); di=(di+c['d'])&M; bx=lo(bx,b(si+dx)); n=d(c['ca'])-1; w(c['ca'],n,4); ax=lo(ax,b(ax)); bx=lo(bx,b(bx)); end=n==0
        elif name=='doom floor':
            f=lambda v:(v>>4&0xfc0)|v>>26
            cx=f(bp); dx=hi(dx,b(bx)); bp=(bp+c['s'])&M; w(di,dx,2); dx=f(bp); di=(di+2)&M; bp=(bp+c['s'])&M; ax=lo(ax,b(si+cx)); bx=lo(bx,b(si+dx)); n=d(c['ca'])-1; w(c['ca'],n,4); dx=lo(dx,b(ax)); end=n==0
        elif name=='rott floor':
            f=lambda v:(v>>2&0x3f80)|v>>25
            cx=f(bp); bp=(bp+c['s'])&M; m[di]=ax&255; dx=f(bp); bp=(bp+c['s'])&M; m[di+c['o']]=bx&255; ax=lo(ax,b(si+cx)); di=(di+2)&M; bx=lo(bx,b(si+dx)); n=d(c['ca'])-1; w(c['ca'],n,4); ax=lo(ax,b(ax)); bx=lo(bx,b(bx)); end=n==0
        elif name=='fast col':
            dx=(dx+cx)&M; w(di+c['dk'],b((ax&~255)|b(si+(dx>>25))),1); c=dict(c,dk=c['dk']-80); end=c['dk']<0
        elif name=='quake depth':
            z=[(dx+bx*i)&M for i in range(5)]; ax=(z[0]>>c['n'])+(z[1]&c['m']); bp=(z[2]>>c['n'])+(z[3]&c['m']); si=z[3]&c['m']; w(di,ax,4); w(di+c['d'],bp,4); dx=z[4]; di=(di+c['a'])&M; cx=(cx-1)&M; end=cx==0
        elif name=='quake light':
            v=0
            for i in range(4): v|=b((dx&0xff00)+b(si+i)+c['tb'])<<8*i; dx=(dx+bp)&M
            w(si+di,v,4); si+=4; cx-=1; end=cx==0
        g=[ax,cx,dx,bx,sp,bp,si,di]
        if end: break
    assert t==N,(name,t,N); return g
def case(name,N,R):
    m=bytearray(R.randbytes(SIZE)); g=[R.getrandbits(32) for _ in range(8)]; rb=R.getrandbits; c={}
    for a in range(TEX,TEX+0x4000):
        if rb(2)==0: m[a]=255
    if name=='duke wall':
        n=R.choice([24,25,26]); c=dict(n=n,n2=n,m=0xff,m2=0xff,bl=rb(8),bh=rb(8),o=0,a=320,i1=rb(32),i2=rb(32),i3=rb(32)); g[CX]=g[SI]
        for i in range(1,5): c[f't{i}']=TEX+256*rb(5); c[f'p{i}']=PAL+256*rb(4)
        end=DST+320*N; g[DI]=(-320*N)&M; c['o']=(end)&M
    elif name=='duke floor': c=dict(n=6,m=0xfff,ilo=rb(32),ihi=rb(32),s4=4,t=TEX,p=PAL,s5=4,j=0); g[CX]=rb(3)<<8|rb(8); g[DI]=DST+4*N; g[BP]=4*N-1; g[AX]=g[DX]
    elif name=='duke holes':
        c=dict(n=25,a=320,jt=0); g[DI]=None; g[DX]&=~0xff
        for i in range(1,5): c[f't{i}']=TEX+256*rb(5); c[f'p{i}']=PAL+256*rb(4); c[f'i{i}']=rb(32)&~0xff
        g[DI]=(-320*N)&M; c['o']=DST+320*N; c['a']=320
    elif name in('wh wall','wh holes'):
        c=dict(n=R.choice([24,25,26]),a=320,o=-320,jt=0); g[DI]=DST
        for i in range(1,5): c[f't{i}']=TEX+256*rb(5); c[f'p{i}']=PAL+256*rb(4); c[f'i{i}']=rb(32)&(~0xff if i in(1,4) else M)
    elif name=='wh floor': n=R.choice([6,7,7,8]); c=dict(n=n,m=(-1<<32-n)&M|(1<<14-n)-1,P=rb(32)&~0xff,b=rb(8),E=rb(32),t=TEX,p=PAL,s4=4,j=0); g[CX]=rb(3)<<8|rb(8); g[DI]=DST-4; g[BP]=N
    elif name=='wh sprite': c=dict(n=24,p=PAL+256*rb(4),a=320); g[SI]=TEX+256*rb(5); g[CX]=N; g[DI]=DST
    elif name=='tw col': c=dict(n=R.choice([24,25,26]),a=80,i=rb(28),p=PAL+256*rb(4)); g[SI]=TEX+256*rb(5); g[CX]=N; g[DI]=DST
    elif name in('duke col','duke sprite'): c=dict(n=R.choice([24,25,26]),a=320); g[SI]=TEX+256*rb(5); g[BP]=PAL+256*rb(4); g[CX]=N-(name=='duke sprite'); g[DI]=DST
    elif name=='duke slope': c=dict(n=26,n2=20,m=0x3f,a=1,t=TEX,d=0,ca=0x6f000); g[SP]=0x70000+4*N; g[BP]=DST; g[BX]=g[SI]; g[DX]=g[DI]; g[AX]=rb(32); [m.__setitem__(slice(0x70000+4*i,0x70004+4*i),struct.pack('<I',PAL+256*rb(4)-0)) for i in range(N+1)]
    elif name=='doom wall': c=dict(s=rb(32),c=25,o=80,d=160,ca=0x6f000); g[SI]=TEX+rb(12); g[DI]=DST; g[AX]=PAL+rb(8); g[BX]=(g[AX]&~255)|rb(8)
    elif name=='doom floor': c=dict(s=rb(32),ca=0x6f000); g[SI]=TEX; g[DI]=DST; g[AX]=PAL+rb(8); g[BX]=(g[AX]&~255)|rb(8)
    elif name=='rott floor': c=dict(s=rb(32),o=1,ca=0x6f000); g[SI]=TEX; g[DI]=DST; g[AX]=PAL+rb(8); g[BX]=(g[AX]&~255)|rb(8)
    elif name=='fast col': c=dict(dk=80*(N-1)); g[SI]=TEX; g[DI]=DST; g[AX]=PAL
    elif name=='quake depth': c=dict(n=16,m=0xffff0000,d=4,a=8); g[DI]=DST; g[CX]=N
    elif name=='quake light': c=dict(tb=PAL); g[SI]=TEX; g[DI]=DST-TEX; g[CX]=N; g[DX]&=0x3fff; g[BP]=rb(9)
    elif name=='brr persp':
        c=dict(dp=0x6f010,dc=0x6f014,da=0x6f018,tb=0x6f01c,cA=0x6f000,ca=0x6f000,j=0); g[DX]=TEX; g[DI]=DST+rb(6)
        for a in(0x6f010,0x6f014,0x6f018): struct.pack_into('<I',m,a,rb(20)-(1<<19)&M)
        struct.pack_into('<I',m,0x6f01c,0xa0000)
    elif name=='brr flat': c=dict(cA=0x6f000,ca=0x6f000,j=0); g[SI]=TEX; g[DI]=DST+rb(6); g[AX]=rb(23); g[BP]=rb(13)
    if name[:3]=='brr':
        for a in range(TEX,TEX+0x10000):
            if m[a]>190: m[a]=0
    if 'ca' in c: struct.pack_into('<I',m,c['ca'],N)
    if name=='duke slope':     # (edx>>20 + table: inside)
        pass
    return m,g,c
def emit(a,p,m,g,c):
    b=bytearray(a['tmpl']); tb=progs.code(p.code)
    it=iter(p.code.split()); pos=0
    for t in p.code.split():
        if t[0]=='{':
            n,wd=t[1:-1].split(':'); wd=int(wd); b[pos:pos+wd]=(c.get(n,0)&((1<<8*wd)-1)).to_bytes(wd,'little'); pos+=wd
        else: pos+=len(t)//2
    m[HEAD:HEAD+len(b)]=b
def program(a,p):
    o=[]; rows=a['pro']+a['lp']+a['ep']
    for i,r in enumerate(rows):
        v=pack(r)
        for s in range(3): o.append((s,i+16,v>>40*s&(1<<40)-1))
    np,n2=16+len(a['pro']),len(a['lp']); ns=max(a['T'].values())//n2; dr=np+max(a['T'].values())%n2; o.append((5,1,(ns<<33)|(dr<<25)|(np<<17)|((np+n2-1)<<9)|((len(rows)+15)<<1)|p.t8))
    # patterns
    mk=[]; 
    for t in p.code.split(): mk+=[0]*int(t.split(':')[1][:-1]) if t[0]=='{' else [255]*(len(t)//2)
    b=bytes(a['tmpl']); mk=bytes(mk); k=len(b)//4
    for i in range(16): o.append((3,i,0xffffffff)); o.append((4,i,0xffffffff))
    o.append((3,1,(32<<32)|int.from_bytes(b[:4],'little'))); o.append((4,1,int.from_bytes(mk[:4],'little')))
    for i in range(k): o.append((3,32+i,int.from_bytes(b[4*i:4*i+4],'little'))); o.append((4,32+i,(int(i==k-1)<<32)|int.from_bytes(mk[4*i:4*i+4],'little')))
    for k_,v in PKV.items(): o.append((7,k_,v&M))
    for k_,v in PRV.items(): o.append((7,32+k_,v))
    return o
if __name__=='__main__':
    R=random.Random(int(sys.argv[1]) if len(sys.argv)>1 else 1); Q=progs.all_(); os.makedirs('run',exist_ok=True); tot=bad=0
    only=sys.argv[3] if len(sys.argv)>3 else None
    for name,p in Q.items():
        if only and only!=name: continue
        a=assemble(p); res={}
        for N in [1,2,3,5,8,16,40]:
            for mode in range(int(sys.argv[2]) if len(sys.argv)>2 else 3):      # 0: no stalls, 1: random stalls, 2: interrupts too, 3: faults
                if name=='fast col' and mode>1: continue        # (its count would come from the address entered)
                m,g,c=case(name,N,R)
                emit(a,p,m,g,c)
                with open('run/c.bin','wb') as f: f.write(struct.pack('<8I',*[x&M for x in g])+struct.pack('<2I',HEAD,mode)+bytes(m))
                with open('run/p.txt','w') as f: f.writelines('%d %d %x\n'%x for x in program(a,p))
                r=subprocess.run(['obj/Vpu'],capture_output=True,text=True).stdout.split('\n')
                mm=bytearray(m); 
                try: exp=ref(name,g,c,mm,N) 
                except AssertionError as e: print(e); continue
                out=open('run/o.bin','rb').read(); gr=struct.unpack('<8I',out[:32]); om=out[32:]
                skip={'duke holes':{AX,DX},'duke slope':set(),'fast col':{DI,BX},'quake light':{AX,BX,CX},'quake depth':set()}.get(name,set())
                dr=[i for i in range(8) if i not in skip and exp[i] is not None and exp[i]!=gr[i]]
                dm=[i for i in range(SIZE) if mm[i]!=om[i]] if bytes(mm)!=om else []
                tot+=1; res.setdefault(mode,[]).append((N,r[0]))
                if dr or dm: bad+=1; bad<=12 and print('BAD',name,N,mode,'regs',[(i,hex(exp[i]),hex(gr[i])) for i in dr],'mem',len(dm),[hex(x) for x in dm[:4]],r[:1])
        print('%-12s'%name,' '.join(f'{n}:{x.split()[0]}' for n,x in res.get(0,[])))
    print('runs',tot,'bad',bad)
