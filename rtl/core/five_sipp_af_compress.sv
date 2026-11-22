// ============================================================================
// five_sipp_af_compress.sv — RV64C 16-bit → 32-bit instruction expander.
//
// RV64C-specific encoding differences vs RV32C:
//   Q0 funct3=011 → C.LD   (RV32 had C.FLW)
//   Q0 funct3=111 → C.SD   (RV32 had C.FSW)
//   Q1 funct3=001 → C.ADDIW (RV32 had C.JAL)
//   Q2 funct3=011 → C.LDSP (RV32 had C.FLWSP)
//   Q2 funct3=111 → C.SDSP (RV32 had C.FSWSP)
// Other slots are common across RV32C / RV64C.
// ============================================================================

`default_nettype none

module five_sipp_af_compress (
  input  logic [15:0] instr16,
  output logic [31:0] instr32,
  output logic        is_compressed,
  output logic        decomp_illegal
);

  function automatic logic [4:0] rp (input logic [2:0] bits);
    rp = {2'b01, bits};
  endfunction

  logic [2:0] funct3;
  logic [1:0] quadrant;
  logic [4:0] rs2_full, rd_full, rs2_p, rd_p;
  assign funct3   = instr16[15:13];
  assign quadrant = instr16[1:0];
  assign rs2_full = instr16[6:2];
  assign rd_full  = instr16[11:7];
  assign rs2_p    = rp(instr16[4:2]);
  assign rd_p     = rp(instr16[9:7]);

  assign is_compressed = (instr16[1:0] != 2'b11);

  // Common immediates
  logic [9:0]   nzuimm;        // Q0 C.ADDI4SPN
  logic [6:2]   lw_off;        // Q0 C.LW / C.SW
  logic [7:3]   ld_off;        // Q0 C.LD / C.SD (RV64)
  logic [5:0]   nzimm6;
  logic [11:1]  j_off;
  logic [9:4]   nzimm16;       // C.ADDI16SP
  logic [5:0]   lui_nzimm;
  logic [8:1]   b_off;
  logic [5:0]   shamt6;
  logic [7:2]   lwsp_off;
  logic [7:2]   swsp_off;
  logic [8:3]   ldsp_off;      // RV64 LDSP
  logic [8:3]   sdsp_off;      // RV64 SDSP

  always_comb begin
    instr32 = {16'b0, instr16};
    decomp_illegal = 1'b0;
    nzuimm = 10'h0;  lw_off = 5'h0;  ld_off = 5'h0;
    nzimm6 = 6'h0;   j_off = 11'h0;  nzimm16 = 6'h0;
    lui_nzimm = 6'h0; b_off = 8'h0;  shamt6 = 6'h0;
    lwsp_off = 6'h0; swsp_off = 6'h0; ldsp_off = 6'h0; sdsp_off = 6'h0;

    if (is_compressed) begin
      case (quadrant)

        // ====================================================================
        // Quadrant 0
        // ====================================================================
        2'b00: begin
          case (funct3)
            3'b000: begin   // C.ADDI4SPN
              nzuimm = {instr16[10:7], instr16[12:11], instr16[5], instr16[6], 2'b00};
              if (nzuimm == 10'h0) begin instr32 = 32'h0; decomp_illegal = 1'b1; end
              // rd' is instr16[4:2] (the rs2' position), not instr16[9:7].
              else instr32 = {2'b00, nzuimm, 5'd2, 3'b000, rs2_p, 7'b001_0011};
            end
            3'b010: begin   // C.LW
              lw_off = {instr16[5], instr16[12:10], instr16[6]};
              instr32 = {5'b0, lw_off, 2'b00, rd_p, 3'b010, rs2_p, 7'b000_0011};
            end
            3'b001: begin   // C.FLD (D): same offset form as C.LD, LOAD-FP opcode
              ld_off = {instr16[6:5], instr16[12:10]};
              instr32 = {4'b0, ld_off, 3'b000, rd_p, 3'b011, rs2_p, 7'b000_0111};
            end
            3'b011: begin   // C.LD (RV64)
              ld_off = {instr16[6:5], instr16[12:10]};
              instr32 = {4'b0, ld_off, 3'b000, rd_p, 3'b011, rs2_p, 7'b000_0011};
            end
            3'b101: begin   // C.FSD (D): same offset form as C.SD, STORE-FP opcode
              ld_off = {instr16[6:5], instr16[12:10]};
              instr32 = {4'b0, ld_off[7:5], rs2_p, rd_p,
                         3'b011, ld_off[4:3], 3'b000, 7'b010_0111};
            end
            3'b110: begin   // C.SW
              lw_off = {instr16[5], instr16[12:10], instr16[6]};
              instr32 = {5'b0, lw_off[6], lw_off[5], rs2_p, rd_p,
                         3'b010, lw_off[4:2], 2'b00, 7'b010_0011};
            end
            3'b111: begin   // C.SD (RV64)
              ld_off = {instr16[6:5], instr16[12:10]};
              instr32 = {4'b0, ld_off[7:5], rs2_p, rd_p,
                         3'b011, ld_off[4:3], 3'b000, 7'b010_0011};
            end
            default: begin instr32 = 32'h0; decomp_illegal = 1'b1; end
          endcase
        end

        // ====================================================================
        // Quadrant 1
        // ====================================================================
        2'b01: begin
          case (funct3)
            3'b000: begin   // C.NOP / C.ADDI
              nzimm6 = {instr16[12], instr16[6:2]};
              instr32 = {{6{nzimm6[5]}}, nzimm6, rd_full, 3'b000, rd_full, 7'b001_0011};
            end
            3'b001: begin   // C.ADDIW (RV64; was C.JAL on RV32)
              if (rd_full == 5'd0) begin
                instr32 = 32'h0; decomp_illegal = 1'b1;
              end else begin
                nzimm6 = {instr16[12], instr16[6:2]};
                instr32 = {{6{nzimm6[5]}}, nzimm6, rd_full, 3'b000, rd_full, 7'b001_1011};
              end
            end
            3'b010: begin   // C.LI
              nzimm6 = {instr16[12], instr16[6:2]};
              instr32 = {{6{nzimm6[5]}}, nzimm6, 5'd0, 3'b000, rd_full, 7'b001_0011};
            end
            3'b011: begin   // C.ADDI16SP / C.LUI
              if (rd_full == 5'd2) begin
                nzimm16 = {instr16[12], instr16[4:3], instr16[5], instr16[2], instr16[6]};
                if (nzimm16 == 6'h0) begin instr32 = 32'h0; decomp_illegal = 1'b1; end
                else instr32 = {{2{nzimm16[9]}}, nzimm16, 4'b0000, 5'd2, 3'b000, 5'd2, 7'b001_0011};
              end else if (rd_full == 5'd0) begin
                instr32 = 32'h0; decomp_illegal = 1'b1;
              end else begin
                lui_nzimm = {instr16[12], instr16[6:2]};
                if (lui_nzimm == 6'h0) begin instr32 = 32'h0; decomp_illegal = 1'b1; end
                else instr32 = {{14{lui_nzimm[5]}}, lui_nzimm, rd_full, 7'b011_0111};
              end
            end
            3'b100: begin   // C.SRLI / C.SRAI / C.ANDI / C.SUB/XOR/OR/AND
              shamt6 = {instr16[12], instr16[6:2]};
              case (instr16[11:10])
                2'b00: instr32 = {6'b000_000, shamt6, rd_p, 3'b101, rd_p, 7'b001_0011};
                2'b01: instr32 = {6'b010_000, shamt6, rd_p, 3'b101, rd_p, 7'b001_0011};
                2'b10: instr32 = {{6{shamt6[5]}}, shamt6, rd_p, 3'b111, rd_p, 7'b001_0011};
                2'b11: begin
                  case ({instr16[12], instr16[6:5]})
                    3'b000: instr32 = {7'b010_0000, rs2_p, rd_p, 3'b000, rd_p, 7'b011_0011};
                    3'b001: instr32 = {7'b000_0000, rs2_p, rd_p, 3'b100, rd_p, 7'b011_0011};
                    3'b010: instr32 = {7'b000_0000, rs2_p, rd_p, 3'b110, rd_p, 7'b011_0011};
                    3'b011: instr32 = {7'b000_0000, rs2_p, rd_p, 3'b111, rd_p, 7'b011_0011};
                    // RV64 C.SUBW / C.ADDW (OP-32)
                    3'b100: instr32 = {7'b010_0000, rs2_p, rd_p, 3'b000, rd_p, 7'b011_1011};
                    3'b101: instr32 = {7'b000_0000, rs2_p, rd_p, 3'b000, rd_p, 7'b011_1011};
                    default: begin instr32 = 32'h0; decomp_illegal = 1'b1; end
                  endcase
                end
              endcase
            end
            3'b101: begin   // C.J
              j_off = {instr16[12], instr16[8], instr16[10:9], instr16[6],
                       instr16[7],  instr16[2], instr16[11],   instr16[5:3]};
              instr32 = {j_off[11], j_off[10:1], j_off[11], {8{j_off[11]}},
                         5'd0, 7'b110_1111};
            end
            3'b110: begin   // C.BEQZ
              b_off = {instr16[12], instr16[6:5], instr16[2],
                       instr16[11:10], instr16[4:3]};
              // B-type: imm[12|10:5] rs2 rs1 funct3 imm[4:1|11] opcode, with
              // imm[12:9] = sign (b_off[8]) and imm[8:5] = b_off[8:5].
              instr32 = {b_off[8], {3{b_off[8]}}, b_off[7:5], 5'd0, rd_p,
                         3'b000, b_off[4:1], b_off[8], 7'b110_0011};
            end
            3'b111: begin   // C.BNEZ
              b_off = {instr16[12], instr16[6:5], instr16[2],
                       instr16[11:10], instr16[4:3]};
              instr32 = {b_off[8], {3{b_off[8]}}, b_off[7:5], 5'd0, rd_p,
                         3'b001, b_off[4:1], b_off[8], 7'b110_0011};
            end
            default: begin instr32 = 32'h0; decomp_illegal = 1'b1; end
          endcase
        end

        // ====================================================================
        // Quadrant 2
        // ====================================================================
        2'b10: begin
          case (funct3)
            3'b000: begin   // C.SLLI
              shamt6 = {instr16[12], instr16[6:2]};
              if (shamt6 == 6'h0) begin instr32 = 32'h0; decomp_illegal = 1'b1; end
              else instr32 = {6'b000_000, shamt6, rd_full, 3'b001, rd_full, 7'b001_0011};
            end
            3'b010: begin   // C.LWSP
              lwsp_off = {instr16[3:2], instr16[12], instr16[6:4]};
              if (rd_full == 5'd0) begin instr32 = 32'h0; decomp_illegal = 1'b1; end
              else instr32 = {4'b0, lwsp_off, 2'b00, 5'd2, 3'b010, rd_full, 7'b000_0011};
            end
            3'b001: begin   // C.FLDSP (D): same offset form as C.LDSP, LOAD-FP opcode
              ldsp_off = {instr16[4:2], instr16[12], instr16[6:5]};
              instr32 = {3'b0, ldsp_off, 3'b000, 5'd2, 3'b011, rd_full, 7'b000_0111};
            end
            3'b011: begin   // C.LDSP (RV64)
              ldsp_off = {instr16[4:2], instr16[12], instr16[6:5]};
              if (rd_full == 5'd0) begin instr32 = 32'h0; decomp_illegal = 1'b1; end
              else instr32 = {3'b0, ldsp_off, 3'b000, 5'd2, 3'b011, rd_full, 7'b000_0011};
            end
            3'b100: begin   // C.JR / C.MV / C.EBREAK / C.JALR / C.ADD
              if (!instr16[12]) begin
                if (rs2_full == 5'd0) begin
                  if (rd_full == 5'd0) begin instr32 = 32'h0; decomp_illegal = 1'b1; end
                  else instr32 = {12'h0, rd_full, 3'b000, 5'd0, 7'b110_0111};
                end else begin
                  instr32 = {7'b000_0000, rs2_full, 5'd0, 3'b000, rd_full, 7'b011_0011};
                end
              end else begin
                if (rs2_full == 5'd0) begin
                  if (rd_full == 5'd0) instr32 = 32'h0010_0073;       // C.EBREAK
                  else                 instr32 = {12'h0, rd_full, 3'b000, 5'd1, 7'b110_0111};
                end else begin
                  instr32 = {7'b000_0000, rs2_full, rd_full, 3'b000, rd_full, 7'b011_0011};
                end
              end
            end
            3'b110: begin   // C.SWSP
              swsp_off = {instr16[8:7], instr16[12:9]};
              instr32 = {4'b0, swsp_off[7:6], swsp_off[5], rs2_full,
                         5'd2, 3'b010, swsp_off[4:2], 2'b00, 7'b010_0011};
            end
            3'b101: begin   // C.FSDSP (D): same offset form as C.SDSP, STORE-FP opcode
              sdsp_off = {instr16[9:7], instr16[12:10]};
              instr32 = {3'b0, sdsp_off[8:5], rs2_full,
                         5'd2, 3'b011, sdsp_off[4:3], 3'b000, 7'b010_0111};
            end
            3'b111: begin   // C.SDSP (RV64)
              sdsp_off = {instr16[9:7], instr16[12:10]};
              instr32 = {3'b0, sdsp_off[8:5], rs2_full,
                         5'd2, 3'b011, sdsp_off[4:3], 3'b000, 7'b010_0011};
            end
            default: begin instr32 = 32'h0; decomp_illegal = 1'b1; end
          endcase
        end

        default: begin instr32 = {16'b0, instr16}; decomp_illegal = 1'b0; end
      endcase
    end
  end

endmodule

`default_nettype wire
