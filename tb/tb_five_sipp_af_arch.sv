// ============================================================================
// tb_five_sipp_af_arch.sv — Architectural compliance testbench for 5-SIPP-AF.
//
//   sim/tb_five_sipp_af_arch +IMEM=<hex> +SIGNATURE=<sig_out> \
//                            +SIG_BEGIN=0x... +SIG_END=0x...
//
// five_sipp_af_core on one unified 4 MB RAM at 0x0 (reset PC 0) with the same
// port behaviour as five_sipp_af_bram: combinational 32-bit instruction fetch
// at any halfword address, registered 64-bit data read, dmem_valid one cycle
// after a read/write. The tohost register is at 0x2000_0000. The signature
// region is dumped as 32-bit words, low word first, which is the format of the
// rv64i_m reference files.
// ============================================================================
`timescale 1ns/1ps

module tb_five_sipp_af_arch;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  logic rst;

  localparam int DWORDS = 524288;                // 4 MB
  localparam int AW = $clog2(DWORDS);
  localparam [63:0] TOHOST = 64'h2000_0000;

  logic [63:0] mem [0:DWORDS-1];

  logic [63:0] imem_addr, dmem_addr, dmem_wdata, dmem_rdata;
  logic [31:0] imem_rdata;
  logic [7:0]  dmem_be;
  logic        dmem_we, dmem_re, dmem_valid;
  logic        halted;
  logic [63:0] cycle_time;

  five_sipp_af_core #(.RESET_ADDR(64'h0)) u_core (
    .clk(clk), .rst(rst),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata),
    .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
    .dmem_be(dmem_be), .dmem_we(dmem_we), .dmem_re(dmem_re),
    .dmem_rdata(dmem_rdata), .dmem_valid(dmem_valid),
    .mtip(1'b0), .msip(1'b0), .meip(1'b0), .seip(1'b0),
    .time_i(cycle_time),
    .snoop_we(1'b0), .snoop_addr(64'h0),
    .amo_busy(),
    .halted(halted)
  );

  // Instruction fetch: the 32 bits starting at the halfword imem_addr.
  wire [AW-1:0] iw0 = imem_addr[AW+2:3];
  wire [AW-1:0] iw1 = iw0 + 1'b1;
  wire [127:0] ipair = {mem[iw1], mem[iw0]};
  assign imem_rdata = ipair[{imem_addr[2:1], 4'b0000} +: 32];

  // Data port.
  wire in_mem = (dmem_addr < DWORDS*8);
  wire [AW-1:0] didx = dmem_addr[AW+2:3];
  wire tohost_sel = (dmem_addr == TOHOST);

  logic        tohost_we;
  logic [63:0] tohost_val;

  always_ff @(posedge clk) begin
    tohost_we <= 1'b0;
    dmem_valid <= dmem_re | dmem_we;
    if (dmem_we) begin
      if (tohost_sel) begin
        tohost_val <= dmem_wdata;
        tohost_we  <= 1'b1;
      end else if (in_mem) begin
        for (int b = 0; b < 8; b++)
          if (dmem_be[b]) mem[didx][b*8 +: 8] <= dmem_wdata[b*8 +: 8];
      end
    end
    if (dmem_re) dmem_rdata <= in_mem ? mem[didx] : 64'h0;
  end

  string imem_file, sig_file;
  integer sig_begin = 0, sig_end = 0;
  integer sig_fd;
  integer i, cycle = 0, halt_cnt = 0;
  integer max_cycles = 4000000;
  logic [63:0] dw;

  initial begin
    if (!$value$plusargs("IMEM=%s", imem_file)) begin
      $display("FATAL: no +IMEM=<file> given");
      $finish;
    end
    if ($value$plusargs("MAXCYCLES=%d", max_cycles)) ;
    for (i = 0; i < DWORDS; i = i + 1) mem[i] = 64'h0;
    $readmemh(imem_file, mem);
    cycle_time = 64'h0;
    rst = 1'b1;
    repeat (10) @(posedge clk);
    @(negedge clk);
    rst = 1'b0;
  end

  always @(posedge clk) begin
    if (!rst) begin
      cycle <= cycle + 1;
      cycle_time <= cycle_time + 1;
    end

    if (tohost_we) begin
      if ($value$plusargs("SIGNATURE=%s", sig_file) &&
          $value$plusargs("SIG_BEGIN=0x%x", sig_begin) &&
          $value$plusargs("SIG_END=0x%x", sig_end)) begin
        sig_fd = $fopen(sig_file, "w");
        if (sig_fd) begin
          for (integer a = sig_begin; a < sig_end; a = a + 4) begin
            dw = mem[a >> 3];
            $fdisplay(sig_fd, "%08x", a[2] ? dw[63:32] : dw[31:0]);
          end
          $fclose(sig_fd);
        end else begin
          $display("ERROR: could not open signature file: %s", sig_file);
        end
      end
      if (tohost_val[31:0] == 32'd1) $display("RESULT: PASS");
      else                           $display("RESULT: FAIL code=%0d", tohost_val[31:0]);
      $finish;
    end

    // A trap taken while mtvec == 0 halts the core; let the CSRs settle, then report.
    if (halted) halt_cnt <= halt_cnt + 1;
    if (u_core.trap_en_csr && u_core.csr_tvec == 64'h0)
      $display("TRAP with mtvec=0: pc=%016x cause=%0d tval=%016x",
               u_core.trap_pc_csr, u_core.trap_cause_csr, u_core.trap_tval_csr);
    if (halt_cnt == 3) begin
      $display("RESULT: FAIL halted (trap with mtvec=0)");
      $finish;
    end
    if (cycle > max_cycles) begin
      $display("RESULT: FAIL timeout");
      $finish;
    end
  end
endmodule
