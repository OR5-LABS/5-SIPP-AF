// arty_ddr3_soc.sv - arty_ddr3_axi with a clock crossing: the AXI4 slave port runs on core_clk, which is
// 1000 MHz / CORE_DIV (20: 50 MHz, 16: 62.5 MHz, 12.5: 80 MHz). core_rst is released after the memory
// calibration, so the user can access the memory at once. Constraints: arty_ddr3_soc.xdc.
module arty_ddr3_soc #(parameter real CORE_DIV = 20.0) (
  input  wire        CLK100, ck_rst,                     // ck_rst: board reset, active low
  output wire        core_clk,
  output wire        core_rst,                           // active high, synchronous to core_clk
  output wire        calib,                              // memory is ready (not synchronous to core_clk)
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
  wire clk, rst;
  wire m_awvalid, m_awready, m_wvalid, m_wready, m_wlast, m_bvalid, m_bready, m_arvalid, m_arready, m_rvalid, m_rready, m_rlast;
  wire [27:0] m_awaddr, m_araddr; wire [0:0] m_awid, m_arid, m_bid, m_rid; wire [7:0] m_awlen, m_arlen, m_wstrb;
  wire [2:0] m_awsize, m_arsize; wire [1:0] m_awburst, m_arburst, m_bresp, m_rresp; wire [63:0] m_wdata, m_rdata;
  (* ASYNC_REG = "TRUE" *) logic [3:0] rs = 4'hF;
  always @(posedge core_clk or negedge calib) if (!calib) rs <= 4'hF; else rs <= {rs[2:0], 1'b0};
  assign core_rst = rs[3];
  axi_cdc #(.AW(28)) u_cdc (.s_clk(core_clk), .s_rst(core_rst), .m_clk(clk), .m_rst(rst),
    .s_awvalid, .s_awready, .s_awaddr, .s_awid, .s_awlen, .s_awsize, .s_awburst, .s_wvalid, .s_wready, .s_wdata, .s_wstrb, .s_wlast, .s_bvalid, .s_bready,
    .s_bresp, .s_bid, .s_arvalid, .s_arready, .s_araddr, .s_arid, .s_arlen, .s_arsize, .s_arburst, .s_rvalid, .s_rready, .s_rdata, .s_rresp, .s_rid,
    .s_rlast, .s_n, .s_p, .s_n, .s_n, .s_n,
    .m_awvalid(m_awvalid), .m_awready(m_awready), .m_awaddr(m_awaddr), .m_awid(m_awid), .m_awlen(m_awlen), .m_awsize(m_awsize), .m_awburst(m_awburst),
    .m_wvalid(m_wvalid), .m_wready(m_wready), .m_wdata(m_wdata), .m_wstrb(m_wstrb), .m_wlast(m_wlast), .m_bvalid(m_bvalid), .m_bready(m_bready),
    .m_bresp(m_bresp), .m_bid(m_bid), .m_arvalid(m_arvalid), .m_arready(m_arready), .m_araddr(m_araddr), .m_arid(m_arid), .m_arlen(m_arlen),
    .m_arsize(m_arsize), .m_arburst(m_arburst), .m_rvalid(m_rvalid), .m_rready(m_rready), .m_rdata(m_rdata), .m_rresp(m_rresp), .m_rid(m_rid),
    .m_rlast(m_rlast), .m_n(m_n), .m_p(m_p), .m_n(m_n), .m_n(m_n), .m_n(m_n));
  arty_ddr3_axi #(.CORE_DIV(CORE_DIV)) u_ddr (.CLK100, .ck_rst, .clk, .rst, .calib, .core_clk,
    .s_awvalid(m_awvalid), .s_awready(m_awready), .s_awaddr(m_awaddr), .s_awid(m_awid), .s_awlen(m_awlen), .s_awsize(m_awsize), .s_awburst(m_awburst),
    .s_wvalid(m_wvalid), .s_wready(m_wready), .s_wdata(m_wdata), .s_wstrb(m_wstrb), .s_wlast(m_wlast), .s_bvalid(m_bvalid), .s_bready(m_bready),
    .s_bresp(m_bresp), .s_bid(m_bid), .s_arvalid(m_arvalid), .s_arready(m_arready), .s_araddr(m_araddr), .s_arid(m_arid), .s_arlen(m_arlen),
    .s_arsize(m_arsize), .s_arburst(m_arburst), .s_rvalid(m_rvalid), .s_rready(m_rready), .s_rdata(m_rdata), .s_rresp(m_rresp), .s_rid(m_rid),
    .s_rlast(m_rlast), .s_n(m_n), .s_p(m_p), .s_n(m_n), .s_n(m_n), .s_n(m_n),
    .ddr3_dq, .ddr3_dqs_n, .ddr3_dqs_p, .ddr3_addr, .ddr3_ba, .ddr3_ras_n, .ddr3_cas_n, .ddr3_we_n, .ddr3_reset_n,
    .ddr3_ck_p, .ddr3_ck_n, .ddr3_cke, .ddr3_cs_n, .ddr3_dm, .ddr3_odt);
endmodule
