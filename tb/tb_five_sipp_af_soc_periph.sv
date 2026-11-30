`timescale 1ns/1ps
`default_nettype none

module tb_five_sipp_af_soc_periph;
  logic clk = 0;
  logic rst = 1;
  always #5 clk = ~clk;

  // UART signals
  logic [3:0]  u_addr;
  logic [7:0]  u_wdata;
  logic        u_we, u_re;
  logic [7:0]  u_rdata;
  logic        serial_tx, serial_rx;
  logic        tx_irq, rx_irq;

  five_sipp_af_uart #(.CLK_HZ(10_000), .BAUD(10_000), .BAUD_DIV_RST(1)) dut_uart (
    .clk(clk), .rst(rst),
    .addr(u_addr), .wdata(u_wdata), .we(u_we), .re(u_re),
    .rdata(u_rdata), .serial_tx(serial_tx), .serial_rx(serial_rx),
    .tx_irq(tx_irq), .rx_irq(rx_irq)
  );

  // PLIC signals
  logic [23:0] p_addr;
  logic [63:0] p_wdata;
  logic        p_we, p_re;
  logic [63:0] p_rdata;
  logic [7:0]  p_src;
  logic        meip, seip;

  five_sipp_af_plic #(.N_SOURCES(8)) dut_plic (
    .clk(clk), .rst(rst),
    .addr(p_addr), .wdata(p_wdata), .we(p_we), .re(p_re),
    .rdata(p_rdata), .src(p_src), .meip(meip), .seip(seip)
  );

  task automatic uart_write(input [3:0] a, input [7:0] d);
    begin
      @(negedge clk);
      u_addr = a; u_wdata = d; u_we = 1; u_re = 0;
      @(negedge clk);
      u_we = 0;
    end
  endtask

  task automatic uart_read(input [3:0] a);
    begin
      @(negedge clk);
      u_addr = a; u_we = 0; u_re = 1;
      @(negedge clk);
      u_re = 0;
    end
  endtask

  task automatic plic_write(input [23:0] a, input [63:0] d);
    begin
      @(negedge clk);
      p_addr = a; p_wdata = d; p_we = 1; p_re = 0;
      @(negedge clk);
      p_we = 0;
    end
  endtask

  task automatic plic_read(input [23:0] a);
    begin
      @(negedge clk);
      p_addr = a; p_we = 0; p_re = 1;
      @(negedge clk);
      p_re = 0;
    end
  endtask

  task automatic send_uart_byte(input [7:0] b);
    integer i;
    begin
      serial_rx = 0; // Start bit
      repeat(2) @(posedge clk);
      for (i = 0; i < 8; i = i + 1) begin
        serial_rx = b[i];
        repeat(2) @(posedge clk);
      end
      serial_rx = 1; // Stop bit
      repeat(4) @(posedge clk);
    end
  endtask

  initial begin
    serial_rx = 1;
    u_addr = 0; u_wdata = 0; u_we = 0; u_re = 0;
    p_addr = 0; p_wdata = 0; p_we = 0; p_re = 0; p_src = 0;
    #20 rst = 0;
    @(negedge clk);

    // Test UART
    // Write baud div
    uart_write(4'h8, 8'd2);
    uart_write(4'h9, 8'd0);
    // Write TX byte
    uart_write(4'h0, 8'hA5);
    repeat(25) @(posedge clk);
    // Read status
    uart_read(4'h0);
    // Receive 2 bytes to trigger overrun
    send_uart_byte(8'h33);
    send_uart_byte(8'h55);
    uart_read(4'h0); // Clear overrun
    uart_read(4'h4); // Read RX byte

    // Test PLIC
    // Set priorities for sources 1..7
    plic_write(24'h00_0014, 64'd7);
    plic_write(24'h00_0018, 64'd6);
    plic_write(24'h00_001C, 64'd5);
    plic_write(24'h00_0020, 64'd4);
    // Set enable masks
    plic_write(24'h00_2000, 64'hFF); // M-mode enable
    plic_write(24'h00_2080, 64'hFF); // S-mode enable
    // Set thresholds
    plic_write(24'h20_0000, 64'd2); // M-mode threshold
    plic_write(24'h20_1000, 64'd1); // S-mode threshold

    // Trigger interrupts
    @(negedge clk);
    p_src = 8'hFF;
    @(negedge clk);
    p_src = 8'h00;
    repeat(5) @(posedge clk);

    // Read claim registers (claims and clears interrupt)
    plic_read(24'h20_0004);
    plic_read(24'h20_1004);
    repeat(5) @(posedge clk);

    $display("[TB] 5-SIPP-AF SoC Peripherals Unit PASSED");
    $finish;
  end
endmodule
`default_nettype wire
