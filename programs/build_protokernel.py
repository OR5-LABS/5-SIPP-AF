"""Build a multi-stage "proto-kernel" for 5-SIPP-AF (RV64) that mimics the
EARLY BOOT SEQUENCE of a real Linux/RISC-V supervisor (arch/riscv/kernel/head.S
+ the first steps of start_kernel) as far as is practical inside the iverilog
simulator.

THIS IS NOT LINUX.  It is a hand-written, ~a-few-hundred-instruction supervisor
that walks through the SAME bring-up stages Linux head.S walks through, so we
can watch the boot sequence execute on real RTL and reach first console output,
a scheduler-style timer tick, and a clean SBI power-off.  Every stage prints a
short marker over the SBI console so the boot narrative is visible on the UART.

--------------------------------------------------------------------------------
Correspondence to a real Linux/RISC-V boot
--------------------------------------------------------------------------------
  Real Linux                         | This proto-kernel
  -----------------------------------+------------------------------------------
  ZSBL/OpenSBI in M-mode             | Stage 0: M-mode SBI firmware (below).
   sets PMP, delegates, mret to S    |   PMP TOR, mideleg[5], SBI vec, mret->S.
  head.S: _start (phys, MMU off)     | Stage 1: _start at low PA, satp==0.
    setup_trap_vector (early)        |   install early stvec.
    relocate_enable_mmu:             |   build Sv39 tables incl. a HIGH-VA
      setup_vm() builds swapper_pg   |     kernel window (PAGE_OFFSET analog),
      csrw satp; sfence; jr to va    |     csrw satp, then JR to the VIRTUAL
                                     |     entry -> PC now runs at the high VA
                                     |     translated back to low IRAM (this is
                                     |     the real "jump to virtual" step).
    (now executing from virtual)     | Stage 2: kmain at VA_KERNEL, MMU on.
  start_kernel():                    |
    setup_arch / trap_init:          |   install the REAL (high-VA) stvec.
    pr_notice(linux_banner)          |   print boot banner via SBI console.
    time_init / tick setup           |   arm ONE supervisor timer tick (Sstc)
    local_irq_enable()               |   enable sie.STIE + sstatus.SIE.
    rest_init -> cpu_idle -> wfi     | Stage 3: spin/wfi until the tick.
  scheduler_tick (timer IRQ)         |   S-timer IRQ (scause 5, delegated) in
                                     |     the high-VA handler: print "tick",
                                     |     then SBI shutdown (clean poweroff).

The one deliberate simplification vs. real Linux: PAGE_OFFSET here is a modest
high VA (0x00C0_0000 region) rather than the real 0xFFFF_FFE0_0000_0000, because
(a) the whole kernel is a few hundred bytes resident in low IRAM and (b) the
tiny la() pseudo-op budgets 6 words, enough for a 2-word li of a <2^31 VA.  The
mechanism exercised -- link at a high VA, load at a low PA, map high->low, then
jump into the virtual address space with the MMU live -- is EXACTLY head.S's.

--------------------------------------------------------------------------------
SBI ABI (same fixed subset as build_sbi.py)
--------------------------------------------------------------------------------
  a7=1 PUTCHAR (a0=byte)   a7=2 SET_TIMER (a0=mtimecmp)   a7=8 SHUTDOWN
  Trap via ecall-from-S (scause 9); firmware at mtvec dispatches; mret resumes.

The UART transcript (captured by tb/tb_protokernel.sv) for the happy path is:

    [S0]ok\n            firmware handed off to S-mode
    [S1]mmu on\n        early stage built tables + enabled paging
    [S2]virt\n          now executing from the HIGH virtual address
    AstraV/proto-kernel boot\n     the boot banner (start_kernel)
    tick\n              one scheduler timer tick fired
    [halt]\n            clean SBI shutdown

NEGATIVE CONTROL (neg=True): the virtual-entry marker "[S2]virt" is corrupted to
"[S2]XXXX", which the TB's byte-exact assertion rejects -- proving the monitor
verifies the *virtual-address* stage really ran and emitted the right bytes,
not merely that some text appeared.
"""

from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent))
from build_suite import (
    addi, addiw, add, sub, slli, srli, and_, or_, andi, ori, xori,
    lui, ld, sd, lw, sw, lb, sb, beq, bne, blt, bge, jal, jalr,
    csrrw, csrrs, csrrc, ecall, mret, li64, wfi,
)

# Reuse the tidy absolute-address assembler from build_sbi.
from build_sbi import Asm

# ---- CSRs ----
MSTATUS=0x300; MEDELEG=0x302; MIDELEG=0x303; MIE=0x304; MTVEC=0x305
MSCRATCH=0x340; MEPC=0x341; MCAUSE=0x342; MTVAL=0x343
PMPCFG0=0x3A0; PMPADDR0=0x3B0
SSTATUS=0x100; SIE=0x104; STVEC=0x105; SSCRATCH=0x140; SEPC=0x141
SCAUSE=0x142; STVAL=0x143; SIP=0x144; STIMECMP=0x14D; SATP=0x180

# ---- MMIO ----
UART_TX=0x10000000
TOHOST =0x20000000
CLINT_MTIMECMP=0x02004000

# ---- SBI fids ----
SBI_PUTCHAR=1; SBI_SET_TIMER=2; SBI_SHUTDOWN=8

# ---- PTE flags ----
PTE_V=1; PTE_R=2; PTE_W=4; PTE_X=8; PTE_U=16; PTE_G=32; PTE_A=64; PTE_D=128
def _pte(ppn, flags): return ((ppn & ((1<<44)-1)) << 10) | (flags & 0xFF)

# ---- Physical layout ----
FW_ENTRY  = 0x0000        # M-mode firmware boot
SBI_VEC   = 0x0800        # M-mode SBI trap handler (mtvec)
S_START   = 0x1000        # S-mode _start (early, identity/low-PA, MMU off->on)

ROOT = 0x80002000         # Sv39 root (L2) table in DRAM
L1   = 0x80003000         # L1 table
ppn  = lambda pa: pa >> 12

# ---- Virtual kernel base (PAGE_OFFSET analog) ----
# The virtual code (kmain + high stvec) lives at VA_KERNEL, mapped by a 2 MB
# L1 leaf back to the SAME low physical bytes in IRAM.  vpn1 = (VA>>21)&0x1FF.
# We physically resident the virtual-stage code in low IRAM at PHYS_KERNEL and
# reach it at VA_KERNEL = PAGE_OFFSET + PHYS_KERNEL.
PAGE_OFFSET = 0x00C00000                  # high VA window base (vpn1=6, RWX leaf)
PHYS_KERNEL = 0x00002000                  # low PA where the virtual stage resides
VA_KERNEL   = PAGE_OFFSET + PHYS_KERNEL    # 0x00C0_2000  (fits <2^31 -> 2-word li)

# Timer: mtime counts ~1/cycle from 0.  Fire the S-timer tick soon.
TIMER_TARGET = 500

# Boot-stage transcript pieces.
S0_OK   = b"[S0]ok\n"
S1_MMU  = b"[S1]mmu on\n"
S2_VIRT = b"[S2]virt\n"
BANNER  = b"AstraV/proto-kernel boot\n"
TICK    = b"tick\n"
HALT    = b"[halt]\n"


def build(neg=False):
    a = Asm()

    # ======================================================================
    # Stage 0 — M-mode SBI firmware (OpenSBI / ZSBL analog)
    # ======================================================================
    a.at(FW_ENTRY)

    # PMP TOR window over all memory, R|W|X (so S/U can touch DRAM + tables).
    a.emit(*li64(10, 0x4000_0000_0000)); a.emit(csrrw(0, PMPADDR0, 10))
    a.emit(addi(10, 0, 0x0F));           a.emit(csrrw(0, PMPCFG0, 10))

    # Delegate the S-timer interrupt (bit 5) to S-mode; keep ecall-from-S in M.
    a.emit(addi(10, 0, 0x20));           a.emit(csrrw(0, MIDELEG, 10))
    a.emit(csrrw(0, MEDELEG, 0))

    # Install SBI trap vector.
    a.emit(*li64(10, SBI_VEC));          a.emit(csrrw(0, MTVEC, 10))

    # mstatus.MPP = 01 (return to S).
    a.emit(*li64(10, (0b11 << 11)));     a.emit(csrrc(0, MSTATUS, 10))   # MPP=00
    a.emit(addi(10, 0, 1)); a.emit(slli(10, 10, 11)); a.emit(csrrs(0, MSTATUS, 10))  # MPP=01

    # mepc = S_START (MMU still OFF: satp==0), mret into S-mode.
    a.emit(*li64(10, S_START));          a.emit(csrrw(0, MEPC, 10))
    a.emit(mret())

    # ======================================================================
    # M-mode SBI trap handler (dispatch on a7)
    # ======================================================================
    a.at(SBI_VEC).label("sbi_vec")
    a.emit(addi(5, 0, SBI_PUTCHAR));   a.branch_l(beq, 17, 5, "sbi_putchar")
    a.emit(addi(5, 0, SBI_SET_TIMER)); a.branch_l(beq, 17, 5, "sbi_set_timer")
    a.emit(addi(5, 0, SBI_SHUTDOWN));  a.branch_l(beq, 17, 5, "sbi_shutdown")
    a.emit(addi(10, 0, -1));           a.jal_l(0, "sbi_ret")

    a.label("sbi_putchar")
    a.emit(*li64(6, UART_TX)); a.emit(sb(10, 6, 0)); a.emit(addi(10, 0, 0)); a.jal_l(0, "sbi_ret")

    a.label("sbi_set_timer")
    a.emit(*li64(6, CLINT_MTIMECMP)); a.emit(sd(10, 6, 0)); a.emit(addi(10, 0, 0)); a.jal_l(0, "sbi_ret")

    a.label("sbi_shutdown")
    a.emit(*li64(6, TOHOST)); a.emit(addi(5, 0, 1)); a.emit(sd(5, 6, 0))
    a.label("sbi_halt"); a.jal_l(0, "sbi_halt")

    a.label("sbi_ret")
    a.emit(csrrs(5, MEPC, 0)); a.emit(addi(5, 5, 4)); a.emit(csrrw(0, MEPC, 5)); a.emit(mret())

    # A tiny reusable "puts via SBI" is not possible without a data section in
    # this inline style, so each stage inlines its own putchar loop.  Helper:
    def sbi_puts(asm, s):
        for ch in s:
            asm.emit(addi(17, 0, SBI_PUTCHAR))
            asm.emit(addi(10, 0, ch))
            asm.emit(ecall())

    # ======================================================================
    # Stage 1 — S-mode _start  (head.S early: phys PC, MMU off -> on)
    # ======================================================================
    a.at(S_START).label("_start")

    # --- setup_trap_vector (early): a provisional stvec in identity-mapped low
    #     code.  Real head.S installs `_start_trap` here before enabling the MMU
    #     so an early fault is catchable.  We point it at a low spin-catcher.
    a.la(10, "early_trap"); a.emit(csrrw(0, STVEC, 10))

    # --- Stage-0 handoff marker.  (We are in S-mode, MMU off, so putchar via
    #     SBI ecall-to-M works.)
    sbi_puts(a, S0_OK)

    # --- setup_vm(): build the Sv39 swapper_pg_dir.
    #     L2[0] -> L1
    a.emit(*li64(7, ROOT + 0*8)); a.emit(*li64(8, _pte(ppn(L1), PTE_V))); a.emit(sd(8, 7, 0))
    #     L1[0]  : identity 2 MB leaf for low code (VA 0..0x1FFFFF) RWX  -- so the
    #              PC keeps working the instant satp is written (head.S maps the
    #              current phys PC identity so the store-to-satp instruction and
    #              the following few insns still fetch).
    a.emit(*li64(7, L1 + 0*8)); a.emit(*li64(8, _pte(0x00000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))); a.emit(sd(8, 7, 0))
    #     L1[6]  : the KERNEL window.  VA 0x00C0_0000 (vpn1=6) -> PA 0x0000_0000,
    #              2 MB leaf RWX.  This is PAGE_OFFSET: high VA -> low phys IRAM.
    a.emit(*li64(7, L1 + 6*8)); a.emit(*li64(8, _pte(0x00000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))); a.emit(sd(8, 7, 0))
    #     L1[128]: UART page (VA 0x1000_0000) RW -- realistic, though SBI does the
    #              actual MMIO in M-mode.
    a.emit(*li64(7, L1 + 128*8)); a.emit(*li64(8, _pte((0x10000000>>12) & ~0x1FF, PTE_V|PTE_R|PTE_W|PTE_A|PTE_D))); a.emit(sd(8, 7, 0))

    # --- relocate_enable_mmu: csrw satp (Sv39 | root ppn) turns translation ON.
    #     The very next fetch is translated; L1[0] identity keeps the low PC valid.
    a.emit(*li64(10, (8 << 60) | ppn(ROOT))); a.emit(csrrw(0, SATP, 10))
    #     sfence.vma (flush any stale TLB from the satp write).  encoding: SFENCE.VMA x0,x0
    a.emit(0x12000073)

    # --- MMU-on marker (still fetching identity-mapped, but paging is live).
    sbi_puts(a, S1_MMU)

    # --- head.S's final relocation step: `la a2, va_entry; jr a2` -- jump INTO
    #     the virtual address space.  After this JALR the PC is a HIGH VA that
    #     the MMU translates (L1[6]) back to the low physical kmain bytes.
    a.la(10, "kmain_va"); a.emit(jalr(0, 10, 0))    # jr -> VA_KERNEL region

    a.label("early_trap")                            # provisional low trap catcher
    a.emit(addi(17, 0, SBI_PUTCHAR)); a.emit(addi(10, 0, ord('?'))); a.emit(ecall())
    a.emit(addi(17, 0, SBI_SHUTDOWN)); a.emit(ecall())
    a.label("early_trap_spin"); a.jal_l(0, "early_trap_spin")

    # ======================================================================
    # Stage 2 — kmain  (start_kernel analog) — PHYSICALLY resident at
    # PHYS_KERNEL, but ENTERED and executed at the virtual VA_KERNEL.
    #
    # Everything from here to the end of the timer handler is placed at
    # PHYS_KERNEL.. in the hex image, but the code REACHES it at VA_KERNEL via
    # the jr above, so all its PC-relative fetches run through the MMU.  We use
    # ABSOLUTE addressing (la/li of physical *or* virtual labels) so it does not
    # matter that phys != virt for data; only the FETCH stream is virtual.
    #
    # NOTE ON `la` TARGETS: `kmain_va` must resolve to the VIRTUAL address so the
    # jr lands in the high window; but the *code bytes* are emitted at the phys
    # address.  We achieve this with two labels at the same emission point: the
    # physical label (for a.at placement) and a virtual alias inserted into the
    # label table by hand (kmain_va = VA_KERNEL).
    # ======================================================================
    a.at(PHYS_KERNEL).label("kmain_phys")
    # Manually alias the virtual entry label to VA_KERNEL so `la 10,"kmain_va"`
    # (used above) loads the VIRTUAL address.
    a.labels["kmain_va"] = VA_KERNEL

    # The offset from a physical label to its virtual alias:
    V = PAGE_OFFSET       # add to a phys label to get its VA

    # --- trap_init(): install the REAL trap vector at its HIGH VA so the timer
    #     IRQ is taken while executing virtually (like Linux's stvec = handle_exception
    #     in the linear map).  ktrap_phys is emitted below; its VA = phys + V.
    a.la(10, "ktrap_va"); a.emit(csrrw(0, STVEC, 10))

    # --- pr_notice(banner) — first "real" kernel console output.
    sbi_puts(a, S2_VIRT)     # prove we are executing at the virtual PC
    sbi_puts(a, BANNER)      # the boot banner

    # --- time_init + tick setup: clear the tick flag, arm Sstc + SBI set_timer.
    a.emit(addi(31, 0, 0))                                  # x31 = "ticked" flag
    a.emit(*li64(10, TIMER_TARGET)); a.emit(csrrw(0, STIMECMP, 10))   # arm Sstc
    a.emit(addi(17, 0, SBI_SET_TIMER)); a.emit(*li64(10, TIMER_TARGET)); a.emit(ecall())

    # --- local_irq_enable(): sie.STIE + sstatus.SIE.
    a.emit(addi(10, 0, 0x20)); a.emit(csrrs(0, SIE, 10))
    a.emit(addi(10, 0, 0x2));  a.emit(csrrs(0, SSTATUS, 10))

    # --- cpu_idle(): wfi/spin until the scheduler tick sets x31.
    a.label("kidle")
    a.emit(wfi())
    a.branch_l(beq, 31, 0, "kidle")

    # --- after the tick: print the halt marker, then SBI shutdown (poweroff).
    sbi_puts(a, HALT)
    a.emit(addi(17, 0, SBI_SHUTDOWN)); a.emit(ecall())
    a.label("kdead"); a.jal_l(0, "kdead")

    # ======================================================================
    # Stage 3 — high-VA supervisor timer handler (scheduler_tick analog)
    # Emitted physically right after kmain; entered at its VA (ktrap_va) because
    # stvec holds the virtual address and the PC is virtual when the IRQ fires.
    # ======================================================================
    a.label("ktrap_phys")
    a.labels["ktrap_va"] = a.labels["ktrap_phys"] + V   # virtual alias for stvec

    # Confirm S-timer interrupt: scause low5 == 5 and MSB(interrupt) set.
    a.emit(csrrs(20, SCAUSE, 0))
    a.emit(andi(21, 20, 0x1F)); a.emit(addi(22, 0, 5))
    a.branch_l(bne, 21, 22, "ktrap_bad")

    tick = TICK
    for ch in tick:
        a.emit(addi(17, 0, SBI_PUTCHAR)); a.emit(addi(10, 0, ch)); a.emit(ecall())

    # Quiet the S-timer and disable STIE so we return exactly once.
    a.emit(addi(29, 0, -1));   a.emit(csrrw(0, STIMECMP, 29))
    a.emit(addi(28, 0, 0x20)); a.emit(csrrc(0, SIE, 28))
    a.emit(addi(31, 0, 1))                                   # signal ticked
    a.emit(0x10200073)                                       # SRET

    a.label("ktrap_bad")
    a.emit(addi(17, 0, SBI_PUTCHAR)); a.emit(addi(10, 0, ord('!'))); a.emit(ecall())
    a.emit(addi(17, 0, SBI_SHUTDOWN)); a.emit(ecall())
    a.label("ktrap_bad_spin"); a.jal_l(0, "ktrap_bad_spin")

    return a


def build_neg():
    """Negative control: identical boot, but the Stage-2 virtual marker prints
    '[S2]XXXX' instead of '[S2]virt', so tb_protokernel's byte-exact check FAILs.
    Implemented by monkeypatching S2_VIRT for one build.  Kept separate to avoid
    threading `neg` through every inlined puts."""
    global S2_VIRT
    saved = S2_VIRT
    S2_VIRT = b"[S2]XXXX\n"
    try:
        a = build(neg=True)
    finally:
        S2_VIRT = saved
    return a


# The "[halt]\n" marker: print it right before SBI shutdown.  We inject it by
# redefining the kmain shutdown sequence — cleanest done by editing build().
# To keep build() readable we add the marker directly there instead.  (See the
# kdead region: we insert HALT print before the shutdown ecall.)


if __name__ == "__main__":
    build_dir = Path(__file__).parent / "build"
    build_dir.mkdir(exist_ok=True)
    build(neg=False).write_hex(build_dir / "protokernel.hex")
    build_neg().write_hex(build_dir / "protokernel_neg.hex")
    print("OK  protokernel.hex  protokernel_neg.hex")
    total = S0_OK + S1_MMU + S2_VIRT + BANNER + TICK + HALT
    print("Expected transcript bytes:", len(total))
    print(total)
