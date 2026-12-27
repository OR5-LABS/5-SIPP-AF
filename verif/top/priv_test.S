// priv_test.S - directed test of privilege controls and of the legal values of machine and supervisor CSRs.
// Expected values come from the RISC-V privileged specification, for a core with M/S/U, Sv39, F/D and no H, V.
// Result in tohost: 1 = pass, otherwise (test number << 1) | 1. The same program passes on Spike .
        .option norvc
        .equ    TSR, 1<<22
        .equ    TW,  1<<21
        .equ    TVM, 1<<20
        .equ    MXR, 1<<19
        .equ    SUM, 1<<18
        .equ    MPRV, 1<<17
        .equ    VA,  0x40000000                 // 2 MB pages, all onto the first 2 MB of memory:
        .equ    P_U_RW, 0*0x200000              //   user, read and write
        .equ    P_S_X,  1*0x200000              //   supervisor, execute only
        .equ    P_S_R,  2*0x200000              //   supervisor, read only
        .equ    P_U_X,  3*0x200000              //   user, execute only
        .equ    P_U_RWX, 4*0x200000

        // runs \label in mode \mode (0 U, 1 S) with the mstatus bits \bits; the first trap returns here, cause in s10
        .macro  PROBE mode, bits, label, cause
        addi    gp, gp, 1
        li      t0, 0x7E1800
        csrc    mstatus, t0
        li      t0, (\mode << 11) | (\bits)
        csrs    mstatus, t0
        la      t0, \label
        csrw    mepc, t0
        la      s8, 7f
        mret
7:      li      t0, \cause
        bne     s10, t0, fail
        .endm
        // writes \val to a CSR and expects \exp when reading it back
        .macro  WARL csr, val, exp
        addi    gp, gp, 1
        li      t0, \val
        csrw    \csr, t0
        csrr    t1, \csr
        li      t2, \exp
        bne     t1, t2, fail
        .endm
        // mip without the interrupt lines of M-mode, which the platform drives
        .macro  WMIP val, exp
        addi    gp, gp, 1
        li      t0, \val
        csrw    mip, t0
        csrr    t1, mip
        li      t2, 0x888
        not     t2, t2
        and     t1, t1, t2
        li      t2, \exp
        bne     t1, t2, fail
        .endm
        .macro  EXPECT csr, exp
        addi    gp, gp, 1
        csrr    t1, \csr
        li      t2, \exp
        bne     t1, t2, fail
        .endm

        .section .text.init
        .globl  _start
_start: li      gp, 0
        la      t0, trap
        csrw    mtvec, t0
        li      t0, -1
        csrw    pmpaddr0, t0
        li      t0, 0x1f
        csrw    pmpcfg0, t0
        csrw    mie, zero
        // ---- legal values ------------------------------------------------------------------------------ 1..
        WARL    mstatus, -1, 0x8000000A007E79AA
        WARL    mstatus, 0, 0x0000000A00000000
        WARL    sstatus, -1, 0x80000002000C6122
        EXPECT  mstatus, 0x8000000A000C6122
        WARL    sstatus, 0, 0x0000000200000000
        addi    gp, gp, 1                       // 6: MPP never holds the reserved mode 2
        li      t0, 0x800
        csrw    mstatus, t0
        li      t0, 0x1000
        csrw    mstatus, t0
        csrr    t1, mstatus
        srli    t1, t1, 11
        andi    t1, t1, 3
        li      t2, 2
        beq     t1, t2, fail
        addi    gp, gp, 1                       // 7: causes 0 (with C), 10, 11 and 14 are never delegated; the
        li      t0, -1                          //    calls from U-mode and the page faults can be
        csrw    medeleg, t0
        csrr    t1, medeleg
        li      t2, 0xFC01
        and     t1, t1, t2
        li      t2, 0xB000
        bne     t1, t2, fail
        csrw    medeleg, zero
        WARL    mideleg, -1, 0x222
        WARL    mie, -1, 0xAAA
        EXPECT  sie, 0x222
        WARL    mie, 0, 0
        WMIP    -1, 0x222
        EXPECT  sip, 0x222
        WARL    sip, 0, 0x220                   // 14: S-mode clears SSIP only
        WMIP    0, 0
        WARL    sip, -1, 0x002
        csrw    mip, zero
        csrw    mideleg, zero
        WARL    sie, -1, 0                      // 17: nothing delegated, nothing visible
        EXPECT  mie, 0
        WARL    sip, -1, 0
        // ---- WFI ----------------------------------------------------------------------------------------- 20..
        PROBE   0, 0, u_wfi, 2                  // 20: illegal in U-mode, as S-mode exists
        PROBE   0, TW, u_wfi, 2
        PROBE   1, TW, u_wfi, 2
        // ---- TVM, TSR ------------------------------------------------------------------------------------ 23..
        PROBE   1, 0, s_rsatp, 9
        PROBE   1, TVM, s_rsatp, 2
        PROBE   1, TVM, s_wsatp, 2
        PROBE   1, 0, s_sfence, 9
        PROBE   1, TVM, s_sfence, 2
        PROBE   0, 0, s_sfence, 2
        PROBE   0, 0, s_rsatp, 2
        PROBE   1, TSR, s_sret, 2
        PROBE   0, 0, s_sret, 2
        // ---- satp and page permissions ------------------------------------------------------------------- 32..
        la      t0, l2
        la      t1, l1
        srli    t2, t1, 2
        ori     t2, t2, 1
        sd      t2, 8(t0)                       // 1 GB at 0x4000_0000: level-1 table
        li      t2, (0x80000000 >> 2) | 0xCF
        sd      t2, 16(t0)                      // 1 GB at 0x8000_0000: supervisor, all rights
        li      t2, (0x80000000 >> 2) | 0xD7
        sd      t2, 0(t1)
        li      t2, (0x80000000 >> 2) | 0xC9
        sd      t2, 8(t1)
        li      t2, (0x80000000 >> 2) | 0xC3
        sd      t2, 16(t1)
        li      t2, (0x80000000 >> 2) | 0xD9
        sd      t2, 24(t1)
        li      t2, (0x80000000 >> 2) | 0xDF
        sd      t2, 32(t1)
        srli    t0, t0, 12
        li      t1, 8 << 60
        or      t0, t0, t1
        csrw    satp, t0
        sfence.vma
        addi    gp, gp, 1                       // 32: an unsupported mode leaves satp unchanged
        li      t1, 3 << 60
        csrw    satp, t1
        csrr    t1, satp
        bne     t0, t1, fail
        la      a0, data
        li      a1, 0x80000000
        sub     a0, a0, a1
        li      a1, VA
        add     a0, a0, a1                      // data through the pages at VA
        .macro  AT page
        li      a2, \page
        add     a2, a2, a0
        .endm
        AT      P_U_RW                          // SUM
        PROBE   1, 0, m_load, 13
        PROBE   1, 0, m_store, 15
        PROBE   1, SUM, m_load, 9
        PROBE   1, SUM, m_store, 9
        PROBE   1, MXR, m_load, 13
        AT      P_S_X                           // MXR
        PROBE   1, 0, m_load, 13
        PROBE   1, MXR, m_load, 9
        PROBE   1, MXR, m_store, 15
        AT      P_U_X                           // both
        PROBE   1, MXR, m_load, 13
        PROBE   1, SUM, m_load, 13
        PROBE   1, MXR|SUM, m_load, 9
        AT      P_S_R
        PROBE   1, 0, m_load, 9
        PROBE   1, 0, m_store, 15
        AT      P_U_RWX                         // S-mode never executes user pages
        PROBE   1, SUM, m_jump, 12
        // U-mode: run from the user page
        .macro  UPROBE bits, label, cause
        addi    gp, gp, 1
        li      t0, 0x7E1800
        csrc    mstatus, t0
        li      t0, \bits
        csrs    mstatus, t0
        la      t0, \label
        li      t1, 0x80000000 - VA - P_U_RWX
        sub     t0, t0, t1
        csrw    mepc, t0
        la      s8, 7f
        mret
7:      li      t0, \cause
        bne     s10, t0, fail
        .endm
        AT      P_U_RW
        UPROBE  0, m_load, 8
        UPROBE  0, m_store, 8
        AT      P_S_R
        UPROBE  0, m_load, 13
        UPROBE  SUM, m_load, 13
        AT      P_U_X
        UPROBE  0, m_load, 13
        UPROBE  MXR, m_load, 8
        // MPRV: M-mode loads with the rights of MPP
        .macro  MLOAD bits, cause
        addi    gp, gp, 1
        li      s10, 0
        li      t0, 0x7E1800
        csrc    mstatus, t0
        la      s8, 7f
        li      t0, MPRV | (\bits)
        csrs    mstatus, t0
        ld      t1, 0(a2)
7:      li      t0, MPRV
        csrc    mstatus, t0
        li      t0, \cause
        bne     s10, t0, fail
        .endm
        AT      P_U_RW
        MLOAD   0, 0                            // MPP = U: allowed
        MLOAD   0x800, 13                       // MPP = S: user page
        MLOAD   0x800|SUM, 0
        addi    gp, gp, 1                       // MRET to a lower mode clears MPRV
        li      t0, MPRV
        csrs    mstatus, t0
        PROBE   1, MPRV, m_none, 9
        csrr    t1, mstatus
        li      t0, MPRV
        and     t1, t1, t0
        bnez    t1, fail
        csrw    satp, zero
        sfence.vma
        WARL    scause, 31, 31                  // codes 0 to 31 must be held
        WARL    scause, 0x800000000000001F, 0x800000000000001F
        WARL    mcause, 0x800000000000000B, 0x800000000000000B
        WARL    mcause, 31, 31
        // registers that must hold every value, or every even address
        WARL    stval, -1, -1
        WARL    mtval, -1, -1
        WARL    sscratch, 0x5A5A5A5A5A5A5A5A, 0x5A5A5A5A5A5A5A5A
        WARL    mscratch, 0xA5A5A5A5A5A5A5A5, 0xA5A5A5A5A5A5A5A5
        WARL    sepc, -1, -2
        WARL    mepc, -1, -2
        WARL    stvec, 0xFFFFFFFFFFFFFFFD, 0xFFFFFFFFFFFFFFFD
        WARL    menvcfg, 1, 1                   // FIOM exists with Sv39
        WARL    senvcfg, 1, 1
        WARL    mcounteren, 7, 7
        WARL    scounteren, 7, 7
        WARL    mepc, 0x80000003, 0x80000002
        WARL    mtvec, 0x80001001, 0x80001001
        li      gp, 0                           // pass
        li      t0, 1
        j       out
fail:   slli    t0, gp, 1
        ori     t0, t0, 1
out:    csrw    satp, zero
        la      t1, tohost
        sd      t0, 0(t1)
1:      j       1b

        .balign 4
trap:   csrr    s10, mcause
        csrr    s11, mepc
        csrr    s9, mtval
        csrw    mepc, s8
        li      t6, 0x1800
        csrs    mstatus, t6
        mret
u_wfi:  wfi
m_none: ecall
s_rsatp: csrr   t1, satp
        ecall
s_wsatp: csrw   satp, zero
        ecall
s_sfence: sfence.vma
        ecall
s_sret: sret
        ecall
m_load: ld      t1, 0(a2)
        ecall
m_store: sd     t1, 0(a2)
        ecall
m_jump: jr      a2
        ecall
        .section .tohost, "aw", @progbits
        .balign 64
        .globl  tohost
tohost: .dword  0
        .globl  fromhost
        .balign 64
fromhost: .dword 0
        .section .data
        .balign 4096
data:   .dword  0x0000007300000073              // two ECALLs, so that it can also be executed
        .balign 4096
l2:     .fill   512, 8, 0
l1:     .fill   512, 8, 0
