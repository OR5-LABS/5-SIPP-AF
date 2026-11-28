// ============================================================================
// five_sipp_af_sp_fdivsqrt.sv — ITERATIVE (multi-cycle) single-precision FDIV.S / FSQRT.S.
//
// The combinational FDIV/FSQRT in five_sipp_af_sp_fpu are bit-exact but synthesis-hostile
// (a 51-bit combinational divide / 27-deep unrolled sqrt won't LUT-map or meet
// timing). This unit computes the *same* results digit-serially with a
// start/busy/done handshake, so it synthesizes cleanly. Special-case, exponent,
// normalize and round logic is identical to the verified combinational reference;
// only the divide/sqrt recurrence is time-multiplexed (one digit/cycle).
//
//   div : FDIV.S  y = a / b     (~51 cycles)   sqrt: FSQRT.S y = sqrt(a) (~27)
//   flags = {NV, DZ, OF, UF, NX}.
// ============================================================================
`default_nettype none

module five_sipp_af_sp_fdivsqrt (
  input  wire        clk,
  input  wire        rst,
  input  wire        start,     // 1-cycle pulse (ignored while busy)
  input  wire        is_sqrt,   // 0 = a/b, 1 = sqrt(a)
  input  wire [2:0]  rm,        // rounding mode (latched at start)
  input  wire [31:0] a,
  input  wire [31:0] b,
  output reg         busy,
  output reg         done,      // 1-cycle pulse when y/flags valid
  output reg  [31:0] y,
  output reg  [4:0]  flags
);
  localparam [31:0] QNAN = 32'h7FC0_0000;
  localparam [30:0] FMAX30 = 31'h7F7F_FFFF;         // largest finite magnitude bits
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

  reg [31:0] ra, rb; reg rsqrt; reg [2:0] rrm;
  reg [2:0]  st;
  reg [6:0]  cnt;

  // unpack (of latched operands ra/rb)
  wire        sa=ra[31], sb=rb[31];
  wire [7:0]  ea=ra[30:23], eb=rb[30:23];
  wire [22:0] ma=ra[22:0],  mb=rb[22:0];
  wire a_zero=(ea==0)&&(ma==0), b_zero=(eb==0)&&(mb==0);
  wire a_inf =(ea==255)&&(ma==0), b_inf=(eb==255)&&(mb==0);
  wire a_nan =(ea==255)&&(ma!=0), b_nan=(eb==255)&&(mb!=0);
  wire a_snan=a_nan&~ma[22], b_snan=b_nan&~mb[22];
  wire [23:0] siga=(ea==0)?{1'b0,ma}:{1'b1,ma};
  wire [23:0] sigb=(eb==0)?{1'b0,mb}:{1'b1,mb};
  wire signed [9:0] expa=(ea==0)?10'sd1:$signed({2'b0,ea});
  wire signed [9:0] expb=(eb==0)?10'sd1:$signed({2'b0,eb});
  wire sgn=sa^sb;

  // divide datapath
  reg [50:0] ddreg; reg [24:0] drem; reg [27:0] quo;
  // sqrt datapath
  reg [53:0] xreg, srem; reg [26:0] root; reg signed [11:0] phalf;
  // captured special-case
  reg spec; reg [31:0] spec_y; reg [4:0] spec_fl;

  // per-cycle divide step
  wire [24:0] drem_sh=(drem<<1)|ddreg[50];
  wire        dge=(drem_sh>={1'b0,sigb});
  wire [24:0] drem_nxt=dge?(drem_sh-{1'b0,sigb}):drem_sh;
  // per-cycle sqrt step (2 bits/iter from the top)
  wire [53:0] srem_sh=(srem<<2)|((xreg>>(2*cnt))&54'd3);
  wire [53:0] stest=(root<<2)|54'd1;
  wire        sge=(srem_sh>=stest);
  wire [53:0] srem_nxt=sge?(srem_sh-stest):srem_sh;

  always_ff @(posedge clk) begin
    if (rst) begin busy<=0; done<=0; st<=S_IDLE; end
    else begin
      done<=1'b0;
      case (st)
        S_IDLE: if (start) begin
          ra<=a; rb<=b; rsqrt<=is_sqrt; rrm<=rm; busy<=1'b1; st<=S_LOAD;
        end
        // ------- operands valid: detect special cases, init datapath --------
        S_LOAD: begin
          spec<=1'b0; spec_fl<=5'b0;
          if (rsqrt) begin : sq_load
            reg signed [11:0] E; reg [24:0] X0; reg signed [11:0] p;
            if (a_nan)       begin spec<=1; spec_y<=QNAN; spec_fl[4]<=a_snan; end
            else if (a_zero) begin spec<=1; spec_y<=ra; end
            else if (sa)     begin spec<=1; spec_y<=QNAN; spec_fl[4]<=1'b1; end
            else if (a_inf)  begin spec<=1; spec_y<={1'b0,8'hFF,23'b0}; end
            else begin
              E=$signed({2'b0,ea})-12'sd127;
              if (ea[0]^1'b1) begin X0={siga,1'b0}; p=E-12'sd24; end
              else            begin X0={1'b0,siga}; p=E-12'sd23; end
              phalf<=p>>>1; xreg<={X0,29'b0}; srem<=54'd0; root<=27'd0; cnt<=7'd26;
            end
          end else begin : dv_load
            if (a_nan|b_nan)      begin spec<=1; spec_y<=QNAN; spec_fl[4]<=a_snan|b_snan; end
            else if (a_inf&b_inf) begin spec<=1; spec_y<=QNAN; spec_fl[4]<=1'b1; end
            else if (b_zero) begin spec<=1;
              if (a_zero)     begin spec_y<=QNAN; spec_fl[4]<=1'b1; end
              else if (a_inf) spec_y<={sgn,8'hFF,23'b0};
              else begin spec_y<={sgn,8'hFF,23'b0}; spec_fl[1]<=1'b1; end
            end
            else if (a_inf)  begin spec<=1; spec_y<={sgn,8'hFF,23'b0}; end
            else if (b_inf)  begin spec<=1; spec_y<={sgn,31'b0}; end
            else if (a_zero) begin spec<=1; spec_y<={sgn,31'b0}; end
            else begin ddreg<={siga,27'b0}; drem<=25'd0; quo<=28'd0; cnt<=7'd50; end
          end
          st<=S_ITER;
        end
        // ------- one digit per cycle ---------------------------------------
        S_ITER: begin
          if (spec) st<=S_FIN;
          else if (rsqrt) begin
            srem<=srem_nxt; root<=(root<<1)|(sge?27'd1:27'd0);
            if (cnt==0) st<=S_FIN; else cnt<=cnt-1'b1;
          end else begin
            drem<=drem_nxt; quo<={quo[26:0],dge}; ddreg<={ddreg[49:0],1'b0};
            if (cnt==0) st<=S_FIN; else cnt<=cnt-1'b1;
          end
        end
        // ------- normalize + round (identical to combinational reference) ---
        S_FIN: begin : fin
          reg signed [11:0] e0,e,eu,er; reg [23:0] sig24; reg [24:0] sig_r;
          reg [23:0] qs; reg [24:0] qs_r; reg g,r,s,ru;
          e0=0;e=0;eu=0;er=0;sig24=0;sig_r=0;qs=0;qs_r=0;g=0;r=0;s=0;ru=0;
          if (spec) begin y<=spec_y; flags<=spec_fl; end
          else if (rsqrt) begin
            if (root[26]) begin qs=root[26:3]; g=root[2]; r=root[1]; s=root[0]|(srem!=0); eu=phalf+12'sd12; end
            else          begin qs=root[25:2]; g=root[1]; r=root[0]; s=(srem!=0);          eu=phalf+12'sd11; end
            ru=rnd_up(rrm,1'b0,g,r|s,qs[0]); qs_r={1'b0,qs}+(ru?25'd1:25'd0);
            if (qs_r[24]) begin eu=eu+12'sd1; qs_r=qs_r>>1; end
            er=eu+12'sd127;
            if      (er>=12'sd255) begin y<=ovf_inf(rrm,1'b0)?{1'b0,8'hFF,23'b0}:{1'b0,FMAX30}; flags<=5'b00101; end
            else if (er<=12'sd0)   begin y<=32'b0;              flags<=5'b00011; end
            else begin y<={1'b0,er[7:0],qs_r[22:0]}; flags<={4'b0,(g|r|s)}; end
          end else begin
            e0=expa-expb+12'sd127;
            if (quo[27]) begin sig24=quo[27:4]; g=quo[3]; r=quo[2]; s=(|quo[1:0])|(drem!=0); e=e0; end
            else         begin sig24=quo[26:3]; g=quo[2]; r=quo[1]; s=(quo[0])   |(drem!=0); e=e0-12'sd1; end
            ru=rnd_up(rrm,sgn,g,r|s,sig24[0]); sig_r={1'b0,sig24}+(ru?25'd1:25'd0);
            if (sig_r[24]) begin e=e+12'sd1; sig_r=sig_r>>1; end
            if      (e>=12'sd255) begin y<=ovf_inf(rrm,sgn)?{sgn,8'hFF,23'b0}:{sgn,FMAX30}; flags<=5'b00101; end
            else if (e<=12'sd0)   begin y<={sgn,31'b0};       flags<=5'b00011; end
            else begin y<={sgn,e[7:0],sig_r[22:0]}; flags<={4'b0,(g|r|s)}; end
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
