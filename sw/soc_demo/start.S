    .section .text.init
    .globl _start
_start:
    la   sp, _stack_top
    la   t0, __bss_start
    la   t1, __bss_end
1:  bge  t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call main
    la   t0, tohost
    sw   a0, 0(t0)
3:  j    3b
