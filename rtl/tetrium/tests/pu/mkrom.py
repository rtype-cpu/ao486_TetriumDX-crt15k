# the unit's memories: pu_um.hex (programs, one row a clock), pu_pm.hex (patterns of the code; the last 64 rows: descriptors and
# constants, which the unit copies to its small memories after a reset), pu_cm.hex ({program, offset}: may the game write there)
# usage: mkrom.py OUTDIR [loop,loop..]
import sys,progs
from asm import assemble,PKV,PRV
from fields import pack,W
M=0xffffffff
ALL='duke wall,duke holes,duke floor,duke slope,doom wall,doom floor,quake depth,df wall,df plain,df floor'
def rom(names):
    Q=progs.all_(); um=[0]*512; pm=[(M<<42)|M]*512; cm=[0]*4096; row=0; pat=16; info={}
    for i,n in enumerate(names):
        p=Q[n]; a=assemble(p); rows=a['pro']+a['lp']+a['ep']; st=row
        for k,r in enumerate(rows): um[row+k]=pack(r)
        np,n2=st+len(a['pro']),len(a['lp']); mx=max(a['T'].values()); dr=np+mx%n2
        f=lambda k,d=0:getattr(p,k,d)
        un=f('un',None); ux=(1<<115)|(un[0]<<110)|(un[1]<<94)|(un[2]<<77)|(un[3]<<68) if un else 0
        if not un: ux=(f('eo2')<<94)|(f('xo2')<<77)|(f('nh')<<68)
        ds=(f('jo')<<116)|ux|(f('xo',len(a['tmpl']))<<59)|(f('z8')<<58)|(int(f('e2',None) is not None)<<57)|((f('e2',0) or 0)<<53)|(f('eo')<<49)|(st<<40)|((mx//n2)<<37)|(dr<<28)|(np<<19)|((np+n2-1)<<10)|((st+len(rows)-1)<<1)|p.t8; row+=len(rows)
        pm[448+2*i]=ds&((1<<84)-1); pm[449+2*i]=ds>>84
        mk=[]
        for t in p.code.split(): mk+=[0]*int(t.split(':')[1][:-1]) if t[0]=='{' else [255]*(len(t)//2)
        b=bytearray(a['tmpl']); L=len(b)
        if un: assert L==un[0]; b[-1]=p.mrm; mk[-1]=0x3f     # ModRM: any length of offset
        if 'j' in a['off']:                       # the jump back: to the head
            q,w=a['off']['j']; assert q+w==L; b[q:]=(-L&((1<<8*w)-1)).to_bytes(w,'little'); mk[q:]=[255]*w
        if f('jo'): mk[p.jo:p.jo+4]=[255]*4       # (not read again at every start: no store there)
        for q in range(min(L,256)): cm[i<<8|q]=max([0]+[z+1 for z in range(3) if all(q+j<L and mk[q+j]==0 for j in range(1<<z))])
        if f('jo'): mk[p.jo:p.jo+4]=[0]*4         # (compared with the code's address)
        if f('tail'):
            g=192-L; b+=bytes(g); mk+=[0]*g
            for k in range(16): x=p.tail[16*k:16*k+16]; n_=x.index(0xe9)+5; b+=x; mk+=[255]*n_+[0]*(16-n_)
            L=len(b)
        pad=-L%4; b+=bytes(pad); mk+=[0]*pad; k=len(b)//4; w=lambda v,j: int.from_bytes(bytes(v[4*j:4*j+4]),'little')
        pm[i]=(w(mk,0)<<42)|(int(i==len(names)-1)<<41)|(pat<<32)|w(b,0)
        ks=[j for j in range(k) if w(mk,j) or not f('skip') or j==k-1]     # (long pieces which don't matter are left out)
        for q,j in enumerate(ks): pm[pat+q]=(((pad<<1|1)<<32 if j==k-1 else 0)|w(mk,j))<<42|(((ks[q+1]-j-1) if j<k-1 else 0)<<32)|w(b,j)
        pat+=len(ks); info[n]=(len(a['pro']),n2,len(a['ep']),L)
    for i in range(32): pm[480+i]=(PRV.get(i,0) if i<8 else 0)<<42|(PKV.get(i,0)&M)
    assert row<=512 and pat<=448 and len(names)<=16,(row,pat)
    return um,pm,cm,info,row,pat
if __name__=='__main__':
    o=sys.argv[1]; um,pm,cm,info,row,pat=rom((sys.argv[2] if len(sys.argv)>2 else ALL).split(','))
    for f,m,w in(('um',um,(W+3)//4),('pm',pm,21),('cm',cm,1)): open(f'{o}/pu_{f}.hex','w').writelines('%0*x\n'%(w,x) for x in m)
    print(info,'rows',row,'patterns',pat)
