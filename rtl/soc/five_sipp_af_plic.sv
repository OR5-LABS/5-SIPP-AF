// ============================================================================
// five_sipp_af_plic.sv — Minimal PLIC (8 sources, M+S contexts), 64-bit MMIO.
// Same logic as Five-SIPP-ES's PLIC but with a 64-bit read/write interface.
// ============================================================================

`default_nettype none

module five_sipp_af_plic #(
  parameter int N_SOURCES = 8
)(
  input  logic        clk, rst,
  input  logic [23:0] addr,
  input  logic [63:0] wdata,
  input  logic        we, re,
  output logic [63:0] rdata,
  input  logic [N_SOURCES-1:0] src,
  output logic        meip, seip
);

  logic [3:0]  prio_r [0:N_SOURCES];
  logic        pend_r [0:N_SOURCES];
  logic [N_SOURCES:0] enab_m_r, enab_s_r;
  logic [3:0]  th_m_r, th_s_r;
  logic [3:0]  claim_m_id, claim_s_id;

  integer i;
  always_ff @(posedge clk) begin
    if (rst) begin
      for (i = 0; i <= N_SOURCES; i = i + 1) begin
        prio_r[i] <= 4'h0;
        pend_r[i] <= 1'b0;
      end
      enab_m_r <= '0; enab_s_r <= '0;
      th_m_r   <= 4'h0; th_s_r <= 4'h0;
    end else begin
      for (i = 1; i <= N_SOURCES; i = i + 1) begin
        if (src[i-1]) pend_r[i] <= 1'b1;
      end
      if (we) begin
        casez (addr)
          24'h00_0004, 24'h00_0008, 24'h00_000C, 24'h00_0010,
          24'h00_0014, 24'h00_0018, 24'h00_001C, 24'h00_0020:
                              prio_r[addr[7:2]] <= wdata[3:0];
          24'h00_2000:        enab_m_r[N_SOURCES:0] <= wdata[N_SOURCES:0];
          24'h00_2080:        enab_s_r[N_SOURCES:0] <= wdata[N_SOURCES:0];
          24'h20_0000:        th_m_r <= wdata[3:0];
          24'h20_1000:        th_s_r <= wdata[3:0];
          default: ;
        endcase
      end
      if (re) begin
        case (addr)
          24'h20_0004: pend_r[claim_m_id] <= 1'b0;
          24'h20_1004: pend_r[claim_s_id] <= 1'b0;
          default: ;
        endcase
      end
    end
  end

  logic [3:0] best_pri_m, best_pri_s;
  integer     j;
  always_comb begin
    claim_m_id = 4'h0; best_pri_m = 4'h0;
    for (j = 1; j <= N_SOURCES; j = j + 1) begin
      if (pend_r[j] && enab_m_r[j] && prio_r[j] > th_m_r && prio_r[j] > best_pri_m) begin
        best_pri_m = prio_r[j];
        claim_m_id = j[3:0];
      end
    end
    claim_s_id = 4'h0; best_pri_s = 4'h0;
    for (j = 1; j <= N_SOURCES; j = j + 1) begin
      if (pend_r[j] && enab_s_r[j] && prio_r[j] > th_s_r && prio_r[j] > best_pri_s) begin
        best_pri_s = prio_r[j];
        claim_s_id = j[3:0];
      end
    end
  end

  assign meip = (claim_m_id != 4'h0);
  assign seip = (claim_s_id != 4'h0);

  logic [31:0] pend_bits;
  always_comb begin
    pend_bits = 32'h0;
    for (j = 1; j <= N_SOURCES; j = j + 1) pend_bits[j] = pend_r[j];
  end

  always_comb begin
    casez (addr)
      24'h00_0004, 24'h00_0008, 24'h00_000C, 24'h00_0010,
      24'h00_0014, 24'h00_0018, 24'h00_001C, 24'h00_0020:
                          rdata = {60'h0, prio_r[addr[7:2]]};
      24'h00_1000:        rdata = {32'h0, pend_bits};
      24'h20_0004:        rdata = {60'h0, claim_m_id};
      24'h20_1004:        rdata = {60'h0, claim_s_id};
      default:            rdata = 64'h0;
    endcase
  end

endmodule

`default_nettype wire
