# sysm.py: the tests' memory with interrupts and paging: IDT, page tables, handlers at 0x180000
import struct,random
d=lambda x:struct.pack('<I',x&0xffffffff)
def sysm(tag,seed,pages,lo=0x40000,hi=0x90000):
    R=random.Random(seed); f=f'run/{tag}'; v=list(struct.unpack('<49I' if 0 else '<%dI'%(len(open(f+'.reg','rb').read())//4),open(f+'.reg','rb').read()))
    m=open(f+'.mem','r+b'); B=0x180000; PD,PT=B+0x1000,B+0x2000
    def w(a,b): m.seek(a); m.write(b)
    pf=bytes.fromhex('50 51')+b'\x0f\x20\xd0'+bytes.fromhex('c1e80c')+b'\x80\x0c\x85'+d(PT)+b'\x01'+b'\xff\x05'+d(B+0x4000)+bytes.fromhex('0f20d8 0f22d8')+bytes.fromhex('59 58 83c404 cf')
    # interrupt: count, throw the data's pages out again
    ih=bytes.fromhex('50 51')+b'\xff\x05'+d(B+0x4004)+(b'\xb9'+d(0)+b'' if 0 else b'')
    if pages:
        ih+=b'\xb8'+d(lo>>12)+b'\x80\x24\x85'+d(PT)+b'\xfe'+b'\x40'+b'\x3d'+d(hi>>12)+b'\x72'; ih+=bytes([(-(8+1+5+2))&255])+bytes.fromhex('0f20d8 0f22d8')
    ih+=bytes.fromhex('59 58 cf')
    w(B+0x5000,ih); w(B+0x5100,pf)
    g=lambda a:struct.pack('<HHHH',a&0xffff,8,0x8e00,a>>16)
    w(B,b''.join(g(B+0x5000 if i!=14 else B+0x5100) for i in range(256)))
    for i in range(1024): w(PT+4*i,d(i<<12|(0x66 if pages and lo<=i<<12<hi else 0x67)))
    for i in range(1023): w(PD+4*i,d((PT if i==0 else 0)|(0x67 if i==0 else 0)))
    m.close(); v[9]=0x202; v[14],v[15]=B,0x7ff
    if pages: v[10]|=0x80000001; v[11]=PD
    open(f+'.reg','wb').write(struct.pack('<%dI'%len(v),*v))
