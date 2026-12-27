// arty_linux_top.sv - Digilent Arty A7-100T: 5-SIPP-AF v2 with 256 MB DDR3, for OpenSBI and Linux.
// LEDs: 0 memory calibrated, 1 core out of reset, 2 powered off, 3 blinks about once per second.
// The red RESET button and a software reset (SBI) restart the core at the boot ROM; memory keeps its contents
// after a software reset.
module arty_linux_top #(
  parameter real CORE_DIV = 20.0,                       // core clock = 1000 MHz / CORE_DIV
  parameter int  CLK_HZ   = 50_000_000,
  parameter      ROMFILE  = "bootrom.mem"
)(
  input  wire        CLK100, ck_rst,
  output wire [3:0]  led,
  input  wire        uart_txd_in,                       // PC -> FPGA
  output wire        uart_rxd_out,                      // FPGA -> PC
  inout  wire [15:0] ddr3_dq, inout wire [1:0] ddr3_dqs_n, ddr3_dqs_p,
  output wire [13:0] ddr3_addr, output wire [2:0] ddr3_ba, output wire ddr3_ras_n, ddr3_cas_n, ddr3_we_n, ddr3_reset_n,
  output wire [0:0]  ddr3_ck_p, ddr3_ck_n, ddr3_cke, ddr3_cs_n, output wire [1:0] ddr3_dm, output wire [0:0] ddr3_odt
);
  wire clk, rst_mem, calib, off, reboot;
  wire awvalid, awready, wvalid, wready, wlast, bvalid, bready, arvalid, arready, rvalid, rready, rlast;
  wire [27:0] awaddr, araddr; wire [0:0] awid, bid, arid, rid; wire [7:0] awlen, arlen, wstrb;
  wire [2:0] awsize, arsize; wire [1:0] awburst, arburst, bresp, rresp; wire [63:0] wdata, rdata;

  // a software reset must not cut a burst: the core is held only after its last transfer had time to finish
  logic [9:0] hold; logic rst;
  always_ff @(posedge clk) begin
    if (rst_mem) begin hold <= '1; rst <= 1'b1; end
    else if (reboot) hold <= '1;
    else if (hold != 0) begin hold <= hold - 1'b1; if (hold == 10'd256) rst <= 1'b1; if (hold == 10'd1) rst <= 1'b0; end
  end

  af2_linux_soc #(.MEM_AW(28), .CLK_HZ(CLK_HZ), .ROMFILE(ROMFILE)) u_soc (.clk, .rst, .uart_rx(uart_txd_in), .uart_tx(uart_rxd_out), .off, .reboot,
    .mem_awvalid(awvalid), .mem_awready(awready), .mem_awaddr(awaddr), .mem_awid(awid), .mem_awlen(awlen), .mem_awsize(awsize), .mem_awburst(awburst),
    .mem_wvalid(wvalid), .mem_wready(wready), .mem_wdata(wdata), .mem_wstrb(wstrb), .mem_wlast(wlast),
    .mem_bvalid(bvalid), .mem_bready(bready), .mem_bresp(bresp), .mem_bid(bid),
    .mem_arvalid(arvalid), .mem_arready(arready), .mem_araddr(araddr), .mem_arid(arid), .mem_arlen(arlen), .mem_arsize(arsize), .mem_arburst(arburst),
    .mem_rvalid(rvalid), .mem_rready(rready), .mem_rdata(rdata), .mem_rresp(rresp), .mem_rid(rid), .mem_rlast(rlast));

  arty_ddr3_soc #(.CORE_DIV(CORE_DIV)) u_ddr (.CLK100, .ck_rst, .core_clk(clk), .core_rst(rst_mem), .calib,
    .s_awvalid(awvalid), .s_awready(awready), .s_awaddr(awaddr), .s_awid(awid), .s_awlen(awlen), .s_awsize(awsize), .s_awburst(awburst),
    .s_wvalid(wvalid), .s_wready(wready), .s_wdata(wdata), .s_wstrb(wstrb), .s_wlast(wlast),
    .s_bvalid(bvalid), .s_bready(bready), .s_bresp(bresp), .s_bid(bid),
    .s_arvalid(arvalid), .s_arready(arready), .s_araddr(araddr), .s_arid(arid), .s_arlen(arlen), .s_arsize(arsize), .s_arburst(arburst),
    .s_rvalid(rvalid), .s_rready(rready), .s_rdata(rdata), .s_rresp(rresp), .s_rid(rid), .s_rlast(rlast),
    .ddr3_dq, .ddr3_dqs_n, .ddr3_dqs_p, .ddr3_addr, .ddr3_ba, .ddr3_ras_n, .ddr3_cas_n, .ddr3_we_n, .ddr3_reset_n,
    .ddr3_ck_p, .ddr3_ck_n, .ddr3_cke, .ddr3_cs_n, .ddr3_dm, .ddr3_odt);

  logic [25:0] blink; always_ff @(posedge clk) blink <= blink + 1'b1;
  assign led = {blink[25], off, !rst, calib};
endmodule
