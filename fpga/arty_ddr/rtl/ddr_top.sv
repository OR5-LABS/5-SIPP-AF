// ddr_top.sv - stand-alone DDR3 test for the Arty A7-100T: 100 MHz board clock, MMCM for the MIG
// (166.67 MHz system clock, 200 MHz reference), MIG with AXI4 (64 bit) at 83.33 MHz, test and UART.
// LEDs: 0 calibration done, 1 test running, 2 last run passed, 3 a failure was seen.
module ddr_top #(parameter int AW = 28, parameter int CAL_WAIT = 83_000_000, parameter int PAUSE = 166_000_000, parameter int DIV = 723) (
  input  wire        CLK100, ck_rst,
  output wire [3:0]  led,
  output wire        uart_rxd_out,
  inout  wire [15:0] ddr3_dq, inout wire [1:0] ddr3_dqs_n, ddr3_dqs_p,
  output wire [13:0] ddr3_addr, output wire [2:0] ddr3_ba, output wire ddr3_ras_n, ddr3_cas_n, ddr3_we_n, ddr3_reset_n,
  output wire [0:0]  ddr3_ck_p, ddr3_ck_n, ddr3_cke, ddr3_cs_n, output wire [1:0] ddr3_dm, output wire [0:0] ddr3_odt
);
  wire fb, c167, c200, clk167, clk200, locked, clk, ui_rst, calib, mmcm_l;
  MMCME2_BASE #(.CLKIN1_PERIOD(10.0), .CLKFBOUT_MULT_F(10.0), .DIVCLK_DIVIDE(1), .CLKOUT0_DIVIDE_F(6.0), .CLKOUT1_DIVIDE(5)) u_mmcm (
    .CLKIN1(CLK100), .CLKFBIN(fb), .CLKFBOUT(fb), .CLKFBOUTB(), .CLKOUT0(c167), .CLKOUT0B(), .CLKOUT1(c200), .CLKOUT1B(),
    .CLKOUT2(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .LOCKED(locked), .PWRDWN(1'b0), .RST(!ck_rst));
  BUFG b0 (.I(c167), .O(clk167)); BUFG b1 (.I(c200), .O(clk200));

  logic rst = 1'b1, ck1 = 1'b0, cal = 1'b0; always_ff @(posedge clk) begin rst <= ui_rst; ck1 <= calib; cal <= ck1; end
  wire awv, awr, wv, wr, wl, bv, arv, arr, rv; wire [AW-1:0] awa, ara; wire [63:0] wd, rd; wire [7:0] ws; wire [1:0] br, rr;
  wire start, next, tdone, bad, pass, fail, busy; wire [1:0] test; wire [31:0] errs, wcyc, rcyc, lmin, lmax, bad_a; wire [63:0] bad_e, bad_g;

  ddr_memtest #(.AW(AW)) u_test (.clk, .rst, .start, .tdone, .test, .errs, .wcyc, .rcyc, .lmin, .lmax, .bad, .bad_a, .bad_e, .bad_g, .next,
    .awvalid(awv), .awready(awr), .awaddr(awa), .wvalid(wv), .wready(wr), .wdata(wd), .wstrb(ws), .wlast(wl), .bvalid(bv), .bresp(br),
    .arvalid(arv), .arready(arr), .araddr(ara), .rvalid(rv), .rresp(rr), .rdata(rd));
  ddr_report #(.DIV(DIV), .AW(AW), .CAL_WAIT(CAL_WAIT), .PAUSE(PAUSE)) u_rep (.clk, .rst, .calib(cal), .start, .next, .tdone, .test, .errs, .wcyc, .rcyc,
    .lmin, .lmax, .bad, .bad_a, .bad_e, .bad_g, .txd(uart_rxd_out), .pass, .fail, .busy);
  assign led = {fail, pass, busy, cal};

  arty_ddr3 u_mig (
    .ddr3_dq, .ddr3_dqs_n, .ddr3_dqs_p, .ddr3_addr, .ddr3_ba, .ddr3_ras_n, .ddr3_cas_n, .ddr3_we_n, .ddr3_reset_n,
    .ddr3_ck_p, .ddr3_ck_n, .ddr3_cke, .ddr3_cs_n, .ddr3_dm, .ddr3_odt,
    .sys_clk_i(clk167), .clk_ref_i(clk200), .sys_rst(locked), .ui_clk(clk), .ui_clk_sync_rst(ui_rst), .mmcm_locked(mmcm_l),
    .init_calib_complete(calib), .aresetn(!rst), .app_sr_req(1'b0), .app_ref_req(1'b0), .app_zq_req(1'b0), .app_sr_active(), .app_ref_ack(), .app_zq_ack(),
    .s_axi_awid(4'd0), .s_axi_awaddr(28'(awa)), .s_axi_awlen(8'd7), .s_axi_awsize(3'd3), .s_axi_awburst(2'b01), .s_axi_awlock(1'b0), .s_axi_awcache(4'b0011),
    .s_axi_awprot(3'd0), .s_axi_awqos(4'd0), .s_axi_awvalid(awv), .s_axi_awready(awr),
    .s_axi_wdata(wd), .s_axi_wstrb(ws), .s_axi_wlast(wl), .s_axi_wvalid(wv), .s_axi_wready(wr),
    .s_axi_bid(), .s_axi_bresp(br), .s_axi_bvalid(bv), .s_axi_bready(1'b1),
    .s_axi_arid(4'd0), .s_axi_araddr(28'(ara)), .s_axi_arlen(8'd7), .s_axi_arsize(3'd3), .s_axi_arburst(2'b10), .s_axi_arlock(1'b0), .s_axi_arcache(4'b0011),
    .s_axi_arprot(3'd0), .s_axi_arqos(4'd0), .s_axi_arvalid(arv), .s_axi_arready(arr),
    .s_axi_rid(), .s_axi_rdata(rd), .s_axi_rresp(rr), .s_axi_rlast(), .s_axi_rvalid(rv), .s_axi_rready(1'b1));
endmodule
