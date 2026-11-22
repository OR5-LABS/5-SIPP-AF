"""build_smp.py — Dual-core (2-hart) SMP test program for 5-SIPP-AF.

Both harts start at PC 0 and run the SAME image; each self-selects its role by
reading `mhartid`.  The program stresses genuine inter-hart synchronisation:

  * LR/SC atomic increment of a SHARED counter, N times per hart.  Correctness
    (final counter == 2*N) REQUIRES coherent LR/SC across the two harts: when
    one hart's SC commits a write to the counter word, the other hart's live
    reservation on that word must be broken so its in-flight SC fails and it
    retries.  That cross-hart reservation break is exactly the snoop mechanism
    added to five_sipp_af_core.  With the snoop DISABLED (the negative control) both
    racing SCs "succeed", updates are lost, and the counter ends < 2*N.

  * amoadd.d on a shared DONE word (hardware atomic RMW) as a barrier — each
    hart bumps DONE when finished; hart 0 waits for DONE==2 before checking.
    This also proves BOTH harts executed: if either hart never ran, DONE never
    reaches 2 and hart 0 spins to the timeout (FAIL), and the counter can never
    reach 2*N.

Pass  = hart 0 writes 1 to tohost (0x2000_0000) after verifying counter==2*N.
Fail  = hart 0 writes 2 (counter mismatch).

Usage:  python programs/build_smp.py   → programs/build/smp.hex
Shared data lives in DRAM (0x8000_0000); code + this program image load at 0x0.
"""

from pathlib import Path
import sys

# Reuse the instruction encoders from the main suite builder.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_suite import (
    lui, addiw, addi, slli, srli, or_, ld, sd, bne, beq, jal,
    csrrs, lrd, scd, amoadd_d, li64,
)

# ---------------------------------------------------------------------------
N       = 64                     # per-hart increments
TOHOST  = 0x20000000
COUNT   = 0x80000000             # shared LR/SC counter word
DONE    = 0x80000040             # shared barrier word (separate from COUNT)
MHARTID = 0xF14

# ---------------------------------------------------------------------------
# Tiny two-pass assembler: emit (encoder, *args) or ('LABEL', name) markers,
# and ('BR', kind, reg1, reg2, target) for branches / ('J', target) for jumps.
# ---------------------------------------------------------------------------
class Asm:
    def __init__(self):
        self.items = []          # list of ('op', ...) tuples
    def ins(self, word):         self.items.append(('W', word))
    def many(self, words):
        for w in words: self.ins(w)
    def label(self, name):       self.items.append(('L', name))
    def br(self, kind, r1, r2, tgt):   # kind in {'bne','beq'}
        self.items.append(('B', kind, r1, r2, tgt))
    def j(self, tgt):            self.items.append(('J', tgt))

    def assemble(self):
        # pass 1: assign PCs
        pc = 0; labels = {}
        for it in self.items:
            if it[0] == 'L':
                labels[it[1]] = pc
            else:
                pc += 4
        # pass 2: encode
        pc = 0; prog = {}
        for it in self.items:
            if it[0] == 'L':
                continue
            if it[0] == 'W':
                prog[pc] = it[1] & 0xFFFFFFFF
            elif it[0] == 'B':
                _, kind, r1, r2, tgt = it
                off = labels[tgt] - pc
                prog[pc] = (bne(r1, r2, off) if kind == 'bne' else beq(r1, r2, off))
            elif it[0] == 'J':
                _, tgt = it
                off = labels[tgt] - pc
                prog[pc] = jal(0, off)
            pc += 4
        return prog

    def listing(self):
        pc = 0; labels = {}
        for it in self.items:
            if it[0] == 'L': labels[it[1]] = pc
            else: pc += 4
        inv = {v: k for k, v in labels.items()}
        pc = 0; out = []
        for it in self.items:
            if it[0] == 'L': continue
            tag = f"<{inv[pc]}>" if pc in inv else ""
            if it[0] == 'B':
                out.append(f"{pc:04x} {tag:8} {it[1]} x{it[2]},x{it[3]} -> {it[4]}@{labels[it[4]]:04x} (off {labels[it[4]]-pc})")
            elif it[0] == 'J':
                out.append(f"{pc:04x} {tag:8} j -> {it[1]}@{labels[it[1]]:04x} (off {labels[it[1]]-pc})")
            else:
                out.append(f"{pc:04x} {tag:8} .word {it[1]&0xffffffff:08x}")
            pc += 4
        return "\n".join(out)

a = Asm()

# NOTE: li64() uses x6 as an internal scratch register on its 64-bit path, so
# NO live value may live in x6 across a li64 call.  All live pointers/state use
# the saved-register range x18..x22, well clear of x6.
#
# ---- _start (both harts) -------------------------------------------------
a.many(li64(18, COUNT))          # x18 = &counter
a.many(li64(19, DONE))           # x19 = &done
a.ins(csrrs(20, MHARTID, 0))     # x20 = mhartid
a.ins(addi(21, 0, N))            # x21 = iteration count
a.ins(addi(22, 0, 1))            # x22 = 1

# ---- LR/SC atomic-increment loop (snoop is load-bearing here) ------------
a.label('inc')
a.ins(lrd(10, 18))               # x10 = LR.D [counter]
a.ins(addi(10, 10, 1))           # x10 += 1
a.ins(scd(11, 18, 10))           # SC.D [counter] = x10 ; x11 = 0 ok / 1 fail
a.br('bne', 11, 0, 'inc')        # SC failed -> retry (x21 unchanged)
a.ins(addi(21, 21, -1))          # ok -> one more done
a.br('bne', 21, 0, 'inc')

# ---- barrier: DONE += 1 (hardware atomic) --------------------------------
a.ins(amoadd_d(0, 19, 22))       # amoadd.d x0, (x19), x22 -> DONE += 1
a.br('bne', 20, 0, 'park')       # hart 1 -> park; hart 0 continues

# ---- hart 0: wait for DONE == 2, then verify counter == 2*N --------------
a.label('wait')
a.ins(ld(12, 19, 0))             # x12 = done
a.ins(addi(13, 0, 2))
a.br('bne', 12, 13, 'wait')

a.ins(ld(12, 18, 0))             # x12 = counter
a.many(li64(13, 2 * N))          # x13 = 2*N (expected)
a.many(li64(9, TOHOST))          # x9 = &tohost
a.br('bne', 12, 13, 'fail')
a.ins(addi(14, 0, 1))
a.ins(sd(14, 9, 0))              # tohost = 1 (PASS)
a.j('park')

a.label('fail')
a.many(li64(9, TOHOST))
a.ins(addi(14, 0, 2))
a.ins(sd(14, 9, 0))              # tohost = 2 (FAIL: lost updates)

a.label('park')
a.j('park')                      # spin forever

prog = a.assemble()

# ---- write 64-bit-word hex (two 32-bit instrs per line, low word first) ---
def write_hex(prog, path):
    hi = max(prog) if prog else 0
    words64 = {}
    for addr, instr in prog.items():
        w = addr >> 3
        if addr & 4:
            words64[w] = (words64.get(w, 0) & 0x00000000FFFFFFFF) | (instr << 32)
        else:
            words64[w] = (words64.get(w, 0) & 0xFFFFFFFF00000000) | instr
    n = (hi >> 3) + 1
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, 'w') as f:
        for i in range(n):
            f.write(f"{words64.get(i, 0):016x}\n")
    print(f"Wrote {path} ({n} 64-bit words, {len(prog)} instrs, N={N}, expect counter={2*N})")

write_hex(prog, Path(__file__).resolve().parent / 'build' / 'smp.hex')
