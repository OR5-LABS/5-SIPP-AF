// af2_tage.sv - branch direction predictor: a table of 2-bit counters indexed by the PC and three
// tagged tables indexed by the PC and 8, 16 and 32 branches of global history. The longest history
// whose tag matches decides. The information read with a prediction travels with the branch and
// comes back with its outcome, so every table needs one read and one write port (LUT RAM).
`include "af2_pkg.sv"
module af2_tage import af2_pkg::*; (
  input  wire         clk, rst,
  input  wire  [63:0] pc,
  input  wire  [31:0] hist,
  output bp_info_t    info,
  output wire         taken,
  // outcome
  input  wire         upd, upd_taken,
  input  wire  [63:0] upd_pc,
  input  wire  [31:0] upd_hist,
  input  bp_info_t    upd_info
);
  localparam int unsigned N = 3, IW = 7, TW = 8, BW = 9;
  function automatic logic [31:0] hmask(input logic [31:0] h, input int unsigned t);
    hmask = (t == 0) ? {24'd0, h[7:0]} : (t == 1) ? {16'd0, h[15:0]} : h;
  endfunction
  function automatic logic [IW-1:0] idx(input logic [63:0] a, input logic [31:0] hh);
    idx = a[IW:1] ^ a[2*IW:IW+1] ^ hh[6:0] ^ hh[13:7] ^ hh[20:14] ^ hh[27:21] ^ {3'd0, hh[31:28]};
  endfunction
  function automatic logic [TW-1:0] tag(input logic [63:0] a, input logic [31:0] hh);
    tag = a[TW:1] ^ hh[7:0] ^ hh[15:8] ^ hh[23:16] ^ hh[31:24] ^
          {hh[6:0] ^ hh[13:7] ^ hh[20:14] ^ hh[27:21] ^ {3'd0, hh[31:28]}, 1'b0};
  endfunction

  (* ram_style = "distributed" *) logic [1:0] base [0:(1<<BW)-1];
  initial for (int i = 0; i < (1<<BW); i++) base[i] = 2'b01;
  assign info.base = base[pc[BW:1]];

  // prediction of an information record: longest match, and what it would be without that match
  function automatic logic dir(input bp_info_t i);
    dir = i.hit[2] ? i.ctr[2][2] : i.hit[1] ? i.ctr[1][2] : i.hit[0] ? i.ctr[0][2] : i.base[1];
  endfunction
  function automatic logic alt(input bp_info_t i);
    logic h1, h0;
    h1 = i.hit[2] & i.hit[1]; h0 = (i.hit[2] | i.hit[1]) & i.hit[0];
    alt = h1 ? i.ctr[1][2] : h0 ? i.ctr[0][2] : i.base[1];
  endfunction
  assign taken = dir(info);

  wire       u_miss = (dir(upd_info) != upd_taken), u_diff = (dir(upd_info) != alt(upd_info));
  wire [2:0] prov   = upd_info.hit[2] ? 3'b100 : upd_info.hit[1] ? 3'b010 : upd_info.hit[0] ? 3'b001 : 3'b000;
  wire [2:0] longer = {!prov[2], !(|prov[2:1]), !(|prov)};
  wire [2:0] free   = {longer[2] && upd_info.u[2] == 2'd0, longer[1] && upd_info.u[1] == 2'd0, longer[0] && upd_info.u[0] == 2'd0};
  wire [2:0] pick   = free[0] ? 3'b001 : free[1] ? 3'b010 : free[2] ? 3'b100 : 3'b000;

  for (genvar t = 0; t < N; t++) begin : g_t
    (* ram_style = "distributed" *) logic [TW+4:0] ram [0:(1<<IW)-1];      // tag, counter, usefulness
    initial for (int i = 0; i < (1<<IW); i++) ram[i] = '0;
    wire [31:0]   rh = hmask(hist, t), wh = hmask(upd_hist, t);
    wire [TW+4:0] q  = ram[idx(pc, rh)];
    assign info.hit[t] = (q[TW+4:5] == tag(pc, rh));
    assign info.ctr[t] = q[4:2];
    assign info.u[t]   = q[1:0];

    wire [2:0] c = upd_info.ctr[t];              // 111 strongly taken ... 000 strongly not taken
    wire [1:0] u = upd_info.u[t];
    logic      we; logic [2:0] cn; logic [1:0] un;
    always_comb begin
      we = 1'b0; cn = c; un = u;
      if (prov[t]) begin
        we = 1'b1;
        cn = upd_taken ? ((c == 3'b111) ? c : c + 3'd1) : ((c == 3'b000) ? c : c - 3'd1);
        if (u_diff) un = !u_miss ? ((u == 2'd3) ? u : u + 2'd1) : ((u == 2'd0) ? u : u - 2'd1);
      end else if (u_miss && pick[t]) begin we = 1'b1; cn = upd_taken ? 3'b100 : 3'b011; un = 2'd0; end
      else if (u_miss && longer[t] && pick == 3'b000) begin we = 1'b1; un = u - 2'd1; end
    end
    // an entry whose usefulness is lowered keeps its own tag, which this branch does not know
    logic [TW-1:0] keep;
    assign keep = upd_info.tag[t];
    always_ff @(posedge clk) if (upd && we)
      ram[idx(upd_pc, wh)] <= {(prov[t] || pick[t]) ? tag(upd_pc, wh) : keep, cn, un};
    assign info.tag[t] = q[TW+4:5];
  end

  wire [1:0] b = upd_info.base;
  always_ff @(posedge clk) if (upd && prov == 3'b000)
    base[upd_pc[BW:1]] <= upd_taken ? ((b == 2'd3) ? b : b + 2'd1) : ((b == 2'd0) ? b : b - 2'd1);
endmodule
