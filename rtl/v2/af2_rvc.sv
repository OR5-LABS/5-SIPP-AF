// af2_rvc.sv - expands RV64C to 32-bit instructions.
// Reserved or unsupported encodings are passed on as the raw 16 bits, so that the decoder
// raises an illegal instruction.
module af2_rvc #(parameter bit FPU = 1'b0) (input wire [15:0] i, output logic [31:0] o);
  wire [4:0] rdp = {2'b01, i[4:2]}, rsp = {2'b01, i[9:7]}, rd = i[11:7], r2 = i[6:2];
  wire [5:0] im6 = {i[12], i[6:2]};
  wire [11:0] simm = {{6{i[12]}}, im6};
  wire [11:0] lw_o = {5'd0, i[5], i[12:10], i[6], 2'b00}, ld_o = {4'd0, i[6:5], i[12:10], 3'b000};
  wire [11:0] lwsp = {4'd0, i[3:2], i[12], i[6:4], 2'b00}, ldsp = {3'd0, i[4:2], i[12], i[6:5], 3'b000};
  wire [11:0] swsp = {4'd0, i[8:7], i[12:9], 2'b00}, sdsp = {3'd0, i[9:7], i[12:10], 3'b000};
  wire [11:0] a4  = {2'd0, i[10:7], i[12:11], i[5], i[6], 2'b00};
  wire [11:0] a16 = {{3{i[12]}}, i[4:3], i[5], i[2], i[6], 4'b0000};
  wire [11:1] j   = {i[12], i[8], i[10:9], i[6], i[7], i[2], i[11], i[5:3]};
  wire [8:1]  b   = {i[12], i[6:5], i[2], i[11:10], i[4:3]};
  localparam logic [6:0] OPI = 7'h13, OPIW = 7'h1b, OP = 7'h33, OPW = 7'h3b, LD = 7'h03, ST = 7'h23, FLD = 7'h07, FSD = 7'h27;
  always_comb begin
    o = {16'd0, i};
    case ({i[1:0], i[15:13]})
      5'b00_000: if (a4 != 12'd0) o = {a4, 5'd2, 3'b000, rdp, OPI};                    // c.addi4spn
      5'b00_001: if (FPU) o = {ld_o, rsp, 3'b011, rdp, FLD};                            // c.fld
      5'b00_101: if (FPU) o = {ld_o[11:5], rdp, rsp, 3'b011, ld_o[4:0], FSD};           // c.fsd
      5'b00_010: o = {lw_o, rsp, 3'b010, rdp, LD};                                      // c.lw
      5'b00_011: o = {ld_o, rsp, 3'b011, rdp, LD};                                      // c.ld
      5'b00_110: o = {lw_o[11:5], rdp, rsp, 3'b010, lw_o[4:0], ST};                     // c.sw
      5'b00_111: o = {ld_o[11:5], rdp, rsp, 3'b011, ld_o[4:0], ST};                     // c.sd
      5'b01_000: o = {simm, rd, 3'b000, rd, OPI};                                       // c.addi / c.nop
      5'b01_001: if (rd != 5'd0) o = {simm, rd, 3'b000, rd, OPIW};                      // c.addiw
      5'b01_010: o = {simm, 5'd0, 3'b000, rd, OPI};                                     // c.li
      5'b01_011: if (im6 != 6'd0) o = (rd == 5'd2) ? {a16, 5'd2, 3'b000, 5'd2, OPI}     // c.addi16sp
                                                   : {{15{i[12]}}, i[6:2], rd, 7'h37};  // c.lui
      5'b01_100: case (i[11:10])
        2'b00: o = {6'b000000, im6, rsp, 3'b101, rsp, OPI};                             // c.srli
        2'b01: o = {6'b010000, im6, rsp, 3'b101, rsp, OPI};                             // c.srai
        2'b10: o = {simm, rsp, 3'b111, rsp, OPI};                                       // c.andi
        default: case ({i[12], i[6:5]})
          3'b000: o = {7'h20, rdp, rsp, 3'b000, rsp, OP};                               // c.sub
          3'b001: o = {7'h00, rdp, rsp, 3'b100, rsp, OP};                               // c.xor
          3'b010: o = {7'h00, rdp, rsp, 3'b110, rsp, OP};                               // c.or
          3'b011: o = {7'h00, rdp, rsp, 3'b111, rsp, OP};                               // c.and
          3'b100: o = {7'h20, rdp, rsp, 3'b000, rsp, OPW};                              // c.subw
          3'b101: o = {7'h00, rdp, rsp, 3'b000, rsp, OPW};                              // c.addw
          default: ;
        endcase
      endcase
      5'b01_101: o = {j[11], j[10:1], j[11], {8{j[11]}}, 5'd0, 7'h6f};                  // c.j
      5'b01_110: o = {{4{b[8]}}, b[7:5], 5'd0, rsp, 3'b000, b[4:1], b[8], 7'h63};       // c.beqz
      5'b01_111: o = {{4{b[8]}}, b[7:5], 5'd0, rsp, 3'b001, b[4:1], b[8], 7'h63};       // c.bnez
      5'b10_000: o = {6'b000000, im6, rd, 3'b001, rd, OPI};                             // c.slli
      5'b10_001: if (FPU) o = {ldsp, 5'd2, 3'b011, rd, FLD};                            // c.fldsp
      5'b10_101: if (FPU) o = {sdsp[11:5], r2, 5'd2, 3'b011, sdsp[4:0], FSD};           // c.fsdsp
      5'b10_010: if (rd != 5'd0) o = {lwsp, 5'd2, 3'b010, rd, LD};                      // c.lwsp
      5'b10_011: if (rd != 5'd0) o = {ldsp, 5'd2, 3'b011, rd, LD};                      // c.ldsp
      5'b10_100: if (r2 == 5'd0) begin
                   if (rd != 5'd0)   o = {12'd0, rd, 3'b000, 4'd0, i[12], 7'h67};       // c.jr / c.jalr
                   else if (i[12])   o = 32'h0010_0073;                                 // c.ebreak
                 end else o = {7'd0, r2, i[12] ? rd : 5'd0, 3'b000, rd, OP};            // c.mv / c.add
      5'b10_110: o = {swsp[11:5], r2, 5'd2, 3'b010, swsp[4:0], ST};                     // c.swsp
      5'b10_111: o = {sdsp[11:5], r2, 5'd2, 3'b011, sdsp[4:0], ST};                     // c.sdsp
      default: ;
    endcase
  end
endmodule
