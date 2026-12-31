# SPDX-License-Identifier: GPL-3.0-or-later
# MUL / IMUL / DIV / IDIV / AAM / AAD of random operands in every size, with quotient overflows (the
# handler of INT 0 steps over the instruction: all are 3 bytes long).  Real mode .COM, run by tests/lock.sh
.code16
.text
.org 0x100
_start:
  cli
  xor %ax,%ax
  mov %ax,%es
  movw $h0,%es:0
  mov %cs,%ax
  movw %ax,%es:2
  mov $0x9E3779B9,%esi
  mov $300,%edi
l:
  call rnd; mov %eax,%ebx
  call rnd; mov %eax,%ecx
  call rnd; mov %al,%dl; and $31,%dl; push %cx; mov %dl,%cl; mov %eax,%edx; shr %cl,%edx; pop %cx
  test $0x10000,%edi
  mov %edi,%eax; and $7,%al; cmp $3,%al; ja 1f
  mov %al,%ah; shl $3,%ah; xchg %cl,%ah; shr %cl,%ebx; xchg %cl,%ah
  call rnd; push %ax; and $31,%al; xchg %al,%cl; shr %cl,%ebx; xchg %al,%cl; pop %ax
1: call rnd
  push %ecx; mov %al,%cl; shr %cl,%edx; pop %ecx
  mov %ebx,%ebp; or $1,%ebp
  mov %eax,%ebx
  push %edx
  .byte 0x66,0xf7,0xf5        # div ebp
  add %edx,%esi; xor %eax,%esi
  pop %edx; mov %ebx,%eax; push %edx
  .byte 0x66,0xf7,0xfd        # idiv ebp
  add %edx,%esi; xor %eax,%esi
  mov %ebx,%eax; cdq; .byte 0x66,0xf7,0xfd
  xor %eax,%esi
  pop %edx; mov %ebx,%eax; push %edx
  .byte 0x3e,0xf7,0xf5        # div bp
  mov %ebx,%eax
  .byte 0x3e,0xf7,0xfd
  mov %ebx,%eax; and $0x0fff,%ax; .byte 0x3e,0xf6,0xf1   # div cl
  mov %ebx,%eax; .byte 0x3e,0xf6,0xf9
  mov %bl,%al; .byte 0x3e,0xd4,0x0d
  mov %ebx,%eax; aad
  pop %edx
  mov %ebx,%eax; mul %ebp; add %edx,%esi; mov %ebx,%eax; imul %ebp; xor %edx,%esi
  mov %ebx,%eax; imul %ebp,%eax; add %eax,%esi; imul $-77,%ebx,%edx; add %dx,%si
  imul %cx,%bx; mul %bl; imul %dl
  mov %ebp,%edx; imul %edx,%edx; imul %edx,%edx
  dec %edi
  jnz l
  hlt
rnd: mov %esi,%eax; shl $13,%eax; xor %eax,%esi; mov %esi,%eax; shr $17,%eax; xor %eax,%esi; mov %esi,%eax; shl $5,%eax; xor %eax,%esi; mov %esi,%eax; ret
h0: push %bp; mov %sp,%bp; addw $3,2(%bp); pop %bp; iret
