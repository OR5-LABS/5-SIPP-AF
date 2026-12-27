// af2_top with its AXI port brought out for vtop.cpp, and a trace of completed instructions and stores.
module vtop (input wire clk, rst, mtip, msip, meip, seip, input wire [63:0] time_i,
  output wire arv, input wire arr, output wire [31:0] ara, output wire arid, output wire [7:0] arlen, output wire [2:0] arsize, output wire [1:0] arburst,
  input wire rv, output wire rr, input wire [63:0] rd, input wire rid, input wire [1:0] rresp, input wire rlast,
  output wire awv, input wire awr, output wire [31:0] awa, output wire [7:0] awlen, output wire [2:0] awsize,
  output wire wv, input wire wr, output wire [63:0] wd, output wire [7:0] ws, output wire wlast,
  input wire bv, output wire br, input wire [1:0] bresp,
  output wire t_v, t_we, output wire [63:0] t_pc, t_val, output wire [31:0] t_in, output wire [5:0] t_rd,
  output wire x_v, x_irq, output wire [3:0] x_ca, output wire [63:0] x_epc, x_tval,
  output wire s_v, output logic [38:0] s_a, output logic [63:0] s_d,
  output wire c_if, c_dm, c_mis);
  af2_top u (.clk, .rst, .mtip, .msip, .meip, .seip, .time_i,
    .m_arvalid(arv), .m_arready(arr), .m_araddr(ara), .m_arid(arid), .m_arlen(arlen), .m_arsize(arsize), .m_arburst(arburst), .m_arcache(), .m_arprot(),
    .m_rvalid(rv), .m_rready(rr), .m_rdata(rd), .m_rid(rid), .m_rresp(rresp), .m_rlast(rlast),
    .m_awvalid(awv), .m_awready(awr), .m_awaddr(awa), .m_awid(), .m_awlen(awlen), .m_awsize(awsize), .m_awburst(), .m_awcache(), .m_awprot(),
    .m_wvalid(wv), .m_wready(wr), .m_wdata(wd), .m_wstrb(ws), .m_wlast(wlast), .m_bvalid(bv), .m_bready(br), .m_bresp(bresp), .m_bid(1'b0),
    .retire_valid(t_v), .retire_rd_we(t_we), .retire_pc(t_pc), .retire_rd_val(t_val), .retire_instr(t_in), .retire_rd(t_rd));
  assign x_v = u.u_core.tq_valid; assign x_irq = u.u_core.tq_irq; assign x_ca = u.u_core.tq_cause; assign x_epc = u.u_core.tq_epc; assign x_tval = u.u_core.tq_tval;
  logic s_p;
  always_ff @(posedge clk) begin
    if (u.dm_req) begin s_p <= (u.dm_op == 3'd1); s_a <= {u.dm_va[38:3], 3'd0}; s_d <= u.dm_wdata; end
    if (rst) s_p <= 1'b0;
  end
  assign s_v = s_p && u.dm_valid && !u.dm_kill && u.dm_fault == 2'd0;
  // cycle accounting: waiting for an instruction, for data, a redirect from EX or MEM
  assign c_if = !u.u_core.if_ok; assign c_dm = u.u_core.mem_stall; assign c_mis = u.u_core.redirect | u.u_core.late_miss;
endmodule
