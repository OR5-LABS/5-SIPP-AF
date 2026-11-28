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
    logic signed [12:0] tot, se_t2;
    logic [54:0] vv, q;
    logic [30:0] rr;
    logic        lost, nx, c24;
    s_res = 32'h0; s_fl = 5'b0;
    se_t = 0; se_t2 = 0; tot = 0; vv = 0; q = 0; rr = 0; lost = 0; nx = 0; c24 = 0;
    mant = 0; g=0; r=0; st=0; ru=0;
    if (d_nan)       begin s_res = QNAN_S; s_fl[4] = d_snan; end
    else if (d_inf)  s_res = {da, 8'hFF, 23'h0};
    else if (d_zero) s_res = {da, 31'h0};
    else begin
      se_t = dEeff + 13'sd127;              // target single biased exponent
      // tot = right shift of dsig that leaves the 24-bit (or subnormal) mantissa
      tot = (se_t >= 13'sd1) ? 13'sd29 : (13'sd30 - se_t);
      vv  = {dsig, 2'b00};
      if (tot >= 13'sd55) begin q = 55'd0; lost = |dsig; end
      else begin
        q    = vv >> tot[5:0];
        lost = |(vv & ((55'd1 << tot[5:0]) - 55'd1));
      end
      g  = q[1];
      st = q[0] | lost;
      ru = rnd_up(rm, da, g, st, q[2]);
      nx = g | st;
      if (se_t >= 13'sd255) begin
        s_res = ovf_inf(rm,da) ? {da,8'hFF,23'h0} : {da,8'hFE,23'h7F_FFFF};
        s_fl[2] = 1'b1; s_fl[0] = 1'b1;
      end else if (se_t <= 0) begin          // subnormal result
        // a carry out of the mantissa yields the smallest normal (exp field 1)
        rr    = {8'd0, q[24:2]} + {30'd0, ru};
        s_res = {da, rr[30:0]};
        // tiny after rounding: not tiny if rounding to 24 bits (unbounded
        // exponent) already reaches 2^-126
        c24 = (se_t == 0) && (&dsig[52:29]) &&
              rnd_up(rm, da, dsig[28], |dsig[27:0], dsig[29]);
        s_fl[0] = nx;
        s_fl[1] = nx & ~c24;
      end else begin                          // normal
        rr = {7'd0, q[25:2]} + {30'd0, ru};   // 24-bit significand + round
        se_t2 = se_t + {12'd0, rr[24]};
        if (se_t2 >= 13'sd255) begin
          s_res = ovf_inf(rm,da) ? {da,8'hFF,23'h0} : {da,8'hFE,23'h7F_FFFF};
          s_fl[2] = 1'b1; s_fl[0] = 1'b1;
        end else begin
          s_res = {da, se_t2[7:0], rr[24] ? 23'h0 : rr[22:0]};
          s_fl[0] = nx;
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
