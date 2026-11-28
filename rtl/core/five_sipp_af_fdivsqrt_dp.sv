// ============================================================================
// five_sipp_af_fdivsqrt_dp.sv — ITERATIVE (multi-cycle) double-precision FDIV.D /
// FSQRT.D.  Digit-serial, start/busy/done handshake, so it synthesizes cleanly.
// Ported from MIST-FE's golden single-precision mist_fe_fdivsqrt (23-bit) to
// binary64 (52-bit): significand 24->53, quotient window 28->57, divide ~109
// cycles, sqrt ~56 iterations.  Round-to-nearest-even + all 5 RISC-V modes;
// subnormal operands are normalized first; subnormal results with tininess
// detected after rounding.  flags = {NV,DZ,OF,UF,NX}.
// ============================================================================
`default_nettype none

module five_sipp_af_fdivsqrt_dp (
  input  wire        clk,
  input  wire        rst,
  input  wire        start,
  input  wire        is_sqrt,
  input  wire [2:0]  rm,
  input  wire [63:0] a,
  input  wire [63:0] b,
  output reg         busy,
  output reg         done,
  output reg  [63:0] y,
  output reg  [4:0]  flags
);
  localparam [63:0] QNAN   = 64'h7FF8_0000_0000_0000;
  localparam [62:0] FMAX63 = 63'h7FEF_FFFF_FFFF_FFFF;
  localparam [2:0] RM_RTZ=3'b001, RM_RDN=3'b010, RM_RUP=3'b011, RM_RMM=3'b100;
  localparam S_IDLE=3'd0, S_LOAD=3'd1, S_ITER=3'd2, S_FIN=3'd3, S_DONE=3'd4;

  function automatic logic rnd_up(input logic [2:0] r, input logic sgn,
                                  input logic g, input logic rest, input logic lsb);
    case (r)
      RM_RTZ:  rnd_up = 1'b0;
      RM_RDN:  rnd_up = sgn & (g | rest);
      RM_RUP:  rnd_up = ~sgn & (g | rest);
      RM_RMM:  rnd_up = g;
      default: rnd_up = g & (rest | lsb);
    endcase
  endfunction
  function automatic logic ovf_inf(input logic [2:0] r, input logic sgn);
    case (r)
      RM_RTZ:  ovf_inf = 1'b0;
      RM_RDN:  ovf_inf = sgn;
      RM_RUP:  ovf_inf = ~sgn;
      default: ovf_inf = 1'b1;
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

  reg [63:0] ra, rb; reg rsqrt; reg [2:0] rrm;
  reg [2:0]  st;
  reg [7:0]  cnt;

  wire        sa=ra[63], sb=rb[63];
  wire [10:0] ea=ra[62:52], eb=rb[62:52];
  wire [51:0] ma=ra[51:0],  mb=rb[51:0];
  wire a_zero=(ea==0)&&(ma==0), b_zero=(eb==0)&&(mb==0);
  wire a_inf =(ea==11'h7FF)&&(ma==0), b_inf=(eb==11'h7FF)&&(mb==0);
  wire a_nan =(ea==11'h7FF)&&(ma!=0), b_nan=(eb==11'h7FF)&&(mb!=0);
  wire a_snan=a_nan&~ma[51], b_snan=b_nan&~mb[51];
  wire [52:0] siga=(ea==0)?{1'b0,ma}:{1'b1,ma};
  wire [52:0] sigb=(eb==0)?{1'b0,mb}:{1'b1,mb};
  // subnormal operands: normalize the significand (hidden bit to bit 52)
  // and lower the exponent accordingly
  reg [52:0] nsa, nsb; reg signed [13:0] expa, expb;
  always @* begin : norm_ab
    integer k; reg [5:0] la, lb;
    la=0; lb=0;
    for (k=0;k<53;k=k+1) begin if (siga[k]) la=6'd52-k[5:0]; if (sigb[k]) lb=6'd52-k[5:0]; end
    nsa = siga << la; nsb = sigb << lb;
    expa = ((ea==0)?14'sd1:$signed({3'b0,ea})) - $signed({8'b0,la});
    expb = ((eb==0)?14'sd1:$signed({3'b0,eb})) - $signed({8'b0,lb});
  end
  wire sgn=sa^sb;

  // divide datapath (quotient window 57 bits, ddreg = siga<<56)
  reg [108:0] ddreg; reg [53:0] drem; reg [56:0] quo;
  // sqrt datapath
  reg [111:0] xreg, srem; reg [55:0] root; reg signed [13:0] phalf;
  reg spec; reg [63:0] spec_y; reg [4:0] spec_fl;

  wire [53:0] drem_sh=(drem<<1)|ddreg[108];
  wire        dge=(drem_sh>={1'b0,nsb});
  wire [53:0] drem_nxt=dge?(drem_sh-{1'b0,nsb}):drem_sh;
  wire [111:0] srem_sh=(srem<<2)|((xreg>>(2*cnt))&112'd3);
  wire [111:0] stest=({56'b0,root}<<2)|112'd1;
  wire         sge=(srem_sh>=stest);
  wire [111:0] srem_nxt=sge?(srem_sh-stest):srem_sh;

  always_ff @(posedge clk) begin
    if (rst) begin busy<=0; done<=0; st<=S_IDLE; end
    else begin
      done<=1'b0;
      case (st)
        S_IDLE: if (start) begin
          ra<=a; rb<=b; rsqrt<=is_sqrt; rrm<=rm; busy<=1'b1; st<=S_LOAD;
        end
        S_LOAD: begin
          spec<=1'b0; spec_fl<=5'b0;
          if (rsqrt) begin : sq_load
            reg signed [13:0] E; reg [53:0] X0; reg signed [13:0] p;
            if (a_nan)       begin spec<=1; spec_y<=QNAN; spec_fl[4]<=a_snan; end
            else if (a_zero) begin spec<=1; spec_y<=ra; end
            else if (sa)     begin spec<=1; spec_y<=QNAN; spec_fl[4]<=1'b1; end
            else if (a_inf)  begin spec<=1; spec_y<={1'b0,11'h7FF,52'b0}; end
            else begin
              E=expa-14'sd1023;
              if (E[0]) begin X0={nsa,1'b0}; p=E-14'sd53; end
              else      begin X0={1'b0,nsa}; p=E-14'sd52; end
              phalf<=p>>>1; xreg<={X0,58'b0}; srem<=112'd0; root<=56'd0; cnt<=8'd55;
            end
          end else begin : dv_load
            if (a_nan|b_nan)      begin spec<=1; spec_y<=QNAN; spec_fl[4]<=a_snan|b_snan; end
            else if (a_inf&b_inf) begin spec<=1; spec_y<=QNAN; spec_fl[4]<=1'b1; end
            else if (b_zero) begin spec<=1;
              if (a_zero)     begin spec_y<=QNAN; spec_fl[4]<=1'b1; end
              else if (a_inf) spec_y<={sgn,11'h7FF,52'b0};
              else begin spec_y<={sgn,11'h7FF,52'b0}; spec_fl[3]<=1'b1; end
            end
            else if (a_inf)  begin spec<=1; spec_y<={sgn,11'h7FF,52'b0}; end
            else if (b_inf)  begin spec<=1; spec_y<={sgn,63'b0}; end
            else if (a_zero) begin spec<=1; spec_y<={sgn,63'b0}; end
            else begin ddreg<={nsa,56'b0}; drem<=54'd0; quo<=57'd0; cnt<=8'd108; end
          end
          st<=S_ITER;
        end
        S_ITER: begin
          if (spec) st<=S_FIN;
          else if (rsqrt) begin
            srem<=srem_nxt; root<=(root<<1)|(sge?56'd1:56'd0);
            if (cnt==0) st<=S_FIN; else cnt<=cnt-1'b1;
          end else begin
            drem<=drem_nxt; quo<={quo[55:0],dge}; ddreg<={ddreg[107:0],1'b0};
            if (cnt==0) st<=S_FIN; else cnt<=cnt-1'b1;
          end
        end
        S_FIN: begin : fin
          reg signed [13:0] e0,e,eu,er; reg [52:0] sig53; reg [53:0] sig_r;
          reg [52:0] qs; reg [66:0] rp; reg g,r,s;
          e0=0;e=0;eu=0;er=0;sig53=0;sig_r=0;qs=0;rp=0;g=0;r=0;s=0;
          if (spec) begin y<=spec_y; flags<=spec_fl; end
          else if (rsqrt) begin
            // a = X0*2^p (p even), root = isqrt(X0*2^58) = sqrt(X0)*2^29 with its
            // leading one at bit 55, so sqrt(a) = 1.f * 2^(p/2 + 26).
            if (root[55]) begin qs=root[55:3]; g=root[2]; r=root[1]; s=root[0]|(srem!=0); eu=phalf+14'sd26; end
            else          begin qs=root[54:2]; g=root[1]; r=root[0]; s=(srem!=0);          eu=phalf+14'sd25; end
            rp = dp_round_pack(rrm, 1'b0, eu+14'sd1023, {qs,g,r,s});
            y<=rp[63:0]; flags<={2'b0,rp[66],rp[65],rp[64]};
          end else begin
            e0=expa-expb+14'sd1023;
            if (quo[56]) begin sig53=quo[56:4]; g=quo[3]; r=quo[2]; s=(|quo[1:0])|(drem!=0); e=e0; end
            else         begin sig53=quo[55:3]; g=quo[2]; r=quo[1]; s=(quo[0])   |(drem!=0); e=e0-14'sd1; end
            rp = dp_round_pack(rrm, sgn, e, {sig53,g,r,s});
            y<=rp[63:0]; flags<={2'b0,rp[66],rp[65],rp[64]};
          end
          st<=S_DONE;
        end
        S_DONE: begin done<=1'b1; busy<=1'b0; st<=S_IDLE; end
        default: st<=S_IDLE;
      endcase
    end
  end
endmodule

`default_nettype wire
