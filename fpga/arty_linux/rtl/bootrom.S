// bootrom.S - first code of the Linux SoC, at 0x1_0000. Prints a line on the UART (115200 8N1), then waits for
// one of: 'j' = jump to 0x8000_0000 (memory already loaded), 'l' = load over the UART:
//   switch to 1.5 Mbaud and send 'R'; host sends length (8 bytes, little endian) and the image; the ROM answers with
//   the 32-bit sum of all bytes (8 hex digits, newline) and waits again.
// A simulation that fills the memory itself writes 0x424F4F54 ("BOOT") to 0x8FFF_FFF8: then the ROM jumps at once.
// On the board that word is random after power-up; a chance match only skips the menu.
        .option norvc
        .globl  _start
_start: li      s0, 0x10000000          // UART
        li      s1, 0x80000000
        li      t0, 0x8ffffff8
        lw      t1, 0(t0)
        li      t2, 0x424f4f54
        beq     t1, t2, go
        li      a0, 26                  // 48 MHz / 16 / 115200
        call    baud
        la      a1, hello
        call    puts
wait:   call    getc
        li      t0, 'j'
        beq     a0, t0, go
        li      t0, 'l'
        bne     a0, t0, wait
        call    drain
        li      a0, 2                   // 1.5 Mbaud
        call    baud
        li      a0, 'R'
        call    putc
        li      s2, 0                   // length
        li      s3, 0
1:      call    getc
        sll     a0, a0, s3
        or      s2, s2, a0
        addi    s3, s3, 8
        li      t0, 64
        bne     s3, t0, 1b
        mv      s3, s1                  // destination
        add     s2, s1, s2              // end
        li      s4, 0                   // sum
2:      bgeu    s3, s2, 3f
        lw      t0, 20(s0)              // getc, inline: 150,000 bytes per second must fit
        andi    t0, t0, 1
        beqz    t0, 2b
        lbu     a0, 0(s0)
        sb      a0, 0(s3)
        add     s4, s4, a0
        addi    s3, s3, 1
        j       2b
3:      li      s3, 28
4:      srl     a0, s4, s3
        andi    a0, a0, 15
        li      t0, 10
        blt     a0, t0, 5f
        addi    a0, a0, 'a' - '0' - 10
5:      addi    a0, a0, '0'
        call    putc
        addi    s3, s3, -4
        bgez    s3, 4b
        li      a0, '\n'
        call    putc
        call    drain
        li      a0, 26
        call    baud
        j       wait
go:     fence.i
        csrr    a0, mhartid
        li      a1, 0                   // the firmware contains its device tree
        jr      s1

baud:   li      t0, 0x83                // DLAB, 8N1
        sw      t0, 12(s0)
        sw      a0, 0(s0)
        sw      zero, 4(s0)
        li      t0, 0x03
        sw      t0, 12(s0)
        li      t0, 0x07                // FIFOs on and empty
        sw      t0, 8(s0)
        ret
drain:  lw      t0, 20(s0)
        andi    t0, t0, 0x40
        beqz    t0, drain
        ret
putc:   lw      t0, 20(s0)
        andi    t0, t0, 0x20
        beqz    t0, putc
        sw      a0, 0(s0)
        ret
getc:   lw      t0, 20(s0)
        andi    t0, t0, 1
        beqz    t0, getc
        lw      a0, 0(s0)
        andi    a0, a0, 255
        ret
puts:   mv      s5, ra
1:      lbu     a0, 0(a1)
        beqz    a0, 2f
        call    putc
        addi    a1, a1, 1
        j       1b
2:      jr      s5
hello:  .asciz "\r\n5-SIPP-AF v2 boot ROM: l = load, j = jump\r\n"
        .balign 8
