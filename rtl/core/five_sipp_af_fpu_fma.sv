// ============================================================================
// five_sipp_af_fpu_fma.sv — synthesizable IEEE-754 double-precision fused
// multiply-add:  rd = ±(a*b) ± c  with a SINGLE rounding of the exact product-
// sum.  Ported bit-for-bit from MIST-FE's golden single-precision FMA
// (five_sipp_af_sp_fpu, 23-bit) to binary64 (52-bit): significand 24->53, product
// 48->106, alignment window W 56->114.  Round-to-nearest-even + all 5 RISC-V
// modes; subnormal result flushes to zero (FTZ), matching five_sipp_af_fpu_dp.
// op: 0=FMADD 1=FMSUB 2=FNMADD 3=FNMSUB.  flags = {NV,DZ,OF,UF,NX}.
// ============================================================================
`ifndef FIVE_SIPP_AF_FPU_FMA_SV
`define FIVE_SIPP_AF_FPU_FMA_SV

module five_sipp_af_fpu_fma (
  input  logic [1:0]  op,
  input  logic [2:0]  rm,
  input  logic [63:0] a,
  input  logic [63:0] b,
  input  logic [63:0] c,
  output logic [63:0] y,
  output logic [4:0]  flags
);
  localparam logic [2:0] RM_RNE=3'b000, RM_RTZ=3'b001, RM_RDN=3'b010,
                         RM_RUP=3'b011, RM_RMM=3'b100;
  localparam [63:0] QNAN     = 64'h7FF8_0000_0000_0000;
  localparam [62:0] FMAX_MAG = 63'h7FEF_FFFF_FFFF_FFFF;
  localparam int    W        = 114;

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

  // unpack
  wire        sa=a[63], sb=b[63], sc=c[63];
  wire [10:0] ea=a[62:52], eb=b[62:52], ec=c[62:52];
  wire [51:0] ma=a[51:0], mb=b[51:0], mc=c[51:0];
  wire a_zero=(ea==0)&&(ma==0), b_zero=(eb==0)&&(mb==0), c_zero=(ec==0)&&(mc==0);
  wire a_sub =(ea==0)&&(ma!=0), b_sub =(eb==0)&&(mb!=0), c_sub =(ec==0)&&(mc!=0);
  wire a_inf =(ea==11'h7FF)&&(ma==0), b_inf=(eb==11'h7FF)&&(mb==0), c_inf=(ec==11'h7FF)&&(mc==0);
  wire a_nan =(ea==11'h7FF)&&(ma!=0), b_nan=(eb==11'h7FF)&&(mb!=0), c_nan=(ec==11'h7FF)&&(mc!=0);
  wire a_snan=a_nan&~ma[51], b_snan=b_nan&~mb[51], c_snan=c_nan&~mc[51];
  wire [52:0] siga = a_sub ? {1'b0,ma} : {1'b1,ma};
  wire [52:0] sigb = b_sub ? {1'b0,mb} : {1'b1,mb};
  wire [52:0] sigc = c_sub ? {1'b0,mc} : {1'b1,mc};
  wire signed [13:0] expa = a_sub ? 14'sd1 : $signed({3'b0,ea});
  wire signed [13:0] expb = b_sub ? 14'sd1 : $signed({3'b0,eb});
  wire signed [13:0] expc = c_sub ? 14'sd1 : $signed({3'b0,ec});

  always_comb begin
    logic neg_prod, neg_c, s0, s1, rsign, prod_invalid;
    logic [105:0]       P;
    logic [52:0]        Cs;
    logic signed [13:0] pe, ce, topExp, base_p, base_c, shift, Eexp, biased;
    integer             psh, csh, msb, k;
    logic [W-1:0]       pw, cw, pg, cg, magw, norm, lost_p, lost_c;
    logic psticky, csticky, sticky_lo, guard, roundb, stky, lsbit, roundup;
    logic [53:0]        sig, sig_r;

    y=64'b0; flags=5'b0;
    neg_prod=0; neg_c=0; s0=0; s1=0; rsign=0; prod_invalid=0;
    P=0; Cs=0; pe=0; ce=0; topExp=0; base_p=0; base_c=0; shift=0; Eexp=0; biased=0;
    psh=0; csh=0; msb=0; k=0;
    pw=0; cw=0; pg=0; cg=0; magw=0; norm=0; lost_p=0; lost_c=0;
    psticky=0; csticky=0; sticky_lo=0; guard=0; roundb=0; stky=0; lsbit=0; roundup=0;
    sig=0; sig_r=0;

    neg_prod = (op==2'd2)|(op==2'd3);        // FNMADD/FNMSUB negate product
    neg_c    = (op==2'd1)|(op==2'd2);        // FMSUB/FNMADD negate addend
    s0 = (sa ^ sb) ^ neg_prod;
    s1 = sc ^ neg_c;
    prod_invalid = (a_zero & b_inf) | (a_inf & b_zero);

    if (a_nan | b_nan | c_nan | prod_invalid) begin
      y = QNAN; flags[4] = a_snan|b_snan|c_snan|prod_invalid;
    end
    else if (a_inf | b_inf) begin
      if (c_inf & (s1 != s0)) begin y = QNAN; flags[4] = 1'b1; end
      else y = {s0, 11'h7FF, 52'b0};
    end
    else if (c_inf) y = {s1, 11'h7FF, 52'b0};
    else if (a_zero | b_zero) begin
      if (c_zero) y = (s0==s1) ? {s0,63'b0} : {(rm==RM_RDN),63'b0};
      else        y = {s1, c[62:0]};
    end
    else begin
      P  = siga * sigb;                       // 106-bit, [2^104, 2^106)
      Cs = c_zero ? 53'b0 : sigc;
      pe = expa + expb - 14'sd2046;
      ce = expc - 14'sd1023;
      topExp = (($signed(pe)+14'sd1) > ce ? (pe+14'sd1) : ce) + 14'sd1;
      base_p = pe - 14'sd104 - topExp + (W-1);
      base_c = ce - 14'sd52  - topExp + (W-1);
      pw = {{(W-106){1'b0}}, P};
      cw = {{(W-53){1'b0}}, Cs};
      if (base_p >= 0) begin pg = pw << base_p; psticky = 1'b0; end
      else begin psh=-base_p; pg = pw >> psh; lost_p = pw - (pg << psh); psticky = |lost_p; end
      if (base_c >= 0) begin cg = cw << base_c; csticky = 1'b0; end
      else begin csh=-base_c; cg = cw >> csh; lost_c = cw - (cg << csh); csticky = |lost_c; end

      if (s0 == s1) begin
        magw = pg + cg; rsign = s0; sticky_lo = psticky | csticky;
      end else if (pg >= cg) begin
        magw = pg - cg; rsign = s0;
        if (csticky) magw = magw - 1;
        sticky_lo = csticky | psticky;
      end else begin
        magw = cg - pg; rsign = s1;
        if (psticky) magw = magw - 1;
        sticky_lo = psticky | csticky;
      end

      if (magw == 0) y = {(rm==RM_RDN), 63'b0};
      else begin
        for (k=0;k<W;k=k+1) if (magw[k]) msb = k;
        shift = (W-1) - msb;
        norm  = magw << shift;
        Eexp  = topExp - shift;
        guard  = norm[W-54];
        roundb = norm[W-55];
        stky   = (|norm[W-56:0]) | sticky_lo;
        sig    = {1'b0, norm[W-1:W-53]};
        lsbit  = sig[0];
        roundup = rnd_up(rm, rsign, guard, roundb | stky, lsbit);
        sig_r  = sig + (roundup ? 54'd1 : 54'd0);
        if (sig_r[53]) begin Eexp = Eexp + 14'sd1; sig_r = sig_r >> 1; end
        biased = Eexp + 14'sd1023;
        if      (biased >= 14'sd2047) begin y = ovf_inf(rm,rsign) ? {rsign,11'h7FF,52'b0} : {rsign,FMAX_MAG}; flags[2]=1'b1; flags[0]=1'b1; end
        else if (biased <= 14'sd0)    begin y = {rsign,63'b0};       flags[1]=1'b1; flags[0]=1'b1; end
        else begin y = {rsign, biased[10:0], sig_r[51:0]}; flags[0] = guard|roundb|stky; end
      end
    end
  end
endmodule
`endif
