    .section .text.init
    .global _start
_start:
    /* initialize stack pointer to top of 64KB DRAM (0x80010000) */
    li sp, 0x80010000

    /* clear BSS */
    la a0, _bss_start
    la a1, _bss_end
    bgeu a0, a1, 2f
1:
    sd zero, 0(a0)
    addi a0, a0, 8
    bltu a0, a1, 1b
2:

    /* jump to main */
    call main

    /* write 1 to tohost (0x20000000) on success */
    li t0, 0
    beq a0, t0, 3f
    li t1, 2
    j 4f
3:
    li t1, 1
4:
    li t0, 0x20000000
    sd t1, 0(t0)
5:
    j 5b
