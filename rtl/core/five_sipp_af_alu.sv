// ============================================================================
// five_sipp_af_alu.sv — 64-bit ALU for RV64IMAC + custom DOT8.
//   Full-width RV64I/M ops on 64-bit operands.
//   W-suffix RV64 narrow ops sign-extend a 32-bit result back to 64 bits.
//   ALU_DOT8 reads the lower 32 bits of each source as int8x4 and produces
//   a sign-extended 32-bit result in the low half (lane primitive for INT8 NN).
// ============================================================================

`default_nettype none

module five_sipp_af_alu
  import five_sipp_af_pkg::*;
(
  input  logic [63:0] a,
  input  logic [63:0] b,
  input  alu_op_t     op,
  output logic [63:0] result,
  output logic        zero
);

  logic signed [63:0]  a_s, b_s;
  assign a_s = $signed(a);
  assign b_s = $signed(b);

  // 32-bit views for W-ops
  logic        [31:0] a32, b32;
  logic signed [31:0] a32_s, b32_s;
  assign a32   = a[31:0];
  assign b32   = b[31:0];
  assign a32_s = $signed(a[31:0]);
  assign b32_s = $signed(b[31:0]);

  // 128-bit products for MUL family
  logic signed [127:0] mul_ss;
  logic        [127:0] mul_uu;
  logic signed [127:0] mul_su;
  assign mul_ss = $signed({{64{a[63]}}, a}) * $signed({{64{b[63]}}, b});
  assign mul_uu = {64'b0, a} * {64'b0, b};
  assign mul_su = $signed({{64{a[63]}}, a}) * $signed({65'b0, b});

  // 64-bit division special cases
  logic div_by_zero64, div_overflow64;
  assign div_by_zero64  = (b == 64'h0);
  assign div_overflow64 = (a == 64'h8000_0000_0000_0000) && (b == 64'hFFFF_FFFF_FFFF_FFFF);

  // 32-bit division special cases (for W-ops)
  logic div_by_zero32, div_overflow32;
  assign div_by_zero32  = (b32 == 32'h0);
  assign div_overflow32 = (a32 == 32'h8000_0000) && (b32 == 32'hFFFF_FFFF);

  // 32-bit W-op results, signed-extended to 64
  logic [31:0] w_addw, w_subw, w_sllw, w_srlw, w_sraw, w_mulw;
  logic [31:0] w_divw, w_divuw, w_remw, w_remuw;

  assign w_addw = a32 + b32;
  assign w_subw = a32 - b32;
  assign w_sllw = a32 << b[4:0];
  assign w_srlw = a32 >> b[4:0];
  assign w_sraw = $unsigned(a32_s >>> b[4:0]);

  logic signed [63:0] mulw_ss;
  assign mulw_ss = $signed({{32{a32_s[31]}}, a32_s}) *
                   $signed({{32{b32_s[31]}}, b32_s});
  assign w_mulw  = mulw_ss[31:0];

  always_comb begin
    w_divw  = div_by_zero32 ? 32'hFFFF_FFFF :
              div_overflow32 ? 32'h8000_0000 :
                               $unsigned(a32_s / b32_s);
    w_divuw = div_by_zero32 ? 32'hFFFF_FFFF : (a32 / b32);
    w_remw  = div_by_zero32 ? a32 :
              div_overflow32 ? 32'h0 :
                               $unsigned(a32_s % b32_s);
    w_remuw = div_by_zero32 ? a32 : (a32 % b32);
  end

  // ---- AI-native DOT8: signed int8x4 dot product on lower 32 bits ---------
  logic signed [7:0]  a_b0, a_b1, a_b2, a_b3;
  logic signed [7:0]  b_b0, b_b1, b_b2, b_b3;
  logic signed [16:0] dot8;
  assign a_b0 = a[ 7: 0]; assign a_b1 = a[15: 8];
  assign a_b2 = a[23:16]; assign a_b3 = a[31:24];
  assign b_b0 = b[ 7: 0]; assign b_b1 = b[15: 8];
  assign b_b2 = b[23:16]; assign b_b3 = b[31:24];
  assign dot8 = (a_b0 * b_b0) + (a_b1 * b_b1) + (a_b2 * b_b2) + (a_b3 * b_b3);

  always_comb begin
    result = 64'h0;
    unique case (op)
      ALU_ADD   : result = a + b;
      ALU_SUB   : result = a - b;
      ALU_AND   : result = a & b;
      ALU_OR    : result = a | b;
      ALU_XOR   : result = a ^ b;
      ALU_SLT   : result = {63'h0, (a_s < b_s)};
      ALU_SLTU  : result = {63'h0, (a   < b  )};
      ALU_SLL   : result = a << b[5:0];                // RV64 shamt = 6 bits
      ALU_SRL   : result = a >> b[5:0];
      ALU_SRA   : result = $unsigned(a_s >>> b[5:0]);
      ALU_COPY_B: result = b;
      ALU_MUL   : result = mul_ss[63:0];
      ALU_MULH  : result = mul_ss[127:64];
      ALU_MULHSU: result = mul_su[127:64];
      ALU_MULHU : result = mul_uu[127:64];
      ALU_DIV   : result = div_by_zero64  ? 64'hFFFF_FFFF_FFFF_FFFF :
                           div_overflow64 ? 64'h8000_0000_0000_0000 :
                                            $unsigned(a_s / b_s);
      ALU_DIVU  : result = div_by_zero64  ? 64'hFFFF_FFFF_FFFF_FFFF : (a / b);
      ALU_REM   : result = div_by_zero64  ? a :
                           div_overflow64 ? 64'h0 :
                                            $unsigned(a_s % b_s);
      ALU_REMU  : result = div_by_zero64  ? a : (a % b);

      // W-ops: sign-extend the 32-bit result
      ALU_ADDW  : result = {{32{w_addw [31]}}, w_addw };
      ALU_SUBW  : result = {{32{w_subw [31]}}, w_subw };
      ALU_SLLW  : result = {{32{w_sllw [31]}}, w_sllw };
      ALU_SRLW  : result = {{32{w_srlw [31]}}, w_srlw };
      ALU_SRAW  : result = {{32{w_sraw [31]}}, w_sraw };
      ALU_MULW  : result = {{32{w_mulw [31]}}, w_mulw };
      ALU_DIVW  : result = {{32{w_divw [31]}}, w_divw };
      ALU_DIVUW : result = {{32{w_divuw[31]}}, w_divuw};
      ALU_REMW  : result = {{32{w_remw [31]}}, w_remw };
      ALU_REMUW : result = {{32{w_remuw[31]}}, w_remuw};

      // DOT8: sign-extend the 17-bit result to 64 bits
      ALU_DOT8  : result = {{47{dot8[16]}}, dot8};

      default   : result = 64'h0;
    endcase
  end

  assign zero = (result == 64'h0);

endmodule

`default_nettype wire
