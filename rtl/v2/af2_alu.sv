// af2_alu.sv - RV64I ALU: one adder (also for comparisons), one right shifter (left shifts run
// through it bit-reversed), logic. w selects the 32-bit operations.
`include "af2_pkg.sv"
module af2_alu import af2_pkg::*; (
  input  alu_op_e    op,
  input  wire        w,
  input  wire [63:0] a, b,
  output wire [63:0] y
);
  function automatic [63:0] rev(input [63:0] v); for (int i = 0; i < 64; i++) rev[i] = v[63-i]; endfunction
  wire        cmp = (op == ALU_SLT) || (op == ALU_SLTU);
  wire        sub = (op == ALU_SUB) || cmp;
  wire [64:0] sum = {1'b0, a} + {1'b0, b ^ {64{sub}}} + {64'd0, sub};
  wire        ltu = !sum[64];
  wire        lt  = (op == ALU_SLT && (a[63] ^ b[63])) ? a[63] : ltu;

  wire        left = (op == ALU_SLL);
  wire        sgn  = (op == ALU_SRA) && (w ? a[31] : a[63]);
  wire [5:0]  sh   = {b[5] && !w, b[4:0]};
  wire [63:0] ra   = w ? {{32{sgn}}, a[31:0]} : a;
  wire [63:0] sin  = left ? rev(a) : ra;
  wire signed [64:0] sx = {sgn, sin};
  wire [64:0] shx  = sx >>> sh;
  wire [63:0] shr  = shx[63:0];
  wire [63:0] sout = left ? rev(shr) : shr;

  logic [63:0] lgc;
  always_comb case (op)
    ALU_AND: lgc = a & b;
    ALU_OR:  lgc = a | b;
    ALU_XOR: lgc = a ^ b;
    ALU_PASS_B: lgc = b;
    default: lgc = 64'd0;
  endcase
  wire s_add = (op == ALU_ADD) || (op == ALU_SUB);
  wire s_sh  = left || (op == ALU_SRL) || (op == ALU_SRA);
  wire [63:0] r = ({64{s_add}} & sum[63:0]) | ({64{s_sh}} & sout) | {63'd0, cmp & lt} | lgc;
  assign y = {w ? {32{r[31]}} : r[63:32], r[31:0]};
endmodule
