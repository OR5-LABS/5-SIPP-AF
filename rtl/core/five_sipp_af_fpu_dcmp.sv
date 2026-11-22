// ============================================================================
// five_sipp_af_fpu_dcmp.sv — double-precision (binary64) non-arithmetic FP ops:
//   sign-inject   FSGNJ.D / FSGNJN.D / FSGNJX.D      -> F result
//   min / max     FMIN.D / FMAX.D                    -> F result (NV on sNaN)
//   compare       FEQ.D / FLT.D / FLE.D              -> X result 0/1 (+ NV)
//   classify      FCLASS.D                           -> X result (10-bit mask)
//
// Pure combinational.  Separate from the arithmetic unit (five_sipp_af_fpu_dp) so
// the verified ADD/SUB/MUL datapath is untouched.  The core selects between
// f_result (F-reg destination) and x_result (integer destination) by opcode.
// flags = {NV, DZ, OF, UF, NX}; only NV is ever raised here.
//
// IEEE-754 comparison semantics:
//   * +0 and -0 compare equal.
//   * FEQ raises NV only for a signalling NaN operand; a quiet NaN is quiet.
//   * FLT/FLE raise NV for ANY NaN operand (quiet or signalling).
//   * FMIN/FMAX: a NaN operand is ignored (return the non-NaN); both NaN gives
//     the canonical qNaN; they raise NV only on a signalling-NaN operand.
//     min(-0,+0) = -0 and max(-0,+0) = +0 (sign-aware zero).
// ============================================================================
`ifndef FIVE_SIPP_AF_FPU_DCMP_SV
`define FIVE_SIPP_AF_FPU_DCMP_SV

package five_sipp_af_fpu_dcmp_pkg;
  typedef enum logic [3:0] {
    DC_SGNJ, DC_SGNJN, DC_SGNJX,
    DC_MIN,  DC_MAX,
    DC_EQ,   DC_LT,    DC_LE,
    DC_CLASS
  } dc_op_e;
endpackage

module five_sipp_af_fpu_dcmp
  import five_sipp_af_fpu_dcmp_pkg::*;
(
  input  dc_op_e       op,
  input  logic [63:0]  a,
  input  logic [63:0]  b,
  output logic [63:0]  f_result,   // for SGNJ*/MIN/MAX (F destination)
  output logic [63:0]  x_result,   // for EQ/LT/LE (0/1) and CLASS (mask)
  output logic [4:0]   flags       // {NV,DZ,OF,UF,NX}
);
  localparam [63:0] QNAN = 64'h7FF8_0000_0000_0000;

  // ---- unpack / classify ---------------------------------------------------
  wire        sa = a[63],           sb = b[63];
  wire [10:0] ea = a[62:52],        eb = b[62:52];
  wire [51:0] ma = a[51:0],         mb = b[51:0];
  wire a_zero =(ea==0)     && (ma==0), b_zero =(eb==0)     && (mb==0);
  wire a_sub  =(ea==0)     && (ma!=0), b_sub  =(eb==0)     && (mb!=0);
  wire a_inf  =(ea==11'h7FF)&&(ma==0), b_inf  =(eb==11'h7FF)&&(mb==0);
  wire a_nan  =(ea==11'h7FF)&&(ma!=0), b_nan  =(eb==11'h7FF)&&(mb!=0);
  wire a_snan = a_nan & ~ma[51],       b_snan = b_nan & ~mb[51];
  wire any_nan = a_nan | b_nan;

  // ---- magnitude / ordered comparison (valid when neither is NaN) ----------
  wire        both_zero = a_zero & b_zero;
  wire [62:0] mag_a = a[62:0], mag_b = b[62:0];
  // a < b (IEEE, no NaN): sign-aware. +0/-0 treated equal via both_zero guard.
  logic lt_mag;
  always_comb begin
    if (both_zero)            lt_mag = 1'b0;
    else if (sa != sb)        lt_mag = sa;               // a negative => smaller
    else if (sa)              lt_mag = (mag_a >  mag_b); // both neg: larger mag = smaller
    else                      lt_mag = (mag_a <  mag_b); // both pos
  end
  wire eq_val = (a == b) | both_zero;
  wire lt_val = ~any_nan & lt_mag;
  wire le_val = ~any_nan & (lt_mag | eq_val);

  // ---- sign injection ------------------------------------------------------
  wire [63:0] sgnj  = {           b[63], a[62:0]};
  wire [63:0] sgnjn = {          ~b[63], a[62:0]};
  wire [63:0] sgnjx = {   a[63] ^ b[63], a[62:0]};

  // ---- min / max -----------------------------------------------------------
  // pick a when a is the min (for MIN) / max (for MAX); handle NaN + signed 0.
  logic [63:0] min_res, max_res;
  always_comb begin
    if (a_nan & b_nan)      begin min_res = QNAN;         max_res = QNAN;        end
    else if (a_nan)         begin min_res = b;            max_res = b;           end
    else if (b_nan)         begin min_res = a;            max_res = a;           end
    else if (both_zero)     begin
      // min => negative zero, max => positive zero
      min_res = (sa | sb) ? 64'h8000_0000_0000_0000 : 64'h0;
      max_res = (sa & sb) ? 64'h8000_0000_0000_0000 : 64'h0;
    end else begin
      min_res = lt_mag ? a : b;
      max_res = lt_mag ? b : a;
    end
  end

  // ---- classify (FCLASS.D 10-bit) ------------------------------------------
  logic [9:0] fclass;
  always_comb begin
    fclass = 10'b0;
    fclass[0] = a_inf  &  sa;             // -inf
    fclass[1] = sa & ~a_inf & ~a_sub & ~a_zero & ~a_nan;   // -normal
    fclass[2] = sa & a_sub;               // -subnormal
    fclass[3] = sa & a_zero;              // -0
    fclass[4] = ~sa & a_zero;             // +0
    fclass[5] = ~sa & a_sub;              // +subnormal
    fclass[6] = ~sa & ~a_inf & ~a_sub & ~a_zero & ~a_nan;  // +normal
    fclass[7] = ~sa & a_inf;              // +inf
    fclass[8] = a_snan;                   // signalling NaN
    fclass[9] = a_nan & ~a_snan;          // quiet NaN
  end

  // ---- output mux + flags --------------------------------------------------
  always_comb begin
    f_result = 64'h0;
    x_result = 64'h0;
    flags    = 5'b0;
    unique case (op)
      DC_SGNJ:  f_result = sgnj;
      DC_SGNJN: f_result = sgnjn;
      DC_SGNJX: f_result = sgnjx;
      DC_MIN:   begin f_result = min_res; flags[4] = a_snan | b_snan; end
      DC_MAX:   begin f_result = max_res; flags[4] = a_snan | b_snan; end
      DC_EQ:    begin x_result = {63'b0, eq_val & ~any_nan}; flags[4] = a_snan | b_snan; end
      DC_LT:    begin x_result = {63'b0, lt_val};            flags[4] = any_nan; end
      DC_LE:    begin x_result = {63'b0, le_val};            flags[4] = any_nan; end
      DC_CLASS: x_result = {54'b0, fclass};
      default:  ;
    endcase
  end
endmodule
`endif
