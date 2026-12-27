// af2_uart16550.sv - the part of a 16550 that the OpenSBI and Linux drivers use: 8N1, 16-byte FIFOs both
// ways, divisor latch, transmit and receive interrupts, break-free line status. One register per 32-bit word
// (reg-shift 2, reg-io-width 4). The divisor counts a 48 MHz clock (clock-frequency in the device tree), which
// is derived from the core clock of 48 MHz or more by skipping cycles: 115200, 1.5 M and 3 M baud fit any core clock.
module af2_uart16550 #(parameter int CLK_HZ = 50_000_000) (
  input  wire        clk, rst,
  input  wire        we, re,           // one-cycle strobes
  input  wire  [2:0] a,
  input  wire  [7:0] wd,
  output logic [7:0] rd,               // combinational; valid with re
  output wire        irq,
  input  wire        rx,
  output logic       tx
);
  logic [15:0] dl;  logic [7:0] lcr, scr; logic [3:0] ier; logic [4:0] mcr; logic oe, fe, thre_ip;
  wire dlab = lcr[7];
  // 16x baud tick
  localparam int UCLK = 48_000_000;
  logic [27:0] acc; logic uen;
  always_ff @(posedge clk) begin
    if (rst) begin acc <= '0; uen <= 1'b0; end
    else if (acc + 28'(UCLK/100) >= 28'(CLK_HZ/100)) begin acc <= acc + 28'(UCLK/100) - 28'(CLK_HZ/100); uen <= 1'b1; end
    else begin acc <= acc + 28'(UCLK/100); uen <= 1'b0; end
  end
  logic [15:0] bc; wire tick = uen && (bc == 16'd0);
  always_ff @(posedge clk) if (rst || tick) bc <= (dl == 0) ? 16'd0 : dl - 16'd1; else if (uen) bc <= bc - 16'd1;

  // transmitter
  logic [7:0] tf [0:15]; logic [4:0] tn; logic [3:0] tw, tr; logic [9:0] ts; logic [3:0] tb, tc;
  wire t_put = we && a == 3'd0 && !dlab && !tn[4];
  wire t_get = tick && tb == 0 && tn != 0;
  always_ff @(posedge clk) begin
    if (t_put) tf[tw] <= wd;
    if (rst) begin tn <= 0; tw <= 0; tr <= 0; tb <= 0; tc <= 0; tx <= 1'b1; ts <= '1; end
    else begin
      if (t_put) tw <= tw + 1'b1;
      if (t_get) begin tr <= tr + 1'b1; ts <= {1'b1, tf[tr], 1'b0}; tb <= 4'd10; tc <= 4'd0; end
      else if (tick && tb != 0) begin tx <= ts[0]; tc <= tc + 1'b1; if (tc == 4'd15) begin ts <= {1'b1, ts[9:1]}; tb <= tb - 1'b1; end end
      if (tb == 0) tx <= 1'b1;
      tn <= tn + 5'(t_put) - 5'(t_get);
    end
  end
  // receiver
  logic [7:0] rf [0:15]; logic [4:0] rn; logic [3:0] rw, rr; logic [2:0] rsy; logic [7:0] rs; logic [3:0] rb, rc; logic r_put;
  wire r_get = re && a == 3'd0 && !dlab && rn != 0;
  always_ff @(posedge clk) begin
    rsy <= {rsy[1:0], rx}; r_put <= 1'b0;
    if (r_put && !rn[4]) rf[rw] <= rs;
    if (rst) begin rsy <= '1; rn <= 0; rw <= 0; rr <= 0; rb <= 0; rc <= 0; oe <= 0; fe <= 0; end
    else begin
      if (tick) begin
        if (rb == 0) begin if (!rsy[2]) begin rb <= 4'd10; rc <= 4'd0; end end
        else begin
          rc <= rc + 1'b1;
          if (rc == 4'd7) begin                                   // middle of a bit
            if (rb == 4'd10 && rsy[2]) rb <= 0;                   // false start
            else if (rb == 4'd1) begin rb <= 0; r_put <= 1'b1; if (!rsy[2]) fe <= 1'b1; end
            else if (rb != 4'd10) rs <= {rsy[2], rs[7:1]};
          end
          if (rc == 4'd15 && rb != 0) rb <= rb - 1'b1;
        end
      end
      if (re && a == 3'd5) begin oe <= 1'b0; fe <= 1'b0; end
      if (r_put && rn[4]) oe <= 1'b1;
      if (r_put && !rn[4]) rw <= rw + 1'b1;
      if (r_get) rr <= rr + 1'b1;
      rn <= rn + 5'(r_put && !rn[4]) - 5'(r_get);
      if (we && a == 3'd2) begin if (wd[1]) begin rn <= 0; rw <= 0; rr <= 0; end end
    end
  end
  // registers and interrupts: line status, received data, transmitter empty
  wire i_ls = ier[2] && (oe || fe), i_rx = ier[0] && rn != 0, i_tx = ier[1] && thre_ip;
  assign irq = i_ls || i_rx || i_tx;
  always_comb case (a)
    3'd0: rd = dlab ? dl[7:0] : rf[rr];
    3'd1: rd = dlab ? dl[15:8] : {4'd0, ier};
    3'd2: rd = {4'hC, i_ls ? 4'h6 : i_rx ? 4'h4 : i_tx ? 4'h2 : 4'h1};
    3'd3: rd = lcr;
    3'd4: rd = {3'd0, mcr};
    3'd5: rd = {1'b0, tn == 0 && tb == 0, tn == 0, 1'b0, fe, 1'b0, oe, rn != 0};
    3'd6: rd = 8'hB0;
    default: rd = scr;
  endcase
  always_ff @(posedge clk) begin
    if (rst) begin dl <= 16'd1; lcr <= 8'h03; ier <= 0; mcr <= 0; scr <= 0; thre_ip <= 1'b0; end
    else begin
      if (t_get && tn == 5'd1) thre_ip <= 1'b1;                               // FIFO becomes empty
      if (re && a == 3'd2 && !i_ls && !i_rx && i_tx) thre_ip <= 1'b0;         // acknowledged by reading IIR
      if (t_put) thre_ip <= 1'b0;
      if (we) case (a)
        3'd0: if (dlab) dl[7:0] <= wd;
        3'd1: if (dlab) dl[15:8] <= wd; else begin ier <= wd[3:0]; if (wd[1] && !ier[1] && tn == 0) thre_ip <= 1'b1; end
        3'd3: lcr <= wd;
        3'd4: mcr <= wd[4:0];
        3'd7: scr <= wd;
        default: ;
      endcase
    end
  end
endmodule
