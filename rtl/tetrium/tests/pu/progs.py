# the loops as programs of the unit: ops, constants, registers.  A V S X L B K W names are the unit's banks.
import random
class P:
    def __init__(s,name,V,t8=0,mw=1): s.name=name; s.V=V; s.t8=t8; s.mw=mw; s.ops=[]; s.K={}; s.Ksrc={}; s.R={}; s.Rsrc={}; s.X={}; s.B={}; s.live=[]; s.blive=[]; s.epi=[]
    def k(s,n,src=None):
        if n is None: return None
        if n not in s.K: s.K[n]=len(s.K)
        if src: s.Ksrc[n]=src
        return s.K[n]
    def op(s,**o): s.ops.append(o)
def A(p,n,dst,src,k=None,dist=0,**o): p.op(slot='A',n=n,dst=dst,src=(src,dist),k=k,**o)
def S(p,n,dst,src,r,dist=0,k=None,**o): p.op(slot='S',n=n,dst=dst,src=(src,dist),r=r,k=k,**o)
def L(p,n,dst,ln,x=None,v=None,te=None,k=None,dist=0,**o): p.op(slot='L',n=n,dst=dst,ln=ln,x=x,v=(v,dist) if v else None,te=te,k=k,**o)
def W(p,n,v,k,b=None,dist=0,bd=0,sr=None,sz=2,m=0,**o): p.op(slot='W',n=n,v=(v,dist),k=k,b=(b,bd) if b else None,sr=sr,sz=sz,m=m,**o)
AX,CX,DX,BX,SP,BP,SI,DI=range(8)
def code(h):      # code template with {name} holes: bytes and the holes' offsets
    b=bytearray(); off={}
    for t in h.split():
        if t[0]=='{': n,w=t[1:-1].split(':'); off.setdefault(n,(len(b),int(w))); b+=bytes(int(w))
        else: b+=bytes.fromhex(t)
    return b,off
# see-through walls: behind the loop (144 bytes) something, then from 192 on the 16 endings, which jump back to its start
HOLES=bytearray()
for k,x in enumerate(['','881f','887f01','66891f','c1eb10885f02','881fc1eb10885f02','c1eb0866895f01','66891fc1eb10885f02','c1eb10887f03','881fc1eb10887f03','887f01c1eb10887f03','66891fc1eb10887f03','c1eb1066895f02','881fc1eb1066895f02','887f01c1eb1066895f02','891f']):
    x=bytes.fromhex(x); x+=b'\xe9'+(-(192+16*k+len(x)+5)&0xffffffff).to_bytes(4,'little'); HOLES+=x.ljust(16,b'\0')
def wh_tail(o=-320,top=163,ex=131):   # its endings: the bytes drawn, DEC CL, to the start, or out of the loop
    t=bytearray(); tl=[]; d=lambda x:(x&0xffffffff).to_bytes(4,'little')
    st=lambda c,k: bytes.fromhex(c)+d(o+k)      # (the offsets are the game's to change: not compared)
    w=lambda m,r=0: b'' if not m else st('889f',r) if m==1 else st('88bf',r+1) if m==2 else st('66899f',r)
    for k in range(16):
        lo,hi=k&3,k>>2; x=w(lo) if hi or lo else b''
        if k==15: x=st('899f',0)
        elif k==6: x=bytes.fromhex('c1eb08')+st('66899f',1)
        elif hi: x+=bytes.fromhex('c1eb10')+w(hi,2)
        x+=bytes.fromhex('fec9'); x+=b'\x0f\x85'+d(-(top+32*k+len(x)+6)); q=ex-(top+32*k+len(x)+2); x+=b'\xeb'+bytes([q&255]) if q>=-128 else b'\xe9'+d(q-3); tl.append(len(x)); t+=x.ljust(32,b'\x90')
    return t,tl
def all_():
    Q={}
    # ---- Duke / Blood walls
    p=P('duke wall',['edx','esi','dx','ebp','edi'])
    p.code='c1e9 {n:1} 8bde 81e3 {m:4} 81c2 {i1:4} 81d6 {i2:4} 8a89 {t1:4} 8a9b {t2:4} 8bc5 c1e8 {n2:1} 8a89 {p1:4} 8aab {p2:4} 8bdd c1e110 81e3 {m2:4} 80c2 {bl:1} 8a80 {t3:4} 80d6 {bh:1} 8a9b {t4:4} 81d5 {i3:4} 8a88 {p3:4} 8aab {p4:4} 898f {o:4} 81c7 {a:4} 8bce 73 {j:1}'
    for v,s in (('esi',0),('ebp',0)): pass
    A(p,'edx','edx','dx','i1',1,cw=1); A(p,'esi','esi','esi','i2',1,ci=1,after=['edx']); A(p,'dx','dx','edx','b',h=1,cw=1,after=['esi']); A(p,'ebp','ebp','ebp','i3',1,ci=1,after=['dx']); A(p,'edi','edi','edi','a',1,t=1)
    S(p,'X1','X1','esi','n',1,shr=1); S(p,'X2','X2','esi','n0',1,k='m'); S(p,'X3','X3','ebp','n2',1,shr=1); S(p,'X4','X4','ebp','n0',1,k='m2')
    for i,l in ((1,2),(2,3),(3,0),(4,1)): L(p,f'T{i}',f'T{i}',0,x=f'X{i}',k=f't{i}'); L(p,f'P{i}','PK',l,x=f'X{i}',te=f'T{i}',k=f'p{i}')
    W(p,'st','edi','o','PK',1); W(p,'pr','edi','o',None,1,sz=3)
    p.k('b')
    for n in ('i1','i2','i3','a','m','m2','t1','t2','t3','t4','p1','p2','p3','p4','o'): p.k(n,('c',n,4))
    p.k('b',('cc','bl','bh')); p.Rsrc={'n':'n','n2':'n2','n0':None}; p.live=[('dx',DX),('esi',SI),('ebp',BP),('edi',DI)]
    p.guards=[(CX,'esi',[('n0',None,0)])]
    p.epi=[(DX,'V','dx'),(SI,'V','esi'),(CX,'V','esi'),(BP,'V','ebp'),(DI,'V','edi'),(AX,'XT','X3','T3',None),(BX,'XT','X4','T4',None)]
    Q[p.name]=p
    # ---- Duke / Blood floors (from the loop's top; its first store: the bytes in EBX)
    p=P('duke floor',['su1','sb1','su2','sb2','edi','ebp'])
    p.code=('891f c1c0 {n:1} 25 {m:4} 81ee {ilo:4} 81da {ihi:4} 83ef {s4:1} 8a88 {t:4} 8bc2 c1c0 {n:1} 25 {m:4} 81ee {ilo:4} 81da {ihi:4} 8ab9 {p:4} 8a88 {t:4} 8bc2 c1c0 {n:1} 8a99 {p:4} 25 {m:4} c1e310 81ee {ilo:4} 81da {ihi:4} 8a88 {t:4} 8bc2 c1c0 {n:1} 25 {m:4} '
            '81ee {ilo:4} 81da {ihi:4} 8ab9 {p:4} 8a88 {t:4} 8bc2 83ed {s5:1} 90 8a99 {p:4} 0f83 {j:4}')
    for i in range(1,5):
        a,b=('su2','sb2') if i%2 else ('su1','sb1'); c,d=('su1','sb1') if i%2 else ('su2','sb2'); ds=1 if i==1 else 0; q=(lambda z:f'{z}{i-1}' if i>1 else f'{z}4')
        A(p,f'u{i}',c,a,'ilo',ds,sub=1,cw=1,pn=q('u')); A(p,f'b{i}',d,b,'ihi',ds,sub=1,ci=1,pn=q('b'),after=[f'u{i}'],cyof=f'u{i}')
        if i==1: S(p,'X1','X1','sb2','n',1,k='m',pn='b4')
        else: S(p,f'X{i}',f'X{i}',b,'n',0,k='m',pn=f'b{i-1}')
        L(p,f'T{i}',f'T{i}',0,x=f'X{i}',k='t'); L(p,f'P{i}','PK',{1:3,2:2,3:1,4:0}[i],te=f'T{i}',k='p0')
    A(p,'edi','edi','edi','s4',1,sub=1); A(p,'ebp','ebp','ebp','s5',1,sub=1,t=1); W(p,'st','edi',None,'PK',1,1,kz=1); W(p,'pr','edi',None,None,1,sz=3,kz=1)
    for n in ('m','ilo','ihi','t'): p.k(n,('c',n,4))
    p.k('p0',('cg','p',CX)); p.k('cxh',('g0',CX)); p.k('s4',('s','s4')); p.k('s5',('s','s5')); p.Rsrc={'n':'-n'}; p.live=[('su2',SI),('sb2',DX),('edi',DI),('ebp',BP)]; p.blive=[('PK',BX)]
    p.guards=[(AX,'sb2',[('n0',None,0)])]
    p.epi=[(SI,'V','su2'),(DX,'V','sb2'),(AX,'V','sb2'),(DI,'V','edi'),(BP,'V','ebp'),(CX,'T','T4','cxh'),(BX,'PK')]
    p.e2=2
    Q[p.name]=p
    # ---- see-through walls
    p=P('duke holes',['ebp','esi','edx','ecx','edi','cnt'])
    p.code=('fec9 0f8488000000 8bc5 8bde c1e8 {n:1} c1eb {n:1} 81c5 {i1:4} 81c6 {i2:4} 8a80 {t1:4} 8a9b {t2:4} 3cff 12d2 80fbff 12d2 8a9b {p2:4} 8ab8 {p1:4} 8bc2 c1e8 {n:1} c1e310 8a80 {t3:4} 3cff 12d2 81c2 {i3:4} 8ab8 {p3:4} 8bc1 c1e8 {n:1} 81c1 {i4:4} 8a80 {t4:4} 3cff 12d2 8a98 {p4:4} c0e204 33c0 81c7 {a:4} 8ac2 05 {jt:4} ffe0')
    p.eo=8; p.xo=144; p.z8=1; p.low0=['i3','i4']; p.jo=134; p.tail=HOLES
    for i,(r,k) in enumerate((('ebp','i1'),('esi','i2'),('edx','i3'),('ecx','i4')),1):
        A(p,r,r,r,k,1); S(p,f'X{i}',f'X{i}',r,'n',1,shr=1); L(p,f'T{i}',f'T{i}',0,x=f'X{i}',k=f't{i}'); L(p,f'P{i}','PK',{1:0,2:1,3:2,4:3}[i] if 0 else {1:3,2:2,3:1,4:0}[i],x=f'X{i}',te=f'T{i}',k=f'p{i}')
    A(p,'edi','edi','edi','a',1); A(p,'cnt','cnt','cnt','m1',1,t=2); W(p,'st','edi',None,'PK',0,m=1,kz=1); W(p,'pr','edi',None,None,0,sz=3,kz=1)
    for n in ('i1','i2','i3','i4','a','t1','t2','t3','t4','p1','p2','p3','p4','jt'): p.k(n,('c',n,4))
    p.k('m1',('i',-1)); p.k('mff',('i',0xff))
    p.Rsrc={'n':'n'}; p.live=[('ebp',BP),('esi',SI),('edx',DX),('ecx',CX),('edi',DI),('cnt',CX)]; p.es2=[('cnt','mff',0,7),('ecx','mhi',1,7)]
    p.k('mhi',('i',-256))
    p.epi=[(BP,'V','ebp'),(SI,'V','esi'),(DX,'VM','edx'),(AX,'KM','jt'),(CX,'XS',7),(DI,'V','edi'),(BX,'PK')]
    Q[p.name]=p
    # ---- Witchaven: walls (Duke's in another order, one count in CL)
    p=P('wh wall',['ecx','ebp','esi','edx','edi','cnt'])
    p.code=('8bc1 c1e8 {n:1} 81c1 {i1:4} 8a80 {t1:4} 8ab8 {p1:4} 8bc5 c1e8 {n:1} 81c5 {i2:4} 8a80 {t2:4} 81c7 {a:4} 8a98 {p2:4} 8bc6 c1e8 {n:1} c1e310 8a80 {t3:4} 81c6 {i3:4} 8ab8 {p3:4} '
            '8bc2 c1e8 {n:1} 81c2 {i4:4} 8a80 {t4:4} fec9 8a98 {p4:4} 899f {o:4} 75 {j:1}')
    p.z8=1; p.low0=['i1','i4']
    for i,r in enumerate(('ecx','ebp','esi','edx'),1):
        A(p,r,r,r,f'i{i}',1,cw=int(i==4)); S(p,f'X{i}',f'X{i}',r,'n',1,shr=1); L(p,f'T{i}',f'T{i}',0,x=f'X{i}',k=f't{i}'); L(p,f'P{i}','PK',4-i,x=f'X{i}',te=f'T{i}',k=f'p{i}')
    A(p,'edi','edi','edi','a',1); A(p,'cnt','cnt','cnt','m1',1,t=2,cf=1,after=['edx']); W(p,'st','edi','o','PK',0); W(p,'pr','edi','o',None,0,sz=3)
    for n in ('i1','i2','i3','i4','a','o','t1','t2','t3','t4','p1','p2','p3','p4'): p.k(n,('c',n,4))
    p.k('m1',('i',-1)); p.k('mff',('i',0xff)); p.k('mhi',('i',-256)); p.Rsrc={'n':'n'}
    p.live=[('ecx',CX),('ebp',BP),('esi',SI),('edx',DX),('edi',DI),('cnt',CX)]; p.es2=[('cnt','mff',0,7),('ecx','mhi',1,7)]
    p.epi=[(BP,'V','ebp'),(SI,'V','esi'),(DX,'V','edx'),(CX,'XS',7),(DI,'V','edi'),(AX,'XT','X4','T4',None),(BX,'PK')]; Q[p.name]=p
    # ---- Witchaven: floors.  AL, DL: the second coordinate's top byte, its carry stays in the byte
    p=P('wh floor',['su1','sb1','su2','sb2','edi','ebp'])
    px=lambda i:(('8d90 {P:4} 25 {m:4}','8d82 {P:4} 81e2 {m:4}')[i&1],('c1c0 {n:1}','c1c2 {n:1}')[i&1],'81c6 {E:4}',('80d2 {b:1}','14 {b:1}')[i&1],('8a88 {t:4}','8a8a {t:4}')[i&1])
    a1,a2,a3,a4=map(px,(1,2,3,4))
    p.code=' '.join([*a1,a2[0],'8a99 {p:4}',*a2[1:],a3[0],'8ab9 {p:4}',*a3[1:4],'c1e310',a3[4],a4[0],'8a99 {p:4}',*a4[1:],'83c7 {s4:1} 8ab9 {p:4} c1c310 4d 891f 0f85 {j:4}'])
    for i in range(1,5):
        a,b=('su2','sb2') if i%2 else ('su1','sb1'); c,d=('su1','sb1') if i%2 else ('su2','sb2'); ds=1 if i==1 else 0; q=(lambda z:f'{z}{i-1}' if i>1 else f'{z}4')
        A(p,f'u{i}',c,a,'E',ds,cw=1,pn=q('u')); A(p,f'b{i}',d,b,'P',ds,ci=1,h8=1,pn=q('b'),after=[f'u{i}'],cyof=f'u{i}')
        if i==1: S(p,'X1','X1','sb2','n',1,k='m',pn='b4')
        else: S(p,f'X{i}',f'X{i}',b,'n',0,k='m',pn=f'b{i-1}')
        L(p,f'T{i}',f'T{i}',0,x=f'X{i}',k='t'); L(p,f'P{i}','PK',i-1,te=f'T{i}',k='p0')
    A(p,'edi','edi','edi','s4',1); A(p,'ebp','ebp','ebp','m1',1,t=2); W(p,'st','edi',None,'PK',0,kz=1); W(p,'pr','edi',None,None,0,sz=3,kz=1)
    p.k('P',('dl','P','b')); p.k('m',('rot','m','n')); p.k('E',('c','E',4)); p.k('t',('c','t',4)); p.k('p0',('cg','p',CX)); p.k('cxh',('g0',CX)); p.k('s4',('s','s4')); p.k('m1',('i',-1)); p.Rsrc={'n':'-n'}
    p.live=[('su2',SI),('sb2',DX),('edi',DI),('ebp',BP)]
    p.epi=[(SI,'V','su2'),(DX,'V','sb2'),(AX,'X','X4'),(DI,'V','edi'),(BP,'V','ebp'),(CX,'T','T4','cxh'),(BX,'PK')]; Q[p.name]=p
    # ---- Witchaven: sprites, one pixel a turn; AL keeps the byte drawn last
    p=P('wh sprite',['edx','edi','ecx'],t8=1,mw=2); p.code='8bda c1eb {n:1} 8a1c1e 80fbff 7408 8a83 {p:4} 8807 03d5 81c7 {a:4} 49 75 {j:1}'
    A(p,'edx','edx','edx','bp',1); A(p,'edi','edi','edi','a',1); A(p,'ecx','ecx','ecx','m1',1,t=2); S(p,'X','X','edx','n',1,shr=1)
    L(p,'T','T',0,x='X',k='si'); L(p,'P','P',0,x='X',te='T',k='p'); W(p,'st','edi',None,'P',1,kz=1,sz=0,m=1); W(p,'pr','edi',None,None,1,sz=3,kz=1)
    p.k('axh',('g0',AX)); p.k('bp',('g',BP)); p.k('si',('g',SI)); p.k('a',('c','a',4)); p.k('p',('c','p',4)); p.k('m1',('i',-1)); p.Rsrc={'n':'n'}
    p.live=[('edx',DX),('edi',DI),('ecx',CX)]; p.blive=[('L',AX)]
    p.epi=[(DX,'V','edx'),(DI,'V','edi'),(CX,'V','ecx'),(BX,'XT','X','T',None),(AX,'AL','axh')]; Q[p.name]=p
    # ---- Witchaven: see-through walls, 16 endings of 32 bytes each
    p=P('wh holes',['ecx','ebp','esi','edx','edi','cnt'])
    p.code=('32d2 8bc1 c1e8 {n:1} 81c1 {i1:4} 8a80 {t1:4} 3cff 12d2 8ab8 {p1:4} 8bc5 c1e8 {n:1} 81c5 {i2:4} 8a80 {t2:4} 3cff 12d2 8a98 {p2:4} 8bc6 c1e8 {n:1} c1e310 8a80 {t3:4} 3cff 12d2 81c6 {i3:4} 8ab8 {p3:4} '
            '8bc2 c1e8 {n:1} 81c2 {i4:4} 8a80 {t4:4} 3cff 12d2 8a98 {p4:4} 81c7 {a:4} 8ac2 c1e005 05 {jt:4} ffe0')
    p.z8=1; p.low0=['i1','i4']; p.jo=125; p.jt_at=163; p.xo=131; p.skip=1; p.tail,p.tl=wh_tail(); z=wh_tail(0x1111)[0]; p.tmk=[255*(i%32<p.tl[i//32] and (z[i>>2<<2:][:4]==p.tail[i>>2<<2:][:4] or z[i]==p.tail[i])) for i in range(512)]
    for i,r in enumerate(('ecx','ebp','esi','edx'),1):
        A(p,r,r,r,f'i{i}',1); S(p,f'X{i}',f'X{i}',r,'n',1,shr=1); L(p,f'T{i}',f'T{i}',0,x=f'X{i}',k=f't{i}'); L(p,f'P{i}','PK',4-i,x=f'X{i}',te=f'T{i}',k=f'p{i}')
    A(p,'edi','edi','edi','a',1); A(p,'cnt','cnt','cnt','m1',1,t=2); W(p,'st','edi','o','PK',0,m=1); W(p,'pr','edi','o',None,0,sz=3)
    for n in ('i1','i2','i3','i4','a','t1','t2','t3','t4','p1','p2','p3','p4','jt'): p.k(n,('c',n,4))
    p.k('o',('to',163+32+2,4)); p.k('m1',('i',-1)); p.k('mff',('i',0xff)); p.k('mhi',('i',-256)); p.Rsrc={'n':'n'}
    p.live=[('ecx',CX),('ebp',BP),('esi',SI),('edx',DX),('edi',DI),('cnt',CX)]; p.es2=[('cnt','mff',0,7),('ecx','mhi',1,7)]
    p.epi=[(BP,'V','ebp'),(SI,'V','esi'),(DX,'VM','edx',1),(AX,'KM','jt',2),(CX,'XS',7),(DI,'V','edi'),(BX,'PK')]; Q[p.name]=p
    # ---- Duke: a single column of a wall; of a sprite or see-through wall
    p=P('duke col',['edx','edi','ecx'],t8=1,mw=2); p.code='8bda c1eb {n:1} 81c7 {a:4} 8a1c1e 03d0 49 8a5c1d00 881f 75 {j:1}'
    A(p,'edx','edx','edx','ax',1,cw=1); A(p,'edi','edi','edi','a',1); A(p,'ecx','ecx','ecx','m1',1,t=2,cf=1,after=['edx']); S(p,'X','X','edx','n',1,shr=1)
    L(p,'T','T',0,x='X',k='si'); L(p,'P','P',0,x='X',te='T',k='bp'); W(p,'st','edi',None,'P',0,kz=1,sz=0); W(p,'pr','edi',None,None,0,sz=3,kz=1)
    p.k('ax',('g',AX)); p.k('bp',('g',BP)); p.k('si',('g',SI)); p.k('a',('c','a',4)); p.k('m1',('i',-1)); p.Rsrc={'n':'n'}; p.live=[('edx',DX),('edi',DI),('ecx',CX)]
    p.epi=[(DX,'V','edx'),(DI,'V','edi'),(CX,'V','ecx'),(BX,'XT','X','P',None)]; Q[p.name]=p
    p=P('duke sprite',['edx','edi','ecx'],t8=1,mw=2); p.code='8bda c1eb {n:1} 8a1c1e 80fbff 7406 8a5c1d00 881f 03d0 81c7 {a:4} 83e901 73 {j:1}'
    A(p,'edx','edx','edx','ax',1); A(p,'edi','edi','edi','a',1); A(p,'ecx','ecx','ecx','e2',1,sub=1,t=1); S(p,'X','X','edx','n',1,shr=1)
    L(p,'T','T',0,x='X',k='si'); L(p,'P','P',0,x='X',te='T',k='bp'); W(p,'st','edi',None,'P',1,kz=1,sz=0,m=1); W(p,'pr','edi',None,None,1,sz=3,kz=1)
    p.k('ax',('g',AX)); p.k('bp',('g',BP)); p.k('si',('g',SI)); p.k('a',('c','a',4)); p.k('e2',('i',1)); p.Rsrc={'n':'n'}; p.live=[('edx',DX),('edi',DI),('ecx',CX)]
    p.epi=[(DX,'V','edx'),(DI,'V','edi'),(CX,'V','ecx'),(BX,'XT','X','P',None)]; Q[p.name]=p      # (BL after a clear pixel: the palette's byte, not FF; not read)
    # ---- TekWar: a wall's single column (the floors, sprites and wider walls are Witchaven's)
    p=P('tw col',['edx','edi','ecx'],t8=1,mw=2); p.code='8bda c1eb {n:1} 81c7 {a:4} 8a1c1e 81c2 {i:4} 49 8a83 {p:4} 8807 75 {j:1}'
    A(p,'edx','edx','edx','i',1,cw=1); A(p,'edi','edi','edi','a',1); A(p,'ecx','ecx','ecx','m1',1,t=2,cf=1,after=['edx']); S(p,'X','X','edx','n',1,shr=1)
    L(p,'T','T',0,x='X',k='si'); L(p,'P','P',0,x='X',te='T',k='p'); W(p,'st','edi',None,'P',0,kz=1,sz=0); W(p,'pr','edi',None,None,0,sz=3,kz=1)
    p.k('axh',('g0',AX)); p.k('i',('c','i',4)); p.k('p',('c','p',4)); p.k('si',('g',SI)); p.k('a',('c','a',4)); p.k('m1',('i',-1)); p.Rsrc={'n':'n'}; p.live=[('edx',DX),('edi',DI),('ecx',CX)]
    p.epi=[(DX,'V','edx'),(DI,'V','edi'),(CX,'V','ecx'),(BX,'XT','X','T',None),(AX,'T','P','axh')]; Q[p.name]=p
    # ---- slopes: one pixel a turn
    p=P('duke slope',['esi','edi','ebp','esp','cnt'])
    p.code='c1eb {n:1} 03f1 c1ea {n2:1} 81e3 {m:4} 03f8 81c5 {a:4} 8a9413 {t:4} 8b9c24 {d:4} 83ec04 8a0413 8bde 884500 8bd7 ff0d {ca:4} 75 {j:1}'
    A(p,'esi','esi','esi','cx',1); A(p,'edi','edi','edi','axh',1,t8=('P',1)); A(p,'ebp','ebp','ebp','a',1); A(p,'esp','esp','esp','m4',1); A(p,'cnt','cnt','cnt','m1',1,t=2)
    S(p,'Xa','Xa','edi','n2',1,shr=1); S(p,'X','X','esi','n',1,k='m',shr=1,acc='Xa')
    L(p,'T','T',0,x='X',k='t'); L(p,'Bs','K:pb',0,v='esp',dist=1,k='d',sz=1); L(p,'P','P',0,x='Xa',te='T',k='pb',kdep='Bs')
    W(p,'st','ebp',None,'P',0,kz=1,sz=0); W(p,'pr','ebp',None,None,1,sz=3,kz=1)
    for n in ('m','a','t','d'): p.k(n,('c',n,4))
    p.k('cx',('g',CX)); p.k('axh',('g0',AX)); p.k('m4',('i',-4)); p.k('m1',('i',-1)); p.k('pb')
    p.Rsrc={'n':'n','n2':'n2'}; p.live=[('esi',SI),('edi',DI),('ebp',BP),('esp',SP)]; p.cnt='cnt'; p.blive=[('P',AX)]
    p.guards=[(BX,'esi',[('n0',None,0)]),(DX,'edi',[('n0',None,0)])]
    p.epi=[(SI,'V','esi'),(DI,'V','edi'),(BP,'V','ebp'),(SP,'V','esp'),(BX,'V','esi'),(DX,'V','edi'),(AX,'T','P','axh')]; Q[p.name]=p
    # ---- Doom, original: walls, two pixels a turn
    p=P('doom wall',['e1','e2','edi','cnt'],t8=1,mw=2)
    p.code='8bcd 81c5 {s:4} 8807 c1e9 {c:1} 8bd5 81c5 {s:4} 885f {o:1} c1ea {c:1} 8a040e 81c7 {d:4} 8a1c16 ff0d {ca:4} 8a00 8a1b 75 {j:1}'
    A(p,'e1','e1','e2','s',1); A(p,'e2','e2','e1','s'); A(p,'edi','edi','edi','d',1); A(p,'cnt','cnt','cnt','m1',1,t=2)
    S(p,'X1','X1','e2','c',1,shr=1); S(p,'X2','X2','e1','c',0,shr=1)
    for i,r,h in ((1,AX,'axh'),(2,BX,'bxh')): L(p,f'T{i}',f'T{i}',0,x=f'X{i}',k='si'); L(p,f'P{i}',f'P{i}',0,te=f'T{i}',k=h)
    W(p,'s1','edi',None,'P1',1,1,kz=1,sz=0); W(p,'s2','edi','o','P2',1,1,sz=0); p.probe_s=1
    for n in ('s','d'): p.k(n,('c',n,4))
    p.k('o',('s','o')); p.k('si',('g',SI)); p.k('axh',('g0',AX)); p.k('bxh',('g0',BX)); p.k('m1',('i',-1))
    p.Rsrc={'c':'c'}; p.live=[('e2',BP),('edi',DI)]; p.cnt='cnt'; p.blive=[('P1',AX),('P2',BX)]
    p.epi=[(BP,'V','e2'),(DI,'V','edi'),(AX,'T','P1','axh'),(BX,'T','P2','bxh'),(CX,'X','X1'),(DX,'X','X2')]; Q[p.name]=p
    # ---- Doom, original: floors, two pixels a turn
    p=P('doom floor',['e1','e2','edi','cnt'],t8=1,mw=2)
    p.code='0fa4e916 8a33 0fa4e906 81c5 {s:4} 81e1ff0f0000 668917 0fa4ea16 83c702 0fa4ea06 81c5 {s:4} 81e2ff0f0000 8a040e 8a1c16 ff0d {ca:4} 8a10 75 {j:1}'
    A(p,'e1','e1','e2','s',1); A(p,'e2','e2','e1','s'); A(p,'edi','edi','edi','two',1); A(p,'cnt','cnt','cnt','m1',1,t=2)
    for i,e,d in ((1,'e2',1),(2,'e1',0)): S(p,f'Xa{i}',f'Xa{i}',e,'r26',d,k='m3f'); S(p,f'X{i}',f'X{i}',e,'r4',d,k='mfc0',acc=f'Xa{i}')
    for i,ln,h in ((1,0,'axh'),(2,1,'bxh')): L(p,f'T{i}',f'T{i}',0,x=f'X{i}',k='si'); L(p,f'P{i}','PK',ln,te=f'T{i}',k=h,)
    W(p,'st','edi',None,'PK',1,1,kz=1,sz=1); p.late2=1
    p.k('s',('c','s',4)); p.k('two',('i',2)); p.k('m1',('i',-1)); p.k('m3f',('i',0x3f)); p.k('mfc0',('i',0xfc0)); p.k('si',('g',SI)); p.k('axh',('g0',AX)); p.k('bxh',('g0',BX))
    p.Rsrc={'r26':('i',26),'r4':('i',4)}; p.live=[('e2',BP),('edi',DI)]; p.cnt='cnt'; p.floor=1; p.blive=[('PK',DX)]
    p.epi=[(BP,'V','e2'),(DI,'V','edi'),(CX,'X','X1'),(AX,'T','T1','axh'),(BX,'T','T2','bxh'),(DX,'XT','X2','PK',None)]; Q[p.name]=p
    # ---- Rise of the Triad: floors, two pixels a turn (Doom's for a texture of 128 x 128, every dot stored by itself)
    p=P('rott floor',['e1','e2','edi','cnt'],t8=1,mw=2)
    p.code='0fa4e917 0fa4e907 81c5 {s:4} 8807 81e1ff3f0000 0fa4ea17 0fa4ea07 81c5 {s:4} 885f {o:1} 81e2ff3f0000 8a040e 83c702 8a1c16 ff0d {ca:4} 8a00 8a1b 75 {j:1}'
    A(p,'e1','e1','e2','s',1); A(p,'e2','e2','e1','s'); A(p,'edi','edi','edi','two',1); A(p,'cnt','cnt','cnt','m1',1,t=2)
    for i,e,d in ((1,'e2',1),(2,'e1',0)): S(p,f'Xa{i}',f'Xa{i}',e,'r25',d,shr=1); S(p,f'X{i}',f'X{i}',e,'r2',d,k='m3f80',acc=f'Xa{i}')
    for i,h in ((1,'axh'),(2,'bxh')): L(p,f'T{i}',f'T{i}',0,x=f'X{i}',k='si'); L(p,f'P{i}',f'P{i}',0,te=f'T{i}',k=h)
    W(p,'s1','edi',None,'P1',1,1,kz=1,sz=0); W(p,'s2','edi','o','P2',1,1,sz=0); p.probe_s=1
    p.k('s',('c','s',4)); p.k('o',('s','o')); p.k('two',('i',2)); p.k('m1',('i',-1)); p.k('m3f80',('--','m3e80','mhi')); p.k('si',('g',SI)); p.k('axh',('g0',AX)); p.k('bxh',('g0',BX))
    p.Rsrc={'r25':None,'r2':('i',2)}; p.live=[('e2',BP),('edi',DI)]; p.cnt='cnt'; p.blive=[('P1',AX),('P2',BX)]
    p.epi=[(BP,'V','e2'),(DI,'V','edi'),(AX,'T','P1','axh'),(BX,'T','P2','bxh'),(CX,'X','X1'),(DX,'X','X2')]; Q[p.name]=p
    # ---- FastDoom / Heretic / Hexen columns: one pixel a turn (unrolled code: a count)
    p=P('fast col',['e','d'],t8=1,mw=2); p.code='{dk:4}'
    A(p,'e','e','e','cx',1); A(p,'d','d','d','sd',1,t=3); S(p,'X','X','e','r25',0,shr=1)
    L(p,'T','T',0,x='X',k='si',xd=1); L(p,'P','P',0,te='T',k='axh'); W(p,'st','d','db','P',1,sz=0)
    p.k('cx',('g',CX)); p.k('si',('g',SI)); p.k('axh',('g0',AX)); p.k('sd',('i',-80)); p.Rsrc={'r25':('i',25)}; p.blive=[]; p.k('db',('g',DI)); p.k('dk',('c','dk',4)); p.live=[('e',DX),('d','dk')]; p.epi=[(DX,'V','e')]; Q[p.name]=p
    # ---- Dark Forces: walls with and without shading, floors (unrolled; un: length up to ModRM, offsets' step, its wrap, shortest run in bytes)
    for nm,c,sh in (('df wall','8a441d00 03d1 8a00 0fa4d310 23de 88 {mr:1}',1),('df plain','8a441d00 03d1 0fa4d310 23de 88 {mr:1}',0)):
        p=P(nm,['e','d'],t8=1,mw=1); p.code=c; p.mrm=0x07; p.un=(16 if sh else 14,80,0,80)
        A(p,'e','e','e','cx',1); A(p,'d','d','d','sd',1,t=3); S(p,'X','X','e','r16',1,k='m')
        L(p,'T','T',0,x='X',k='bp')
        if sh: L(p,'P','P',0,te='T',k='axh')
        W(p,'st','d','di','P' if sh else 'T',1,sz=0); W(p,'pr','d','di',None,1,sz=3)
        p.k('cx',('g',CX)); p.k('m',('g',SI)); p.k('bp',('g',BP)); p.k('axh',('g0',AX)); p.k('di',('g',DI)); p.k('sd',('i',-80)); p.k('dk',('dd',))
        p.Rsrc={'r16':('i',16)}; p.live=[('e',DX),('d','dk')]; p.es=('e','r16','m')
        p.guards=[(BX,'e',[('r16','m',0)]),('zero',SI,[('r16',None,1)])]
        p.epi=[(DX,'V','e'),(AX,'T','P' if sh else 'T','axh'),(BX,'XS',6)]; Q[p.name]=p
    # its sprites (z8 in unrolled code: 0 is the clear pixel.  AL after a clear pixel isn't what the code leaves: POPA follows)
    p=P('df sprite',['e','d'],t8=1,mw=1); p.code='33c0 0fa4d010 8a5c0500 03d1 0adb 74 {jd:1} 8a03 88 {mr:1}'; p.mrm=0x07; p.un=(20,80,0,80); p.z8=1
    A(p,'e','e','e','cx',1); A(p,'d','d','d','sd',1,t=3); S(p,'X','X','e','r16',1,shr=1); L(p,'T','T',0,x='X',k='bp'); L(p,'P','P',0,te='T',k='bxh')
    W(p,'st','d','di','P',1,sz=0,m=1); W(p,'pr','d','di',None,1,sz=3)
    p.k('cx',('g',CX)); p.k('bp',('g',BP)); p.k('bxh',('g0',BX)); p.k('di',('g',DI)); p.k('sd',('i',-80)); p.k('dk',('dd',))
    p.Rsrc={'r16':('i',16)}; p.live=[('e',DX),('d','dk')]
    p.epi=[(DX,'V','e'),(AX,'XT','X','P',None),(BX,'T','T','bxh')]; Q[p.name]=p
    p=P('df floor',['u','c','d','z'],mw=1); p.code='8a042b 0fa4f316 0fa4f306 8a00 23d9 03f7 88 {mr:1}'; p.mrm=0x02; p.un=(19,0x3e80,0xbb7f,110)
    A(p,'u','u','u','di',1); A(p,'c','c','d','m3e80',1,cw=1); A(p,'d','d','c','wr4',sel=1,after=['c']); A(p,'z','z','d','zero',1,t=2)
    S(p,'Xa','Xa','u','r26',1,k='m3f'); S(p,'X','X','u','r4',1,k='mm',acc='Xa')
    L(p,'T','T',0,x='X',k='bp'); L(p,'P','P',0,te='T',k='axh'); W(p,'st','d','dx','P',1,sz=0); W(p,'pr','d','dx',None,1,sz=3)
    p.k('di',('g',DI)); p.k('mm',('g6',CX)); p.k('bp',('g',BP)); p.k('axh',('g0',AX)); p.k('dx',('g',DX)); p.k('dk',('dd',))
    for k in ('m3e80','wr4','zero','m3f'): p.k(k,('i',0))
    p.Rsrc={'r26':('i',26),'r4':('i',4)}; p.live=[('u',(SI,'di')),('d','dk')]; p.es2=[('u','m3f',0,7,'r26'),('u','mm',1,7,'r4')]
    p.guards=[(BX,'u',[('r26','m3f',0),('r4','mm',0)]),('mfc0',CX,[('r26','mfc0',0),('r26',None,1)])]
    p.epi=[(AX,'T','P','axh'),(SI,'V','u','di'),(BX,'XS',7)]; Q[p.name]=p
    # ---- Quake depth values, four a turn
    p=P('quake depth',['z1','z2','z3','z4','edi','cnt'])
    p.code='89d0 01da c1e8 {n:1} 89d6 01da 81e6 {m:4} 09f0 89d5 8907 01da c1ed {n:1} 89d6 01da 81e6 {m:4} 09f5 896f {d:1} 83c7 {a:1} 49 75 {j:1}'
    for i in range(1,5): A(p,f'z{i}',f'z{i}',f'z{i-1}' if i>1 else 'z4','bx',0 if i>1 else 1)
    A(p,'edi','edi','edi','a',1); A(p,'cnt','cnt','cnt','m1',1,t=2)
    S(p,'a','Xa','z4','n',1,shr=1); S(p,'b','X1','z1','n0',0,k='m',acc='a'); S(p,'c','Xc','z2','n',0,shr=1); S(p,'e','X2','z3','n0',0,k='m',acc='c')
    W(p,'s1','edi',None,None,1,sr='b',kz=1); W(p,'s2','edi','d',None,1,sr='e')
    p.k('m',('c','m',4)); p.k('bx',('g',BX)); p.k('a',('s','a')); p.k('d',('s','d')); p.k('m1',('i',-1)); p.Rsrc={'n':'n','n0':None}; p.live=[('z4',DX),('edi',DI),('cnt',CX)]
    p.epi=[(DX,'V','z4'),(DI,'V','edi'),(CX,'V','cnt'),(AX,'X','X1'),(BP,'X','X2'),(SI,'XS',6)]; p.es=('z3','n0','m'); Q[p.name]=p
    # ---- Quake lighting: four pixels a turn (unrolled: a count)
    p=P('quake light',['u1','u2','u3','u4','d','cnt'])
    p.code='{tb:4} {cntk:4}'
    for i in range(1,5):
        q,d=(f'u{i-1}',0) if i>1 else ('u4',1)
        A(p,f'u{i}',f'u{i}',q,'bp',d); S(p,f'M{i}',f'M{i}',q,'n0',d,k='ff00'); L(p,f'T{i}',f'T{i}',0,v='d',dist=1,k=f'e{i}'); L(p,f'P{i}','PK',i-1,x=f'M{i}',te=f'T{i}',k='tb')
    A(p,'d','d','d','four',1); A(p,'cnt','cnt','cnt','m1',1,t=2); W(p,'st','d','dd','PK',1); W(p,'pr','d','dd',None,1,sz=3)
    p.k('tb',('c','tb',4)); p.k('bp',('g',BP)); p.k('ff00',('i',0xff00)); p.k('dd',('g',DI)); p.k('four',('i',4)); p.k('m1',('i',-1)); [p.k(f'e{i}',('i',i-1)) for i in range(1,5)]
    p.Rsrc={'n0':None}; p.live=[('u4',DX),('d',SI),('cnt',CX)]; p.epi=[(DX,'V','u4'),(SI,'V','d'),(CX,'V','cnt')]; Q[p.name]=p
    # ---- Descent: perspective walls with light, 16 pixels between two divides.  Pieces of its code (the see-through version of the
    # 16 pixels lies between, and isn't compared)
    PX=['8bc6 c1e81a 660fa4f006 03f2 268a00 8ae7 03dd 8a%s {tab%d:4}'%('a8' if i&1 else '88',i)+((' c1c9 {n16:1}' if i==1 else ' c1c910') if i&1 else '')+(' 890f 83c704' if i&3==3 else '') for i in range(16)]
    DESC=('031d {dU:4} 032d {dV:4} 030d {dW:4} 0f8407ffffff 53 51 55 57 8bc3 8bd3 c1e004 c1fa1c f7f9 c1e00c 8bd8 8bc5 8bd5 c1e004 c1fa1c f7f9 8b0d {uA:4} 8b3d {vA:4} c1e0 {n12:1} 8be8 8bc1 c1e806 '
          '8bf7 c1e60a 668bf0 8bc3 2bc1 c1f8 {n10:1} 8bd5 2bd7 c1e206 668bd0 891d {uB:4} 892d {vB:4} 5f 8b1d {lA:4} 8b2d {dl:4} f705 {tr:4} ffffffff 0f8405020000 {see:517} '
          +' '.join(PX)+' 891d {lB:4} 5d 59 5b ff0d {cA:4} 0f8599fbffff')
    # v1: the pixels alone, behind the divides; four a turn, four turns, never left half way
    p=P('descent v1',['e','l','q','d','cnt']); p.code=DESC; p.skip=1; p.nh=1; p.eo2=0x296; p.xo2=0x452; p.xo=0; t=dict(d=9,cnt=6,st=19,pr=2,M=18)
    for i in range(4):
        d=0 if i else 1; pe=f'e{i or 4}'; pl=f'l{i or 4}'; ln='q' if i==3 else 'l'
        A(p,f'e{i+1}','e','e','step',d,pn=pe); A(p,f'l{i+1}','q' if i==2 else 'l',ln,'dl',d,pn=pl)
        S(p,f'Xa{i}','X','e','r10',d,k='m3f',pn=pe); S(p,f'X{i}','X','e','r20',d,k='mfc0',acc=f'Xa{i}',pn=pe)
        L(p,f'T{i}',f'T{i//3}',0,x='X',k='es',px=f'X{i}'); L(p,f'P{i}','PK',i,v=ln,dist=d,pn=pl,te=f'T{i//3}',pt=f'T{i}',k='tab',h=1)
        t.update({f'e{i+1}':2*i+1,f'l{i+1}':2*i+8,f'Xa{i}':2*i,f'X{i}':2*i+1,f'T{i}':2*i+2,f'P{i}':2*i+7})
    A(p,'d','d','d','four',1); A(p,'cnt','cnt','cnt','m1',1,t=2); W(p,'st','d','zero','PK',1); W(p,'pr','d','zero',None,1,sz=3); S(p,'M','M','q','n0',0,k='ff00')
    p.fix=(10,t); p.k('step',('g',DX)); p.k('dl',('g',BP)); p.k('es',('es',)); p.k('tab',('c','tab0',4)); [p.k(k) for k in('m3f','mfc0','ff00','four','m1','zero')]
    p.Rsrc={'n0':None,'r10':'n10','r20':'-n12'}; p.live=[('e',SI),('l',BX),('d',DI),('cnt','four')]
    p.epi=[(SI,'V','e'),(BX,'V','l'),(DI,'V','d'),(AX,'XT','M','T1',None),(CX,'PK')]; Q[p.name]=p
    # v2: the whole loop, a turn is 16 pixels and both divides (tetrium_pudiv); a = when the pixels begin
    p=P('descent v2',['e','l','U','V','W','d','cnt','q']); p.code=DESC; p.skip=1; p.xo2=0x467; p.xo=0; a=44
    t=dict(W=0,U=6,V=8,d=10,cnt=12,step=a-3,e0=a,pr=14,pr2=15,M=a+38); p.qn=20
    for n,dv,k in (('W',1,'dW'),('U',2,'dU'),('V',3,'dV')): A(p,n,n,n,k,1,dv=dv)
    A(p,'step','K:step',None,ds=2); A(p,'e0','e',None,ds=1); A(p,'d','d','d','k16',1); A(p,'cnt','cnt','cnt','m1',1,t=2)
    for i in range(16):
        pl=f'l{i or 16}'; d=0 if i else 1; ln='q' if i==15 else 'l'; lt=f'T{i//15}'
        A(p,f'e{i+1}','e','e','step',0,pn=f'e{i}'); A(p,f'l{i+1}','q' if i==14 else 'l',ln,'dl',d,pn=pl)
        S(p,f'Xa{i}','X','e','r10',0,k='m3f',pn=f'e{i}'); S(p,f'X{i}','X','e','r20',0,k='mfc0',acc=f'Xa{i}',pn=f'e{i}')
        L(p,f'T_{i}',lt,0,x='X',k='es',px=f'X{i}'); L(p,f'P{i}','PK',i&3,v=ln,dist=d,pn=pl,te=lt,pt=f'T_{i}',k='tab',h=1)
        t.update({f'e{i+1}':a+2+2*i,f'l{i+1}':min(a+9+2*i,a+38),f'Xa{i}':a+1+2*i,f'X{i}':a+2+2*i,f'T_{i}':a+3+2*i,f'P{i}':a+8+2*i})
    for g,o in enumerate(('zero','four','eight','o12')): W(p,f'st{g}','d',o,'PK',1,pb=[f'P{4*g+j}' for j in range(4)]); t[f'st{g}']=a+20+8*g
    W(p,'pr','d','zero',None,1,sz=3); W(p,'pr2','d','o12',None,1,sz=3,m=1); S(p,'M','M','q','n0',0,k='ff00')
    p.xe=[('step',f'e{i+1}',0,2,'ord') for i in range(16)]+[('e16','step',1,0,'ord'),('W','U',0,1,'ord'),('U','V',0,1,'ord'),('U','step',0,35,'ord'),('U','e0',0,19,'ord'),('step','e0',0,0,'ord')]
    p.fix=(39,t); p.k('o12',('s','n12')); p.k('k16',('s','n16')); p.k('step',None); p.k('dW',('mm','dW')); p.k('dU',('mm','dU')); p.k('dV',('mm','dV')); p.k('dl',('mm','dl'))
    for k in('uA','vA','lA','cA'): p.k(k,('c',k,4))
    p.k('lv',('m','lA')); p.k('cv',('m','cA')); p.k('es',('es',)); p.k('tab',('c','tab0',4)); [p.k(k) for k in('m3f','mfc0','ff00','four','eight','m1','zero')]
    p.chk=[('z','tr'),('u','uA'),('v','vA')]; p.vk=[('l','lv','P0'),('cnt','cv','cnt')]
    p.Rsrc={'n0':None,'r10':'n10','r20':'-n12'}; p.live=[('U',BX),('V',BP),('W',CX),('d',DI)]; p.mem=[('l','lA'),('cnt','cA'),(1,'uA'),(2,'vA')]
    p.epi=[(BX,'V','U'),(BP,'V','V'),(CX,'V','W'),(DI,'V','d'),(SI,'V','e'),(DX,'K','step'),(AX,'XT','M','T1',None)]; Q[p.name]=p
    # ---- Descent 2: the same walls, the perspective out of a table of 65536 / w and two multiplications (tetrium_pudiv's other way),
    # texture behind DS.  A turn is 16 pixels.
    p=P('descent2 wall',['e','l','U','V','W','d','cnt','q']); p.skip=1; p.xo=0; p.tc0=8; p.kt=1; a=44
    p.code=('031d {dU:4} 032d {dV:4} 030d {dW:4} 53 51 55 57 c1e912 81e1ff0f0000 8b0c8d {it:4} 8bc3 f7e9 0facd010 8bd8 8bc5 f7e9 0facd010 8be8 8b0d {uA:4} 8b3d {vA:4} 8bc7 c1e806 8bf1 c1e60a 668bf0 8bc5 2bc7 c1f80a '
            '8bd3 2bd1 c1e206 668bd0 891d {uB:4} 892d {vB:4} 5f 8b1d {lA:4} 8b2d {dl:4} 8b0d {tx:4} '
            +' '.join('8bc6 66c1e80a c1c006 25ffff0000 03f2 8a0401 8ae7 03dd 8a80 {tab%d:4} 88%s'%(i,'47%02x'%i if i else '07') for i in range(16))+' 83c710 891d {lB:4} 5d 59 5b ff0d {cA:4} 0f85 {j:4}')
    t_,o_=code(p.code); p.xo2=len(t_); q=lambda h: t_.index(bytes.fromhex(h))+len(h)//2-1
    t=dict(W=0,X=1,I=3,inv=9,U=3,V=5,d=7,cnt=11,step=38,e0=a,pr=14,pr2=15,M=a+38); p.qn=9
    for n,dv,k in (('W',0,'dW'),('U',2,'dU'),('V',3,'dV')): A(p,n,n,n,k,1,dv=dv)
    S(p,'X','Xi','W','r16',0,k='m3ffc'); L(p,'I','K:inv',0,x='Xi',k='it',sz=1); A(p,'inv','q','0','inv',dv=1,kdep='I')
    A(p,'step','K:step',None,ds=2); A(p,'e0','e',None,ds=1); A(p,'d','d','d','k16',1); A(p,'cnt','cnt','cnt','m1',1,t=2)
    for i in range(16):
        pl=f'l{i or 16}'; d=0 if i else 1; ln='q' if i==15 else 'l'; lt=f'T{i//15}'
        A(p,f'e{i+1}','e','e','step',0,pn=f'e{i}'); A(p,f'l{i+1}','q' if i==14 else 'l',ln,'dl',d,pn=pl)
        S(p,f'Xa{i}','X','e','r26',0,k='m3f',pn=f'e{i}'); S(p,f'X{i}','X','e','r4',0,k='mfc0',acc=f'Xa{i}',pn=f'e{i}')
        L(p,f'T_{i}',lt,0,x='X',k='tx',px=f'X{i}'); L(p,f'P{i}','PK',i&3,v=ln,dist=d,pn=pl,te=lt,pt=f'T_{i}',k='tab',h=1)
        t.update({f'e{i+1}':a+2+2*i,f'l{i+1}':min(a+9+2*i,a+38),f'Xa{i}':a+1+2*i,f'X{i}':a+2+2*i,f'T_{i}':a+3+2*i,f'P{i}':a+8+2*i})
    for g,o in enumerate(('zero','four','eight','o12')): W(p,f'st{g}','d',o,'PK',1,pb=[f'P{4*g+j}' for j in range(4)]); t[f'st{g}']=a+20+8*g
    W(p,'pr','d','zero',None,1,sz=3); W(p,'pr2','d','o12',None,1,sz=3,m=1); S(p,'M','M','q','n0',0,k='ff00')
    p.xe=[('step',f'e{i+1}',0,2,'ord') for i in range(16)]+[('e16','step',1,0,'ord'),('U','inv',0,1,'ord'),('V','inv',0,1,'ord'),('inv','step',0,6,'ord'),('inv','e0',0,6,'ord'),('e0','inv',1,0,'ord'),('step','inv',1,0,'ord')]
    p.fix=(40,t); p.k('o12',('so',q('88470c'))); p.k('k16',('so',q('83c710'))); p.k('step',None); p.k('inv')
    for k in('dW','dU','dV','dl','tx'): p.k(k,('mm',k))
    p.k('m3ffc',('to',q('81e1ff'))); p.kadd=[('m3ffc','m3ffc')]*2
    for k in('uA','vA','lA','cA'): p.k(k,('c',k,4))
    p.k('lv',('m','lA')); p.k('cv',('m','cA')); p.k('it',('c','it',4)); p.k('tab',('c','tab0',4)); [p.k(k) for k in('m3f','mfc0','ff00','four','eight','m1','zero')]
    p.share={'lv':'step','cv':'inv'}             # (only needed before the loop)
    p.chk=[('u','uA'),('v','vA')]; p.vk=[('l','lv','P0'),('cnt','cv','cnt')]
    p.Rsrc={'n0':None,'r16':None}; p.live=[('U',BX),('V',BP),('W',CX),('d',DI)]; p.mem=[('l','lA'),('cnt','cA'),(1,'uA'),(2,'vA')]
    p.epi=[(BX,'V','U'),(BP,'V','V'),(CX,'V','W'),(DI,'V','d'),(SI,'V','e'),(DX,'K','step'),(AX,'XT','M','T1',None)]; Q[p.name]=p
    # ---- Big Red Racing: textures in perspective (three words of a table of logarithms, two differences, two bytes of a second
    # table, the pixel; 0 is clear), textures without.  What the registers hold behind the loops doesn't matter: the game loads them.
    p=P('brr persp',['p','c','a','d','cnt','U','Q'],mw=1); p.kt=1; p.r5=1; p.tc0=3
    p.code=('8bdd 032d {dp:4} c1eb10 51 8b35 {tb:4} 50 8b1c5e c1e910 c1eb10 c1e810 81eb00800000 8b0c4e 8b0446 c1e910 c1e810 81c600000100 2bcb 2bc3 33db '
            '81e1ffff0000 25ffff0000 8a3c0e 8a1c06 58 59 8a1c1a 80fb00 7402 881f 030d {dc:4} 0305 {da:4} 47 ff0d {cA:4} 75 {j:1}'); t_,o_=code(p.code)
    for n in ('p','c','a'): A(p,n,n,n,'d'+n,1); S(p,'X'+n,'X'+n,n,'r15',1,k='mE',shr=1); L(p,'w'+n,'K:w'+n,0,x='X'+n,k='tb2',sz=1)
    A(p,'d','d','d','m1',1,sub=1); A(p,'cnt','cnt','cnt','m1',1,t=2)
    A(p,'u0','U','0','wp',sub=1,kdep='wp'); A(p,'u1','U','U','c8',pn='u0')
    for n,l in (('c',1),('a',0)): A(p,'q'+n,'Q','U','w'+n,pn='u1',kdep='w'+n); S(p,'Y'+n,'Y'+n,'Q','n0',0,k='mF',pn='q'+n)
    L(p,'bh','K:h',0,x='Yc',k='tb3',lane=1); L(p,'bl','T',0,x='Ya',k='tb3')
    A(p,'g','Q','0','h',kdep='bh'); L(p,'P','P',0,v='Q',pn='g',te='T',k='dx'); W(p,'st','d','zero','P',1,sz=0,m=1); W(p,'pr','d','zero',None,1,sz=3)
    p.k('h',('so',t_.index(b'\x80\xfb\x00')+2)); q=lambda h: t_.index(bytes.fromhex(h))
    for k,v in (('dp','dp'),('dc','dc'),('da','da'),('tb2','tb')): p.k(k,('mm',v))
    p.k('tb3',('to',q('81c600000100')+2)); p.k('c8',('to',q('81eb00800000')+2)); p.k('mF',('to',q('81e1ffff0000')+2)); p.k('mE',('to',q('81e1ffff0000')+2)); p.k('dx',('g',DX))
    for n in 'pca': p.k('w'+n)
    p.k('cA',('c','cA',4)); p.k('cv',('m','cA')); p.k('m1'); p.k('zero'); p.k('two')
    p.kadd=[('tb3','tb2'),('tb2','two'),('mE','mF')]; p.vk=[('cnt','cv','cnt')]; p.mem=[('cnt','cA')]; p.Rsrc={'n0':None,'r15':('-i',17)}
    p.live=[('p',BP),('c',CX),('a',AX),('d',DI)]; p.epi=[(BP,'V','p'),(CX,'V','c'),(AX,'V','a'),(DI,'V','d')]; Q[p.name]=p
    p=P('brr flat',['a','c','d','cnt']); p.tc0=3; p.code='8bd9 81e3000000ff 03ca 0bd8 c1eb10 03c5 8a1c1e 80fb00 7402 881f 47 ff0d {cA:4} 75 {j:1}'
    A(p,'a','a','a','bp',1); A(p,'c','c','c','dx',1); A(p,'d','d','d','m1',1,sub=1); A(p,'cnt','cnt','cnt','m1',1,t=2)
    S(p,'Xc','X','c','r16',1,k='ff00',shr=1); S(p,'X','X','a','r16',1,shr=1,acc='Xc'); L(p,'P','P',0,x='X',px='X',k='si')
    W(p,'st','d','zero','P',1,sz=0,m=1); W(p,'pr','d','zero',None,1,sz=3)
    p.k('bp',('g',BP)); p.k('dx',('g',DX)); p.k('si',('g',SI)); p.k('cA',('c','cA',4)); p.k('cv',('m','cA')); p.k('m1'); p.k('zero'); p.k('ff00')
    p.Rsrc={'r16':('i',16)}; p.vk=[('cnt','cv','cnt')]; p.mem=[('cnt','cA')]
    p.live=[('a',AX),('c',CX),('d',DI)]; p.epi=[(AX,'V','a'),(CX,'V','c'),(DI,'V','d')]; Q[p.name]=p
    # ---- Magic Carpet 2: its ground, a picture with light in straight steps, 16 pixels unrolled and entered by a computed jump at any
    # of them; a turn is one pixel, all of a row's in one go.  Position and light are 24 bits each, split over two registers.
    # (What the registers hold behind the loop doesn't matter: the game loads them.  The upper halves of EAX and EBX are zero.)
    p=P('mc2 ground',['U','V','L','i'],mw=1); p.nh=1; p.r5=1; p.tc0=4
    cp=lambda k: '66035424{d0:1} 8a042b 125c24{d1:1} 0354244c 8a80 {sh:4} 127c24{d2:1} 034c2450 88'.replace('{d0:1}','24').replace('{d1:1}','26').replace('{d2:1}','32')+('07' if not k else '47%02x'%k)+' 1264243e '
    p.code=''.join(cp(k) for k in range(3))+'{see:407} '+cp(14)+cp(15)+'83c710 6683e910 0f8f {j:4}'; t_,o_=code(p.code); p.skip=1; p.xo=0; p.xo2=len(t_); p.lim=(0x24+14*0x25)//4+1
    for n in 'UVL': A(p,n.lower(),n,n,'d'+n,1)
    A(p,'i','i','i','e2',1,t=2)
    S(p,'Xa','X','U','r16',1,k='mff'); S(p,'X','X','V','r8',1,k='ff00',acc='Xa'); S(p,'Xl','Xl','L','r8',1,k='ff00')
    L(p,'T','T',0,x='X',px='X',k='bp'); L(p,'P','P',0,x='Xl',te='T',k='sh'); W(p,'st','i','E','P',1,sz=0); W(p,'pr','i','E',None,1,sz=3)
    q=lambda h: t_.index(bytes.fromhex(h))+len(h)//2-1
    for k,h in (('k26','125c2426'),('k32','127c2432'),('k3e','1264243e'),('k15','88470f')): p.k(k,('so',q(h)))
    p.k('dU',('pre',)); p.k('dV',('pre',)); p.k('dL',('pre',)); p.k('E',('pre',)); p.k('n',('pre',)); p.k('ffff',('pre',)); p.k('bp',('pre',)); p.k('sh',('c','sh',4))
    for k in ('mff','ff00','e2','m1','two'): p.k(k)
    p.Rsrc={'r16':None,'r8':('i',8),'r24':('-i',8)}
    R=lambda g,t: [('A',dict(g=g,V=t))]; s_=lambda v,r,k=None,acc=0,shr=0: ('S',dict(v=v,r=r,k=k,f=dict(s_acc=acc,s_shr=shr))); sr=lambda **k: ('A',dict(sr=1,**k))
    p.pre=[[('A',dict(k='m1',V='T6')),s_('T6','r16',shr=1),sr(K='ffff')],R(CX,'T2'),[('A',dict(g=SP,V='T4')),('A',dict(v='T4',k='two',V='T5',f=dict(a_sub=1)))],
        [s_('T2','n0','ffff'),sr(K='n')],[('A',dict(k='n',V='i',f=dict(a_sub=1)))],[s_('i','n0','k15'),sr(V='T6'),('A',dict(v='T6',k='n',V='T7')),('A',dict(v='T7',g=DI,K='E'))],
        R(BX,'T0'),R(DX,'T1'),[s_('T0','r16'),s_('T1','n0','ffff',acc=1),sr(V='U')],
        [s_('T0','n0','ff00'),sr(V='T4'),s_('T4','r24'),s_('T1','r16',acc=1,shr=1),sr(V='V')],R(AX,'T3'),
        [('L',dict(v='T5',k='k26',K='dU'))],[('L',dict(v='T5',k='k32',K='dV'))],[('L',dict(v='T5',k='k3e',K='dL'))],
        [s_('T3','n0','ff00'),sr(V='T4'),s_('T4','r24'),s_('T2','r16',acc=1,shr=1),sr(V='L')],[('A',dict(g=BP,K='bp'))]]
    p.epi=[]; Q[p.name]=p
    # ---- Syndicate Wars: textures with light in straight steps, entered and left the same way.  Position and light are one number of 72
    # bits, added with the carry through ECX (light in CH), EDX (DL: column) and BH (row).  The turns left are at [ESP+DC], the rows'
    # part of the step at [ESP+FC].  (Behind the loop the game loads all registers, and writes that count before its next use.  Gains only 4%: it mostly waits for its pictures, so it is not in the default list.)
    p=P('sw tex',['C','D','B','i'],mw=1); p.nh=1; p.r5=1; p.tc0=4
    cp=lambda k: '8ada 8ae5 03cd 8a03 13d6 8a80 {tab:4} 12bc24 {fc:4} 88'+('07' if not k else '47%02x'%k)+' '
    p.code=''.join(cp(k) for k in range(3))+'{see:286} '+cp(14)+cp(15)+'83c710 83ac24 {dc:4} 10 0f8f {j:4}'; t_,o_=code(p.code); p.skip=1; p.xo=0; p.xo2=len(t_); p.lim=(0x19+14*0x1a)//4+1
    A(p,'c','C','C','dC',1,cw=1); A(p,'d','D','D','dD',1,ci=1,cw=1,after=['c']); A(p,'b','B','B','dB',1,ci=1,after=['d']); A(p,'i','i','i','e2',1,t=2)
    S(p,'Xa','X','D','n0',1,k='mff'); S(p,'X','X','B','r24',1,k='ff00',acc='Xa'); S(p,'Xl','Xl','C','n0',1,k='ff00')
    L(p,'T','T',0,x='X',px='X',k='pg'); L(p,'P','P',0,x='Xl',te='T',k='tab'); W(p,'st','i','E','P',1,sz=0); W(p,'pr','i','E',None,1,sz=3)
    p.k('k15',('so',t_.index(bytes.fromhex('88470f'))+2)); p.k('fc',('c','fc',4)); p.k('dc',('c','dc',4)); p.k('tab',('c','tab',4))
    for k in ('dC','dD','dB','E','n','pg'): p.k(k,('pre',))
    for k in ('mff','ff00','e2'): p.k(k)
    p.Rsrc={'r16':None,'r8':('i',8),'r24':('-i',8)}
    p.pre=[[('A',dict(g=BP,K='dC'))],[('A',dict(g=SI,K='dD'))],R(CX,'C'),R(DX,'D'),R(SP,'T4'),[('L',dict(v='T4',k='fc',K='dB'))],[('L',dict(v='T4',k='dc',K='n'))],
        R(BX,'T0'),[s_('T0','r8'),sr(V='B')],[s_('T0','r16',shr=1),sr(V='T1'),s_('T1','r16'),sr(K='pg')],
        [('A',dict(k='n',V='i',f=dict(a_sub=1)))],[s_('i','n0','k15'),sr(V='T6'),('A',dict(v='T6',k='n',V='T7')),('A',dict(v='T7',g=DI,K='E'))]]
    p.epi=[]; Q[p.name]=p
    return Q
