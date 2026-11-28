// ============================================================================
// common_pll_stub.sv
//
// Behavioural clock-generator stand-in for a vendor PLL/MMCM.
//
// Produces clk_out = clk_in * MUL / DIV and asserts `locked` LOCK_CYCLES output
// cycles after rst_n is released.
//
//   * Simulation : the output period is derived from the measured clk_in period.
//   * Synthesis  : clk_out is a pass-through of clk_in (MUL/DIV are ignored).
//                  Replace this module with the target's PLL primitive
//                  (Xilinx MMCME2, Lattice EHXPLLL / SB_PLL40_CORE) for a real
//                  build.
//
// Parameters:
//   MUL         - frequency multiplier  (>= 1)
//   DIV         - frequency divider     (>= 1)
//   LOCK_CYCLES - clk_out cycles from reset release to `locked`
// ============================================================================

`default_nettype none

module common_pll_stub #(
    parameter int MUL         = 1,
    parameter int DIV         = 1,
    parameter int LOCK_CYCLES = 16
) (
    input  wire logic clk_in,
    input  wire logic rst_n,
    output wire logic clk_out,
    output wire logic locked
);

`ifdef SYNTHESIS
  assign clk_out = clk_in;
`else
  // Measure the clk_in period, then synthesise a scaled clock.
  realtime t_prev = 0.0;
  realtime period = 0.0;
  logic    clk_gen = 1'b0;
  logic    run     = 1'b0;

  always @(posedge clk_in) begin
    if (t_prev != 0.0) begin
      period = $realtime - t_prev;
      run    = 1'b1;
    end
    t_prev = $realtime;
  end

  initial begin
    wait (run);
    forever begin
      #(period * DIV / MUL / 2.0) clk_gen = ~clk_gen;
    end
  end

  assign clk_out = run ? clk_gen : 1'b0;
`endif

  logic [$clog2(LOCK_CYCLES+1)-1:0] lock_cnt;
  always_ff @(posedge clk_out or negedge rst_n) begin
    if (!rst_n) lock_cnt <= '0;
    else if (lock_cnt != LOCK_CYCLES[$bits(lock_cnt)-1:0]) lock_cnt <= lock_cnt + 1'b1;
  end

  assign locked = (lock_cnt == LOCK_CYCLES[$bits(lock_cnt)-1:0]);

endmodule

`default_nettype wire
