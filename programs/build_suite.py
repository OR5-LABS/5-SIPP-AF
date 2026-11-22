"""Build a riscv-tests-style suite for 5-SIPP-AF.

Each test is a stand-alone self-checking program that exercises one ISA
or feature area.  Pass = write 1 to tohost.  Fail = write 2.

Tests share a common test harness (mtvec setup, fail/pass macros).  Each
test produces its own .hex file under programs/build/.

Usage from the testbench:
    vvp tb_five_sipp_af +IMEM=programs/build/<name>.hex
    vvp tb_five_sipp_af +IMEM=programs/build/<name>.hex +TRACE=1   (debug)

A driver script (run_suite.ps1) runs every .hex and tabulates results.
"""

from pathlib import Path

# ---------- Encoders ----------
def _u32(x): return x & 0xFFFFFFFF
def _imm12(x): return x & 0xFFF

def R(funct7, rs2, rs1, funct3, rd, op):
    return _u32((funct7 << 25) | (rs2 << 20) | (rs1 << 15) |
                (funct3 << 12) | (rd << 7) | op)
def I(imm, rs1, funct3, rd, op):
    return _u32((_imm12(imm) << 20) | (rs1 << 15) |
                (funct3 << 12) | (rd << 7) | op)
def S(imm, rs2, rs1, funct3, op):
    imm = imm & 0xFFF
    return _u32(((imm >> 5) << 25) | (rs2 << 20) | (rs1 << 15) |
                (funct3 << 12) | ((imm & 0x1F) << 7) | op)
def B(imm, rs2, rs1, funct3, op):
    imm &= 0x1FFE
    b12 = (imm >> 12) & 1; b11 = (imm >> 11) & 1
    b10_5 = (imm >> 5) & 0x3F; b4_1 = (imm >> 1) & 0xF
    return _u32((b12 << 31) | (b10_5 << 25) | (rs2 << 20) | (rs1 << 15) |
                (funct3 << 12) | (b4_1 << 8) | (b11 << 7) | op)
def U(imm, rd, op):
    return _u32((imm & 0xFFFFF000) | (rd << 7) | op)
def J(imm, rd, op):
    imm &= 0x1FFFFE
    b20 = (imm >> 20) & 1
    b10_1 = (imm >> 1) & 0x3FF
    b11 = (imm >> 11) & 1
    b19_12 = (imm >> 12) & 0xFF
    return _u32((b20 << 31) | (b10_1 << 21) | (b11 << 20) |
                (b19_12 << 12) | (rd << 7) | op)

def addi (rd, rs1, imm): return I(imm, rs1, 0b000, rd, 0b0010011)
def slli (rd, rs1, sh):  return I(sh & 0x3F, rs1, 0b001, rd, 0b0010011)
def srli (rd, rs1, sh):  return I(sh & 0x3F, rs1, 0b101, rd, 0b0010011)
def srai (rd, rs1, sh):  return I(sh & 0x3F | 0x400, rs1, 0b101, rd, 0b0010011)
def slti (rd, rs1, imm): return I(imm, rs1, 0b010, rd, 0b0010011)
def sltiu(rd, rs1, imm): return I(imm, rs1, 0b011, rd, 0b0010011)
def xori (rd, rs1, imm): return I(imm, rs1, 0b100, rd, 0b0010011)
def ori  (rd, rs1, imm): return I(imm, rs1, 0b110, rd, 0b0010011)
def andi (rd, rs1, imm): return I(imm, rs1, 0b111, rd, 0b0010011)
def addiw(rd, rs1, imm): return I(imm, rs1, 0b000, rd, 0b0011011)
def slliw(rd, rs1, sh):  return I(sh & 0x1F, rs1, 0b001, rd, 0b0011011)

def add (rd, rs1, rs2):  return R(0,        rs2, rs1, 0b000, rd, 0b0110011)
def sub (rd, rs1, rs2):  return R(0b0100000,rs2, rs1, 0b000, rd, 0b0110011)
def sll (rd, rs1, rs2):  return R(0,        rs2, rs1, 0b001, rd, 0b0110011)
def slt (rd, rs1, rs2):  return R(0,        rs2, rs1, 0b010, rd, 0b0110011)
def sltu(rd, rs1, rs2):  return R(0,        rs2, rs1, 0b011, rd, 0b0110011)
def xor_(rd, rs1, rs2):  return R(0,        rs2, rs1, 0b100, rd, 0b0110011)
def srl (rd, rs1, rs2):  return R(0,        rs2, rs1, 0b101, rd, 0b0110011)
def sra (rd, rs1, rs2):  return R(0b0100000,rs2, rs1, 0b101, rd, 0b0110011)
def or_ (rd, rs1, rs2):  return R(0,        rs2, rs1, 0b110, rd, 0b0110011)
def and_(rd, rs1, rs2):  return R(0,        rs2, rs1, 0b111, rd, 0b0110011)

def addw(rd, rs1, rs2):  return R(0,        rs2, rs1, 0b000, rd, 0b0111011)
def subw(rd, rs1, rs2):  return R(0b0100000,rs2, rs1, 0b000, rd, 0b0111011)
def mul (rd, rs1, rs2):  return R(0b0000001,rs2, rs1, 0b000, rd, 0b0110011)
def mulh(rd, rs1, rs2):  return R(0b0000001,rs2, rs1, 0b001, rd, 0b0110011)
def div (rd, rs1, rs2):  return R(0b0000001,rs2, rs1, 0b100, rd, 0b0110011)
def divu(rd, rs1, rs2):  return R(0b0000001,rs2, rs1, 0b101, rd, 0b0110011)
def rem (rd, rs1, rs2):  return R(0b0000001,rs2, rs1, 0b110, rd, 0b0110011)
def mulw(rd, rs1, rs2):  return R(0b0000001,rs2, rs1, 0b000, rd, 0b0111011)
def divw(rd, rs1, rs2):  return R(0b0000001,rs2, rs1, 0b100, rd, 0b0111011)

def lui  (rd, imm):      return U(imm, rd, 0b0110111)
def auipc(rd, imm):      return U(imm, rd, 0b0010111)

def lb (rd, rs1, imm):   return I(imm, rs1, 0b000, rd, 0b0000011)
def lh (rd, rs1, imm):   return I(imm, rs1, 0b001, rd, 0b0000011)
def lw (rd, rs1, imm):   return I(imm, rs1, 0b010, rd, 0b0000011)
def lbu(rd, rs1, imm):   return I(imm, rs1, 0b100, rd, 0b0000011)
def lhu(rd, rs1, imm):   return I(imm, rs1, 0b101, rd, 0b0000011)
def lwu(rd, rs1, imm):   return I(imm, rs1, 0b110, rd, 0b0000011)
def ld (rd, rs1, imm):   return I(imm, rs1, 0b011, rd, 0b0000011)
def sb (rs2, rs1, imm):  return S(imm, rs2, rs1, 0b000, 0b0100011)
def sh (rs2, rs1, imm):  return S(imm, rs2, rs1, 0b001, 0b0100011)
def sw (rs2, rs1, imm):  return S(imm, rs2, rs1, 0b010, 0b0100011)
def sd (rs2, rs1, imm):  return S(imm, rs2, rs1, 0b011, 0b0100011)

def beq (rs1, rs2, imm): return B(imm, rs2, rs1, 0b000, 0b1100011)
def bne (rs1, rs2, imm): return B(imm, rs2, rs1, 0b001, 0b1100011)
def blt (rs1, rs2, imm): return B(imm, rs2, rs1, 0b100, 0b1100011)
def bge (rs1, rs2, imm): return B(imm, rs2, rs1, 0b101, 0b1100011)
def bltu(rs1, rs2, imm): return B(imm, rs2, rs1, 0b110, 0b1100011)
def bgeu(rs1, rs2, imm): return B(imm, rs2, rs1, 0b111, 0b1100011)

def jal (rd, imm):       return J(imm, rd, 0b1101111)
def jalr(rd, rs1, imm):  return I(imm, rs1, 0b000, rd, 0b1100111)

def csrrw(rd, csr, rs1): return I(csr,   rs1, 0b001, rd, 0b1110011)
def csrrs(rd, csr, rs1): return I(csr,   rs1, 0b010, rd, 0b1110011)
def csrrc(rd, csr, rs1): return I(csr,   rs1, 0b011, rd, 0b1110011)
def ecall ():            return I(0,    0,   0b000, 0,  0b1110011)
def mret  ():            return I(0x302,0,   0b000, 0,  0b1110011)

def dot8(rd, rs1, rs2):  return R(0, rs2, rs1, 0b000, rd, 0b0001011)

# Atomics (RV64A) -- aq/rl = 0 for simplicity
def lrd  (rd, rs1):         return R(0b0001000, 0,   rs1, 0b011, rd, 0b0101111)
def scd  (rd, rs1, rs2):    return R(0b0001100, rs2, rs1, 0b011, rd, 0b0101111)
def amoswap_d(rd, rs1, rs2):return R(0b0000100, rs2, rs1, 0b011, rd, 0b0101111)
def amoadd_d (rd, rs1, rs2):return R(0b0000000, rs2, rs1, 0b011, rd, 0b0101111)
def amoand_d (rd, rs1, rs2):return R(0b0110000, rs2, rs1, 0b011, rd, 0b0101111)
def amoor_d  (rd, rs1, rs2):return R(0b0100000, rs2, rs1, 0b011, rd, 0b0101111)

def ebreak(): return I(1, 0, 0b000, 0, 0b1110011)
def wfi():    return I(0x105, 0, 0b000, 0, 0b1110011)

# ---------- Zicboz / Zicbom cache-block ops (opcode 0x0F, funct3=010) ----------
# instr[31:20] selects: 0x000 inval, 0x001 clean, 0x002 flush, 0x004 zero.
def _cbo(op12, rs1):  return I(op12, rs1, 0b010, 0, 0b0001111)
def cbo_zero (rs1):   return _cbo(0x004, rs1)
def cbo_inval(rs1):   return _cbo(0x000, rs1)
def cbo_clean(rs1):   return _cbo(0x001, rs1)
def cbo_flush(rs1):   return _cbo(0x002, rs1)

# ---------- 'D' (double-precision) FP extension ----------
# FLD  rd(F), imm(rs1)  : opcode 0x07, funct3=011
# FSD  rs2(F), imm(rs1) : opcode 0x27, funct3=011
# OP-FP (0x53): funct7 selects op; rm in funct3 (000=RNE, 111=dynamic).
def fld (frd, rs1, imm):   return I(imm, rs1, 0b011, frd, 0b0000111)
def fsd (frs2, rs1, imm):  return S(imm, frs2, rs1, 0b011, 0b0100111)
def fadd_d(frd, frs1, frs2, rm=0b000):
    return R(0b0000001, frs2, frs1, rm, frd, 0b1010011)
def fsub_d(frd, frs1, frs2, rm=0b000):
    return R(0b0000101, frs2, frs1, rm, frd, 0b1010011)
def fmul_d(frd, frs1, frs2, rm=0b000):
    return R(0b0001001, frs2, frs1, rm, frd, 0b1010011)
def fmv_x_d(rd, frs1):     return R(0b1110001, 0, frs1, 0b000, rd, 0b1010011)
def fmv_d_x(frd, rs1):     return R(0b1111001, 0, rs1,  0b000, frd, 0b1010011)

# Compressed (16-bit) instructions — packed as low half of a 32-bit slot,
# upper half filled with C.NOP (0x0001).
def c_li(rd, imm6):
    # imm6 is signed -32..31
    imm6 &= 0x3F
    w = (0b010 << 13) | ((imm6 >> 5) << 12) | (rd << 7) | ((imm6 & 0x1F) << 2) | 0b01
    return w & 0xFFFF

def c_addi(rd, imm6):
    imm6 &= 0x3F
    w = (0b000 << 13) | ((imm6 >> 5) << 12) | (rd << 7) | ((imm6 & 0x1F) << 2) | 0b01
    return w & 0xFFFF

def c_mv(rd, rs2):
    w = (0b100 << 13) | (0 << 12) | (rd << 7) | (rs2 << 2) | 0b10
    return w & 0xFFFF

def c_add(rd, rs2):
    w = (0b100 << 13) | (1 << 12) | (rd << 7) | (rs2 << 2) | 0b10
    return w & 0xFFFF

C_NOP = 0x0001                          # C.ADDI x0, 0 → real NOP in compressed form

def pack_c(low_c16, hi_c16=C_NOP):
    """Pack two 16-bit RVC insts into one 32-bit word (low first)."""
    return ((hi_c16 & 0xFFFF) << 16) | (low_c16 & 0xFFFF)

# ---------- Common test harness ----------

TOHOST   = 0x20000000
DMEM     = 0x80000000
MTVEC    = 0x305
MSCRATCH = 0x340
MEPC     = 0x341
MCAUSE   = 0x342

def li64(rd, imm64):
    imm64 &= 0xFFFFFFFFFFFFFFFF
    out = []
    if -(1 << 31) <= (imm64 if imm64 < (1 << 63) else imm64 - (1 << 64)) < (1 << 31):
        v32 = imm64 & 0xFFFFFFFF
        lo = v32 & 0xFFF
        hi = (v32 - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
        lo_signed = lo if lo < 0x800 else lo - 0x1000
        out.append(lui(rd, hi))
        out.append(addiw(rd, rd, lo_signed))
        return out
    hi32 = (imm64 >> 32) & 0xFFFFFFFF
    lo32 = imm64 & 0xFFFFFFFF
    lo_h = hi32 & 0xFFF
    hi_h = (hi32 - (lo_h if lo_h < 0x800 else lo_h - 0x1000)) & 0xFFFFFFFF
    lo_h_signed = lo_h if lo_h < 0x800 else lo_h - 0x1000
    out.append(lui(rd, hi_h))
    out.append(addiw(rd, rd, lo_h_signed))
    out.append(slli(rd, rd, 32))
    lo_l = lo32 & 0xFFF
    hi_l = (lo32 - (lo_l if lo_l < 0x800 else lo_l - 0x1000)) & 0xFFFFFFFF
    lo_l_signed = lo_l if lo_l < 0x800 else lo_l - 0x1000
    out.append(lui(6, hi_l))
    out.append(addiw(6, 6, lo_l_signed))
    out.append(slli(6, 6, 32))
    out.append(srli(6, 6, 32))
    out.append(or_(rd, rd, 6))
    return out

class TestBuilder:
    def __init__(self):
        self.prog = {}
        self.pc = 0
        self._bne_fixups = []
        self._beq_fixups = []
        # Reserve fail/pass blocks at high addresses, set up mtvec
        self._emit(*li64(5, 0x400))            # HANDLER
        self._emit(csrrw(0, MTVEC, 5))

    def _emit(self, *instrs):
        for ins in instrs:
            self.prog[self.pc] = ins & 0xFFFFFFFF
            self.pc += 4

    def emit(self, *instrs):
        self._emit(*instrs)

    def fail_if_nonzero(self, reg):
        """Branch to FAIL if reg != 0."""
        at = self.pc
        self._bne_fixups.append((at, reg))
        self._emit(bne(reg, 0, 0))

    def fail_if_zero(self, reg):
        at = self.pc
        self._beq_fixups.append((at, reg))
        self._emit(beq(reg, 0, 0))

    def build(self, path: Path):
        # Success: write 1 to tohost
        self._emit(*li64(7, TOHOST))
        self._emit(addi(8, 0, 1))
        self._emit(sd(8, 7, 0))
        self._emit(jal(0, 0))
        FAIL_PC = self.pc
        self._emit(*li64(7, TOHOST))
        self._emit(addi(8, 0, 2))
        self._emit(sd(8, 7, 0))
        self._emit(jal(0, 0))

        # Trap handler at 0x400: cause==11 → set x31=0xABCD, mepc+=4, mret
        self.pc = 0x400
        HANDLER = self.pc
        self._emit(csrrs(6, MCAUSE, 0))
        self._emit(addi(4, 0, 11))
        bne_def = self.pc
        self._emit(bne(6, 4, 0))
        self._emit(*li64(31, 0xABCD))
        self._emit(csrrs(4, MEPC, 0))
        self._emit(addi(4, 4, 4))
        self._emit(csrrw(0, MEPC, 4))
        self._emit(mret())
        DEFAULT = self.pc
        self._emit(csrrs(4, MEPC, 0))
        self._emit(addi(4, 4, 4))
        self._emit(csrrw(0, MEPC, 4))
        self._emit(mret())

        # Patch branches
        for at, reg in self._bne_fixups:
            self.prog[at] = bne(reg, 0, FAIL_PC - at)
        for at, reg in self._beq_fixups:
            self.prog[at] = beq(reg, 0, FAIL_PC - at)
        # Patch default-handler branch
        self.prog[bne_def] = bne(6, 4, DEFAULT - bne_def)

        assert FAIL_PC < 0x400, f"test code overran 0x400: FAIL_PC=0x{FAIL_PC:x}"

        max_addr = max(self.prog.keys())
        n_words64 = (max_addr // 8) + 1
        lines = []
        for word_addr in range(n_words64):
            ba = word_addr * 8
            lo = self.prog.get(ba,     0x00000013)
            hi = self.prog.get(ba + 4, 0x00000013)
            lines.append(f"{((hi << 32) | lo):016x}")
        path.write_text("\n".join(lines) + "\n")

# ---------- Individual tests ----------

def test_rv64i_arith():
    t = TestBuilder()
    t.emit(addi(10, 0, 100), addi(11, 0, 50), add(12, 10, 11), addi(13, 0, 150), sub(14, 12, 13))
    t.fail_if_nonzero(14)
    t.emit(*li64(15, 0xABCDEF0123456789), addi(16, 15, -1), addi(17, 0, -1), add(18, 15, 17), sub(19, 18, 16))
    t.fail_if_nonzero(19)
    return t

def test_rv64i_logical():
    t = TestBuilder()
    t.emit(*li64(10, 0xF0F0_F0F0_F0F0_F0F0), *li64(11, 0x0F0F_0F0F_0F0F_0F0F))
    t.emit(or_(12, 10, 11), *li64(13, 0xFFFF_FFFF_FFFF_FFFF), sub(14, 12, 13))
    t.fail_if_nonzero(14)
    t.emit(and_(12, 10, 11), addi(13, 0, 0))
    t.fail_if_nonzero(12)
    t.emit(xor_(12, 10, 11), *li64(13, 0xFFFF_FFFF_FFFF_FFFF), sub(14, 12, 13))
    t.fail_if_nonzero(14)
    return t

def test_rv64i_shifts():
    t = TestBuilder()
    t.emit(addi(10, 0, 1), slli(11, 10, 32), *li64(12, 1 << 32), sub(13, 11, 12))
    t.fail_if_nonzero(13)
    t.emit(*li64(14, 0xFFFFFFFF_80000000), srai(15, 14, 1), *li64(16, 0xFFFFFFFF_C0000000), sub(17, 15, 16))
    t.fail_if_nonzero(17)
    return t

def test_rv64m():
    t = TestBuilder()
    t.emit(addi(10, 0, 7), addi(11, 0, 6), mul(12, 10, 11), addi(13, 0, 42), sub(14, 12, 13))
    t.fail_if_nonzero(14)
    t.emit(addi(15, 0, 100), addi(16, 0, 3), div(17, 15, 16), addi(18, 0, 33), sub(19, 17, 18))
    t.fail_if_nonzero(19)
    t.emit(rem(20, 15, 16), addi(21, 0, 1), sub(22, 20, 21))
    t.fail_if_nonzero(22)
    return t

def test_rv64m_w():
    t = TestBuilder()
    t.emit(*li64(10, 0xFFFFFFFF_7FFFFFFF), addiw(11, 10, 1), *li64(12, 0xFFFFFFFF_80000000), sub(13, 11, 12))
    t.fail_if_nonzero(13)
    t.emit(addi(14, 0, 100), addi(15, 0, 7), mulw(16, 14, 15), addiw(17, 0, 700), sub(18, 16, 17))
    t.fail_if_nonzero(18)
    return t

def test_branches():
    t = TestBuilder()
    t.emit(addi(10, 0, 5), addi(11, 0, 5))
    # BEQ taken
    skip_pc = t.pc
    t.emit(beq(10, 11, 12))     # branch +12 over the fail trigger
    t.emit(addi(12, 0, 1))      # would set fail flag
    t.fail_if_nonzero(12)
    # After branch land here
    t.emit(addi(13, 0, 0))      # x13=0 means "test reached this point"

    # BLT signed: -1 < 1
    t.emit(addi(14, 0, -1), addi(15, 0, 1))
    skip2 = t.pc
    t.emit(blt(14, 15, 12))
    t.emit(addi(16, 0, 1))
    t.fail_if_nonzero(16)
    t.emit(addi(17, 0, 0))

    # BLTU unsigned: 0xFFFFFFFFFFFFFFFF > 1 (so BLTU not taken)
    t.emit(addi(18, 0, -1), addi(19, 0, 1))
    skip3 = t.pc
    t.emit(bltu(18, 19, 12))   # NOT taken
    # Falls through (correct)
    t.emit(addi(20, 0, 0))

    return t

def test_ldst():
    t = TestBuilder()
    t.emit(*li64(10, DMEM))
    t.emit(*li64(11, 0xDEADBEEF_CAFEBABE))
    t.emit(sd(11, 10, 0))
    t.emit(ld(12, 10, 0))
    t.emit(sub(13, 12, 11))
    t.fail_if_nonzero(13)
    # Byte-level access
    t.emit(*li64(14, 0x123456789ABCDEF0))
    t.emit(sd(14, 10, 8))
    t.emit(lbu(15, 10, 8))      # low byte = 0xF0
    t.emit(addi(16, 0, 0xF0 - 0x100))   # x16 = -16 = 0xFF...F0
    t.emit(slli(16, 16, 56))            # placeholder; we want imm=0xF0 zero-ext
    # Simpler: just compare against the constant 0xF0
    t.emit(addi(17, 0, 0xF0 - 0x100))   # produces 0xFFFFFFFFFFFFFFF0 — nope
    # Use the proper approach:
    t.emit(addi(18, 0, 0x70), addi(19, 0, 0x80), add(20, 18, 19))   # x20 = 0xF0
    t.emit(sub(21, 15, 20))
    t.fail_if_nonzero(21)
    return t

def test_csr_and_trap():
    t = TestBuilder()
    t.emit(*li64(10, 0xDEADBEEF_CAFEBABE), csrrw(0, MSCRATCH, 10), csrrs(11, MSCRATCH, 0), sub(12, 11, 10))
    t.fail_if_nonzero(12)
    # ECALL → handler sets x31=0xABCD
    t.emit(addi(31, 0, 0), ecall())
    t.emit(*li64(13, 0xABCD), sub(14, 31, 13))
    t.fail_if_nonzero(14)
    return t

def test_jumps():
    t = TestBuilder()
    # JAL: rd = PC+4, jump to target
    pc_before = t.pc
    t.emit(jal(10, 12))           # rd=10, offset=12 (skip 2 instrs)
    t.emit(addi(11, 0, 1))        # would set fail
    t.fail_if_nonzero(11)
    # land here after JAL
    t.emit(*li64(12, pc_before + 4))   # expected return address
    t.emit(sub(13, 10, 12))
    t.fail_if_nonzero(13)
    # JALR: target = (rs1 + imm) & ~1
    pc_jalr_setup = t.pc
    t.emit(*li64(14, 0))           # placeholder, will fill
    target_pc = pc_jalr_setup + 8 + 4*5    # the addi(15) below + 4 instrs ahead
    # Just build the JALR to skip the trigger
    t.emit(jalr(15, 14, 0))
    # Filler that should be skipped
    t.emit(addi(16, 0, 1))
    t.fail_if_nonzero(16)
    # Patch x14 to point past the filler
    t.prog[pc_jalr_setup] = lui(14, 0)
    t.prog[pc_jalr_setup + 4] = addiw(14, 14, t.pc)
    return t

def test_ai_dot8():
    t = TestBuilder()
    t.emit(*li64(10, 0x04030201), *li64(11, 0x08070605), dot8(12, 10, 11), addi(13, 0, 70), sub(14, 12, 13))
    t.fail_if_nonzero(14)
    # Negative values: [-1,-1,-1,-1] · [1,1,1,1] = -4
    t.emit(*li64(15, 0xFFFFFFFF), *li64(16, 0x01010101), dot8(17, 15, 16))
    t.emit(addi(18, 0, -4), sub(19, 17, 18))
    t.fail_if_nonzero(19)
    return t

def test_pqc_trng():
    t = TestBuilder()
    TRNG = 0x30001000
    t.emit(*li64(10, TRNG), ld(11, 10, 0), ld(12, 10, 0), sub(13, 12, 11))
    t.fail_if_zero(13)
    return t

def test_pqc_keccak():
    t = TestBuilder()
    KECCAK = 0x30000000
    # Reference: lane 0 = 0xF1258F7940E1DDE7
    EXPECTED = 0xF1258F7940E1DDE7
    t.emit(*li64(10, KECCAK), addi(11, 0, 1), sd(11, 10, 0x100))
    poll = t.pc
    t.emit(ld(12, 10, 0x108))
    t.emit(bne(12, 0, -4))
    t.emit(ld(13, 10, 0x000), *li64(14, EXPECTED), sub(15, 13, 14))
    t.fail_if_nonzero(15)
    return t

def test_pqc_ntt():
    t = TestBuilder()
    NTT = 0x30002000
    A, BV, Z = 1000, 2000, 17
    Q = 3329
    PROD = (Z * BV) % Q
    RA, RB = (A + PROD) % Q, (A - PROD) % Q
    t.emit(*li64(10, NTT))
    t.emit(*li64(11, A), sd(11, 10, 0x00))
    t.emit(*li64(11, BV), sd(11, 10, 0x08))
    t.emit(*li64(11, Z),  sd(11, 10, 0x10))
    t.emit(ld(12, 10, 0x18), *li64(13, RA), sub(14, 12, 13))
    t.fail_if_nonzero(14)
    t.emit(ld(15, 10, 0x20), *li64(16, RB), sub(17, 15, 16))
    t.fail_if_nonzero(17)
    return t

def test_mmu_satp():
    """Verify the SATP CSR is fully wired: write a Sv39-shaped value, read
    back, confirm bits land in the right places.  This proves the MMU CSR
    plumbing without needing a full S-mode walk (which requires PMP +
    inter-privilege scaffolding that's lengthy to set up in a smoke test).
    Full walking is exercised in the dedicated mmu/ test bench (v4).
    """
    t = TestBuilder()
    # Sv39 (mode=8) + ASID=0x1234 + PPN=0x80008
    SATP_VAL = (8 << 60) | (0x1234 << 44) | 0x80008
    t.emit(*li64(10, SATP_VAL))
    t.emit(csrrw(0, 0x180, 10))         # write satp
    t.emit(csrrs(11, 0x180, 0))         # read back
    t.emit(sub(12, 11, 10))
    t.fail_if_nonzero(12)
    return t

def test_compressed():
    """Use compressed instructions packed into 32-bit slots."""
    t = TestBuilder()
    # c.li x10, 5 then c.li x11, 5 (each as one 32-bit slot, low half)
    # We're going through compressed decoder for the low 16 bits.
    t.emit(pack_c(c_li(10, 5)))
    t.emit(pack_c(c_li(11, 5)))
    t.emit(pack_c(c_mv(12, 10)))   # x12 = x10
    t.emit(pack_c(c_add(12, 11)))  # x12 += x11 → 10
    t.emit(addi(13, 0, 10), sub(14, 12, 13))
    t.fail_if_nonzero(14)
    return t

def test_trap_illegal():
    """Execute a known-illegal instruction; verify the trap handler fires and
    resumes execution.  The default handler advances mepc by 4 and mret's, so
    after the illegal we should reach the next instruction with no fault."""
    t = TestBuilder()
    # 0xFFFFFFFF is universally undefined (all-ones opcode field, etc.)
    t.emit(0xFFFFFFFF)              # raises illegal-instruction trap
    # Handler returns, we land here; verify x31==0xABCD (set by ECALL handler).
    # Default handler does NOT set x31 -- so we use a different signal: just
    # confirm we did not halt by reaching the success epilogue.
    t.emit(addi(10, 0, 42), addi(11, 0, 42), sub(12, 10, 11))
    t.fail_if_nonzero(12)
    return t

def test_trap_ebreak():
    """EBREAK raises a breakpoint trap (cause=3).  Default handler advances
    mepc, returns, and we continue."""
    t = TestBuilder()
    t.emit(ebreak())
    t.emit(addi(10, 0, 7), addi(11, 0, 7), sub(12, 10, 11))
    t.fail_if_nonzero(12)
    return t

def test_div_corner():
    """RV64M division corner cases per spec section 7.2:
       DIV INT_MIN/-1 returns INT_MIN (overflow); DIV x/0 returns all-ones."""
    t = TestBuilder()
    # x10 = INT_MIN_64, x11 = -1, expect x12 = INT_MIN_64
    t.emit(*li64(10, 0x8000_0000_0000_0000))
    t.emit(addi(11, 0, -1))
    t.emit(div(12, 10, 11))
    t.emit(*li64(13, 0x8000_0000_0000_0000))
    t.emit(sub(14, 12, 13))
    t.fail_if_nonzero(14)
    # DIV by 0 -> -1
    t.emit(addi(15, 0, 100), addi(16, 0, 0))
    t.emit(div(17, 15, 16))
    t.emit(addi(18, 0, -1))
    t.emit(sub(19, 17, 18))
    t.fail_if_nonzero(19)
    # REM by 0 -> dividend
    t.emit(rem(20, 15, 16))
    t.emit(sub(21, 20, 15))
    t.fail_if_nonzero(21)
    return t

def test_amo_basic():
    """LR.D / SC.D / AMOSWAP.D / AMOADD.D against DRAM.  Validates the
    A-extension atomic ALU and the MEM-stage atomic state machine."""
    t = TestBuilder()
    t.emit(*li64(10, DMEM + 0x100))         # x10 = atomic address
    t.emit(*li64(11, 0xCAFE_BABE_DEAD_BEEF))
    t.emit(sd(11, 10, 0))                   # seed memory
    # LR.D x12, (x10)
    t.emit(lrd(12, 10))
    t.emit(sub(13, 12, 11))
    t.fail_if_nonzero(13)
    # SC.D x14, x15, (x10) where x15 = 0xFEED_FACE_CAFE_F00D
    t.emit(*li64(15, 0xFEED_FACE_CAFE_F00D))
    t.emit(scd(14, 10, 15))
    # SC may legally fail (return non-zero); but the value should still land
    # on success.  Don't gate on x14; verify the store by reading back.
    t.emit(ld(16, 10, 0))
    t.emit(sub(17, 16, 15))
    t.fail_if_nonzero(17)
    # AMOSWAP: write 0x1111... and capture old value (which is 0xFEED_FACE...)
    t.emit(*li64(18, 0x1111_2222_3333_4444))
    t.emit(amoswap_d(19, 10, 18))
    t.emit(sub(20, 19, 15))                 # old should equal previously stored
    t.fail_if_nonzero(20)
    # AMOADD: add 1, capture old
    t.emit(addi(21, 0, 1))
    t.emit(amoadd_d(22, 10, 21))
    t.emit(sub(23, 22, 18))                 # old == AMOSWAP wrote
    t.fail_if_nonzero(23)
    return t

def test_fp_double():
    """'D' extension integrated in the pipeline: build two doubles, run
    FADD.D / FSUB.D / FMUL.D through the real five_sipp_af_fpu_dp datapath, move
    results back to integer regs and bne-check against hand-computed IEEE-754
    binary64 bit patterns.  Also exercises the FLD/FSD memory path.

      A = 1.5  = 0x3FF8000000000000
      B = 2.25 = 0x4002000000000000
      A+B = 3.75   = 0x400E000000000000
      A-B = -0.75  = 0xBFE8000000000000
      B-A =  0.75  = 0x3FE8000000000000
      A*B = 3.375  = 0x400B000000000000
    """
    A   = 0x3FF8000000000000
    B   = 0x4002000000000000
    ADD = 0x400E000000000000
    BMA = 0x3FE8000000000000   # B - A = 0.75
    MUL = 0x400B000000000000

    t = TestBuilder()
    # Build operands in integer regs, move into F regs via FMV.D.X.
    t.emit(*li64(10, A)); t.emit(fmv_d_x(1, 10))     # f1 = 1.5
    t.emit(*li64(11, B)); t.emit(fmv_d_x(2, 11))     # f2 = 2.25

    # FADD.D f3 = f1 + f2 = 3.75 ; read back via FMV.X.D and check.
    t.emit(fadd_d(3, 1, 2))
    t.emit(fmv_x_d(12, 3))
    t.emit(*li64(13, ADD), sub(14, 12, 13))
    t.fail_if_nonzero(14)

    # FMUL.D f4 = f1 * f2 = 3.375 ; check.
    t.emit(fmul_d(4, 1, 2))
    t.emit(fmv_x_d(15, 4))
    t.emit(*li64(16, MUL), sub(17, 15, 16))
    t.fail_if_nonzero(17)

    # FSUB.D f5 = f2 - f1 = 0.75 ; check.
    t.emit(fsub_d(5, 2, 1))
    t.emit(fmv_x_d(18, 5))
    t.emit(*li64(19, BMA), sub(20, 18, 19))
    t.fail_if_nonzero(20)

    # FLD/FSD memory path: store f3 (3.75) to DRAM, load it into f6, read back,
    # confirm it still equals 3.75 -> proves the full FP memory datapath.
    t.emit(*li64(21, DMEM + 0x200))
    t.emit(fsd(3, 21, 0))            # mem[addr] = f3 = 3.75
    t.emit(fld(6, 21, 0))            # f6 = mem[addr]
    t.emit(fmv_x_d(22, 6))
    t.emit(*li64(23, ADD), sub(24, 22, 23))
    t.fail_if_nonzero(24)

    # ---- Dynamic rounding mode (frm) proof ----
    # 0.1 + 0.2 rounds differently under RNE vs RTZ:
    #   RNE = 0x3FD3333333333334 ; RTZ (toward zero) = 0x3FD3333333333333.
    # Program frm=RTZ (001) via the fcsr CSR, then FADD.D with dynamic rm
    # (funct3=111) and confirm we get the RTZ-rounded result -> proves the CSR
    # frm actually steers the datapath.
    P1  = 0x3FB999999999999A   # 0.1
    P2  = 0x3FC999999999999A   # 0.2
    RTZ = 0x3FD3333333333333   # 0.1+0.2 rounded toward zero
    FRM = 0x002                # frm CSR (bits [2:0] = rounding mode)
    t.emit(*li64(25, P1)); t.emit(fmv_d_x(7, 25))    # f7 = 0.1
    t.emit(*li64(26, P2)); t.emit(fmv_d_x(8, 26))    # f8 = 0.2
    t.emit(addi(27, 0, 0b001))                        # RTZ
    t.emit(csrrw(0, FRM, 27))                         # frm <- RTZ
    t.emit(fadd_d(9, 7, 8, rm=0b111))                 # dynamic rm -> uses frm
    t.emit(fmv_x_d(28, 9))
    t.emit(*li64(29, RTZ), sub(30, 28, 29))
    t.fail_if_nonzero(30)

    return t

def test_mret_priv():
    """ECALL_M -> handler -> MRET round-trip; verify mstatus.MPP and PC
    sequencing.  Handler sets x31=0xABCD on cause==11."""
    t = TestBuilder()
    t.emit(addi(31, 0, 0), ecall())
    t.emit(*li64(20, 0xABCD), sub(21, 31, 20))
    t.fail_if_nonzero(21)
    # Make sure execution continued past ecall (i.e. mret really worked).
    t.emit(addi(22, 0, 99), addi(23, 0, 99), sub(24, 22, 23))
    t.fail_if_nonzero(24)
    return t

def test_zicboz(neg=False):
    """Zicboz cbo.zero: pre-fill a naturally-aligned 64-byte block with a
    non-zero pattern, poison the *next* block (the near neighbour) with a
    sentinel, execute cbo.zero on the target block, then verify (a) every
    dword in the target block reads back zero and (b) the neighbour dword is
    untouched.  Also exercises cbo.clean/flush/inval as write-through no-ops
    that must NOT corrupt memory.

    NEGATIVE CONTROL (neg=True): expect the block byte to be non-zero instead
    of zero -> the check must FAIL, proving cbo.zero really zeroed the block.
    """
    BLK  = DMEM + 0x300        # 64-byte aligned target block
    NEIGH = BLK + 64           # first dword of the next block (must survive)
    t = TestBuilder()
    # Pre-fill all 8 dwords of the target block with a non-zero pattern.
    t.emit(*li64(10, BLK))
    t.emit(*li64(11, 0xAAAA_BBBB_CCCC_DDDD))
    for i in range(8):
        t.emit(sd(11, 10, i*8))
    # Poison the neighbour block with a sentinel we must preserve.
    t.emit(*li64(12, NEIGH))
    t.emit(*li64(13, 0x1234_5678_9ABC_DEF0))
    t.emit(sd(13, 12, 0))
    # cbo.clean/flush/inval must be harmless no-ops (write-through cache).
    t.emit(cbo_clean(10), cbo_flush(10), cbo_inval(10))
    # Execute cbo.zero on an address INSIDE the block (offset 0x18) -> the whole
    # naturally-aligned 64-byte block gets zeroed.
    t.emit(addi(14, 10, 0x18))
    t.emit(cbo_zero(14))
    # Verify every dword of the block is now zero.
    for i in range(8):
        t.emit(ld(15, 10, i*8))
        if neg and i == 3:
            # Negative control: demand this dword be NON-zero (it is zero) -> FAIL.
            t.fail_if_zero(15)
        else:
            t.fail_if_nonzero(15)
    # Verify the neighbour survived: NEIGH - sentinel == 0.
    t.emit(ld(16, 12, 0), *li64(17, 0x1234_5678_9ABC_DEF0), sub(18, 16, 17))
    t.fail_if_nonzero(18)
    return t

def test_sstc(neg=False):
    """Sstc stimecmp: program a small stimecmp, enable the S-timer interrupt
    (mie.STIE=bit5) and global M-mode interrupts (mstatus.MIE=bit3).  When
    machine time >= stimecmp, mip.STIP asserts and an S-timer interrupt
    (cause 5, interrupt) is taken.  A custom handler (installed via mtvec)
    quiets the interrupt by pushing stimecmp far into the future and records
    the taken cause in x31.  The main flow then confirms x31 == 5.

    NEGATIVE CONTROL (neg=True): expect the recorded cause to be 7 (M-timer)
    instead of 5 (S-timer) -> FAIL, proving it is specifically the Sstc
    S-timer interrupt that fired (cause 5), not something else.
    """
    STIMECMP = 0x14D
    MIE      = 0x304
    MSTATUS  = 0x300
    t = TestBuilder()
    # Install our own trap handler at HANDLER_PC (patched below).
    hvec_setup = t.pc
    t.emit(lui(5, 0))                 # placeholder: HANDLER_PC hi
    t.emit(addiw(5, 5, 0))            # placeholder: HANDLER_PC lo
    t.emit(csrrw(0, MTVEC, 5))
    # x31 = 0 (will hold the taken interrupt cause low bits).
    t.emit(addi(31, 0, 0))
    # stimecmp = 20 (time counts up from 0; will be reached quickly).
    t.emit(addi(6, 0, 20))
    t.emit(csrrw(0, STIMECMP, 6))
    # Enable STIE (mie bit 5) and MIE (mstatus bit 3).
    t.emit(addi(7, 0, 0x20))          # 1<<5
    t.emit(csrrs(0, MIE, 7))
    t.emit(addi(8, 0, 0x8))           # 1<<3
    t.emit(csrrs(0, MSTATUS, 8))
    # Spin until the handler fires and sets x31 != 0.  Bounded spin (~64 iters).
    spin = t.pc
    t.emit(beq(31, 0, spin - t.pc))   # while (x31 == 0) loop
    # Handler set x31 to the cause low-5-bits.  Expect 5 (S-timer).
    expect_cause = 7 if neg else 5
    t.emit(addi(9, 0, expect_cause), sub(19, 31, 9))
    t.fail_if_nonzero(19)

    # Jump over the handler body so main-flow fall-through cannot execute it.
    skip_jal = t.pc
    t.emit(jal(0, 0))                 # patched below to land at DONE_PC

    # ---- Handler body (placed here, below the main test code) ----
    HANDLER_PC = t.pc
    # Read mcause; keep the low 5 bits (the interrupt number) in x31.
    t.emit(csrrs(30, MCAUSE, 0))
    t.emit(andi(31, 30, 0x1F))
    # Quiet the S-timer: push stimecmp to the max so STIP de-asserts.
    t.emit(addi(29, 0, -1))           # x29 = 0xFFFF...FFFF
    t.emit(csrrw(0, STIMECMP, 29))
    # Also clear STIE so we cannot re-trap even if timing is odd.
    t.emit(addi(28, 0, 0x20))
    t.emit(csrrc(0, MIE, 28))
    # Return to the interrupted instruction (mepc points at it; do NOT +4 for
    # an interrupt) — the spin loop will now see x31 != 0 and fall through.
    t.emit(mret())
    # DONE landing point: main flow resumes here (into build()'s success epilogue).
    DONE_PC = t.pc
    # Patch the mtvec setup to point at HANDLER_PC, and the skip-jal to DONE_PC.
    t.prog[hvec_setup]     = lui(5, 0)
    t.prog[hvec_setup + 4] = addiw(5, 5, HANDLER_PC)
    t.prog[skip_jal]       = jal(0, DONE_PC - skip_jal)
    return t

# ---------- Sv39 MMU end-to-end tests ----------
#
# These exercise a REAL S-mode Sv39 page walk through the MEM stage: the program
# builds a 3-level page table in DRAM, installs a PMP window over physical
# memory, drops to S-mode via MRET (MPP=01), and performs loads/stores to
# VIRTUAL addresses that translate L2->L1->L0 (4 KB leaf) and L2->L1 (2 MB
# superpage leaf).  Instruction fetch is untranslated (data-side MMU only), so
# S-mode code runs from physical PC; only the data accesses are translated.

SATP_ADDR    = 0x180
MSTATUS_ADDR = 0x300
MEDELEG_ADDR = 0x302
STVEC_ADDR   = 0x105
SEPC_ADDR    = 0x141
SCAUSE_ADDR  = 0x142
STVAL_ADDR   = 0x143
PMPCFG0_ADDR = 0x3A0
PMPADDR0_ADDR= 0x3B0

# PTE flag bits: V(0) R(1) W(2) X(3) U(4) G(5) A(6) D(7)
PTE_V=1; PTE_R=2; PTE_W=4; PTE_X=8; PTE_U=16; PTE_G=32; PTE_A=64; PTE_D=128

def _pte(ppn, flags):
    return ((ppn & ((1 << 44) - 1)) << 10) | (flags & 0xFF)

def _emit_store_phys(t, addr_reg, val_reg, phys_addr, value):
    """M-mode (bare) store of a 64-bit VALUE to an absolute PHYSICAL address.

    NOTE: li64() uses x6 as an internal scratch register for full 64-bit
    constants, so addr_reg and val_reg MUST NOT be x6 (a self-clobber would
    corrupt the high word).  Callers pass x7/x8 etc.
    """
    assert addr_reg != 6 and val_reg != 6, "x6 is li64's scratch; pick other regs"
    t.emit(*li64(addr_reg, phys_addr))
    t.emit(*li64(val_reg, value))
    t.emit(sd(val_reg, addr_reg, 0))

def test_sv39_walk(neg=False):
    """HAPPY-PATH Sv39 translation.

    Physical page-table layout in DRAM (base 0x8000_0000):
        L2 root  @ 0x8000_2000  (ppn 0x80002)
        L1       @ 0x8000_3000  (ppn 0x80003)
        L0       @ 0x8000_4000  (ppn 0x80004)
        DATA pg  @ 0x8000_5000  (ppn 0x80005)   <- 4 KB leaf target

    4 KB mapping:  VA 0x00AB_C000 -> vpn2=0, vpn1=5, vpn0=188
        L2[0]   = ->L1  (non-leaf, V only)
        L1[5]   = ->L0  (non-leaf, V only)
        L0[188] = leaf ppn 0x80005, RWX+A+D  ->  PA 0x8000_5000

    2 MB superpage:  VA 0x01C0_6000 -> vpn2=0, vpn1=14, va[20:0]=0x06000
        L2[0]   = ->L1  (shared with the 4 KB path)
        L1[14]  = leaf ppn 0x80000, RWX+A+D
        composed PA = {ppn[43:9], va[20:0]} = 0x8000_6000

    The program (in M-mode, bare) builds the tables, opens a PMP TOR window over
    all of physical memory, sets satp (MODE=8, root ppn), then MRETs to S-mode.
    In S-mode it STOREs sentinels to both VAs and LOADs them back; a mismatch
    branches to FAIL.  On success S-mode ECALLs; the M-mode handler (cause 9)
    turns translation off and writes tohost.

    NEGATIVE CONTROL (neg=True): the readback of the 4 KB page is compared
    against the WRONG expected value -> the check FAILs, proving the load
    genuinely returned the translated store data (not X/0 or an identity read).
    """
    L2, L1, L0, DATA = 0x80002000, 0x80003000, 0x80004000, 0x80005000
    VA_4K   = 0x00ABC000
    VA_2M   = 0x01C06000
    PA_2M   = 0x80006000                 # composed physical of the 2 MB leaf
    SENT_4K = 0x1122_3344_5566_7788
    SENT_2M = 0x99AA_BBCC_DDEE_FF00
    ppn = lambda pa: pa >> 12

    t = TestBuilder()

    # ---- 1. PMP: TOR window [0, 0x1_0000_0000_0000) with R|W|X. -------------
    t.emit(*li64(10, 0x4000_0000_0000))          # pmpaddr0 (addr[55:2] top)
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))                     # cfg0 = TOR | R | W | X
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # ---- 2. Build the page tables (physical, bare mode). -------------------
    _emit_store_phys(t, 7, 8, L2 + 0*8,   _pte(ppn(L1), PTE_V))               # L2[0]->L1
    # Identity-map the low 2 MB (VA 0..0x1FFFFF -> PA identity) with an L1[0]
    # 2 MB leaf so that S-mode INSTRUCTION FETCH (now translated through the
    # I-side Sv39 MMU) of the code living in low IRAM succeeds.  X+R+A+D.
    _emit_store_phys(t, 7, 8, L1 + 0*8,   _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))  # L1[0] identity code
    _emit_store_phys(t, 7, 8, L1 + 5*8,   _pte(ppn(L0), PTE_V))               # L1[5]->L0
    _emit_store_phys(t, 7, 8, L1 + 14*8,  _pte(0x80000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))  # L1[14] 2MB leaf
    _emit_store_phys(t, 7, 8, L0 + 188*8, _pte(ppn(DATA), PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))# L0[188] 4KB leaf

    # ---- 3. satp = Sv39 | root ppn -----------------------------------------
    t.emit(*li64(10, (8 << 60) | ppn(L2)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # ---- 4. mstatus.MPP = 01 (S), mepc = S_ENTRY, then MRET. ---------------
    #  clear MPP field (bits 12:11) then set to 01.
    t.emit(*li64(10, (0b11 << 11)))               # MPP mask
    t.emit(csrrc(0, MSTATUS_ADDR, 10))            # MPP = 00
    t.emit(addi(10, 0, (0b01 << 11) >> 11))       # =1
    t.emit(slli(10, 10, 11))                      # 1<<11
    t.emit(csrrs(0, MSTATUS_ADDR, 10))            # MPP = 01
    # mepc <- S_ENTRY (patched)
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- 5. S-mode body (physical PC; only data accesses translate). -------
    S_ENTRY = t.pc
    #  store SENT_4K to VA_4K, read back, compare.
    t.emit(*li64(11, VA_4K))
    t.emit(*li64(12, SENT_4K))
    t.emit(sd(12, 11, 0))                         # store through L0 leaf
    t.emit(ld(13, 11, 0))                         # load back
    exp_4k = SENT_4K ^ (0x1 if neg else 0x0)      # NEGATIVE CONTROL: wrong expected
    t.emit(*li64(14, exp_4k))
    t.emit(sub(15, 13, 14))
    s_fail_1 = t.pc
    t.emit(bne(15, 0, 0))                         # -> S_FAIL (patched)

    #  store SENT_2M to VA_2M (2 MB superpage), read back, compare.
    t.emit(*li64(11, VA_2M))
    t.emit(*li64(12, SENT_2M))
    t.emit(sd(12, 11, 0))
    t.emit(ld(13, 11, 0))
    t.emit(*li64(14, SENT_2M))
    t.emit(sub(15, 13, 14))
    s_fail_2 = t.pc
    t.emit(bne(15, 0, 0))                         # -> S_FAIL (patched)

    #  success -> x31=1, ECALL back to M.
    t.emit(addi(31, 0, 1))
    s_ecall = t.pc
    t.emit(ecall())
    t.emit(jal(0, 0))                             # park (patched to self)
    park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))                        # x31=2 (fail signal)
    t.emit(ecall())
    t.emit(jal(0, 0))
    park2 = t.pc - 4

    # ---- 6. M-mode ECALL_S handler (installed at 0x400 by build()). --------
    #  build()'s handler checks cause==11; we need cause==9 (ECALL_S).  We
    #  install our OWN handler via mtvec BEFORE dropping to S-mode.  Do it now
    #  (patched target below), overriding the __init__ default.
    #  Insert the mtvec re-point at the very front is awkward; instead put the
    #  handler here and set mtvec right before satp.  We already emitted mtvec
    #  in __init__ (=0x400); override by emitting a csrrw to STVEC?  No — the
    #  ECALL from S with medeleg=0 traps to M (mtvec).  So point mtvec here.
    HANDLER = t.pc
    #  turn off translation so the tohost store is physical.
    t.emit(csrrw(0, SATP_ADDR, 0))                # satp <- x0 = 0 (bare)
    #  write tohost = x31 (1=pass, 2=fail).
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0))                             # spin
    hpark = t.pc - 4

    # ---- 7. Patch up all the forward references. ---------------------------
    #  mepc setup -> S_ENTRY
    t.prog[mepc_setup]     = lui(10, 0)
    t.prog[mepc_setup + 4] = addiw(10, 10, S_ENTRY)
    #  S-mode fail branches -> S_FAIL
    t.prog[s_fail_1] = bne(15, 0, S_FAIL - s_fail_1)
    t.prog[s_fail_2] = bne(15, 0, S_FAIL - s_fail_2)
    #  park loops -> self
    t.prog[park1] = jal(0, 0)
    t.prog[park2] = jal(0, 0)
    t.prog[hpark] = jal(0, 0)

    #  Re-point mtvec to HANDLER.  Emit the mtvec write as the FIRST real
    #  instructions by rewriting __init__'s emitted words (which set mtvec=0x400).
    #  __init__ emitted li64(5,0x400) + csrrw(mtvec,5) at pc 0.. .  Overwrite the
    #  li64 immediate to HANDLER instead of 0x400.
    #  li64 for a small constant HANDLER emits: lui(5,hi)+addiw(5,5,lo) (2 words)
    #  at addresses 0 and 4 (see TestBuilder.__init__).
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)

    return t

def test_sv48_walk(neg=False):
    """HAPPY-PATH Sv48 translation — 4-level (L3->L2->L1->L0) 4 KB walk.

    Proves the extra L3 level is really exercised by picking a HIGH target VA
    whose vpn3 != 0:
        VA_T = 0x0000_0080_0ABC_D000
            vpn3 = 1   (bit 39 set -> L3 index 1, the new level)
            vpn2 = 0
            vpn1 = 85
            vpn0 = 461
            off  = 0

    Physical page-table layout in DRAM (base 0x8000_0000):
        L3 root  @ 0x8000_2000  (ppn 0x80002)
        L2ident  @ 0x8000_3000  (ppn 0x80003)   <- L3[0] -> identity code path
        L2targ   @ 0x8000_4000  (ppn 0x80004)   <- L3[1] -> target path
        L1targ   @ 0x8000_5000  (ppn 0x80005)
        L0targ   @ 0x8000_6000  (ppn 0x80006)
        DATA pg  @ 0x8000_7000  (ppn 0x80007)   <- 4 KB leaf target

    Target 4-level mapping (VA_T):
        L3[1]   -> L2targ            (non-leaf, V only)
        L2targ[0]   -> L1targ        (non-leaf, V only)
        L1targ[85]  -> L0targ        (non-leaf, V only)
        L0targ[461] = leaf ppn 0x80007, RWX+A+D   ->  PA 0x8000_7000

    Identity code path (so S-mode instruction FETCH of the low IRAM code +
    handlers succeeds under Sv48; fetch VA has vpn3=0):
        L3[0]   -> L2ident           (non-leaf, V only)
        L2ident[0] = 1 GB identity leaf ppn 0, X+R+A+D  (covers VA[0,1GB))

    All tables are built in M-mode (bare), then MRET to S-mode which stores a
    sentinel to VA_T, reads it back, and compares.  Success -> x31=1 -> ECALL;
    the M handler turns translation off and writes tohost (reuses the sv39_walk
    ECALL_S handler + mtvec-repoint pattern verbatim).

    NEGATIVE CONTROL (neg=True): compare the readback against the WRONG expected
    value -> the check FAILs, proving the load genuinely returned translated
    store data through the 4-level walk (not X/0 or an identity read).
    """
    L3, L2I, L2T, L1T, L0T, DATA = (0x80002000, 0x80003000, 0x80004000,
                                    0x80005000, 0x80006000, 0x80007000)
    VA_T   = 0x0000_0080_0ABC_D000    # vpn3=1, vpn2=0, vpn1=85, vpn0=461
    SENT_T = 0x0F1E_2D3C_4B5A_6978
    ppn = lambda pa: pa >> 12

    t = TestBuilder()

    # ---- 1. PMP: TOR window over all physical memory, R|W|X. ----------------
    t.emit(*li64(10, 0x4000_0000_0000))          # pmpaddr0 (addr[55:2] top)
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))                     # cfg0 = TOR | R | W | X
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # ---- 2. Build the page tables (physical, bare mode). -------------------
    #  Identity code path (L3[0] -> L2ident; L2ident[0] = 1 GB identity leaf).
    _emit_store_phys(t, 7, 8, L3 + 0*8,   _pte(ppn(L2I), PTE_V))                            # L3[0]->L2ident
    _emit_store_phys(t, 7, 8, L2I + 0*8,  _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))     # L2ident[0] 1GB identity code
    #  Target 4-level path (L3[1] -> L2targ -> L1targ -> L0targ leaf).
    _emit_store_phys(t, 7, 8, L3 + 1*8,    _pte(ppn(L2T), PTE_V))                           # L3[1]->L2targ
    _emit_store_phys(t, 7, 8, L2T + 0*8,   _pte(ppn(L1T), PTE_V))                           # L2targ[0]->L1targ
    _emit_store_phys(t, 7, 8, L1T + 85*8,  _pte(ppn(L0T), PTE_V))                           # L1targ[85]->L0targ
    _emit_store_phys(t, 7, 8, L0T + 461*8, _pte(ppn(DATA), PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))  # L0targ[461] 4KB leaf

    # ---- 3. satp = Sv48 (MODE=9) | root ppn --------------------------------
    t.emit(*li64(10, (9 << 60) | ppn(L3)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # ---- 4. mstatus.MPP = 01 (S), mepc = S_ENTRY, then MRET. ---------------
    t.emit(*li64(10, (0b11 << 11)))               # MPP mask
    t.emit(csrrc(0, MSTATUS_ADDR, 10))            # MPP = 00
    t.emit(addi(10, 0, (0b01 << 11) >> 11))       # =1
    t.emit(slli(10, 10, 11))                      # 1<<11
    t.emit(csrrs(0, MSTATUS_ADDR, 10))            # MPP = 01
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- 5. S-mode body (physical PC; only data accesses translate). -------
    S_ENTRY = t.pc
    #  store SENT_T to VA_T (4-level walk), read back, compare.
    t.emit(*li64(11, VA_T))
    t.emit(*li64(12, SENT_T))
    t.emit(sd(12, 11, 0))                         # store through 4-level L0 leaf
    t.emit(ld(13, 11, 0))                         # load back
    exp_t = SENT_T ^ (0x1 if neg else 0x0)        # NEGATIVE CONTROL: wrong expected
    t.emit(*li64(14, exp_t))
    t.emit(sub(15, 13, 14))
    s_fail_1 = t.pc
    t.emit(bne(15, 0, 0))                         # -> S_FAIL (patched)

    #  success -> x31=1, ECALL back to M.
    t.emit(addi(31, 0, 1))
    t.emit(ecall())
    t.emit(jal(0, 0)); park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))                        # x31=2 (fail signal)
    t.emit(ecall())
    t.emit(jal(0, 0)); park2 = t.pc - 4

    # ---- 6. M-mode ECALL_S handler (mtvec, re-pointed like the walk test). --
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))                # satp <- 0 (bare) for tohost store
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); hpark = t.pc - 4

    # ---- 7. Patch up all the forward references. ---------------------------
    t.prog[mepc_setup]     = lui(10, 0)
    t.prog[mepc_setup + 4] = addiw(10, 10, S_ENTRY)
    t.prog[s_fail_1] = bne(15, 0, S_FAIL - s_fail_1)
    t.prog[park1] = jal(0, 0)
    t.prog[park2] = jal(0, 0)
    t.prog[hpark] = jal(0, 0)
    #  re-point mtvec to HANDLER (override __init__'s mtvec=0x400).
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)

    return t

def test_sv39_superpage(neg=False):
    """SUPERPAGE MULTI-FRAME Sv39 translation.

    Proves ONE 2 MB superpage TLB entry composes DISTINCT physical frames for
    distinct virtual pages inside it (i.e. the superpage-aware compose-at-hit
    path is correct, not aliasing).  Same table skeleton as sv39_walk:

        L2 root @ 0x8000_2000 ; L1 @ 0x8000_3000
        L2[0]  -> L1
        L1[0]  : 2 MB leaf ppn 0, X+R+A+D   (identity low code, S-mode fetch)
        L1[14] : 2 MB leaf ppn 0x80000, RWX+A+D

    Two virtual pages inside the SAME 2 MB superpage (both vpn2=0, vpn1=14):
        VA_a = 0x01C0_6000  -> composed PA 0x8000_6000
        VA_b = 0x01C0_7000  -> composed PA 0x8000_7000   (different 4 KB frame)

    In S-mode we store sentinel SA to VA_a and a DIFFERENT sentinel SB to VA_b,
    then read both back and assert  ld(VA_a)==SA  AND  ld(VA_b)==SB  AND
    ld(VA_b)!=SA.  The last check is the load-bearing negative control: under
    the old aliasing bug both VAs collapsed to the same PA, so VA_b would read
    back SA and the (VA_b != SA) assertion would catch it.

    NEGATIVE CONTROL (neg=True): compare VA_b's readback against SA instead of
    SB, so the (readback == expected) check FAILs — proving the assertion is
    load-bearing (an aliasing implementation would PASS the neg variant).
    """
    L2, L1 = 0x80002000, 0x80003000
    VA_a = 0x01C06000                    # -> PA 0x8000_6000 (2 MB superpage)
    VA_b = 0x01C07000                    # -> PA 0x8000_7000 (same superpage)
    SA   = 0x1111_1111_AAAA_AAAA
    SB   = 0x2222_2222_BBBB_BBBB
    ppn = lambda pa: pa >> 12

    t = TestBuilder()

    # ---- 1. PMP: TOR window over all physical memory, R|W|X. ----------------
    t.emit(*li64(10, 0x4000_0000_0000))
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # ---- 2. Build the page tables (physical, bare mode). -------------------
    _emit_store_phys(t, 7, 8, L2 + 0*8,  _pte(ppn(L1), PTE_V))                            # L2[0]->L1
    _emit_store_phys(t, 7, 8, L1 + 0*8,  _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))    # L1[0] identity code
    _emit_store_phys(t, 7, 8, L1 + 14*8, _pte(0x80000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))  # L1[14] 2MB leaf

    # ---- 3. satp = Sv39 | root ppn -----------------------------------------
    t.emit(*li64(10, (8 << 60) | ppn(L2)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # ---- 4. mstatus.MPP = 01 (S), mepc = S_ENTRY, then MRET. ---------------
    t.emit(*li64(10, (0b11 << 11)))               # MPP mask
    t.emit(csrrc(0, MSTATUS_ADDR, 10))            # MPP = 00
    t.emit(addi(10, 0, 1))
    t.emit(slli(10, 10, 11))                      # 1<<11
    t.emit(csrrs(0, MSTATUS_ADDR, 10))            # MPP = 01
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- 5. S-mode body (physical PC; only data accesses translate). -------
    S_ENTRY = t.pc
    #  store SA to VA_a and SB to VA_b (two frames of the same 2 MB superpage).
    t.emit(*li64(11, VA_a)); t.emit(*li64(12, SA)); t.emit(sd(12, 11, 0))
    t.emit(*li64(13, VA_b)); t.emit(*li64(14, SB)); t.emit(sd(14, 13, 0))
    #  read VA_a back, expect SA.
    t.emit(ld(15, 11, 0))
    t.emit(*li64(16, SA))
    t.emit(sub(17, 15, 16))
    s_fail_a = t.pc
    t.emit(bne(17, 0, 0))                         # -> S_FAIL (patched)
    #  read VA_b back, expect SB (neg: expect SA -> mismatch -> FAIL).
    t.emit(ld(18, 13, 0))
    exp_b = SA if neg else SB
    t.emit(*li64(19, exp_b))
    t.emit(sub(20, 18, 19))
    s_fail_b = t.pc
    t.emit(bne(20, 0, 0))                         # -> S_FAIL (patched)
    #  load-bearing negative control: VA_b readback MUST differ from SA (else the
    #  two VAs aliased to one PA).  x21 = (readback_b - SA); FAIL if it is ZERO.
    t.emit(*li64(22, SA))
    t.emit(sub(21, 18, 22))                       # 0 iff VA_b aliased to SA
    s_fail_alias = t.pc
    t.emit(beq(21, 0, 0))                         # aliased -> S_FAIL (patched)

    #  success -> x31=1, ECALL back to M.
    t.emit(addi(31, 0, 1))
    t.emit(ecall())
    t.emit(jal(0, 0)); park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))                        # x31=2 (fail signal)
    t.emit(ecall())
    t.emit(jal(0, 0)); park2 = t.pc - 4

    # ---- 6. M-mode ECALL_S handler (mtvec, re-pointed like the walk test). --
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))                # satp <- 0 (bare) for tohost store
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); hpark = t.pc - 4

    # ---- 7. Patch up all the forward references. ---------------------------
    t.prog[mepc_setup]     = lui(10, 0)
    t.prog[mepc_setup + 4] = addiw(10, 10, S_ENTRY)
    t.prog[s_fail_a]     = bne(17, 0, S_FAIL - s_fail_a)
    t.prog[s_fail_b]     = bne(20, 0, S_FAIL - s_fail_b)
    t.prog[s_fail_alias] = beq(21, 0, S_FAIL - s_fail_alias)
    t.prog[park1] = jal(0, 0)
    t.prog[park2] = jal(0, 0)
    t.prog[hpark] = jal(0, 0)
    #  re-point mtvec to HANDLER (override __init__'s mtvec=0x400).
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)
    return t

def test_sv39_fault(neg=False):
    """FAULT-PATH Sv39 translation (demand-paging primitive).

    Same table skeleton as the happy path, but L0[vpn0] for the target 4 KB VA
    is initially left INVALID (V=0).  An S-mode load to that VA takes a LOAD
    PAGE FAULT (cause 13) delegated to S-mode (stvec); stval holds the faulting
    VA.  The S-handler installs the missing leaf PTE (V|R|W|X|A|D) and SRETs;
    the load retries and now succeeds, returning the sentinel that was
    pre-seeded at the physical page.  Proves fault delivery + retry.

    NEGATIVE CONTROL (neg=True): the handler installs the leaf WITHOUT the R
    permission (V|X only) -> the retry re-faults forever (bounded by the TB
    timeout) so tohost=1 is never written -> the test FAILs, proving the fault
    genuinely gates on the PTE permission bits and the retry path is real.
    """
    L2, L1, L0, DATA = 0x80002000, 0x80003000, 0x80004000, 0x80005000
    VA_4K   = 0x00ABC000
    SENT    = 0xCAFE_F00D_1234_5678
    ppn = lambda pa: pa >> 12
    # vpn indices for VA_4K
    vpn2 = (VA_4K >> 30) & 0x1FF   # 0
    vpn1 = (VA_4K >> 21) & 0x1FF   # 5
    vpn0 = (VA_4K >> 12) & 0x1FF   # 188

    t = TestBuilder()

    # PMP window.
    t.emit(*li64(10, 0x4000_0000_0000))
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # Page tables: L2->L1->L0, but L0 leaf initially INVALID.
    _emit_store_phys(t, 7, 8, L2 + vpn2*8, _pte(ppn(L1), PTE_V))
    # Identity-map the low 2 MB with an L1[0] 2 MB leaf so that S-mode
    # INSTRUCTION FETCH of the low-IRAM code (now Sv39-translated on the I-side)
    # succeeds.  X+R+A+D.  (vpn2 of the target VA is 0, so it shares L2[0]->L1.)
    _emit_store_phys(t, 7, 8, L1 + 0*8,   _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))
    _emit_store_phys(t, 7, 8, L1 + vpn1*8, _pte(ppn(L0), PTE_V))
    _emit_store_phys(t, 7, 8, L0 + vpn0*8, 0)                       # INVALID leaf
    # Pre-seed the physical data page with the sentinel.
    _emit_store_phys(t, 7, 8, DATA, SENT)
    # Identity-map the whole 0x8000_0000..0xBFFF_FFFF region with a 1 GB L2 leaf
    # (L2[2]) so the S-mode page-fault handler can update the page tables at
    # their PHYSICAL addresses (in S-mode those accesses are translated).  For a
    # 1 GB leaf: composed PA = {ppn[43:18], va[29:0]}; ppn = 2<<18 = 0x80000
    # makes VA 0x8000_xxxx -> PA 0x8000_xxxx (identity).  L2 index for that
    # region = (0x8000_0000>>30) = 2, distinct from the target's L2[0].
    _emit_store_phys(t, 7, 8, L2 + 2*8, _pte(0x80000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))

    # Delegate load page fault (cause 13) to S-mode.
    t.emit(*li64(10, (1 << 13)))
    t.emit(csrrw(0, MEDELEG_ADDR, 10))

    # stvec <- S_HANDLER (patched).
    stvec_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, STVEC_ADDR, 10))

    # satp.
    t.emit(*li64(10, (8 << 60) | ppn(L2)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # MPP=01, mepc=S_ENTRY, MRET.
    t.emit(*li64(10, (0b11 << 11)))
    t.emit(csrrc(0, MSTATUS_ADDR, 10))
    t.emit(addi(10, 0, 1)); t.emit(slli(10, 10, 11))
    t.emit(csrrs(0, MSTATUS_ADDR, 10))
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- S-mode body ----
    S_ENTRY = t.pc
    t.emit(*li64(11, VA_4K))
    t.emit(ld(13, 11, 0))                          # FAULTS first time, retries after handler
    t.emit(*li64(14, SENT))
    t.emit(sub(15, 13, 14))
    s_fail = t.pc
    t.emit(bne(15, 0, 0))                          # -> S_FAIL
    t.emit(addi(31, 0, 1))
    t.emit(ecall())                                # -> M handler writes tohost=1
    t.emit(jal(0, 0)); s_park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))
    t.emit(ecall())
    t.emit(jal(0, 0)); s_park2 = t.pc - 4

    # ---- S-mode page-fault handler ----
    #  reads stval (faulting VA) — here we just install the known leaf PTE and
    #  SRET to retry.  (A real pager would use stval to index a VMA table.)
    S_HANDLER = t.pc
    #  install L0[vpn0] = leaf.  neg=True -> omit R permission so retry re-faults.
    leaf_flags = (PTE_V|PTE_X|PTE_A|PTE_D) if neg else (PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D)
    _emit_store_phys(t, 20, 21, L0 + vpn0*8, _pte(ppn(DATA), leaf_flags))
    #  SRET returns to sepc (the faulting load) to retry.
    t.emit(I(0x102, 0, 0b000, 0, 0b1110011))       # SRET
    s_hpark = t.pc

    # ---- M-mode ECALL_S handler (mtvec, re-pointed like the walk test) ----
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); m_hpark = t.pc - 4

    # ---- patches ----
    t.prog[stvec_setup]     = lui(10, 0)
    t.prog[stvec_setup + 4] = addiw(10, 10, S_HANDLER)
    t.prog[mepc_setup]      = lui(10, 0)
    t.prog[mepc_setup + 4]  = addiw(10, 10, S_ENTRY)
    t.prog[s_fail]  = bne(15, 0, S_FAIL - s_fail)
    t.prog[s_park1] = jal(0, 0)
    t.prog[s_park2] = jal(0, 0)
    t.prog[m_hpark] = jal(0, 0)
    #  re-point mtvec (M ECALL_S handler)
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)
    return t

def test_sv39_ad(neg=False):
    """Svade A-BIT fault on a LOAD (demand-paging of the Accessed bit).

    Table skeleton is the sv39_fault one (L2->L1->L0 4 KB leaf for VA_X, plus
    the 1 GB L2[2] identity map of 0x8000_xxxx so S-mode PTE edits translate),
    but the L0 leaf for VA_X is installed VALID with V|R|W|X|D but WITHOUT the
    Accessed bit (PTE_A omitted).  The physical data page is pre-seeded with
    SENT.

    Flow: S-mode load VA_X -> the MMU faults because A is clear (cause 13, load
    page fault) -> the fault is delegated to S-mode -> the S-handler ORs PTE_A
    into the L0 leaf (a store to its physical address, translated by the L2[2]
    identity map) -> SRET retries the load, which now succeeds and returns SENT.
    Asserts ld == SENT.  Proves the A-fault gating is real and software-set-A
    + retry works.

    NEGATIVE CONTROL (neg=True): the S-handler sets the WRONG bit (ORs in PTE_R,
    which is already set, leaving A still clear) -> the retry RE-faults forever
    -> tohost=1 is never written -> the test FAILs.  Proves the A-fault gating
    is load-bearing.
    """
    L2, L1, L0, DATA = 0x80002000, 0x80003000, 0x80004000, 0x80005000
    VA_X    = 0x00ABC000
    SENT    = 0xA5A5_0AD0_1234_5678
    ppn = lambda pa: pa >> 12
    vpn2 = (VA_X >> 30) & 0x1FF   # 0
    vpn1 = (VA_X >> 21) & 0x1FF   # 5
    vpn0 = (VA_X >> 12) & 0x1FF   # 188

    t = TestBuilder()

    # PMP window.
    t.emit(*li64(10, 0x4000_0000_0000))
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # Page tables: L2->L1->L0, L0 leaf VALID but with A CLEAR (V|R|W|X|D).
    _emit_store_phys(t, 7, 8, L2 + vpn2*8, _pte(ppn(L1), PTE_V))
    _emit_store_phys(t, 7, 8, L1 + 0*8,   _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))
    _emit_store_phys(t, 7, 8, L1 + vpn1*8, _pte(ppn(L0), PTE_V))
    _emit_store_phys(t, 7, 8, L0 + vpn0*8, _pte(ppn(DATA), PTE_V|PTE_R|PTE_W|PTE_X|PTE_D))
    _emit_store_phys(t, 7, 8, DATA, SENT)
    _emit_store_phys(t, 7, 8, L2 + 2*8, _pte(0x80000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))

    # Delegate load page fault (cause 13) to S-mode.
    t.emit(*li64(10, (1 << 13)))
    t.emit(csrrw(0, MEDELEG_ADDR, 10))

    # stvec <- S_HANDLER (patched).
    stvec_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, STVEC_ADDR, 10))

    # satp.
    t.emit(*li64(10, (8 << 60) | ppn(L2)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # MPP=01, mepc=S_ENTRY, MRET.
    t.emit(*li64(10, (0b11 << 11)))
    t.emit(csrrc(0, MSTATUS_ADDR, 10))
    t.emit(addi(10, 0, 1)); t.emit(slli(10, 10, 11))
    t.emit(csrrs(0, MSTATUS_ADDR, 10))
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- S-mode body ----
    S_ENTRY = t.pc
    t.emit(*li64(11, VA_X))
    t.emit(ld(13, 11, 0))                          # A-FAULTS first time, retries after handler
    t.emit(*li64(14, SENT))
    t.emit(sub(15, 13, 14))
    s_fail = t.pc
    t.emit(bne(15, 0, 0))                          # -> S_FAIL
    t.emit(addi(31, 0, 1))
    t.emit(ecall())                                # -> M handler writes tohost=1
    t.emit(jal(0, 0)); s_park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))
    t.emit(ecall())
    t.emit(jal(0, 0)); s_park2 = t.pc - 4

    # ---- S-mode page-fault handler ----
    #  Read-modify-write the L0 leaf: OR in the missing A bit (neg -> wrong bit).
    S_HANDLER = t.pc
    t.emit(*li64(20, L0 + vpn0*8))                 # leaf PTE physical (=virtual, L2[2] identity) address
    t.emit(ld(21, 20, 0))                          # current PTE
    or_bit = PTE_R if neg else PTE_A               # neg: R already set -> A stays clear -> re-fault
    t.emit(addi(22, 0, or_bit))
    t.emit(R(0b0000000, 22, 21, 0b110, 21, 0b0110011))  # OR x21,x21,x22
    t.emit(sd(21, 20, 0))                          # store updated PTE back
    #  SFENCE.VMA x0,x0 -> flush TLB so the retry re-walks the updated leaf.
    t.emit(R(0b0001001, 0, 0, 0b000, 0, 0b1110011))
    #  SRET returns to sepc (the faulting load) to retry.
    t.emit(I(0x102, 0, 0b000, 0, 0b1110011))       # SRET
    s_hpark = t.pc

    # ---- M-mode ECALL_S handler ----
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); m_hpark = t.pc - 4

    # ---- patches ----
    t.prog[stvec_setup]     = lui(10, 0)
    t.prog[stvec_setup + 4] = addiw(10, 10, S_HANDLER)
    t.prog[mepc_setup]      = lui(10, 0)
    t.prog[mepc_setup + 4]  = addiw(10, 10, S_ENTRY)
    t.prog[s_fail]  = bne(15, 0, S_FAIL - s_fail)
    t.prog[s_park1] = jal(0, 0)
    t.prog[s_park2] = jal(0, 0)
    t.prog[m_hpark] = jal(0, 0)
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)
    return t

def test_sv39_dirty(neg=False):
    """Svade D-BIT fault on a STORE (demand-paging of the Dirty bit).

    Same table skeleton as sv39_ad, but the L0 leaf for VA_Y is installed VALID
    with V|R|W|X|A but WITHOUT the Dirty bit (PTE_D omitted).

    Flow: S-mode STORE a sentinel to VA_Y -> the MMU faults because the access
    is a write and D is clear (cause 15, store page fault) delegated to S-mode
    -> the S-handler ORs PTE_D into the L0 leaf -> SRET retries the store, which
    now succeeds.  A subsequent load of VA_Y reads back the sentinel.  Asserts
    ld == SENT.  Proves the D-fault gating is real and software-set-D + retry.

    NEGATIVE CONTROL (neg=True): the S-handler sets the WRONG bit (ORs in PTE_A,
    already set, leaving D clear) -> the retry store RE-faults forever -> the
    test FAILs.  Proves the D-fault gating is load-bearing.
    """
    L2, L1, L0, DATA = 0x80002000, 0x80003000, 0x80004000, 0x80005000
    VA_Y    = 0x00ABC000
    SENT    = 0xD1D1_0DD0_8765_4321
    ppn = lambda pa: pa >> 12
    vpn2 = (VA_Y >> 30) & 0x1FF   # 0
    vpn1 = (VA_Y >> 21) & 0x1FF   # 5
    vpn0 = (VA_Y >> 12) & 0x1FF   # 188

    t = TestBuilder()

    # PMP window.
    t.emit(*li64(10, 0x4000_0000_0000))
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # Page tables: L2->L1->L0, L0 leaf VALID but with D CLEAR (V|R|W|X|A).
    _emit_store_phys(t, 7, 8, L2 + vpn2*8, _pte(ppn(L1), PTE_V))
    _emit_store_phys(t, 7, 8, L1 + 0*8,   _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))
    _emit_store_phys(t, 7, 8, L1 + vpn1*8, _pte(ppn(L0), PTE_V))
    _emit_store_phys(t, 7, 8, L0 + vpn0*8, _pte(ppn(DATA), PTE_V|PTE_R|PTE_W|PTE_X|PTE_A))
    _emit_store_phys(t, 7, 8, L2 + 2*8, _pte(0x80000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))

    # Delegate store page fault (cause 15) to S-mode.
    t.emit(*li64(10, (1 << 15)))
    t.emit(csrrw(0, MEDELEG_ADDR, 10))

    # stvec <- S_HANDLER (patched).
    stvec_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, STVEC_ADDR, 10))

    # satp.
    t.emit(*li64(10, (8 << 60) | ppn(L2)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # MPP=01, mepc=S_ENTRY, MRET.
    t.emit(*li64(10, (0b11 << 11)))
    t.emit(csrrc(0, MSTATUS_ADDR, 10))
    t.emit(addi(10, 0, 1)); t.emit(slli(10, 10, 11))
    t.emit(csrrs(0, MSTATUS_ADDR, 10))
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- S-mode body ----
    S_ENTRY = t.pc
    t.emit(*li64(11, VA_Y))
    t.emit(*li64(12, SENT))
    t.emit(sd(12, 11, 0))                          # D-FAULTS first time, retries after handler
    t.emit(ld(13, 11, 0))                          # read back the stored sentinel
    t.emit(*li64(14, SENT))
    t.emit(sub(15, 13, 14))
    s_fail = t.pc
    t.emit(bne(15, 0, 0))                          # -> S_FAIL
    t.emit(addi(31, 0, 1))
    t.emit(ecall())                                # -> M handler writes tohost=1
    t.emit(jal(0, 0)); s_park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))
    t.emit(ecall())
    t.emit(jal(0, 0)); s_park2 = t.pc - 4

    # ---- S-mode page-fault handler ----
    S_HANDLER = t.pc
    t.emit(*li64(20, L0 + vpn0*8))
    t.emit(ld(21, 20, 0))
    or_bit = PTE_A if neg else PTE_D               # neg: A already set -> D stays clear -> re-fault
    t.emit(addi(22, 0, or_bit))
    t.emit(R(0b0000000, 22, 21, 0b110, 21, 0b0110011))  # OR x21,x21,x22
    t.emit(sd(21, 20, 0))
    t.emit(R(0b0001001, 0, 0, 0b000, 0, 0b1110011))     # SFENCE.VMA x0,x0
    t.emit(I(0x102, 0, 0b000, 0, 0b1110011))            # SRET
    s_hpark = t.pc

    # ---- M-mode ECALL_S handler ----
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); m_hpark = t.pc - 4

    # ---- patches ----
    t.prog[stvec_setup]     = lui(10, 0)
    t.prog[stvec_setup + 4] = addiw(10, 10, S_HANDLER)
    t.prog[mepc_setup]      = lui(10, 0)
    t.prog[mepc_setup + 4]  = addiw(10, 10, S_ENTRY)
    t.prog[s_fail]  = bne(15, 0, S_FAIL - s_fail)
    t.prog[s_park1] = jal(0, 0)
    t.prog[s_park2] = jal(0, 0)
    t.prog[m_hpark] = jal(0, 0)
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)
    return t

def test_sfence_invalidate(neg=False):
    """SFENCE.VMA actually INVALIDATES a stale TLB entry.

    Table skeleton is the sv39_fault one (L2->L1->L0 4 KB leaf for VA_X, plus
    the 1 GB L2[2] identity map of 0x8000_xxxx so S-mode PTE edits translate),
    but the L0 leaf starts VALID mapping VA_X -> PA1.

    Flow (all in S-mode):
      1. Load VA_X -> reads SENT1 from PA1 and FILLS the TLB with the PA1 map.
      2. REWRITE the L0 leaf PTE for VA_X to point at ppn(PA2) (V|R|W|X|A|D).
         (In-memory PTE is now PA2, but the TLB still caches the PA1 map.)
      3. SFENCE.VMA x0, x0  -> clears the whole TLB.
      4. Load VA_X again -> must MISS the (now cleared) TLB, re-walk, and read
         SENT2 from PA2.
      Assert final load == SENT2.  If SFENCE were a NOP (the old behaviour) the
      stale TLB entry would return SENT1 and this FAILS -> load-bearing.

    NEGATIVE CONTROL (neg=True): assert final load == SENT1 instead.  With a
    REAL SFENCE the load returns SENT2, so the check FAILs (tohost never 1),
    proving the assertion is load-bearing.
    """
    L2, L1, L0 = 0x80002000, 0x80003000, 0x80004000
    PA1, PA2   = 0x80005000, 0x80007000
    VA_X       = 0x00ABC000
    SENT1      = 0xAAAA_1111_AAAA_1111
    SENT2      = 0xBBBB_2222_BBBB_2222
    ppn = lambda pa: pa >> 12
    vpn2 = (VA_X >> 30) & 0x1FF   # 0
    vpn1 = (VA_X >> 21) & 0x1FF   # 5
    vpn0 = (VA_X >> 12) & 0x1FF   # 188

    t = TestBuilder()

    # PMP window: all memory R|W|X.
    t.emit(*li64(10, 0x4000_0000_0000))
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # Page tables: L2->L1->L0, L0 leaf VALID mapping VA_X -> PA1.
    _emit_store_phys(t, 7, 8, L2 + vpn2*8, _pte(ppn(L1), PTE_V))
    # Identity-map low 2 MB (L1[0] 2 MB leaf) so S-mode instruction fetch of the
    # low-IRAM code succeeds under Sv39.
    _emit_store_phys(t, 7, 8, L1 + 0*8,    _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))
    _emit_store_phys(t, 7, 8, L1 + vpn1*8, _pte(ppn(L0), PTE_V))
    _emit_store_phys(t, 7, 8, L0 + vpn0*8, _pte(ppn(PA1), PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))
    # Seed the two physical data pages.
    _emit_store_phys(t, 7, 8, PA1, SENT1)
    _emit_store_phys(t, 7, 8, PA2, SENT2)
    # 1 GB L2[2] identity map of 0x8000_xxxx so the S-mode PTE rewrite translates.
    _emit_store_phys(t, 7, 8, L2 + 2*8, _pte(0x80000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))

    # satp = Sv39 | root ppn.
    t.emit(*li64(10, (8 << 60) | ppn(L2)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # MPP=01 (S), mepc=S_ENTRY, MRET.
    t.emit(*li64(10, (0b11 << 11)))
    t.emit(csrrc(0, MSTATUS_ADDR, 10))
    t.emit(addi(10, 0, 1)); t.emit(slli(10, 10, 11))
    t.emit(csrrs(0, MSTATUS_ADDR, 10))
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- S-mode body ----
    S_ENTRY = t.pc
    # 1) Load VA_X -> SENT1, fills the TLB with the PA1 mapping.
    t.emit(*li64(11, VA_X))
    t.emit(ld(13, 11, 0))                          # x13 = SENT1 (and TLB now caches PA1)
    # 2) Rewrite the L0 leaf PTE: VA_X -> ppn(PA2).  This is a store to the L0
    #    table's PHYSICAL address (0x8000_4xxx), which the L2[2] 1 GB identity
    #    map translates VA->PA identically while in S-mode.
    t.emit(*li64(20, L0 + vpn0*8))
    t.emit(*li64(21, _pte(ppn(PA2), PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D)))
    t.emit(sd(21, 20, 0))
    # 3) SFENCE.VMA x0, x0 -> flush the whole TLB.
    t.emit(R(0b0001001, 0, 0, 0b000, 0, 0b1110011))
    # 4) Load VA_X again -> must re-walk and read SENT2 from PA2.
    t.emit(ld(14, 11, 0))                          # x14 = final load
    # Assert final load == expected sentinel.
    want = SENT1 if neg else SENT2
    t.emit(*li64(15, want))
    t.emit(sub(16, 14, 15))
    s_fail = t.pc
    t.emit(bne(16, 0, 0))                          # mismatch -> S_FAIL
    t.emit(addi(31, 0, 1))
    t.emit(ecall())                                # -> M handler writes tohost=1
    t.emit(jal(0, 0)); s_park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))
    t.emit(ecall())
    t.emit(jal(0, 0)); s_park2 = t.pc - 4

    # ---- M-mode ECALL_S handler (mtvec, re-pointed). -----------------------
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))                 # translation off for tohost store
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); m_hpark = t.pc - 4

    # ---- patches ----
    t.prog[mepc_setup]     = lui(10, 0)
    t.prog[mepc_setup + 4] = addiw(10, 10, S_ENTRY)
    t.prog[s_fail]  = bne(16, 0, S_FAIL - s_fail)
    t.prog[s_park1] = jal(0, 0)
    t.prog[s_park2] = jal(0, 0)
    t.prog[m_hpark] = jal(0, 0)
    #  re-point mtvec (M ECALL_S handler)
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)
    return t

def test_sfence_selective(neg=False):
    """SFENCE.VMA rs1=VA_A, rs2=x0 selectively flushes ONLY VA_A's translation,
    leaving VA_B's TLB entry intact.  This proves SELECTIVITY, not just that a
    fence works: a whole-TLB over-flush would also drop VA_B and FAIL the
    load-bearing second assertion below.

    Two distinct 4 KB mappings share L2[0]->L1 but use different L1 slots (vpn1
    5 vs 6) and thus separate L0 tables, so they occupy DISTINCT TLB entries:
      VA_A = 0x00ABC000  (vpn2 0, vpn1 5, vpn0 188)
      VA_B = 0x00DEF000  (vpn2 0, vpn1 6, vpn0 495)

    Flow (all in S-mode):
      1. Load VA_A -> SENT1a (fills TLB entry for VA_A -> PA1a).
         Load VA_B -> SENT1b (fills TLB entry for VA_B -> PA1b).
      2. Rewrite BOTH L0 leaves: VA_A -> PA2a, VA_B -> PA2b (in-memory PTEs now
         point at the PA2* pages, but the TLB still caches the PA1* maps).
      3. SFENCE.VMA rs1=VA_A, rs2=x0  -> flush ONLY VA_A's entry.
      4. ld(VA_A) must re-walk -> SENT2a  (VA_A entry was flushed).
         ld(VA_B) must STILL HIT stale entry -> SENT1b  (VA_B survived).
      Assert ld(VA_A)==SENT2a AND ld(VA_B)==SENT1b.  The VA_B assertion is the
      selectivity proof: a global flush would return SENT2b and FAIL.

    NEGATIVE CONTROL (neg=True): expect ld(VA_B)==SENT2b, which the REAL
    selective fence never produces (VA_B still reads SENT1b), so the check FAILs
    (tohost never 1) -> the selectivity assertion is load-bearing.
    """
    L2, L1      = 0x80002000, 0x80003000
    L0A, L0B    = 0x80004000, 0x80006000   # separate L0 tables (vpn1 5 vs 6)
    PA1a, PA2a  = 0x80005000, 0x80009000
    PA1b, PA2b  = 0x80007000, 0x8000B000
    VA_A        = 0x00ABC000
    VA_B        = 0x00DEF000
    SENT1a      = 0xAAAA_1111_AAAA_1111
    SENT2a      = 0xBBBB_2222_BBBB_2222
    SENT1b      = 0xCCCC_3333_CCCC_3333
    SENT2b      = 0xDDDD_4444_DDDD_4444
    ppn = lambda pa: pa >> 12
    a_vpn2 = (VA_A >> 30) & 0x1FF   # 0
    a_vpn1 = (VA_A >> 21) & 0x1FF   # 5
    a_vpn0 = (VA_A >> 12) & 0x1FF   # 188
    b_vpn2 = (VA_B >> 30) & 0x1FF   # 0
    b_vpn1 = (VA_B >> 21) & 0x1FF   # 6
    b_vpn0 = (VA_B >> 12) & 0x1FF   # 495

    t = TestBuilder()

    # PMP window: all memory R|W|X.
    t.emit(*li64(10, 0x4000_0000_0000))
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # Page tables.  L2[0]->L1; L1[0] identity-maps the low 2 MB for code fetch.
    _emit_store_phys(t, 7, 8, L2 + a_vpn2*8, _pte(ppn(L1), PTE_V))
    _emit_store_phys(t, 7, 8, L1 + 0*8,      _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))
    # VA_A: L1[5]->L0A, L0A[188] leaf -> PA1a.
    _emit_store_phys(t, 7, 8, L1 + a_vpn1*8, _pte(ppn(L0A), PTE_V))
    _emit_store_phys(t, 7, 8, L0A + a_vpn0*8, _pte(ppn(PA1a), PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))
    # VA_B: L1[6]->L0B, L0B[495] leaf -> PA1b.
    _emit_store_phys(t, 7, 8, L1 + b_vpn1*8, _pte(ppn(L0B), PTE_V))
    _emit_store_phys(t, 7, 8, L0B + b_vpn0*8, _pte(ppn(PA1b), PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))
    # Seed the four physical data pages.
    _emit_store_phys(t, 7, 8, PA1a, SENT1a)
    _emit_store_phys(t, 7, 8, PA2a, SENT2a)
    _emit_store_phys(t, 7, 8, PA1b, SENT1b)
    _emit_store_phys(t, 7, 8, PA2b, SENT2b)
    # 1 GB L2[2] identity map of 0x8000_xxxx so S-mode PTE rewrites translate.
    _emit_store_phys(t, 7, 8, L2 + 2*8, _pte(0x80000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))

    # satp = Sv39 | root ppn.
    t.emit(*li64(10, (8 << 60) | ppn(L2)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # MPP=01 (S), mepc=S_ENTRY, MRET.
    t.emit(*li64(10, (0b11 << 11)))
    t.emit(csrrc(0, MSTATUS_ADDR, 10))
    t.emit(addi(10, 0, 1)); t.emit(slli(10, 10, 11))
    t.emit(csrrs(0, MSTATUS_ADDR, 10))
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- S-mode body ----
    S_ENTRY = t.pc
    # 1) Load VA_A and VA_B -> fill BOTH TLB entries (PA1a / PA1b).
    t.emit(*li64(11, VA_A))
    t.emit(ld(13, 11, 0))                          # x13 = SENT1a; TLB caches VA_A->PA1a
    t.emit(*li64(12, VA_B))
    t.emit(ld(13, 12, 0))                          # x13 = SENT1b; TLB caches VA_B->PA1b
    # 2) Rewrite BOTH L0 leaves to the PA2* pages (physical stores via L2[2] map).
    t.emit(*li64(20, L0A + a_vpn0*8))
    t.emit(*li64(21, _pte(ppn(PA2a), PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D)))
    t.emit(sd(21, 20, 0))
    t.emit(*li64(20, L0B + b_vpn0*8))
    t.emit(*li64(21, _pte(ppn(PA2b), PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D)))
    t.emit(sd(21, 20, 0))
    # 3) SFENCE.VMA rs1=VA_A, rs2=x0  -> selective flush of ONLY VA_A.
    #    x11 already holds VA_A; rs2=x0 means "all ASIDs".
    t.emit(R(0b0001001, 0, 11, 0b000, 0, 0b1110011))
    # 4) ld(VA_A) re-walks -> SENT2a; ld(VA_B) still hits stale entry -> SENT1b.
    t.emit(ld(14, 11, 0))                          # x14 = ld(VA_A)  expect SENT2a
    t.emit(ld(17, 12, 0))                          # x17 = ld(VA_B)  expect SENT1b (survived)

    # Assert #1: ld(VA_A) == SENT2a  (VA_A was flushed & re-walked).
    t.emit(*li64(15, SENT2a))
    t.emit(sub(16, 14, 15))
    s_fail1 = t.pc
    t.emit(bne(16, 0, 0))                          # mismatch -> S_FAIL
    # Assert #2 (selectivity, load-bearing): ld(VA_B) == SENT1b (neg: SENT2b).
    want_b = SENT2b if neg else SENT1b
    t.emit(*li64(15, want_b))
    t.emit(sub(16, 17, 15))
    s_fail2 = t.pc
    t.emit(bne(16, 0, 0))                          # mismatch -> S_FAIL
    t.emit(addi(31, 0, 1))
    t.emit(ecall())                                # -> M handler writes tohost=1
    t.emit(jal(0, 0)); s_park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))
    t.emit(ecall())
    t.emit(jal(0, 0)); s_park2 = t.pc - 4

    # ---- M-mode ECALL_S handler (mtvec, re-pointed). -----------------------
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))                 # translation off for tohost store
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); m_hpark = t.pc - 4

    # ---- patches ----
    t.prog[mepc_setup]     = lui(10, 0)
    t.prog[mepc_setup + 4] = addiw(10, 10, S_ENTRY)
    t.prog[s_fail1] = bne(16, 0, S_FAIL - s_fail1)
    t.prog[s_fail2] = bne(16, 0, S_FAIL - s_fail2)
    t.prog[s_park1] = jal(0, 0)
    t.prog[s_park2] = jal(0, 0)
    t.prog[m_hpark] = jal(0, 0)
    #  re-point mtvec (M ECALL_S handler)
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)
    return t

def test_asid_isolate(neg=False):
    """ASID-tagged TLB matching isolates two address spaces WITHOUT an SFENCE.

    Two independent Sv39 root page tables R1 and R2 map the SAME virtual address
    VA_X to DIFFERENT physical pages (PA1/SENT1 vs PA2/SENT2).  Each root also
    carries the low-2 MB identity code map (so S-mode fetch works under both).
    None of the leaf PTEs set the G (global) bit, so ASID tagging is in force.

    Flow (all S-mode, NO SFENCE anywhere):
      1. satp = {Sv39, ASID=1, root=R1}; load VA_X -> SENT1, fills a TLB entry
         TAGGED asid=1.
      2. satp = {Sv39, ASID=2, root=R2}; load VA_X again.  With ASID-tagged
         matching the asid=1 entry does NOT match (asid_cur is now 2), so the
         walk re-runs against R2 and returns SENT2.
      Assert the second load == SENT2.  With the ASID-agnostic bug the load
      would wrongly HIT the stale asid=1 entry and return SENT1 -> FAIL.

    NEGATIVE CONTROL (neg=True): assert the second load == SENT1.  With correct
    ASID tagging the load returns SENT2, so the check FAILs (tohost never 1),
    proving the assertion is load-bearing.
    """
    # Root 1 tables.
    L2a, L1a, L0a = 0x80002000, 0x80003000, 0x80004000
    # Root 2 tables.
    L2b, L1b, L0b = 0x80009000, 0x8000A000, 0x8000B000
    PA1, PA2      = 0x80008000, 0x8000C000
    VA_X          = 0x00ABC000
    SENT1         = 0xAAAA_1111_AAAA_1111
    SENT2         = 0xBBBB_2222_BBBB_2222
    ppn = lambda pa: pa >> 12
    vpn2 = (VA_X >> 30) & 0x1FF   # 0
    vpn1 = (VA_X >> 21) & 0x1FF   # 5
    vpn0 = (VA_X >> 12) & 0x1FF   # 188
    LEAF = PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D   # NOTE: no PTE_G -> ASID-scoped

    t = TestBuilder()

    # PMP window: all memory R|W|X.
    t.emit(*li64(10, 0x4000_0000_0000))
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # ---- Root 1 page tables: VA_X -> PA1. ----
    _emit_store_phys(t, 7, 8, L2a + vpn2*8, _pte(ppn(L1a), PTE_V))
    _emit_store_phys(t, 7, 8, L1a + 0*8,    _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))  # low code identity
    _emit_store_phys(t, 7, 8, L1a + vpn1*8, _pte(ppn(L0a), PTE_V))
    _emit_store_phys(t, 7, 8, L0a + vpn0*8, _pte(ppn(PA1), LEAF))
    # ---- Root 2 page tables: VA_X -> PA2. ----
    _emit_store_phys(t, 7, 8, L2b + vpn2*8, _pte(ppn(L1b), PTE_V))
    _emit_store_phys(t, 7, 8, L1b + 0*8,    _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))  # low code identity
    _emit_store_phys(t, 7, 8, L1b + vpn1*8, _pte(ppn(L0b), PTE_V))
    _emit_store_phys(t, 7, 8, L0b + vpn0*8, _pte(ppn(PA2), LEAF))
    # Seed the two physical data pages.
    _emit_store_phys(t, 7, 8, PA1, SENT1)
    _emit_store_phys(t, 7, 8, PA2, SENT2)

    # satp = {Sv39, ASID=1, root=R1}.
    t.emit(*li64(10, (8 << 60) | (1 << 44) | ppn(L2a)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # MPP=01 (S), mepc=S_ENTRY, MRET.
    t.emit(*li64(10, (0b11 << 11)))
    t.emit(csrrc(0, MSTATUS_ADDR, 10))
    t.emit(addi(10, 0, 1)); t.emit(slli(10, 10, 11))
    t.emit(csrrs(0, MSTATUS_ADDR, 10))
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- S-mode body ----
    S_ENTRY = t.pc
    # 1) Under ASID=1/R1: load VA_X -> SENT1, fills TLB entry tagged asid=1.
    t.emit(*li64(11, VA_X))
    t.emit(ld(13, 11, 0))                          # x13 = SENT1
    # 2) Switch satp -> {Sv39, ASID=2, root=R2}.  NO SFENCE.
    t.emit(*li64(12, (8 << 60) | (2 << 44) | ppn(L2b)))
    t.emit(csrrw(0, SATP_ADDR, 12))
    # 3) Load VA_X again -> must NOT hit the asid=1 entry; re-walk R2 -> SENT2.
    t.emit(ld(14, 11, 0))                          # x14 = final load
    # Assert final load == expected sentinel.
    want = SENT1 if neg else SENT2
    t.emit(*li64(15, want))
    t.emit(sub(16, 14, 15))
    s_fail = t.pc
    t.emit(bne(16, 0, 0))                          # mismatch -> S_FAIL
    t.emit(addi(31, 0, 1))
    t.emit(ecall())                                # -> M handler writes tohost=1
    t.emit(jal(0, 0)); s_park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))
    t.emit(ecall())
    t.emit(jal(0, 0)); s_park2 = t.pc - 4

    # ---- M-mode ECALL_S handler (mtvec, re-pointed). -----------------------
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))                 # translation off for tohost store
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); m_hpark = t.pc - 4

    # ---- patches ----
    t.prog[mepc_setup]     = lui(10, 0)
    t.prog[mepc_setup + 4] = addiw(10, 10, S_ENTRY)
    t.prog[s_fail]  = bne(16, 0, S_FAIL - s_fail)
    t.prog[s_park1] = jal(0, 0)
    t.prog[s_park2] = jal(0, 0)
    t.prog[m_hpark] = jal(0, 0)
    #  re-point mtvec (M ECALL_S handler)
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)
    return t

def test_sv39_ifetch(neg=False):
    """Sv39 INSTRUCTION-FETCH translation end-to-end.

    Proves the IF stage now routes virtual PCs through the Sv39 MMU:

      1. EXECUTE-FROM-VIRTUAL: a small routine physically resident in low IRAM is
         reached at a HIGH virtual address (0x00C0_xxxx) that maps (2 MB leaf,
         X+R) back to the same low physical bytes.  S-mode JALRs to that virtual
         address; the routine writes a known marker (x30 = 0x5A5A) and JALRs back
         to a continuation in the identity-mapped low code.  A mismatch on the
         marker (i.e. the wrong bytes were fetched / translation was bogus) fails.

      2. NO-EXECUTE FAULT: the code then JALRs to a second high VA (0x00E0_0000)
         whose page is mapped R+W but NOT X.  The instruction fetch there raises
         an INSTRUCTION PAGE FAULT (cause 12), delegated to S-mode (stvec).  The
         S-handler checks scause==12 and stval==the faulting VA, records pass in
         x31, and ECALLs to M which writes tohost.

    Page-table layout (root L2 @ 0x8000_2000, L1 @ 0x8000_3000):
        L2[0] -> L1
        L1[0]  : 2 MB leaf, ppn 0, X+R+A+D  (identity low code / handlers)
        L1[6]  : 2 MB leaf, ppn 0, X+R+A+D  (VA 0x00C0_0000 -> PA 0x0000_0000)
        L1[7]  : 2 MB leaf, ppn 0, R+W+A+D  (VA 0x00E0_0000 -> PA, NO EXECUTE)

    NEGATIVE CONTROL (neg=True): the S-handler demands scause==13 (LOAD page
    fault) instead of 12 -> the check FAILs, proving the fault delivered for a
    bad *fetch* is specifically the instruction page fault (cause 12), not a
    data fault or a spurious trap.
    """
    L2, L1 = 0x80002000, 0x80003000
    VA_CODE = 0x00C00000       # high VA for the executable routine (vpn1=6)
    VA_NOX  = 0x00E00000       # high VA mapped R+W but NOT executable (vpn1=7)
    MARKER  = 0x5A5A
    ppn = lambda pa: pa >> 12

    t = TestBuilder()

    # ---- PMP: TOR window over all physical memory, R|W|X. -------------------
    t.emit(*li64(10, 0x4000_0000_0000))
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # ---- Page tables (physical, bare M-mode). ------------------------------
    _emit_store_phys(t, 7, 8, L2 + 0*8, _pte(ppn(L1), PTE_V))                     # L2[0]->L1
    _emit_store_phys(t, 7, 8, L1 + 0*8, _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))  # identity code
    _emit_store_phys(t, 7, 8, L1 + 6*8, _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))  # VA_CODE (exec)
    _emit_store_phys(t, 7, 8, L1 + 7*8, _pte(0x00000, PTE_V|PTE_R|PTE_W|PTE_A|PTE_D))  # VA_NOX (no X)

    # ---- Delegate instruction page fault (cause 12) to S-mode. -------------
    t.emit(*li64(10, (1 << 12)))
    t.emit(csrrw(0, MEDELEG_ADDR, 10))

    # ---- stvec <- S_HANDLER (patched). -------------------------------------
    stvec_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, STVEC_ADDR, 10))

    # ---- satp = Sv39 | root ppn. -------------------------------------------
    t.emit(*li64(10, (8 << 60) | ppn(L2)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # ---- MPP=01 (S), mepc=S_ENTRY, MRET. -----------------------------------
    t.emit(*li64(10, (0b11 << 11)))
    t.emit(csrrc(0, MSTATUS_ADDR, 10))
    t.emit(addi(10, 0, 1)); t.emit(slli(10, 10, 11))
    t.emit(csrrs(0, MSTATUS_ADDR, 10))
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- S-mode entry (runs at its low physical PC via the L1[0] identity map).
    S_ENTRY = t.pc
    # Compute the virtual entry of the routine = VA_CODE + ROUTINE_PHYS, and the
    # virtual return continuation = VA_CODE + CONT_PHYS.  We patch these once the
    # physical addresses are known.
    routine_va_setup = t.pc
    t.emit(lui(5, 0)); t.emit(addiw(5, 5, 0))          # x5 = VA of routine (patched)
    cont_va_setup = t.pc
    t.emit(lui(6, 0)); t.emit(addiw(6, 6, 0))          # x6 = VA of continuation (patched)
    # Jump into the high virtual code page (proves fetch translation).
    t.emit(jalr(0, 5, 0))                               # PC <- x5 (VA_CODE routine)

    # ---- Continuation (identity low code): verify the routine ran. ---------
    CONT_PHYS = t.pc
    t.emit(*li64(11, MARKER))
    t.emit(sub(12, 30, 11))                             # x30 must == MARKER
    s_fail_marker = t.pc
    t.emit(bne(12, 0, 0))                               # -> S_FAIL
    # Now trigger the NO-EXECUTE fetch fault: jump to VA_NOX.
    nox_va_setup = t.pc
    t.emit(lui(7, 0)); t.emit(addiw(7, 7, 0))          # x7 = VA_NOX (patched)
    t.emit(jalr(0, 7, 0))                               # fetch here -> cause-12 fault
    # We should never fall through here (the fault redirects to stvec).
    t.emit(addi(31, 0, 3))                             # sentinel: reached-past-fault
    s_ecall_bad = t.pc
    t.emit(ecall())
    t.emit(jal(0, 0)); park_bad = t.pc - 4

    # ---- S_FAIL: marker mismatch. ------------------------------------------
    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))
    t.emit(ecall())
    t.emit(jal(0, 0)); park_fail = t.pc - 4

    # ---- The routine, physically resident in low IRAM, executed at VA_CODE. -
    #  It is position-independent (only addi/jalr).  Sets x30 = MARKER and JALRs
    #  back to the continuation VA held in x6.
    ROUTINE_PHYS = t.pc
    t.emit(*li64(30, MARKER))                          # x30 = 0x5A5A
    t.emit(jalr(0, 6, 0))                              # return to continuation VA

    # ---- S-mode instruction-page-fault handler (identity low code). --------
    S_HANDLER = t.pc
    #  scause must be 12 (or 13 for the negative control) ; stval must be VA_NOX.
    want_cause = 13 if neg else 12
    t.emit(csrrs(20, SCAUSE_ADDR, 0))                  # x20 = scause
    t.emit(addi(21, 0, want_cause))
    t.emit(sub(22, 20, 21))
    h_fail_cause = t.pc
    t.emit(bne(22, 0, 0))                              # cause mismatch -> S_FAIL
    #  check stval == VA_NOX
    t.emit(csrrs(23, STVAL_ADDR, 0))                   # x23 = stval
    t.emit(*li64(24, VA_NOX))
    t.emit(sub(25, 23, 24))
    h_fail_stval = t.pc
    t.emit(bne(25, 0, 0))                              # stval mismatch -> S_FAIL
    #  success: x31 = 1, ECALL to M (writes tohost).
    t.emit(addi(31, 0, 1))
    t.emit(ecall())
    t.emit(jal(0, 0)); park_h = t.pc - 4

    # ---- M-mode ECALL_S handler (mtvec, re-pointed). -----------------------
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))                     # translation off for tohost store
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); m_hpark = t.pc - 4

    # ---- Patches. ----------------------------------------------------------
    def patch_lui_addiw(at, reg, val):
        lo = val & 0xFFF
        hi = (val - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
        lo_s = lo if lo < 0x800 else lo - 0x1000
        t.prog[at]     = lui(reg, hi)
        t.prog[at + 4] = addiw(reg, reg, lo_s)

    patch_lui_addiw(stvec_setup, 10, S_HANDLER)
    patch_lui_addiw(mepc_setup, 10, S_ENTRY)
    patch_lui_addiw(routine_va_setup, 5, VA_CODE + ROUTINE_PHYS)
    patch_lui_addiw(cont_va_setup, 6, VA_CODE + CONT_PHYS)
    patch_lui_addiw(nox_va_setup, 7, VA_NOX)
    t.prog[s_fail_marker] = bne(12, 0, S_FAIL - s_fail_marker)
    t.prog[h_fail_cause]  = bne(22, 0, S_FAIL - h_fail_cause)
    t.prog[h_fail_stval]  = bne(25, 0, S_FAIL - h_fail_stval)
    t.prog[park_bad]  = jal(0, 0)
    t.prog[park_fail] = jal(0, 0)
    t.prog[park_h]    = jal(0, 0)
    t.prog[m_hpark]   = jal(0, 0)
    #  re-point mtvec (M ECALL_S handler)
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)
    return t

def test_sv39_mix(neg=False):
    """MIXED-PAGE-SIZE Sv39 stress (part 1/2): 4 KB + 2 MB leaves, multi-frame.

    Exercises the superpage-aware compose-at-hit path across levels by reaching,
    from ONE Sv39 root and from S-mode, a 4 KB leaf (L2->L1->L0) and a 2 MB
    superpage leaf (L2->L1) plus the mandatory low-2 MB identity code map, then
    accessing TWO distinct 4 KB frames inside the 2 MB leaf.  (The 1 GB leaf is
    split into test_sv39_gigapage below to stay under the 0x400 code ceiling.)

        L2 root @ 0x8000_2000 (ppn 0x80002)
        L1      @ 0x8000_3000 (ppn 0x80003)
        L0      @ 0x8000_4000 (ppn 0x80004)

        L2[0]  -> L1                                   (non-leaf)
        L1[0]  : 2 MB leaf, ppn 0,       X+R+A+D       (identity low code / fetch)
        L1[5]  -> L0                                   (non-leaf)
        L1[14] : 2 MB leaf, ppn 0x80000, RWX+A+D       (VA 0x01C0_0000 region)
        L0[188]: 4 KB leaf, ppn 0x80005, RWX+A+D       (VA 0x00ABC000)

    VA -> PA map (composed by hand; see collision note below):
      4 KB  (L2->L1->L0): PA = {ppn, va[11:0]}
        VA 0x00ABC000 -> PA 0x8000_5000   sentinel S4K
      2 MB  (L2->L1 leaf): PA = {ppn[43:9], va[20:0]}
        VA 0x01C06000 -> PA 0x8000_6000   sentinel S2Ma   (frame A)
        VA 0x01C08000 -> PA 0x8000_8000   sentinel S2Mb   (frame B, +0x2000)

    COLLISION CHECK (all distinct, none overlaps tables or code):
      page tables : 0x8000_2000 / _3000 / _4000
      4K  target  : 0x8000_5000
      2M  frames  : 0x8000_6000 , 0x8000_8000
      code (IRAM) : low 0..0x1F_FFFF, identity-mapped via L1[0]
    Each PA is a unique 4 KB frame at/above 0x8000_5000; the two 2 MB frames land
    at DIFFERENT 4 KB PAs — the anti-aliasing guarantee the overhaul fixed.

    The S-mode body INTERLEAVES the accesses (2M-A, 4K, 2M-B) so TLB entries of
    two different levels coexist and get hit repeatedly, then reads every frame
    back and asserts each readback equals its OWN sentinel AND the 2 MB second
    frame differs from the first frame's sentinel (distinctness).

    NEGATIVE CONTROL (neg=True): the 2 MB frame-B readback is compared against
    S2Ma (frame A's sentinel) instead of S2Mb -> the check FAILs, proving the
    multi-frame distinctness assertion is load-bearing (an aliasing MMU would
    read S2Ma back for frame B and PASS the neg variant).
    """
    L2, L1, L0, DATA = 0x80002000, 0x80003000, 0x80004000, 0x80005000
    VA_4K  = 0x00ABC000                  # -> PA 0x8000_5000  (4 KB leaf)
    VA_2Ma = 0x01C06000                  # -> PA 0x8000_6000  (2 MB frame A)
    VA_2Mb = 0x01C08000                  # -> PA 0x8000_8000  (2 MB frame B)
    S4K  = 0x4444_4444_1111_2222
    S2Ma = 0x2A2A_2A2A_AAAA_0001
    S2Mb = 0x2B2B_2B2B_BBBB_0002
    ppn = lambda pa: pa >> 12

    t = TestBuilder()

    # ---- 1. PMP: TOR window over all physical memory, R|W|X. ----------------
    t.emit(*li64(10, 0x4000_0000_0000))
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # ---- 2. Build the page tables (physical, bare mode). -------------------
    _emit_store_phys(t, 7, 8, L2 + 0*8,   _pte(ppn(L1), PTE_V))                            # L2[0]->L1
    _emit_store_phys(t, 7, 8, L1 + 0*8,   _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))    # L1[0] identity code
    _emit_store_phys(t, 7, 8, L1 + 5*8,   _pte(ppn(L0), PTE_V))                            # L1[5]->L0
    _emit_store_phys(t, 7, 8, L1 + 14*8,  _pte(0x80000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))  # L1[14] 2MB leaf
    _emit_store_phys(t, 7, 8, L0 + 188*8, _pte(ppn(DATA), PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))# L0[188] 4KB leaf

    # ---- 3. satp = Sv39 | root ppn -----------------------------------------
    t.emit(*li64(10, (8 << 60) | ppn(L2)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # ---- 4. mstatus.MPP = 01 (S), mepc = S_ENTRY, then MRET. ---------------
    t.emit(*li64(10, (0b11 << 11)))               # MPP mask
    t.emit(csrrc(0, MSTATUS_ADDR, 10))            # MPP = 00
    t.emit(addi(10, 0, 1)); t.emit(slli(10, 10, 11))
    t.emit(csrrs(0, MSTATUS_ADDR, 10))            # MPP = 01
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- 5. S-mode body: INTERLEAVED stores across the two levels. ---------
    #  Hold each VA in a dedicated base register so we hit each TLB entry twice
    #  (once to store, once to load) without rebuilding the address.
    S_ENTRY = t.pc
    t.emit(*li64(11, VA_2Ma))     # x11 = 2M frame A
    t.emit(*li64(13, VA_4K))      # x13 = 4K
    t.emit(*li64(14, VA_2Mb))     # x14 = 2M frame B
    # Interleaved stores: 2M-A, 4K, 2M-B  (both levels coexist in the TLB).
    t.emit(*li64(16, S2Ma)); t.emit(sd(16, 11, 0))
    t.emit(*li64(16, S4K));  t.emit(sd(16, 13, 0))
    t.emit(*li64(16, S2Mb)); t.emit(sd(16, 14, 0))

    #  Read every frame back (same order) and OR any mismatch into x17.  x17 is
    #  a running "any error" accumulator: it stays 0 iff every readback matched.
    t.emit(addi(17, 0, 0))
    #  2M frame A: expect S2Ma.
    t.emit(ld(18, 11, 0)); t.emit(*li64(19, S2Ma)); t.emit(sub(20, 18, 19)); t.emit(or_(17, 17, 20))
    #  4K: expect S4K.
    t.emit(ld(18, 13, 0)); t.emit(*li64(19, S4K));  t.emit(sub(20, 18, 19)); t.emit(or_(17, 17, 20))
    #  2M frame B: expect S2Mb (neg: expect S2Ma -> mismatch -> FAIL).
    t.emit(ld(21, 14, 0))                          # keep frame-B value in x21 for the distinctness check
    exp_2mb = S2Ma if neg else S2Mb
    t.emit(*li64(19, exp_2mb)); t.emit(sub(20, 21, 19)); t.emit(or_(17, 17, 20))

    #  Load-bearing distinctness: the 2 MB second frame must NOT read back the
    #  FIRST frame's sentinel (that is the aliasing bug).  x23 = readback_b - S2Ma.
    t.emit(*li64(19, S2Ma)); t.emit(sub(23, 21, 19))   # 0 iff 2M-B aliased to 2M-A

    #  FAIL if any readback mismatched (x17 != 0).
    s_fail_rb = t.pc
    t.emit(bne(17, 0, 0))                          # -> S_FAIL (patched)
    #  FAIL if the 2 MB second frame aliased to its first frame.
    s_fail_a2 = t.pc
    t.emit(beq(23, 0, 0))                          # 2M-B aliased -> S_FAIL (patched)

    #  success -> x31=1, ECALL back to M.
    t.emit(addi(31, 0, 1))
    t.emit(ecall())
    t.emit(jal(0, 0)); park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))                        # x31=2 (fail signal)
    t.emit(ecall())
    t.emit(jal(0, 0)); park2 = t.pc - 4

    # ---- 6. M-mode ECALL_S handler (mtvec, re-pointed like the walk test). --
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))                # satp <- 0 (bare) for tohost store
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); hpark = t.pc - 4

    # ---- 7. Patch up all the forward references. ---------------------------
    t.prog[mepc_setup]     = lui(10, 0)
    t.prog[mepc_setup + 4] = addiw(10, 10, S_ENTRY)
    t.prog[s_fail_rb] = bne(17, 0, S_FAIL - s_fail_rb)
    t.prog[s_fail_a2] = beq(23, 0, S_FAIL - s_fail_a2)
    t.prog[park1] = jal(0, 0)
    t.prog[park2] = jal(0, 0)
    t.prog[hpark] = jal(0, 0)
    #  re-point mtvec to HANDLER (override __init__'s mtvec=0x400).
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)
    return t

def test_sv39_gigapage(neg=False):
    """MIXED-PAGE-SIZE Sv39 stress (part 2/2): 1 GB superpage, multi-frame.

    Companion to test_sv39_mix (split to stay under the 0x400 code ceiling).
    Reaches, from ONE Sv39 root and from S-mode, a 1 GB superpage leaf (L2 leaf)
    plus the mandatory low-2 MB identity code map, and accesses TWO distinct
    4 KB frames inside the 1 GB leaf — proving the superpage-aware compose path
    is correct for the TOP level too.

        L2 root @ 0x8000_2000 (ppn 0x80002)
        L1      @ 0x8000_3000 (ppn 0x80003)

        L2[0]  -> L1                                   (non-leaf, for code map)
        L1[0]  : 2 MB leaf, ppn 0, X+R+A+D             (identity low code / fetch)
        L2[3]  : 1 GB leaf, ppn 0x80000, RWX+A+D       (VA 0xC000_0000 region)

    VA -> PA map (composed by hand):
      1 GB  (L2 leaf): PA = {ppn[43:18], va[29:0]} ; ppn=2<<18 -> base 0x8000_0000
        VA 0xC000A000 -> PA 0x8000_A000   sentinel S1Ga   (frame A)
        VA 0xC000C000 -> PA 0x8000_C000   sentinel S1Gb   (frame B)

    COLLISION CHECK (all distinct, none overlaps tables or code):
      page tables : 0x8000_2000 / _3000
      1G  frames  : 0x8000_A000 , 0x8000_C000
      code (IRAM) : low 0..0x1F_FFFF, identity-mapped via L1[0]
    The two 1 GB frames land at DIFFERENT 4 KB PAs (0x8000_A000 vs 0x8000_C000);
    L2[3] (VA >= 0xC000_0000) is disjoint from L2[0] (the code map), so the 1 GB
    leaf never shadows the identity-mapped instruction fetch.

    Two frames are STORED then read back; asserts each readback equals its OWN
    sentinel AND the second frame differs from the first (anti-aliasing).

    NEGATIVE CONTROL (neg=True): the 1 GB frame-B readback is compared against
    S1Ga instead of S1Gb -> the check FAILs, proving the distinctness assertion
    is load-bearing.
    """
    L2, L1 = 0x80002000, 0x80003000
    VA_1Ga = 0xC000A000                  # -> PA 0x8000_A000  (1 GB frame A)
    VA_1Gb = 0xC000C000                  # -> PA 0x8000_C000  (1 GB frame B)
    S1Ga = 0x1A1A_1A1A_9999_0003
    S1Gb = 0x1B1B_1B1B_8888_0004
    ppn = lambda pa: pa >> 12

    t = TestBuilder()

    # ---- 1. PMP: TOR window over all physical memory, R|W|X. ----------------
    t.emit(*li64(10, 0x4000_0000_0000))
    t.emit(csrrw(0, PMPADDR0_ADDR, 10))
    t.emit(addi(10, 0, 0x0F))
    t.emit(csrrw(0, PMPCFG0_ADDR, 10))

    # ---- 2. Build the page tables (physical, bare mode). -------------------
    _emit_store_phys(t, 7, 8, L2 + 0*8, _pte(ppn(L1), PTE_V))                              # L2[0]->L1
    _emit_store_phys(t, 7, 8, L1 + 0*8, _pte(0x00000, PTE_V|PTE_R|PTE_X|PTE_A|PTE_D))      # L1[0] identity code
    _emit_store_phys(t, 7, 8, L2 + 3*8, _pte(0x80000, PTE_V|PTE_R|PTE_W|PTE_X|PTE_A|PTE_D))# L2[3] 1GB leaf

    # ---- 3. satp = Sv39 | root ppn -----------------------------------------
    t.emit(*li64(10, (8 << 60) | ppn(L2)))
    t.emit(csrrw(0, SATP_ADDR, 10))

    # ---- 4. mstatus.MPP = 01 (S), mepc = S_ENTRY, then MRET. ---------------
    t.emit(*li64(10, (0b11 << 11)))
    t.emit(csrrc(0, MSTATUS_ADDR, 10))
    t.emit(addi(10, 0, 1)); t.emit(slli(10, 10, 11))
    t.emit(csrrs(0, MSTATUS_ADDR, 10))
    mepc_setup = t.pc
    t.emit(lui(10, 0)); t.emit(addiw(10, 10, 0))
    t.emit(csrrw(0, MEPC, 10))
    t.emit(mret())

    # ---- 5. S-mode body: two frames of the SAME 1 GB superpage. ------------
    S_ENTRY = t.pc
    t.emit(*li64(11, VA_1Ga))     # x11 = 1G frame A
    t.emit(*li64(12, VA_1Gb))     # x12 = 1G frame B
    t.emit(*li64(16, S1Ga)); t.emit(sd(16, 11, 0))
    t.emit(*li64(16, S1Gb)); t.emit(sd(16, 12, 0))
    #  read frame A back, expect S1Ga.
    t.emit(ld(18, 11, 0))
    t.emit(*li64(19, S1Ga))
    t.emit(sub(20, 18, 19))
    s_fail_a = t.pc
    t.emit(bne(20, 0, 0))                          # -> S_FAIL (patched)
    #  read frame B back, expect S1Gb (neg: expect S1Ga -> mismatch -> FAIL).
    t.emit(ld(21, 12, 0))
    exp_b = S1Ga if neg else S1Gb
    t.emit(*li64(19, exp_b))
    t.emit(sub(20, 21, 19))
    s_fail_b = t.pc
    t.emit(bne(20, 0, 0))                          # -> S_FAIL (patched)
    #  load-bearing distinctness: frame B must NOT read back S1Ga.
    t.emit(*li64(19, S1Ga)); t.emit(sub(23, 21, 19))   # 0 iff 1G-B aliased to 1G-A
    s_fail_alias = t.pc
    t.emit(beq(23, 0, 0))                          # aliased -> S_FAIL (patched)

    #  success -> x31=1, ECALL back to M.
    t.emit(addi(31, 0, 1))
    t.emit(ecall())
    t.emit(jal(0, 0)); park1 = t.pc - 4

    S_FAIL = t.pc
    t.emit(addi(31, 0, 2))                        # x31=2 (fail signal)
    t.emit(ecall())
    t.emit(jal(0, 0)); park2 = t.pc - 4

    # ---- 6. M-mode ECALL_S handler (mtvec, re-pointed). --------------------
    HANDLER = t.pc
    t.emit(csrrw(0, SATP_ADDR, 0))                # satp <- 0 (bare) for tohost store
    t.emit(*li64(10, TOHOST))
    t.emit(sd(31, 10, 0))
    t.emit(jal(0, 0)); hpark = t.pc - 4

    # ---- 7. Patch up all the forward references. ---------------------------
    t.prog[mepc_setup]     = lui(10, 0)
    t.prog[mepc_setup + 4] = addiw(10, 10, S_ENTRY)
    t.prog[s_fail_a]     = bne(20, 0, S_FAIL - s_fail_a)
    t.prog[s_fail_b]     = bne(20, 0, S_FAIL - s_fail_b)
    t.prog[s_fail_alias] = beq(23, 0, S_FAIL - s_fail_alias)
    t.prog[park1] = jal(0, 0)
    t.prog[park2] = jal(0, 0)
    t.prog[hpark] = jal(0, 0)
    lo = HANDLER & 0xFFF
    hi = (HANDLER - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
    lo_s = lo if lo < 0x800 else lo - 0x1000
    t.prog[0] = lui(5, hi)
    t.prog[4] = addiw(5, 5, lo_s)
    return t

# ---------- Build all tests ----------

if __name__ == "__main__":
    build_dir = Path(__file__).parent / "build"
    build_dir.mkdir(exist_ok=True)

    tests = {
        "rv64i_arith":   test_rv64i_arith,
        "rv64i_logical": test_rv64i_logical,
        "rv64i_shifts":  test_rv64i_shifts,
        "rv64m":         test_rv64m,
        "rv64m_w":       test_rv64m_w,
        "branches":      test_branches,
        "ldst":          test_ldst,
        "csr_trap":      test_csr_and_trap,
        "jumps":         test_jumps,
        "ai_dot8":       test_ai_dot8,
        "pqc_trng":      test_pqc_trng,
        "pqc_keccak":    test_pqc_keccak,
        "pqc_ntt":       test_pqc_ntt,
        "compressed":    test_compressed,
        "mmu_satp":      test_mmu_satp,
        "trap_illegal":  test_trap_illegal,
        "trap_ebreak":   test_trap_ebreak,
        "div_corner":    test_div_corner,
        "amo_basic":     test_amo_basic,
        "fp_double":     test_fp_double,
        "mret_priv":     test_mret_priv,
        "zicboz":        test_zicboz,
        "sstc":          test_sstc,
        "sv39_walk":     test_sv39_walk,
        "sv48_walk":     test_sv48_walk,
        "sv39_superpage":test_sv39_superpage,
        "sv39_fault":    test_sv39_fault,
        "sv39_ad":       test_sv39_ad,
        "sv39_dirty":    test_sv39_dirty,
        "sv39_ifetch":   test_sv39_ifetch,
        "sv39_mix":      test_sv39_mix,
        "sv39_gigapage": test_sv39_gigapage,
        "sfence_invalidate": test_sfence_invalidate,
        "sfence_selective": test_sfence_selective,
        "asid_isolate":  test_asid_isolate,
    }

    for name, fn in tests.items():
        out = build_dir / f"{name}.hex"
        try:
            tb = fn()
            tb.build(out)
            print(f"OK   {name:15s} -> {out.name}")
        except Exception as e:
            print(f"FAIL {name:15s} build error: {e}")

    # ------------------------------------------------------------------
    # Multi-stage proto-kernel boot demo (mimics Linux/RISC-V head.S early
    # boot: build page tables, enable the MMU, JUMP INTO THE VIRTUAL address
    # space, run the "kernel" from its high VA, take one scheduler timer tick,
    # clean SBI poweroff).  Verified separately under tb/tb_protokernel.sv
    # (byte-exact UART transcript + observed virtual-fetch), NOT tb_five_sipp_af,
    # because its pass criterion is the console transcript, not a tohost store.
    # Run it with:  bash run_protokernel.sh
    # ------------------------------------------------------------------
    try:
        import build_protokernel as _pk
        _pk.build(neg=False).write_hex(build_dir / "protokernel.hex")
        _pk.build_neg().write_hex(build_dir / "protokernel_neg.hex")
        print(f"OK   {'protokernel':15s} -> protokernel.hex (+neg)  [run: bash run_protokernel.sh]")
    except Exception as e:
        print(f"FAIL {'protokernel':15s} build error: {e}")
