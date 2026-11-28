// ============================================================================
// five_sipp_af_fdivsqrt_dp.sv — ITERATIVE (multi-cycle) double-precision FDIV.D /
// FSQRT.D.  Digit-serial, start/busy/done handshake, so it synthesizes cleanly.
// Ported from MIST-FE's golden single-precision mist_fe_fdivsqrt (23-bit) to
// binary64 (52-bit): significand 24->53, quotient window 28->57, divide ~109
// cycles, sqrt ~56 iterations.  Round-to-nearest-even + all 5 RISC-V modes;
// subnormal result -> flush-to-zero (FTZ).  flags = {NV,DZ,OF,UF,NX}.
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
  wire signed [13:0] expa=(ea==0)?14'sd1:$signed({3'b0,ea});
  wire signed [13:0] expb=(eb==0)?14'sd1:$signed({3'b0,eb});
  wire sgn=sa^sb;

  // divide datapath (quotient window 57 bits, ddreg = siga<<56)
  reg [108:0] ddreg; reg [53:0] drem; reg [56:0] quo;
  // sqrt datapath
  reg [111:0] xreg, srem; reg [55:0] root; reg signed [13:0] phalf;
  reg spec; reg [63:0] spec_y; reg [4:0] spec_fl;

  wire [53:0] drem_sh=(drem<<1)|ddreg[108];
  wire        dge=(drem_sh>={1'b0,sigb});
  wire [53:0] drem_nxt=dge?(drem_sh-{1'b0,sigb}):drem_sh;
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
              E=$signed({3'b0,ea})-14'sd1023;
              if (ea[0]^1'b1) begin X0={siga,1'b0}; p=E-14'sd53; end
              else            begin X0={1'b0,siga}; p=E-14'sd52; end
              phalf<=p>>>1; xreg<={X0,58'b0}; srem<=112'd0; root<=56'd0; cnt<=8'd55;
            end
          end else begin : dv_load
            if (a_nan|b_nan)      begin spec<=1; spec_y<=QNAN; spec_fl[4]<=a_snan|b_snan; end
            else if (a_inf&b_inf) begin spec<=1; spec_y<=QNAN; spec_fl[4]<=1'b1; end
            else if (b_zero) begin spec<=1;
              if (a_zero)     begin spec_y<=QNAN; spec_fl[4]<=1'b1; end
              else if (a_inf) spec_y<={sgn,11'h7FF,52'b0};
              else begin spec_y<={sgn,11'h7FF,52'b0}; spec_fl[1]<=1'b1; end
            end
            else if (a_inf)  begin spec<=1; spec_y<={sgn,11'h7FF,52'b0}; end
            else if (b_inf)  begin spec<=1; spec_y<={sgn,63'b0}; end
            else if (a_zero) begin spec<=1; spec_y<={sgn,63'b0}; end
            else begin ddreg<={siga,56'b0}; drem<=54'd0; quo<=57'd0; cnt<=8'd108; end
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
          reg [52:0] qs; reg [53:0] qs_r; reg g,r,s,ru;
          e0=0;e=0;eu=0;er=0;sig53=0;sig_r=0;qs=0;qs_r=0;g=0;r=0;s=0;ru=0;
          if (spec) begin y<=spec_y; flags<=spec_fl; end
          else if (rsqrt) begin
            // a = X0*2^p (p even), root = isqrt(X0*2^58) = sqrt(X0)*2^29 with its
            // leading one at bit 55, so sqrt(a) = 1.f * 2^(p/2 + 26).
            if (root[55]) begin qs=root[55:3]; g=root[2]; r=root[1]; s=root[0]|(srem!=0); eu=phalf+14'sd26; end
            else          begin qs=root[54:2]; g=root[1]; r=root[0]; s=(srem!=0);          eu=phalf+14'sd25; end
            ru=rnd_up(rrm,1'b0,g,r|s,qs[0]); qs_r={1'b0,qs}+(ru?54'd1:54'd0);
            if (qs_r[53]) begin eu=eu+14'sd1; qs_r=qs_r>>1; end
            er=eu+14'sd1023;
            if      (er>=14'sd2047) begin y<=ovf_inf(rrm,1'b0)?{1'b0,11'h7FF,52'b0}:{1'b0,FMAX63}; flags<=5'b00101; end
            else if (er<=14'sd0)    begin y<=64'b0;              flags<=5'b00011; end
            else begin y<={1'b0,er[10:0],qs_r[51:0]}; flags<={4'b0,(g|r|s)}; end
          end else begin
            e0=expa-expb+14'sd1023;
            if (quo[56]) begin sig53=quo[56:4]; g=quo[3]; r=quo[2]; s=(|quo[1:0])|(drem!=0); e=e0; end
            else         begin sig53=quo[55:3]; g=quo[2]; r=quo[1]; s=(quo[0])   |(drem!=0); e=e0-14'sd1; end
            ru=rnd_up(rrm,sgn,g,r|s,sig53[0]); sig_r={1'b0,sig53}+(ru?54'd1:54'd0);
            if (sig_r[53]) begin e=e+14'sd1; sig_r=sig_r>>1; end
            if      (e>=14'sd2047) begin y<=ovf_inf(rrm,sgn)?{sgn,11'h7FF,52'b0}:{sgn,FMAX63}; flags<=5'b00101; end
            else if (e<=14'sd0)    begin y<={sgn,63'b0};       flags<=5'b00011; end
            else begin y<={sgn,e[10:0],sig_r[51:0]}; flags<={4'b0,(g|r|s)}; end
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
