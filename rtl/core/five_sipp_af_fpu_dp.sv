// ============================================================================
// five_sipp_af_fpu_dp.sv — synthesizable IEEE-754 double-precision (binary64)
// FADD.D / FSUB.D / FMUL.D, round-to-nearest-even (+ all 5 RISC-V rounding
// modes).  Pure combinational; pipeline-wrappable.  This is the synthesizable
// seed of 5-SIPP-AF's 'D' extension: 5-SIPP-AF's existing five_sipp_af_fpu.sv is a
// sim-only $bitstoreal model excluded from iverilog synthesis; this unit is
// real RTL (no reals, no $-system functions) and is verified bit-exact against
// hand/Python-computed IEEE-754 golden vectors (tb/tb_fpu_dp.sv).
//
// Ported from MIST-FE's single-precision mist_fe_fpu.sv (23-bit mantissa / 8-bit
// exp / bias 127) to binary64 (52-bit mantissa / 11-bit exp / bias 1023).
// Handles zero / inf / NaN / subnormal inputs and subnormal results; tininess is
// detected after rounding.  flags = {NV,DZ,OF,UF,NX}.
// ============================================================================
`ifndef FIVE_SIPP_AF_FPU_DP_SV
`define FIVE_SIPP_AF_FPU_DP_SV

package five_sipp_af_fpu_dp_pkg;
  typedef enum logic [1:0] { DP_ADD, DP_SUB, DP_MUL } dp_op_e;
endpackage

module five_sipp_af_fpu_dp
  import five_sipp_af_fpu_dp_pkg::*;
(
  input  dp_op_e       op,
  input  logic [2:0]   rm,          // 000 RNE, 001 RTZ, 010 RDN, 011 RUP, 100 RMM
  input  logic [63:0]  a,
  input  logic [63:0]  b,
  output logic [63:0]  y,
  output logic [4:0]   flags        // {NV, DZ, OF, UF, NX}
);
  localparam logic [2:0] RM_RNE=3'b000, RM_RTZ=3'b001, RM_RDN=3'b010,
                         RM_RUP=3'b011, RM_RMM=3'b100;
  localparam [62:0] FMAX_MAG = 63'h7FEF_FFFF_FFFF_FFFF; // largest finite |x|
  localparam [63:0] QNAN     = 64'h7FF8_0000_0000_0000;
  localparam int    EMAX     = 2047;                    // all-ones exponent

  // Directed-rounding decision for a positive magnitude with guard bit g, an
  // OR of all lower bits `rest`, and kept-LSB `lsb`; `sgn` is the result sign.
  function automatic logic rnd_up(input logic [2:0] r, input logic sgn,
                                  input logic g, input logic rest, input logic lsb);
    unique case (r)
      RM_RTZ:  rnd_up = 1'b0;
      RM_RDN:  rnd_up = sgn & (g | rest);
      RM_RUP:  rnd_up = ~sgn & (g | rest);
      RM_RMM:  rnd_up = g;
      default: rnd_up = g & (rest | lsb);          // RNE
    endcase
  endfunction
  // On overflow, does this mode produce inf (vs the largest finite magnitude)?
  function automatic logic ovf_inf(input logic [2:0] r, input logic sgn);
    unique case (r)
      RM_RTZ:  ovf_inf = 1'b0;
      RM_RDN:  ovf_inf = sgn;
      RM_RUP:  ovf_inf = ~sgn;
      default: ovf_inf = 1'b1;                      // RNE, RMM
    endcase
  endfunction

  // Round and pack a binary64 result (all five modes, subnormal results,
  // tininess detected after rounding).  m = {sig53, guard, round, sticky} with
  // m[55] the hidden bit; e = biased exponent of the hidden bit (may be <= 0
  // for a subnormal result or >= 2047 for overflow).  m must be non-zero.
  // Returns {OF, UF, NX, y[63:0]}.
  function automatic logic [66:0] dp_round_pack(input logic [2:0] r, input logic sgn,
                                               input logic signed [13:0] e,
                                               input logic [55:0] m);
    logic [55:0] sm;
    logic        st, g, rest, lsb, ru, nx, ovf, tiny, c53;
    logic [62:0] raw;
    logic signed [13:0] sh;
    logic [63:0] y;
    begin
      st = 1'b0; sm = m; sh = 14'sd0;
      if (e <= 14'sd0) begin
        sh = 14'sd1 - e;
        if (sh >= 14'sd56) begin sm = 56'd0; st = 1'b1; end
        else begin
          sm = m >> sh[5:0];
          st = |(m & ((56'd1 << sh[5:0]) - 56'd1));
        end
      end
      g = sm[2]; rest = sm[1] | sm[0] | st; lsb = sm[3];
      nx = g | rest;
      case (r)
        3'b001:  ru = 1'b0;
        3'b010:  ru = sgn & nx;
        3'b011:  ru = ~sgn & nx;
        3'b100:  ru = g;
        default: ru = g & (rest | lsb);
      endcase
      raw = (e <= 14'sd0) ? {11'd0, sm[54:3]} : {e[10:0], m[54:3]};
      raw = raw + {62'd0, ru};
      ovf = (e >= 14'sd2047) || ((e > 14'sd0) && (raw[62:52] == 11'h7FF));
      // 53-bit rounding of the unbounded-exponent value carries to 2^-1022
      case (r)
        3'b001:  c53 = 1'b0;
        3'b010:  c53 = sgn & (m[2] | m[1] | m[0]);
        3'b011:  c53 = ~sgn & (m[2] | m[1] | m[0]);
        3'b100:  c53 = m[2];
        default: c53 = m[2] & (m[1] | m[0] | m[3]);
      endcase
      tiny = (e < 14'sd0) || ((e == 14'sd0) && !((&m[55:3]) && c53));
      if (ovf) begin
        case (r)
          3'b001:  y = {sgn, 63'h7FEF_FFFF_FFFF_FFFF};
          3'b010:  y = sgn  ? {1'b1, 63'h7FF0_0000_0000_0000} : {1'b0, 63'h7FEF_FFFF_FFFF_FFFF};
          3'b011:  y = ~sgn ? {1'b0, 63'h7FF0_0000_0000_0000} : {1'b1, 63'h7FEF_FFFF_FFFF_FFFF};
          default: y = {sgn, 63'h7FF0_0000_0000_0000};
        endcase
        dp_round_pack = {1'b1, 1'b0, 1'b1, y};
      end else
        dp_round_pack = {1'b0, tiny & nx, nx, sgn, raw};
    end
  endfunction

  // ---- unpack --------------------------------------------------------------
  wire        sa = a[63], sb = b[63];
  wire [10:0] ea = a[62:52], eb = b[62:52];
  wire [51:0] ma = a[51:0],  mb = b[51:0];
  wire a_zero=(ea==0)&&(ma==0), b_zero=(eb==0)&&(mb==0);
  wire a_sub =(ea==0)&&(ma!=0), b_sub =(eb==0)&&(mb!=0);
  wire a_inf =(ea==EMAX)&&(ma==0), b_inf=(eb==EMAX)&&(mb==0);
  wire a_nan =(ea==EMAX)&&(ma!=0), b_nan=(eb==EMAX)&&(mb!=0);
  wire a_snan= a_nan & ~ma[51],  b_snan= b_nan & ~mb[51];

  wire [52:0] siga = a_sub ? {1'b0, ma} : {1'b1, ma};
  wire [52:0] sigb = b_sub ? {1'b0, mb} : {1'b1, mb};
  wire signed [12:0] expa = a_sub ? 13'sd1 : $signed({2'b0, ea});
  wire signed [12:0] expb = b_sub ? 13'sd1 : $signed({2'b0, eb});

  wire sb_eff = (op==DP_SUB) ? ~sb : sb;   // effective b sign for ADD/SUB

  // ====================================================================== ADD
  logic [63:0] add_res;
  logic [4:0]  add_fl;              // {NV,DZ,OF,UF,NX}
  always_comb begin
    logic                asw;
    logic signed [12:0]  eL, eS, ed, re;
    logic [52:0]         sigL, sigS;
    logic                sgnL, sgnS, rsign;
    logic [55:0]         sgL, sgS, mask;   // 53 sig + 3 guard/round/sticky
    logic                sticky, sticky2;
    logic [56:0]         sum, norm;        // one extra for carry
    logic [53:0]         rounded;
    logic                g, r, s, lsb, round_up;
    integer              p;
    logic signed [12:0]  msb_pos, shamt;
    logic [66:0]         rp;

    add_res = 64'b0; add_fl = 5'b0;
    asw=0; eL=0; eS=0; ed=0; re=0; sigL=0; sigS=0; sgnL=0; sgnS=0; rsign=0;
    sgL=0; sgS=0; mask=0; sticky=0; sticky2=0; sum=0; norm=0; rounded=0;
    g=0; r=0; s=0; lsb=0; round_up=0;
    p=0; msb_pos=0; shamt=0; rp=0;

    if (a_nan|b_nan) begin add_res = QNAN; add_fl[4] = a_snan|b_snan; end
    else if (a_inf & b_inf) begin
      if (sa != sb_eff) begin add_res = QNAN; add_fl[4] = 1'b1; end
      else add_res = {sa, 11'h7FF, 52'b0};
    end
    else if (a_inf) add_res = {sa, 11'h7FF, 52'b0};
    else if (b_inf) add_res = {sb_eff, 11'h7FF, 52'b0};
    else if (a_zero & b_zero) add_res = (sa==sb_eff) ? {sa,63'b0} : {(rm==RM_RDN),63'b0};
    else if (a_zero) add_res = {sb_eff, b[62:0]};
    else if (b_zero) add_res = {sa, a[62:0]};
    else begin
      // pick larger magnitude -> L, smaller -> S
      asw = (expa>expb) || ((expa==expb) && (siga>=sigb));
      if (asw) begin eL=expa; sigL=siga; sgnL=sa;
                     eS=expb; sigS=sigb; sgnS=sb_eff; end
      else     begin eL=expb; sigL=sigb; sgnL=sb_eff;
                     eS=expa; sigS=siga; sgnS=sa;     end
      ed = eL - eS;
      sgL = {sigL, 3'b000};
      // align S right by ed, fold lost bits into sticky
      if (ed >= 56) begin sgS = 56'b0; sticky = |sigS; end
      else begin
        mask   = ({56'b1} << ed) - 56'b1;
        sticky = |({sigS, 3'b000} & mask);
        sgS    = {sigS, 3'b000} >> ed;
      end
      sgS[0] = sgS[0] | sticky;
      // add or subtract magnitudes
      if (sgnL == sgnS) sum = {1'b0, sgL} + {1'b0, sgS};
      else              sum = {1'b0, sgL} - {1'b0, sgS};
      rsign = sgnL;

      if (sum == 0) add_res = {(rm==RM_RDN), 63'b0};   // exact cancellation
      else begin
        norm = sum; re = eL;
        if (norm[56]) begin
          sticky2 = norm[0]; norm = norm >> 1; norm[0] = norm[0] | sticky2;
          re = re + 1;
        end else begin
          // leading-zero normalize: bring msb up to bit 55 (the exponent may
          // drop to <= 0; dp_round_pack denormalizes exactly).
          for (p=0; p<56; p=p+1) if (norm[p]) msb_pos = p[12:0];
          shamt = 13'sd55 - msb_pos;
          norm = norm << shamt[5:0];
          re   = re - shamt;
        end
        rp = dp_round_pack(rm, rsign, {re[12], re}, norm[55:0]);
        add_res = rp[63:0]; add_fl = {2'b0, rp[66], rp[65], rp[64]};
      end
    end
  end

  // ====================================================================== MUL
  logic [63:0] mul_res;
  logic [4:0]  mul_fl;
  always_comb begin
    logic [105:0]       prod, n;      // 53 x 53 -> 106
    logic signed [12:0] e;
    logic [66:0]        rp;
    logic               sgn;

    mul_res = 64'b0; mul_fl = 5'b0;
    prod=0; n=0; e=0; rp=0; sgn = sa^sb;

    if (a_nan|b_nan) begin mul_res = QNAN; mul_fl[4] = a_snan|b_snan; end
    else if ((a_inf&b_zero)||(b_inf&a_zero)) begin mul_res = QNAN; mul_fl[4] = 1'b1; end
    else if (a_inf|b_inf) mul_res = {sgn, 11'h7FF, 52'b0};
    else if (a_zero|b_zero) mul_res = {sgn, 63'b0};
    else begin
      prod = siga * sigb;                    // 53x53 -> 106
      e = expa + expb - 13'sd1023;
      n = prod;
      // hidden-bit product: both operands in [1,2) => product in [1,4)
      // => msb is bit 105 (>=2) or bit 104 (<2).
      // A subnormal operand puts the leading one below bit 104: keep shifting,
      // lowering the exponent by one per extra shift.
      if (n[105]) e = e + 1;
      else begin
        n = n << 1;
        for (int k = 0; k < 104; k++) if (!n[105]) begin n = n << 1; e = e - 1; end
      end
      // now n[105] is the integer hidden bit; mantissa in n[104:53],
      // guard = n[52], round = n[51], sticky = |n[50:0].
      rp = dp_round_pack(rm, sgn, e, {n[105:51], |n[50:0]});
      mul_res = rp[63:0]; mul_fl = {2'b0, rp[66], rp[65], rp[64]};
    end
  end

  // ---- output mux ----------------------------------------------------------
  always_comb begin
    unique case (op)
      DP_MUL:  begin y = mul_res; flags = mul_fl; end
      default: begin y = add_res; flags = add_fl; end  // ADD, SUB
    endcase
  end
endmodule
`endif
