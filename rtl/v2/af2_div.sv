// af2_div.sv - DIV/REM(U)(W): restoring division of absolute values, two quotient bits per cycle.
// The dividend is first aligned to the divisor, so small quotients finish early.
// start: one-cycle pulse; done: one-cycle pulse with the result; kill abandons the operation.
`include "af2_pkg.sv"
module af2_div import af2_pkg::*; (
  input  wire         clk, rst, start, kill,
  input  md_op_e      op,
  input  wire         w,
  input  wire  [63:0] a, b,
  output logic        done,
  output wire  [63:0] result
);
  typedef enum logic [2:0] { IDLE, NORM, ALIGN, DIV, FIN } st_e;
  st_e st;
  logic want_rem, neg, dz, w_q;
  logic [63:0] dd, dv, rem, rest, quot, res;
  logic [6:0]  cnt;
  logic [5:0]  k_q;

  wire sgn = (op == MD_DIV) || (op == MD_REM);
  wire [63:0] ax = w ? {{32{sgn & a[31]}}, a[31:0]} : a;
  wire [63:0] bx = w ? {{32{sgn & b[31]}}, b[31:0]} : b;
  wire        an = sgn & ax[63], bn = sgn & bx[63];

  function automatic logic [5:0] msb(input logic [63:0] v);
    logic [31:0] t5; logic [15:0] t4; logic [7:0] t3; logic [3:0] t2; logic [1:0] t1;
    msb[5] = |v[63:32]; t5 = msb[5] ? v[63:32] : v[31:0];
    msb[4] = |t5[31:16]; t4 = msb[4] ? t5[31:16] : t5[15:0];
    msb[3] = |t4[15:8]; t3 = msb[3] ? t4[15:8] : t4[7:0];
    msb[2] = |t3[7:4]; t2 = msb[2] ? t3[7:4] : t3[3:0];
    msb[1] = |t2[3:2]; t1 = msb[1] ? t2[3:2] : t2[1:0];
    msb[0] = t1[1];
  endfunction
  wire [6:0]   k     = {1'b0, msb(dd)} - {1'b0, msb(dv)};      // k[6]: |a| < |b|
  wire [127:0] align = {64'd0, dd} << (6'd63 - k_q);           // remainder starts at |a| >> (k+1)

  wire [64:0] s1 = {rem, rest[63]}, d1 = s1 - {1'b0, dv};
  wire [63:0] r1 = d1[64] ? s1[63:0] : d1[63:0];
  wire [64:0] s2 = {r1, rest[62]}, d2 = s2 - {1'b0, dv};
  wire [63:0] r2 = d2[64] ? s2[63:0] : d2[63:0];
  wire        one    = (cnt == 7'd1);
  wire [63:0] rem_n  = one ? r1 : r2;
  wire [63:0] quot_n = one ? {quot[62:0], ~d1[64]} : {quot[61:0], ~d1[64], ~d2[64]};

  assign result = {w_q ? {32{res[31]}} : res[63:32], res[31:0]};
  // Operands are taken in every idle cycle and res in every NORM cycle, so that neither the start condition nor
  // the comparison of the operands has to enable these registers.
  always_ff @(posedge clk) begin
    if (st == IDLE && !done) begin
      want_rem <= op[1]; w_q <= w; neg <= op[1] ? an : (an ^ bn); dz <= (bx == 64'd0);
      dd <= an ? -ax : ax; dv <= bn ? -bx : bx;
    end
    done <= 1'b0;
    if (rst || kill) st <= IDLE;
    else case (st)
      IDLE: if (start) st <= NORM;
      NORM: begin
        res <= want_rem ? dd : {64{dz}};
        k_q <= k[5:0]; cnt <= {1'b0, k[5:0]} + 7'd1; quot <= '0; st <= ALIGN;
        if (dz || k[6]) begin           // x/0 = -1, x%0 = x; |a| < |b|: 0 and a (res is set below)
          if (want_rem && neg) st <= FIN; else begin done <= 1'b1; st <= IDLE; end
        end
      end
      ALIGN: begin {rem, rest} <= align; st <= DIV; end
      DIV: begin
        rem <= rem_n; quot <= quot_n; rest <= rest << 2; cnt <= cnt - 7'd2;
        if (cnt <= 7'd2) begin
          res <= want_rem ? rem_n : quot_n;
          if (neg) st <= FIN; else begin done <= 1'b1; st <= IDLE; end
        end
      end
      default: begin res <= -res; done <= 1'b1; st <= IDLE; end
    endcase
  end
endmodule
