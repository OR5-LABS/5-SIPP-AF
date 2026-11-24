# =============================================================================
# boot.S — Five-SIPP-AF C-runtime supervisor: M-mode firmware + crt0 + SBI handler.
#
# This is the machine-level bring-up that a real RISC-V system runs BEFORE the
# C kernel: it mirrors OpenSBI's job (M-mode firmware) plus the crt0 a freestanding
# C program needs (stack pointer, .bss zeroing).  It hands control to the C kernel
# kmain() running in S-mode, exactly the OpenSBI -> S-mode-kernel model that Linux
# and xv6 use.
#
# Reset PC = 0x0 (Five-SIPP-AF RESET_ADDR).  All code is fetched from IRAM (<64KB),
# page tables + stack + .bss live in DRAM at 0x80000000.
#
# Memory map (from five_sipp_af_soc.sv):
#   UART_TX        0x10000000   (write byte; read bit0 = tx_busy)
#   CLINT_MTIMECMP 0x02004000
#   CLINT_MTIME    0x0200BFF8
#   TOHOST         0x20000000   (write 1 = sim PASS/poweroff)
# =============================================================================

    .section .text.init, "ax"
    .globl _start
    .globl _mtvec

# ---- CSR numbers ----
    .equ MSTATUS,  0x300
    .equ MEDELEG,  0x302
    .equ MIDELEG,  0x303
    .equ MIE,      0x304
    .equ MTVEC,    0x305
    .equ MEPC,     0x341
    .equ PMPCFG0,  0x3A0
    .equ PMPADDR0, 0x3B0

# ---- SBI function ids (a7) ----
    .equ SBI_PUTCHAR,   1
    .equ SBI_SET_TIMER, 2
    .equ SBI_SHUTDOWN,  8

# ---- MMIO ----
    .equ UART_TX,        0x10000000
    .equ CLINT_MTIMECMP, 0x02004000
    .equ TOHOST,         0x20000000

# =============================================================================
# Stage 0 — M-mode firmware (OpenSBI analog)
# =============================================================================
_start:
    # PMP: one TOR entry covering all of memory, R|W|X, so S/U can touch
    # DRAM (page tables, stack) and MMIO.
    li    t0, 0x40000000000       # top-of-range (>= all our addresses)
    csrw  PMPADDR0, t0
    li    t0, 0x0F                 # A=TOR(01)<<3 | X|W|R
    csrw  PMPCFG0, t0

    # Delegate the S-timer interrupt (bit 5) to S-mode; keep ecall-from-S in M
    # so our SBI handler services it.
    li    t0, 0x20
    csrw  MIDELEG, t0
    # Delegate synchronous exceptions we want the S-mode C kernel to handle:
    #   bit 13 = load page fault, bit 15 = store/AMO page fault,
    #   bit 12 = instruction page fault.  ecall-from-S (bit 9) stays in M so the
    #   SBI firmware services it (that is the SBI ABI).
    li    t0, (1 << 13) | (1 << 15) | (1 << 12)
    csrw  MEDELEG, t0

    # Install the M-mode trap vector (SBI dispatch + M-timer, if any).
    la    t0, _mtvec
    csrw  MTVEC, t0

    # mstatus.MPP = 01 (S-mode) so mret drops us into S-mode.
    li    t0, (0b11 << 11)
    csrc  MSTATUS, t0             # clear MPP
    li    t0, (0b01 << 11)
    csrs  MSTATUS, t0             # MPP = S

    # Set up the S-mode stack pointer BEFORE the C kernel runs (crt0 step).
    # The stack lives in DRAM scratch, reached by an ABSOLUTE load (li), because
    # DRAM is 2 GB from the code and out of PC-relative range.  It sits just
    # below the page-table region the C kernel uses (0x80004000+).
    li    sp, 0x80004000

    # Zero the .bss (crt0): real C needs a zeroed .bss.
    la    t0, _bss_start
    la    t1, _bss_end
1:  bgeu  t0, t1, 2f
    sd    zero, 0(t0)
    addi  t0, t0, 8
    j     1b
2:

    # mepc = kmain (S-mode C entry), then mret.  satp == 0 here (MMU off);
    # the C kernel turns paging on itself, like head.S -> setup_vm.
    la    t0, kmain
    csrw  MEPC, t0
    mret

# =============================================================================
# M-mode trap vector — SBI dispatch (ecall-from-S) dispatched on a7.
# Also catches any M-mode exception; unknown -> shutdown so sims never hang.
# =============================================================================
    .align 4
_mtvec:
    # a7 = fid, a0 = arg0.  (We only ever get here via ecall-from-S = mcause 9.)
    li    t0, SBI_PUTCHAR
    beq   a7, t0, .Lputchar
    li    t0, SBI_SET_TIMER
    beq   a7, t0, .Lsettimer
    li    t0, SBI_SHUTDOWN
    beq   a7, t0, .Lshutdown
    # Unknown ecall: return -1.
    li    a0, -1
    j     .Lret

.Lputchar:
    li    t0, UART_TX
1:  lb    t1, 0(t0)               # status: bit0 = tx_busy
    andi  t1, t1, 1
    bnez  t1, 1b                   # wait until not busy
    sb    a0, 0(t0)               # emit byte
    li    a0, 0
    j     .Lret

.Lsettimer:
    li    t0, CLINT_MTIMECMP
    sd    a0, 0(t0)               # program mtimecmp
    li    a0, 0
    j     .Lret

.Lshutdown:
    li    t0, TOHOST
    li    t1, 1
    sd    t1, 0(t0)               # tohost = 1 -> sim PASS / poweroff
9:  j     9b

.Lret:
    csrr  t0, MEPC
    addi  t0, t0, 4               # skip the ecall
    csrw  MEPC, t0
    mret
