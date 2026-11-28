// ============================================================================
// five_sipp_af_pkg.sv — Shared types and constants for the 5-SIPP-AF RV64IMAC core.
//   ISA      : RV64IMAC + custom DOT8
//   Privi    : M + S + U
//   Extras   : PMP (8 entries), trap delegation, HPM counters, PQC, AI
// ============================================================================

package five_sipp_af_pkg;

  parameter XLEN     = 64;
  parameter REG_N    = 32;
  parameter PMP_N    = 8;

  // Zicboz/Zicbom cache-block operations.  Architectural block size = 64 bytes
  // (CBO_BLOCK_BYTES), i.e. 8 x 64-bit beats on this bus.  cbo.zero writes the
  // naturally-aligned 64-byte block containing X[rs1] with zeros.
  parameter int CBO_BLOCK_BYTES = 64;
  parameter int CBO_BEATS       = CBO_BLOCK_BYTES / 8;   // = 8

  // --------------------------------------------------------------------------
  // Opcode constants
  // --------------------------------------------------------------------------
  parameter OP_LOAD     = 7'h03;
  parameter OP_MISC_MEM = 7'h0F;
  parameter OP_IMM      = 7'h13;
  parameter OP_AUIPC    = 7'h17;
  parameter OP_IMM_32   = 7'h1B;   // RV64I: ADDIW/SLLIW/SRLIW/SRAIW
  parameter OP_STORE    = 7'h23;
  parameter OP_AMO      = 7'h2F;
  parameter OP_REG      = 7'h33;
  parameter OP_LUI      = 7'h37;
  parameter OP_REG_32   = 7'h3B;   // RV64I: ADDW/SUBW/SLLW/SRLW/SRAW + RV64M Ws
  parameter OP_BRANCH   = 7'h63;
  parameter OP_JALR     = 7'h67;
  parameter OP_JAL      = 7'h6F;
  parameter OP_SYSTEM   = 7'h73;
  parameter OP_CUSTOM0  = 7'h0B;   // DOT8 etc.
  parameter OP_LOAD_FP  = 7'h07;   // FLD (funct3=011)
  parameter OP_STORE_FP = 7'h27;   // FSD (funct3=011)
  parameter OP_FP       = 7'h53;   // OP-FP: FADD.D/FSUB.D/FMUL.D/FMV.X.D/FMV.D.X

  // --------------------------------------------------------------------------
  // ALU operations — full 64-bit ops + W-suffix RV64 narrow ops.
  // --------------------------------------------------------------------------
  typedef enum logic [4:0] {
    ALU_ADD,     ALU_SUB,    ALU_SLL,    ALU_SLT,    ALU_SLTU,
    ALU_XOR,     ALU_SRL,    ALU_SRA,    ALU_OR,     ALU_AND,
    ALU_MUL,     ALU_MULH,   ALU_MULHSU, ALU_MULHU,
    ALU_DIV,     ALU_DIVU,   ALU_REM,    ALU_REMU,
    ALU_COPY_B,
    // RV64 narrow (W) variants — operate on lower 32 bits, sign-extend to 64.
    ALU_ADDW,    ALU_SUBW,   ALU_SLLW,   ALU_SRLW,   ALU_SRAW,
    ALU_MULW,    ALU_DIVW,   ALU_DIVUW,  ALU_REMW,   ALU_REMUW,
    // Custom
    ALU_DOT8
  } alu_op_t;

  typedef enum logic [2:0] {
    WB_ALU,   WB_MEM,   WB_PC4,   WB_CSR,   WB_NONE,  WB_FPU
  } wb_sel_t;

  // Double-precision FP operation selector (routed to five_sipp_af_fpu_dp + moves).
  //   FPU_ADD / FPU_SUB / FPU_MUL  -> arithmetic through the datapath
  //   FPU_MVXD (FMV.X.D)           -> move F[rs1] bits into integer rd
  //   FPU_MVDX (FMV.D.X)           -> move X[rs1] bits into F rd
  //   FPU_NONE                     -> not an FP-execute op (e.g. FLD/FSD)
  //   FPU_SGNJ/SGNJN/SGNJX         -> sign-inject (F dest)
  //   FPU_MIN/FPU_MAX              -> min/max (F dest, NV on sNaN)
  //   FPU_EQ/FPU_LT/FPU_LE         -> compare -> integer rd (0/1) + NV
  //   FPU_CLASS                    -> classify -> integer rd (10-bit mask)
  //   FPU_CVT_{W,WU,L,LU}_D        -> double -> integer rd (saturating)
  //   FPU_CVT_D_{W,WU,L,LU}        -> integer -> double (F dest)
  //   FPU_MVXW (FMV.X.W: F[rs1][31:0] sign-ext -> X)  FPU_MVWX (FMV.W.X: NaN-box)
  typedef enum logic [5:0] {
    FPU_NONE, FPU_ADD, FPU_SUB, FPU_MUL, FPU_MVXD, FPU_MVDX,
    FPU_SGNJ, FPU_SGNJN, FPU_SGNJX, FPU_MIN, FPU_MAX,
    FPU_EQ, FPU_LT, FPU_LE, FPU_CLASS,
    FPU_CVT_W_D, FPU_CVT_WU_D, FPU_CVT_L_D, FPU_CVT_LU_D,
    FPU_CVT_D_W, FPU_CVT_D_WU, FPU_CVT_D_L, FPU_CVT_D_LU,
    FPU_MVXW, FPU_MVWX,
    FPU_CVT_S_D, FPU_CVT_D_S,    // format conversions (double<->single)
    FPU_CVT_L_S, FPU_CVT_LU_S,   // single -> i64/u64 (via exact widen + d2i)
    FPU_CVT_S_L, FPU_CVT_S_LU,   // i64/u64 -> single (via i2d + narrow)
    FPU_FMADD_D, FPU_FMSUB_D, FPU_FNMADD_D, FPU_FNMSUB_D, // double FMA
    FPU_FDIV_S, FPU_FSQRT_S, FPU_FDIV_D, FPU_FSQRT_D       // iterative div/sqrt
  } fpu_op_t;

  // Single-precision 'F' ops route through five_sipp_af_sp_fpu; fp_sp_op holds that
  // unit's fpu_op_e encoding (FADD=0 FSUB=1 FMUL=2 FMIN=3 FMAX=4 FSGNJ=5
  // FSGNJN=6 FSGNJX=7 FEQ=8 FLT=9 FLE=10 FCLASS=11 FCVT_WS=12 FCVT_WUS=13
  // FCVT_SW=14 FCVT_SWU=15 FDIV=16 FSQRT=17 FMADD=18 ...).
  localparam logic [4:0] SP_FADD=0,  SP_FSUB=1,  SP_FMUL=2,  SP_FMIN=3,
                         SP_FMAX=4,  SP_FSGNJ=5, SP_FSGNJN=6,SP_FSGNJX=7,
                         SP_FEQ=8,   SP_FLT=9,   SP_FLE=10,  SP_FCLASS=11,
                         SP_FCVT_WS=12, SP_FCVT_WUS=13, SP_FCVT_SW=14, SP_FCVT_SWU=15,
                         SP_FMADD=18, SP_FMSUB=19, SP_FNMADD=20, SP_FNMSUB=21;

  // Fused-multiply-add major opcodes.
  parameter OP_FMADD  = 7'h43;
  parameter OP_FMSUB  = 7'h47;
  parameter OP_FNMSUB = 7'h4B;
  parameter OP_FNMADD = 7'h4F;

  // Memory width — RV64 adds DWORD (64-bit) accesses.
  typedef enum logic [2:0] {
    MW_BYTE,  MW_HALF,  MW_WORD,  MW_DWORD
  } mem_width_t;

  typedef enum logic [1:0] {
    PRIV_U = 2'b00,
    PRIV_S = 2'b01,
    PRIV_M = 2'b11
  } priv_t;

  // Pipeline control bundle
  typedef struct packed {
    logic        reg_write;
    wb_sel_t     wb_sel;
    logic        mem_read;
    logic        mem_write;
    logic        mem_signed;     // LB/LH/LW vs LBU/LHU/LWU
    mem_width_t  mem_width;
    logic        is_branch;
    logic        is_jal;
    logic        is_jalr;
    logic        is_auipc;
    logic        use_imm;
    logic        is_csr;
    logic        is_system;
    logic        is_amo;
    logic        is_load;
    logic        is_cboz;        // Zicboz: cbo.zero — zero a cache block
    logic        is_fence_i;     // Zifencei: flush + refetch from pc+4
    logic        is_cbo_nop;     // Zicbom: cbo.clean/flush/inval (write-through no-op)
    logic        is_illegal;
    alu_op_t     alu_op;
    // ---- 'D' (double-precision FP) extension control ----
    logic        fp_reg_write;   // writeback destination is the F register file
    logic        fp_rs1;         // rs1 operand is read from the F register file
    logic        fp_rs2;         // rs2 operand is read from the F register file
    fpu_op_t     fpu_op;         // FP execute selector (arith / moves / none)
    // ---- 'F' (single-precision) extension control ----
    logic        fp_is_sp;       // op computes via the single-precision FPU
    logic [4:0]  fp_sp_op;       // five_sipp_af_sp_fpu fpu_op_e selector (see SP_* above)
    logic        fp_sp_load;     // FLW: NaN-box the 32-bit load into the F reg
  } ctrl_t;

  parameter CSR_RW  = 3'h1;
  parameter CSR_RS  = 3'h2;
  parameter CSR_RC  = 3'h3;
  parameter CSR_RWI = 3'h5;
  parameter CSR_RSI = 3'h6;
  parameter CSR_RCI = 3'h7;

  // mcause values (XLEN=64 — bit 63 indicates interrupt).
  parameter logic [63:0] CAUSE_INST_ALIGN  = 64'h0;
  parameter logic [63:0] CAUSE_INST_FAULT  = 64'h1;
  parameter logic [63:0] CAUSE_ILLEGAL     = 64'h2;
  parameter logic [63:0] CAUSE_BREAKPOINT  = 64'h3;
  parameter logic [63:0] CAUSE_LOAD_ALIGN  = 64'h4;
  parameter logic [63:0] CAUSE_LOAD_FAULT  = 64'h5;
  parameter logic [63:0] CAUSE_STORE_ALIGN = 64'h6;
  parameter logic [63:0] CAUSE_STORE_FAULT = 64'h7;
  parameter logic [63:0] CAUSE_ECALL_U     = 64'h8;
  parameter logic [63:0] CAUSE_ECALL_S     = 64'h9;
  parameter logic [63:0] CAUSE_ECALL_M     = 64'hB;
  parameter logic [63:0] CAUSE_INST_PAGE   = 64'hC;   // 12: instruction page fault
  parameter logic [63:0] CAUSE_LOAD_PAGE   = 64'hD;   // 13: load page fault
  parameter logic [63:0] CAUSE_STORE_PAGE  = 64'hF;   // 15: store/AMO page fault
  parameter logic [63:0] CAUSE_INT_SSW     = 64'h8000_0000_0000_0001;
  parameter logic [63:0] CAUSE_INT_MSW     = 64'h8000_0000_0000_0003;
  parameter logic [63:0] CAUSE_INT_STIMER  = 64'h8000_0000_0000_0005;
  parameter logic [63:0] CAUSE_INT_MTIMER  = 64'h8000_0000_0000_0007;
  parameter logic [63:0] CAUSE_INT_SEXT    = 64'h8000_0000_0000_0009;
  parameter logic [63:0] CAUSE_INT_MEXT    = 64'h8000_0000_0000_000B;

  // PMP modes (cfg[4:3])
  parameter PMP_OFF   = 2'b00;
  parameter PMP_TOR   = 2'b01;
  parameter PMP_NA4   = 2'b10;
  parameter PMP_NAPOT = 2'b11;

  typedef enum logic [1:0] {
    PMP_ACC_R, PMP_ACC_W, PMP_ACC_X
  } pmp_access_t;

endpackage
