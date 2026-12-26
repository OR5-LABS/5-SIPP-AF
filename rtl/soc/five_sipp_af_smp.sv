// ============================================================================
// five_sipp_af_smp.sv — Dual-core (2-hart) SMP substrate for 5-SIPP-AF (RV64).
//
// Matches the class of C-DAC VEGA *Dhruv64* (a dual-core RV64 part): two full
// five_sipp_af_core harts sharing one coherent memory, with genuine inter-hart
// synchronisation (coherent LR/SC + atomic RMW), not just two cores bolted to
// private memories.
//
//   * TWO five_sipp_af_core harts (HART_ID 0 and 1) — each a complete RV64IMAC core.
//   * A shared, read-only IRAM both harts fetch the SAME image from (each
//     discovers its role by reading mhartid).
//   * A shared DATA memory (DRAM @ 0x8000_0000) behind a sticky round-robin
//     arbiter: exactly one hart owns the data bus at a time, and the grant is
//     HELD across a hart's multi-cycle atomic RMW (amo_busy) so an AMO's
//     read→write pair can never be interposed by the other hart — atomicity.
//   * COHERENT LR/SC via cross-snoop: when the owning hart commits a data
//     store (a plain SD or a successful SC) the OTHER hart's snoop port is
//     pulsed with that address, breaking its reservation if it matches.  That
//     is what makes a racing SC fail and retry, so a shared-counter LR/SC
//     increment lands 2*N and not fewer.  Compile with -D FIVE_SIPP_AF_SMP_NOSNOOP
//     to disable the snoop (the load-bearing negative control): the LR/SC test
//     then loses updates and fails, proving the mechanism is real.
//   * A tohost sink @ 0x2000_0000 for the sim PASS/FAIL handshake.
//
// The ungranted hart is stalled naturally: it holds its data request asserted
// and simply sees dmem_valid low until the arbiter grants it.
// ============================================================================

`default_nettype none

module five_sipp_af_smp #(
  parameter int IRAM_WORDS = 8192,        // 64 KB shared instruction memory
  parameter int DRAM_WORDS = 8192         // 64 KB shared data memory
)(
  input  logic        clk, rst,
  output logic [63:0] tohost,
  output logic        tohost_we
);
  import five_sipp_af_pkg::*;

  // -------------------------------------------------------------------------
  // Per-hart core buses
  // -------------------------------------------------------------------------
  logic [63:0] imem_addr [2];
  logic [31:0] imem_rdata[2];
  logic [63:0] dmem_addr [2], dmem_wdata[2], dmem_rdata[2];
  logic [7:0]  dmem_be   [2];
  logic        dmem_we   [2], dmem_re[2], dmem_valid[2];
  logic        amo_busy  [2];
  logic        snoop_we  [2];
  logic [63:0] snoop_addr[2];
  logic        halted    [2];

  genvar gi;
  generate
    for (gi = 0; gi < 2; gi = gi + 1) begin : g_hart
      five_sipp_af_core #(.RESET_ADDR(64'h0), .HART_ID(gi)) u_hart (
        .clk(clk), .rst(rst),
        .imem_addr(imem_addr[gi]), .imem_rdata(imem_rdata[gi]),
        .dmem_addr(dmem_addr[gi]), .dmem_wdata(dmem_wdata[gi]),
        .dmem_be(dmem_be[gi]), .dmem_we(dmem_we[gi]), .dmem_re(dmem_re[gi]),
        .dmem_fast_ok(1'b0), .dmem_fast_rdata(64'h0),
        .dmem_rdata(dmem_rdata[gi]), .dmem_valid(dmem_valid[gi]),
        .mtip(1'b0), .msip(1'b0), .meip(1'b0), .seip(1'b0),
        .time_i(64'h0),
        .snoop_we(snoop_we[gi]), .snoop_addr(snoop_addr[gi]),
        .amo_busy(amo_busy[gi]),
        .halted(halted[gi])
      );
    end
  endgenerate

  // -------------------------------------------------------------------------
  // Shared instruction memory (read-only for both harts, combinational fetch).
  // Loaded by the testbench via $readmemh into iram_mem.
  // -------------------------------------------------------------------------
  (* ram_style = "block" *)
  logic [63:0] iram_mem [0:IRAM_WORDS-1];
  for (gi = 0; gi < 2; gi = gi + 1) begin : g_ifetch
    // 32 bits starting at any halfword (RVC); may straddle two 64-bit words.
    wire [$clog2(IRAM_WORDS)-1:0] iw  = imem_addr[gi][$clog2(IRAM_WORDS)+2:3];
    wire [$clog2(IRAM_WORDS)-1:0] iw1 = iw + 1'b1;
    wire [127:0] ipair = {iram_mem[iw1], iram_mem[iw]};
    assign imem_rdata[gi] = ipair[{imem_addr[gi][2:1], 4'b0000} +: 32];
  end

  // -------------------------------------------------------------------------
  // Per-hart address decode (data side)
  // -------------------------------------------------------------------------
  logic dram_sel[2], tohost_sel[2];
  for (gi = 0; gi < 2; gi = gi + 1) begin : g_dec
    assign dram_sel[gi]   = (dmem_addr[gi][63:32] == 32'h0)
                          && (dmem_addr[gi][31:24] == 8'h80);
    assign tohost_sel[gi] = (dmem_addr[gi][63:32] == 32'h0)
                          && (dmem_addr[gi][31:24] == 8'h20);
  end

  logic want [2];
  assign want[0] = (dmem_re[0] | dmem_we[0]) & dram_sel[0];
  assign want[1] = (dmem_re[1] | dmem_we[1]) & dram_sel[1];

  // -------------------------------------------------------------------------
  // Sticky round-robin arbiter for the shared data bus (2 harts).
  //   The owner keeps the bus while it still wants it OR is mid atomic RMW;
  //   otherwise a fresh grant goes to the round-robin priority hart.
  // -------------------------------------------------------------------------
  logic own_v, own, rr;
  logic hold, g_v, g;
  assign hold = own_v & (want[own] | amo_busy[own]);
  always_comb begin
    if (hold) begin
      g_v = 1'b1; g = own;
    end else if (want[rr]) begin
      g_v = 1'b1; g = rr;
    end else if (want[~rr]) begin
      g_v = 1'b1; g = ~rr;
    end else begin
      g_v = 1'b0; g = rr;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      own_v <= 1'b0; own <= 1'b0; rr <= 1'b0;
    end else begin
      own_v <= g_v;
      own   <= g;
      if (!hold && g_v) rr <= ~g;   // rotate priority after a fresh grant
    end
  end

  // -------------------------------------------------------------------------
  // Shared data memory (registered, 1-cycle read latency — matches five_sipp_af_bram)
  // -------------------------------------------------------------------------
  logic        d_re, d_we;
  logic [63:0] d_addr, d_wdata;
  logic [7:0]  d_be;
  assign d_re    = g_v & dmem_re[g] & dram_sel[g];
  assign d_we    = g_v & dmem_we[g] & dram_sel[g];
  assign d_addr  = dmem_addr[g];
  assign d_wdata = dmem_wdata[g];
  assign d_be    = dmem_be[g];

  (* ram_style = "block" *)
  logic [63:0] dram_mem [0:DRAM_WORDS-1];
  // Shared data memory powers up cleared (as a real zeroed scratchpad / BSS
  // would); correctness must not depend on x-propagation of uninitialised RAM.
  integer di;
  initial for (di = 0; di < DRAM_WORDS; di = di + 1) dram_mem[di] = 64'h0;
  wire [$clog2(DRAM_WORDS)-1:0] d_word = d_addr[$clog2(DRAM_WORDS)+2:3];

  logic [63:0] d_rdata;
  logic        d_valid;
  logic        resp_hart;              // hart that receives the DRAM response
  always_ff @(posedge clk) begin
    if (d_we) begin
      if (d_be[0]) dram_mem[d_word][ 7: 0] <= d_wdata[ 7: 0];
      if (d_be[1]) dram_mem[d_word][15: 8] <= d_wdata[15: 8];
      if (d_be[2]) dram_mem[d_word][23:16] <= d_wdata[23:16];
      if (d_be[3]) dram_mem[d_word][31:24] <= d_wdata[31:24];
      if (d_be[4]) dram_mem[d_word][39:32] <= d_wdata[39:32];
      if (d_be[5]) dram_mem[d_word][47:40] <= d_wdata[47:40];
      if (d_be[6]) dram_mem[d_word][55:48] <= d_wdata[55:48];
      if (d_be[7]) dram_mem[d_word][63:56] <= d_wdata[63:56];
    end
    if (d_re) d_rdata <= dram_mem[d_word];
    d_valid   <= (d_re | d_we);
    resp_hart <= g;                    // whoever was granted this cycle
  end

  // -------------------------------------------------------------------------
  // Per-hart response: DRAM path (arbitrated) + non-DRAM path (tohost/other,
  // 1-cycle registered valid so the core's mem stall releases cleanly).
  // -------------------------------------------------------------------------
  logic other_v[2];
  for (gi = 0; gi < 2; gi = gi + 1) begin : g_resp
    always_ff @(posedge clk)
      other_v[gi] <= (dmem_re[gi] | dmem_we[gi]) & ~dram_sel[gi];
    assign dmem_valid[gi] = (d_valid & (resp_hart == gi[0])) | other_v[gi];
    assign dmem_rdata[gi] = (resp_hart == gi[0]) ? d_rdata : 64'h0;
  end

  // -------------------------------------------------------------------------
  // Cross-snoop: the owning hart's committed data store breaks the OTHER
  // hart's reservation.  This is the coherence mechanism; -D FIVE_SIPP_AF_SMP_NOSNOOP
  // ties it off (negative control).
  // -------------------------------------------------------------------------
  logic wr0, wr1;
  assign wr0 = g_v & (g == 1'b0) & dmem_we[0] & dram_sel[0];
  assign wr1 = g_v & (g == 1'b1) & dmem_we[1] & dram_sel[1];
`ifdef FIVE_SIPP_AF_SMP_NOSNOOP
  assign snoop_we[0]   = 1'b0;              assign snoop_addr[0] = 64'h0;
  assign snoop_we[1]   = 1'b0;              assign snoop_addr[1] = 64'h0;
`else
  assign snoop_we[0]   = wr1;               assign snoop_addr[0] = dmem_addr[1];
  assign snoop_we[1]   = wr0;               assign snoop_addr[1] = dmem_addr[0];
`endif

  // -------------------------------------------------------------------------
  // tohost sink (either hart may write; in the SMP test only hart 0 does)
  // -------------------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (rst) begin
      tohost <= 64'h0; tohost_we <= 1'b0;
    end else begin
      tohost_we <= 1'b0;
      if (dmem_we[0] & tohost_sel[0]) begin
        tohost <= dmem_wdata[0]; tohost_we <= 1'b1;
      end else if (dmem_we[1] & tohost_sel[1]) begin
        tohost <= dmem_wdata[1]; tohost_we <= 1'b1;
      end
    end
  end

endmodule

`default_nettype wire
