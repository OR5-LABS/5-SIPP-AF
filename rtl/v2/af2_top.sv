// af2_top.sv - 5-SIPP-AF v2: core with FPU, MMU, PMP and L1 caches behind one AXI4 master port.
module af2_top #(
  parameter logic [63:0] RESET_PC = 64'h8000_0000, HART_ID = 64'd0,
  parameter logic [31:0] FETCH_UNC_END = 32'h8000_0000
)(
  input  wire         clk, rst,
  input  wire         mtip, msip, meip, seip,
  input  wire  [63:0] time_i,
  output wire         m_arvalid, input wire m_arready,
  output wire  [31:0] m_araddr, output wire [0:0] m_arid, output wire [7:0] m_arlen,
  output wire  [2:0]  m_arsize, output wire [1:0] m_arburst, output wire [3:0] m_arcache, output wire [2:0] m_arprot,
  input  wire         m_rvalid, output wire m_rready,
  input  wire  [63:0] m_rdata, input wire [0:0] m_rid, input wire [1:0] m_rresp, input wire m_rlast,
  output wire         m_awvalid, input wire m_awready,
  output wire  [31:0] m_awaddr, output wire [0:0] m_awid, output wire [7:0] m_awlen,
  output wire  [2:0]  m_awsize, output wire [1:0] m_awburst, output wire [3:0] m_awcache, output wire [2:0] m_awprot,
  output wire         m_wvalid, input wire m_wready,
  output wire  [63:0] m_wdata, output wire [7:0] m_wstrb, output wire m_wlast,
  input  wire         m_bvalid, output wire m_bready, input wire [1:0] m_bresp, input wire [0:0] m_bid,
  output wire         retire_valid, retire_rd_we,
  output wire  [63:0] retire_pc, retire_rd_val,
  output wire  [31:0] retire_instr,
  output wire  [5:0]  retire_rd
);
  wire if_req, if_flush, if_sign, if_valid, dm_req, dm_kill, dm_sign, dm_valid, dm_sc_fail;
  wire cm_req, cm_fencei, cm_sfence, cm_use_va, cm_use_asid, cm_done, sum, mxr, pmp_upd;
  wire [38:0] if_va, dm_va;
  wire [31:0] if_rdata;
  wire [1:0]  if_fault, dm_size, dm_fault, if_priv, dm_priv;
  wire [2:0]  dm_op;
  wire [4:0]  dm_amo;
  wire [63:0] dm_wdata, dm_rdata, cm_va, satp;
  wire [7:0]  dm_be;
  wire [15:0] cm_asid;
  wire [7:0][7:0]  pmpcfg;
  wire [7:0][53:0] pmpaddr;

  af2_core #(.RESET_PC(RESET_PC), .HART_ID(HART_ID), .FPU(1'b1), .MMU(1'b1), .PMP(1'b1)) u_core (.*);
  af2_mem_top #(.FETCH_UNC_END(FETCH_UNC_END)) u_mem (.*, .cm_va(cm_va[38:0]));
endmodule
