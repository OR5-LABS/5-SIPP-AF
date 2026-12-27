// tb_ddr_top.sv - the complete DDR3 test design with the generated MIG and the Micron DDR3 model that
// Vivado delivers with it (fast calibration). AW limits the tested range. Prints the UART text.
`timescale 1ps/100fs
module tb_ddr_top;
  localparam int AW = 14;
  logic clk = 0, rstn = 0; always #5000 clk = !clk;
  wire [3:0] led; wire txd; wire [15:0] dq; wire [1:0] dqsn, dqsp, dm; wire [13:0] a; wire [2:0] ba; wire ras, cas, we, rn; wire [0:0] ckp, ckn, cke, cs, odt;
  ddr_top #(.AW(AW), .DIV(4), .PAUSE(200), .CAL_WAIT(30_000_000)) dut (.CLK100(clk), .ck_rst(rstn), .led, .uart_rxd_out(txd), .ddr3_dq(dq), .ddr3_dqs_n(dqsn), .ddr3_dqs_p(dqsp),
    .ddr3_addr(a), .ddr3_ba(ba), .ddr3_ras_n(ras), .ddr3_cas_n(cas), .ddr3_we_n(we), .ddr3_reset_n(rn), .ddr3_ck_p(ckp), .ddr3_ck_n(ckn), .ddr3_cke(cke),
    .ddr3_cs_n(cs), .ddr3_dm(dm), .ddr3_odt(odt));
  ddr3_model u_mem (.rst_n(rn), .ck(ckp[0]), .ck_n(ckn[0]), .cke(cke[0]), .cs_n(cs[0]), .ras_n(ras), .cas_n(cas), .we_n(we), .dm_tdqs(dm), .ba(ba), .addr(a),
    .dq(dq), .dqs(dqsp), .dqs_n(dqsn), .tdqs_n(), .odt(odt[0]));
  wire uclk = dut.clk; logic [7:0] c; string line = "";
  initial forever begin
    @(negedge txd); repeat (6) @(posedge uclk);
    for (int i = 0; i < 8; i++) begin c[i] = txd; if (i < 7) repeat (4) @(posedge uclk); end
    if (c == 8'h0a) begin $display("UART: %s", line); line = ""; end else if (c != 8'h0d) line = {line, string'(c)};
    wait (txd);
  end
  initial begin #200000 rstn = 1; wait (led[0]); $display("calibration done at %0t ps", $time); wait (led[2] || led[3]); #1000000 $display("END pass=%0d fail=%0d", led[2], led[3]); $finish; end
  initial begin #3000000000; $display("TIMEOUT led=%b", led); $finish; end
endmodule
