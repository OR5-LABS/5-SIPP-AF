// arty_ddr3_axi.sv - 256 MB DDR3 of the Arty A7-100T behind an AXI4 slave port that fits the master of
// af2_mem_top (64-bit data, 1-bit ID, full-width bursts). Makes the clocks for the MIG from the 100 MHz
// board clock. The AXI side and the user logic run on clk (83.33 MHz); rst is synchronous to clk.
// The address is the offset in the memory: the user decodes 0x8000_0000 to 0x8FFF_FFFF.
// Beats narrower than 64 bits are not supported in bursts; use the write strobes.
module arty_ddr3_axi #(parameter real CORE_DIV = 20.0) (  // core_clk = 1000 MHz / CORE_DIV, steps of 0.125
  input  wire        CLK100, ck_rst,                     // ck_rst: board reset, active low
  output wire        clk,
  output wire        core_clk,                           // free clock for the user, asynchronous to clk
  output logic       rst,
  output logic       calib,                              // memory is ready
  input  wire        s_awvalid, output wire s_awready, input wire [27:0] s_awaddr, input wire [0:0] s_awid,
  input  wire [7:0]  s_awlen, input wire [2:0] s_awsize, input wire [1:0] s_awburst,
  input  wire        s_wvalid, output wire s_wready, input wire [63:0] s_wdata, input wire [7:0] s_wstrb, input wire s_wlast,
  output wire        s_bvalid, input wire s_bready, output wire [1:0] s_bresp, output wire [0:0] s_bid,
  input  wire        s_arvalid, output wire s_arready, input wire [27:0] s_araddr, input wire [0:0] s_arid,
  input  wire [7:0]  s_arlen, input wire [2:0] s_arsize, input wire [1:0] s_arburst,
  output wire        s_rvalid, input wire s_rready, output wire [63:0] s_rdata, output wire [1:0] s_rresp, output wire [0:0] s_rid, output wire s_rlast,
  inout  wire [15:0] ddr3_dq, inout wire [1:0] ddr3_dqs_n, ddr3_dqs_p,
  output wire [13:0] ddr3_addr, output wire [2:0] ddr3_ba, output wire ddr3_ras_n, ddr3_cas_n, ddr3_we_n, ddr3_reset_n,
  output wire [0:0]  ddr3_ck_p, ddr3_ck_n, ddr3_cke, ddr3_cs_n, output wire [1:0] ddr3_dm, output wire [0:0] ddr3_odt
);
  wire fb, c167, c200, ccore, clk167, clk200, locked, ui_rst, cal_i;
  wire [3:0] bid, rid;
  assign s_bid = bid[0]; assign s_rid = rid[0];
  MMCME2_BASE #(.CLKIN1_PERIOD(10.0), .CLKFBOUT_MULT_F(10.0), .DIVCLK_DIVIDE(1), .CLKOUT0_DIVIDE_F(CORE_DIV), .CLKOUT1_DIVIDE(5), .CLKOUT2_DIVIDE(6)) u_mmcm (
    .CLKIN1(CLK100), .CLKFBIN(fb), .CLKFBOUT(fb), .CLKFBOUTB(), .CLKOUT0(ccore), .CLKOUT0B(), .CLKOUT1(c200), .CLKOUT1B(),
    .CLKOUT2(c167), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .LOCKED(locked), .PWRDWN(1'b0), .RST(!ck_rst));
  BUFG b0 (.I(c167), .O(clk167)); BUFG b1 (.I(c200), .O(clk200)); BUFG b2 (.I(ccore), .O(core_clk));
  initial begin rst = 1'b1; calib = 1'b0; end
  always @(posedge clk) begin rst <= ui_rst; calib <= cal_i && !ui_rst; end

  arty_ddr3 u_mig (
    .ddr3_dq, .ddr3_dqs_n, .ddr3_dqs_p, .ddr3_addr, .ddr3_ba, .ddr3_ras_n, .ddr3_cas_n, .ddr3_we_n, .ddr3_reset_n,
    .ddr3_ck_p, .ddr3_ck_n, .ddr3_cke, .ddr3_cs_n, .ddr3_dm, .ddr3_odt,
    .sys_clk_i(clk167), .clk_ref_i(clk200), .sys_rst(locked), .ui_clk(clk), .ui_clk_sync_rst(ui_rst), .mmcm_locked(), .device_temp(),
    .init_calib_complete(cal_i), .aresetn(!rst), .app_sr_req(1'b0), .app_ref_req(1'b0), .app_zq_req(1'b0), .app_sr_active(), .app_ref_ack(), .app_zq_ack(),
    .s_axi_awid({3'd0, s_awid}), .s_axi_awaddr(s_awaddr), .s_axi_awlen(s_awlen), .s_axi_awsize(s_awsize), .s_axi_awburst(s_awburst), .s_axi_awlock(1'b0),
    .s_axi_awcache(4'b0011), .s_axi_awprot(3'd0), .s_axi_awqos(4'd0), .s_axi_awvalid(s_awvalid), .s_axi_awready(s_awready),
    .s_axi_wdata(s_wdata), .s_axi_wstrb(s_wstrb), .s_axi_wlast(s_wlast), .s_axi_wvalid(s_wvalid), .s_axi_wready(s_wready),
    .s_axi_bid(bid), .s_axi_bresp(s_bresp), .s_axi_bvalid(s_bvalid), .s_axi_bready(s_bready),
    .s_axi_arid({3'd0, s_arid}), .s_axi_araddr(s_araddr), .s_axi_arlen(s_arlen), .s_axi_arsize(s_arsize), .s_axi_arburst(s_arburst), .s_axi_arlock(1'b0),
    .s_axi_arcache(4'b0011), .s_axi_arprot(3'd0), .s_axi_arqos(4'd0), .s_axi_arvalid(s_arvalid), .s_axi_arready(s_arready),
    .s_axi_rid(rid), .s_axi_rdata(s_rdata), .s_axi_rresp(s_rresp), .s_axi_rlast(s_rlast), .s_axi_rvalid(s_rvalid), .s_axi_rready(s_rready));
endmodule
