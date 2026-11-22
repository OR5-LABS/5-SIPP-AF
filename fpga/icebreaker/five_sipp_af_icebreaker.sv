// ============================================================================
// five_sipp_af_icebreaker.sv — Top wrapper for the iCEBreaker (iCE40-UP5K-SG48)
// running the 5-SIPP-AF RV64IMAC SoC.
//
// UP5K BRAM is tight: 120 Kb (15 KB) plus 1 Mb SPRAM. Default 5-SIPP-AF SoC
// uses 64 KB IRAM + 64 KB DRAM = 128 KB, won't fit. We use the SoC's new
// IRAM_WORDS / DRAM_WORDS parameters (added v2) to shrink to 8 KB each.
// That gives 16 KB total in BRAM, which PnR can accommodate alongside the
// Keccak / NTT / control logic. SPRAM is not used by this build; users
// who want larger memory can rewrite five_sipp_af_bram to target SB_SPRAM256KA.
// ============================================================================

`default_nettype none

module five_sipp_af_icebreaker (
    input  logic CLK12,
    input  logic UART_RX,
    output logic UART_TX,
    output logic LED1,
    output logic LED2,
    output logic LED3,
    output logic LED4,
    output logic LED5,
    output logic LED_R,
    output logic LED_G,
    output logic LED_B
);

  // Power-on reset.
  logic [7:0] por_cnt;
  logic       por_rst;
  initial begin
    por_cnt = 8'h0;
    por_rst = 1'b1;
  end
  always_ff @(posedge CLK12) begin
    if (por_cnt != 8'hFF) por_cnt <= por_cnt + 8'h1;
    else                  por_rst <= 1'b0;
  end

  logic sys_rst;
  common_reset_sync #(
      .DEPTH      (3),
      .ACTIVE_HIGH(1'b1)
  ) u_rst_sync (
      .clk          (CLK12),
      .async_rst_in (por_rst),
      .sync_rst_out (sys_rst)
  );

  // SoC.
  logic [7:0]  soc_leds;
  logic [63:0] soc_tohost;
  logic        soc_tohost_we;
  logic        soc_halted;
  five_sipp_af_soc #(
      .CLK_HZ    (12_000_000),
      .UART_BAUD (115_200),
      .IRAM_WORDS(1024),     // 8 KB IRAM - fits in UP5K BRAM
      .DRAM_WORDS(1024)      // 8 KB DRAM
  ) u_soc (
      .clk      (CLK12),
      .rst      (sys_rst),
      .leds     (soc_leds),
      .tohost   (soc_tohost),
      .tohost_we(soc_tohost_we),
      .halted_o (soc_halted),
      .serial_tx(UART_TX),
      .serial_rx(UART_RX)
  );

  assign LED1 = soc_leds[0];
  assign LED2 = soc_leds[1];
  assign LED3 = soc_leds[2];
  assign LED4 = soc_leds[3];
  assign LED5 = soc_leds[4];
  assign LED_R = soc_halted;
  assign LED_G = (soc_tohost == 64'h1);
  assign LED_B = soc_tohost_we;

  // verilator lint_off UNUSED
  logic unused_sink;
  always_ff @(posedge CLK12) begin
    if (sys_rst) unused_sink <= 1'b0;
    else         unused_sink <= soc_leds[7] ^ soc_leds[6] ^ soc_leds[5]
                                ^ ^soc_tohost[63:8];
  end
  // verilator lint_on UNUSED

endmodule

`default_nettype wire
