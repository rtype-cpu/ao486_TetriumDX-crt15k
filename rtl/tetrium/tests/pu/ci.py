# ci.py OBJ1 OBJ2 SEEDS [loop...] : the loops with interrupts (and pages that go away): same results as the CPU alone?
import sys,ct,cu,cm,sysm
o1,o2=sys.argv[1:3]; bad=0
for n in sys.argv[4:] or ['duke wall','duke holes','duke floor','doom wall','doom floor','quake depth','df wall','df plain','df floor']:
    for sd in range(1,int(sys.argv[3])+1):
        for pages in (0,1):
            t='i'+n.replace(' ','')+str(sd)
            if n[:2]=='df': E,A,NL,H=cu.make(n,sd,t,[30,80,40,16,40,9])
            elif n=='mc2 ground': E,A,NL,H=cm.make(n,sd,t,[100,70,320,33,16,9])
            elif n=='sw tex': E,A,NL,H=cm.make_sw(n,sd,t,[100,70,320,33,16,9])
            else: E,A,NL=ct.make(n,sd,t,[16,40,9,40]); H=ct.test.HEAD
            sysm.sysm(t,sd,pages,0x40000,0x90000 if n[:2] not in('df','mc','sw') else 0x58000); q=[]
            for o in(o1,o2):
                x,m=ct.run(o,t,E,A,H,irq=[400,1500][sd&1]); L=x.split('\n'); q.append(([l.split()[1:9] for l in L if l[:1]=='E'],m,[l for l in L if l.startswith('ints')],[l for l in L if l.startswith('stopped')]))
            a,b=q; idx=[4] if n in('mc2 ground','sw tex') else [0,1,2,4,5,7] if n[:3]=='brr' else [1,2,3,4,5,6,7] if n=='df sprite' else [0,1,2,3,4,5,6,7] if n[-5:]!='holes' and n!='duke sprite' else [1,2,4,5,6,7] if n[0]=='d' else [0,1,2,4,5,6,7]
            regs=sum([p[i] for i in idx]!=[r[i] for i in idx] for p,r in zip(a[0],b[0])); dm=[i for i in range(len(a[1])) if a[1][i]!=b[1][i]] if a[1]!=b[1] else []
            stk=[i for i in dm if not(0x9f000<=i<0xa0000)]; ok=regs==0 and not stk and len(a[0])==len(b[0])==len(NL)
            bad+=not ok; print('%-11s seed %d pages %d %s'%(n,sd,pages,'ok  ' if ok else 'BAD '),len(a[0]),len(b[0]),'regs',regs,'mem',len(stk),[hex(i) for i in stk[:3]],a[2],b[2],a[3][:1])
print('bad',bad)
