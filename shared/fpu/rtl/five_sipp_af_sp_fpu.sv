// ============================================================================
// five_sipp_af_sp_fpu.sv — synthesizable IEEE-754 single-precision FPU (the keystone for
// RV32F / RV64G). Combinational; pipeline-wrappable. Round-to-nearest-even.
//
// Ops (fpu_op_e): FADD FSUB FMUL FMIN FMAX FSGNJ FSGNJN FSGNJX FEQ FLT FLE
//   FCLASS FCVT_WS (f->i32) FCVT_WUS (f->u32) FCVT_SW (i32->f) FCVT_SWU (u32->f)
// Handles zero / inf / NaN / subnormal inputs. Result underflow uses
// flush-to-zero (FTZ); full subnormal-result generation is a follow-on.
// flags = {NV, DZ, OF, UF, NX}.
//
// Verified standalone, bit-exact, against a Python IEEE-754 golden
// (tb/tb_fpu.sv + gen_fpu_vectors.py) before any core integration — so it
// cannot regress the existing cores.
// ============================================================================

package five_sipp_af_sp_fpu_pkg;
  typedef enum logic [4:0] {
    FADD, FSUB, FMUL, FMIN, FMAX, FSGNJ, FSGNJN, FSGNJX,
    FEQ, FLT, FLE, FCLASS, FCVT_WS, FCVT_WUS, FCVT_SW, FCVT_SWU,
    FDIV, FSQRT, FMADD, FMSUB, FNMADD, FNMSUB
  } fpu_op_e;
endpackage

module five_sipp_af_sp_fpu
  import five_sipp_af_sp_fpu_pkg::*;
#(
  // DIVSQRT=1 keeps the combinational FDIV/FSQRT (for standalone golden test);
  // cores set 0 and use the iterative five_sipp_af_sp_fdivsqrt instead (synthesizable).
  parameter bit DIVSQRT = 1
)(
  input  fpu_op_e      op,
  input  logic [2:0]   rm,            // rounding mode (000 RNE,001 RTZ,010 RDN,011 RUP,100 RMM)
  input  logic [31:0]  a,
  input  logic [31:0]  b,
  input  logic [31:0]  c,             // third operand (fused multiply-add only)
  output logic [31:0]  y,
  output logic [4:0]   flags          // {NV, DZ, OF, UF, NX}
);
  localparam logic [2:0] RM_RNE=3'b000, RM_RTZ=3'b001, RM_RDN=3'b010,
                         RM_RUP=3'b011, RM_RMM=3'b100;
  localparam [31:0] FMAX_MAG = 32'h7F7F_FFFF;   // largest finite |x| (magnitude)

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
  // ---- unpack --------------------------------------------------------------
  wire        sa = a[31], sb = b[31];
  wire [7:0]  ea = a[30:23], eb = b[30:23];
  wire [22:0] ma = a[22:0],  mb = b[22:0];
  wire a_zero = (ea==0)&&(ma==0),  b_zero = (eb==0)&&(mb==0);
  wire a_sub  = (ea==0)&&(ma!=0),  b_sub  = (eb==0)&&(mb!=0);
  wire a_inf  = (ea==255)&&(ma==0),b_inf  = (eb==255)&&(mb==0);
  wire a_nan  = (ea==255)&&(ma!=0),b_nan  = (eb==255)&&(mb!=0);
  wire a_snan = a_nan & ~ma[22],   b_snan = b_nan & ~mb[22];
  localparam [31:0] QNAN = 32'h7FC0_0000;

  wire [23:0] siga = a_sub ? {1'b0, ma} : {1'b1, ma};
  wire [23:0] sigb = b_sub ? {1'b0, mb} : {1'b1, mb};
  wire signed [9:0] expa = a_sub ? 10'sd1 : $signed({2'b0, ea});
  wire signed [9:0] expb = b_sub ? 10'sd1 : $signed({2'b0, eb});

  // third operand c (fused multiply-add only)
  wire        sc = c[31];
  wire [7:0]  ec = c[30:23];
  wire [22:0] mc = c[22:0];
  wire c_zero = (ec==0)&&(mc==0),   c_sub = (ec==0)&&(mc!=0);
  wire c_inf  = (ec==255)&&(mc==0), c_nan = (ec==255)&&(mc!=0);
  wire c_snan = c_nan & ~mc[22];
  wire [23:0] sigc = c_sub ? {1'b0, mc} : {1'b1, mc};
  wire signed [9:0] expc = c_sub ? 10'sd1 : $signed({2'b0, ec});

  wire sb_eff = (op==FSUB) ? ~sb : sb;   // effective b sign for ADD/SUB

  // ====================================================================== ADD
  logic [31:0]      add_res;
  logic [4:0]       add_fl;          // {NV,DZ,OF,UF,NX}
  always_comb begin
    // locals (all hoisted; iverilog-friendly)
    logic                asw;
    logic signed [9:0]   eL, eS, ed, re;
    logic [23:0]         sigL, sigS;
    logic                sgnL, sgnS, rsign;
    logic [26:0]         sgL, sgS, mask;
    logic                sticky, sticky2;
    logic [27:0]         sum, norm;
    logic [24:0]         rounded;
    logic                g, r, s, lsb, round_up;
    integer              p;
    logic signed [9:0]   msb_pos, shamt_nat, maxsh, shamt;

    add_res = 32'b0; add_fl = 5'b0;
    asw=0; eL=0; eS=0; ed=0; re=0; sigL=0; sigS=0; sgnL=0; sgnS=0; rsign=0;
    sgL=0; sgS=0; mask=0; sticky=0; sticky2=0; sum=0; norm=0; rounded=0;
    g=0; r=0; s=0; lsb=0; round_up=0;
    p=0; msb_pos=0; shamt_nat=0; maxsh=0; shamt=0;

    if (a_nan|b_nan) begin add_res = QNAN; add_fl[4] = a_snan|b_snan; end
    else if (a_inf & b_inf) begin
      if (sa != sb_eff) begin add_res = QNAN; add_fl[4] = 1'b1; end
      else add_res = {sa, 8'hFF, 23'b0};
    end
    else if (a_inf) add_res = {sa, 8'hFF, 23'b0};
    else if (b_inf) add_res = {sb_eff, 8'hFF, 23'b0};
    else if (a_zero & b_zero) add_res = (sa==sb_eff) ? {sa,31'b0} : {(rm==RM_RDN),31'b0};
    else if (a_zero) add_res = {sb_eff, b[30:0]};
    else if (b_zero) add_res = {sa, a[30:0]};
    else begin
      // pick larger magnitude -> L, smaller -> S
      asw = (expa>expb) || ((expa==expb) && (siga>=sigb));
      if (asw) begin eL=expa; sigL=siga; sgnL=sa;
                     eS=expb; sigS=sigb; sgnS=sb_eff; end
      else      begin eL=expb; sigL=sigb; sgnL=sb_eff;
                     eS=expa; sigS=siga; sgnS=sa;     end
      ed = eL - eS;
      sgL = {sigL, 3'b000};
      // align S right by ed, fold lost bits into sticky
      if (ed >= 27) begin sgS = 27'b0; sticky = |sigS; end
      else begin
        mask   = (27'b1 << ed) - 27'b1;
        sticky = |({sigS, 3'b000} & mask);
        sgS    = {sigS, 3'b000} >> ed;
      end
      sgS[0] = sgS[0] | sticky;
      // add or subtract magnitudes
      if (sgnL == sgnS) sum = {1'b0, sgL} + {1'b0, sgS};
      else              sum = {1'b0, sgL} - {1'b0, sgS};
      rsign = sgnL;

      if (sum == 0) add_res = {(rm==RM_RDN), 31'b0};   // exact cancellation
      else begin
        norm = sum; re = eL;
        if (norm[27]) begin
          sticky2 = norm[0]; norm = norm >> 1; norm[0] = norm[0] | sticky2;
          re = re + 1;
        end else begin
          // leading-zero normalize: bring the msb up to bit 26 (synthesizable
          // LZC + single barrel shift; clamped so re never drops below 1).
          for (p=0; p<27; p=p+1) if (norm[p]) msb_pos = p[9:0];
          shamt_nat = 10'sd26 - msb_pos;
          maxsh     = (re > 1) ? (re - 10'sd1) : 10'sd0;
          shamt     = (shamt_nat <= maxsh) ? shamt_nat : maxsh;
          norm = norm << shamt[5:0];
          re   = re - shamt;
        end
        g = norm[2]; r = norm[1]; s = norm[0]; lsb = norm[3];
        round_up = rnd_up(rm, rsign, g, r | s, lsb);
        rounded  = {1'b0, norm[26:3]} + (round_up ? 25'd1 : 25'd0);
        if (rounded[24]) begin re = re + 1; rounded = rounded >> 1; end
        if (re >= 255)     begin add_res = ovf_inf(rm,rsign) ? {rsign,8'hFF,23'b0} : {rsign,FMAX_MAG[30:0]}; add_fl[2]=1'b1; add_fl[0]=1'b1; end
        else if (re <= 0)  begin add_res = {rsign, 31'b0};        add_fl[1]=1'b1; add_fl[0]=1'b1; end
        else begin         add_res = {rsign, re[7:0], rounded[22:0]}; add_fl[0] = g|r|s; end
      end
    end
  end

  // ====================================================================== MUL
  logic [31:0] mul_res;
  logic [4:0]  mul_fl;
  always_comb begin
    logic [47:0]       prod, n;
    logic signed [9:0] e;
    logic [24:0]       rnd;
    logic              g, r, s, lsb, ru, sgn;

    mul_res = 32'b0; mul_fl = 5'b0;
    prod=0; n=0; e=0; rnd=0; g=0; r=0; s=0; lsb=0; ru=0; sgn = sa^sb;

    if (a_nan|b_nan) begin mul_res = QNAN; mul_fl[4] = a_snan|b_snan; end
    else if ((a_inf&b_zero)||(b_inf&a_zero)) begin mul_res = QNAN; mul_fl[4] = 1'b1; end
    else if (a_inf|b_inf) mul_res = {sgn, 8'hFF, 23'b0};
    else if (a_zero|b_zero) mul_res = {sgn, 31'b0};
    else begin
      prod = siga * sigb;                 // 24x24 -> 48
      e = expa + expb - 10'sd127;
      n = prod;
      // Normalise so the leading one sits at n[47]. Two normal operands put it
      // at bit 47 or 46; a subnormal operand puts it lower, and each extra
      // shift lowers the exponent by one.
      if (n[47]) e = e + 1;
      else begin
        n = n << 1;
        for (int k = 0; k < 46; k++) if (!n[47]) begin n = n << 1; e = e - 1; end
      end
      g = n[23]; r = n[22]; s = |n[21:0]; lsb = n[24];
      ru = rnd_up(rm, sgn, g, r | s, lsb);
      rnd = {1'b0, n[47:24]} + (ru ? 25'd1 : 25'd0);
      if (rnd[24]) begin e = e + 1; rnd = rnd >> 1; end
      if (e >= 255)      begin mul_res = ovf_inf(rm,sgn) ? {sgn,8'hFF,23'b0} : {sgn,FMAX_MAG[30:0]}; mul_fl[2]=1'b1; mul_fl[0]=1'b1; end
      else if (e <= 0)   begin mul_res = {sgn, 31'b0};        mul_fl[1]=1'b1; mul_fl[0]=1'b1; end
      else begin         mul_res = {sgn, e[7:0], rnd[22:0]};  mul_fl[0] = g|r|s; end
    end
  end

  // ============================================================ COMPARE / MISC
  wire both_zero = a_zero & b_zero;
  wire a_lt_b = (sa & ~sb) ? 1'b1 :
                (~sa & sb) ? 1'b0 :
                (~sa)      ? (a[30:0] < b[30:0]) : (a[30:0] > b[30:0]);
  wire feq = both_zero ? 1'b1 : (~(a_nan|b_nan) & (a==b));
  wire flt = (a_nan|b_nan) ? 1'b0 : both_zero ? 1'b0 : a_lt_b;
  wire fle = (a_nan|b_nan) ? 1'b0 : both_zero ? 1'b1 : (a_lt_b | (a==b));

  // FCLASS
  logic [31:0] fclass;
  always_comb begin
    fclass = 32'b0;
    if      (a_inf & sa)        fclass[0]=1'b1;   // -inf
    else if (a_sub & sa)        fclass[2]=1'b1;   // -subnormal
    else if (a_zero & sa)       fclass[3]=1'b1;   // -0
    else if (a_zero & ~sa)      fclass[4]=1'b1;   // +0
    else if (a_sub & ~sa)       fclass[5]=1'b1;   // +subnormal
    else if (a_inf & ~sa)       fclass[7]=1'b1;   // +inf
    else if (~a_nan & sa)       fclass[1]=1'b1;   // -normal
    else if (~a_nan & ~sa)      fclass[6]=1'b1;   // +normal
    if (a_nan &  ma[22])        fclass[9]=1'b1;   // qNaN
    if (a_nan & ~ma[22])        fclass[8]=1'b1;   // sNaN
  end

  // FCVT float->int (rounds per rm, saturating). magw = |x| truncated toward
  // zero; cg/crest give the discarded fraction so directed rounding can add 1.
  logic [31:0] cvt_wi;
  logic        cvt_nv, cvt_nx;
  always_comb begin
    logic signed [9:0] e;
    logic [23:0]       sig24;
    logic [39:0]       sig_ext, magw, magw_r;
    logic              cg, crest, cup;
    integer            fbits;

    cvt_wi = 32'b0; cvt_nv = 1'b0; cvt_nx = 1'b0;
    cg = 1'b0; crest = 1'b0; cup = 1'b0; fbits = 0; magw_r = 40'b0;
    e = $signed({2'b0, ea}) - 10'sd127;
    sig24 = {1'b1, ma};
    sig_ext = {16'b0, sig24};
    if (ea==0)        magw = 40'b0;          // |x| < 1 (or 0)
    else if (e < 0)   magw = 40'b0;
    else if (e >= 40) magw = {40{1'b1}};
    else if (e >= 23) magw = sig_ext << (e - 23);
    else              magw = sig_ext >> (23 - e);

    // discarded fraction (for both rounding and NX)
    if (a_inf | a_nan)      begin cg=1'b0; crest=1'b0; end
    else if (e >= 23)       begin cg=1'b0; crest=1'b0; end          // integral
    else if (e >= 0) begin                                          // 0<=e<=22
      fbits = 23 - e;
      cg    = sig_ext[fbits-1];
      crest = |(sig_ext & ((40'd1 << (fbits-1)) - 40'd1));
    end
    else if (ea==0)         begin cg=1'b0; crest=(ma!=0); end       // subnormal/zero
    else if (e == -10'sd1)  begin cg=1'b1; crest=(ma!=0); end       // 0.5<=|x|<1
    else                    begin cg=1'b0; crest=1'b1; end          // |x|<0.5
    cvt_nx = cg | crest;

    cup    = rnd_up(rm, sa, cg, crest, magw[0]);
    magw_r = magw + {39'b0, cup};

    if (op==FCVT_WS) begin
      if (a_nan)                              begin cvt_wi=32'h7FFF_FFFF; cvt_nv=1'b1; end
      else if (~sa & (a_inf | (magw_r > 40'h0_7FFF_FFFF))) begin cvt_wi=32'h7FFF_FFFF; cvt_nv=1'b1; end
      else if ( sa & (a_inf | (magw_r > 40'h0_8000_0000))) begin cvt_wi=32'h8000_0000; cvt_nv=1'b1; end
      else cvt_wi = sa ? ((~magw_r[31:0]) + 32'd1) : magw_r[31:0];
    end else begin // FCVT_WUS
      if (a_nan)                                   begin cvt_wi=32'hFFFF_FFFF; cvt_nv=1'b1; end
      else if (a_inf)                              begin cvt_wi = sa?32'h0:32'hFFFF_FFFF; cvt_nv=1'b1; end
      else if (sa & (magw_r != 40'b0))             begin cvt_wi=32'h0;         cvt_nv=1'b1; end  // rounds < 0
      else if (magw_r > 40'h0_FFFF_FFFF)           begin cvt_wi=32'hFFFF_FFFF; cvt_nv=1'b1; end
      else                                            cvt_wi = magw_r[31:0];
    end
  end

  // FCVT int->float (RNE)
  function automatic [31:0] i2f(input [31:0] v, input is_signed, input [2:0] r_mode);
    logic        sgn;
    logic [31:0] mag, sh;
    integer      i, msb;
    logic [7:0]  e;
    logic [24:0] rnd;
    logic        g, r, s, ru;
    if (v == 32'b0) i2f = 32'b0;
    else begin
      sgn = is_signed & v[31];
      mag = (is_signed & v[31]) ? (~v + 32'd1) : v;
      msb = 0;
      for (i=0;i<32;i=i+1) if (mag[i]) msb = i;
      sh = mag << (31 - msb);              // MSB -> bit31
      e  = 8'd127 + msb[7:0];
      g = sh[7]; r = sh[6]; s = |sh[5:0]; ru = rnd_up(r_mode, sgn, g, r | s, sh[8]);
      rnd = {1'b0, sh[31:8]} + (ru ? 25'd1 : 25'd0);
      if (rnd[24]) begin e = e + 8'd1; rnd = rnd >> 1; end
      i2f = {sgn, e, rnd[22:0]};
    end
  endfunction

  // ====================================================================== DIV
  logic [31:0] div_res; logic [4:0] div_fl;
  always_comb begin
    logic [63:0]        num, Q, R;
    logic signed [11:0] e0, e;
    logic [23:0]        sig24;
    logic [24:0]        sig_r;
    logic               g, r, s, ru, sgn;
    div_res=32'b0; div_fl=5'b0;
    num=0; Q=0; R=0; e0=0; e=0; sig24=0; sig_r=0; g=0; r=0; s=0; ru=0; sgn=sa^sb;
    if (a_nan|b_nan) begin div_res=QNAN; div_fl[4]=a_snan|b_snan; end
    else if (a_inf & b_inf) begin div_res=QNAN; div_fl[4]=1'b1; end
    else if (b_zero) begin
      if      (a_zero) begin div_res=QNAN; div_fl[4]=1'b1; end            // 0/0 -> NV
      else if (a_inf)        div_res={sgn,8'hFF,23'b0};                    // inf/0 -> inf
      else begin div_res={sgn,8'hFF,23'b0}; div_fl[1]=1'b1; end            // x/0 -> inf, DZ
    end
    else if (a_inf)  div_res={sgn,8'hFF,23'b0};                            // inf/finite
    else if (b_inf)  div_res={sgn,31'b0};                                  // finite/inf -> 0
    else if (a_zero) div_res={sgn,31'b0};                                  // 0/finite -> 0
    else begin
      num = {13'b0, siga, 27'b0};             // siga * 2^27
      Q   = num / {40'b0, sigb};
      R   = num % {40'b0, sigb};
      e0  = $signed({2'b0, expa}) - $signed({2'b0, expb}) + 12'sd127;
      if (Q[27]) begin sig24=Q[27:4]; g=Q[3]; r=Q[2]; s=(|Q[1:0])|(R!=0); e=e0;        end
      else       begin sig24=Q[26:3]; g=Q[2]; r=Q[1]; s=(Q[0])   |(R!=0); e=e0-12'sd1; end
      ru    = rnd_up(rm, sgn, g, r | s, sig24[0]);
      sig_r = {1'b0, sig24} + (ru ? 25'd1 : 25'd0);
      if (sig_r[24]) begin e = e + 12'sd1; sig_r = sig_r >> 1; end
      if      (e >= 12'sd255) begin div_res = ovf_inf(rm,sgn) ? {sgn,8'hFF,23'b0} : {sgn,FMAX_MAG[30:0]}; div_fl[2]=1'b1; div_fl[0]=1'b1; end
      else if (e <= 12'sd0)   begin div_res={sgn,31'b0};       div_fl[1]=1'b1; div_fl[0]=1'b1; end
      else begin div_res={sgn, e[7:0], sig_r[22:0]}; div_fl[0]=g|r|s; end
    end
  end

  // ===================================================================== SQRT
  logic [31:0] sqrt_res; logic [4:0] sqrt_fl;
  always_comb begin
    logic signed [11:0] E, p, phalf, eu, er;
    logic [24:0]        X0;                  // radicand significand ([2^23,2^25))
    logic [53:0]        X, rem, test;
    logic [26:0]        root;
    logic [23:0]        qs;
    logic [24:0]        qs_r;
    logic               g, r, s, ru, sticky;
    integer             i;
    sqrt_res=32'b0; sqrt_fl=5'b0;
    E=0; p=0; phalf=0; eu=0; er=0; X0=0; X=0; rem=0; test=0; root=0; qs=0; qs_r=0;
    g=0; r=0; s=0; ru=0; sticky=0;
    if (a_nan)                  begin sqrt_res=QNAN; sqrt_fl[4]=a_snan; end
    else if (a_zero)            sqrt_res=a;                          // sqrt(+/-0)=+/-0
    else if (sa)                begin sqrt_res=QNAN; sqrt_fl[4]=1'b1; end   // sqrt(<0)=NV
    else if (a_inf)             sqrt_res={1'b0,8'hFF,23'b0};         // sqrt(+inf)=+inf
    else begin
      E  = $signed({2'b0, ea}) - 12'sd127;
      // force even leftover exponent: p even, X0 in [2^23, 2^25)
      if (ea[0] ^ 1'b1) begin X0 = {siga, 1'b0}; p = E - 12'sd24; end  // E even -> shift sig
      else              begin X0 = {1'b0, siga}; p = E - 12'sd23; end  // E odd
      phalf = p >>> 1;
      X = {X0, 29'b0};                        // X0 << 28  (pad to 54-bit; 25+28=53)
      // integer digit-recurrence sqrt: 27-bit root, remainder for sticky
      for (i=26; i>=0; i=i-1) begin
        rem  = (rem << 2) | ((X >> (2*i)) & 54'd3);
        test = (root << 2) | 54'd1;
        if (rem >= test) begin rem = rem - test; root = (root << 1) | 27'd1; end
        else                   root = root << 1;
      end
      sticky = (rem != 0);
      if (root[26]) begin qs=root[26:3]; g=root[2]; r=root[1]; s=root[0]|sticky; eu=phalf+12'sd12; end
      else          begin qs=root[25:2]; g=root[1]; r=root[0]; s=sticky;         eu=phalf+12'sd11; end
      ru   = rnd_up(rm, 1'b0, g, r | s, qs[0]);   // sqrt result is always positive
      qs_r = {1'b0, qs} + (ru ? 25'd1 : 25'd0);
      if (qs_r[24]) begin eu = eu + 12'sd1; qs_r = qs_r >> 1; end
      er = eu + 12'sd127;
      if      (er >= 12'sd255) begin sqrt_res={1'b0,8'hFF,23'b0}; sqrt_fl[2]=1'b1; sqrt_fl[0]=1'b1; end
      else if (er <= 12'sd0)   begin sqrt_res=32'b0;              sqrt_fl[1]=1'b1; sqrt_fl[0]=1'b1; end
      else begin sqrt_res={1'b0, er[7:0], qs_r[22:0]}; sqrt_fl[0]=g|r|s; end
    end
  end

  // ================================================================ FUSED MADD
  // FMADD/FMSUB/FNMADD/FNMSUB = (±a·b) ± c with a SINGLE rounding.
  //   FMADD  =  a·b + c      FMSUB  =  a·b − c
  //   FNMADD = −(a·b) − c    FNMSUB = −(a·b) + c
  // Single-path datapath: exact 48-bit product siga·sigb plus the 24-bit addend
  // aligned into a top-anchored W-bit fixed-point accumulator (right shifts fold
  // lost bits to sticky). One signed add/sub, leading-zero normalise, RNE round.
  // The accumulator is wide enough that operands of comparable magnitude are held
  // exactly (so cancellation is captured with no sticky); a far-smaller operand
  // folds entirely to sticky, which is where the −1 borrow-on-sticky trick keeps
  // subtraction exact. Subnormal result -> flush to zero (FTZ), matching add/mul.
  localparam int W = 56;
  logic [31:0] fma_res; logic [4:0] fma_fl;
  always_comb begin
    logic neg_prod, neg_c, s0, s1, rsign, prod_invalid;
    logic [47:0]        P;
    logic [23:0]        Cs;
    logic signed [11:0] pe, ce, topExp, base_p, base_c, shift, Eexp, biased;
    integer             psh, csh, msb, k;
    logic [W-1:0]       pw, cw, pg, cg, magw, norm, lost_p, lost_c;
    logic psticky, csticky, sticky_lo, guard, roundb, stky, lsbit, roundup;
    logic [24:0]        sig, sig_r;

    fma_res=32'b0; fma_fl=5'b0;
    neg_prod=0; neg_c=0; s0=0; s1=0; rsign=0; prod_invalid=0;
    P=0; Cs=0; pe=0; ce=0; topExp=0; base_p=0; base_c=0; shift=0; Eexp=0; biased=0;
    psh=0; csh=0; msb=0; k=0;
    pw=0; cw=0; pg=0; cg=0; magw=0; norm=0; lost_p=0; lost_c=0;
    psticky=0; csticky=0; sticky_lo=0; guard=0; roundb=0; stky=0; lsbit=0; roundup=0;
    sig=0; sig_r=0;

    neg_prod = (op==FNMADD)|(op==FNMSUB);
    neg_c    = (op==FMSUB) |(op==FNMADD);
    s0 = (sa ^ sb) ^ neg_prod;          // product sign
    s1 = sc ^ neg_c;                    // addend sign
    prod_invalid = (a_zero & b_inf) | (a_inf & b_zero);

    if (a_nan | b_nan | c_nan | prod_invalid) begin
      fma_res = QNAN; fma_fl[4] = a_snan | b_snan | c_snan | prod_invalid;
    end
    else if (a_inf | b_inf) begin       // product = +/-inf
      if (c_inf & (s1 != s0)) begin fma_res = QNAN; fma_fl[4] = 1'b1; end  // inf-inf
      else fma_res = {s0, 8'hFF, 23'b0};
    end
    else if (c_inf) fma_res = {s1, 8'hFF, 23'b0};
    else if (a_zero | b_zero) begin     // product = 0
      if (c_zero) fma_res = (s0==s1) ? {s0,31'b0} : {(rm==RM_RDN),31'b0};  // signed-zero sum
      else        fma_res = {s1, c[30:0]};                   // = +/- c exactly
    end
    else begin                          // product nonzero; c zero or finite
      P  = siga * sigb;                 // 48-bit, [2^46, 2^48)
      Cs = c_zero ? 24'b0 : sigc;
      pe = expa + expb - 12'sd254;      // unbiased product exp (mantissa in [1,4))
      ce = expc - 12'sd127;             // unbiased addend exp
      topExp = (($signed(pe)+12'sd1) > ce ? (pe+12'sd1) : ce) + 12'sd1;
      base_p = pe - 12'sd46 - topExp + (W-1);
      base_c = ce - 12'sd23 - topExp + (W-1);
      pw = {{(W-48){1'b0}}, P};
      cw = {{(W-24){1'b0}}, Cs};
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

      if (magw == 0) fma_res = {(rm==RM_RDN), 31'b0};   // exact cancellation
      else begin
        for (k=0;k<W;k=k+1) if (magw[k]) msb = k;
        shift = (W-1) - msb;
        norm  = magw << shift;
        Eexp  = topExp - shift;         // unbiased result exponent
        guard  = norm[W-25];
        roundb = norm[W-26];
        stky   = (|norm[W-27:0]) | sticky_lo;
        sig    = {1'b0, norm[W-1:W-24]};
        lsbit  = sig[0];
        roundup = rnd_up(rm, rsign, guard, roundb | stky, lsbit);
        sig_r  = sig + (roundup ? 25'd1 : 25'd0);
        if (sig_r[24]) begin Eexp = Eexp + 12'sd1; sig_r = sig_r >> 1; end
        biased = Eexp + 12'sd127;
        if      (biased >= 12'sd255) begin fma_res = ovf_inf(rm,rsign) ? {rsign,8'hFF,23'b0} : {rsign,FMAX_MAG[30:0]}; fma_fl[2]=1'b1; fma_fl[0]=1'b1; end
        else if (biased <= 12'sd0)   begin fma_res={rsign,31'b0};       fma_fl[1]=1'b1; fma_fl[0]=1'b1; end
        else begin fma_res = {rsign, biased[7:0], sig_r[22:0]}; fma_fl[0] = guard|roundb|stky; end
      end
    end
  end

  // ---- output mux ----------------------------------------------------------
  always_comb begin
    flags = 5'b0;
    unique case (op)
      FADD,FSUB: begin y = add_res; flags = add_fl; end
      FMUL:      begin y = mul_res; flags = mul_fl; end
      FSGNJ:     y = {sb, a[30:0]};
      FSGNJN:    y = {~sb, a[30:0]};
      FSGNJX:    y = {sa^sb, a[30:0]};
      FMIN:      begin y = (a_nan&b_nan)?QNAN : a_nan?b : b_nan?a : (flt|(both_zero&sa))?a:b;
                       flags[4] = a_snan|b_snan; end   // NV on signaling-NaN input
      FMAX:      begin y = (a_nan&b_nan)?QNAN : a_nan?b : b_nan?a : (flt|(both_zero&~sb))?b:a;
                       flags[4] = a_snan|b_snan; end
      FEQ:       begin y = {31'b0, feq}; flags[4]=a_snan|b_snan; end
      FLT:       begin y = {31'b0, flt}; flags[4]=a_nan|b_nan;   end
      FLE:       begin y = {31'b0, fle}; flags[4]=a_nan|b_nan;   end
      FCLASS:    y = fclass;
      FCVT_WS,FCVT_WUS: begin y = cvt_wi; flags[4]=cvt_nv; flags[0]=cvt_nv?1'b0:cvt_nx; end
      FCVT_SW:   y = i2f(a, 1'b1, rm);
      FCVT_SWU:  y = i2f(a, 1'b0, rm);
      FDIV:      begin y = DIVSQRT ? div_res  : 32'b0; flags = DIVSQRT ? div_fl  : 5'b0; end
      FSQRT:     begin y = DIVSQRT ? sqrt_res : 32'b0; flags = DIVSQRT ? sqrt_fl : 5'b0; end
      FMADD,FMSUB,FNMADD,FNMSUB: begin y = fma_res; flags = fma_fl; end
      default:   y = 32'b0;
    endcase
  end
endmodule
