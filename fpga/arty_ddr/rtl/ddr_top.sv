// ddr_top.sv - stand-alone DDR3 test for the Arty A7-100T: arty_ddr3_axi (clocks and MIG), memory test, UART.
// LEDs: 0 calibration done, 1 test running, 2 last run passed, 3 a failure was seen.
module ddr_top #(parameter int AW = 28, parameter int CAL_WAIT = 83_000_000, parameter int PAUSE = 166_000_000, parameter int DIV = 723) (
  input  wire        CLK100, ck_rst,
  output wire [3:0]  led,
  output wire        uart_rxd_out,
  inout  wire [15:0] ddr3_dq, inout wire [1:0] ddr3_dqs_n, ddr3_dqs_p,
  output wire [13:0] ddr3_addr, output wire [2:0] ddr3_ba, output wire ddr3_ras_n, ddr3_cas_n, ddr3_we_n, ddr3_reset_n,
  output wire [0:0]  ddr3_ck_p, ddr3_ck_n, ddr3_cke, ddr3_cs_n, output wire [1:0] ddr3_dm, output wire [0:0] ddr3_odt
);
  wire clk, rst, cal;
  wire awv, awr, wv, wr, wl, bv, arv, arr, rv; wire [AW-1:0] awa, ara; wire [63:0] wd, rd; wire [7:0] ws; wire [1:0] br, rr;
  wire start, next, tdone, bad, pass, fail, busy; wire [1:0] test; wire [31:0] errs, wcyc, rcyc, lmin, lmax, bad_a; wire [63:0] bad_e, bad_g;

  ddr_memtest #(.AW(AW)) u_test (.clk, .rst, .start, .tdone, .test, .errs, .wcyc, .rcyc, .lmin, .lmax, .bad, .bad_a, .bad_e, .bad_g, .next,
    .awvalid(awv), .awready(awr), .awaddr(awa), .wvalid(wv), .wready(wr), .wdata(wd), .wstrb(ws), .wlast(wl), .bvalid(bv), .bresp(br),
    .arvalid(arv), .arready(arr), .araddr(ara), .rvalid(rv), .rresp(rr), .rdata(rd));
  ddr_report #(.DIV(DIV), .AW(AW), .CAL_WAIT(CAL_WAIT), .PAUSE(PAUSE)) u_rep (.clk, .rst, .calib(cal), .start, .next, .tdone, .test, .errs, .wcyc, .rcyc,
    .lmin, .lmax, .bad, .bad_a, .bad_e, .bad_g, .txd(uart_rxd_out), .pass, .fail, .busy);
  assign led = {fail, pass, busy, cal};

  arty_ddr3_axi u_mem (.CLK100, .ck_rst, .clk, .rst, .calib(cal),
    .s_awvalid(awv), .s_awready(awr), .s_awaddr(28'(awa)), .s_awid(1'b0), .s_awlen(8'd7), .s_awsize(3'd3), .s_awburst(2'b01),
    .s_wvalid(wv), .s_wready(wr), .s_wdata(wd), .s_wstrb(ws), .s_wlast(wl), .s_bvalid(bv), .s_bready(1'b1), .s_bresp(br), .s_bid(),
    .s_arvalid(arv), .s_arready(arr), .s_araddr(28'(ara)), .s_arid(1'b0), .s_arlen(8'd7), .s_arsize(3'd3), .s_arburst(2'b10),
    .s_rvalid(rv), .s_rready(1'b1), .s_rdata(rd), .s_rresp(rr), .s_rid(), .s_rlast(),
    .ddr3_dq, .ddr3_dqs_n, .ddr3_dqs_p, .ddr3_addr, .ddr3_ba, .ddr3_ras_n, .ddr3_cas_n, .ddr3_we_n, .ddr3_reset_n,
    .ddr3_ck_p, .ddr3_ck_n, .ddr3_cke, .ddr3_cs_n, .ddr3_dm, .ddr3_odt);
endmodule
