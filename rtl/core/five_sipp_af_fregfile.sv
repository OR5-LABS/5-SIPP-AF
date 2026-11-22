// ============================================================================
// five_sipp_af_fregfile.sv — 32x64 floating-point register file for the 'D'
// extension.  Unlike the integer regfile, f0 is a NORMAL register (not
// hardwired to zero).  Synchronous write, combinational read with a
// WB->read same-cycle bypass (mirrors five_sipp_af_regfile).
// ============================================================================

`default_nettype none

module five_sipp_af_fregfile (
  input  logic        clk,
  input  logic        we,
  input  logic [4:0]  rs1,
  input  logic [4:0]  rs2,
  input  logic [4:0]  rs3,          // third read port (fused multiply-add)
  input  logic [4:0]  rd,
  input  logic [63:0] wdata,
  output logic [63:0] rs1_data,
  output logic [63:0] rs2_data,
  output logic [63:0] rs3_data
);

  logic [63:0] fregs [0:31];

  always_ff @(posedge clk) begin
    if (we) fregs[rd] <= wdata;
  end

  always_comb begin
    if (we && (rd == rs1)) rs1_data = wdata;   // WB->read bypass (f0 included)
    else                   rs1_data = fregs[rs1];
  end

  always_comb begin
    if (we && (rd == rs2)) rs2_data = wdata;
    else                   rs2_data = fregs[rs2];
  end

  always_comb begin
    if (we && (rd == rs3)) rs3_data = wdata;
    else                   rs3_data = fregs[rs3];
  end

endmodule

`default_nettype wire
