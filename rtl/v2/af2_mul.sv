// af2_mul.sv - pipelined 64x64 multiplier: 12 partial products (24x17 bits, one DSP48 each) are
// registered at the end of EX and summed in MEM. Partial products that do not overlap share a
// row, so only six rows are added; the signed ones are always the top of their row.
`include "af2_pkg.sv"
module af2_mul import af2_pkg::*; (
  input  wire         clk, en,
  input  md_op_e      op,
  input  wire         w,
  input  wire  [63:0] a, b,
  output wire  [63:0] y            // one cycle later
);
  wire sa = (op == MD_MULH) || (op == MD_MULHSU), sb = (op == MD_MULH);
  wire signed [24:0] ac [0:2];
  wire signed [17:0] bc [0:3];
  assign ac[0] = {1'b0, a[23:0]};
  assign ac[1] = {1'b0, a[47:24]};
  assign ac[2] = {{9{sa & a[63]}}, a[63:48]};
  assign bc[0] = {1'b0, b[16:0]};
  assign bc[1] = {1'b0, b[33:17]};
  assign bc[2] = {1'b0, b[50:34]};
  assign bc[3] = {{5{sb & b[63]}}, b[63:51]};
  (* use_dsp = "yes" *) logic signed [42:0] p [0:2][0:3];
  logic hi, w_q;
  always_ff @(posedge clk) if (en) begin
    for (int i = 0; i < 3; i++) for (int j = 0; j < 4; j++) p[i][j] <= ac[i] * bc[j];
    hi <= (op != MD_MUL); w_q <= w;
  end
  // product i,j has weight 24*i + 17*j; rows start at the weight given on the right
  wire [127:0] r0 = {{3{p[2][2][42]}}, p[2][2], p[1][1][40:0], p[0][0][40:0]};     // 82, 41, 0
  wire [127:0] r1 = {p[2][3][28:0], p[1][2][40:0], p[0][1][40:0], 17'd0};          // 99, 58, 17
  wire [127:0] r2 = {{20{p[2][1][42]}}, p[2][1], p[1][0][40:0], 24'd0};            // 65, 24
  wire [127:0] r3 = {{10{p[1][3][42]}}, p[1][3], p[0][2][40:0], 34'd0};            // 75, 34
  wire [127:0] r4 = {{37{p[2][0][42]}}, p[2][0], 48'd0};
  wire [127:0] r5 = {{34{p[0][3][42]}}, p[0][3], 51'd0};
  wire [127:0] t0 = r0 + r1 + r2, t1 = r3 + r4 + r5;
  wire [127:0] s  = t0 + t1;
  assign y = hi ? s[127:64] : {w_q ? {32{s[31]}} : s[63:32], s[31:0]};
endmodule
