// ============================================================================
// five_sipp_af_hazard.sv — 64-bit load-use detection + EX-stage forwarding.
// ============================================================================

`default_nettype none

module five_sipp_af_hazard
  import five_sipp_af_pkg::*;
(
  input  logic        idex_valid,
  input  logic        idex_mem_read,
  input  logic [4:0]  idex_rd,

  input  logic        exmem_valid,
  input  logic        exmem_reg_write,
  input  logic [4:0]  exmem_rd,
  input  logic [63:0] exmem_result,

  input  logic        memwb_valid,
  input  logic        memwb_reg_write,
  input  logic [4:0]  memwb_rd,
  input  logic [63:0] memwb_result,

  input  logic [4:0]  id_rs1,
  input  logic [4:0]  id_rs2,
  input  logic [4:0]  ex_rs1,
  input  logic [4:0]  ex_rs2,
  input  logic [63:0] ex_rs1_orig,
  input  logic [63:0] ex_rs2_orig,

  output logic        stall_if,
  output logic        stall_id,
  output logic        flush_id,
  output logic        flush_ex,

  output logic [63:0] fwd_rs1,
  output logic [63:0] fwd_rs2
);

  logic load_use_hazard;
  always_comb begin
    load_use_hazard = idex_valid && idex_mem_read && (idex_rd != 5'h0)
                   && ((idex_rd == id_rs1) || (idex_rd == id_rs2));
  end

  assign stall_if = load_use_hazard;
  assign stall_id = load_use_hazard;
  assign flush_id = load_use_hazard;
  assign flush_ex = 1'b0;

  always_comb begin
    if (exmem_valid && exmem_reg_write && (exmem_rd != 5'h0) && (exmem_rd == ex_rs1))
      fwd_rs1 = exmem_result;
    else if (memwb_valid && memwb_reg_write && (memwb_rd != 5'h0) && (memwb_rd == ex_rs1))
      fwd_rs1 = memwb_result;
    else
      fwd_rs1 = ex_rs1_orig;
  end

  always_comb begin
    if (exmem_valid && exmem_reg_write && (exmem_rd != 5'h0) && (exmem_rd == ex_rs2))
      fwd_rs2 = exmem_result;
    else if (memwb_valid && memwb_reg_write && (memwb_rd != 5'h0) && (memwb_rd == ex_rs2))
      fwd_rs2 = memwb_result;
    else
      fwd_rs2 = ex_rs2_orig;
  end

endmodule

`default_nettype wire
