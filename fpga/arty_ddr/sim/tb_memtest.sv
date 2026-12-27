// tb_memtest.sv - test and report logic against a simple AXI memory with random delays. FAULT:
// 0 none, 1 one stuck data bit in one line, 2 address bit 14 ignored, 3 byte strobes ignored,
// 4 no calibration. Prints the UART text.
`timescale 1ns/1ps
module tb_memtest;
  parameter int FAULT = 0; localparam int AW = 16;
  logic clk = 0, rst = 1; always #6 clk = !clk;
  logic awv, awr, wv, wr, wl, bv = 0, arv, arr, rv = 0; logic [AW-1:0] awa, ara; logic [63:0] wd, rd; logic [7:0] ws;
  logic start, next, tdone, bad, pass, fail, busy, txd; logic [1:0] test; logic [31:0] errs, wcyc, rcyc, lmin, lmax, bad_a; logic [63:0] bad_e, bad_g;
  ddr_memtest #(.AW(AW)) u_test (.clk, .rst, .start, .tdone, .test, .errs, .wcyc, .rcyc, .lmin, .lmax, .bad, .bad_a, .bad_e, .bad_g, .next,
    .awvalid(awv), .awready(awr), .awaddr(awa), .wvalid(wv), .wready(wr), .wdata(wd), .wstrb(ws), .wlast(wl), .bvalid(bv), .bresp(2'b00),
    .arvalid(arv), .arready(arr), .araddr(ara), .rvalid(rv), .rresp(2'b00), .rdata(rd));
  ddr_report #(.DIV(4), .AW(AW), .CAL_WAIT(2000), .PAUSE(1000)) u_rep (.clk, .rst, .calib(FAULT != 4), .start, .next, .tdone, .test, .errs, .wcyc, .rcyc,
    .lmin, .lmax, .bad, .bad_a, .bad_e, .bad_g, .txd, .pass, .fail, .busy);
  logic [63:0] mem [1 << (AW-3)]; logic [AW-1:0] wa, ra; logic wh = 0, rh = 0; int wn = 0, rn = 0, rw = 0;
  function automatic logic [AW-1:0] am(input logic [AW-1:0] a); am = (FAULT == 2) ? a & ~16'h4000 : a; endfunction
  assign awr = !wh; assign wr = wh; assign arr = !rh;
  always @(posedge clk) begin
    bv <= 0; rv <= 0;
    if (awv && awr) begin wh <= 1; wa <= awa; wn <= 0; end
    if (wv && wr) begin
      for (int b = 0; b < 8; b++) if (ws[b] || FAULT == 3) mem[am(wa + 16'(8*wn)) >> 3][8*b +: 8] <= wd[8*b +: 8];
      wn <= wn + 1; if (wl != (wn == 7)) $display("BENCH: wrong wlast"); if (wl) begin wh <= 0; bv <= 1; end
    end
    if (arv && arr) begin rh <= 1; ra <= ara; rn <= 0; rw <= $urandom_range(12, 3); end
    else if (rh) begin
      if (rw > 0) rw <= rw - 1;
      else if ($urandom_range(3, 0) != 0) begin
        rv <= 1; rd <= mem[am({ra[AW-1:6], 3'(ra[5:3] + 3'(rn)), 3'd0}) >> 3];
        if (FAULT == 1 && ra[AW-1:6] == 10'h155) rd[37] <= 1'b1;
        rn <= rn + 1; if (rn == 7) rh <= 0;
      end
    end
  end
  // UART receiver
  logic [7:0] c; int nch = 0;
  initial forever begin @(negedge txd); #(12*6); for (int i = 0; i < 8; i++) begin c[i] = txd; if (i < 7) #(12*4); end
    if (i_first(c)) $write("%c", c); wait (txd); end
  function automatic bit i_first(input logic [7:0] x); i_first = (x != 8'h0d); endfunction
  initial begin repeat (10) @(posedge clk); rst <= 0; wait (pass || fail); repeat (4000) @(posedge clk); $display("END pass=%0d fail=%0d", pass, fail); $finish; end
  initial begin #60ms; $display("TIMEOUT"); $finish; end
endmodule
