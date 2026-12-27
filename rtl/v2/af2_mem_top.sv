// af2_mem_top.sv - memory system of 5-SIPP-AF v2: I-cache, D-cache, TLBs, Sv39 walker, PMP and
// AXI4 master (64-bit data, 32-bit address, ARID 0: instructions, ARID 1: data; AWID 0).
// Interface: docs/V2_ARCHITECTURE.md, "Interface details". SFENCE.VMA drops both TLBs whatever
// its operands are. FENCE.I writes back the D-cache, waits for the memory, then empties the I-cache.
`include "af2_mem_pkg.sv"
module af2_mem_top import af2_mem_pkg::*; #(
  parameter int TLB_N = 8, parameter int NPMP = 8, parameter logic [31:0] FETCH_UNC_END = 32'h8000_0000
) (
  input  logic        clk, rst,
  // instruction port
  input  logic        if_req, if_flush,
  input  logic [38:0] if_va,
  input  logic        if_sign,
  output logic        if_valid,
  output logic [31:0] if_rdata,
  output logic [1:0]  if_fault,
  // data port
  input  logic        dm_req,
  input  logic [38:0] dm_va,
  input  logic        dm_sign,
  input  logic [2:0]  dm_op,
  input  logic [4:0]  dm_amo,
  input  logic [1:0]  dm_size,
  input  logic [63:0] dm_wdata,
  input  logic [7:0]  dm_be,
  input  logic        dm_kill,
  output logic        dm_valid,
  output logic [63:0] dm_rdata,
  output logic [1:0]  dm_fault,
  output logic        dm_sc_fail,
  // state of the core
  input  logic [63:0] satp,
  input  logic [1:0]  if_priv, dm_priv,
  input  logic        sum, mxr,
  input  logic [NPMP-1:0][7:0]  pmpcfg,
  input  logic [NPMP-1:0][53:0] pmpaddr,
  input  logic        pmp_upd,
  // FENCE.I, SFENCE.VMA
  input  logic        cm_req, cm_fencei, cm_sfence, cm_use_va, cm_use_asid,
  input  logic [38:0] cm_va,
  input  logic [15:0] cm_asid,
  output logic        cm_done,
  // AXI4 master
  output logic        m_arvalid, input logic m_arready,
  output logic [31:0] m_araddr, output logic [0:0] m_arid, output logic [7:0] m_arlen,
  output logic [2:0]  m_arsize, output logic [1:0] m_arburst, output logic [3:0] m_arcache, output logic [2:0] m_arprot,
  input  logic        m_rvalid, output logic m_rready,
  input  logic [63:0] m_rdata, input logic [0:0] m_rid, input logic [1:0] m_rresp, input logic m_rlast,
  output logic        m_awvalid, input logic m_awready,
  output logic [31:0] m_awaddr, output logic [0:0] m_awid, output logic [7:0] m_awlen,
  output logic [2:0]  m_awsize, output logic [1:0] m_awburst, output logic [3:0] m_awcache, output logic [2:0] m_awprot,
  output logic        m_wvalid, input logic m_wready,
  output logic [63:0] m_wdata, output logic [7:0] m_wstrb, output logic m_wlast,
  input  logic        m_bvalid, output logic m_bready, input logic [1:0] m_bresp, input logic [0:0] m_bid
);
  wire trans_on = (satp[63:60] == 4'd8);
  logic i_wreq, d_wreq, i_wbare, d_wbare, i_wdone, d_wdone, i_fill, d_fill;
  logic [26:0] i_wvpn, d_wvpn;
  logic [1:0]  w_fault;
  tlb_entry_t  fe;
  logic        pt_req, pt_ack, pt_err;
  logic [31:0] pt_pa;
  logic [63:0] pt_data;
  logic        clean_req, clean_done, inv_req, inv_done, sf;
  logic        i_arv, d_arv, i_arrdy, d_arrdy, i_line, d_line, d_aw_line;
  logic [31:0] i_ara, d_ara;
  logic [1:0]  d_arsz, d_awsz;
  logic        i_rrdy, d_rrdy;

  // SFENCE.VMA, FENCE.I
  logic cm_f;
  assign clean_req = cm_req && cm_fencei;
  assign inv_req   = clean_done;
  always_ff @(posedge clk) begin
    sf   <= cm_req && cm_sfence;
    cm_f <= cm_req && !cm_fencei;
    if (rst) begin sf <= 1'b0; cm_f <= 1'b0; end
  end
  assign cm_done = cm_f || inv_done;
  wire tlb_flush = sf || pmp_upd;
  // the virtual tags of the caches belong to one satp, SUM and MXR
  logic [63:0] satp_q; logic sum_q, mxr_q;
  always_ff @(posedge clk) begin satp_q <= satp; sum_q <= sum; mxr_q <= mxr; end
  wire satp_new = (satp_q != satp);
  wire perm_new = (sum_q != sum) || (mxr_q != mxr);

  af2_mem_icache #(.TLB_N(TLB_N), .UNC_END(FETCH_UNC_END)) u_i (.clk, .rst, .if_req, .if_flush, .if_va, .if_sign, .if_valid,
    .if_rdata, .if_fault, .trans_on, .asid(satp[59:44]), .priv(if_priv), .tlb_flush, .ctx_new(satp_new), .inv_req, .inv_done,
    .w_req(i_wreq), .w_vpn(i_wvpn), .w_bare(i_wbare), .w_done(i_wdone), .w_fill(i_fill), .w_fault, .w_fe(fe),
    .ar_v(i_arv), .ar_a(i_ara), .ar_line(i_line), .ar_rdy(i_arrdy), .r_v(m_rvalid && !m_rid[0]), .r_err(m_rresp[1]),
    .r_d(m_rdata), .r_rdy(i_rrdy));

  af2_mem_dcache #(.TLB_N(TLB_N)) u_d (.clk, .rst, .dm_req, .dm_va, .dm_sign, .dm_op, .dm_amo, .dm_size, .dm_wdata, .dm_be,
    .dm_kill, .dm_valid, .dm_rdata, .dm_fault, .dm_sc_fail, .trans_on, .asid(satp[59:44]), .priv(dm_priv), .sum, .mxr,
    .tlb_flush, .ctx_new(satp_new || perm_new), .clean_req, .clean_done, .w_req(d_wreq), .w_vpn(d_wvpn), .w_bare(d_wbare), .w_done(d_wdone),
    .w_fill(d_fill), .w_fault, .w_fe(fe), .pt_req, .pt_pa, .pt_ack, .pt_err, .pt_data,
    .ar_v(d_arv), .ar_a(d_ara), .ar_line(d_line), .ar_size(d_arsz), .ar_rdy(d_arrdy), .r_v(m_rvalid && m_rid[0]),
    .r_err(m_rresp[1]), .r_d(m_rdata), .r_rdy(d_rrdy), .aw_v(m_awvalid), .aw_a(m_awaddr), .aw_line(d_aw_line),
    .aw_size(d_awsz), .aw_rdy(m_awready), .wr_v(m_wvalid), .wr_last(m_wlast), .wr_d(m_wdata), .wr_s(m_wstrb),
    .wr_rdy(m_wready), .b_v(m_bvalid), .b_err(m_bresp[1]));

  af2_mem_walker #(.NPMP(NPMP)) u_w (.clk, .rst, .flush(tlb_flush), .satp_asid(satp[59:44]), .satp_ppn(satp[43:0]), .pmpcfg,
    .pmpaddr, .req_i(i_wreq), .req_d(d_wreq), .vpn_i(i_wvpn), .vpn_d(d_wvpn), .bare_i(i_wbare), .bare_d(d_wbare),
    .done_i(i_wdone), .done_d(d_wdone), .fault(w_fault), .fill_i(i_fill), .fill_d(d_fill), .fe,
    .rd_req(pt_req), .rd_pa(pt_pa), .rd_ack(pt_ack), .rd_err(pt_err), .rd_data(pt_data));

  // read address channel: data first; the choice is kept until the handshake
  logic ar_lock, ar_who;
  wire  ar_sel = ar_lock ? ar_who : d_arv;
  always_ff @(posedge clk) begin
    ar_lock <= m_arvalid && !m_arready; ar_who <= ar_sel;
    if (rst) ar_lock <= 1'b0;
  end
  wire  ar_ln = ar_sel ? d_line : i_line;
  assign m_arvalid = ar_sel ? d_arv : i_arv;
  assign m_araddr  = ar_sel ? d_ara : i_ara;
  assign m_arid    = ar_sel;
  assign m_arlen   = ar_ln ? 8'd7 : 8'd0;
  assign m_arburst = ar_ln ? 2'b10 : 2'b01;                    // WRAP for lines
  assign m_arsize  = ar_ln ? 3'd3 : ar_sel ? {1'b0, d_arsz} : 3'd2;
  assign m_arcache = ar_ln ? 4'b0011 : 4'b0000;
  assign m_arprot  = {!ar_sel, 2'b00};
  assign i_arrdy = m_arready && !ar_sel; assign d_arrdy = m_arready && ar_sel;
  assign m_rready  = m_rid[0] ? d_rrdy : i_rrdy;
  assign m_awid = 1'b0; assign m_awlen = d_aw_line ? 8'd7 : 8'd0; assign m_awsize = {1'b0, d_awsz}; assign m_awburst = 2'b01;
  assign m_awcache = d_aw_line ? 4'b0011 : 4'b0000; assign m_awprot = 3'b000;
  assign m_bready = 1'b1;
endmodule
