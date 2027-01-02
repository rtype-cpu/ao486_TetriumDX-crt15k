# cm.py SEED OBJ1 OBJ2 : Magic Carpet 2's ground, rows of several lengths entered as the game does; same memory?  clocks each
import sys,random,struct
import progs,ct
d=ct.d
def make(name,seed,tag,NL=None):
    R=random.Random(seed); m=bytearray(R.randbytes(0x80000)); H=0x21003; SH=0x22100+R.randrange(4)*R.randrange(64); T=0x30000; D=0x50000
    b=bytearray(); ad=[]
    for k in range(16):
        ad.append(H+len(b)+(4 if k else 0)*0); b+=bytes.fromhex('66035424248a042b125c24260354244c8a80')+d(SH)+bytes.fromhex('127c2432034c245088')+(b'\x07' if not k else bytes([0x47,k]))+bytes.fromhex('1264243e')
    b+=bytes.fromhex('83c7106683e9100f8f'); b+=d(-(len(b)+4)); m[H:H+len(b)]=b; E=H+len(b); m[E:E+6]=b'\xff\x25'+d(0x2e000); S=0x28000
    NL=NL or [16,100,70,1,2,3,15,16,17,31,32,33,64,40,7,320,100,5,48,1,90]
    for i,N in enumerate(NL):
        s=b'\xc7\x05'+d(0x2e000)+d(S+0x100*(i+1)); g=[R.getrandbits(32) for _ in range(8)]; g[4]=0x9ff00; k=-N&15; dl=[R.getrandbits(32) if R.random()<.3 else R.getrandbits(17)|R.choice([0,0xff000000]) for _ in range(3)]
        if ct.os.environ.get('SMALL'): dl=[0x3000,0x1000,0x200]; g[2]=R.getrandbits(12)<<16; g[3]=g[0]=0x1010; g[1]=N; g[3]=0x1010
        else: g[0]=R.getrandbits(16)
        g[0]&=0xffff; g[3]&=0xffff; g[1]=g[1]&0xffff0000|N; g[5]=T; g[6]=N&15; g[7]=D+R.randrange(4000)-k
        for q,o in zip(dl,(0x24,0x30,0x3c)): s+=b'\xc7\x05'+d(g[4]+o)+d(q)
        s+=b'\xc7\x05'+d(g[4]+0x4c)+d(dl[1]<<16)+b'\xc7\x05'+d(g[4]+0x50)+d(dl[2]<<16)
        for r in range(8): s+=bytes([0xb8+r])+d(g[r])
        m[0x2e010+4*i:0x2e014+4*i]=d(ad[k]); s+=b'\xff\x25'+d(0x2e010+4*i); assert len(s)<=0x100; m[S+0x100*i:S+0x100*i+len(s)]=s
    A=S+0x100*len(NL); m[A:A+2]=b'\xeb\xfe'; m[0x100:0x120]=struct.pack('<4Q',0,0x00CF9B000000FFFF,0x00CF93000000FFFF,0)
    v=[0]*4+[0x9ff00]+[0]*3+[S,0x202,0x11,0,0x100,31,0x200,0]
    for s in(16,8,16,16,16,16,0,0): v+=[s,0,0xffffffff,0]
    v+=[0]; f=f'run/{tag}'; open(f+'.reg','wb').write(struct.pack('<%dI'%len(v),*v))
    with open(f+'.mem','wb') as o: o.write(m); o.truncate(64<<20)
    return E,A,NL,H
if __name__=='__main__':
    sd=int(sys.argv[1]); o1,o2=sys.argv[2:4]; n='mc2 ground'; t='mc2'+str(sd); E,A,NL,H=make(n,sd,t); (x,mx),(y,my)=ct.run(o1,t,E,A,H),ct.run(o2,t,E,A,H)
    X=[l.split() for l in x.split('\n') if l[:1]=='E']; Y=[l.split() for l in y.split('\n') if l[:1]=='E']
    bad=[i for i,(a,b) in enumerate(zip(X,Y)) if a[5]!=b[5]]; dm=[i for i in range(len(mx)) if mx[i]!=my[i]] if mx!=my else []
    print('%-10s'%n,'ends',len(X),len(Y),'of',len(NL),'bad regs',bad,'mem',len(dm),[hex(q) for q in dm[:6]]); print('   ',' '.join(f"{N}:{a[10][1:]}/{b[10][1:]}" for N,a,b in zip(NL,X,Y)))
    if len(Y)<len(NL): print(y[-300:])
