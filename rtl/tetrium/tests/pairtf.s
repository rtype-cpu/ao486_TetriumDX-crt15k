# SPDX-License-Identifier: GPL-3.0-or-later
# A POPF that sets TF with a pair behind it: the single-step trap comes after the first of the two (tests/pair.sh).
.code32
.text
.globl _start
_start: lgdt gdtr
    ljmp $8, $1f
1:  mov $0x10, %eax
    mov %ax, %ds; mov %ax, %es; mov %ax, %ss
    mov $0x9fff0, %esp
    cld
    mov $0x60000, %edi; mov $isr, %eax; mov %eax, %edx; mov $0x00080000, %eax; mov %dx, %ax
    and $0xffff0000, %edx; or $0x8e00, %edx
    mov $256, %ecx
1:  mov %eax, (%edi); mov %edx, 4(%edi); add $8, %edi; loop 1b
    lidt idtr
    mov $0x70000, %edi; mov $6, %ebp
    xor %ebx, %ebx; xor %ecx, %ecx; xor %edx, %edx
top: mov $0, %eax
    pushl $0x102
    pushl $0x102
    mov (%esp), %eax
    nop
    popf
    inc %ebx
    add $16, %ecx
    inc %edx
    pushl $2
    popf
    add $4, %esp
    dec %ebp
    jnz top
    cli
    hlt
isr: push %eax
    mov 4(%esp), %eax
    mov %eax, (%edi); mov %ecx, 4(%edi); add $8, %edi
    andl $0xfffffeff, 12(%esp)
    pop %eax
    iret
idtr: .word 0x7ff
    .long 0x60000
gdtr: .word 31
    .long gdt
    .balign 8
gdt: .quad 0, 0x00cf9b000000ffff, 0x00cf93000000ffff, 0
