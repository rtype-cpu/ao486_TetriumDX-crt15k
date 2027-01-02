import random,sys
from fields import pack,W as UW
import progs
DL=4                                             # a load's data: so many steps later; from the small memories one step after that (DL+2)
PK={'mff':22,'mhi':27,'e1':31,'e2':25,'e3':17,'e4':26,'m1':16,'two':17,'m3f':18,'mfc0':19,'ff00':20,'four':21,'m4':23,'sd':24,'zero':31,'wr4':30,'m3e80':28,'eight':29}
PKV={22:0xff,27:-256,16:-1,17:2,18:0x3f,19:0xfc0,20:0xff00,21:4,23:-4,24:-80,25:1,26:3,31:0,28:-0x3e80,29:8,30:0xf9ff}
PR={'n0':3,'r25':4,'r26':5,'r4':6,'r16':7}; PRV={3:0,4:25,5:26,6:4,7:16}
def edges(p):
    """(producer, consumer, distance, latency, kind)"""
    E=[]; w={}                                   # var -> op that writes it last in the turn
    for o in p.ops: w.setdefault((o['slot'] if o['slot']!='L' else 'B',o.get('dst')),[]).append(o['n'])
    def prod(sl,v,pn=None): return pn or w[(sl,v)][-1]
    for o in p.ops:
        s=o['slot']; n=o['n']
        if s in 'AS' and o['src'][0] not in (None,'0'):
            v,d=o['src']; E.append((prod('A',v,o.get('pn')),n,d,1,'V'))
        if o.get('acc'): E.append((o['acc'],n,0,1,'acc'))
        if o.get('t8'): E.append((prod('B',o['t8'][0]),n,o['t8'][1],DL,'t8'))
        if s=='L':
            if o.get('x'): E.append((prod('S',o['x'],o.get('px')),n,0,1,'X'))
            if o.get('v'): E.append((prod('A',o['v'][0],o.get('pn')),n,o['v'][1],1,'V'))
            if o.get('te'): E.append((prod('B',o['te'],o.get('pt')),n,0,DL,'te'))
            if o.get('kdep') and s=='L': E.append((o['kdep'],n,0,DL+2,'kd'))
        if o.get('kdep') and s=='A': E.append((o['kdep'],n,0,DL+2,'kd'))
        if s=='W':
            v,d=o['v']; E.append((prod('A',v),n,d,1,'V'))
            if o.get('b'):
                for q in o.get('pb') or w[('B',o['b'][0])]: E.append((q,n,o['b'][1],DL+2,'B'))
            if o.get('sr'): E.append((o['sr'],n,0,1,'sr'))
        for q in o.get('after',[]): E.append((q,n,0,1,'cy' if o.get('ci') or o.get('sel') or o.get('cf') else 'ord'))
    E+=getattr(p,'xe',[])
    return E
def check(p,T,II,E):
    O={o['n']:o for o in p.ops}; tm=8 if p.t8 else 4
    cyw=[o['n'] for o in p.ops if o.get('cw')]; sh=[o['n'] for o in p.ops if o['slot']=='S']
    for a,b,d,l,k in E:
        ta=T[a]-d*II; tb=T[b]
        if tb<ta+l or k=='t8' and tb==ta+DL+1: return False
        if k in('cy',):
            a2=O[b].get('cyof') or a
            for q in cyw:
                for j in range(-6,7):
                    if T[a2]<T[q]+j*II<tb: return False
        if k in('acc','sr'):
            for q in sh:
                for j in range(-6,7):
                    if ta<T[q]+j*II<tb: return False
        if k=='kd' and getattr(p,'kt',0) and tb>=ta+DL+1+II: return False    # a constant loaded in the loop: used before the next turn's comes
        if k in('V','X','te','B','t8'):           # its place is not written again before
            end=tb; bank=O[a]['slot']; nm=O[a]['dst']
            for o in p.ops:
                if o['slot']==bank and o.get('dst')==nm:
                    if bank=='L' and O[a]['ln']!=o['ln'] : continue
                    dl=DL if bank=='L' else 0
                    for j in range(-8,9):
                        if j%tm: 
                            continue
                        if (o['n'],j)!=(a,0) and ta+dl<T[o['n']]+dl+(j-d)*II<end: return False
    rw=sorted(T[o['n']]%II for o in p.ops if o['slot']=='W' and o['sz']!=3)
    for i,x in enumerate(rw):
        if len(rw)>1 and min((rw[(i+1)%len(rw)]-x)%II or II,II)<p.mw: return False
    for o in p.ops:                               # the pages to come are known before the next turn loads
        if o['slot']=='W' and o['sz']==3 and T[o['n']]>=II: return False
    tv=max(T.values())//II
    if not getattr(p,'un',None) and not getattr(p,'nh',0):   # back to a turn's start: a fault is known 4 steps after its uop, later turns write no more then
        if min(T[o['n']] for o in p.ops if o['slot']=='A')+(tm-1)*II<=max(T[o['n']] for o in p.ops if o['slot'] in 'LW')+DL: return False
    return tv<=5
def sched(p,tries=3000,seed=1):
    E=edges(p); ops=p.ops
    if getattr(p,'fix',None):                     # times given: only checked
        II,T=p.fix; u=[(o['slot'],T[o['n']]%II) for o in ops]; assert len(set(u))==len(u),'slot twice'
        for a,b,d,l,k in E: assert T[b]>=T[a]-d*II+l,(a,b,d,l,k,T[a],T[b])
        assert check(p,T,II,E); return II,T,E
    cnt={k:sum(o['slot']==k for o in ops) for k in 'ASLW'}
    R=random.Random(seed); pre={}
    for e in E: pre.setdefault(e[1],[]).append(e)
    lo=max(max(cnt.values()),p.mw*sum(o['slot']=='W' and o['sz']!=3 for o in ops),2)
    for II in range(lo,lo+6):
        best=None
        H={o['n']:0 for o in ops}
        for _ in range(20):
            for a,b,d,l,k in E: H[a]=max(H[a],min(H[b]+l-d*II,200))
        for tr in range(tries):
            pr={n:H[n]+R.random()*4 for n in H}; T={}; use={'A':{},'S':{},'L':{},'W':{}}; todo={o['n']:o for o in ops}; bud=150
            last={}
            while todo and bud:
                bud-=1; n=max(todo,key=lambda q:pr[q]); o=todo.pop(n); u=use[o['slot']]
                e=max([0]+[T[a]+l-d*II for a,b,d,l,k in pre.get(n,[]) if a in T])
                if n in last: e=max(e,last[n]+1)
                t=next((t for t in range(e,e+II) if t%II not in u),None)
                if t is None: t=e; v=u[t%II]; del T[v]; todo[v]=next(q for q in ops if q['n']==v)
                u[t%II]=n; T[n]=t; last[n]=t
                for a,b,d,l,k in E:
                    if a==n and b in T and b!=n and T[b]<t+l-d*II: use[next(q for q in ops if q['n']==b)['slot']].pop(T[b]%II); del T[b]; todo[b]=next(q for q in ops if q['n']==b)
            if todo: continue
            m=min(T.values())//II*II; T={n:t-m for n,t in T.items()}
            if not check(p,T,II,E): continue
            L=max(T.values())
            if best is None or L<best[0]: best=(L,T)
            if tr>600 and best: break
        if best: return II,best[1],E
    raise SystemExit('no schedule '+p.name)
def nm(l,x): return l.index(x) if x in l else (l.append(x) or len(l)-1)
def assemble(p):
    II,T,E=sched(p); O={o['n']:o for o in p.ops}; lp=[{} for _ in range(II)]
    V=list(p.V); X=[]; B=[]; tb,off=progs.code(p.code)
    def kk(n): return 31 if n is None else PK[n] if n in PK else ki[n]
    sh_=getattr(p,'share',{}); ki={n:i for i,n in enumerate([k for k in p.K if k not in PK and k not in sh_])}; assert len(ki)<=16,(p.name,len(ki)); ki.update({k:ki[v] for k,v in sh_.items()}); ri={r:i for i,r in enumerate([r for r in p.Rsrc if r not in PR])}
    pr={(b,k,o):a for a,b,d,l,k in E for o in [0]}
    first={}                                      # first clock a constant is needed
    def use(n,t):
        if n is not None and n not in PK: first[n]=min(first.get(n,999),t)
    def fwd(n,kind): a,d,l=next((a,d,l) for a,b,d,l,k in E if b==n and k==kind); return T[n]-(T[a]-d*II)
    for n,t in T.items():
        o=O[n]; r=lp[t%II]; s=t//II; u=lambda **k: r.update(k)
        if o.get('k'): use(o['k'],t)
        if o['slot']=='A' and not o['src'][0]:    # from the divider: into a variable or a constant
            i=ki[o['dst'][2:]] if o['dst'][:2]=='K:' else 0; u(a_v=1,a_s=s,a_ds=o['ds'],**(dict(a_dk=1,a_k=i>>3<<3,a_d=i&7) if o['dst'][:2]=='K:' else dict(a_d=nm(V,o['dst']))))
        elif o['slot']=='A':
            v,d=o['src']; u(a_v=1,a_dv=o.get('dv',0),a_s=s,**(dict(a_z=1) if v=='0' else dict(a_n=nm(V,v),a_o=s+d,a_fw=int(fwd(n,'V')==1))),a_k=kk(o['k']),a_sub=o.get('sub',0),a_ci=o.get('ci',0),a_sel=o.get('sel',0),a_h=o.get('h',0),a_h8=o.get('h8',0),a_d=nm(V,o['dst']),a_cw=o.get('cw',0),a_t=o.get('t',0))
            if o.get('t8'): b,bd=o['t8']; u(a_t8=1,a_bn=nm(B,b),a_bo=s+bd,a_bf=int(fwd(n,'t8')==DL))
        elif o['slot']=='S':
            v,d=o['src']; u(s_v=1,s_s=s,s_n=nm(V,v),s_o=s+d,s_fw=int(fwd(n,'V')==1),s_r=PR.get(o['r'],ri.get(o['r'],0)),s_k=kk(o['k']),s_km=int(o['k'] is not None),s_shr=o.get('shr',0),s_acc=int(bool(o.get('acc'))),s_d=nm(X,o['dst'])); 
            if o['r'] not in PR: use('R'+o['r'],t)
        elif o['slot']=='L':
            u(l_v=1,l_s=s,l_k=kk(o['k']),l_sz=o.get('sz',0),l_ln=o['ln'],l_h=o.get('h',0))
            if o['dst'][:2]=='K:': i=ki[o['dst'][2:]]; u(l_dk=1,l_d=i&7,l_ln=o.get('lane',i>>3)); assert i<8 or 'lane' not in o
            else: u(l_d=nm(B,o['dst']))
            if o.get('x'): u(l_b=1,l_n=nm(X,o['x']),l_o=s,l_fw=int(fwd(n,'X')==1))
            if o.get('v'): u(l_b=2,l_n=nm(V,o['v'][0]),l_o=s+o['v'][1],l_fw=int(fwd(n,'V')==1))
            if o.get('te'): q=fwd(n,'te')-DL; u(l_te=int(q!=1),l_tn=nm(B,o['te']),l_to=s,l_tf=int(q<=1))   # from the load itself, one clock later, from the memory
        else:
            v,d=o['v']; u(w_v=1,w_s=s,w_n=nm(V,v),w_o=s+d,w_fw=int(fwd(n,'V')==1),w_k=kk(o['k']),w_sz=o['sz'],w_m=o['m'],w_sr=int(bool(o['sr'])))
            if o.get('b'): u(w_bn=nm(B,o['b'][0]),w_s=s); assert s+o['b'][1]<8
            if o.get('b') and o['b'][1]: u(w_b1=1) # bytes of the turn before
    # ------------------------------------------------ before the loop: constants (load slot) and registers (add slot)
    rots=[]; ld=[]; ad=[]; chain=[]                        # loads: (first use, fields); adds
    for n,src in p.Ksrc.items():
        if n in PK or n=='pb': continue
        i=ki[n]; f=first.get(n,0)
        def im(o): return dict(l_v=1,l_b=3,l_to=o>>8,l_tn=o>>5&7,l_k=o&31)
        if src[0]=='dd': ld.append((f,n,dict(im(p.un[0]-1),l_dk=1,l_sz=1,l_te=1,l_ln=i>>3,l_d=i&7)))
        elif src[0]=='c': ld.append((f,n,dict(im(off[src[1]][0]),l_dk=1,l_sz=1,l_ln=i>>3,l_d=i&7,**(dict(l_te=1,l_tf=1) if n in getattr(p,'low0',[]) else {}))))
        elif src[0]=='to': ld.append((f,n,dict(im(src[1]),l_dk=1,l_sz=1,l_ln=i>>3,l_d=i&7)))
        elif src[0]=='dl':                        # a dword (its low byte zero) with a byte over it
            ld.append((f,n,dict(im(off[src[1]][0]),l_dk=1,l_sz=1,l_ln=i>>3,l_d=i&7,l_te=1,l_tf=1))); ld.append((f,n,dict(im(off[src[2]][0]),l_dk=1,l_ln=0,l_d=i&7))); assert i<8
        elif src[0]=='rot': ld.append((f-5,n,dict(im(off[src[1]][0]),l_dk=1,l_sz=1,l_ln=i>>3,l_d=i&7))); rots.append((n,src[2]))
        elif src[0]=='s': assert i<8; ld.append((f,n,dict(im(off[src[1]][0]),l_dk=1,l_ln=3,l_d=i&7)))
        elif src[0]=='so': assert i<8; ld.append((f,n,dict(im(src[1]),l_dk=1,l_ln=3,l_d=i&7)))      # a compared byte of the code
        elif src[0]=='cc':
            j=i
            for q,lane in ((src[1],0),(src[2],1)): ld.append((f,n,dict(im(off[q][0]),l_dk=1,l_ln=lane,l_d=j&7)))
        elif src[0]=='cg': ld.append((f-3,n,dict(im(off[src[1]][0]),l_dk=1,l_sz=1,l_ln=i>>3,l_d=i&7))); chain.append((n,src[2]))
        elif src[0]=='es': ad.append(dict(a_v=1,a_z=1,a_x=1,a_es=1,a_dk=1,a_k=(i>>3)<<3,a_d=i&7))
        elif src[0]=='mm': ld.append((f-20,n,dict(im(off[src[1]][0]),l_dk=1,l_sz=1,l_ln=i>>3,l_d=i&7)))
        elif src[0] in('g','g0','g6'): ad.append(dict(a_v=1,a_z=1,a_x=1,a_dk=1,a_k=src[1]|(i>>3)<<3,a_d=i&7,a_bf=int(src[0]=='g0'),a_sel=int(src[0]=='g6')))
    for r,src in p.Rsrc.items():
        if r in PR or not src: continue
        if isinstance(src,tuple):                 # a fixed count: a byte of the code which has that value (and is compared)
            hl={o for q,(o,w) in off.items() for o in range(o,o+w)}; src='-=' if src[0]=='-i' else '='; off['=']=(next(i for i,x in enumerate(tb) if x&(31 if getattr(p,'r5',0) else 255)==p.Rsrc[r][1] and i not in hl),1)
        ld.append((first.setdefault('R'+r,6),'R'+r,dict(l_v=1,l_b=3,l_to=off[src.strip('-')][0]>>8,l_tn=off[src.strip('-')][0]>>5&7,l_k=off[src.strip('-')][0]&31,l_dk=1,l_gw=1,l_d=ri[r],l_ln=int(src[0]=='-'))))
    late=[]
    for v,g in p.live: 
        if isinstance(g,tuple): late.append((v,g))     # a register less a constant that came from a register
        elif isinstance(g,int): ad.append(dict(a_v=1,a_z=1,a_x=1,a_k=g,a_d=nm(V,v)))
        else: chain.append(('V'+v,g))
    for b,g in p.blive: ad.append(dict(a_v=1,a_z=1,a_x=1,a_k=g,a_d=nm(B,b),a_t=1))
    ld.sort(key=lambda z:z[0]); rows=[]
    def at(i):
        while len(rows)<=i: rows.append({})
        return rows[i]
    Np=0; when={}
    cn=getattr(p,'cnt',None)
    if cn:                                         # the counter in memory: its address, then itself
        o=off['ca'][0]; kc=max([v for v in ki.values()]+[-1])+1; assert kc<8
        ld.insert(0,(-9,'ca',dict(l_v=1,l_b=3,l_tn=o>>5,l_k=o&31,l_dk=1,l_sz=1,l_ln=kc>>3,l_d=kc&7)))
    if getattr(p,'un',None): ld.append((99,'ck',dict(l_v=1,l_b=3,l_tf=1,l_dk=1,l_sz=1)))   # are we at the start of a copy?
    for i,(f,n,d) in enumerate(ld): at(i).update(d); when[n]=i; Np=max(Np,i+DL+2-f)
    if cn:
        i=max(len(ld),DL+2); at(i).update(dict(l_v=1,l_b=0,l_k=kc,l_dk=1,l_sz=1,l_ln=kc+1>>3,l_d=kc+1&7)) if i else 0
        ad_c=(i+DL+2,dict(a_v=1,a_z=1,a_k=kc+1,a_d=nm(V,cn)))
        at(ad_c[0]).update(ad_c[1]); Np=max(Np,i+DL+4-T[cn])
    # values in the game's memory: 'mm' at an address which the code names, 'm' at the address in another constant; chk: 'z' must be
    # zero, 'u' and 'v' are the quotients in front of turn 0
    M_=[(n,*src) for n,src in p.Ksrc.items() if src[0] in('m','mm')]; M_.sort(key=lambda z:first.get(z[0],99)); t_=-9
    for n,kd,ad_ in M_+[('step',)+q for q in getattr(p,'chk',[])]:
        i=ki[n]; w_=n if kd=='mm' or kd=='z' else ad_
        if kd=='z': j=0; g_=off[ad_][0]                     # (its address: a load more)
        if kd=='z':
            while 'l_v' in at(j): j+=1
            at(j).update(dict(im(g_),l_dk=1,l_sz=1,l_ln=i>>3,l_d=i&7)); when[n]=j
        j=max(when[w_]+DL+2,t_+1 if kd in 'uv' else 0)
        while 'l_v' in at(j): j+=1
        at(j).update(dict(l_v=1,l_b=0,l_k=ki[w_],l_dk=1,l_sz=1,l_ln=i>>3,l_d=i&7))
        if kd=='z': rows[j].update(l_te=1,l_tf=1); Np=max(Np,j+DL+3-min(T[o['n']] for o in p.ops if o['slot']=='W' and o['sz']!=3))
        elif kd in 'uv': rows[j].update(l_q=1+'uv'.index(kd)); Np=max(Np,j+DL+2-p.qn); t_=j
        else: when[n]=j; Np=max(Np,j+DL+2-first.get(n,99))
    for v,n,k in getattr(p,'vk',[]):               # variables out of such constants (k: the op that reads them first)
        i=when[n]+DL+2
        while 'a_v' in at(i): i+=1
        at(i).update(dict(a_v=1,a_z=1,a_k=ki[n],a_d=nm(V,v))); Np=max(Np,i+2-T[k])
    kl=lambda i: i>=DL and i-DL<len(rows) and rows[i-DL].get('l_dk') and not rows[i-DL].get('l_gw')   # the constants' write port is taken by a load
    for n,g in chain:
        if n[0]=='V':                              # a variable from a constant
            i=when[g]+DL+2 if g in when else 0
            while 'a_v' in at(i): i+=1
            at(i).update(dict(a_v=1,a_z=1,a_k=kk(g),a_d=nm(V,n[1:]))); Np=max(Np,i+2)
        else:
            i=max(when[n]+DL+2,1)
            while 'a_v' in at(i) or 'a_v' in at(i-1) or kl(i): i+=1
            at(i-1).update(dict(a_v=1,a_z=1,a_x=1,a_k=g,a_d=7)); at(i).update(dict(a_v=1,a_n=7,a_fw=1,a_dk=1,a_bf=1,a_k=ki[n],a_d=ki[n]&7)); Np=max(Np,i+2-first[n])
    for a_,b_ in getattr(p,'kadd',[]):             # one constant added to another, in this order
        i=max([when[q]+DL+2 for q in (a_,b_) if q in when]+[getattr(p,'_ka',0)])
        while 'a_v' in at(i) or 'a_v' in at(i+1) or kl(i+1): i+=1
        at(i).update(dict(a_v=1,a_z=1,a_k=kk(b_),a_d=7)); at(i+1).update(dict(a_v=1,a_n=7,a_fw=1,a_dk=1,a_k=ki[a_],a_d=ki[a_]&7)); p._ka=i+3; Np=max(Np,i+3-first[a_])
    for n,r in rots:                               # a constant rotated by one of the code's counts
        i=max(when[n],when['R'+r])+DL+2
        while 'a_v' in at(i) or 's_v' in at(i+1) or 'a_v' in at(i+2) or kl(i+2): i+=1
        at(i).update(dict(a_v=1,a_z=1,a_k=ki[n],a_d=7)); at(i+1).update(dict(s_v=1,s_n=7,s_fw=1,s_r=ri[r],s_k=0,s_d=7)); at(i+2).update(dict(a_v=1,a_ds=3,a_dk=1,a_k=ki[n],a_d=ki[n]&7)); Np=max(Np,i+4-first[n])
    for d in sorted(ad,key=lambda d:-d.get('a_dk',0)):
        i=0
        while 'a_v' in at(i) or d.get('a_dk') and kl(i): i+=1
        at(i).update(d); Np=max(Np,i+2)
    # pieces of work before the loop: groups of steps in consecutive rows.  A step: (slot, fields, what it gives, what it needs);
    # names: V variable, T0..T7 a spare place for one, K constant, G register, SR what was rotated in the row before
    pw={}                                          # when each of them is there: (row, latency)
    def vn_(v): return (4+int(v[1:])%4,int(v[1:])//4) if v[0]=='T' and v[1:].isdigit() else (nm(V,v),0)
    for grp in getattr(p,'pre',[]):
        i=0
        while True:
            ok_=True
            for j,(sl,o) in enumerate(grp):
                r=at(i+j); q=i+j
                if sl.lower()+'_v' in r: ok_=False; break
                if sl=='A' and 'K' in o and kl(q): ok_=False; break
                if sl=='L' and q+DL<len(rows) and rows[q+DL].get('a_dk'): ok_=False; break
                for v in ('v','k'):
                    n=o.get(v)
                    if n is None or n in PK or (v=='v' and j and grp[j-1][1].get('V')==n): continue
                    if v=='k' and n in when: t_=when[n]+DL+2
                    elif n in pw: t_=pw[n]
                    else: raise SystemExit('before its value: '+n)
                    if q<t_: ok_=False
                if sl=='S' and o['r'] not in PR and q<when['R'+o['r']]+DL+2: ok_=False
            if ok_: break
            i+=1
        for j,(sl,o) in enumerate(grp):
            q=i+j; f=dict(o.get('f',{})); v=o.get('v'); k=o.get('k')
            if sl=='A':
                f.update(a_v=1)
                if 'g' in o: f.update(a_x=1,a_k=o['g'])
                elif k: f.update(a_k=kk(k))
                if o.get('sr'): f.update(a_ds=3)
                elif v: x,y=vn_(v); f.update(a_n=x,a_o=y,a_fw=int(pw[v]==q or grp[j-1][1].get('V')==v and j>0))
                else: f.update(a_z=1)
                if 'V' in o: x,y=vn_(o['V']); f.update(a_d=x,a_s=y); pw[o['V']]=q+1
                else: z=ki[o['K']]; f.update(a_dk=1,a_k=f.get('a_k',0)&7|z>>3<<3 if 'g' in o else z>>3<<3,a_d=z&7); pw[o['K']]=q+2; Np=max(Np,q+2-first.get(o['K'],99)); assert 'g' in o or not k or o.get('sr')
            elif sl=='S':
                x,y=vn_(v); f.update(s_v=1,s_n=x,s_o=y,s_fw=int(pw[v]==q or grp[j-1][1].get('V')==v and j>0),s_r=PR.get(o['r'],ri.get(o['r'],0)),s_km=int(k is not None),s_k=kk(k),s_d=7)
            else: x,y=vn_(v); z=ki[o['K']]; f.update(l_v=1,l_b=2,l_n=x,l_o=y,l_fw=int(pw[v]==q),l_k=kk(k),l_sz=1,l_dk=1,l_ln=z>>3,l_d=z&7); when[o['K']]=q; Np=max(Np,q+DL+2-first.get(o['K'],99))
            at(q).update(f)
            if o.get('V') in V: Np=max(Np,q+2)
    for n,src in p.Ksrc.items():                   # 0 - a - b out of two fixed constants (variable 0 has no value yet)
        if src[0]!='--' or n in PK: continue
        i=0
        while any('a_v' in at(i+j) for j in (0,1,3)) or 's_v' in at(i+2) or kl(i+3): i+=1
        at(i).update(dict(a_v=1,a_z=1,a_sub=1,a_k=kk(src[1]),a_d=0)); at(i+1).update(dict(a_v=1,a_n=0,a_fw=1,a_sub=1,a_k=kk(src[2]),a_d=0))
        at(i+2).update(dict(s_v=1,s_n=0,s_fw=1,s_r=3,s_k=0,s_d=7)); at(i+3).update(dict(a_v=1,a_ds=3,a_dk=1,a_k=ki[n],a_d=ki[n]&7)); Np=max(Np,i+5-first[n])
    for v,(r0,k0) in late:
        kr=max(i for i,x in enumerate(rows) if x.get('a_dk') and x.get('a_d')==ki[k0]); i=kr+1
        while 'a_v' in at(i) or 'a_v' in at(i+1): i+=1
        at(i).update(dict(a_v=1,a_z=1,a_x=1,a_k=r0,a_d=7)); at(i+1).update(dict(a_v=1,a_n=7,a_fw=1,a_sub=1,a_k=ki[k0],a_d=nm(V,v))); Np=max(Np,i+3)
    if getattr(p,'floor',0):                       # Doom's floors: DH comes from [EBX] of the turn before (variable 0 has no value yet)
        i=max(len(rows),0); at(i); rows[i].update(dict(a_v=rows[i].get('a_v',0)))
        # EBX as an address: BX into V, load
        at(i).update(dict(a_v=1,a_z=1,a_x=1,a_k=progs.BX,a_d=0)); at(i+1).update(dict(l_v=1,l_b=2,l_n=0,l_fw=1,l_k=31,l_d=nm(B,'PK'),l_ln=1))
        Np=max(Np,i+1+DL+2-T['st'])
    # what the loop takes for granted at its start, compared before its first store: ar (the add slot's result, a register or a
    # constant) against sr (the rotated one's)
    fst=min(T[o['n']] for o in p.ops if o['slot']=='W' and o['sz']!=3); sc=3 if p.t8 else 7
    if getattr(p,'un',None) or getattr(p,'low0',None):   # checked on loads: known 5 steps later
        Np=max(Np,max(i for i,r in enumerate(rows) if r.get('l_dk') and r.get('l_tf'))+DL+2-fst)
    vr={}; kr={}
    for i,r in enumerate(rows):                    # when a variable, a constant is there
        if r.get('a_v') and not r.get('a_dk') and r.get('a_t',0)!=1: vr[r['a_d']]=i
        if r.get('a_dk'): kr[(r['a_k']>>3)<<3|r['a_d']]=i
    for g in getattr(p,'guards',[]):
        # (register or constant compared, what is rotated: a variable's name or a register, [(rotate, mask, as shift)..])
        cmp_,val,sh=g; i=0
        if isinstance(val,int):                    # a register first into the spare variable
            while any('a_v' in at(j) for j in (i,i+1)) or any('s_v' in at(i+1+j) for j in range(len(sh))): i+=1
            at(i).update(dict(a_v=1,a_z=1,a_x=1,a_k=val,a_d=sc)); vn=sc; rv=i; keep=[i]
        else: vn=nm(V,val); rv=vr[vn]
        i=rv+1
        need=max([0]+[kr[ki[k]]+2 for r,k,c in sh if k and k in ki])
        while True:
            ok_=i>=need and i+len(sh)-1>=need and all('s_v' not in at(i+j) for j in range(len(sh))) and 'a_v' not in at(i+len(sh)-1)
            if vn==sc and len(sh)>1 and any(at(j).get('a_d')==sc and 'a_v' in at(j) and not at(j).get('a_dk') for j in range(rv+1,i+len(sh)-1)): ok_=0
            if ok_: break
            i+=1; assert vn!=sc or len(sh)>1 or i<rv+60
        for j,(r,k,c) in enumerate(sh): at(i+j).update(dict(s_v=1,s_n=vn,s_fw=int(i+j==rv+1),s_r=PR[r],s_km=int(k is not None),s_k=kk(k),s_shr=c,s_acc=int(j>0),s_d=7))
        q=dict(a_v=1,a_z=1,a_t=2,a_d=sc); q.update(dict(a_x=1,a_k=cmp_) if isinstance(cmp_,int) else dict(a_k=kk(cmp_))); at(i+len(sh)-1).update(q)
        Np=max(Np,i+len(sh)-1+2+1-fst,i+len(sh))
    Np=max(Np,len(rows)); at(Np-1); pro=rows[:Np]
    # ------------------------------------------------ behind it: registers as the game expects them, the counter
    ep=[]
    for g,k,*a in p.epi:
        b=dict(l_v=1,l_gw=1,l_d=g,l_k=31)
        if k=='K': b.update(l_b=0,l_k=ki[a[0]])
        elif k=='V': b.update(l_b=2,l_n=nm(V,a[0]),l_k=kk(a[1]) if len(a)>1 else 31)
        elif k=='X': b.update(l_b=1,l_n=nm(X,a[0]))
        elif k=='XT': b.update(l_b=1,l_n=nm(X,a[0]),l_te=1,l_tn=nm(B,a[1]))
        elif k=='XS': b.update(l_b=1,l_n=a[0])
        elif k=='PK': b.update(l_b=3,w_bn=nm(B,'PK'))
        elif k=='T':
            b.update(l_b=0,l_te=1,l_tn=nm(B,a[0]),l_k=kk(a[1]) if a[1] in ki else 31)
        elif k=='AL': b.update(l_b=0,l_te=1,l_h=1,l_k=kk(a[0]))      # the byte drawn last
        elif k=='VM': b.update(l_ln=a[1] if len(a)>1 else 0,l_b=2,l_n=nm(V,a[0]),l_te=1,l_tf=1,w_bn=nm(B,'PK'))
        elif k=='KM': b.update(l_ln=a[1] if len(a)>1 else 0,l_b=0,l_te=1,l_tf=1,l_k=kk(a[0]),w_bn=nm(B,'PK'))
        ep.append(b)
    lb={}                                          # the bytes these read are there?
    for o in p.ops:
        if o['slot']=='L' and o['dst'][:2]!='K:': lb[nm(B,o['dst'])]=max(lb.get(nm(B,o['dst']),0),T[o['n']]+DL+1-max(T.values()))
    for j,(g,k,*a) in enumerate(p.epi):
        q=nm(B,'PK') if k in('PK','VM','KM') else nm(B,a[1]) if k=='XT' else nm(B,a[0]) if k=='T' else None
        ep[j]['_']=max(lb.get(q,0) if q is not None else 0,(3 if getattr(p,'es2',None) else j) if k=='XS' else 0)
    todo=ep; ep=[]
    while todo:
        r=next((r for r in todo if r['_']<=len(ep)),None)
        if r: todo.remove(r); del r['_']
        ep.append(r or {})
    while len(ep)<3: ep.append({})
    for i,(v_,k_,acc,d_,*r_) in enumerate(getattr(p,'es2',[])): ep[i].update(s_v=1,s_n=nm(V,v_),s_r=PR[r_[0]] if r_ else 3,s_km=int(k_ is not None),s_k=kk(k_),s_acc=acc,s_d=d_)
    for i,(d_,k_) in enumerate(getattr(p,'mem',[])):   # into the game's memory: a variable or this turn's quotient
        while i+1>=len(ep): ep.append({})
        ep[i].update(s_v=1,s_n=0 if isinstance(d_,int) else nm(V,d_),s_q=d_ if isinstance(d_,int) else 0,s_r=3,s_d=7); ep[i+1].update(w_v=1,w_o=7,w_sr=1,w_k=ki[k_],w_sz=2)
    if getattr(p,'es',None): v_,r_,k_=p.es; ep[0].update(s_v=1,s_n=nm(V,v_),s_r=PR[r_],s_km=1,s_k=kk(k_),s_d=6)
    if cn: ep[0].update(s_v=1,s_n=nm(V,cn),s_r=3,s_d=max(set(range(4 if p.t8 else 8))-{nm(X,a[0]) for g,k,*a in p.epi if k in('X','XT')})); ep[1].update(w_v=1,w_o=7,w_sr=1,w_k=kc,w_sz=2)
    assert len(V)<=(4 if p.t8 else 8) and len(X)<=8 and len(B)<=8,(V,X,B)
    return dict(II=II,T=T,pro=pro,lp=lp,ep=ep,V=V,X=X,B=B,ki=ki,tmpl=tb,off=off)
if __name__=='__main__':
    for n,p in progs.all_().items():
        a=assemble(p); print('%-12s II %2d  stages %d  before %2d  behind %d  rows %2d  V%d X%d B%d'%(n,a['II'],max(a['T'].values())//a['II']+1,len(a['pro']),len(a['ep']),len(a['pro'])+a['II']+len(a['ep']),len(a['V']),len(a['X']),len(a['B'])))
