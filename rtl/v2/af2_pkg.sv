// af2_pkg.sv - types and constants of the 5-SIPP-AF v2 core (RV64IMAFDC, M/S/U modes).
`ifndef AF2_PKG_SV
`define AF2_PKG_SV
package af2_pkg;
  typedef enum logic [3:0] { ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU, ALU_XOR, ALU_SRL, ALU_SRA,
                             ALU_OR, ALU_AND, ALU_PASS_B } alu_op_e;
  typedef enum logic [2:0] { MD_MUL, MD_MULH, MD_MULHSU, MD_MULHU, MD_DIV, MD_DIVU, MD_REM, MD_REMU } md_op_e;
  typedef enum logic [2:0] { WB_ALU, WB_LINK, WB_CSR, WB_DIV, WB_FPU } wb_sel_e;
  localparam logic [1:0] PRV_U = 2'b00, PRV_S = 2'b01, PRV_M = 2'b11;
  // data port operations and fault codes (docs/V2_ARCHITECTURE.md)
  localparam logic [2:0] DM_LOAD = 3'd0, DM_STORE = 3'd1, DM_LR = 3'd2, DM_SC = 3'd3, DM_AMO = 3'd4;
  localparam logic [1:0] FLT_NONE = 2'd0, FLT_PAGE = 2'd1, FLT_ACCESS = 2'd2;

  // Control bundle of one instruction, decoded in ID
  typedef struct packed {
    alu_op_e     alu_op;
    md_op_e      md_op;
    wb_sel_e     wb_sel;
    logic        w;            // 32-bit (*W) operation
    logic        use_pc, use_imm;
    logic        reg_we;
    logic        load, store;  // integer load / store (not atomics)
    logic        uns;          // zero-extending load
    logic [1:0]  size;         // 0 byte, 1 half, 2 word, 3 double
    logic        branch, jal, jalr;
    logic        mul, div;
    logic        csr;
    logic        ecall, ebreak, mret, sret, wfi, sfence, fencei;
    logic        lr, sc, amo;  // amo: read-modify-write
    logic        fpi;          // needs mstatus.FS != 0
    logic        fpu, fp_rm;   // executed by the FPU; rounds (the mode must be valid)
    logic [4:0]  fop;          // af2_fpu_pkg::fop_e
    logic        fmt;          // 0 single, 1 double
    logic        rd_fp;        // rd is a floating-point register
    logic        illegal;
  } ctl_t;

  // what the direction predictor read for a branch (af2_tage.sv)
  typedef struct packed {
    logic [1:0]      base;
    logic [2:0]      hit;
    logic [2:0][2:0] ctr;
    logic [2:0][1:0] u;
    logic [2:0][7:0] tag;
  } bp_info_t;
endpackage
`endif
