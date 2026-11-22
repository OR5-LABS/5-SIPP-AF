// ============================================================================
// five_sipp_af_bpred.sv — Branch predictor: 32-entry BTB + bimodal 2-bit counters.
//
// Lookup port (combinational): given a PC, returns predicted-taken and target.
// Update port (clocked): EX stage feeds the actual outcome + target back so
// the predictor learns over time.
//
// Indexing: BTB index = pc[6:2]  (32 entries × 4 bytes / instr)
// Tag     : pc[31:7]              (25-bit tag — enough for 4 GB of code)
// Counter table: 32 × 2-bit saturating counter, indexed the same way.
//
// Predictor logic:
//   On lookup: hit = (valid && tag_match);
//              predicted_taken = hit && counter[idx][1];
//              predicted_target = btb_target[idx]  (only meaningful if taken)
//
// 5-SIPP-AF's actual core can choose to use predicted_taken/predicted_target
// to steer the IF PC; on misprediction the EX stage will redirect as before.
// ============================================================================

`default_nettype none

module five_sipp_af_bpred #(
  parameter int BTB_ENTRIES = 32,
  parameter int IDX_W       = 5           // $clog2(BTB_ENTRIES)
)(
  input  logic        clk, rst,

  // Lookup (combinational read)
  input  logic [63:0] lookup_pc,
  output logic        predicted_taken,
  output logic [63:0] predicted_target,

  // Update (from EX stage on every resolved branch / jump)
  input  logic        upd_valid,
  input  logic [63:0] upd_pc,
  input  logic        upd_taken,
  input  logic [63:0] upd_target
);

  // Storage
  logic        btb_valid  [0:BTB_ENTRIES-1];
  logic [56:0] btb_tag    [0:BTB_ENTRIES-1];   // pc[63:7]
  logic [63:0] btb_target [0:BTB_ENTRIES-1];
  logic [1:0]  counter    [0:BTB_ENTRIES-1];

  // Lookup
  logic [IDX_W-1:0] l_idx;
  logic [56:0]      l_tag;
  assign l_idx = lookup_pc[IDX_W+1:2];
  assign l_tag = lookup_pc[63:7];

  always_comb begin
    if (btb_valid[l_idx] && btb_tag[l_idx] == l_tag) begin
      predicted_taken  = counter[l_idx][1];
      predicted_target = btb_target[l_idx];
    end else begin
      predicted_taken  = 1'b0;
      predicted_target = 64'h0;
    end
  end

  // Update
  logic [IDX_W-1:0] u_idx;
  logic [56:0]      u_tag;
  assign u_idx = upd_pc[IDX_W+1:2];
  assign u_tag = upd_pc[63:7];

  integer i;
  always_ff @(posedge clk) begin
    if (rst) begin
      for (i = 0; i < BTB_ENTRIES; i = i + 1) begin
        btb_valid [i] <= 1'b0;
        btb_tag   [i] <= 57'h0;
        btb_target[i] <= 64'h0;
        counter   [i] <= 2'b01;       // weakly-not-taken on reset
      end
    end else if (upd_valid) begin
      // Allocate / refresh entry
      btb_valid [u_idx] <= 1'b1;
      btb_tag   [u_idx] <= u_tag;
      if (upd_taken) btb_target[u_idx] <= upd_target;
      // 2-bit saturating counter
      if (upd_taken) begin
        case (counter[u_idx])
          2'b00: counter[u_idx] <= 2'b01;
          2'b01: counter[u_idx] <= 2'b10;
          2'b10: counter[u_idx] <= 2'b11;
          2'b11: counter[u_idx] <= 2'b11;
        endcase
      end else begin
        case (counter[u_idx])
          2'b00: counter[u_idx] <= 2'b00;
          2'b01: counter[u_idx] <= 2'b00;
          2'b10: counter[u_idx] <= 2'b01;
          2'b11: counter[u_idx] <= 2'b10;
        endcase
      end
    end
  end

endmodule

`default_nettype wire
