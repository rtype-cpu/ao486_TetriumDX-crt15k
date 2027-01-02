# ct.py SEED OBJ1 OBJ2 [loop] : a loop entered with several lengths in the real core; same registers, flags, memory? clocks each
import sys,random,struct,subprocess,os
import progs,test
from asm import assemble
M=0xffffffff; d=lambda x:struct.pack('<I',x&M)
RG=dict(zip(range(8),range(8)))
NS=[1,1,2,3,4,5,8,16,40,1,2,3]
def odd_low(s,c,p,H,r,i):            # a constant whose low byte has to be zero isn't
    pos=0; n='P' if 'P' in c else r.choice(['i1','i4'] if p.name=='wh wall' else ['i4'])
    for t in p.code.split():
        if t[0]=='{':
            k,w=t[1:-1].split(':')
            if k==n: s+=b'\xc7\x05'+d(H+pos)+d(c[n]|1+r.randrange(255))
            pos+=int(w)
        else: pos+=len(t)//2
def make(name,seed,tag,NS=NS,paged=False):
    Q=progs.all_(); p=Q[name]; a=assemble(p); mx=max(NS)
    m,_,_=test.case(name,mx,random.Random(seed)); H=test.HEAD; b=bytearray(a['tmpl']); L=len(b)
    if 'j' in a['off']: q,w=a['off']['j']; b[q:]=(-L&((1<<8*w)-1)).to_bytes(w,'little')
    m[H:H+L]=b; E=H+L; odd=int(os.environ.get('ODD','0'))
    if name=='duke holes':       # the 16 endings; the way out
        en=['','881f','887f01','66891f','c1eb10885f02','881fc1eb10885f02','c1eb0866895f01','66891fc1eb10885f02','c1eb10887f03','881fc1eb10887f03','887f01c1eb10887f03','66891fc1eb10887f03','c1eb1066895f02','881fc1eb1066895f02','887f01c1eb1066895f02','891f']
        for k,x in enumerate(en):
            q=H+192+16*k; x=bytes.fromhex(x); x+=b'\xe9'+d(H-(q+len(x)+5)); m[q:q+len(x)]=x
        E=H+144; m[H+p.jo:H+p.jo+4]=d(H+192)
    if name=='wh holes': E=H+p.xo; m[H+p.jo:H+p.jo+4]=d(H+p.jt_at); m[H+p.jt_at:H+p.jt_at+512]=p.tail
    m[E:E+6]=b'\xff\x25'+d(0x2e000)     # jmp [2e000]
    S=0x20000; adr=S; NL=[4]+NS
    for i,N in enumerate(NL):
        _,g,c=test.case(name,N,random.Random(seed*100+i)); s=bytearray(); nxt=S+0x400*(i+1)
        s+=b'\xc7\x05'+d(0x2e000)+d(nxt)
        if 'ca' in c: s+=b'\xc7\x05'+d(c['ca'])+d(N)
        for t in p.code.split(): pass
        pos=0
        for t in p.code.split():
            if t[0]=='{':
                n,w=t[1:-1].split(':'); w=int(w); v=c.get(n,0)
                if n=='a' and name=='duke holes': v=320
                if odd and i%3==2 and n in('i3','i4') and name=='duke holes': v|=5 if n=='i3' and (i&1 or N&1) else 255 if n=='i4' and not N&1 else 0
                if n not in('j','jt'): s+=(b'\xc7\x05'+d(H+pos)+d(v)) if w==4 else (b'\xc6\x05'+d(H+pos)+bytes([v&255]))
                pos+=w
            else: pos+=len(t)//2
        if name=='duke holes': g[1]=g[1]&~255|(N+1); g[7]=test.DST; g[3]=0; g[0]=0
        if name in('wh wall','wh holes'): g[1]=g[1]&~255|N
        if name!='duke slope': g[4]=0x9fff0
        if odd and i%3==2:          # what the unit takes for granted isn't so: the CPU has to do it alone
            r=random.Random(seed*77+i); q=lambda k: g.__setitem__(k,(g[k]^1<<r.randrange(32)) if i&1 else r.getrandbits(32))
            {'wh wall':lambda:odd_low(s,c,p,H,r,i),'wh holes':lambda:odd_low(s,c,p,H,r,i),'wh floor':lambda:odd_low(s,c,p,H,r,i),'duke wall':lambda:q(1),'duke floor':lambda:q(0),'duke slope':lambda:q(3) if i&1 else q(2)}.get(name,lambda:0)()
        for r in range(8): s+=bytes([0xb8+r])+d(g[r])
        o=adr+len(s); s+=b'\xe9'+d(H+(2 if name=='duke floor' and i&1 else 0)-(o+5)); assert len(s)<0x400; m[adr:adr+len(s)]=s; adr=nxt
    m[adr:adr+2]=b'\xeb\xfe'; m[0x100:0x120]=struct.pack('<4Q',0,0x00CF9B000000FFFF,0x00CF93000000FFFF,0)
    v=[0]*4+[0x9fff0]+[0]*3+[S,0x202,0x11,0,0x100,31,0x200,0]
    for s in(16,8,16,16,16,16,0,0): v+=[s,0,0xffffffff,0]
    v+=[0]; f=f'run/{tag}'
    open(f+'.reg','wb').write(struct.pack('<%dI'%len(v),*v)); 
    with open(f+'.mem','wb') as o: o.write(m); o.truncate(64<<20)
    return E,adr,NL
def loader(tag,img):             # the programs go to the unit through its ports first (PU_LOAD, empty memories): code like the BIOS's
    im=open(img,'rb').read(); A,C=0x3000000,0x2ff0000
    with open(f'run/{tag}.reg','r+b') as o: o.seek(32); ip,=struct.unpack('<I',o.read(4)); o.seek(32); o.write(d(C))
    c=b'\xbe'+d(A)+bytes.fromhex('ad66bad8d0efad91e30866badcd0f36febee')+b'\xe9'; c+=d(ip-(C+len(c)+4))
    with open(f'run/{tag}.mem','r+b') as o: o.seek(A); o.write(im); o.seek(C); o.write(c)
def cmpk(n,a):                      # what has to be the same: not what the code behind the loop overwrites
    if n=='duke holes': return a[1:4]+a[5:9]
    if n[:3]=='brr': return a[1:4]+a[5:7]+a[8:9]      # (all loaded anew behind the loop; EBX, ESI: not kept)
    a=a[:9]+[hex(int(a[9],16)&~1)] if n in('wh floor','wh holes') else a[:10]      # (carry: a bit of a pixel)
    return a[:4]+a[5:] if n in('wh holes','duke sprite') else a                              # (EBX: shifted in the last ending)
def run(obj,tag,E,A,H=test.HEAD,irq=0,env={}):
    if os.environ.get('IMG') and obj[-1]=='e': loader(tag,os.environ['IMG'])
    r=subprocess.run([f'core/{obj}/Vtetrium_core',f'run/{tag}',os.environ.get('RET','200000'),'14','1',hex(E),hex(A),hex(H),str(irq)],capture_output=True,text=True,env={**os.environ,**env})
    return r.stdout,open(f'run/{tag}.out','rb').read()
if __name__=='__main__':
    sd=int(sys.argv[1]); o1,o2=sys.argv[2:4]; L=sys.argv[4:] or ['duke wall','duke holes','duke floor','duke slope','doom wall','doom floor','quake depth']
    for n in L:
        t=n.replace(' ','')+str(sd); E,A,NL=make(n,sd,t); (x,mx),(y,my)=run(o1,t,E,A),run(o2,t,E,A)
        X=[l.split() for l in x.split('\n') if l[:1]=='E']; Y=[l.split() for l in y.split('\n') if l[:1]=='E']
        bad=[i for i,(a,b) in enumerate(zip(X,Y)) if cmpk(n,a)!=cmpk(n,b)]; dm=[i for i in range(len(mx)) if mx[i]!=my[i] and not 0x9ffe4<=i<0x9fff0] if mx!=my else []
        print('%-12s'%n,'ends',len(X),len(Y),'of',len(NL),'bad regs',bad[:6],'mem',len(dm),[hex(q) for q in dm[:4]])
        print('   ',' '.join(f"{N}:{a[10][1:]}/{b[10][1:]}" for N,a,b in zip(NL,X,Y)))
        for i in bad[:2]: print('   ',X[i],'\n   ',Y[i])
        if len(Y)<len(NL): print(y[-300:])
