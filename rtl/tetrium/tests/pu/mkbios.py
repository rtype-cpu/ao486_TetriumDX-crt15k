# Puts the drawing unit's programs into a boot0.rom: they and a short loader go into its largest empty piece, and the reset jump
# goes there first. On a core without the ports (PU_LOAD) the loader goes on at once. The BIOS itself isn't changed.
# usage: mkbios.py boot0.rom pu.img new.rom        (pu.img: BIG=1 mkrom.py)
import sys,re,struct
b=bytearray(open(sys.argv[1],'rb').read()); im=open(sys.argv[2],'rb').read()
assert len(b)==65536 and b[0xfff0]==0xea and b[0xfff3:0xfff5]==b'\x00\xf0','not a BIOS this knows'
post=b[0xfff1:0xfff5]
def asm(at):                          # AT: where it lies.  GET: the next dword of the packed stream (a byte for eight says which aren't zero)
    w=lambda v: struct.pack('<H',v)
    return (bytes.fromhex('fa fc 8cc8 8ed8 bad8d0 ec 3c50 7541')                        # cli; cld; ds=cs; mov dx,D0D8; in al,dx; cmp al,50; jne post
        +b'\xbe'+w(at+84)+bytes.fromhex('bb0100')                                       # mov si,stream; mov bx,1
        +b'\xbd'+w(at+0x19)+bytes.fromhex('eb19 b2d8 66ef')                             # L: GET; mov dl,D8; out dx,eax
        +b'\xbd'+w(at+0x22)+bytes.fromhex('eb10 91 e32a')                               # GET; xchg cx,ax; jcxz post
        +b'\xbd'+w(at+0x2c)+bytes.fromhex('b2dc eb06 66ef e2fa ebe2')                   # mov dl,DC; M: GET; out dx,eax; loop M; jmp L
        +bytes.fromhex('bf0400 83fb01 7505 8a1c 46 b701 d1eb b000 7301 ac 66c1c808 4f 75e8 ffe5')   # GET: four times a byte or 0 into EAX; jmp bp
        +b'\xea'+bytes(post))                                                           # post: jmp F000:E05B
def pack(d):
    o=bytearray()
    for i in range(0,len(d),8): z=d[i:i+8]; o.append(sum((x!=0)<<k for k,x in enumerate(z))); o+=bytes(x for x in z if x)
    return bytes(o)
im=pack(im); n=len(asm(0)); assert n==84
m=max(re.finditer(rb'\x00{64,}',bytes(b[:0xe000])),key=lambda m:m.end()-m.start()); at=m.start()+32&~15
assert at+n+len(im)+16<=m.end(),('no room',m.end()-at,n+len(im))
old=sum(b)&255; c=asm(at); b[at:at+n+len(im)]=c+im; b[0xfff1:0xfff3]=struct.pack('<H',at)
b[at+n+len(im)]=(old-sum(b))&255                                     # (the BIOS's byte sum stays)
open(sys.argv[3],'wb').write(b); print('loader at F000:%04X, %d bytes of programs, %d bytes left'%(at,len(im),m.end()-at-n-len(im)-1))
