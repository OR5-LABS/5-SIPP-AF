// ============================================================================
// tb_sbi.sv — Testbench for the OR5 SBI runtime + S-mode mini-OS demo.
//
// Drives five_sipp_af_soc with programs/build/sbi_os.hex (or sbi_os_neg.hex).
// Captures every byte the firmware writes to the UART TX register and asserts
// the expected transcript (banner + tick line) appeared IN ORDER.  A mismatch,
// a missing byte, or timeout is a FAIL.
//
//   vvp tb_sbi +IMEM=programs/build/sbi_os.hex          (happy path -> PASS)
//   vvp tb_sbi +IMEM=programs/build/sbi_os_neg.hex      (neg control -> FAIL)
//
// The UART capture point is the UART's own tx_load strobe (the cycle it latches
// a new TX byte: we && offset-0 && !tx_busy) — so each transmitted byte is
// counted exactly once, independent of baud/serial timing and immune to a
// dmem_we that lingers across a pipeline replay.
// ============================================================================

`timescale 1ns/1ps

module tb_sbi;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic        rst;
  logic [7:0]  leds;
  logic [63:0] tohost;
  logic        tohost_we;
  logic        halted;
  logic        serial_tx;
  logic        serial_rx;
  assign serial_rx = 1'b1;

  five_sipp_af_soc #(.CLK_HZ(115_200), .UART_BAUD(115_200)) dut (
    .clk(clk), .rst(rst),
    .leds(leds),
    .tohost(tohost), .tohost_we(tohost_we),
    .halted_o(halted),
    .serial_tx(serial_tx),
    .serial_rx(serial_rx)
  );

  initial begin
    $dumpfile("tb_sbi.vcd");
    $dumpvars(0, tb_sbi);
  end

  // ---- IMEM load ----
  string imem_file;
  initial begin
    if ($value$plusargs("IMEM=%s", imem_file)) begin
      $display("[TB] Loading IMEM from: %s", imem_file);
      $readmemh(imem_file, dut.u_iram.mem);
    end else begin
      $display("[TB] ERROR: no +IMEM plusarg."); $finish;
    end
  end

  initial begin
    rst = 1'b1;
    repeat (10) @(posedge clk);
    @(negedge clk);
    rst = 1'b0;
    $display("[TB] Reset released at %0t ns", $time);
  end

  // ---- Expected transcript ----
  // Full expected UART byte stream for the happy path:
  //   "OR5 S-mode OS up\n" then "tick\n"
  localparam int EXP_LEN = 22;    // 17 + 5
  byte exp_bytes [0:EXP_LEN-1];
  initial begin
    // "OR5 S-mode OS up\n"
    exp_bytes[ 0]="O"; exp_bytes[ 1]="R"; exp_bytes[ 2]="5"; exp_bytes[ 3]=" ";
    exp_bytes[ 4]="S"; exp_bytes[ 5]="-"; exp_bytes[ 6]="m"; exp_bytes[ 7]="o";
    exp_bytes[ 8]="d"; exp_bytes[ 9]="e"; exp_bytes[10]=" "; exp_bytes[11]="O";
    exp_bytes[12]="S"; exp_bytes[13]=" "; exp_bytes[14]="u"; exp_bytes[15]="p";
    exp_bytes[16]=8'h0A;
    // "tick\n"
    exp_bytes[17]="t"; exp_bytes[18]="i"; exp_bytes[19]="c"; exp_bytes[20]="k";
    exp_bytes[21]=8'h0A;
  end

  // ---- UART monitor: capture bytes written to the TX register ----
  byte cap_bytes [0:255];
  int  cap_n;
  int  mismatch;
  initial begin cap_n = 0; mismatch = 0; end

  // TX-register write.  We capture on the UART's OWN tx_load strobe
  // (we && offset-0 && !tx_busy) so a byte is counted exactly once, matching
  // what the serial line actually transmits — not the raw dmem_we, which can
  // stay asserted for >1 cycle across a pipeline replay/stall.
  wire uart_tx_write = dut.u_uart.tx_load;

  byte b;
  always @(posedge clk) begin
    if (!rst && uart_tx_write) begin
      b = dut.u_uart.wdata;
      if (cap_n < 256) begin
        cap_bytes[cap_n] = b;
        // Print a human-readable transcript line as bytes stream in.
        if (b == 8'h0A) $display("[UART] <LF>");
        else            $write("[UART] '%c' (0x%02x)\n", b, b);
        // Live compare against expectation.
        if (cap_n < EXP_LEN && b !== exp_bytes[cap_n]) begin
          $display("[TB] byte %0d mismatch: got 0x%02x expected 0x%02x",
                   cap_n, b, exp_bytes[cap_n]);
          mismatch = 1;
        end
        cap_n = cap_n + 1;
      end
    end
  end

  // ---- Completion / verdict ----
  integer vi;
  task verdict();
    $display("[TB] Captured %0d UART bytes.", cap_n);
    $write("[TB] Transcript: \"");
    for (vi = 0; vi < cap_n; vi = vi + 1) begin
      if (cap_bytes[vi] == 8'h0A) $write("\\n");
      else                        $write("%c", cap_bytes[vi]);
    end
    $display("\"");
    if (cap_n != EXP_LEN) begin
      $display("[TB] FAIL — expected %0d bytes, got %0d", EXP_LEN, cap_n);
    end else if (mismatch) begin
      $display("[TB] FAIL — transcript byte mismatch");
    end else begin
      $display("[TB] PASS — banner + tick transcript matched exactly");
    end
  endtask

  int trace_on;
  initial trace_on = $value$plusargs("TRACE=%d", trace_on);

  int cycle_count;
  int max_cycles;
  initial begin
    cycle_count = 0;
    if (!$value$plusargs("MAXCYC=%d", max_cycles)) max_cycles = 200_000;
    @(negedge rst);
    while (cycle_count < max_cycles) begin
      @(posedge clk);
      cycle_count = cycle_count + 1;
      // Optional trace: every trap (ecall-to-SBI and the delegated S-timer
      // interrupt) with its cause and the privilege it was taken from.
      if (trace_on && dut.u_core.trap_en_csr) begin
        $display("[T%0d TRAP] from_pc=%08x priv=%b cause=0x%016x",
          cycle_count, dut.u_core.idex_pc, dut.u_core.csr_priv,
          dut.u_core.trap_cause_csr);
      end
      if (tohost_we) begin
        $display("[TB] tohost write: 0x%016x  at cycle %0d (SBI shutdown)",
                 tohost, cycle_count);
        verdict();
        $finish;
        break;
      end
      if (halted) begin
        $display("[TB] HALTED at cycle %0d", cycle_count);
        verdict();
        $finish;
        break;
      end
    end
    if (cycle_count >= max_cycles) begin
      $display("[TB] TIMEOUT at %0d cycles", cycle_count);
      verdict();
      $finish;
    end
  end

endmodule
