// cm_start.S — bare-metal crt0 for CoreMark on the OR5 RV64 core.
// Copies initialised .data from its IMEM load address up into DRAM (the OR5
// data bus only accepts stores to DRAM), zeroes .bss, sets the stack to the top
// of DRAM, calls main(), then writes main()'s return value to tohost and spins.
    .section .text.init, "ax"
    .globl _start
_start:
    la   sp, _stack_top
    li   gp, 0

    // copy .data : IMEM (LMA) -> DRAM (VMA)
    la   t0, _data_lma
    la   t1, _data_start
    la   t2, _data_end
1:  bgeu t1, t2, 2f
    ld   t3, 0(t0)
    sd   t3, 0(t1)
    addi t0, t0, 8
    addi t1, t1, 8
    j    1b

    // zero .bss
2:  la   t1, _bss_start
    la   t2, _bss_end
3:  bgeu t1, t2, 4f
    sd   x0, 0(t1)
    addi t1, t1, 8
    j    3b

4:  call main
    li   t0, 0x20000000        // tohost
    sw   a0, 0(t0)
5:  j    5b
