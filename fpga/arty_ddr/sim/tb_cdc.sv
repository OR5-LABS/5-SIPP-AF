// tb_cdc.sv - (1) the FIFO of axi_cdc with random clocks, stalls and data: nothing lost, doubled, reordered
// or changed; (2) the memory test through the complete crossing. Parameters: clock half periods in ps.
`timescale 1ps/1ps
module tb_cdc;
  parameter int HS = 10000, HM = 6000; parameter int BUG = 0;
  logic sc = 0, mc = 0, sr = 1, mr = 1; always #(HS) sc = !sc; initial begin #1234; forever #(HM) mc = !mc; end
  // 1: FIFO
  logic wv = 0, wr, rv, rr = 0; logic [31:0] wd, rd, exp = 0, sent = 0; int full = 0, empty = 0, err = 0, pw = 50, pr = 50;
  cdc_fifo #(.W(32), .A(3)) u_f (.wclk(sc), .wrst(sr), .wv(wv), .wr(wr), .wd(wd), .rclk(mc), .rrst(mr), .rv(rv), .rr(rr), .rd(rd));
  function automatic logic [31:0] mix(input logic [31:0] n); mix = (n * 32'h9E3779B1) ^ (n >> 7); endfunction
  always @(posedge sc) if (!sr) begin
    if (wv && wr) sent = sent + 1;
    if (!wr) full = full + 1;
    if (!wv || wr) begin wv <= ($urandom_range(99, 0) < pw) && sent < 200000; wd <= mix(sent); end
    if ($urandom_range(999, 0) == 0) begin pw = $urandom_range(100, 5); pr = $urandom_range(100, 5); end
  end
  always @(posedge mc) if (!mr) begin
    if (rv && rr) begin if (rd != mix(exp + (BUG != 0 && exp == 777 ? 1 : 0))) begin err = err + 1; if (err < 4) $display("FIFO error at word %0d", exp); end exp = exp + 1; end
    if (!rv) empty = empty + 1;
    rr <= $urandom_range(99, 0) < pr;
  end
  // 2: memory test through the crossing
  localparam int AW = 14; logic start = 0, next = 0, tdone, bad; logic [1:0] test; logic [31:0] errs, wc, rc, l0, l1, ba; logic [63:0] be, bg; int tests = 0, terr = 0;
  logic awv, awr, wvx, wrx, wl, bv, arv, arr, rvx; logic [AW-1:0] awa, ara; logic [63:0] wdx, rdx; logic [7:0] ws; logic [1:0] brs, rrs;
  logic Awv, Awr, Wv, Wr, Wl, Bv = 0, Br, Arv, Arr, Rv = 0, Rr, Rl; logic [AW-1:0] Awa, Ara; logic [63:0] Wd, Rd; logic [7:0] Ws;
  ddr_memtest #(.AW(AW)) u_t (.clk(sc), .rst(sr), .start(start), .tdone(tdone), .test(test), .errs(errs), .wcyc(wc), .rcyc(rc), .lmin(l0), .lmax(l1), .bad(bad), .bad_a(ba), .bad_e(be), .bad_g(bg), .next(next),
    .awvalid(awv), .awready(awr), .awaddr(awa), .wvalid(wvx), .wready(wrx), .wdata(wdx), .wstrb(ws), .wlast(wl), .bvalid(bv), .bresp(brs), .arvalid(arv), .arready(arr), .araddr(ara), .rvalid(rvx), .rresp(rrs), .rdata(rdx));
  axi_cdc #(.AW(AW)) u_c (.s_clk(sc), .s_rst(sr), .m_clk(mc), .m_rst(mr), .s_awvalid(awv), .s_awready(awr), .s_awaddr(awa), .s_awid(1'b0), .s_awlen(8'd7), .s_awsize(3'd3), .s_awburst(2'b01),
    .s_wvalid(wvx), .s_wready(wrx), .s_wdata(wdx), .s_wstrb(ws), .s_wlast(wl), .s_bvalid(bv), .s_bready(1'b1), .s_bresp(brs), .s_bid(), .s_arvalid(arv), .s_arready(arr), .s_araddr(ara), .s_arid(1'b0),
    .s_arlen(8'd7), .s_arsize(3'd3), .s_arburst(2'b10), .s_rvalid(rvx), .s_rready(1'b1), .s_rdata(rdx), .s_rresp(rrs), .s_rid(), .s_rlast(),
    .m_awvalid(Awv), .m_awready(Awr), .m_awaddr(Awa), .m_awid(), .m_awlen(), .m_awsize(), .m_awburst(), .m_wvalid(Wv), .m_wready(Wr), .m_wdata(Wd), .m_wstrb(Ws), .m_wlast(Wl),
    .m_bvalid(Bv), .m_bready(Br), .m_bresp(2'b00), .m_bid(1'b0), .m_arvalid(Arv), .m_arready(Arr), .m_araddr(Ara), .m_arid(), .m_arlen(), .m_arsize(), .m_arburst(),
    .m_rvalid(Rv), .m_rready(Rr), .m_rdata(Rd), .m_rresp(2'b00), .m_rid(1'b0), .m_rlast(Rl));
  logic [63:0] mem [1 << (AW-3)]; logic [AW-1:0] wa, ra; logic wh = 0, rh = 0; int wn = 0, rn = 0;
  assign Awr = !wh, Wr = wh && !Bv, Arr = !rh, Rl = 1'b0;
  always @(posedge mc) if (!mr) begin
    if (Bv && Br) Bv <= 0;
    if (Awv && Awr) begin wh <= 1; wa <= Awa; wn <= 0; end
    if (Wv && Wr) begin for (int b = 0; b < 8; b++) if (Ws[b]) mem[(wa >> 3) + wn][8*b +: 8] <= Wd[8*b +: 8]; wn <= wn + 1; if (Wl) begin wh <= 0; Bv <= 1; end end
    if (Arv && Arr) begin rh <= 1; ra <= Ara; rn <= 0; end
    if (Rv && Rr) Rv <= 0;
    if (rh && (!Rv || Rr) && $urandom_range(3, 0) != 0) begin Rv <= 1; Rd <= mem[{ra[AW-1:6], 3'(ra[5:3] + 3'(rn))}]; rn <= rn + 1; if (rn == 7) rh <= 0; end
  end
  always @(posedge sc) begin
    next <= 0; if (tdone) begin tests = tests + 1; terr = terr + errs; next <= 1; end
  end
  initial begin
    #200000 @(posedge mc) mr <= 0; repeat (4) @(posedge sc); sr <= 0; repeat (4) @(posedge sc); start <= 1; @(posedge sc) start <= 0;
    wait (tests == 4 && exp == 200000); #1000000;
    $display("%s FIFO words %0d errors %0d full %0d empty %0d; memory tests %0d errors %0d; half periods %0d %0d ps", (err == 0 && terr == 0 && exp == sent) ? "PASS" : "FAIL", exp, err, full, empty, tests, terr, HS, HM); $finish;
  end
  initial begin #(500ms); $display("FAIL timeout words %0d tests %0d", exp, tests); $finish; end
endmodule
