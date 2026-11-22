"""Hand-assemble an RV64IMAC smoke test for 5-SIPP-AF.

Verifies:
  1. RV64 arithmetic (ADDI, ADD, SUB)
  2. RV64M (MUL on full 64-bit operands)
  3. RV64 W-ops (ADDIW, MULW with sign-extension)
  4. SD/LD round-trip against DRAM at 0x80000000
  5. CSR (CSRRW + CSRRS on mscratch, 64-bit values)
  6. ECALL → handler → MRET
  7. AI DOT8 custom instruction
  8. TRNG produces non-equal reads
  9. Keccak-f[1600] permutation matches reference (lane 0 = 0xF1258F7F40E1DDE7)
 10. Kyber NTT butterfly: a=1000, b=2000, zeta=17 → res_a = (1000 + 17*2000) mod 3329
                                                  res_b = (1000 - 17*2000) mod 3329
"""

from pathlib import Path
import struct

# ---------- Keccak-f[1600] reference (Python) ----------
def keccak_f1600(state):
    RC = [
        0x0000000000000001, 0x0000000000008082, 0x800000000000808A,
        0x8000000080008000, 0x000000000000808B, 0x0000000080000001,
        0x8000000080008081, 0x8000000000008009, 0x000000000000008A,
        0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
        0x000000008000808B, 0x800000000000008B, 0x8000000000008089,
        0x8000000000008003, 0x8000000000008002, 0x8000000000000080,
        0x000000000000800A, 0x800000008000000A, 0x8000000080008081,
        0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
    ]
    rho = [
        [ 0, 36,  3, 41, 18],
        [ 1, 44, 10, 45,  2],
        [62,  6, 43, 15, 61],
        [28, 55, 25, 21, 56],
        [27, 20, 39,  8, 14],
    ]
    def lane(x, y): return state[y*5 + x]
    def rotl(v, n): return ((v << n) | (v >> (64-n))) & 0xFFFFFFFFFFFFFFFF
    for r in range(24):
        C = [lane(x,0) ^ lane(x,1) ^ lane(x,2) ^ lane(x,3) ^ lane(x,4) for x in range(5)]
        D = [C[(x-1)%5] ^ rotl(C[(x+1)%5], 1) for x in range(5)]
        new = [0]*25
        for x in range(5):
            for y in range(5):
                new[y*5+x] = lane(x,y) ^ D[x]
        state[:] = new
        B = [0]*25
        for y in range(5):
            for x in range(5):
                src = state[y*5+x]
                new_x = y
                new_y = (2*x + 3*y) % 5
                B[new_y*5+new_x] = rotl(src, rho[x][y])
        state[:] = B
        new = [0]*25
        for y in range(5):
            for x in range(5):
                new[y*5+x] = state[y*5+x] ^ ((~state[y*5+(x+1)%5]) & state[y*5+(x+2)%5]) & 0xFFFFFFFFFFFFFFFF
        state[:] = [v & 0xFFFFFFFFFFFFFFFF for v in new]
        state[0] ^= RC[r]

_zero_state = [0]*25
keccak_f1600(_zero_state)
KECCAK_ZERO_LANE0 = _zero_state[0]
print(f"Keccak-f[1600](0) lane[0] = 0x{KECCAK_ZERO_LANE0:016x}")

# ---------- NTT reference ----------
Q_NTT = 3329
NTT_A, NTT_B, NTT_ZETA = 1000, 2000, 17
NTT_PROD_MOD = (NTT_ZETA * NTT_B) % Q_NTT
NTT_RES_A    = (NTT_A + NTT_PROD_MOD) % Q_NTT
NTT_RES_B    = (NTT_A - NTT_PROD_MOD) % Q_NTT
print(f"NTT res_a={NTT_RES_A} res_b={NTT_RES_B}")

# ---------- RV64 instruction encoders ----------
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
    b12 = (imm >> 12) & 1
    b11 = (imm >> 11) & 1
    b10_5 = (imm >> 5) & 0x3F
    b4_1  = (imm >> 1) & 0xF
    return _u32((b12 << 31) | (b10_5 << 25) | (rs2 << 20) | (rs1 << 15) |
                (funct3 << 12) | (b4_1 << 8) | (b11 << 7) | op)
def U(imm, rd, op):
    return _u32((imm & 0xFFFFF000) | (rd << 7) | op)
def J(imm, rd, op):
    imm &= 0x1FFFFE
    b20    = (imm >> 20) & 1
    b10_1  = (imm >> 1)  & 0x3FF
    b11    = (imm >> 11) & 1
    b19_12 = (imm >> 12) & 0xFF
    return _u32((b20 << 31) | (b10_1 << 21) | (b11 << 20) |
                (b19_12 << 12) | (rd << 7) | op)

# Standard RV32I / RV64I
def addi (rd, rs1, imm): return I(imm, rs1, 0b000, rd, 0b0010011)
def slli (rd, rs1, sh):  return I(sh & 0x3F, rs1, 0b001, rd, 0b0010011)   # RV64: 6-bit shamt
def srli (rd, rs1, sh):  return I(sh & 0x3F, rs1, 0b101, rd, 0b0010011)
def andi (rd, rs1, imm): return I(imm, rs1, 0b111, rd, 0b0010011)

def add (rd, rs1, rs2):  return R(0,         rs2, rs1, 0b000, rd, 0b0110011)
def sub (rd, rs1, rs2):  return R(0b0100000, rs2, rs1, 0b000, rd, 0b0110011)
def xor_(rd, rs1, rs2):  return R(0,         rs2, rs1, 0b100, rd, 0b0110011)
def or_ (rd, rs1, rs2):  return R(0,         rs2, rs1, 0b110, rd, 0b0110011)
def and_(rd, rs1, rs2):  return R(0,         rs2, rs1, 0b111, rd, 0b0110011)

def mul (rd, rs1, rs2):  return R(0b0000001, rs2, rs1, 0b000, rd, 0b0110011)

# RV64I W-ops
def addiw(rd, rs1, imm): return I(imm, rs1, 0b000, rd, 0b0011011)
def addw (rd, rs1, rs2): return R(0,         rs2, rs1, 0b000, rd, 0b0111011)
def subw (rd, rs1, rs2): return R(0b0100000, rs2, rs1, 0b000, rd, 0b0111011)
def mulw (rd, rs1, rs2): return R(0b0000001, rs2, rs1, 0b000, rd, 0b0111011)

def lui (rd, imm):       return U(imm, rd, 0b0110111)

# Loads/Stores
def lb  (rd, rs1, imm):  return I(imm, rs1, 0b000, rd, 0b0000011)
def lh  (rd, rs1, imm):  return I(imm, rs1, 0b001, rd, 0b0000011)
def lw  (rd, rs1, imm):  return I(imm, rs1, 0b010, rd, 0b0000011)
def ld  (rd, rs1, imm):  return I(imm, rs1, 0b011, rd, 0b0000011)    # RV64
def lwu (rd, rs1, imm):  return I(imm, rs1, 0b110, rd, 0b0000011)    # RV64
def sb  (rs2, rs1, imm): return S(imm, rs2, rs1, 0b000, 0b0100011)
def sh  (rs2, rs1, imm): return S(imm, rs2, rs1, 0b001, 0b0100011)
def sw  (rs2, rs1, imm): return S(imm, rs2, rs1, 0b010, 0b0100011)
def sd  (rs2, rs1, imm): return S(imm, rs2, rs1, 0b011, 0b0100011)    # RV64

# Branches / jumps
def beq (rs1, rs2, imm): return B(imm, rs2, rs1, 0b000, 0b1100011)
def bne (rs1, rs2, imm): return B(imm, rs2, rs1, 0b001, 0b1100011)
def jal (rd, imm):       return J(imm, rd, 0b1101111)
def jalr(rd, rs1, imm):  return I(imm, rs1, 0b000, rd, 0b1100111)

# CSR + system
def csrrw(rd, csr, rs1): return I(csr,   rs1, 0b001, rd, 0b1110011)
def csrrs(rd, csr, rs1): return I(csr,   rs1, 0b010, rd, 0b1110011)
def ecall ():            return I(0,    0,   0b000, 0,  0b1110011)
def mret  ():            return I(0x302,0,   0b000, 0,  0b1110011)

# Custom: DOT8
def dot8 (rd, rs1, rs2): return R(0, rs2, rs1, 0b000, rd, 0b0001011)

# Macro: load 64-bit immediate via LUI + ADDIW + shifts (compact RV64 pattern)
def li64(rd, imm64):
    """Return a sequence of instrs that put imm64 into rd."""
    imm64 &= 0xFFFFFFFFFFFFFFFF
    out = []
    if -(1 << 31) <= (imm64 if imm64 < (1 << 63) else imm64 - (1 << 64)) < (1 << 31):
        # 32-bit signed fits — use lui + addiw
        v32 = imm64 & 0xFFFFFFFF
        lo = v32 & 0xFFF
        hi = (v32 - (lo if lo < 0x800 else lo - 0x1000)) & 0xFFFFFFFF
        lo_signed = lo if lo < 0x800 else lo - 0x1000
        out.append(lui(rd, hi))
        out.append(addiw(rd, rd, lo_signed))     # sign-extend to 64
        return out
    # Otherwise: build top 32 bits, shift left 32, then or in low 32.
    hi32 = (imm64 >> 32) & 0xFFFFFFFF
    lo32 = imm64 & 0xFFFFFFFF
    # Put hi32 in rd
    lo_h = hi32 & 0xFFF
    hi_h = (hi32 - (lo_h if lo_h < 0x800 else lo_h - 0x1000)) & 0xFFFFFFFF
    lo_h_signed = lo_h if lo_h < 0x800 else lo_h - 0x1000
    out.append(lui(rd, hi_h))
    out.append(addiw(rd, rd, lo_h_signed))
    # Shift left by 32
    out.append(slli(rd, rd, 32))
    # OR in low 32 bits (need a temp register)
    # Use temp register x6 for the low half
    lo_l = lo32 & 0xFFF
    hi_l = (lo32 - (lo_l if lo_l < 0x800 else lo_l - 0x1000)) & 0xFFFFFFFF
    lo_l_signed = lo_l if lo_l < 0x800 else lo_l - 0x1000
    out.append(lui(6, hi_l))
    out.append(addiw(6, 6, lo_l_signed))
    # Make sure x6 is zero-extended in low 32 bits (addiw sign-extends — bad if high bit set)
    # Mask x6 to 32 bits via slli/srli
    out.append(slli(6, 6, 32))
    out.append(srli(6, 6, 32))
    out.append(or_ (rd, rd, 6))
    return out

prog = {}
def emit(addr, *instrs):
    for ins in instrs:
        prog[addr] = ins & 0xFFFFFFFF
        addr += 4
    return addr

HANDLER  = 0x600
TOHOST   = 0x20000000
DMEM     = 0x80000000
MTVEC    = 0x305
MSCRATCH = 0x340
MEPC     = 0x341
MCAUSE   = 0x342

KECCAK = 0x30000000
TRNG   = 0x30001000
NTT    = 0x30002000

pc = 0

# ---- Setup mtvec ----
pc = emit(pc, *li64(5, HANDLER))
pc = emit(pc, csrrw(0, MTVEC, 5))

# ---- Test 1: 64-bit ADD/SUB ----
pc = emit(pc,
    addi(10, 0, 6),
    addi(11, 0, 7),
    add (12, 10, 11),
    addi(13, 0, 13),
    sub (14, 12, 13),
)
bne_pc_1 = pc
pc = emit(pc, bne(14, 0, 0))

# ---- Test 2: RV64M MUL ----
pc = emit(pc, *li64(15, 0x1_0000_0001))     # large 64-bit operand
pc = emit(pc, *li64(16, 0x2_0000_0003))
pc = emit(pc, mul(17, 15, 16))               # truncates to low 64
expected_mul = (0x1_0000_0001 * 0x2_0000_0003) & 0xFFFFFFFFFFFFFFFF
pc = emit(pc, *li64(18, expected_mul))
pc = emit(pc, sub(19, 17, 18))
bne_pc_2 = pc
pc = emit(pc, bne(19, 0, 0))

# ---- Test 3: W-ops (ADDIW sign-extends) ----
pc = emit(pc, *li64(20, 0xFFFFFFFF_7FFFFFFF))  # arbitrary 64-bit value
pc = emit(pc, addiw(21, 20, 1))               # low 32: 0x7FFFFFFF + 1 = 0x80000000, sign-extend → 0xFFFFFFFF_80000000
pc = emit(pc, *li64(22, 0xFFFFFFFF_80000000))
pc = emit(pc, sub(23, 21, 22))
bne_pc_3 = pc
pc = emit(pc, bne(23, 0, 0))

# ---- Test 4: SD/LD against DRAM ----
pc = emit(pc, *li64(24, DMEM))
pc = emit(pc, *li64(25, 0xDEADBEEF_CAFEBABE))
pc = emit(pc, sd(25, 24, 0))                  # *DRAM = 0xDEAD..BABE
pc = emit(pc, ld(26, 24, 0))                  # x26 = mem[DRAM]
pc = emit(pc, sub(27, 26, 25))
bne_pc_4 = pc
pc = emit(pc, bne(27, 0, 0))

# ---- Test 5: CSR mscratch round-trip (64-bit) ----
pc = emit(pc, *li64(28, 0x0123456789ABCDEF))
pc = emit(pc, csrrw(0, MSCRATCH, 28))
pc = emit(pc, csrrs(29, MSCRATCH, 0))
pc = emit(pc, sub(30, 29, 28))
bne_pc_5 = pc
pc = emit(pc, bne(30, 0, 0))

# ---- Test 6: ECALL → handler sets x31 = 0xABCD ----
pc = emit(pc,
    addi(31, 0, 0),
    ecall(),
)
pc = emit(pc, *li64(6, 0xABCD))
pc = emit(pc, sub(7, 31, 6))
bne_pc_6 = pc
pc = emit(pc, bne(7, 0, 0))

# ---- Test 7: DOT8 ----
pc = emit(pc, *li64(8, 0x04030201))
pc = emit(pc, *li64(9, 0x08070605))
pc = emit(pc, dot8(10, 8, 9))
pc = emit(pc, addi(11, 0, 70))
pc = emit(pc, sub(12, 10, 11))
bne_pc_7 = pc
pc = emit(pc, bne(12, 0, 0))

# ---- Test 8: TRNG returns differing values ----
pc = emit(pc, *li64(13, TRNG))
pc = emit(pc,
    ld(14, 13, 0),
    ld(15, 13, 0),
    sub(16, 15, 14),
)
beq_pc_8 = pc
pc = emit(pc, beq(16, 0, 0))   # branch to FAIL if equal

# ---- Test 9: Keccak ----
pc = emit(pc, *li64(17, KECCAK))
pc = emit(pc, addi(18, 0, 1))
pc = emit(pc, sd(18, 17, 0x100))                  # ctrl <- 1 (start)
poll_pc = pc
pc = emit(pc, ld(19, 17, 0x108))                  # status
pc = emit(pc, bne(19, 0, -4))                     # loop while busy
pc = emit(pc, ld(20, 17, 0x000))                  # lane[0]
pc = emit(pc, *li64(21, KECCAK_ZERO_LANE0))
pc = emit(pc, sub(22, 20, 21))
bne_pc_9 = pc
pc = emit(pc, bne(22, 0, 0))

# ---- Test 10: NTT butterfly ----
pc = emit(pc, *li64(23, NTT))
pc = emit(pc, *li64(24, NTT_A))
pc = emit(pc, sd(24, 23, 0x00))
pc = emit(pc, *li64(24, NTT_B))
pc = emit(pc, sd(24, 23, 0x08))
pc = emit(pc, *li64(24, NTT_ZETA))
pc = emit(pc, sd(24, 23, 0x10))
pc = emit(pc, ld(25, 23, 0x18))                   # res_a
pc = emit(pc, *li64(26, NTT_RES_A))
pc = emit(pc, sub(27, 25, 26))
bne_pc_10a = pc
pc = emit(pc, bne(27, 0, 0))
pc = emit(pc, ld(28, 23, 0x20))                   # res_b
pc = emit(pc, *li64(29, NTT_RES_B))
pc = emit(pc, sub(30, 28, 29))
bne_pc_10b = pc
pc = emit(pc, bne(30, 0, 0))

# ---- Success: write 1 to tohost ----
pc = emit(pc, *li64(7, TOHOST))
pc = emit(pc, addi(8, 0, 1))
pc = emit(pc, sd(8, 7, 0))
spin_pc = pc
pc = emit(pc, jal(0, 0))

# ---- FAIL path ----
FAIL_PC = pc
pc = emit(pc, *li64(7, TOHOST))
pc = emit(pc, addi(8, 0, 2))
pc = emit(pc, sd(8, 7, 0))
pc = emit(pc, jal(0, 0))

# Patch branches
def patch_bne(at_pc, target_pc, rs1, rs2=0):
    off = target_pc - at_pc
    prog[at_pc] = bne(rs1, rs2, off)
def patch_beq(at_pc, target_pc, rs1, rs2=0):
    off = target_pc - at_pc
    prog[at_pc] = beq(rs1, rs2, off)

patch_bne(bne_pc_1, FAIL_PC, 14)
patch_bne(bne_pc_2, FAIL_PC, 19)
patch_bne(bne_pc_3, FAIL_PC, 23)
patch_bne(bne_pc_4, FAIL_PC, 27)
patch_bne(bne_pc_5, FAIL_PC, 30)
patch_bne(bne_pc_6, FAIL_PC, 7)
patch_bne(bne_pc_7, FAIL_PC, 12)
patch_beq(beq_pc_8, FAIL_PC, 16)
patch_bne(bne_pc_9, FAIL_PC, 22)
patch_bne(bne_pc_10a, FAIL_PC, 27)
patch_bne(bne_pc_10b, FAIL_PC, 30)

# ---- Trap handler ----
# Reads mcause; if cause==11 (ECALL_M), set x31=0xABCD, mepc+=4, mret.
pc = HANDLER
pc = emit(pc,
    csrrs(6, MCAUSE, 0),
    addi(4, 0, 11),
)
bne_default = pc
pc = emit(pc, bne(6, 4, 0))                       # patched: branch if cause != 11

pc = emit(pc, *li64(31, 0xABCD))
pc = emit(pc,
    csrrs(4, MEPC, 0),
    addi (4, 4, 4),
    csrrw(0, MEPC, 4),
    mret(),
)

DEFAULT_HANDLER = pc
pc = emit(pc,
    csrrs(4, MEPC, 0),
    addi (4, 4, 4),
    csrrw(0, MEPC, 4),
    mret(),
)
patch_bne(bne_default, DEFAULT_HANDLER, 6, 4)

# Sanity check: handler region must not be overrun
assert FAIL_PC < HANDLER, f"FAIL_PC=0x{FAIL_PC:x} overlaps HANDLER=0x{HANDLER:x}"

# ---- Emit hex file: one 64-bit word per line (little-endian: two instructions per word) ----
# Memory is 64-bit lanes; each lane holds two 32-bit instructions.  Lower bytes
# in instr at lower address.  Hex file with one 64-bit value per line.
max_addr = max(prog.keys())
n_words64 = (max_addr // 8) + 1

build_dir = Path(__file__).parent / "build"
build_dir.mkdir(exist_ok=True)
hex_path = build_dir / "smoke.hex"

lines = []
for word_addr in range(n_words64):
    byte_addr = word_addr * 8
    lo = prog.get(byte_addr,     0x00000013)
    hi = prog.get(byte_addr + 4, 0x00000013)
    combined = (hi << 32) | lo
    lines.append(f"{combined:016x}")

hex_path.write_text("\n".join(lines) + "\n")
print(f"Wrote {hex_path} — {n_words64} 64-bit words ({n_words64*8} bytes)")
print(f"FAIL_PC=0x{FAIL_PC:08x}  spin_pc=0x{spin_pc:08x}")
print(f"HANDLER=0x{HANDLER:08x}  DEFAULT_HANDLER=0x{DEFAULT_HANDLER:08x}")
