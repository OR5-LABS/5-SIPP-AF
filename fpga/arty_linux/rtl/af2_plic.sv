// af2_plic.sv - RISC-V PLIC (register layout of the PLIC specification) for N level-triggered sources and two
// contexts: 0 = M-mode, 1 = S-mode of hart 0. 32-bit registers, 3-bit priorities.
module af2_plic #(parameter int N = 7) (                          // sources 1..N, N <= 31
  input  wire         clk, rst,
  input  wire  [N:1]  src,
  input  wire         we, re,
  input  wire  [23:2] a,
  input  wire  [31:0] wd,
  output logic [31:0] rd,
  output logic [1:0]  irq
);
  logic [2:0] prio [0:N]; logic [N:0] ip, claimed, en [0:1]; logic [2:0] thr [0:1];
  logic [4:0] best [0:1]; logic [2:0] bp [0:1];
  always_comb for (int c = 0; c < 2; c++) begin
    best[c] = 5'd0; bp[c] = 3'd0;
    for (int i = 1; i <= N; i++) if (ip[i] && en[c][i] && prio[i] > bp[c]) begin best[c] = 5'(i); bp[c] = prio[i]; end
  end
  wire ctx = a[12];
  wire is_prio = (a[23:12] == 12'h000), is_ip = (a[23:2] == 22'h000400), is_en = (a[23:8] == 16'h0020) && (a[6:2] == 5'd0);
  wire is_ctx  = (a[23:13] == 11'h100) && (a[11:3] == 9'd0);
  wire claim   = re && is_ctx && a[2];
  always_comb begin
    rd = 32'd0;
    if (is_prio) begin if (a[11:2] != 0 && a[11:2] <= 10'(N)) rd = {29'd0, prio[a[6:2]]}; end
    else if (is_ip) rd = 32'(ip);
    else if (is_en) rd = 32'(en[a[7]]);
    else if (is_ctx) rd = a[2] ? {27'd0, best[ctx]} : {29'd0, thr[ctx]};
  end
  always_ff @(posedge clk) begin
    for (int c = 0; c < 2; c++) irq[c] <= !rst && (bp[c] > thr[c]);
    if (rst) begin
      ip <= '0; claimed <= '0; en[0] <= '0; en[1] <= '0; thr[0] <= '0; thr[1] <= '0; for (int i = 0; i <= N; i++) prio[i] <= '0;
    end else begin
      for (int i = 1; i <= N; i++) if (src[i] && !claimed[i]) ip[i] <= 1'b1;
      if (claim && best[ctx] != 0) begin ip[best[ctx]] <= 1'b0; claimed[best[ctx]] <= 1'b1; end
      if (we) begin
        if (is_prio && a[11:2] != 0 && a[11:2] <= 10'(N)) prio[a[6:2]] <= wd[2:0];
        if (is_en) en[a[7]] <= {wd[N:1], 1'b0};
        if (is_ctx && !a[2]) thr[ctx] <= wd[2:0];
        if (is_ctx && a[2] && wd[4:0] <= 5'(N) && en[ctx][wd[4:0]]) claimed[wd[4:0]] <= 1'b0;   // complete
      end
    end
  end
endmodule
