// tb_five_sipp_af_alu.sv — Unit coverage testbench for five_sipp_af_alu
`timescale 1ns/1ps
`include "five_sipp_af_pkg.sv"

module tb_five_sipp_af_alu;
  import five_sipp_af_pkg::*;

  logic [63:0] a, b;
  alu_op_t op;
  logic [63:0] result;
  logic zero;

  five_sipp_af_alu dut (
    .a(a),
    .b(b),
    .op(op),
    .result(result),
    .zero(zero)
  );

  initial begin
    int op_idx;
    for (op_idx = 0; op_idx <= 31; op_idx = op_idx + 1) begin
      op = alu_op_t'(op_idx);
      a = 64'hA5A5_5A5A_A5A5_5A5A; b = 64'h0F0F_F0F0_0F0F_F0F0; #1;
      a = 64'h0000_0000_0000_0000; b = 64'hFFFF_FFFF_FFFF_FFFF; #1;
      a = 64'h8000_0000_0000_0000; b = 64'h7FFF_FFFF_FFFF_FFFF; #1;
      a = 64'h0000_0000_0000_0001; b = 64'd5;                   #1;
      a = 64'hFFFF_FFFF_8000_0000; b = 64'hFFFF_FFFF_FFFF_FFFF; #1;
    end
    $finish;
  end
endmodule
