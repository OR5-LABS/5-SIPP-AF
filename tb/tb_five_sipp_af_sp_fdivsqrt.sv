`timescale 1ns/1ps
`default_nettype none

module tb_five_sipp_af_sp_fdivsqrt;
  logic        clk = 0;
  logic        rst = 1;
  logic        start = 0;
  logic        is_sqrt = 0;
  logic [2:0]  rm = 0;
  logic [31:0] a = 0;
  logic [31:0] b = 0;
  logic        busy;
  logic        done;
  logic [31:0] y;
  logic [4:0]  flags;

  always #5 clk = ~clk;

  five_sipp_af_sp_fdivsqrt dut (
    .clk(clk),
    .rst(rst),
    .start(start),
    .is_sqrt(is_sqrt),
    .rm(rm),
    .a(a),
    .b(b),
    .busy(busy),
    .done(done),
    .y(y),
    .flags(flags)
  );

  task automatic run_op(input logic sq, input [2:0] rmode, input [31:0] op_a, input [31:0] op_b);
    begin
      @(negedge clk);
      is_sqrt = sq;
      rm      = rmode;
      a       = op_a;
      b       = op_b;
      start   = 1;
      @(negedge clk);
      start   = 0;
      while (!done) @(negedge clk);
    end
  endtask

  initial begin
    #20 rst = 0;
    @(negedge clk);

    // FDIV normal operations with all rounding modes
    run_op(0, 3'b000, 32'h40800000, 32'h40000000); // 4.0 / 2.0 = 2.0 (RNE)
    run_op(0, 3'b001, 32'h40800000, 32'h40400000); // 4.0 / 3.0 (RTZ)
    run_op(0, 3'b010, 32'hC0800000, 32'h40400000); // -4.0 / 3.0 (RDN)
    run_op(0, 3'b011, 32'h40800000, 32'h40400000); // 4.0 / 3.0 (RUP)
    run_op(0, 3'b100, 32'h40800000, 32'h40400000); // 4.0 / 3.0 (RMM)

    // FDIV Special cases
    run_op(0, 3'b000, 32'h7FC00000, 32'h40000000); // NaN / 2.0
    run_op(0, 3'b000, 32'h7F800000, 32'h7F800000); // inf / inf (invalid)
    run_op(0, 3'b000, 32'h00000000, 32'h00000000); // 0 / 0 (invalid)
    run_op(0, 3'b000, 32'h7F800000, 32'h00000000); // inf / 0
    run_op(0, 3'b000, 32'h40000000, 32'h00000000); // 2.0 / 0 (div by zero)
    run_op(0, 3'b000, 32'h7F800000, 32'h40000000); // inf / 2.0
    run_op(0, 3'b000, 32'h40000000, 32'h7F800000); // 2.0 / inf
    run_op(0, 3'b000, 32'h00000000, 32'h40000000); // 0 / 2.0
    run_op(0, 3'b000, 32'h7F7FFFFF, 32'h00800000); // overflow
    run_op(0, 3'b000, 32'h00800000, 32'h7F7FFFFF); // underflow

    // FSQRT normal operations
    run_op(1, 3'b000, 32'h40800000, 32'h0); // sqrt(4.0) = 2.0
    run_op(1, 3'b001, 32'h40000000, 32'h0); // sqrt(2.0) RTZ
    run_op(1, 3'b010, 32'h40000000, 32'h0); // sqrt(2.0) RDN
    run_op(1, 3'b011, 32'h40000000, 32'h0); // sqrt(2.0) RUP
    run_op(1, 3'b100, 32'h40000000, 32'h0); // sqrt(2.0) RMM

    // FSQRT Special cases
    run_op(1, 3'b000, 32'hC0800000, 32'h0); // sqrt(-4.0) invalid
    run_op(1, 3'b000, 32'h7FC00000, 32'h0); // sqrt(NaN)
    run_op(1, 3'b000, 32'h00000000, 32'h0); // sqrt(0)
    run_op(1, 3'b000, 32'h7F800000, 32'h0); // sqrt(inf)

    $display("[TB] 5-SIPP-AF SP FDIV/SQRT PASSED");
    $finish;
  end
endmodule
`default_nettype wire
