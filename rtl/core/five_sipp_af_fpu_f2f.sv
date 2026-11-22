// ============================================================================
// five_sipp_af_fpu_f2f.sv — floating-point format conversions between the two
// precisions:  FCVT.S.D (double -> single, narrowing + rounding) and
// FCVT.D.S (single -> double, widening, exact).
//
// Pure combinational.  op=0 -> FCVT.S.D (y = NaN-boxed single);
//                      op=1 -> FCVT.D.S (a[31:0] is the unboxed single, y = double).
// flags = {NV,DZ,OF,UF,NX}.  Widening is exact (only NV on sNaN); narrowing
// rounds with the 5 RISC-V modes and can overflow (OF) / underflow (UF).
// ============================================================================
`ifndef FIVE_SIPP_AF_FPU_F2F_SV
`define FIVE_SIPP_AF_FPU_F2F_SV

module five_sipp_af_fpu_f2f (
  input  logic        op,        // 0 = FCVT.S.D, 1 = FCVT.D.S
  input  logic [2:0]  rm,
  input  logic [63:0] a,
  output logic [63:0] y,
  output logic [4:0]  flags
);
  localparam [2:0] RM_RNE=3'b000, RM_RTZ=3'b001, RM_RDN=3'b010,
                   RM_RUP=3'b011, RM_RMM=3'b100;
  localparam [31:0] QNAN_S = 32'h7FC0_0000;
  localparam [63:0] QNAN_D = 64'h7FF8_0000_0000_0000;

  function automatic logic rnd_up(input logic [2:0] r, input logic sgn,
                                  input logic g, input logic rest, input logic lsb);
    unique case (r)
      RM_RTZ:  rnd_up = 1'b0;
      RM_RDN:  rnd_up = sgn & (g | rest);
      RM_RUP:  rnd_up = ~sgn & (g | rest);
      RM_RMM:  rnd_up = g;
      default: rnd_up = g & (rest | lsb);
    endcase
  endfunction
  function automatic logic ovf_inf(input logic [2:0] r, input logic sgn);
    unique case (r)
      RM_RTZ:  ovf_inf = 1'b0;
      RM_RDN:  ovf_inf = sgn;
      RM_RUP:  ovf_inf = ~sgn;
      default: ovf_inf = 1'b1;
    endcase
  endfunction

  // ===================================================== FCVT.D.S (widen, exact)
  wire        ss = a[31];
  wire [7:0]  se = a[30:23];
  wire [22:0] sm = a[22:0];
  wire s_nan =(se==8'hFF)&&(sm!=0), s_inf=(se==8'hFF)&&(sm==0);
  wire s_zero=(se==0)&&(sm==0),     s_sub=(se==0)&&(sm!=0);
  wire s_snan= s_nan & ~sm[22];

  logic [63:0] d_res;
  logic        d2_nv;
  always_comb begin
    integer k;
    logic [5:0]  msb;
    logic [63:0] shifted;
    d_res = 64'h0; d2_nv = 1'b0; msb = 0; shifted = 64'h0;
    if (s_nan)      begin d_res = QNAN_D; d2_nv = s_snan; end
    else if (s_inf) d_res = {ss, 11'h7FF, 52'h0};
    else if (s_zero)d_res = {ss, 63'h0};
    else if (s_sub) begin
      // normalize subnormal single into a (normal) double
      for (k = 0; k < 23; k = k + 1) if (sm[k]) msb = k[5:0];
      shifted = ({41'b0, sm} << (6'd52 - msb));
      d_res   = {ss, (11'd874 + {5'd0, msb}), shifted[51:0]};
    end else
      d_res = {ss, ({3'b0, se} + 11'd896), {sm, 29'h0}};   // normal
  end

  // ===================================================== FCVT.S.D (narrow, round)
  wire        da = a[63];
  wire [10:0] de = a[62:52];
  wire [51:0] dm = a[51:0];
  wire d_nan =(de==11'h7FF)&&(dm!=0), d_inf=(de==11'h7FF)&&(dm==0);
  wire d_zero=(de==0)&&(dm==0);
  wire d_snan= d_nan & ~dm[51];
  wire [52:0] dsig = (de==0) ? {1'b0, dm} : {1'b1, dm};
  wire signed [12:0] dEeff = (de==0) ? -13'sd1022 : ($signed({2'b0, de}) - 13'sd1023);

  logic [31:0] s_res;
  logic [4:0]  s_fl;
  always_comb begin
    logic signed [12:0] se_t;
    logic [22:0] mant;
    logic        g, r, st, ru;
    logic [24:0] mant_r;
    logic [12:0] rs;
    logic [52:0] sh;
    s_res = 32'h0; s_fl = 5'b0;
    se_t = 0; mant = 0; g=0; r=0; st=0; ru=0; mant_r=0; rs=0; sh=0;
    if (d_nan)       begin s_res = QNAN_S; s_fl[4] = d_snan; end
    else if (d_inf)  s_res = {da, 8'hFF, 23'h0};
    else if (d_zero) s_res = {da, 31'h0};
    else begin
      se_t = dEeff + 13'sd127;              // target single biased exponent
      if (se_t >= 13'sd255) begin           // overflow
        s_res = ovf_inf(rm,da) ? {da,8'hFF,23'h0} : {da,8'h7F,23'h7F_FFFF};
        s_fl[2] = 1'b1; s_fl[0] = 1'b1;
      end else if (se_t <= 0) begin          // subnormal / underflow
        rs = 13'sd1 - se_t;                  // extra right shift (>=1)
        // total right shift of dsig (aligned so bit52=hidden) = 29 + rs
        if ((29 + rs) >= 13'sd53) begin
          mant = 23'h0; g = 1'b0; st = |dsig;
        end else begin
          sh   = dsig >> (6'd29 + rs[5:0]);
          mant = sh[22:0];
          g    = dsig[(6'd28 + rs[5:0])];
          st   = |(dsig & ((53'd1 << (6'd28 + rs[5:0])) - 53'd1));
        end
        ru = rnd_up(rm, da, g, st, mant[0]);
        mant_r = {2'b0, mant} + {24'b0, ru};
        // subnormal result; a carry to 2^23 becomes the smallest normal
        if (mant_r[23]) s_res = {da, 8'h01, 23'h0};
        else            s_res = {da, 8'h00, mant_r[22:0]};
        s_fl[0] = g | st;                    // NX
        s_fl[1] = 1'b0;
        s_fl[3] = g | st;                    // UF (inexact + tiny)
      end else begin                          // normal
        g    = dsig[28]; r = dsig[27]; st = |dsig[26:0];
        mant = dsig[51:29];
        ru   = rnd_up(rm, da, g, r|st, dsig[29]);
        mant_r = {2'b0, mant} + {24'b0, ru};
        if (mant_r[23]) begin                 // mantissa carry -> exponent++
          se_t = se_t + 1; mant_r = mant_r >> 1;
        end
        if (se_t >= 13'sd255) begin
          s_res = ovf_inf(rm,da) ? {da,8'hFF,23'h0} : {da,8'h7F,23'h7F_FFFF};
          s_fl[2] = 1'b1; s_fl[0] = 1'b1;
        end else begin
          s_res = {da, se_t[7:0], mant_r[22:0]};
          s_fl[0] = g | r | st;
        end
      end
    end
  end

  // ---- output mux ----------------------------------------------------------
  always_comb begin
    if (op) begin y = d_res;                       flags = {d2_nv,4'b0}; end  // FCVT.D.S
    else    begin y = {32'hFFFF_FFFF, s_res};      flags = s_fl;         end  // FCVT.S.D
  end
endmodule
`endif
