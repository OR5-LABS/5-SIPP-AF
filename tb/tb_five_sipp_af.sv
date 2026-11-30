// ============================================================================
// tb_five_sipp_af.sv — Self-checking testbench for five_sipp_af_soc (RV64).
// Run:  vvp tb_five_sipp_af +IMEM=programs/build/smoke.hex
// ============================================================================

`timescale 1ns/1ps

module tb_five_sipp_af;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic        rst;
  logic [7:0]  leds;
  logic [63:0] tohost;
  logic        tohost_we;
  logic        halted;

  // Serial pins -- drive rx to idle (high), capture tx.
  logic serial_tx;
  logic serial_rx;
  assign serial_rx = 1'b1;

  // Hook the assertion checker on the core's internal signals.
  five_sipp_af_assertions u_assert (
    .clk        (clk),
    .rst        (rst),
    .pc_if      (dut.u_core.pc_if),
    .ifid_pc    (dut.u_core.ifid_pc),
    .ifid_valid (dut.u_core.ifid_valid),
    .idex_pc    (dut.u_core.idex_pc),
    .idex_valid (dut.u_core.idex_valid),
    .ex_redirect(dut.u_core.ex_redirect),
    .ex_target  (dut.u_core.ex_target),
    .trap_en_csr(dut.u_core.trap_en_csr),
    .csr_tvec   (dut.u_core.csr_tvec),
    .csr_epc    (dut.u_core.csr_epc),
    .wb_reg_we  (dut.u_core.wb_reg_we),
    .wb_rd      (dut.u_core.wb_rd),
    .wb_wdata   (dut.u_core.wb_wdata),
    .dmem_we    (dut.u_core.dmem_we),
    .dmem_re    (dut.u_core.dmem_re),
    .dmem_be    (dut.u_core.dmem_be),
    .priv_bits  (dut.u_core.csr_priv),
    .halted     (halted)
  );

  five_sipp_af_soc #(.CLK_HZ(115_200), .UART_BAUD(115_200)) dut (
    .clk(clk), .rst(rst),
    .leds(leds),
    .tohost(tohost), .tohost_we(tohost_we),
    .halted_o(halted),
    .serial_tx(serial_tx),
    .serial_rx(serial_rx)
  );

  initial begin
    if ($test$plusargs("VCD")) begin
      $dumpfile("tb_five_sipp_af.vcd");
      $dumpvars(0, tb_five_sipp_af);
    end
  end

  // IMEM load — 64-bit memory, hex file is one 64-bit word per line.
  string imem_file;
  initial begin
    if ($value$plusargs("IMEM=%s", imem_file)) begin
      $display("[TB] Loading IMEM from: %s", imem_file);
      $readmemh(imem_file, dut.u_iram.mem);
    end else begin
      $display("[TB] No +IMEM plusarg.");
    end
  end

  initial begin
    rst = 1'b1;
    repeat (10) @(posedge clk);
    @(negedge clk);
    rst = 1'b0;
    $display("[TB] Reset released at %0t ns", $time);
  end

  int trace_on;
  initial trace_on = $value$plusargs("TRACE=%d", trace_on);

  int cycle_count;
  int max_cycles;
  initial begin
    cycle_count = 0;
    if (!$value$plusargs("MAXCYC=%d", max_cycles)) max_cycles = 60_000;
    @(negedge rst);
    while (cycle_count < max_cycles) begin
      @(posedge clk);
      cycle_count = cycle_count + 1;
      if (trace_on && cycle_count < 250) begin
        $display("[T%0d] PC_IF=%016x IFID_PC=%016x IFID_INSTR=%08x IDEX_PC=%016x IDEX_INSTR=%08x priv=%b wb_we=%b wb_rd=%0d wb_wdata=%016x trap_en=%b cause=%016x",
          cycle_count,
          dut.u_core.pc_if,
          dut.u_core.ifid_pc, dut.u_core.ifid_instr,
          dut.u_core.idex_pc, dut.u_core.idex_instr,
          dut.u_core.csr_priv,
          dut.u_core.wb_reg_we, dut.u_core.wb_rd, dut.u_core.wb_wdata,
          dut.u_core.trap_en_csr, dut.u_core.trap_cause_csr);
      end
      if (tohost_we) begin
        $display("[TB] tohost write: 0x%016x  at cycle %0d", tohost, cycle_count);
        if (tohost == 64'h1) begin
          $display("[TB] PASS — tohost == 1");
        end else begin
          $display("[TB] FAIL — tohost == 0x%016x (expected 1)", tohost);
        end
        $finish;
        break;
      end
      if (halted) begin
        $display("[TB] HALTED at cycle %0d", cycle_count);
        $display("[TB] FAIL — halt without successful tohost");
        $finish;
        break;
      end
    end
    if (cycle_count >= max_cycles) begin
      $display("[TB] FAIL — timeout at %0d cycles", cycle_count);
      $finish;
    end
  end

endmodule
