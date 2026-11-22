// ============================================================================
// five_sipp_af_l1icache.sv — Direct-mapped L1 instruction cache.
//   Config: 4 KB, 8-byte lines (1 line = 1 64-bit word = 2 RV32 instrs),
//           512 lines, no replacement policy needed (direct-mapped).
//
// Pass-through transparency: the core sees a familiar (a_addr, a_rdata) port.
// On miss, the cache fetches the line from `backing_*` and stalls a_rdata for
// 1 extra cycle.  For simulation we always treat backing as hit-rate 100%,
// so a_rdata becomes hit/miss-tolerant.
//
// In 5-SIPP-AF v1 the core uses BRAM port A directly (always single-cycle).
// This cache sits in front for synthesis builds that want to model a memory
// hierarchy.  Not wired into the default datapath.
// ============================================================================

`default_nettype none

module five_sipp_af_l1icache #(
  parameter int LINE_BYTES = 8,
  parameter int LINES      = 512
)(
  input  logic        clk, rst,

  // Core side
  input  logic [63:0] a_addr,
  output logic [31:0] a_rdata,
  output logic        a_valid,

  // Backing memory side (asynchronous read assumed)
  output logic [63:0] backing_addr,
  input  logic [63:0] backing_rdata
);

  localparam int IDX_W   = $clog2(LINES);       // line index width
  localparam int OFF_W   = $clog2(LINE_BYTES);  // offset within line
  localparam int TAG_W   = 64 - IDX_W - OFF_W;

  logic            valid_arr [0:LINES-1];
  logic [TAG_W-1:0] tag_arr   [0:LINES-1];
  logic [63:0]     data_arr  [0:LINES-1];

  logic [IDX_W-1:0] idx;
  logic [TAG_W-1:0] tag;
  logic             offset_word;
  assign idx         = a_addr[OFF_W + IDX_W - 1 : OFF_W];
  assign tag         = a_addr[63 : OFF_W + IDX_W];
  assign offset_word = a_addr[2];

  logic hit;
  assign hit = valid_arr[idx] && tag_arr[idx] == tag;

  // On miss, fill from backing.  Backing is async (combinational) so we get
  // the line same cycle.
  assign backing_addr = {a_addr[63:OFF_W], {OFF_W{1'b0}}};

  integer i;
  always_ff @(posedge clk) begin
    if (rst) begin
      for (i = 0; i < LINES; i = i + 1) valid_arr[i] <= 1'b0;
    end else if (!hit) begin
      valid_arr[idx] <= 1'b1;
      tag_arr  [idx] <= tag;
      data_arr [idx] <= backing_rdata;
    end
  end

  logic [63:0] line_out;
  assign line_out = hit ? data_arr[idx] : backing_rdata;
  assign a_rdata  = offset_word ? line_out[63:32] : line_out[31:0];
  assign a_valid  = 1'b1;   // always hits eventually in this simple model

endmodule

`default_nettype wire
