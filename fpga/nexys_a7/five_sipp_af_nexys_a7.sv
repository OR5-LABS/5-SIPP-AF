// ============================================================================
// five_sipp_af_nexys_a7.sv — Top wrapper for Digilent Nexys A7-100T running the
// 5-SIPP-AF RV64IMAC SoC.
//
// Pin map identical to five_sipp_es_nexys_a7.xdc (CLK100=E3, BTNC=N17, SW[15:0],
// LED[15:0], UART_TXD_IN=C4, UART_RXD_OUT=D4).
//
// 5-SIPP-AF is RV64, so the tohost word is 64 bits. LED[15:8] reflect the
// low byte of tohost like the Five-SIPP-ES wrapper does. Two IRAM/DRAM 64 KB
// blocks compile to about 1.0 Mb of BRAM, leaving the rest of the 4860 Kb
// of XC7A100T BRAM for the L1I/L1D caches and the NTT accelerator's
// internal storage.
// ============================================================================

`default_nettype none

module five_sipp_af_nexys_a7 (
    input  logic        CLK100,
    input  logic        BTNC,
    input  logic [15:0] SW,
    output logic [15:0] LED,
    input  logic        UART_TXD_IN,
    output logic        UART_RXD_OUT
);

  // Clock generation.
  logic sys_clk;
  logic pll_locked;
  common_pll_stub #(
      .MUL        (1),
      .DIV        (2),
      .LOCK_CYCLES(16)
  ) u_pll (
      .clk_in (CLK100),
      .rst_n  (~BTNC),
      .clk_out(sys_clk),
      .locked (pll_locked)
  );

  // Reset.
  logic async_rst;
  logic sys_rst;
  assign async_rst = BTNC | ~pll_locked;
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
      .CLK_HZ   (50_000_000),
      .UART_BAUD(115_200)
  ) u_soc (
      .clk      (sys_clk),
      .rst      (sys_rst),
      .leds     (soc_leds),
      .tohost   (soc_tohost),
      .tohost_we(soc_tohost_we),
      .halted_o (soc_halted),
      .serial_tx(UART_RXD_OUT),
      .serial_rx(UART_TXD_IN)
  );

  // LEDs.
  assign LED[7:0]  = soc_leds;
  assign LED[15:8] = soc_tohost[7:0];

  // verilator lint_off UNUSED
  logic unused_sink;
  always_ff @(posedge sys_clk) begin
    if (sys_rst) unused_sink <= 1'b0;
    else         unused_sink <= ^SW ^ soc_halted ^ soc_tohost_we ^ ^soc_tohost[63:8];
  end
  // verilator lint_on UNUSED

endmodule

`default_nettype wire
