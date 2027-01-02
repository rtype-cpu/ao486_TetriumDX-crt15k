# the unit's memories: pu_um.hex (programs, one row a clock), pu_pm.hex (patterns of the code; the last 64 rows: descriptors and
# constants, which the unit copies to its small memories after a reset), pu_cm.hex ({program, offset}: may the game write there)
# usage: [BIG=1] mkrom.py OUTDIR [loop,loop..]      (BIG: 32 programs, 1024 rows, for a core with PU_BIG; also writes pu.img, what a
# loader sends to the ports D0D8 (control) and D0DC (data) of a core with PU_LOAD: blocks of {control, count, dwords}, count 0 ends)
import sys,os,struct,progs
from asm import assemble,PKV,PRV
from fields import pack,W
M=0xffffffff
ALL='duke wall,duke holes,duke floor,duke slope,doom wall,doom floor,quake depth,df wall,df plain,df floor,descent v2'
BIG=int(os.environ.get('BIG','0')); PW,RW=(5,10) if BIG else (4,9); NP,NR=1<<PW,1<<RW; DB=NR-(4<<PW)
if BIG: ALL+=',wh wall,wh floor,wh sprite,wh holes,duke col,duke sprite,tw col,rott floor,df sprite,brr persp,brr flat,mc2 ground'      # (the last two: Witchaven's extras too)
def rom(names):
    Q=progs.all_(); um=[0]*NR; pm=[(M<<42)|M]*NR; cm=[0]*(NP<<8); row=0; pat=NP; info={}
    for i,n in enumerate(names):
        p=Q[n]; a=assemble(p); rows=a['pro']+a['lp']+a['ep']; st=row
        for k,r in enumerate(rows): um[row+k]=pack(r)
        np,n2=st+len(a['pro']),len(a['lp']); mx=max(a['T'].values()); dr=np+mx%n2
        f=lambda k,d=0:getattr(p,k,d)
        un=f('un',None); ux=(1<<115)|(un[0]<<110)|(un[1]<<94)|(un[2]<<77)|(un[3]<<68) if un else 0
        if not un: ux=(f('tc0')<<110)|(f('eo2')<<94)|(f('xo2')<<77)|((f('nh')|f('lim')<<1)<<68)
        ds=0                                      # the descriptor, its fields from the top (dsc_t)
        for v,w_ in ((192^f('jt_at') if f('jt_at') else 0,8),(f('jo'),8),(ux>>68,48),(f('xo',len(a['tmpl'])),9),(f('z8'),1),(int(f('e2',None) is not None),1),(f('e2',0) or 0,4),(f('eo'),4),
                     (st,RW),(mx//n2,3),(dr,RW),(np,RW),(np+n2-1,RW),(st+len(rows)-1,RW),(int(p.t8),1)): assert v<1<<w_,(n,v,w_); ds=ds<<w_|v
        row+=len(rows); pm[DB+2*i]=ds&((1<<84)-1); pm[DB+1+2*i]=ds>>84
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
            g=(f('jt_at') or 192)-L; b+=bytes(g); mk+=[0]*g; z=len(p.tail)//16
            for k in range(16): x=p.tail[z*k:z*k+z]; n_=f('tl')[k] if f('tl') else x.index(0xe9)+5; b+=x; mk+=f('tmk')[z*k:z*k+z] if f('tmk') else [255]*n_+[0]*(z-n_)
            L=len(b)
        pad=-L%4; b+=bytes(pad); mk+=[0]*pad; k=len(b)//4; w=lambda v,j: int.from_bytes(bytes(v[4*j:4*j+4]),'little')
        pm[i]=(w(mk,0)<<42)|(int(i==len(names)-1)<<41)|((pat>>1 if BIG else pat)<<32)|w(b,0)
        ks=[j for j in range(k) if w(mk,j) or not f('skip') or j==k-1]     # (long pieces which don't matter are left out)
        for q,j in enumerate(ks): pm[pat+q]=(((pad<<1|1)<<32 if j==k-1 else 0)|w(mk,j))<<42|(((ks[q+1]-j-1) if j<k-1 else 0)<<32)|w(b,j)
        pat+=len(ks); pat+=pat&BIG; info[n]=(len(a['pro']),n2,len(a['ep']),L)
    for i in range(32): pm[DB+2*NP+i]=(PRV.get(i,0) if i<8 else 0)<<42|(PKV.get(i,0)&M)
    assert row<=NR and pat<=DB and len(names)<=NP,(row,pat)
    return um,pm,cm,info,row,pat
def image(um,pm,cm,row,pat,n):
    o=b''
    def blk(mem,ad,w):                        # (at most 240 dwords a block: whole rows, whole eights)
        nonlocal o; per=(5,3,.125)[mem]
        for q in range(0,len(w),240): z=w[q:q+240]; o+=struct.pack('<2I',mem<<28|ad+int(q/per)|(0 if o else 1<<31),len(z))+struct.pack('<%dI'%len(z),*z)
    sp=lambda v,k:[v>>32*j&M for j in range(k)]
    blk(0,0,[x for v in um[:row] for x in sp(v,5)]); blk(1,0,[x for v in pm[:pat] for x in sp(v,3)]); blk(1,DB,[x for v in pm[DB:DB+2*NP+32] for x in sp(v,3)])
    blk(2,0,[sum(cm[q+j]<<2*j for j in range(8)) for q in range(0,n<<8,8)])
    return o+struct.pack('<2I',1<<30,0)
if __name__=='__main__':
    o=sys.argv[1]; um,pm,cm,info,row,pat=rom((sys.argv[2] if len(sys.argv)>2 else ALL).split(','))
    for f,m,w in(('um',um,(W+3)//4),('pm',pm,21),('cm',cm,1)): open(f'{o}/pu_{f}.hex','w').writelines('%0*x\n'%(w,x) for x in m)
    im=image(um,pm,cm,row,pat,len(info)); open(f'{o}/pu.img','wb').write(im) if BIG else 0
    print(len(im),'bytes to load;',info,'rows',row,'patterns',pat)
