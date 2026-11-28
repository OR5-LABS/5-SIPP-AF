// ============================================================================
// five_sipp_af_decode.sv — Combinational RV64IMAC + DOT8 decoder.
//
// RV64-specific additions over RV32:
//   • OP_LOAD: funct3=011 (LD), funct3=110 (LWU)
//   • OP_STORE: funct3=011 (SD)
//   • OP_IMM_32 (0x1B): ADDIW, SLLIW, SRLIW, SRAIW
//   • OP_REG_32 (0x3B): ADDW, SUBW, SLLW, SRLW, SRAW, RV64M MULW/DIVW/...
//   • RV64 shift amount in ALU_SLL/SRL/SRA is 6 bits (sham6)
// ============================================================================

`default_nettype none

module five_sipp_af_decode
  import five_sipp_af_pkg::*;
(
  input  logic [31:0] instr,
  input  priv_t       priv,

  output logic [4:0]  rs1,
  output logic [4:0]  rs2,
  output logic [4:0]  rd,
  output logic [63:0] imm,
  output ctrl_t       ctrl,
  output logic [11:0] csr_addr,
  output logic [2:0]  funct3,
  output logic [6:0]  funct7,
  output logic [4:0]  amo_op
);

  logic [6:0] opcode;
  assign opcode   = instr[6:0];
  assign funct3   = instr[14:12];
  assign funct7   = instr[31:25];
  assign rs1      = instr[19:15];
  assign rs2      = instr[24:20];
  assign rd       = instr[11:7];
  assign csr_addr = instr[31:20];
  assign amo_op   = instr[31:27];

  // Sign-extended 64-bit immediates
  logic [63:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  assign imm_i = {{52{instr[31]}}, instr[31:20]};
  assign imm_s = {{52{instr[31]}}, instr[31:25], instr[11:7]};
  assign imm_b = {{51{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
  assign imm_u = {{32{instr[31]}}, instr[31:12], 12'h0};
  assign imm_j = {{43{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

  // Shift amount: RV64I uses 6-bit shamt for OP-IMM (encoded in instr[25:20])
  // The upper bit (instr[26]) must be 0 for SRLI/SLLI/SRAI distinction in RV64.

  always_comb begin
    imm         = 64'h0;
    ctrl        = '0;
    ctrl.wb_sel = WB_NONE;
    ctrl.alu_op = ALU_ADD;

    case (opcode)

      OP_LUI: begin
        imm            = imm_u;
        ctrl.reg_write = 1'b1;
        ctrl.wb_sel    = WB_ALU;
        ctrl.use_imm   = 1'b1;
        ctrl.alu_op    = ALU_COPY_B;
      end

      OP_AUIPC: begin
        imm            = imm_u;
        ctrl.reg_write = 1'b1;
        ctrl.wb_sel    = WB_ALU;
        ctrl.use_imm   = 1'b1;
        ctrl.is_auipc  = 1'b1;
        ctrl.alu_op    = ALU_ADD;
      end

      OP_JAL: begin
        imm            = imm_j;
        ctrl.reg_write = 1'b1;
        ctrl.wb_sel    = WB_PC4;
        ctrl.is_jal    = 1'b1;
        ctrl.use_imm   = 1'b1;
        ctrl.alu_op    = ALU_ADD;
      end

      OP_JALR: begin
        if (funct3 == 3'b000) begin
          imm            = imm_i;
          ctrl.reg_write = 1'b1;
          ctrl.wb_sel    = WB_PC4;
          ctrl.is_jalr   = 1'b1;
          ctrl.use_imm   = 1'b1;
          ctrl.alu_op    = ALU_ADD;
        end else ctrl.is_illegal = 1'b1;
      end

      OP_BRANCH: begin
        imm            = imm_b;
        ctrl.is_branch = 1'b1;
        case (funct3)
          3'b000:  ctrl.alu_op = ALU_SUB;
          3'b001:  ctrl.alu_op = ALU_SUB;
          3'b100:  ctrl.alu_op = ALU_SLT;
          3'b101:  ctrl.alu_op = ALU_SLT;
          3'b110:  ctrl.alu_op = ALU_SLTU;
          3'b111:  ctrl.alu_op = ALU_SLTU;
          default: ctrl.is_illegal = 1'b1;
        endcase
      end

      OP_LOAD: begin
        imm             = imm_i;
        ctrl.reg_write  = 1'b1;
        ctrl.wb_sel     = WB_MEM;
        ctrl.mem_read   = 1'b1;
        ctrl.is_load    = 1'b1;
        ctrl.use_imm    = 1'b1;
        ctrl.alu_op     = ALU_ADD;
        case (funct3)
          3'b000: begin ctrl.mem_width = MW_BYTE;  ctrl.mem_signed = 1'b1; end // LB
          3'b001: begin ctrl.mem_width = MW_HALF;  ctrl.mem_signed = 1'b1; end // LH
          3'b010: begin ctrl.mem_width = MW_WORD;  ctrl.mem_signed = 1'b1; end // LW (sign-ext in RV64)
          3'b011: begin ctrl.mem_width = MW_DWORD; ctrl.mem_signed = 1'b0; end // LD
          3'b100: begin ctrl.mem_width = MW_BYTE;  ctrl.mem_signed = 1'b0; end // LBU
          3'b101: begin ctrl.mem_width = MW_HALF;  ctrl.mem_signed = 1'b0; end // LHU
          3'b110: begin ctrl.mem_width = MW_WORD;  ctrl.mem_signed = 1'b0; end // LWU
          default: begin
            ctrl.is_illegal = 1'b1;
            ctrl.mem_read   = 1'b0;
            ctrl.is_load    = 1'b0;
            ctrl.reg_write  = 1'b0;
          end
        endcase
      end

      OP_STORE: begin
        imm            = imm_s;
        ctrl.mem_write = 1'b1;
        ctrl.use_imm   = 1'b1;
        ctrl.alu_op    = ALU_ADD;
        case (funct3)
          3'b000: ctrl.mem_width = MW_BYTE;
          3'b001: ctrl.mem_width = MW_HALF;
          3'b010: ctrl.mem_width = MW_WORD;
          3'b011: ctrl.mem_width = MW_DWORD;     // SD
          default: begin
            ctrl.is_illegal = 1'b1;
            ctrl.mem_write  = 1'b0;
          end
        endcase
      end

      OP_IMM: begin
        imm            = imm_i;
        ctrl.reg_write = 1'b1;
        ctrl.wb_sel    = WB_ALU;
        ctrl.use_imm   = 1'b1;
        case (funct3)
          3'b000: ctrl.alu_op = ALU_ADD;       // ADDI
          3'b010: ctrl.alu_op = ALU_SLT;       // SLTI
          3'b011: ctrl.alu_op = ALU_SLTU;      // SLTIU
          3'b100: ctrl.alu_op = ALU_XOR;       // XORI
          3'b110: ctrl.alu_op = ALU_OR;        // ORI
          3'b111: ctrl.alu_op = ALU_AND;       // ANDI
          3'b001: begin
            // SLLI: funct6=000000 (RV64), shamt6 = instr[25:20]
            if (instr[31:26] == 6'b000_000) begin
              ctrl.alu_op = ALU_SLL;
              imm         = {58'h0, instr[25:20]};   // shamt as immediate
            end else ctrl.is_illegal = 1'b1;
          end
          3'b101: begin
            if      (instr[31:26] == 6'b000_000) begin
              ctrl.alu_op = ALU_SRL; imm = {58'h0, instr[25:20]};
            end else if (instr[31:26] == 6'b010_000) begin
              ctrl.alu_op = ALU_SRA; imm = {58'h0, instr[25:20]};
            end else ctrl.is_illegal = 1'b1;
          end
          default: ctrl.is_illegal = 1'b1;
        endcase
        if (ctrl.is_illegal) begin
          ctrl.reg_write = 1'b0;
          ctrl.wb_sel    = WB_NONE;
        end
      end

      OP_IMM_32: begin
        // RV64 W-immediate ops on lower 32 bits
        imm            = imm_i;
        ctrl.reg_write = 1'b1;
        ctrl.wb_sel    = WB_ALU;
        ctrl.use_imm   = 1'b1;
        case (funct3)
          3'b000: ctrl.alu_op = ALU_ADDW;     // ADDIW
          3'b001: begin
            // SLLIW: funct7 must be 0000000, shamt = instr[24:20]
            if (funct7 == 7'b000_0000) begin
              ctrl.alu_op = ALU_SLLW;
              imm         = {59'h0, instr[24:20]};
            end else ctrl.is_illegal = 1'b1;
          end
          3'b101: begin
            if      (funct7 == 7'b000_0000) begin
              ctrl.alu_op = ALU_SRLW; imm = {59'h0, instr[24:20]};
            end else if (funct7 == 7'b010_0000) begin
              ctrl.alu_op = ALU_SRAW; imm = {59'h0, instr[24:20]};
            end else ctrl.is_illegal = 1'b1;
          end
          default: ctrl.is_illegal = 1'b1;
        endcase
        if (ctrl.is_illegal) begin
          ctrl.reg_write = 1'b0;
          ctrl.wb_sel    = WB_NONE;
        end
      end

      OP_REG: begin
        ctrl.reg_write = 1'b1;
        ctrl.wb_sel    = WB_ALU;
        if (funct7 == 7'b000_0001) begin
          // RV64M (full-width)
          case (funct3)
            3'b000: ctrl.alu_op = ALU_MUL;
            3'b001: ctrl.alu_op = ALU_MULH;
            3'b010: ctrl.alu_op = ALU_MULHSU;
            3'b011: ctrl.alu_op = ALU_MULHU;
            3'b100: ctrl.alu_op = ALU_DIV;
            3'b101: ctrl.alu_op = ALU_DIVU;
            3'b110: ctrl.alu_op = ALU_REM;
            3'b111: ctrl.alu_op = ALU_REMU;
            default: begin
              ctrl.is_illegal = 1'b1; ctrl.reg_write = 1'b0; ctrl.wb_sel = WB_NONE;
            end
          endcase
        end else begin
          case ({funct7, funct3})
            {7'b000_0000, 3'b000}: ctrl.alu_op = ALU_ADD;
            {7'b010_0000, 3'b000}: ctrl.alu_op = ALU_SUB;
            {7'b000_0000, 3'b001}: ctrl.alu_op = ALU_SLL;
            {7'b000_0000, 3'b010}: ctrl.alu_op = ALU_SLT;
            {7'b000_0000, 3'b011}: ctrl.alu_op = ALU_SLTU;
            {7'b000_0000, 3'b100}: ctrl.alu_op = ALU_XOR;
            {7'b000_0000, 3'b101}: ctrl.alu_op = ALU_SRL;
            {7'b010_0000, 3'b101}: ctrl.alu_op = ALU_SRA;
            {7'b000_0000, 3'b110}: ctrl.alu_op = ALU_OR;
            {7'b000_0000, 3'b111}: ctrl.alu_op = ALU_AND;
            default: begin
              ctrl.is_illegal = 1'b1; ctrl.reg_write = 1'b0; ctrl.wb_sel = WB_NONE;
            end
          endcase
        end
      end

      OP_REG_32: begin
        // RV64 W-reg arithmetic
        ctrl.reg_write = 1'b1;
        ctrl.wb_sel    = WB_ALU;
        if (funct7 == 7'b000_0001) begin
          // RV64M W variants
          case (funct3)
            3'b000: ctrl.alu_op = ALU_MULW;
            3'b100: ctrl.alu_op = ALU_DIVW;
            3'b101: ctrl.alu_op = ALU_DIVUW;
            3'b110: ctrl.alu_op = ALU_REMW;
            3'b111: ctrl.alu_op = ALU_REMUW;
            default: begin
              ctrl.is_illegal = 1'b1; ctrl.reg_write = 1'b0; ctrl.wb_sel = WB_NONE;
            end
          endcase
        end else begin
          case ({funct7, funct3})
            {7'b000_0000, 3'b000}: ctrl.alu_op = ALU_ADDW;
            {7'b010_0000, 3'b000}: ctrl.alu_op = ALU_SUBW;
            {7'b000_0000, 3'b001}: ctrl.alu_op = ALU_SLLW;
            {7'b000_0000, 3'b101}: ctrl.alu_op = ALU_SRLW;
            {7'b010_0000, 3'b101}: ctrl.alu_op = ALU_SRAW;
            default: begin
              ctrl.is_illegal = 1'b1; ctrl.reg_write = 1'b0; ctrl.wb_sel = WB_NONE;
            end
          endcase
        end
      end

      OP_MISC_MEM: begin
        ctrl.alu_op = ALU_ADD;
        ctrl.wb_sel = WB_NONE;
        // Zicboz / Zicbom cache-block ops: funct3=010, rd=0, rs1=base, the
        // operation selected by instr[31:20].  FENCE (funct3=000) stays a NOP.
        if (funct3 == 3'b001) begin
          ctrl.is_fence_i = 1'b1;           // FENCE.I: pipeline flush, refetch pc+4
        end else if (funct3 == 3'b010) begin
          // Address for the block = X[rs1] + 0.  Reuse the ALU add path so the
          // MEM stage sees the (block-aligned) base in exmem_alu_result.
          ctrl.use_imm = 1'b1;              // imm defaults to 0 -> alu = rs1
          case (instr[31:20])
            12'h000: ctrl.is_cbo_nop = 1'b1;  // cbo.inval
            12'h001: ctrl.is_cbo_nop = 1'b1;  // cbo.clean
            12'h002: ctrl.is_cbo_nop = 1'b1;  // cbo.flush
            12'h004: begin                    // cbo.zero (Zicboz)
              ctrl.is_cboz    = 1'b1;
              ctrl.mem_write  = 1'b1;         // it writes memory
              ctrl.mem_width  = MW_DWORD;
            end
            default: ctrl.is_illegal = 1'b1;
          endcase
        end
      end

      OP_SYSTEM: begin
        case (funct3)
          CSR_RW, CSR_RS, CSR_RC, CSR_RWI, CSR_RSI, CSR_RCI: begin
            ctrl.is_csr    = 1'b1;
            ctrl.reg_write = 1'b1;
            ctrl.wb_sel    = WB_CSR;
            ctrl.alu_op    = ALU_ADD;
          end
          3'b000: begin
            ctrl.is_system = 1'b1;
            ctrl.alu_op    = ALU_ADD;
            case (instr[31:20])
              12'h000: ;                           // ECALL
              12'h001: ;                           // EBREAK
              12'h302: if (priv != PRIV_M) ctrl.is_illegal = 1'b1; // MRET
              12'h102: if (priv == PRIV_U) ctrl.is_illegal = 1'b1; // SRET
              12'h105: ;                           // WFI
              default: begin
                if (instr[31:25] == 7'b000_1001 && priv != PRIV_U) begin
                  // SFENCE.VMA — NOP without MMU
                end else ctrl.is_illegal = 1'b1;
              end
            endcase
          end
          default: ctrl.is_illegal = 1'b1;
        endcase
      end

      OP_AMO: begin
        // AMO.W (funct3=010) and AMO.D (funct3=011)
        //
        // Important: AMO address is rs1 (no offset), so alu_b must be 0.  By
        // setting use_imm=1 and leaving imm at its default 0, the ALU computes
        // rs1+0 = rs1 = the atomic address.  Without this, alu_b = rs2 and the
        // address calc would be (rs1 + rs2) which is wrong for every AMO.
        if (funct3 == 3'b010 || funct3 == 3'b011) begin
          ctrl.is_amo    = 1'b1;
          ctrl.alu_op    = ALU_ADD;
          ctrl.use_imm   = 1'b1;       // alu_b = imm = 0 -> alu_result = rs1
          ctrl.mem_width = (funct3 == 3'b011) ? MW_DWORD : MW_WORD;
          ctrl.mem_signed = 1'b1;
          case (amo_op)
            5'b00010: begin // LR
              ctrl.mem_read = 1'b1; ctrl.is_load = 1'b1;
              ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_MEM;
            end
            5'b00011: begin // SC
              // SC writes rs2 to memory; nominally returns 0 (success) in rd.
              // We do NOT also assert mem_read here -- the load half of LR/SC
              // is done by LR, and asserting both on the same cycle causes
              // bus-protocol races that destabilise the ld-after-sc sequence.
              ctrl.mem_write = 1'b1;
              ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_ALU;
            end
            5'b00001, 5'b00000, 5'b00100, 5'b01100, 5'b01000,
            5'b10000, 5'b10100, 5'b11000, 5'b11100: begin
              ctrl.mem_read = 1'b1; ctrl.mem_write = 1'b1;
              ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_MEM;
            end
            default: begin
              ctrl.is_illegal = 1'b1; ctrl.is_amo = 1'b0;
            end
          endcase
        end else ctrl.is_illegal = 1'b1;
      end

      OP_CUSTOM0: begin
        // DOT8 rd, rs1, rs2  (funct7=0, funct3=0)
        if (funct7 == 7'b000_0000 && funct3 == 3'b000) begin
          ctrl.reg_write = 1'b1;
          ctrl.wb_sel    = WB_ALU;
          ctrl.alu_op    = ALU_DOT8;
        end else ctrl.is_illegal = 1'b1;
      end

      // ===================================================================
      // 'D' (double-precision) FP extension.
      // ===================================================================
      OP_FMADD, OP_FMSUB, OP_FNMADD, OP_FNMSUB: begin
        // Fused multiply-add: rd = ±(rs1*rs2) ± rs3.  fmt = funct7[1:0] (00=.S/01=.D).
        ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
        ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1;
        if (funct7[1:0] == 2'b00) begin        // single precision
          ctrl.fp_is_sp = 1'b1;
          case (opcode)
            OP_FMADD:  ctrl.fp_sp_op = SP_FMADD;
            OP_FMSUB:  ctrl.fp_sp_op = SP_FMSUB;
            OP_FNMADD: ctrl.fp_sp_op = SP_FNMADD;
            default:   ctrl.fp_sp_op = SP_FNMSUB;
          endcase
        end else if (funct7[1:0] == 2'b01) begin  // double precision
          case (opcode)
            OP_FMADD:  ctrl.fpu_op = FPU_FMADD_D;
            OP_FMSUB:  ctrl.fpu_op = FPU_FMSUB_D;
            OP_FNMADD: ctrl.fpu_op = FPU_FNMADD_D;
            default:   ctrl.fpu_op = FPU_FNMSUB_D;
          endcase
        end else ctrl.is_illegal = 1'b1;
      end

      OP_LOAD_FP: begin
        // FLD rd(F), imm(rs1)  — 64-bit load into the F register file.
        // Address = X[rs1] + imm (integer base), computed by the ALU.
        if (funct3 == 3'b011 || funct3 == 3'b010) begin  // FLD (011) / FLW (010)
          imm             = imm_i;
          ctrl.fp_reg_write = 1'b1;      // writeback to F regs
          ctrl.wb_sel     = WB_MEM;
          ctrl.mem_read   = 1'b1;
          ctrl.is_load    = 1'b1;
          ctrl.use_imm    = 1'b1;
          ctrl.alu_op     = ALU_ADD;
          ctrl.mem_width  = (funct3 == 3'b011) ? MW_DWORD : MW_WORD;
          ctrl.mem_signed = 1'b0;
          ctrl.fp_sp_load = (funct3 == 3'b010);           // FLW: NaN-box the word
        end else ctrl.is_illegal = 1'b1;
      end

      OP_STORE_FP: begin
        // FSD rs2(F), imm(rs1)  — 64-bit store of an F register.
        // rs2 is read from the F regfile; base X[rs1] + imm from the ALU.
        if (funct3 == 3'b011 || funct3 == 3'b010) begin  // FSD (011) / FSW (010)
          imm            = imm_s;
          ctrl.mem_write = 1'b1;
          ctrl.use_imm   = 1'b1;
          ctrl.alu_op    = ALU_ADD;
          ctrl.mem_width = (funct3 == 3'b011) ? MW_DWORD : MW_WORD;
          ctrl.fp_rs2    = 1'b1;         // store data comes from F[rs2] (low 32 for FSW)
        end else ctrl.is_illegal = 1'b1;
      end

      OP_FP: begin
        // funct7[6:2] selects the operation; funct7[1:0]=01 marks .D format.
        case (funct7)
          7'b000_0001: begin // FADD.D
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1; ctrl.fpu_op = FPU_ADD;
          end
          7'b000_0101: begin // FSUB.D
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1; ctrl.fpu_op = FPU_SUB;
          end
          7'b000_1001: begin // FMUL.D
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1; ctrl.fpu_op = FPU_MUL;
          end
          7'b000_1100: begin // FDIV.S
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1; ctrl.fpu_op = FPU_FDIV_S;
          end
          7'b000_1101: begin // FDIV.D
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1; ctrl.fpu_op = FPU_FDIV_D;
          end
          7'b010_1100: begin // FSQRT.S (rs2=0)
            if (rs2 == 5'b00000) begin
              ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
              ctrl.fp_rs1 = 1'b1; ctrl.fpu_op = FPU_FSQRT_S;
            end else ctrl.is_illegal = 1'b1;
          end
          7'b010_1101: begin // FSQRT.D (rs2=0)
            if (rs2 == 5'b00000) begin
              ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
              ctrl.fp_rs1 = 1'b1; ctrl.fpu_op = FPU_FSQRT_D;
            end else ctrl.is_illegal = 1'b1;
          end
          7'b001_0001: begin // FSGNJ.D / FSGNJN.D / FSGNJX.D (F dest)
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1;
            case (funct3)
              3'b000:  ctrl.fpu_op = FPU_SGNJ;
              3'b001:  ctrl.fpu_op = FPU_SGNJN;
              3'b010:  ctrl.fpu_op = FPU_SGNJX;
              default: ctrl.is_illegal = 1'b1;
            endcase
          end
          7'b001_0101: begin // FMIN.D / FMAX.D (F dest)
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1;
            case (funct3)
              3'b000:  ctrl.fpu_op = FPU_MIN;
              3'b001:  ctrl.fpu_op = FPU_MAX;
              default: ctrl.is_illegal = 1'b1;
            endcase
          end
          7'b101_0001: begin // FLE.D / FLT.D / FEQ.D -> integer rd (0/1)
            ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1;
            case (funct3)
              3'b000:  ctrl.fpu_op = FPU_LE;
              3'b001:  ctrl.fpu_op = FPU_LT;
              3'b010:  ctrl.fpu_op = FPU_EQ;
              default: ctrl.is_illegal = 1'b1;
            endcase
          end
          7'b111_0001: begin // FMV.X.D (funct3=0) / FCLASS.D (funct3=1): -> X[rd]
            if (rs2 == 5'b00000 && funct3 == 3'b000) begin
              ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
              ctrl.fp_rs1 = 1'b1; ctrl.fpu_op = FPU_MVXD;
            end else if (rs2 == 5'b00000 && funct3 == 3'b001) begin
              ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
              ctrl.fp_rs1 = 1'b1; ctrl.fpu_op = FPU_CLASS;
            end else ctrl.is_illegal = 1'b1;
          end
          7'b110_0001: begin // FCVT.W.D / WU.D / L.D / LU.D : double -> integer rd
            ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_FPU; ctrl.fp_rs1 = 1'b1;
            case (rs2)
              5'b00000: ctrl.fpu_op = FPU_CVT_W_D;
              5'b00001: ctrl.fpu_op = FPU_CVT_WU_D;
              5'b00010: ctrl.fpu_op = FPU_CVT_L_D;
              5'b00011: ctrl.fpu_op = FPU_CVT_LU_D;
              default:  ctrl.is_illegal = 1'b1;
            endcase
          end
          7'b110_1001: begin // FCVT.D.W / D.WU / D.L / D.LU : integer -> double (F)
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;  // rs1 from INTEGER regfile
            case (rs2)
              5'b00000: ctrl.fpu_op = FPU_CVT_D_W;
              5'b00001: ctrl.fpu_op = FPU_CVT_D_WU;
              5'b00010: ctrl.fpu_op = FPU_CVT_D_L;
              5'b00011: ctrl.fpu_op = FPU_CVT_D_LU;
              default:  ctrl.is_illegal = 1'b1;
            endcase
          end
          7'b111_1001: begin // FMV.D.X (rs2=0, funct3=0): X[rs1] bits -> F[rd]
            if (rs2 == 5'b00000 && funct3 == 3'b000) begin
              ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
              ctrl.fpu_op = FPU_MVDX;    // rs1 read from INTEGER regfile
            end else ctrl.is_illegal = 1'b1;
          end

          7'b010_0000: begin // FCVT.S.D (rs2=1): double -> single (F)
            if (rs2 == 5'b00001) begin
              ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
              ctrl.fp_rs1 = 1'b1; ctrl.fpu_op = FPU_CVT_S_D;
            end else ctrl.is_illegal = 1'b1;
          end
          7'b010_0001: begin // FCVT.D.S (rs2=0): single -> double (F)
            if (rs2 == 5'b00000) begin
              ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
              ctrl.fp_rs1 = 1'b1; ctrl.fpu_op = FPU_CVT_D_S;
            end else ctrl.is_illegal = 1'b1;
          end

          // ================= single-precision 'F' ops (funct7[1:0]=00) =========
          7'b000_0000, 7'b000_0100, 7'b000_1000: begin  // FADD.S / FSUB.S / FMUL.S
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1; ctrl.fp_is_sp = 1'b1;
            ctrl.fp_sp_op = (funct7 == 7'b000_0000) ? SP_FADD :
                            (funct7 == 7'b000_0100) ? SP_FSUB : SP_FMUL;
          end
          7'b001_0000: begin  // FSGNJ.S / FSGNJN.S / FSGNJX.S
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1; ctrl.fp_is_sp = 1'b1;
            case (funct3)
              3'b000:  ctrl.fp_sp_op = SP_FSGNJ;
              3'b001:  ctrl.fp_sp_op = SP_FSGNJN;
              3'b010:  ctrl.fp_sp_op = SP_FSGNJX;
              default: ctrl.is_illegal = 1'b1;
            endcase
          end
          7'b001_0100: begin  // FMIN.S / FMAX.S
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1; ctrl.fp_is_sp = 1'b1;
            case (funct3)
              3'b000:  ctrl.fp_sp_op = SP_FMIN;
              3'b001:  ctrl.fp_sp_op = SP_FMAX;
              default: ctrl.is_illegal = 1'b1;
            endcase
          end
          7'b101_0000: begin  // FLE.S / FLT.S / FEQ.S -> integer rd
            ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            ctrl.fp_rs1 = 1'b1; ctrl.fp_rs2 = 1'b1; ctrl.fp_is_sp = 1'b1;
            case (funct3)
              3'b000:  ctrl.fp_sp_op = SP_FLE;
              3'b001:  ctrl.fp_sp_op = SP_FLT;
              3'b010:  ctrl.fp_sp_op = SP_FEQ;
              default: ctrl.is_illegal = 1'b1;
            endcase
          end
          7'b110_0000: begin  // FCVT.W.S/WU.S (32) or L.S/LU.S (64) : single -> int
            ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_FPU; ctrl.fp_rs1 = 1'b1;
            case (rs2)
              5'b00000: begin ctrl.fp_is_sp = 1'b1; ctrl.fp_sp_op = SP_FCVT_WS;  end
              5'b00001: begin ctrl.fp_is_sp = 1'b1; ctrl.fp_sp_op = SP_FCVT_WUS; end
              5'b00010: ctrl.fpu_op = FPU_CVT_L_S;    // single -> i64 (widen+d2i)
              5'b00011: ctrl.fpu_op = FPU_CVT_LU_S;
              default:  ctrl.is_illegal = 1'b1;
            endcase
          end
          7'b110_1000: begin  // FCVT.S.W/S.WU (32) or S.L/S.LU (64) : int -> single (F)
            ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
            case (rs2)
              5'b00000: begin ctrl.fp_is_sp = 1'b1; ctrl.fp_sp_op = SP_FCVT_SW;  end
              5'b00001: begin ctrl.fp_is_sp = 1'b1; ctrl.fp_sp_op = SP_FCVT_SWU; end
              5'b00010: ctrl.fpu_op = FPU_CVT_S_L;    // i64 -> single (i2d+narrow)
              5'b00011: ctrl.fpu_op = FPU_CVT_S_LU;
              default:  ctrl.is_illegal = 1'b1;
            endcase
          end
          7'b111_0000: begin  // FMV.X.W (funct3=0) / FCLASS.S (funct3=1) -> X[rd]
            if (rs2 == 5'b00000 && funct3 == 3'b000) begin
              ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
              ctrl.fp_rs1 = 1'b1; ctrl.fpu_op = FPU_MVXW;
            end else if (rs2 == 5'b00000 && funct3 == 3'b001) begin
              ctrl.reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
              ctrl.fp_rs1 = 1'b1; ctrl.fp_is_sp = 1'b1; ctrl.fp_sp_op = SP_FCLASS;
            end else ctrl.is_illegal = 1'b1;
          end
          7'b111_1000: begin  // FMV.W.X (rs2=0, funct3=0): X[rs1][31:0] NaN-box -> F
            if (rs2 == 5'b00000 && funct3 == 3'b000) begin
              ctrl.fp_reg_write = 1'b1; ctrl.wb_sel = WB_FPU;
              ctrl.fpu_op = FPU_MVWX;    // rs1 from INTEGER regfile
            end else ctrl.is_illegal = 1'b1;
          end
          default: ctrl.is_illegal = 1'b1;
        endcase
      end

      default: ctrl.is_illegal = 1'b1;
    endcase
  end

endmodule

`default_nettype wire
