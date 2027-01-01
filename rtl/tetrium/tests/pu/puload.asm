; PULOAD file : puts other programs into the drawing unit from DOS (a core with PU_LOAD; file: pu.img of BIG=1 mkrom.py)
; nasm -f bin -o PULOAD.COM puload.asm
        org 100h
        cpu 386
        mov ah,4Ah              ; give back memory behind 64K (the buffer is a block of its own)
        mov bx,1000h
        int 21h
        mov dx,0D0D8h
        in al,dx
        and al,0FEh
        mov dx,nocore
        cmp al,50h
        jne fail
        mov si,81h
        cld
skip:   lodsb
        cmp al,' '
        je skip
        cmp al,9
        je skip
        dec si
        mov dx,si
name:   lodsb
        cmp al,' '
        ja name
        mov byte [si-1],0
        mov ax,3D00h
        int 21h
        jc ferr
        mov bp,ax
        mov ah,48h              ; 64K for the file
        mov bx,1000h
        int 21h
        mov dx,nomem
        jc fail
        mov bx,bp
        push ds
        mov ds,ax
        xor dx,dx
        mov cx,0FFFFh
        mov ah,3Fh
        int 21h
        jc rerr
        cmp ax,16
        jb rerr
        mov cx,ax               ; the whole file must be blocks up to the last one (count 0)
        xor si,si
chk:    mov ax,cx
        sub ax,si
        jbe rerr
        cmp ax,8
        jb rerr
        mov ax,[si+4]
        cmp word [si+6],0
        jne rerr
        test ax,ax
        jz good
        cmp ax,240
        ja rerr
        shl ax,2
        add ax,8
        add si,ax
        jc rerr
        jmp chk
good:   xor si,si
next:   mov dx,0D0D8h
        lodsd
        out dx,eax
        lodsw
        xchg cx,ax
        lodsw
        jcxz done
        mov dl,0DCh
        rep outsd
        jmp next
done:   pop ds
        mov dx,ok
        mov ah,9
        int 21h
        mov ax,4C00h
        int 21h
rerr:   pop ds
ferr:   mov dx,nofile
fail:   mov ah,9
        int 21h
        mov ax,4C01h
        int 21h
nocore  db "This core's drawing unit can't be loaded.",13,10,'$'
nofile  db "PULOAD file: no such file, or not one for the unit.",13,10,'$'
nomem   db 'Not enough memory.',13,10,'$'
ok      db 'Programs loaded.',13,10,'$'
