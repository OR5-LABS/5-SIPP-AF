// ============================================================================
// five_sipp_af_fpu.sv — Single-precision (F-extension) FPU primitives.
//
// Operations supported (op = 4-bit):
//   FOP_ADD, FOP_SUB, FOP_MUL, FOP_DIV, FOP_SQRT, FOP_MIN, FOP_MAX,
//   FOP_EQ, FOP_LT, FOP_LE,
//   FOP_CVT_W_S  (float→int32 signed, truncate),
//   FOP_CVT_WU_S (float→int32 unsigned, truncate),
//   FOP_CVT_S_W  (int32 signed → float),
//   FOP_CVT_S_WU (int32 unsigned → float),
//   FOP_MV_W_X   (bitwise copy 32 bits from int to float — FMV.W.X),
//   FOP_MV_X_W   (bitwise copy 32 bits from float to int — FMV.X.W)
//
// Combinational results.  Uses Verilog `real` for arithmetic so this is a
// functional model — round-to-nearest-even is approximated as the simulator's
// default `real` rounding.  For RTL synthesis a hand-coded IEEE-754 unit
// would replace this; the interface is unchanged.
//
// Status: module compiles and produces results.  Integrating into the core
// requires a separate 32-entry f-register file and decoder additions; that
// pipeline integration is staged for 5-SIPP-AF v2.
// ============================================================================

`default_nettype none

module five_sipp_af_fpu (
  input  logic [3:0]  op,
  input  logic [31:0] a,         // operand A (float or int)
  input  logic [31:0] b,         // operand B
  output logic [31:0] result,
  output logic        flag_cmp   // result of fcmp (eq/lt/le) — 1 bit
);

  // Op codes (4-bit)
  localparam FOP_ADD     = 4'd0;
  localparam FOP_SUB     = 4'd1;
  localparam FOP_MUL     = 4'd2;
  localparam FOP_DIV     = 4'd3;
  localparam FOP_SQRT    = 4'd4;
  localparam FOP_MIN     = 4'd5;
  localparam FOP_MAX     = 4'd6;
  localparam FOP_EQ      = 4'd7;
  localparam FOP_LT      = 4'd8;
  localparam FOP_LE      = 4'd9;
  localparam FOP_CVT_W_S = 4'd10;
  localparam FOP_CVT_WU_S= 4'd11;
  localparam FOP_CVT_S_W = 4'd12;
  localparam FOP_CVT_S_WU= 4'd13;
  localparam FOP_MV_W_X  = 4'd14;
  localparam FOP_MV_X_W  = 4'd15;

  // synthesis translate_off
  function automatic real bits_to_real (input logic [31:0] x);
    bits_to_real = $bitstoshortreal(x);
  endfunction
  function automatic logic [31:0] real_to_bits (input real x);
    real_to_bits = $shortrealtobits(x);
  endfunction
  // synthesis translate_on

  always_comb begin
    result   = 32'h0;
    flag_cmp = 1'b0;
    // synthesis translate_off
    case (op)
      FOP_ADD : result = real_to_bits(bits_to_real(a) + bits_to_real(b));
      FOP_SUB : result = real_to_bits(bits_to_real(a) - bits_to_real(b));
      FOP_MUL : result = real_to_bits(bits_to_real(a) * bits_to_real(b));
      FOP_DIV : result = (b == 32'h0) ? 32'h7FC0_0000 :
                         real_to_bits(bits_to_real(a) / bits_to_real(b));
      FOP_SQRT: result = real_to_bits($sqrt(bits_to_real(a)));
      FOP_MIN : result = (bits_to_real(a) < bits_to_real(b)) ? a : b;
      FOP_MAX : result = (bits_to_real(a) > bits_to_real(b)) ? a : b;
      FOP_EQ  : begin flag_cmp = (bits_to_real(a) == bits_to_real(b));
                      result   = {31'h0, flag_cmp}; end
      FOP_LT  : begin flag_cmp = (bits_to_real(a) <  bits_to_real(b));
                      result   = {31'h0, flag_cmp}; end
      FOP_LE  : begin flag_cmp = (bits_to_real(a) <= bits_to_real(b));
                      result   = {31'h0, flag_cmp}; end
      FOP_CVT_W_S : result = $rtoi(bits_to_real(a));
      FOP_CVT_WU_S: result = $rtoi(bits_to_real(a));
      FOP_CVT_S_W : result = real_to_bits($itor($signed(a)));
      FOP_CVT_S_WU: result = real_to_bits($itor(a));
      FOP_MV_W_X  : result = a;
      FOP_MV_X_W  : result = a;
      default     : result = 32'h0;
    endcase
    // synthesis translate_on
  end

endmodule

`default_nettype wire
