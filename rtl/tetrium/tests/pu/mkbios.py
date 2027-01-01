# Puts the drawing unit's programs into a boot0.rom: they and a short loader go into its largest empty piece, and the reset jump
# goes there first. On a core without the ports (PU_LOAD) the loader goes on at once. The BIOS itself isn't changed.
# usage: mkbios.py boot0.rom pu.img new.rom        (pu.img: BIG=1 mkrom.py)
import sys,re,struct
b=bytearray(open(sys.argv[1],'rb').read()); im=open(sys.argv[2],'rb').read()
assert len(b)==65536 and b[0xfff0]==0xea and b[0xfff3:0xfff5]==b'\x00\xf0','not a BIOS this knows'
post=b[0xfff1:0xfff5]
def asm(img):
    c=bytes.fromhex('fa fc 8cc8 8ed8 bad8d0 ec 3c50')+b'\x75%c'      # cli; cld; mov ax,cs; mov ds,ax; mov dx,D0D8; in al,dx; cmp al,50; jne post
    l=b'\xbe'+struct.pack('<H',img)                                  # mov si,img
    l+=bytes.fromhex('b2d8 66ad 66ef ad 91 ad e307 b2dc f3666f ebee') # L: mov dl,D8; lodsd; out dx,eax; lodsw; xchg cx,ax; lodsw; jcxz post; mov dl,DC; rep outsd; jmp L
    return c%len(l)+l+b'\xea'+bytes(post)
n=len(asm(0)); m=max(re.finditer(rb'\x00{64,}',bytes(b[:0xe000])),key=lambda m:m.end()-m.start()); at=m.start()+32&~15
assert at+n+len(im)+16<=m.end(),('no room',m.end()-at,n+len(im))
old=sum(b)&255; c=asm(at+n); b[at:at+n+len(im)]=c+im; b[0xfff1:0xfff3]=struct.pack('<H',at)
b[at+n+len(im)]=(old-sum(b))&255                                     # (the BIOS's byte sum stays)
open(sys.argv[3],'wb').write(b); print('loader at F000:%04X, %d bytes of programs, %d bytes left'%(at,len(im),m.end()-at-n-len(im)-1))
