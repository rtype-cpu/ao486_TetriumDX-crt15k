# cd2.py OBJ1 OBJ2 SEEDS [irq] [pages] : Descent 2's perspective walls (a table of 1 / w and two multiplications, texture behind DS):
# the loop entered with several lengths, ordinary and odd values; same registers, flags and memory as the CPU alone?
# (not EAX: the game loads it next on every way out of the loop)
import sys,os,random,struct
import progs,ct,sysm
d=ct.d; M=ct.M
def make(seed,tag,pages=False,irq=0):
    R=random.Random(seed); m=bytearray(R.randbytes(0x180000)); p=progs.all_()['descent2 wall']; b,off=progs.code(p.code); H=0x21005; TEX=0x40000+R.randrange(4096); TAB=0x60000; IT=0x50000; DST=0x80000
    V={n:0x2c000+4*i for i,n in enumerate(R.sample(['dU','dV','dW','uA','vA','lA','dl','tx','cA'],9))}; V.update(uB=V['uA'],vB=V['vA'],lB=V['lA'])
    for n,(q,w) in off.items(): b[q:q+4]=d(V[n] if n in V else TAB if n[:3]=='tab' else IT if n=='it' else -len(b))
    for i in range(4096): m[IT+4*i:IT+4*i+4]=d(R.choice((2**30//(i+1)>>6,2**30//(i+1)>>6,2**30//(i+1),R.getrandbits(32))))
    m[H:H+len(b)]=b; E=H+len(b); m[E:E+6]=b'\xff\x25'+d(0x2e000)
    S=0x28000; kinds=[]; NL=[4,1,3,5,2,6] if pages else [4]+[R.choice((1,1,2,3,4,5,8,13,20)) for _ in range(11)]; nx=S
    for i,N in enumerate(NL):
        k='plain' if i<3 or irq and R.random()<.7 else R.choice(('plain','plain','neg','wild','small')); kinds.append(k)
        W=R.randrange(1<<18,1<<29); s=lambda n: R.randrange(-2**n,2**n)&M; U,Vv,dU,dV,dW=s(26),s(26),s(21),s(21),s(22)
        if k=='neg': W=-W&M
        if k=='small': W=R.randrange(1,1<<19); dW=s(17)
        if k=='wild': W,dW,U,Vv,dU,dV=[R.getrandbits(32) for _ in range(6)]
        v=dict(dU=dU,dV=dV,dW=dW,uA=s(27 if i&1 else 31),vA=s(27 if i&1 else 31),lA=R.randrange(32)<<8|R.getrandbits(8)|R.choice((0,R.getrandbits(16)<<16)),dl=R.choice((0,R.getrandbits(7),-R.getrandbits(7),R.getrandbits(32))),tx=TEX,cA=N)
        if pages: v['lA'],v['dl']=R.randrange(0x2e0),R.randrange(8)
        g=[R.getrandbits(32) for _ in range(8)]; g[3]=U; g[5]=Vv; g[1]=W&M; g[4]=0x9fff0; g[7]=DST+0x1000*i+R.randrange(0,0xe00)
        nx2=nx+0x100; c=b'\xc7\x05'+d(0x2e000)+d(nx2)
        for n in v: c+=b'\xc7\x05'+d(V[n])+d(v[n])
        for r in range(8): c+=bytes([0xb8+r])+d(g[r])
        o=nx+len(c); c+=b'\xe9'+d(H-o-5); assert len(c)<=256; m[nx:nx+len(c)]=c; nx=nx2
    A=nx; m[A:A+2]=b'\xeb\xfe'; m[0x100:0x118]=struct.pack('<3Q',0,0x00CF9B000000FFFF,0x00CF93000000FFFF)
    v=[0]*4+[0x9fff0]+[0]*3+[S,0x202,0x11,0,0x100,0x17,0x200,0]
    for s in(16,8,16,16,16,16,0,0): v+=[s,0,0xffffffff,0]
    v+=[0]; f=f'run/{tag}'; open(f+'.reg','wb').write(struct.pack('<%dI'%len(v),*v))
    with open(f+'.mem','wb') as o: o.write(m); o.truncate(64<<20)
    sysm.sysm(tag,seed,pages,*((0x5c000,0x66000),(0x80000,0x8c000),(0x40000,0x43000),(0x2c000,0x2d000),(0x50000,0x64000))[seed%5])
    return E,A,NL,H,kinds
if __name__=='__main__':
    o1,o2=sys.argv[1:3]; irq=int((sys.argv+['0']*3)[4]) ; pages=int((sys.argv+['0']*3)[5]); bad=0; tot=[0,0]; lo,hi=([1]+[int(x) for x in sys.argv[3].split('-')])[-2:]
    for sd in range(lo,hi+1):
        t=f'e{sd}_{irq}_{pages}_{o2}'; E,A,NL,H,K=make(sd,t,pages,irq); q=[]
        for o in(o1,o2):
            x,mm=ct.run(o,t,E,A,H,irq=irq); L=x.split('\n'); q.append(([l.split() for l in L if l[:1]=='E'],mm,[l for l in L if l.startswith('ints')],[l for l in L if l.startswith('stopped')]))
        a,b=q; rg=[i for i,(p,r) in enumerate(zip(a[0],b[0])) if p[2:10]!=r[2:10]]; dm=[i for i in range(len(a[1])) if a[1][i]!=b[1][i] and not 0x9f000<=i<0xa0000] if a[1]!=b[1] else []
        ok=not rg and not dm and len(a[0])==len(b[0])==len(NL); bad+=not ok; tot[0]+=sum(int(l[-1][1:]) for l in a[0]); tot[1]+=sum(int(l[-1][1:]) for l in b[0])
        if not ok or sd==lo:
            print('seed',sd,'ok' if ok else 'BAD',len(a[0]),len(b[0]),len(NL),'regs',[(i,K[i],NL[i]) for i in rg][:5],'mem',len(dm),[hex(i) for i in dm[:3]],a[2],b[2],a[3],b[3]); print('  ',' '.join(f'{k}{N}:{p[-1][1:]}/{r[-1][1:]}' for k,N,p,r in zip(K,NL,a[0],b[0])))
            [print(p,'\n',r) for p,r in zip(a[0],b[0]) if p[2:10]!=r[2:10] and rg and p is a[0][rg[0]]]
        [os.remove(f'run/{t}{x}') for x in('.mem','.out','.rtl','.reg') if ok]
    print(o2,'irq',irq,'pages',pages,'seeds',lo,hi,'bad',bad,'clocks',tot)
