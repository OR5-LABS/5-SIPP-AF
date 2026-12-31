// af2_core on af2_tcm, with random waits on both ports and a trap/retire trace for the model
module dut(input wire clk, rst, wait_i, wait_d, mtip, msip, meip, seip, input wire [63:0] time_i,
  output wire rv, rwe, output wire [63:0] rpc, rval, output wire [31:0] rin, output wire [5:0] rrd,
  output wire tv, tirq, output wire [3:0] tca, output wire [63:0] tepc, ttv,
  output logic sv, output logic [38:0] sa, output logic [7:0] sb, output logic [63:0] sd);
  wire if_req, if_flush, if_sign, if_valid, dm_req, dm_kill, dm_sign, dm_valid, dm_sc_fail, cm_req, cm_done;
  wire [38:0] if_va, dm_va; wire [31:0] if_rdata; wire [1:0] if_fault, dm_size, dm_fault; wire [2:0] dm_op; wire [4:0] dm_amo;
  wire [63:0] dm_wdata, dm_rdata; wire [7:0] dm_be;
  af2_core c (.clk, .rst, .if_req, .if_flush, .if_va, .if_sign, .if_valid, .if_rdata, .if_fault,
    .dm_req, .dm_kill, .dm_va, .dm_sign, .dm_op, .dm_amo, .dm_size, .dm_wdata, .dm_be, .dm_valid, .dm_rdata, .dm_fault, .dm_sc_fail,
    .cm_req, .cm_fencei(), .cm_sfence(), .cm_use_va(), .cm_use_asid(), .cm_va(), .cm_asid(), .cm_done,
    .satp(), .if_priv(), .dm_priv(), .sum(), .mxr(), .pmpcfg(), .pmpaddr(), .pmp_upd(),
    .mtip, .msip, .meip, .seip, .time_i,
    .retire_valid(rv), .retire_rd_we(rwe), .retire_pc(rpc), .retire_rd_val(rval), .retire_instr(rin), .retire_rd(rrd));
  af2_tcm m (.clk, .rst, .wait_i, .wait_d, .if_req, .if_sign, .if_va, .if_valid, .if_rdata, .if_fault,
    .dm_req, .dm_kill, .dm_sign, .dm_va, .dm_op, .dm_amo, .dm_size, .dm_wdata, .dm_be, .dm_valid, .dm_rdata, .dm_fault, .dm_sc_fail, .cm_done);
  assign tv = c.tq_valid; assign tirq = c.tq_irq; assign tca = c.tq_cause; assign tepc = c.tq_epc; assign ttv = c.tq_tval;
  // completed plain stores, seen in the cycle in which the store retires
  always_ff @(posedge clk) begin
    sv <= dm_valid && !dm_kill && dm_fault == 2'd0 && m.op == 3'd1; sa <= c.exmem_result[38:0]; sb <= m.be; sd <= m.wd;
  end
  // port rules: one access outstanding, one dm_valid per access
  logic out;
  always_ff @(posedge clk) begin
    out <= !rst && (dm_req || (out && !dm_valid && !dm_kill));
    if (!rst && dm_req && out && !dm_valid && !dm_kill) begin $display("PORT: dm_req while an access is outstanding"); $fatal; end
    if (!rst && m.put && m.sb_v) begin $display("TCM: store buffer overrun"); $fatal; end
  end
endmodule
