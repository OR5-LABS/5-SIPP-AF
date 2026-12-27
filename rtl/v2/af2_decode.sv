// af2_decode.sv - RV64IMA, F and D (FPU=1), Zicsr + Zifencei + privileged decoder (after expansion of compressed
// instructions). An illegal compressed instruction arrives as its raw 16 bits, which this decoder
// rejects because bits 1:0 are not 11.
`include "af2_pkg.sv"
module af2_decode import af2_pkg::*, af2_fpu_pkg::*; #(parameter bit FPU = 1'b0) (
  input  wire [31:0] instr,
  output ctl_t       c,
  output logic       uses_rs1, uses_rs2, uses_rs3,
  output logic [5:0] rs1, rs2, rd,      // bit 5: floating-point register
  output logic [63:0] imm
);
  wire [2:0] f3 = instr[14:12];
  wire [6:0] f7 = instr[31:25];
  wire [4:0] f5 = instr[31:27];
  wire [63:0] imm_i = {{52{instr[31]}}, instr[31:20]};
  wire [63:0] imm_s = {{52{instr[31]}}, instr[31:25], instr[11:7]};
  wire [63:0] imm_b = {{52{instr[31]}}, instr[7], instr[30:25], instr[11:8], 1'b0};
  wire [63:0] imm_u = {{32{instr[31]}}, instr[31:12], 12'b0};
  wire [63:0] imm_j = {{44{instr[31]}}, instr[19:12], instr[20], instr[30:21], 1'b0};

  always_comb begin
    c = '0;
    c.alu_op = ALU_ADD; c.md_op = md_op_e'(f3); c.wb_sel = WB_ALU; c.use_imm = 1'b1; c.size = f3[1:0]; c.uns = f3[2];
    uses_rs1 = 1'b1; uses_rs2 = 1'b0; uses_rs3 = 1'b0; imm = imm_i;
    rs1 = {1'b0, instr[19:15]}; rs2 = {1'b0, instr[24:20]}; c.fmt = instr[25];
    case (instr[6:0])
      7'b0110111: begin c.alu_op = ALU_PASS_B; c.reg_we = 1'b1; imm = imm_u; uses_rs1 = 1'b0; end   // LUI
      7'b0010111: begin c.use_pc = 1'b1; c.reg_we = 1'b1; imm = imm_u; uses_rs1 = 1'b0; end          // AUIPC
      7'b1101111: begin c.jal = 1'b1; c.reg_we = 1'b1; c.wb_sel = WB_LINK; imm = imm_j; uses_rs1 = 1'b0; end
      7'b1100111: begin c.jalr = 1'b1; c.reg_we = 1'b1; c.wb_sel = WB_LINK; c.illegal = (f3 != 3'b000); end
      7'b1100011: begin c.branch = 1'b1; imm = imm_b; uses_rs2 = 1'b1; c.illegal = (f3[2:1] == 2'b01); end
      7'b0000011: begin c.load = 1'b1; c.reg_we = 1'b1; c.illegal = (f3 == 3'b111); end
      7'b0100011: begin c.store = 1'b1; imm = imm_s; uses_rs2 = 1'b1; c.illegal = f3[2]; end
      7'b0010011, 7'b0011011: begin                                                                   // OP-IMM(-32)
        c.reg_we = 1'b1; c.w = instr[3];
        case (f3)
          3'b000: c.alu_op = ALU_ADD;
          3'b010: begin c.alu_op = ALU_SLT;  c.illegal = instr[3]; end
          3'b011: begin c.alu_op = ALU_SLTU; c.illegal = instr[3]; end
          3'b100: begin c.alu_op = ALU_XOR;  c.illegal = instr[3]; end
          3'b110: begin c.alu_op = ALU_OR;   c.illegal = instr[3]; end
          3'b111: begin c.alu_op = ALU_AND;  c.illegal = instr[3]; end
          3'b001: begin c.alu_op = ALU_SLL;  c.illegal = (instr[31:26] != 6'd0) || (instr[3] && instr[25]); end
          default: begin c.alu_op = instr[30] ? ALU_SRA : ALU_SRL;
                         c.illegal = instr[31] || (instr[29:26] != 4'd0) || (instr[3] && instr[25]); end
        endcase
      end
      7'b0110011, 7'b0111011: begin                                                                   // OP(-32)
        c.reg_we = 1'b1; c.use_imm = 1'b0; uses_rs2 = 1'b1; c.w = instr[3];
        if (f7 == 7'b0000001) begin
          c.mul = !f3[2]; c.div = f3[2]; if (f3[2]) c.wb_sel = WB_DIV;
          c.illegal = instr[3] && !f3[2] && (f3 != 3'b000);
        end else begin
          case (f3)
            3'b000: c.alu_op = instr[30] ? ALU_SUB : ALU_ADD;
            3'b001: c.alu_op = ALU_SLL;   3'b010: c.alu_op = ALU_SLT;  3'b011: c.alu_op = ALU_SLTU;
            3'b100: c.alu_op = ALU_XOR;   3'b101: c.alu_op = instr[30] ? ALU_SRA : ALU_SRL;
            3'b110: c.alu_op = ALU_OR;    default: c.alu_op = ALU_AND;
          endcase
          c.illegal = !((f7 == 7'd0) || (f7 == 7'b0100000 && (f3 == 3'b000 || f3 == 3'b101))) ||
                      (instr[3] && !(f3 == 3'b000 || f3 == 3'b001 || f3 == 3'b101));
        end
      end
      7'b0101111: begin                                                                               // atomics
        c.reg_we = 1'b1; imm = 64'd0; uses_rs2 = 1'b1; c.uns = 1'b0;
        c.lr = (f5 == 5'b00010); c.sc = (f5 == 5'b00011); c.amo = !c.lr && !c.sc;
        case (f5)
          5'b00010: c.illegal = (instr[24:20] != 5'd0);
          5'b00011, 5'b00001, 5'b00000, 5'b00100, 5'b01100, 5'b01000, 5'b10000, 5'b10100, 5'b11000, 5'b11100: ;
          default: c.illegal = 1'b1;
        endcase
        if (f3[2:1] != 2'b01) c.illegal = 1'b1;
      end
      7'b0001111: begin                                                                               // FENCE, FENCE.I
        uses_rs1 = 1'b0; c.fencei = (f3 == 3'b001); c.illegal = (f3[2:1] != 2'b00);
      end
      7'b1110011: begin
        if (f3 == 3'b000) begin
          if (f7 == 7'b0001001 && instr[11:7] == 5'd0) begin c.sfence = 1'b1; uses_rs2 = 1'b1; end
          else begin
            uses_rs1 = 1'b0;
            case (instr[31:7])
              {12'h000, 13'd0}: c.ecall  = 1'b1;
              {12'h001, 13'd0}: c.ebreak = 1'b1;
              {12'h302, 13'd0}: c.mret   = 1'b1;
              {12'h102, 13'd0}: c.sret   = 1'b1;
              {12'h105, 13'd0}: c.wfi    = 1'b1;
              default: c.illegal = 1'b1;
            endcase
          end
        end else begin
          c.csr = 1'b1; c.reg_we = 1'b1; c.wb_sel = WB_CSR; uses_rs1 = !f3[2]; c.illegal = (f3 == 3'b100);
        end
      end
      7'b0000111: begin c.load = 1'b1; c.reg_we = 1'b1; c.rd_fp = 1'b1; c.fpi = 1'b1; c.uns = 1'b0; c.illegal = !FPU || (f3[2:1] != 2'b01); end   // FLW, FLD
      7'b0100111: begin c.store = 1'b1; imm = imm_s; uses_rs2 = 1'b1; rs2[5] = 1'b1; c.fpi = 1'b1; c.illegal = !FPU || (f3[2:1] != 2'b01); end    // FSW, FSD
      7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111: begin                                           // FMADD, FMSUB, FNMSUB, FNMADD
        c.fpu = 1'b1; c.fpi = 1'b1; c.fp_rm = 1'b1; c.reg_we = 1'b1; c.rd_fp = 1'b1; c.wb_sel = WB_FPU; c.fop = 5'(F_MADD) + {3'd0, instr[3:2]};
        uses_rs2 = 1'b1; uses_rs3 = 1'b1; rs1[5] = 1'b1; rs2[5] = 1'b1; c.illegal = !FPU || instr[26];
      end
      7'b1010011: begin                                                                               // OP-FP
        c.fpu = 1'b1; c.fpi = 1'b1; c.reg_we = 1'b1; c.rd_fp = 1'b1; c.wb_sel = WB_FPU; uses_rs2 = 1'b1; rs1[5] = 1'b1; rs2[5] = 1'b1;
        case (f5)
          5'b00000: begin c.fop = F_ADD; c.fp_rm = 1'b1; end
          5'b00001: begin c.fop = F_SUB; c.fp_rm = 1'b1; end
          5'b00010: begin c.fop = F_MUL; c.fp_rm = 1'b1; end
          5'b00011: begin c.fop = F_DIV; c.fp_rm = 1'b1; end
          5'b01011: begin c.fop = F_SQRT; c.fp_rm = 1'b1; uses_rs2 = 1'b0; c.illegal = (instr[24:20] != 5'd0); end
          5'b00100: begin c.fop = 5'(F_SGNJ) + {3'd0, f3[1:0]}; c.illegal = f3[2] || (&f3[1:0]); end
          5'b00101: begin c.fop = f3[0] ? F_MAX : F_MIN; c.illegal = (f3[2:1] != 2'b00); end
          5'b01000: begin c.fop = F_CVT_FF; c.fp_rm = 1'b1; uses_rs2 = 1'b0; c.illegal = (instr[24:20] != {4'd0, !instr[25]}); end
          5'b10100: begin c.fop = f3[1] ? F_EQ : f3[0] ? F_LT : F_LE; c.rd_fp = 1'b0; c.illegal = f3[2] || (&f3[1:0]); end
          5'b11000: begin c.fop = 5'(F_TO_W) + {3'd0, instr[21:20]}; c.fp_rm = 1'b1; c.rd_fp = 1'b0; uses_rs2 = 1'b0; c.illegal = (instr[24:22] != 3'd0); end
          5'b11010: begin c.fop = 5'(F_FROM_W) + {3'd0, instr[21:20]}; c.fp_rm = 1'b1; rs1[5] = 1'b0; uses_rs2 = 1'b0; c.illegal = (instr[24:22] != 3'd0); end
          5'b11100: begin c.fop = f3[0] ? F_CLASS : F_MV_X; c.rd_fp = 1'b0; uses_rs2 = 1'b0; c.illegal = (f3[2:1] != 2'b00) || (instr[24:20] != 5'd0); end
          5'b11110: begin c.fop = F_MV_F; rs1[5] = 1'b0; uses_rs2 = 1'b0; c.illegal = (f3 != 3'b000) || (instr[24:20] != 5'd0); end
          default: c.illegal = 1'b1;
        endcase
        if (!FPU || instr[26]) c.illegal = 1'b1;
      end
      default: c.illegal = 1'b1;
    endcase
    rd = {c.rd_fp, instr[11:7]};
    if (c.illegal) begin   // no side effect may start before the trap
      c.reg_we = 1'b0; c.load = 1'b0; c.store = 1'b0; c.branch = 1'b0; c.jal = 1'b0; c.jalr = 1'b0; c.mul = 1'b0; c.div = 1'b0;
      c.csr = 1'b0; c.lr = 1'b0; c.sc = 1'b0; c.amo = 1'b0; c.fencei = 1'b0; c.sfence = 1'b0; c.fpu = 1'b0;
    end
  end
endmodule
