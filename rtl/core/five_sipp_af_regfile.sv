// ============================================================================
// five_sipp_af_regfile.sv — 32x64 register file, x0 hardwired to 0,
// synchronous write, combinational read with WB->ID same-cycle bypass.
// ============================================================================

`default_nettype none

module five_sipp_af_regfile (
  input  logic        clk,
  input  logic        we,
  input  logic [4:0]  rs1,
  input  logic [4:0]  rs2,
  input  logic [4:0]  rd,
  input  logic [63:0] wdata,
  output logic [63:0] rs1_data,
  output logic [63:0] rs2_data
);

  logic [63:0] regs [0:31];

  always_ff @(posedge clk) begin
    if (we && (rd != 5'h0))
      regs[rd] <= wdata;
  end

  always_comb begin
    if (rs1 == 5'h0)                            rs1_data = 64'h0;
    else if (we && (rd == rs1) && (rd != 5'h0)) rs1_data = wdata;
    else                                        rs1_data = regs[rs1];
  end

  always_comb begin
    if (rs2 == 5'h0)                            rs2_data = 64'h0;
    else if (we && (rd == rs2) && (rd != 5'h0)) rs2_data = wdata;
    else                                        rs2_data = regs[rs2];
  end

endmodule

`default_nettype wire
