// axi_cdc.sv - AXI4 clock crossing: one asynchronous FIFO per channel. Both sides must leave reset only
// after both have been in reset together, and before the first transfer.
// The memory is read into a register of the reading clock, only when the synchronised pointer shows that the
// word is complete, so no logic outside the FIFO sees a signal of the other clock.
module cdc_fifo #(parameter int W = 8, parameter int A = 3) (   // depth 2**A, Gray pointers, two synchroniser stages
  input  logic wclk, wrst, input logic wv, output logic wr, input logic [W-1:0] wd,
  input  logic rclk, rrst, output logic rv, input logic rr, output logic [W-1:0] rd
);
  (* ram_style = "distributed" *) logic [W-1:0] mem [1 << A];
  logic [A:0] wb, wg, rb, rg;
  (* ASYNC_REG = "TRUE" *) logic [A:0] wg1, wg2, rg1, rg2;
  assign wr = (wg != {~rg2[A:A-1], rg2[A-2:0]});
  wire       load = (rg != wg2) && (!rv || rr);
  wire [A:0] wn = wb + (A+1)'(wv && wr), rn = rb + (A+1)'(load);
  always_ff @(posedge wclk) begin
    if (wv && wr) mem[wb[A-1:0]] <= wd;
    wb <= wn; wg <= wn ^ (wn >> 1); {rg2, rg1} <= {rg1, rg};
    if (wrst) begin wb <= '0; wg <= '0; rg1 <= '0; rg2 <= '0; end
  end
  always_ff @(posedge rclk) begin
    rb <= rn; rg <= rn ^ (rn >> 1); {wg2, wg1} <= {wg1, wg};
    if (load) begin rd <= mem[rb[A-1:0]]; rv <= 1'b1; end else if (rr) rv <= 1'b0;
    if (rrst) begin rv <= 1'b0; rb <= '0; rg <= '0; wg1 <= '0; wg2 <= '0; end
  end
endmodule

module axi_cdc #(parameter int AW = 28) (
  input  logic s_clk, s_rst, m_clk, m_rst,
  input  logic s_awvalid, output logic s_awready, input logic [AW-1:0] s_awaddr, input logic [0:0] s_awid,
  input  logic [7:0] s_awlen, input logic [2:0] s_awsize, input logic [1:0] s_awburst,
  input  logic s_wvalid, output logic s_wready, input logic [63:0] s_wdata, input logic [7:0] s_wstrb, input logic s_wlast,
  output logic s_bvalid, input logic s_bready, output logic [1:0] s_bresp, output logic [0:0] s_bid,
  input  logic s_arvalid, output logic s_arready, input logic [AW-1:0] s_araddr, input logic [0:0] s_arid,
  input  logic [7:0] s_arlen, input logic [2:0] s_arsize, input logic [1:0] s_arburst,
  output logic s_rvalid, input logic s_rready, output logic [63:0] s_rdata, output logic [1:0] s_rresp, output logic [0:0] s_rid, output logic s_rlast,
  output logic m_awvalid, input logic m_awready, output logic [AW-1:0] m_awaddr, output logic [0:0] m_awid,
  output logic [7:0] m_awlen, output logic [2:0] m_awsize, output logic [1:0] m_awburst,
  output logic m_wvalid, input logic m_wready, output logic [63:0] m_wdata, output logic [7:0] m_wstrb, output logic m_wlast,
  input  logic m_bvalid, output logic m_bready, input logic [1:0] m_bresp, input logic [0:0] m_bid,
  output logic m_arvalid, input logic m_arready, output logic [AW-1:0] m_araddr, output logic [0:0] m_arid,
  output logic [7:0] m_arlen, output logic [2:0] m_arsize, output logic [1:0] m_arburst,
  input  logic m_rvalid, output logic m_rready, input logic [63:0] m_rdata, input logic [1:0] m_rresp, input logic [0:0] m_rid, input logic m_rlast
);
  cdc_fifo #(.W(AW+14), .A(2)) u_aw (.wclk(s_clk), .wrst(s_rst), .wv(s_awvalid), .wr(s_awready), .wd({s_awaddr, s_awid, s_awlen, s_awsize, s_awburst}),
    .rclk(m_clk), .rrst(m_rst), .rv(m_awvalid), .rr(m_awready), .rd({m_awaddr, m_awid, m_awlen, m_awsize, m_awburst}));
  cdc_fifo #(.W(73), .A(4)) u_w (.wclk(s_clk), .wrst(s_rst), .wv(s_wvalid), .wr(s_wready), .wd({s_wdata, s_wstrb, s_wlast}),
    .rclk(m_clk), .rrst(m_rst), .rv(m_wvalid), .rr(m_wready), .rd({m_wdata, m_wstrb, m_wlast}));
  cdc_fifo #(.W(AW+14), .A(2)) u_ar (.wclk(s_clk), .wrst(s_rst), .wv(s_arvalid), .wr(s_arready), .wd({s_araddr, s_arid, s_arlen, s_arsize, s_arburst}),
    .rclk(m_clk), .rrst(m_rst), .rv(m_arvalid), .rr(m_arready), .rd({m_araddr, m_arid, m_arlen, m_arsize, m_arburst}));
  cdc_fifo #(.W(3), .A(2)) u_b (.wclk(m_clk), .wrst(m_rst), .wv(m_bvalid), .wr(m_bready), .wd({m_bresp, m_bid}),
    .rclk(s_clk), .rrst(s_rst), .rv(s_bvalid), .rr(s_bready), .rd({s_bresp, s_bid}));
  cdc_fifo #(.W(68), .A(4)) u_r (.wclk(m_clk), .wrst(m_rst), .wv(m_rvalid), .wr(m_rready), .wd({m_rdata, m_rresp, m_rid, m_rlast}),
    .rclk(s_clk), .rrst(s_rst), .rv(s_rvalid), .rr(s_rready), .rd({s_rdata, s_rresp, s_rid, s_rlast}));
endmodule
