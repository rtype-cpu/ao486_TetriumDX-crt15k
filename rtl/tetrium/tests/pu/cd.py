# cd.py OBJ1 OBJ2 SEEDS [irq] [pages] : Descent's perspective walls (texture behind ES, variables in memory, two divides a block): the
# loop entered with several lengths, ordinary and odd values; same registers, flags and memory as the CPU alone?
import sys,os,random,struct
import progs,ct,sysm,test
d=ct.d; M=ct.M; BK=-0xf9+0x18        # where the loop leaves to when W gets 0
def see():
    s=b''
    for i in range(16): s+=bytes.fromhex('8bc6c1e81a660fa4f00603f2268a003cff740c8ae703dd8a80')+b'TABL'+bytes.fromhex('880747')
    return s
def make(seed,tag,pages=False,irq=0):
    R=random.Random(seed); m=bytearray(R.randbytes(0x180000)); p=progs.all_()['descent v1']; b,off=progs.code(p.code); H=0x21005; TEX=0x40000+16*R.randrange(64); TAB=0x60000; DST=0x80000
    V={n:0x2c000+4*i for i,n in enumerate(R.sample(['dU','dV','dW','uA','vA','lA','dl','tr','cA'],9))}; V.update(uB=V['uA'],vB=V['vA'],lB=V['lA'])
    for n,(q,w) in off.items():
        if n in V: b[q:q+4]=d(V[n])
        elif n[:3]=='tab': b[q:q+4]=d(TAB)
        elif n in('n12','n10','n16'): b[q]=int(n[1:])
    q=off['see'][0]; b[q:q+517]=see().replace(b'TABL',d(TAB))+b'\xe9'+d(0x17f326-0x17f16a)
    for i in range(0,4096,1): m[TEX+i]=R.choice((m[TEX+i],255))
    m[H:H+len(b)]=b; E=H+len(b); m[E:E+6]=b'\xff\x25'+d(0x2e000); a=H+BK; m[a:a+5]=b'\xe9'+d(E-a-5)
    S=0x28000; kinds=[]; NL=[4]+[R.choice((1,1,2,3,4,5,8,13,20)) for _ in range(11)]; NL=[4,1,3,5,2,6] if pages else NL; nx=S; fix=0
    for i,N in enumerate(NL):
        k='plain' if i<3 or irq and R.random()<.7 else R.choice(('plain','plain','negW','small','zero','see','low','over','wild','cross')); kinds.append(k)
        W=R.randrange(1<<18,1<<27); u=lambda: int(W*R.uniform(-60000,60000)) ; c=lambda v: max(-2**31,min(2**31-1,v))&M
        dW=R.randrange(-W//(N+3),W//4); U,Vv,dU,dV=[c(int(W*R.uniform(-15,15))//z) for z in (1,1,20,20)]
        if k=='negW': W=-W; dW=-abs(dW)
        if k=='small': W=R.randrange(1,4000); dW=R.randrange(0,300); U,Vv,dU,dV=[R.randrange(-2**24,2**24)&M for _ in range(4)]
        if k=='zero': z=R.randrange(1,N+1); dW=-R.randrange(1<<16,1<<22); W=-dW*z
        if k=='cross': dW=-(W//(R.randrange(1,N+1)))-R.randrange(1,5)
        if k=='over': W=R.randrange(1,8); dW=0 if i&1 else 1
        if k=='wild': W,dW,U,Vv,dU,dV=[R.getrandbits(32) for _ in range(6)]
        v=dict(dU=dU,dV=dV,dW=dW,uA=R.getrandbits(20)<<12,vA=R.getrandbits(20)<<12,lA=R.randrange(32)<<8|R.getrandbits(8)|R.choice((0,R.getrandbits(16)<<16)),dl=R.choice((0,R.getrandbits(7),-R.getrandbits(7),R.getrandbits(32))),tr=0,cA=N)
        if pages: v['lA'],v['dl']=R.randrange(0x2e0),R.randrange(8)     # (few pages of the table: else the unit hardly gets to run)
        if k=='see': v['tr']=R.choice((1,1<<R.randrange(32)))
        if k=='low': v[R.choice(('uA','vA'))]|=1<<R.randrange(12)
        g=[R.getrandbits(32) for _ in range(8)]; g[3]=U; g[5]=Vv; g[1]=W&M; g[4]=0x9fff0; g[7]=DST+0x1000*i+R.randrange(0,0xe00)
        nx2=nx+0x100; s=b'\xc7\x05'+d(0x2e000)+d(nx2)
        for n in v: s+=b'\xc7\x05'+d(V[n])+d(v[n])
        for r in range(8): s+=bytes([0xb8+r])+d(g[r])
        o=nx+len(s); s+=b'\xe9'+d(H-o-5); assert len(s)<=256; m[nx:nx+len(s)]=s; nx=nx2
    A=nx; m[A:A+2]=b'\xeb\xfe'; es=struct.pack('<HHBBBB',0xfff,TEX&0xffff,TEX>>16&255,0x93,0x40,TEX>>24)
    m[0x100:0x128]=struct.pack('<4Q',0,0x00CF9B000000FFFF,0x00CF93000000FFFF,0)+es
    v=[0]*4+[0x9fff0]+[0]*3+[S,0x202,0x11,0,0x100,0x27,0x200,0]
    for s in(0x20,8,16,16,16,16,0,0): v+=[s,0,0xffffffff,0]
    v+=[0]; f=f'run/{tag}'; open(f+'.reg','wb').write(struct.pack('<%dI'%len(v),*v))
    with open(f+'.mem','wb') as o: o.write(m); o.truncate(64<<20)
    sysm.sysm(tag,seed,pages,*((0x2c000,0x8c000),(0x80000,0x8c000),(0x40000,0x43000),(0x2c000,0x2d000),(0x60000,0x64000))[seed%5])
    with open(f+'.mem','r+b') as o:          # a divide fault: another divisor, and again
        o.seek(0x185200); o.write(b'\xb9'+d(0x7000000)+b'\xff\x05'+d(0x184008)+b'\xcf'); o.seek(0x180000); o.write(struct.pack('<HHHH',0x5200,8,0x8e00,0x18))
    return E,A,NL,H,kinds
if __name__=='__main__':
    o1,o2=sys.argv[1:3]; irq=int((sys.argv+['0']*3)[4]) ; pages=int((sys.argv+['0']*3)[5]); bad=0; tot=[0,0]; lo,hi=([1]+[int(x) for x in sys.argv[3].split('-')])[-2:]
    for sd in range(lo,hi+1):
        t=f'd{sd}_{irq}_{pages}_{o2}'; E,A,NL,H,K=make(sd,t,pages,irq); q=[]
        for o in(o1,o2):
            x,mm=ct.run(o,t,E,A,H,irq=irq); L=x.split('\n'); q.append(([l.split() for l in L if l[:1]=='E'],mm,[l for l in L if l.startswith('ints')],[l for l in L if l.startswith('stopped')],x))
        a,b=q; rg=[i for i,(p,r) in enumerate(zip(a[0],b[0])) if p[1:10]!=r[1:10]]; dm=[i for i in range(len(a[1])) if a[1][i]!=b[1][i] and not 0x9f000<=i<0xa0000] if a[1]!=b[1] else []
        ok=not rg and not dm and len(a[0])==len(b[0])==len(NL); bad+=not ok; tot[0]+=sum(int(l[-1][1:]) for l in a[0]); tot[1]+=sum(int(l[-1][1:]) for l in b[0])
        if not ok or sd==lo: print('seed',sd,'ok' if ok else 'BAD',len(a[0]),len(b[0]),len(NL),'regs',[(i,K[i],NL[i]) for i in rg][:5],'mem',len(dm),[hex(i) for i in dm[:3]],[K[(i-0x80000)>>12] for i in dm[:1] if 0x80000<=i<0x8c000],a[2],b[2],a[3],b[3]); print('  ',' '.join(f'{k}{N}:{p[-1][1:]}/{r[-1][1:]}' for k,N,p,r in zip(K,NL,a[0],b[0])))
        [os.remove(f'run/{t}{x}') for x in('.mem','.out','.rtl','.reg') if ok]
    print(o2,'irq',irq,'pages',pages,'seeds',lo,hi,'bad',bad,'clocks',tot)
