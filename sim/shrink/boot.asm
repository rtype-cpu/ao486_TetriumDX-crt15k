; Boot floppy for the simulated PC: reads, writes and checks sectors through the BIOS (floppy, DMA), date and time, the RTC's
; and the timer's pace, the RTC's periodic interrupt, the game port. Results go to port E9h. nasm -f bin boot.asm -o boot.img
        org 7C00h
; (Expected: 0000 dwords wrong twice, 0012 ticks. The BIOS wait says ERROR and the game port 0000, before and after the space
; savings alike: the simulated PC has no joystick; sim/shrink/run.sh joy and rtc test those two parts.)
        bits 16
        xor ax, ax
        mov ss, ax
        mov sp, 7C00h
        mov ds, ax
        sti
        mov [drive], dl
        mov ax, 0220h           ; the rest of this program: sectors 2 to 5
        mov al, 4
        mov bx, 7E00h
        mov es, [zero]
        mov cx, 2
        mov dh, 0
        int 13h
        jc $
        jmp start
zero    dw 0
drive   db 0
        times 510-($-$$) db 0
        dw 0AA55h

putc:   out 0E9h, al
        ret
puts:   lodsb
        or al, al
        jz .r
        call putc
        jmp puts
.r:     ret
hex2:   push ax
        shr al, 4
        call .n
        pop ax
.n:     and al, 15
        cmp al, 10
        sbb al, 69h
        das
        jmp putc
hex4:   xchg al, ah
        call hex2
        xchg al, ah
        jmp hex2

; track (cx, dh) of 18 sectors: ah = 2 read, 3 write; 2000:0
track:  mov al, 18
        mov bx, 2000h
        mov es, bx
        xor bx, bx
        mov dl, [drive]
        int 13h
        ret
; compares 2000:0 with the pattern: dword n of sector s = (s << 16 | n) * 9E3779B1h; ebx = first sector, count in bp
check:  xor di, di
        xor bp, bp
        mov cx, 18
.s:     push cx
        mov edx, ebx
        shl edx, 16
        mov cx, 128
.d:     mov eax, edx
        imul eax, eax, 9E3779B1h
        cmp eax, [es:di]
        je .ok
        inc bp
.ok:    add di, 4
        inc edx
        loop .d
        inc ebx
        pop cx
        loop .s
        ret
report: mov ax, bp
        call hex4
        mov si, m_bad
        jmp puts

start:  mov si, m_read
        call puts
        mov cx, 0201h           ; cylinder 2, head 0: sectors 72 to 89
        mov dh, 0
        mov ah, 2
        call track
        jc error
        mov ebx, 72
        call check
        call report
        mov cx, 4F01h           ; the same data to cylinder 79, head 1, and back
        mov dh, 1
        mov ah, 3
        call track
        jc error
        push es
        pop ds
        xor si, si
        mov cx, 2304
.clr:   mov dword [si], 0
        add si, 4
        loop .clr
        xor ax, ax
        mov ds, ax
        mov si, m_write
        call puts
        mov cx, 4F01h
        mov dh, 1
        mov ah, 2
        call track
        jc error
        mov ebx, 72
        call check
        call report

        mov si, m_time
        call puts
        mov ah, 4
        int 1Ah
        mov ax, cx
        call hex4
        mov ax, dx
        call hex4
        mov al, ' '
        call putc
        mov ah, 2
        int 1Ah
        mov ax, cx
        call hex4
        mov al, dh
        call hex2

        ; timer ticks in one second of the RTC
        mov si, m_tick
        call puts
        call edge
        mov ax, [46Ch]
        push ax
        call edge
        mov ax, [46Ch]
        pop bx
        sub ax, bx
        call hex4

        ; the BIOS waits 50 ms with the RTC's periodic interrupt
        mov si, m_wait
        call puts
        mov ah, 0
        call pit
        mov bx, ax
        mov ah, 86h
        mov cx, 0
        mov dx, 50000
        int 15h
        mov si, m_err
        jc .e
        mov si, m_ok
.e:     call puts

        ; game port: loops until each axis bit falls
        mov si, m_joy
        call puts
        cli
        mov dx, 201h
        out dx, al
        xor cx, cx
.j:     in al, dx
        test al, 1
        jz .jd
        inc cx
        jnz .j
.jd:    sti
        mov ax, cx
        call hex4
        mov si, m_done
        call puts
        cli
        hlt
error:  mov si, m_err
        call puts
        mov al, ah
        call hex2
        mov si, m_done
        call puts
        hlt
pit:    mov al, 0
        out 43h, al
        in al, 40h
        mov ah, al
        in al, 40h
        xchg al, ah
        ret
edge:   mov al, 0
        out 70h, al
        in al, 71h
        mov bl, al
.w:     mov al, 0
        out 70h, al
        in al, 71h
        cmp al, bl
        je .w
        ret
m_read  db 13, 10, 'TEST track read: ', 0
m_write db 'TEST track written and read back: ', 0
m_bad   db ' dwords wrong', 10, 0
m_time  db 'TEST date time: ', 0
m_tick  db 10, 'TEST ticks in a second: ', 0
m_wait  db 10, 'TEST wait 50 ms: ', 0
m_joy   db 10, 'TEST game port loops: ', 0
m_ok    db 'ok', 0
m_err   db 'ERROR ', 0
m_done  db 10, 'TEST done', 10, 0
        times 512*36*2-($-$$) db 0
%assign s 72
%rep 18
%assign n 0
%rep 128
        dd ((s << 16 | n) * 9E3779B1h) & 0FFFFFFFFh
%assign n n+1
%endrep
%assign s s+1
%endrep
        times 1474560-($-$$) db 0
