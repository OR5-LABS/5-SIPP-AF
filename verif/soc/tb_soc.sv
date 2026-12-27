// af2_linux_soc with its memory port brought out for tb_soc.cpp. The UART runs at the baud rate that software sets.
module tb_soc #(parameter int CLK_HZ = 50_000_000) (input wire clk, rst, uart_rx, output wire uart_tx, off, reboot,
  output wire awv, input wire awr, output wire [27:0] awa, output wire [7:0] awlen, output wire [2:0] awsize,
  output wire wv, input wire wr, output wire [63:0] wd, output wire [7:0] ws, output wire wl, input wire bv, output wire br,
  output wire arv, input wire arr, output wire [27:0] ara, output wire arid, output wire [7:0] arlen, output wire [2:0] arsize, output wire [1:0] arburst,
  input wire rv, output wire rr, input wire [63:0] rd, input wire rid, input wire rl,
  output wire t_v, output wire [63:0] t_pc, output wire x_v, x_irq, output wire [3:0] x_ca, output wire [63:0] x_epc, x_tval, output wire [1:0] priv,
  output wire tx_we, output wire [7:0] tx_d,
  output wire ua_we, ua_re, ua_irq, output wire [2:0] ua_a, output wire [7:0] ua_wd, ua_rd, output wire [4:0] ua_rn, output wire [3:0] ua_ier, output wire [1:0] pl_irq);
  af2_linux_soc #(.CLK_HZ(CLK_HZ)) u (.clk, .rst, .uart_rx, .uart_tx, .off, .reboot,
    .mem_awvalid(awv), .mem_awready(awr), .mem_awaddr(awa), .mem_awid(), .mem_awlen(awlen), .mem_awsize(awsize), .mem_awburst(),
    .mem_wvalid(wv), .mem_wready(wr), .mem_wdata(wd), .mem_wstrb(ws), .mem_wlast(wl), .mem_bvalid(bv), .mem_bready(br), .mem_bresp(2'd0), .mem_bid(1'b0),
    .mem_arvalid(arv), .mem_arready(arr), .mem_araddr(ara), .mem_arid(arid), .mem_arlen(arlen), .mem_arsize(arsize), .mem_arburst(arburst),
    .mem_rvalid(rv), .mem_rready(rr), .mem_rdata(rd), .mem_rresp(2'd0), .mem_rid(rid), .mem_rlast(rl));
  assign t_v = u.u_af2.retire_valid; assign t_pc = u.u_af2.retire_pc; assign priv = u.u_af2.if_priv;
  assign x_v = u.u_af2.u_core.tq_valid; assign x_irq = u.u_af2.u_core.tq_irq; assign x_ca = u.u_af2.u_core.tq_cause; assign x_epc = u.u_af2.u_core.tq_epc; assign x_tval = u.u_af2.u_core.tq_tval;
  assign ua_we = u.u_uart.we; assign ua_re = u.u_uart.re; assign ua_irq = u.u_uart.irq; assign ua_a = u.u_uart.a; assign ua_wd = u.u_uart.wd; assign ua_rd = u.u_uart.rd;
  assign ua_rn = u.u_uart.rn; assign ua_ier = u.u_uart.ier; assign pl_irq = u.ext;
  assign tx_we = u.u_uart.t_put; assign tx_d = u.u_uart.wd;          // what software writes, without waiting for the serial line
endmodule
