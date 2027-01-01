# the programs as the BIOS would load them: run/NAME.pu (lines: memory, address, value)
import sys,progs
from asm import assemble,PKV,PRV
from fields import pack
M=0xffffffff
def rom(names,Q=None,real={}):
    Q=Q or progs.all_(); o=[]; row=0; pat=16; info={}
    for i,n in enumerate(names):
        p=Q[n]; a=assemble(p); rows=a['pro']+a['lp']+a['ep']; st=row
        for k,r in enumerate(rows):
            v=pack(r)
            for s in range(3): o.append((s,row+k,v>>40*s&(1<<40)-1))
        np,n2=st+len(a['pro']),len(a['lp']); mx=max(a['T'].values()); dr=np+mx%n2
        f=lambda k,d=0:getattr(p,k,d)
        un=f('un',None); ux=(1<<115)|(un[0]<<110)|(un[1]<<94)|(un[2]<<77)|(un[3]<<68) if un else 0
        o.append((5,i,ux|(f('xo',len(a['tmpl']))<<59)|(f('z8')<<58)|(int(f('e2',None) is not None)<<57)|((f('e2',0) or 0)<<53)|(f('eo')<<49)|(st<<40)|((mx//n2)<<37)|(dr<<28)|(np<<19)|((np+n2-1)<<10)|((st+len(rows)-1)<<1)|p.t8)); row+=len(rows)
        mk=[]
        for t in p.code.split(): mk+=[0]*int(t.split(':')[1][:-1]) if t[0]=='{' else [255]*(len(t)//2)
        b=bytearray(a['tmpl']); L=len(b)
        if un: assert L==un[0]; b[-1]=p.mrm; mk[-1]=0x3f     # ModRM: any length of offset
        if 'j' in a['off']:                       # the jump back: to the head
            q,w=a['off']['j']; assert q+w==L; b[q:]=(-L&((1<<8*w)-1)).to_bytes(w,'little'); mk[q:]=[255]*w
        for q in range(L):
            o.append((6,i<<8|q,sum((all(q+j<L and mk[q+j]==0 for j in range(1<<z)))<<z for z in range(3))))
        pad=-L%4; b+=bytes(pad); mk+=[0]*pad; k=len(b)//4
        o.append((3,i,(int(i==len(names)-1)<<41)|(pat<<32)|int.from_bytes(b[:4],'little'))); o.append((4,i,int.from_bytes(bytes(mk[:4]),'little')))
        for j in range(k): o.append((3,pat+j,int.from_bytes(b[4*j:4*j+4],'little'))); o.append((4,pat+j,((pad<<1|1)<<32 if j==k-1 else 0)|int.from_bytes(bytes(mk[4*j:4*j+4]),'little')))
        pat+=k; info[n]=(len(a['pro']),n2,len(a['ep']),L)
    for k_,v in PKV.items(): o.append((7,k_,v&M))
    for k_,v in PRV.items(): o.append((7,32+k_,v))
    for i in range(len(names),16): o.append((3,i,0xffffffff)); o.append((4,i,0xffffffff))
    assert row<=512 and pat<=512,(row,pat)
    return o,info,row,pat
if __name__=='__main__':
    o,info,row,pat=rom(sys.argv[2].split(',')); open(sys.argv[1],'w').writelines('%d %d %x\n'%x for x in o); print(info,'rows',row,'patterns',pat)
