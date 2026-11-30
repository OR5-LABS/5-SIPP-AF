// ============================================================================
// tb_five_sipp_af_smp.sv — Self-checking testbench for the dual-core SMP substrate.
// Run:  vvp tb_five_sipp_af_smp +IMEM=programs/build/smp.hex
//
// PASS requires BOTH harts to execute (the barrier + the 2*N counter can only
// be reached if each hart ran its N increments) AND coherent LR/SC (so no
// updates are lost).  Retire counts for each hart are reported as extra proof
// that both cores actually made forward progress.
// ============================================================================

`timescale 1ns/1ps

module tb_five_sipp_af_smp;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic        rst;
  logic [63:0] tohost;
  logic        tohost_we;

  five_sipp_af_smp dut (
    .clk(clk), .rst(rst),
    .tohost(tohost), .tohost_we(tohost_we)
  );

  initial begin
    $dumpfile("tb_five_sipp_af_smp.vcd");
    $dumpvars(0, tb_five_sipp_af_smp);
  end

  // Load the shared image into IRAM (one 64-bit word per line).
  string imem_file;
  initial begin
    if ($value$plusargs("IMEM=%s", imem_file)) begin
      $display("[TB] Loading shared IMEM from: %s", imem_file);
      $readmemh(imem_file, dut.iram_mem);
    end else begin
      $display("[TB] No +IMEM plusarg."); $finish;
    end
  end

  initial begin
    rst = 1'b1;
    repeat (10) @(posedge clk);
    @(negedge clk);
    rst = 1'b0;
    $display("[TB] Reset released at %0t ns", $time);
  end

  // Count retired instructions per hart (wb_reg_we is a forward-progress proxy).
  int unsigned retire0, retire1;
  initial begin retire0 = 0; retire1 = 0; end
  always @(posedge clk) if (!rst) begin
    if (dut.g_hart[0].u_hart.wb_reg_we) retire0 = retire0 + 1;
    if (dut.g_hart[1].u_hart.wb_reg_we) retire1 = retire1 + 1;
  end

  // Optional per-write trace (vvp ... +WRTRACE=1) for debugging the data bus.
  int wrtrace;
  initial wrtrace = $value$plusargs("WRTRACE=%d", wrtrace);
  always @(posedge clk) if (!rst && wrtrace && dut.d_we)
    $display("[WR] t=%0t g=%0d word=%0d addr=%016x wdata=%016x be=%02x",
             $time, dut.g, dut.d_word, dut.d_addr, dut.d_wdata, dut.d_be);

  int cycle_count;
  int max_cycles;
  initial begin
    cycle_count = 0;
    if (!$value$plusargs("MAXCYC=%d", max_cycles)) max_cycles = 200_000;
    @(negedge rst);
    while (cycle_count < max_cycles) begin
      @(posedge clk);
      cycle_count = cycle_count + 1;
      if (tohost_we) begin
        $display("[TB] tohost = 0x%016x  at cycle %0d", tohost, cycle_count);
        $display("[TB] shared counter (dram_mem[0]) = %0d   DONE (dram_mem[8]) = %0d",
                 dut.dram_mem[0], dut.dram_mem[8]);
        $display("[TB] retires: hart0 = %0d   hart1 = %0d", retire0, retire1);
        if (tohost == 64'h1 && retire0 > 0 && retire1 > 0) begin
          $display("[TB] PASS - both harts ran; coherent LR/SC gave counter=%0d (=2*N)",
                   dut.dram_mem[0]);
        end else if (tohost == 64'h1) begin
          $display("[TB] FAIL - tohost==1 but a hart never retired (retire0=%0d retire1=%0d)",
                   retire0, retire1);
        end else begin
          $display("[TB] FAIL - tohost==0x%016x (expected 1); lost updates / mismatch", tohost);
        end
        $finish;
        break;
      end
    end
    if (cycle_count >= max_cycles) begin
      $display("[TB] FAIL - timeout at %0d cycles (counter=%0d DONE=%0d retire0=%0d retire1=%0d)",
               cycle_count, dut.dram_mem[0], dut.dram_mem[8], retire0, retire1);
      $finish;
    end
  end

endmodule
