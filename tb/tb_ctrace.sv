// tb_ctrace.sv — trace TB for the C-runtime supervisor: reports every trap
// (pc, cause, tval) plus tohost/halt, modelled on tb_protokernel.sv.
`timescale 1ns/1ps

module tb_ctrace;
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

  string imem_file;
  initial begin
    if ($value$plusargs("IMEM=%s", imem_file))
      $readmemh(imem_file, dut.u_iram.mem);
  end

  integer cc;
  integer ntrap;
  initial begin
    cc = 0;
    ntrap = 0;
    rst = 1'b1;
    repeat (10) @(posedge clk);
    @(negedge clk);
    rst = 1'b0;
    forever begin
      @(posedge clk);
      cc = cc + 1;
      // Only report NON-ecall traps (cause != 9) so the console isn't drowned
      // by the thousands of expected SBI putchar ecalls.
      if (dut.u_core.trap_en_csr && dut.u_core.trap_cause_csr != 64'd9 && ntrap < 60) begin
        $display("\n[TRAP #%0d cc=%0d] trap_pc=%016x cause=%016x tval=%016x priv=%0d instr=%08x",
          ntrap, cc,
          dut.u_core.trap_pc_csr, dut.u_core.trap_cause_csr,
          dut.u_core.trap_tval_csr, dut.u_core.csr_priv,
          dut.u_core.idex_instr);
        ntrap = ntrap + 1;
      end
      if (tohost_we) begin
        $display("[TOHOST %016x cc=%0d]", tohost, cc);
        $finish;
      end
      if (halted) begin
        $display("[HALTED cc=%0d]", cc);
        $finish;
      end
      if (cc > 30000) begin
        $display("\n[TIMEOUT cc=%0d]", cc);
        $finish;
      end
    end
  end
endmodule
