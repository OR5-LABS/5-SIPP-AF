// ============================================================================
// tb_fpu_dp.sv — self-checking testbench for five_sipp_af_fpu_dp (binary64
// FADD.D / FSUB.D / FMUL.D).  Golden expected bit patterns are hand/Python
// computed IEEE-754 binary64 results (round-to-nearest-even).  Runs under
// Icarus Verilog 12; no reals, no $-system FP functions.
//
//   iverilog -g2012 -o sim/tb_fpu_dp rtl/core/five_sipp_af_fpu_dp.sv tb/tb_fpu_dp.sv
//   vvp sim/tb_fpu_dp
// ============================================================================
`timescale 1ns/1ps
`include "five_sipp_af_fpu_dp.sv"

module tb_fpu_dp;
  import five_sipp_af_fpu_dp_pkg::*;

  dp_op_e      op;
  logic [2:0]  rm;
  logic [63:0] a, b, y;
  logic [4:0]  flags;

  five_sipp_af_fpu_dp dut(.op(op), .rm(rm), .a(a), .b(b), .y(y), .flags(flags));

  integer errors = 0;
  integer count  = 0;

  task automatic chk(input dp_op_e o, input [63:0] av, input [63:0] bv,
                     input [63:0] exp, input [255:0] name);
    begin
      op = o; rm = 3'b000; a = av; b = bv; #1;
      count = count + 1;
      if (y !== exp) begin
        errors = errors + 1;
        $display("FAIL %0s: a=%016h b=%016h  y=%016h exp=%016h", name, av, bv, y, exp);
      end else begin
        $display("PASS %0s: y=%016h", name, y);
      end
    end
  endtask

  initial begin
    // ---- ADD.D ----
    chk(DP_ADD, 64'h3FF8000000000000, 64'h4002000000000000, 64'h400E000000000000, "add 1.5+2.25=3.75");
    chk(DP_ADD, 64'h4008000000000000, 64'h3FE0000000000000, 64'h400C000000000000, "add 3.0+0.5=3.5");
    chk(DP_ADD, 64'h3FF0000000000000, 64'hBFF0000000000000, 64'h0000000000000000, "add 1.0-1.0=0.0");
    chk(DP_ADD, 64'hC004000000000000, 64'hC004000000000000, 64'hC014000000000000, "add -2.5-2.5=-5.0");
    chk(DP_ADD, 64'h4059000000000000, 64'h0000000000000000, 64'h4059000000000000, "add 100+0=100");
    chk(DP_ADD, 64'h7FE1CCF385EBC8A0, 64'h7FE1CCF385EBC8A0, 64'h7FF0000000000000, "add 1e308+1e308=inf");
    chk(DP_ADD, 64'h3FB999999999999A, 64'h3FC999999999999A, 64'h3FD3333333333334, "add 0.1+0.2=RNE");

    // ---- SUB.D ----
    chk(DP_SUB, 64'h4014000000000000, 64'h4000000000000000, 64'h4008000000000000, "sub 5-2=3");
    chk(DP_SUB, 64'h3FF8000000000000, 64'h4002000000000000, 64'hBFE8000000000000, "sub 1.5-2.25=-0.75");
    chk(DP_SUB, 64'h3FB999999999999A, 64'h3FB999999999999A, 64'h0000000000000000, "sub 0.1-0.1=0");

    // ---- MUL.D ----
    chk(DP_MUL, 64'h3FF8000000000000, 64'h4000000000000000, 64'h4008000000000000, "mul 1.5*2.0=3.0");
    chk(DP_MUL, 64'h3FF8000000000000, 64'h4002000000000000, 64'h400B000000000000, "mul 1.5*2.25=3.375");
    chk(DP_MUL, 64'hC008000000000000, 64'h4000000000000000, 64'hC018000000000000, "mul -3*2=-6");
    chk(DP_MUL, 64'h0000000000000000, 64'h4014000000000000, 64'h0000000000000000, "mul 0*5=0");
    chk(DP_MUL, 64'h4000000000000000, 64'h3FE0000000000000, 64'h3FF0000000000000, "mul 2*0.5=1");
    chk(DP_MUL, 64'h3FF199999999999A, 64'h3FF199999999999A, 64'h3FF35C28F5C28F5D, "mul 1.1*1.1=RNE");
    chk(DP_MUL, 64'h6974E718D7D7625A, 64'h6974E718D7D7625A, 64'h7FF0000000000000, "mul 1e200*1e200=inf");

    $display("--------------------------------------------------");
    if (errors == 0)
      $display("TB_FPU_DP: ALL %0d TESTS PASSED", count);
    else
      $display("TB_FPU_DP: %0d/%0d FAILED", errors, count);
    $finish;
  end
endmodule
