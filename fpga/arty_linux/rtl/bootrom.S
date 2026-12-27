// bootrom.S - first code of the Linux SoC, at 0x1_0000. Prints a banner on the UART (115200 8N1), checks the address
// lines and the first 1 MB of the memory through the D-cache, then waits for one of: 'j' = jump to 0x8000_0000 (memory
// already loaded), 'm' = check all 256 MB, 'l' = load over the UART:
//   switch to 1.5 Mbaud and send 'R' about every 2 ms until the host answers (it needs time to change its own
//   speed); host sends length (8 bytes, little endian) and the image; the ROM answers with
//   the 32-bit sum of all bytes (8 hex digits, newline) and waits again.
// A simulation that fills the memory itself writes 0x424F4F54 ("BOOT") to 0x8FFF_FFF8: then the ROM jumps at once.
// On the board that word is random after power-up; a chance match only skips the menu.
        .option norvc
        .option norelax
        .globl  _start
_start: li      s0, 0x10000000          // UART
        li      s1, 0x80000000
        li      t0, 0x8ffffff8
        lw      t1, 0(t0)
        li      t2, 0x424f4f54
        beq     t1, t2, go
        li      a0, 26                  // 48 MHz / 16 / 115200
        call    baud
        li      t1, 20000               // an idle line first, so that the receiver finds the first start bit
9:      lw      t0, 20(s0)
        addi    t1, t1, -1
        bnez    t1, 9b
        lla     a1, hello
        call    puts
        call    lines
        li      s6, 0x100000
        call    memory
menu:   lla     a1, help
        call    puts
wait:   call    getc
        li      t0, 'm'
        bne     a0, t0, 1f
        li      s6, 0x10000000
        call    memory
        j       menu
1:
        li      t0, 'j'
        beq     a0, t0, go
        li      t0, 'l'
        bne     a0, t0, wait
        call    drain
        li      a0, 2                   // 1.5 Mbaud
        call    baud
6:      li      a0, 'R'
        call    putc
        li      t1, 20000               // reads of the line status
7:      lw      t0, 20(s0)
        andi    t0, t0, 1
        bnez    t0, 8f
        addi    t1, t1, -1
        bnez    t1, 7b
        j       6b
8:      li      s2, 0                   // length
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
// ---- memory checks. Report: address, expected and read value of the first error ------------------------------
lines:  mv      s7, ra                  // a different word at every power of two from 8 bytes to 128 MB
        lla     a1, t_line
        call    puts
        li      t0, 3
        li      t3, 28
1:      li      t1, 1
        sll     t1, t1, t0
        add     t1, t1, s1
        sd      t1, 0(t1)
        addi    t0, t0, 1
        bne     t0, t3, 1b
        sd      s1, 0(s1)
        ld      s9, 0(s1)
        mv      s8, s1
        mv      s10, s1
        bne     s9, s1, bad
        li      t0, 3
2:      li      t1, 1
        sll     t1, t1, t0
        add     s8, t1, s1
        ld      s9, 0(s8)
        mv      s10, s8
        bne     s9, s8, bad
        addi    t0, t0, 1
        bne     t0, t3, 2b
        j       good
memory: mv      s7, ra                  // s6 bytes: address times a constant, written first, then read
        lla     a1, t_mem
        call    puts
        srli    a0, s6, 20
        call    hex
        lla     a1, t_mb
        call    puts
        li      s11, 0x9E3779B97F4A7C15
        add     t3, s1, s6
        mv      t1, s1
1:      mul     t2, t1, s11
        sd      t2, 0(t1)
        addi    t1, t1, 8
        bne     t1, t3, 1b
        mv      s8, s1
2:      mul     s10, s8, s11
        ld      s9, 0(s8)
        bne     s9, s10, bad
        addi    s8, s8, 8
        bne     s8, t3, 2b
good:   lla     a1, t_ok
        call    puts
        jr      s7
bad:    lla     a1, t_bad
        call    puts
        mv      a0, s8
        call    hex
        lla     a1, t_exp
        call    puts
        mv      a0, s10
        call    hex
        lla     a1, t_got
        call    puts
        mv      a0, s9
        call    hex
        lla     a1, t_nl
        call    puts
        jr      s7
hex:    mv      s3, ra                  // a0 as hexadecimal without leading zeros
        mv      s2, a0
        li      s4, 60
1:      beqz    s4, 2f
        srl     t0, s2, s4
        bnez    t0, 2f
        addi    s4, s4, -4
        j       1b
2:      srl     a0, s2, s4
        andi    a0, a0, 15
        li      t0, 10
        blt     a0, t0, 3f
        addi    a0, a0, 'a' - '0' - 10
3:      addi    a0, a0, '0'
        call    putc
        addi    s4, s4, -4
        bgez    s4, 2b
        jr      s3
hello:  .asciz "\r\n5-SIPP-AF v2 boot ROM\r\n"
help:   .asciz "l = load, m = check 256 MB, j = jump\r\n"
t_line: .asciz "DDR3 address lines: "
t_mem:  .asciz "DDR3 data, 0x"
t_mb:   .asciz " MB: "
t_ok:   .asciz "ok\r\n"
t_bad:  .asciz "FAILED at "
t_exp:  .asciz ", expected "
t_got:  .asciz ", read "
t_nl:   .asciz "\r\n"
        .balign 8
