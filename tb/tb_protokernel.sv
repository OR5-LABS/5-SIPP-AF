// ============================================================================
// tb_protokernel.sv — Testbench for the OR5 multi-stage proto-kernel boot.
//
// Drives five_sipp_af_soc with programs/build/protokernel.hex (or _neg.hex).  The
// proto-kernel walks the SAME early-boot stages as Linux/RISC-V head.S:
//   Stage 0 (M-mode SBI firmware) -> Stage 1 (S-mode _start: build page tables,
//   enable the MMU) -> jump into the HIGH virtual address space -> Stage 2
//   (kmain at the virtual PC: banner + arm timer) -> Stage 3 (S-timer IRQ:
//   scheduler tick) -> clean SBI shutdown.
//
// The TB captures every byte written to the UART TX register (on the UART's own
// tx_load strobe, so each byte counts once) and asserts the full boot transcript
// appeared IN ORDER, byte-exact.  A mismatch, a short capture, or a timeout is a
// FAIL.  It also reports the cycle count at each milestone and at shutdown.
//
//   vvp tb_protokernel +IMEM=programs/build/protokernel.hex      -> PASS
//   vvp tb_protokernel +IMEM=programs/build/protokernel_neg.hex  -> FAIL (neg)
// ============================================================================

`timescale 1ns/1ps

module tb_protokernel;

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
    $dumpfile("tb_protokernel.vcd");
    $dumpvars(0, tb_protokernel);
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

  // ---- Expected transcript (the full boot narrative, byte-exact, in order) ----
  //   "[S0]ok\n[S1]mmu on\n[S2]virt\nOR5/proto-kernel boot\ntick\n[halt]\n"
  localparam int EXP_LEN = 61;
  byte exp_bytes [0:EXP_LEN-1];
  // "[S0]ok\n[S1]mmu on\n[S2]virt\nOR5/proto-kernel boot\ntick\n[halt]\n"
  initial begin
    // [S0]ok\n
    exp_bytes[ 0]="["; exp_bytes[ 1]="S"; exp_bytes[ 2]="0"; exp_bytes[ 3]="]";
    exp_bytes[ 4]="o"; exp_bytes[ 5]="k"; exp_bytes[ 6]=8'h0A;
    // [S1]mmu on\n
    exp_bytes[ 7]="["; exp_bytes[ 8]="S"; exp_bytes[ 9]="1"; exp_bytes[10]="]";
    exp_bytes[11]="m"; exp_bytes[12]="m"; exp_bytes[13]="u"; exp_bytes[14]=" ";
    exp_bytes[15]="o"; exp_bytes[16]="n"; exp_bytes[17]=8'h0A;
    // [S2]virt\n
    exp_bytes[18]="["; exp_bytes[19]="S"; exp_bytes[20]="2"; exp_bytes[21]="]";
    exp_bytes[22]="v"; exp_bytes[23]="i"; exp_bytes[24]="r"; exp_bytes[25]="t";
    exp_bytes[26]=8'h0A;
    // OR5/proto-kernel boot\n
    exp_bytes[27]="O"; exp_bytes[28]="R"; exp_bytes[29]="5"; exp_bytes[30]="/";
    exp_bytes[31]="p"; exp_bytes[32]="r"; exp_bytes[33]="o"; exp_bytes[34]="t";
    exp_bytes[35]="o"; exp_bytes[36]="-"; exp_bytes[37]="k"; exp_bytes[38]="e";
    exp_bytes[39]="r"; exp_bytes[40]="n"; exp_bytes[41]="e"; exp_bytes[42]="l";
    exp_bytes[43]=" "; exp_bytes[44]="b"; exp_bytes[45]="o"; exp_bytes[46]="o";
    exp_bytes[47]="t"; exp_bytes[48]=8'h0A;
    // tick\n
    exp_bytes[49]="t"; exp_bytes[50]="i"; exp_bytes[51]="c"; exp_bytes[52]="k";
    exp_bytes[53]=8'h0A;
    // [halt]\n
    exp_bytes[54]="["; exp_bytes[55]="h"; exp_bytes[56]="a"; exp_bytes[57]="l";
    exp_bytes[58]="t"; exp_bytes[59]="]"; exp_bytes[60]=8'h0A;
  end

  // ---- UART monitor: capture bytes on the UART tx_load strobe ----
  byte cap_bytes [0:255];
  int  cap_n;
  int  mismatch;
  initial begin cap_n = 0; mismatch = 0; end

  wire uart_tx_write = dut.u_uart.tx_load;

  // ---- Direct evidence of "jump to virtual": observe the FETCH stream.
  // The proto-kernel links its Stage-2 kernel at VA 0x00C0_2000 (PAGE_OFFSET +
  // phys) and the MMU translates it back to low IRAM (< 0x0001_0000).  We latch
  // proof that the core actually fetched an instruction whose VIRTUAL pc_if is
  // in the high kernel window while the TRANSLATED physical imem_addr lands in
  // low IRAM.  This is the head.S "running from virtual" step, observed on RTL.
  //   VA window : 0x00C0_0000 .. 0x00DF_FFFF   (the 2 MB L1[6] leaf)
  //   Phys IRAM : imem_addr < 0x0001_0000
  logic saw_virtual_fetch;
  logic [63:0] virt_pc_seen;
  initial begin saw_virtual_fetch = 1'b0; virt_pc_seen = 64'h0; end
  always @(posedge clk) begin
    if (!rst) begin
      if (dut.u_core.pc_if[63:21] == (64'h00C00000 >> 21) &&
          dut.imem_addr < 64'h0001_0000) begin
        if (!saw_virtual_fetch) begin
          saw_virtual_fetch = 1'b1;
          virt_pc_seen = dut.u_core.pc_if;
          $display("[TB] virtual-fetch OBSERVED: pc_if=0x%016x -> imem_addr(phys)=0x%016x  at cycle %0d",
                   dut.u_core.pc_if, dut.imem_addr, cycle_count);
        end
      end
    end
  end

  byte b;
  always @(posedge clk) begin
    if (!rst && uart_tx_write) begin
      b = dut.u_uart.wdata;
      if (cap_n < 256) begin
        cap_bytes[cap_n] = b;
        if (b == 8'h0A) $display("[UART] <LF>");
        else            $write("[UART] '%c' (0x%02x)\n", b, b);
        if (cap_n < EXP_LEN && b !== exp_bytes[cap_n]) begin
          $display("[TB] byte %0d mismatch: got 0x%02x expected 0x%02x",
                   cap_n, b, exp_bytes[cap_n]);
          mismatch = 1;
        end
        cap_n = cap_n + 1;
      end
    end
  end

  // ---- Verdict ----
  integer vi;
  task verdict();
    $display("[TB] Captured %0d UART bytes.", cap_n);
    $write("[TB] Transcript: \"");
    for (vi = 0; vi < cap_n; vi = vi + 1) begin
      if (cap_bytes[vi] == 8'h0A) $write("\\n");
      else                        $write("%c", cap_bytes[vi]);
    end
    $display("\"");
    if (cap_n != EXP_LEN)
      $display("[TB] FAIL - expected %0d bytes, got %0d", EXP_LEN, cap_n);
    else if (mismatch)
      $display("[TB] FAIL - transcript byte mismatch");
    else if (!saw_virtual_fetch)
      $display("[TB] FAIL - transcript matched but core never fetched from the high virtual window (jump-to-virtual did not happen)");
    else
      $display("[TB] PASS - full proto-kernel boot transcript matched exactly (jump-to-virtual observed at pc_if=0x%016x)", virt_pc_seen);
  endtask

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
        $display("[TB] tohost write: 0x%016x  at cycle %0d (SBI shutdown / poweroff)",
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
