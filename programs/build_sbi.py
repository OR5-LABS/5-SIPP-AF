"""Build the AstraV SBI runtime + S-mode mini-OS demo for 5-SIPP-AF (RV64).

This is a stand-alone bring-up program (NOT part of the riscv-tests-style
self-checking suite; it is driven by tb/tb_sbi.sv, which captures the UART
byte stream and asserts the expected banner + tick text appeared).

It proves the whole Linux-relied-upon runtime stack end to end:

    M-mode SBI firmware  <->  S-mode supervisor  <->  Sv39 paging  <->  UART
                                                  <->  supervisor timer (Sstc)

--------------------------------------------------------------------------
SBI ABI (minimal fixed ABI — documented here, exercised by the S-mode OS)
--------------------------------------------------------------------------
The S-mode OS requests an SBI service by executing `ecall` (from S-mode,
scause = 9 = ECALL-from-S).  The M-mode SBI firmware (installed at mtvec)
decodes a *function id* in a7 and arguments in a0/a1:

    a7 = 1  CONSOLE_PUTCHAR   a0 = byte to write to the UART TX register
    a7 = 2  SET_TIMER         a0 = absolute mtime value for the next timer
                              (firmware programs CLINT mtimecmp AND, since the
                              S-timer is delegated, this also arms Sstc via the
                              stimecmp the OS already set — see note below)
    a7 = 8  SHUTDOWN          halt the machine: write 1 to tohost (sim) — a
                              clean, successful power-off.

  This is deliberately a *subset* of the real SBI spec's (EID in a7, FID in
  a6) convention, using a7 as a flat function id.  It is documented and fixed;
  a real SBI would use the standardized EID/FID pairs (0x01 legacy console,
  0x54494D45 "TIME", 0x08 SRST).  The calling convention (args in a0.., id in
  a7, trap via ecall, return via mret) is identical to the real thing.

  Return: a0 = 0 (SBI_SUCCESS) for putchar/set_timer.  mret resumes the S-mode
  instruction *after* the ecall (mepc += 4).

--------------------------------------------------------------------------
Memory / privilege layout
--------------------------------------------------------------------------
  PC 0x0000..           M-mode firmware boot: PMP, page tables, delegation,
                        satp, drop to S-mode via mret.
  0x0000_0800           M-mode SBI trap vector (mtvec).  Handles ecall-from-S
                        (SBI calls) and prints nothing itself.
  0x0000_1000           S-mode OS entry (runs translated through Sv39, but the
                        low code region is identity-mapped so PC works).
  DRAM 0x8000_2000..    Sv39 page tables (root/L1/L0), identity + code maps.

The S-mode OS:
  1. prints the banner  "AstraV S-mode OS up\n"   via SBI console_putchar
  2. arms a supervisor timer (Sstc stimecmp) a short interval ahead and calls
     SBI set_timer, then enables sie.STIE + sstatus.SIE and spins
  3. takes the S-timer interrupt (scause = 5, delegated via mideleg[5]) in its
     OWN stvec handler, prints  "tick\n", and
  4. calls SBI shutdown  ->  firmware writes tohost = 1 (clean power-off).

Every store to the UART TX register (physical 0x1000_0000, offset 0) is what
tb_sbi.sv captures; the two strings must appear in order.
"""

from pathlib import Path
import sys

# Reuse the instruction encoders + li64 from the suite builder.
sys.path.insert(0, str(Path(__file__).parent))
from build_suite import (
    addi, addiw, add, sub, slli, srli, and_, or_, andi, ori, xori,
    lui, ld, sd, lw, sw, lb, sb, beq, bne, blt, bge, jal, jalr,
    csrrw, csrrs, csrrc, ecall, mret, li64, wfi,
)

# ---- CSR addresses ----
MSTATUS  = 0x300
MEDELEG  = 0x302
MIDELEG  = 0x303
MIE      = 0x304
MTVEC    = 0x305
MSCRATCH = 0x340
MEPC     = 0x341
MCAUSE   = 0x342
MTVAL    = 0x343
PMPCFG0  = 0x3A0
PMPADDR0 = 0x3B0

SSTATUS  = 0x100
SIE      = 0x104
STVEC    = 0x105
SSCRATCH = 0x140
SEPC     = 0x141
SCAUSE   = 0x142
STVAL    = 0x143
SIP      = 0x144
STIMECMP = 0x14D
SATP     = 0x180

# ---- MMIO ----
UART_TX  = 0x10000000     # write byte -> serial TX
TOHOST   = 0x20000000

# ---- SBI function ids (a7) ----
SBI_PUTCHAR  = 1
SBI_SET_TIMER= 2
SBI_SHUTDOWN = 8

# ---- PTE flags ----
PTE_V=1; PTE_R=2; PTE_W=4; PTE_X=8; PTE_U=16; PTE_G=32; PTE_A=64; PTE_D=128

def _pte(ppn, flags):
    return ((ppn & ((1 << 44) - 1)) << 10) | (flags & 0xFF)


class Asm:
    """Absolute-address assembler with a tiny label/fixup system.

    Instructions are placed at explicit byte addresses via `at()`.  Labels are
    resolved in a second pass so forward jumps/branches and li64-of-a-label
    work cleanly without the fragile hand-patching the suite uses.
    """
    def __init__(self):
        self.prog = {}          # byte-addr -> 32-bit word
        self.pc = 0
        self.labels = {}
        self._fix = []          # (kind, at, args...)

    def at(self, addr):
        self.pc = addr
        return self

    def label(self, name):
        self.labels[name] = self.pc
        return self

    def emit(self, *words):
        for w in words:
            self.prog[self.pc] = w & 0xFFFFFFFF
            self.pc += 4

    # --- pseudo: load 64-bit address of a label into rd (fixed 6 words) ---
    def la(self, rd, name):
        at = self.pc
        # reserve 6 words; filled in pass 2 with li64(rd, label_addr)
        for _ in range(6):
            self.prog[self.pc] = 0x00000013   # nop placeholder
            self.pc += 4
        self._fix.append(("la", at, rd, name))

    # --- jal to a label (rd usually 0 or 1) ---
    def jal_l(self, rd, name):
        at = self.pc
        self.prog[self.pc] = 0x00000013
        self.pc += 4
        self._fix.append(("jal", at, rd, name))

    # --- branch to a label ---
    def branch_l(self, kind, rs1, rs2, name):
        at = self.pc
        self.prog[self.pc] = 0x00000013
        self.pc += 4
        self._fix.append(("br", at, kind, rs1, rs2, name))

    def resolve(self):
        for f in self._fix:
            if f[0] == "la":
                _, at, rd, name = f
                words = li64(rd, self.labels[name])
                assert len(words) <= 6, f"la {name}: li64 too long ({len(words)})"
                # pad with nops to 6
                words = list(words) + [0x00000013] * (6 - len(words))
                for i, w in enumerate(words):
                    self.prog[at + 4*i] = w & 0xFFFFFFFF
            elif f[0] == "jal":
                _, at, rd, name = f
                self.prog[at] = jal(rd, self.labels[name] - at)
            elif f[0] == "br":
                _, at, kind, rs1, rs2, name = f
                off = self.labels[name] - at
                self.prog[at] = kind(rs1, rs2, off)

    def write_hex(self, path: Path):
        self.resolve()
        max_addr = max(self.prog.keys())
        n64 = (max_addr // 8) + 1
        lines = []
        for w in range(n64):
            ba = w * 8
            lo = self.prog.get(ba,     0x00000013)
            hi = self.prog.get(ba + 4, 0x00000013)
            lines.append(f"{((hi << 32) | lo):016x}")
        path.write_text("\n".join(lines) + "\n")


# ============================================================================
# Program
# ============================================================================
# Physical page-table layout in DRAM (base 0x8000_0000):
#   ROOT (L2) @ 0x8000_2000  ppn 0x80002
#   L1        @ 0x8000_3000  ppn 0x80003
# We map with 2 MB superpages (L1 leaves), which is plenty:
#   - VA 0x0000_0000 .. 0x001F_FFFF  identity -> PA 0x0..  (low code, RWX)  L1[0]
#   - VA 0x8000_0000 .. 0x801F_FFFF  identity -> PA 0x8000_0000 (DRAM, RWX) L1[?]
#   - VA 0x1000_0000 .. 0x101F_FFFF  identity -> PA 0x1000_0000 (UART, RW)
#     BUT the OS reaches the UART only via SBI (M-mode, bare), so we do not
#     actually need a U/S UART mapping; SBI does the MMIO in M-mode.  We map it
#     anyway (harmless) so the layout is realistic.
# vpn2 for all these low VAs is 0 -> single L2[0] -> L1 table.
ROOT = 0x80002000
L1   = 0x80003000
ppn  = lambda pa: pa >> 12

# Addresses
FW_ENTRY  = 0x0000       # M-mode firmware boot
SBI_VEC   = 0x0800       # M-mode SBI trap handler (mtvec)
OS_ENTRY  = 0x1000       # S-mode OS entry

BANNER = b"AstraV S-mode OS up\n"
TICK   = b"tick\n"

# Timer: mtime counts from 0 at ~1/cycle.  Fire the S-timer soon.
TIMER_TARGET = 400


def build(neg=False):
    a = Asm()

    # ================= M-mode firmware boot =================
    a.at(FW_ENTRY)

    # -- PMP TOR window over all memory: R|W|X so S/U can touch DRAM/tables. --
    a.emit(*li64(10, 0x4000_0000_0000))     # pmpaddr0 top
    a.emit(csrrw(0, PMPADDR0, 10))
    a.emit(addi(10, 0, 0x0F))               # TOR | R | W | X
    a.emit(csrrw(0, PMPCFG0, 10))

    # -- Build Sv39 page tables (bare mode). --
    # L2[0] -> L1
    a.emit(*li64(7, ROOT + 0*8)); a.emit(*li64(8, _pte(ppn(L1), PTE_V))); a.emit(sd(8, 7, 0))
    # L1[0]   : identity 2MB leaf for low code (VA 0..0x1FFFFF), RWX+A+D
    a.emit(*li64(7, L1 + 0*8)); a.emit(*li64(8, _pte(0x00000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))); a.emit(sd(8, 7, 0))
    # L1[128] : identity 2MB leaf for UART page region (VA 0x1000_0000), RW+A+D
    #   vpn1 of 0x1000_0000 = (0x10000000>>21)&0x1FF = 128
    a.emit(*li64(7, L1 + 128*8)); a.emit(*li64(8, _pte(0x10000000>>12 & ~0x1FF, PTE_V|PTE_R|PTE_W|PTE_A|PTE_D))); a.emit(sd(8, 7, 0))
    # L1[256] : we also want VA 0x8000_0000 (DRAM) — but vpn2 of 0x8000_0000
    #   is (0x80000000>>30)&0x1FF = 2, a DIFFERENT L2 entry.  The OS does not
    #   touch DRAM VAs, so we skip it.  (Kept minimal.)

    # -- satp = Sv39 | root ppn (translation ON for S-mode) --
    a.emit(*li64(10, (8 << 60) | ppn(ROOT)))
    a.emit(csrrw(0, SATP, 10))

    # -- Delegate S-timer interrupt (mip.STIP = bit 5) to S-mode. --
    #    mideleg writable mask is 0x222; set bit 5.
    a.emit(addi(10, 0, 0x20))               # 1<<5
    a.emit(csrrw(0, MIDELEG, 10))
    #    Do NOT delegate ecall-from-S (medeleg bit 9) -> SBI traps to M.
    a.emit(csrrw(0, MEDELEG, 0))

    # -- Install SBI trap vector (mtvec = SBI_VEC). --
    a.emit(*li64(10, SBI_VEC))
    a.emit(csrrw(0, MTVEC, 10))

    # -- mstatus: MPP = 01 (return to S), and set SPIE/MPIE so SIE is usable. --
    #    Clear MPP (12:11), set to 01.  Also set MPIE(7)=1 so after mret the
    #    S-mode SIE can be enabled by the OS; enable SUM not needed (no U access).
    a.emit(*li64(10, (0b11 << 11)))
    a.emit(csrrc(0, MSTATUS, 10))           # MPP=00
    a.emit(addi(10, 0, 1)); a.emit(slli(10, 10, 11))
    a.emit(csrrs(0, MSTATUS, 10))           # MPP=01

    # -- mepc = OS_ENTRY, mret into S-mode. --
    a.emit(*li64(10, OS_ENTRY))
    a.emit(csrrw(0, MEPC, 10))
    a.emit(mret())

    # ================= M-mode SBI trap handler =================
    a.at(SBI_VEC).label("sbi_vec")
    # Save a couple of scratch regs?  We can clobber t0..t2 (x5..x7) and use
    # mscratch is not needed; the OS treats SBI as a function call (a0/a7 in,
    # a0 out) and does not rely on t-regs across the ecall.  Keep it simple:
    # dispatch on a7 (x17).

    # if (a7 == SBI_PUTCHAR) goto sbi_putchar
    a.emit(addi(5, 0, SBI_PUTCHAR))
    a.branch_l(beq, 17, 5, "sbi_putchar")
    # if (a7 == SBI_SET_TIMER) goto sbi_set_timer
    a.emit(addi(5, 0, SBI_SET_TIMER))
    a.branch_l(beq, 17, 5, "sbi_set_timer")
    # if (a7 == SBI_SHUTDOWN) goto sbi_shutdown
    a.emit(addi(5, 0, SBI_SHUTDOWN))
    a.branch_l(beq, 17, 5, "sbi_shutdown")
    # unknown: just return (a0 = -1)
    a.emit(addi(10, 0, -1))
    a.jal_l(0, "sbi_ret")

    # -- console_putchar: write a0[7:0] to UART TX (physical, M-mode bare). --
    a.label("sbi_putchar")
    a.emit(*li64(6, UART_TX))
    a.emit(sb(10, 6, 0))                    # *UART_TX = a0
    a.emit(addi(10, 0, 0))                  # a0 = SBI_SUCCESS
    a.jal_l(0, "sbi_ret")

    # -- set_timer: program CLINT mtimecmp = a0.  (Sstc stimecmp is armed by --
    #    the OS itself; here we also set the machine mtimecmp for completeness
    #    and to keep the M-timer quiet.)  CLINT mtimecmp @ 0x0200_4000.
    a.label("sbi_set_timer")
    a.emit(*li64(6, 0x02004000))
    a.emit(sd(10, 6, 0))                    # mtimecmp = a0
    a.emit(addi(10, 0, 0))                  # a0 = SBI_SUCCESS
    a.jal_l(0, "sbi_ret")

    # -- shutdown: clean power-off -> tohost = 1 (sim), then spin. --
    a.label("sbi_shutdown")
    a.emit(*li64(6, TOHOST))
    a.emit(addi(5, 0, 1))
    a.emit(sd(5, 6, 0))                     # tohost = 1  => TB PASS
    a.label("sbi_halt")
    a.jal_l(0, "sbi_halt")                  # spin forever

    # -- common return: mepc += 4 (resume after the ecall), mret. --
    a.label("sbi_ret")
    a.emit(csrrs(5, MEPC, 0))
    a.emit(addi(5, 5, 4))
    a.emit(csrrw(0, MEPC, 5))
    a.emit(mret())

    # ================= S-mode OS =================
    a.at(OS_ENTRY).label("os_entry")

    # -- Install the S-mode trap vector (stvec = os_tvec). --
    a.la(10, "os_tvec")
    a.emit(csrrw(0, STVEC, 10))

    # -- Print the banner via SBI console_putchar, byte by byte. --
    # We inline the string as a sequence of putchar SBI calls (no data section
    # needed — keeps it position-independent and simple).
    for ch in BANNER:
        a.emit(addi(17, 0, SBI_PUTCHAR))    # a7 = putchar
        a.emit(addi(10, 0, ch))             # a0 = byte
        a.emit(ecall())                     # -> SBI (M-mode)

    # -- Clear the "tick happened" flag BEFORE enabling interrupts.  This must --
    #    happen before the timer can fire: otherwise, if the S-timer interrupt
    #    lands on this exact instruction, the handler's x31=1 would be clobbered
    #    when SRET re-executes it, and the spin below would never exit.  With
    #    x31 cleared up front, the only instruction the interrupt can land on in
    #    the arm/enable/spin window is the spin `beq` (idempotent on re-execute).
    a.emit(addi(31, 0, 0))

    # -- Arm the supervisor timer (Sstc): stimecmp = TIMER_TARGET. --
    a.emit(*li64(10, TIMER_TARGET))
    a.emit(csrrw(0, STIMECMP, 10))
    # -- Also inform firmware via SBI set_timer (programs CLINT mtimecmp). --
    a.emit(addi(17, 0, SBI_SET_TIMER))
    a.emit(*li64(10, TIMER_TARGET))
    a.emit(ecall())

    # -- Enable sie.STIE (bit 5) and sstatus.SIE (bit 1). --
    a.emit(addi(10, 0, 0x20))               # 1<<5
    a.emit(csrrs(0, SIE, 10))
    a.emit(addi(10, 0, 0x2))                # 1<<1 (SIE)
    a.emit(csrrs(0, SSTATUS, 10))

    # -- Spin waiting for the timer interrupt; x31 set by the handler. --
    a.label("os_spin")
    a.branch_l(beq, 31, 0, "os_spin")       # while (x31 == 0) spin

    # -- After the tick handler returns, call SBI shutdown. --
    a.emit(addi(17, 0, SBI_SHUTDOWN))
    a.emit(ecall())
    a.label("os_dead")
    a.jal_l(0, "os_dead")

    # ================= S-mode timer handler (stvec) =================
    # Aligned; placed after the OS body.
    a.label("os_tvec")
    # Confirm it is the S-timer interrupt (scause == (1<<63)|5).  For the
    # negative control we (wrongly) print a different byte, which makes the
    # captured transcript mismatch the expected "tick\n".
    # Read scause; check low bits == 5 and MSB set.  (Minimal check.)
    a.emit(csrrs(20, SCAUSE, 0))            # x20 = scause
    a.emit(andi(21, 20, 0x1F))              # low 5 bits
    a.emit(addi(22, 0, 5))
    a.branch_l(bne, 21, 22, "os_tvec_bad")  # not cause 5 -> bad

    # Print "tick\n" via SBI (ecall from S -> M SBI).  NOTE: we are inside an
    # S-mode trap handler; nested ecall to M is fine (M can trap from S).
    tick = TICK
    if neg:
        # NEGATIVE CONTROL: corrupt the tick text (print "XXXX\n") so the TB's
        # expected-byte assertion FAILS, proving the monitor really checks the
        # emitted bytes rather than merely that *some* second line appeared.
        tick = b"XXXX\n"
    for ch in tick:
        a.emit(addi(17, 0, SBI_PUTCHAR))
        a.emit(addi(10, 0, ch))
        a.emit(ecall())

    # Quiet the S-timer: push stimecmp to max so STIP de-asserts.
    a.emit(addi(29, 0, -1))
    a.emit(csrrw(0, STIMECMP, 29))
    # Clear STIE so we cannot re-trap.
    a.emit(addi(28, 0, 0x20))
    a.emit(csrrc(0, SIE, 28))
    # Signal the main OS flow that the tick happened.
    a.emit(addi(31, 0, 1))
    # sret back to the interrupted spin (sepc already points at it).
    a.emit(0x10200073)                      # SRET (instr[31:20]=0x102, SYSTEM)
    a.label("os_tvec_bad")
    # Print a '!' and shutdown (this path should never run in the happy case).
    a.emit(addi(17, 0, SBI_PUTCHAR)); a.emit(addi(10, 0, ord('!'))); a.emit(ecall())
    a.emit(addi(17, 0, SBI_SHUTDOWN)); a.emit(ecall())
    a.label("os_tvec_bad_spin")
    a.jal_l(0, "os_tvec_bad_spin")

    return a


if __name__ == "__main__":
    build_dir = Path(__file__).parent / "build"
    build_dir.mkdir(exist_ok=True)
    build(neg=False).write_hex(build_dir / "sbi_os.hex")
    build(neg=True ).write_hex(build_dir / "sbi_os_neg.hex")
    print("OK  sbi_os.hex  sbi_os_neg.hex")
    # Emit the expected transcripts for the TB / human reference.
    print("BANNER:", BANNER)
    print("TICK  :", TICK)
