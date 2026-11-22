// ============================================================================
// five_sipp_af_ecp5_evn.sv — Top wrapper for the Lattice ECP5-5G Evaluation Board
// running the 5-SIPP-AF RV64IMAC SoC.
// ============================================================================

`default_nettype none

module five_sipp_af_ecp5_evn (
    input  logic       CLK12,
    input  logic       BTN_RESET,    // active low
    output logic [7:0] LED,
    input  logic       UART_RX,
    output logic       UART_TX
);

  // PLL.
  logic sys_clk;
  logic pll_locked;
  common_pll_stub #(
      .MUL        (4),
      .DIV        (1),
      .LOCK_CYCLES(32)
  ) u_pll (
      .clk_in (CLK12),
      .rst_n  (BTN_RESET),
      .clk_out(sys_clk),
      .locked (pll_locked)
  );

  // Reset.
  logic async_rst;
  logic sys_rst;
  assign async_rst = ~BTN_RESET | ~pll_locked;
  common_reset_sync #(
      .DEPTH      (3),
      .ACTIVE_HIGH(1'b1)
  ) u_rst_sync (
      .clk          (sys_clk),
      .async_rst_in (async_rst),
      .sync_rst_out (sys_rst)
  );

  // SoC.
  logic [7:0]  soc_leds;
  logic [63:0] soc_tohost;
  logic        soc_tohost_we;
  logic        soc_halted;
  five_sipp_af_soc #(
      .CLK_HZ   (48_000_000),
      .UART_BAUD(115_200)
  ) u_soc (
      .clk      (sys_clk),
      .rst      (sys_rst),
      .leds     (soc_leds),
      .tohost   (soc_tohost),
      .tohost_we(soc_tohost_we),
      .halted_o (soc_halted),
      .serial_tx(UART_TX),
      .serial_rx(UART_RX)
  );

  assign LED = soc_leds;

  // verilator lint_off UNUSED
  logic unused_sink;
  always_ff @(posedge sys_clk) begin
    if (sys_rst) unused_sink <= 1'b0;
    else         unused_sink <= soc_halted ^ soc_tohost_we ^ ^soc_tohost;
  end
  // verilator lint_on UNUSED

endmodule

`default_nettype wire
