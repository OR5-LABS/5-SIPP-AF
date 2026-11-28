// ============================================================================
// five_sipp_af_fpu_cvt.sv — double-precision integer <-> float conversions:
//   double -> int :  FCVT.W.D  FCVT.WU.D  FCVT.L.D  FCVT.LU.D   (X result)
//   int -> double :  FCVT.D.W  FCVT.D.WU  FCVT.D.L  FCVT.D.LU   (F result)
//
// Pure combinational.  Rounding uses the 5 RISC-V modes.  Out-of-range and NaN
// convert-to-int saturate to the target bound and raise NV (per the RISC-V
// spec: NaN -> max; +inf -> max; -inf -> min); inexact conversions raise NX.
// int->double raises NX only when the integer has more than 53 significant bits.
//
// DC op encoding (4-bit):
//   0 W.D (d->i32 s)  1 WU.D (d->u32)  2 L.D (d->i64 s)  3 LU.D (d->u64)
//   4 D.W (i32 s->d)  5 D.WU (u32->d)  6 D.L (i64 s->d)  7 D.LU (u64->d)
// `src` is the F operand for d->i ops, or the integer operand for i->d ops
// (the core selects which register file feeds it).
// ============================================================================
`ifndef FIVE_SIPP_AF_FPU_CVT_SV
`define FIVE_SIPP_AF_FPU_CVT_SV

module five_sipp_af_fpu_cvt (
  input  logic [3:0]  op,
  input  logic [2:0]  rm,
  input  logic [63:0] src,
  output logic [63:0] x_result,   // double -> int
  output logic [63:0] f_result,   // int -> double
  output logic [4:0]  flags       // {NV,DZ,OF,UF,NX}
);
  localparam [2:0] RM_RNE=3'b000, RM_RTZ=3'b001, RM_RDN=3'b010,
                   RM_RUP=3'b011, RM_RMM=3'b100;
  localparam [63:0] QNAN = 64'h7FF8_0000_0000_0000;

  // op groups
  wire is_d2i = (op <= 4'd3);
  wire d2i_unsigned = (op == 4'd1) || (op == 4'd3);   // WU / LU
  wire d2i_word     = (op == 4'd0) || (op == 4'd1);   // 32-bit target
  wire i2d_unsigned = (op == 4'd5) || (op == 4'd7);   // D.WU / D.LU
  wire i2d_word     = (op == 4'd4) || (op == 4'd5);   // 32-bit source

  // rounding decision for positive magnitude
  function automatic logic rnd_up(input logic [2:0] r, input logic sgn,
                                  input logic g, input logic rest, input logic lsb);
    unique case (r)
      RM_RTZ:  rnd_up = 1'b0;
      RM_RDN:  rnd_up = sgn & (g | rest);
      RM_RUP:  rnd_up = ~sgn & (g | rest);
      RM_RMM:  rnd_up = g;
      default: rnd_up = g & (rest | lsb);   // RNE
    endcase
  endfunction

  // ======================================================================= D2I
  wire        sgn = src[63];
  wire [10:0] exp = src[62:52];
  wire [51:0] man = src[51:0];
  wire is_nan =(exp==11'h7FF)&&(man!=0);
  wire is_inf =(exp==11'h7FF)&&(man==0);
  wire is_zero=(exp==0)&&(man==0);
  wire [52:0] sig = (exp==0) ? {1'b0,man} : {1'b1,man};
  wire signed [12:0] Es = (exp==0) ? -13'sd1022 : ($signed({2'b0,exp}) - 13'sd1023);

  logic [64:0] mag;        // rounded unsigned magnitude (65-bit headroom)
  logic        d2i_nx, d2i_ovf_mag;
  always_comb begin
    logic [12:0] rs, ls;
    logic [52:0] frac;
    logic        g, st, ru;
    logic [63:0] lostmask;
    mag = 65'd0; d2i_nx = 1'b0; d2i_ovf_mag = 1'b0;
    g = 1'b0; st = 1'b0; ru = 1'b0; rs = 0; ls = 0; frac = 0; lostmask = 0;
    if (is_nan | is_inf | is_zero) begin
      mag = 65'd0;
    end else if (Es < 0) begin
      // |value| < 1 : integer part 0, whole significand is fraction
      rs = 13'sd52 - Es;                 // >= 53
      if (rs >= 13'sd64) begin
        g = 1'b0; st = |sig; end
      else begin
        g  = sig[rs[5:0]-6'd1];
        st = |(sig & ((53'd1 << (rs[5:0]-6'd1)) - 53'd1));
      end
      d2i_nx = g | st;
      ru = rnd_up(rm, sgn, g, st, 1'b0);
      mag = {64'd0, ru};
    end else if (Es <= 13'sd52) begin
      rs   = 13'sd52 - Es;               // 0..52 right shift
      frac = sig >> rs[5:0];
      if (rs == 0) begin g=1'b0; st=1'b0; end
      else begin
        g  = sig[rs[5:0]-6'd1];
        st = (rs > 1) ? |(sig & ((53'd1 << (rs[5:0]-6'd1)) - 53'd1)) : 1'b0;
      end
      d2i_nx = g | st;
      ru = rnd_up(rm, sgn, g, st, frac[0]);
      mag = {12'd0, frac} + {64'd0, ru};
    end else begin
      ls = Es - 13'sd52;                 // 1.. left shift (exact)
      if (ls >= 13'sd13) d2i_ovf_mag = 1'b1;   // >= 2^65, certain overflow
      else mag = {12'd0, sig} << ls[3:0];
      d2i_nx = 1'b0;
    end
  end

  // saturate to target range, produce x_result + NV/NX
  logic [63:0] d2i_res;
  logic        d2i_nv;
  always_comb begin
    logic [64:0] hi_u;      // unsigned upper bound magnitude
    logic [63:0] neg_min_mag, pos_max;
    d2i_res = 64'd0; d2i_nv = 1'b0;
    // bounds
    if (d2i_word) begin
      pos_max     = d2i_unsigned ? 64'h0000_0000_FFFF_FFFF : 64'h0000_0000_7FFF_FFFF;
      neg_min_mag = 64'h0000_0000_8000_0000;               // |INT32_MIN|
    end else begin
      pos_max     = d2i_unsigned ? 64'hFFFF_FFFF_FFFF_FFFF : 64'h7FFF_FFFF_FFFF_FFFF;
      neg_min_mag = 64'h8000_0000_0000_0000;               // |INT64_MIN|
    end
    if (is_nan) begin
      d2i_res = pos_max; d2i_nv = 1'b1;                     // NaN -> max, NV
    end else if (is_inf) begin
      d2i_nv = 1'b1;
      if (!sgn)                d2i_res = pos_max;           // +inf -> max
      else if (d2i_unsigned)   d2i_res = 64'd0;             // -inf unsigned -> 0
      else                     d2i_res = d2i_word ? 64'hFFFF_FFFF_8000_0000
                                                  : 64'h8000_0000_0000_0000;  // -> min
    end else if (d2i_unsigned) begin
      if (sgn) begin
        // negative -> 0, NV unless it rounded to exactly 0
        if (mag == 0 && !d2i_ovf_mag) begin d2i_res = 64'd0; d2i_nv = 1'b0; end
        else          begin d2i_res = 64'd0; d2i_nv = 1'b1; end
      end else if (d2i_ovf_mag || mag > {1'b0, pos_max}) begin
        d2i_res = pos_max; d2i_nv = 1'b1;
      end else begin
        d2i_res = mag[63:0];
      end
    end else begin
      // signed
      if (!sgn) begin
        if (d2i_ovf_mag || mag > {1'b0, pos_max}) begin d2i_res = pos_max; d2i_nv = 1'b1; end
        else d2i_res = mag[63:0];
      end else begin
        if (d2i_ovf_mag || mag > {1'b0, neg_min_mag}) begin
          d2i_res = d2i_word ? 64'hFFFF_FFFF_8000_0000 : 64'h8000_0000_0000_0000; d2i_nv = 1'b1;
        end else begin
          // -mag, sign-extended for word
          d2i_res = (~mag[63:0]) + 64'd1;
          if (d2i_word) d2i_res = {{32{d2i_res[31]}}, d2i_res[31:0]};
        end
      end
    end
  end
  // FCVT.WU.D / W.D sign-extend the 32-bit result to 64 bits
  wire [63:0] d2i_final = d2i_word ? {{32{d2i_res[31]}}, d2i_res[31:0]} : d2i_res;

  // ======================================================================= I2D
  // Select + widen the integer source, take magnitude + sign.
  logic        i_sgn;
  logic [63:0] i_mag;
  always_comb begin
    logic [63:0] v;
    if (i2d_word) v = i2d_unsigned ? {32'd0, src[31:0]} : {{32{src[31]}}, src[31:0]};
    else          v = src;
    i_sgn = (~i2d_unsigned) & v[63];
    i_mag = i_sgn ? ((~v) + 64'd1) : v;
  end

  logic [63:0] i2d_res;
  logic        i2d_nx;
  always_comb begin
    integer k;
    logic [6:0]  msb;
    logic [12:0] E;
    logic [10:0] expf;
    logic [52:0] frac;
    logic [63:0] lost;
    logic        g, st, ru;
    logic [53:0] frac_r;
    i2d_res = 64'd0; i2d_nx = 1'b0;
    msb = 7'd0; E = 0; expf = 0; frac = 0; lost = 0; g=0; st=0; ru=0; frac_r=0;
    if (i_mag == 0) begin
      i2d_res = 64'd0;                    // +0.0
    end else begin
      for (k = 0; k < 64; k = k + 1) if (i_mag[k]) msb = k[6:0];
      E    = {6'd0, msb};
      expf = E[10:0] + 11'd1023;
      if (msb <= 7'd52) begin
        frac    = i_mag << (7'd52 - msb); // exact, 53-bit with hidden bit at [52]
        i2d_res = {i_sgn, expf, frac[51:0]};
      end else begin
        // shift right by (msb-52), round
        logic [6:0] rs;
        rs   = msb - 7'd52;
        frac = i_mag >> rs;
        g    = i_mag[rs-7'd1];
        st   = |(i_mag & ((64'd1 << (rs-7'd1)) - 64'd1));
        i2d_nx = g | st;
        ru   = rnd_up(rm, i_sgn, g, st, frac[0]);
        frac_r = {1'b0, frac} + {53'd0, ru};
        if (frac_r[53]) begin frac_r = frac_r >> 1; expf = expf + 11'd1; end
        i2d_res = {i_sgn, expf, frac_r[51:0]};
      end
    end
  end

  // ---- output mux ----------------------------------------------------------
  always_comb begin
    x_result = 64'd0; f_result = 64'd0; flags = 5'd0;
    if (is_d2i) begin
      x_result = d2i_final;
      flags[4] = d2i_nv;                  // NV
      flags[0] = d2i_nx & ~d2i_nv;        // NX (suppressed when NV per spec)
    end else begin
      f_result = i2d_res;
      flags[0] = i2d_nx;
    end
  end
endmodule
`endif
