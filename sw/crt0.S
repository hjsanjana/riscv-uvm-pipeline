# Minimal bare-metal startup: stack, trap vector, .bss clear, call main,
# report the result through `tohost` (1 = pass, (code << 1) | 1 = fail).
    .section .text.init
    .globl _start
_start:
    la    sp, _stack_top
    la    t0, unexpected_trap
    csrw  mtvec, t0
    la    t0, _bss_start
    la    t1, _bss_end
1:  bgeu  t0, t1, 2f
    sw    zero, 0(t0)
    addi  t0, t0, 4
    j     1b
2:  call  main
    beqz  a0, pass
    slli  a0, a0, 1
    ori   a0, a0, 1
    j     report
pass:
    li    a0, 1
report:
    la    t0, tohost
    sw    a0, 0(t0)
3:  j     3b

    .align 2
unexpected_trap:
    li    a0, (1337 << 1) | 1
    j     report

    .section .tohost, "aw", @progbits
    .align 6
    .globl tohost
tohost: .dword 0
