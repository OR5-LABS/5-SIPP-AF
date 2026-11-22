// ============================================================================
// five_sipp_af_l1dcache.sv — Direct-mapped write-through L1 data cache (4 KB).
//   Single-cycle hit, single-cycle miss fill (backing memory is async).
//   Write-through: every store updates the cache line AND the backing.
//   Provided for synthesis builds; not wired into the default sim datapath.
// ============================================================================

`default_nettype none

module five_sipp_af_l1dcache #(
  parameter int LINE_BYTES = 8,
  parameter int LINES      = 512
)(
  input  logic        clk, rst,

  // Core side
  input  logic [63:0] b_addr,
  input  logic [63:0] b_wdata,
  input  logic [7:0]  b_be,
  input  logic        b_we,
  input  logic        b_re,
  output logic [63:0] b_rdata,
  output logic        b_valid,

  // Backing memory
  output logic [63:0] backing_addr,
  output logic [63:0] backing_wdata,
  output logic [7:0]  backing_be,
  output logic        backing_we,
  output logic        backing_re,
  input  logic [63:0] backing_rdata,
  input  logic        backing_valid
);

  localparam int IDX_W = $clog2(LINES);
  localparam int OFF_W = $clog2(LINE_BYTES);
  localparam int TAG_W = 64 - IDX_W - OFF_W;

  logic             valid_arr [0:LINES-1];
  logic [TAG_W-1:0] tag_arr   [0:LINES-1];
  logic [63:0]      data_arr  [0:LINES-1];

  logic [IDX_W-1:0] idx;
  logic [TAG_W-1:0] tag;
  assign idx = b_addr[OFF_W + IDX_W - 1 : OFF_W];
  assign tag = b_addr[63 : OFF_W + IDX_W];

  logic hit;
  assign hit = valid_arr[idx] && tag_arr[idx] == tag;

  // Pass writes straight through; update cache too on write
  assign backing_addr  = b_addr;
  assign backing_wdata = b_wdata;
  assign backing_be    = b_be;
  assign backing_we    = b_we;
  assign backing_re    = b_re && !hit;

  integer i;
  always_ff @(posedge clk) begin
    if (rst) begin
      for (i = 0; i < LINES; i = i + 1) valid_arr[i] <= 1'b0;
    end else begin
      // Refill on miss read
      if (b_re && !hit && backing_valid) begin
        valid_arr[idx] <= 1'b1;
        tag_arr  [idx] <= tag;
        data_arr [idx] <= backing_rdata;
      end
      // Write-through: keep cache consistent on hits, invalidate (or update)
      // on miss writes.
      if (b_we) begin
        if (hit) begin
          if (b_be[0]) data_arr[idx][ 7: 0] <= b_wdata[ 7: 0];
          if (b_be[1]) data_arr[idx][15: 8] <= b_wdata[15: 8];
          if (b_be[2]) data_arr[idx][23:16] <= b_wdata[23:16];
          if (b_be[3]) data_arr[idx][31:24] <= b_wdata[31:24];
          if (b_be[4]) data_arr[idx][39:32] <= b_wdata[39:32];
          if (b_be[5]) data_arr[idx][47:40] <= b_wdata[47:40];
          if (b_be[6]) data_arr[idx][55:48] <= b_wdata[55:48];
          if (b_be[7]) data_arr[idx][63:56] <= b_wdata[63:56];
        end
      end
    end
  end

  assign b_rdata = hit ? data_arr[idx] : backing_rdata;
  assign b_valid = hit ? 1'b1 : backing_valid;

endmodule

`default_nettype wire
