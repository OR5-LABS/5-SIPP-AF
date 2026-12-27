// ddr_memtest.sv - writes and checks the whole memory through AXI4 with the bursts of the 5-SIPP-AF v2
// caches: 64-byte lines, write INCR, read WRAP, one access at a time. Four tests:
//   0 address in the data, 1 its complement, 2 pseudo-random data with scattered line order and every
//   wrap start, 3 byte strobes: even bytes are overwritten, odd bytes must keep the data of test 2.
module ddr_memtest #(parameter int AW = 28) (
  input  logic          clk, rst, start,
  output logic          tdone,             // pulse after each test; the results below are valid
  output logic [1:0]    test,
  output logic [31:0]   errs, wcyc, rcyc, lmin, lmax,
  output logic          bad,               // sticky: first wrong doubleword
  output logic [31:0]   bad_a,
  output logic [63:0]   bad_e, bad_g,
  input  logic          next,              // continue with the next test
  output logic          awvalid, input logic awready, output logic [AW-1:0] awaddr,
  output logic          wvalid, input logic wready, output logic [63:0] wdata, output logic [7:0] wstrb, output logic wlast,
  input  logic          bvalid, input logic [1:0] bresp,
  output logic          arvalid, input logic arready, output logic [AW-1:0] araddr,
  input  logic          rvalid, input logic [1:0] rresp, input logic [63:0] rdata
);
  localparam int LW = AW - 6;                                  // line number
  typedef enum logic [2:0] { IDLE, WR, WB, RA, RD, REP } st_e;
  st_e st;
  logic [LW-1:0] ln; logic [LW:0] cnt; logic [2:0] beat; logic [31:0] lat;
  // line order: 0, 1, 2 ... or steps by an odd constant, which also visits every line once
  wire [LW-1:0] step = test[1] ? LW'(22'h155557) : LW'(1);
  wire [2:0]    first = test[1] ? ln[2:0] ^ ln[5:3] : 3'd0;    // first doubleword of a wrapping read

  function automatic logic [63:0] pat(input logic [1:0] t, input logic [AW-1:3] a);
    logic [31:0] x; logic [63:0] h;
    x = 32'(a) << 3;
    h = {x, x} ^ {x[8:0], x, x[31:9]} ^ {x[18:0], x, x[31:19]} ^ 64'hA5C3_96E1_5A3C_691E;
    case (t) 2'd0: pat = {~x, x}; 2'd1: pat = {x, ~x}; 2'd2: pat = h; default: pat = {~h[31:0], h[63:32]}; endcase
  endfunction
  function automatic logic [63:0] want(input logic [1:0] t, input logic [AW-1:3] a);
    logic [63:0] n, o; n = pat(t, a); o = pat(2'd2, a);
    want = n;
    if (t == 2'd3) for (int b = 1; b < 8; b += 2) want[8*b +: 8] = o[8*b +: 8];
  endfunction

  assign awaddr = {ln, 6'd0};       assign wdata = pat(test, {ln, beat});
  assign wstrb  = (test == 2'd3) ? 8'h55 : 8'hFF; assign wlast = (beat == 3'd7);
  assign araddr = {ln, first, 3'd0};

  // checker: one register stage
  logic          c_v, c_r; logic [AW-1:3] c_a; logic [63:0] c_d, c_w, d_d; logic [AW-1:3] d_a; logic d_v, d_r;
  always_ff @(posedge clk) begin
    c_v <= (st == RD) && rvalid; c_r <= |rresp; c_a <= {ln, beat}; c_d <= rdata;
    d_v <= c_v; d_r <= c_r; d_a <= c_a; d_d <= c_d; c_w <= want(test, c_a);
    if (start || next) errs <= '0;
    if (start) bad <= 1'b0;
    if ((d_v && (d_r || d_d != c_w)) || (st == WB && bvalid && |bresp)) begin
      if (!(&errs)) errs <= errs + 1'b1;
      if (!bad && d_v) begin bad <= 1'b1; bad_a <= 32'(d_a) << 3; bad_e <= c_w; bad_g <= d_d; end
    end
    if (rst) begin c_v <= 1'b0; d_v <= 1'b0; bad <= 1'b0; errs <= '0; end
  end

  logic [2:0] tail;
  always_ff @(posedge clk) begin
    tdone <= 1'b0;
    if (st == WR || st == WB) wcyc <= wcyc + 1'b1;
    if (st == RA || st == RD) rcyc <= rcyc + 1'b1;
    if (awvalid && awready) awvalid <= 1'b0;
    if (arvalid && arready) arvalid <= 1'b0;
    case (st)
      IDLE: if (start) begin test <= 2'd0; st <= WR; awvalid <= 1'b1; wvalid <= 1'b1; end
      WR: if (wready && wvalid) begin
        beat <= beat + 1'b1;
        if (wlast) begin wvalid <= 1'b0; st <= WB; end
      end
      WB: if (bvalid) begin
        ln <= ln + step; cnt <= cnt + 1'b1; st <= WR; awvalid <= 1'b1; wvalid <= 1'b1;
        if (cnt[LW-1:0] == '1) begin awvalid <= 1'b0; wvalid <= 1'b0; cnt <= '0; st <= RA; ln <= '0; arvalid <= 1'b1; beat <= test[1] ? 3'd0 : 3'd0; end
      end
      RA: begin                                                  // araddr is stable: ln changes only after the burst
        lat <= 32'd1; beat <= first; st <= RD; tail <= 3'd0;
      end
      RD: begin
        if (tail == 3'd0 && !rvalid) lat <= lat + 1'b1;
        if (rvalid) begin
          beat <= beat + 1'b1; tail <= tail + 1'b1;
          if (tail == 3'd0) begin if (lat < lmin) lmin <= lat; if (lat > lmax) lmax <= lat; end
          if (tail == 3'd7) begin
            ln <= ln + step; cnt <= cnt + 1'b1; st <= RA; arvalid <= 1'b1;
            if (cnt[LW-1:0] == '1) begin arvalid <= 1'b0; cnt <= '0; ln <= '0; beat <= '0; st <= REP; tail <= '0; end
          end
        end
      end
      default: begin                                             // REP: let the checker finish, then report
        if (tail != 3'd7) begin tail <= tail + 1'b1; tdone <= (tail == 3'd6); end
        else if (next) begin
          test <= test + 1'b1; wcyc <= '0; rcyc <= '0; lmin <= '1; lmax <= '0;
          st <= (test == 2'd3) ? IDLE : WR; awvalid <= (test != 2'd3); wvalid <= (test != 2'd3);
        end
      end
    endcase
    if (rst) begin
      st <= IDLE; awvalid <= 1'b0; wvalid <= 1'b0; arvalid <= 1'b0; ln <= '0; cnt <= '0; beat <= '0; test <= '0;
      wcyc <= '0; rcyc <= '0; lmin <= '1; lmax <= '0; tail <= '0;
    end
  end
endmodule
