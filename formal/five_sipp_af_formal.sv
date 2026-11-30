// formal/five_sipp_af_formal.sv — Formal SVA verification harness for 5-SIPP-AF RV64GC core
`default_nettype none

module five_sipp_af_formal (
  input  logic        clk,
  input  logic        rst,
  input  logic [31:0] imem_rdata,
  input  logic [63:0] dmem_rdata,
  input  logic        dmem_valid,
  input  logic        mtip,
  input  logic        msip,
  input  logic        meip,
  input  logic        seip,
  input  logic [63:0] time_i
);

  logic [63:0] imem_addr;
  logic [63:0] dmem_addr;
  logic [63:0] dmem_wdata;
  logic [7:0]  dmem_be;
  logic        dmem_we;
  logic        dmem_re;
  logic        amo_busy;
  logic        halted;

  five_sipp_af_core #(
    .RESET_ADDR(64'h0),
    .HART_ID(0)
  ) dut (
    .clk        (clk),
    .rst        (rst),
    .imem_addr  (imem_addr),
    .imem_rdata (imem_rdata),
    .dmem_addr  (dmem_addr),
    .dmem_wdata (dmem_wdata),
    .dmem_be    (dmem_be),
    .dmem_we    (dmem_we),
    .dmem_re    (dmem_re),
    .dmem_rdata (dmem_rdata),
    .dmem_valid (dmem_valid),
    .mtip       (mtip),
    .msip       (msip),
    .meip       (meip),
    .seip       (seip),
    .time_i     (time_i),
    .snoop_we   (1'b0),
    .snoop_addr (64'h0),
    .amo_busy   (amo_busy),
    .halted     (halted)
  );

  always_ff @(posedge clk) begin
    if (rst) begin
      assume (!mtip && !msip && !meip && !seip);
    end else begin
      // PC halfword aligned for compressed instructions
      assert (imem_addr[0] == 1'b0);
      // Byte enable non-zero only during memory read or write
      if (!dmem_re && !dmem_we) begin
        assert (dmem_be == 8'h00);
      end
    end
  end

endmodule
