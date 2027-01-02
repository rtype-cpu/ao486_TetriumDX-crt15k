# cu.py SEED OBJ1 OBJ2 [loop] : unrolled loops entered with several lengths
import sys,random,struct
import progs,ct
d=ct.d; RT=80
def make(name,seed,tag,NL=None):
    R=random.Random(seed); m=bytearray(R.randbytes(0x60000)); p=progs.all_()[name]; body=bytes(progs.code(p.code)[0][:-1]); fl=name=='df floor'; sp=name=='df sprite'
    if sp: m[0x32000:0x40000]=bytes(0 if R.random()<.4 else x for x in m[0x32000:0x40000])
    off=[]; x=0
    for i in range(RT):
        off.append(x); x=x+80 if not fl else (x+0x3e80 if x+0x3e80<0xfa00 else x-0xbb7f)
    off=off[::-1]; adr=[]; H=0x21003; a=H                   # last copy: 0
    for x in off:
        adr.append(a); md=0x80 if x>=128 else 0x40 if x else 0
        c=body+bytes([md|p.mrm])+(d(x) if md==0x80 else bytes([x]) if md else b'')
        if sp: c=c[:15]+bytes([len(c)-16])+c[16:]                # (the jump around the store)
        m[a:a+len(c)]=c; a+=len(c)
    E=a; m[E:E+6]=b'\xff\x25'+d(0x2e000); S=0x28000; q=S; NL=NL or [30,1,2,3,4,5,6,8,16,80,40,40,7,2]
    for i,N in enumerate(NL):
        s=b'\xc7\x05'+d(0x2e000)+d(S+0x100*(i+1)); g=[R.getrandbits(32) for _ in range(8)]; g[4]=0x9fff0; g[0]=0x30000|R.getrandbits(8)|R.choice([0,0x100,0x1f00]); g[5]=0x32000+R.randrange(64); 
        if fl: u=g[6]-g[7]&ct.M; g[1]=0xfff; g[2]=0x40000+R.randrange(4000); g[3]=(u>>10<<6|u>>26)&0xfff
        elif sp: g[7]=0x40000+R.randrange(4000); g[3]=0x30000|R.getrandbits(13); g[1]=R.getrandbits(17); g[2]=R.getrandbits(21); g[6]=R.getrandbits(32)
        else: g[6]=R.choice([63,127,1023]); g[7]=0x40000+R.randrange(4000); g[3]=(g[2]>>16)&g[6]
        if ct.os.environ.get('ODD') and i%3==2:
            k=R.randrange(3 if not fl else 4)
            if k==0: g[3]^=1<<R.randrange(12)
            elif k==1: g[3]^=1<<R.randrange(12,20)
            elif k==2 and not fl: g[6]|=0x10000<<R.randrange(3)
            elif k==2: g[1]&=~(1<<R.randrange(6))
            else: g[1]|=1<<R.randrange(28,32)
        for r in range(8): s+=bytes([0xb8+r])+d(g[r])
        m[0x2e010+4*i:0x2e014+4*i]=d(adr[RT-N]); s+=b'\xff\x25'+d(0x2e010+4*i); m[S+0x100*i:S+0x100*i+len(s)]=s
    A=S+0x100*len(NL); m[A:A+2]=b'\xeb\xfe'; m[0x100:0x120]=struct.pack('<4Q',0,0x00CF9B000000FFFF,0x00CF93000000FFFF,0)
    v=[0]*4+[0x9fff0]+[0]*3+[S,0x202,0x11,0,0x100,31,0x200,0]
    for s in(16,8,16,16,16,16,0,0): v+=[s,0,0xffffffff,0]
    v+=[0]; f=f'run/{tag}'; open(f+'.reg','wb').write(struct.pack('<%dI'%len(v),*v))
    with open(f+'.mem','wb') as o: o.write(m); o.truncate(64<<20)
    return E,A,NL,H
if __name__=='__main__':
    sd=int(sys.argv[1]); o1,o2=sys.argv[2:4]
    for n in sys.argv[4:] or ['df wall','df plain','df floor']:
        t=n.replace(' ','')+str(sd); E,A,NL,H=make(n,sd,t); (x,mx),(y,my)=ct.run(o1,t,E,A,H),ct.run(o2,t,E,A,H)
        X=[l.split() for l in x.split('\n') if l[:1]=='E']; Y=[l.split() for l in y.split('\n') if l[:1]=='E']
        q=lambda a: [a[1][:-2] if n=='df sprite' else a[1]]+a[2:9]      # (sprites: AL doesn't matter)
        bad=[i for i,(a,b) in enumerate(zip(X,Y)) if q(a)!=q(b)]; dm=[i for i in range(len(mx)) if mx[i]!=my[i] and not 0x9ffe4<=i<0x9fff0] if mx!=my else []
        print('%-10s'%n,'ends',len(X),len(Y),'of',len(NL),'bad regs',bad,'mem',len(dm),[hex(q) for q in dm[:4]]); print('   ',' '.join(f"{N}:{a[10][1:]}/{b[10][1:]}" for N,a,b in zip(NL,X,Y)))
        for i in bad[:2]: print('   ',X[i],'\n   ',Y[i])
        if len(X)<len(NL): print(x[-300:])
