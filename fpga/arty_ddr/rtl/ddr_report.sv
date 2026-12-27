// ddr_report.sv - runs the tests and prints the results over the UART (8N1). Text comes from a small
// table; codes 80h + k print the 32-bit value k as eight hex digits.
module ddr_report #(parameter int DIV = 723, parameter int AW = 28, parameter int CAL_WAIT = 83_000_000, parameter int PAUSE = 166_000_000) (
  input  logic        clk, rst, calib,
  output logic        start, next,
  input  logic        tdone,
  input  logic [1:0]  test,
  input  logic [31:0] errs, wcyc, rcyc, lmin, lmax,
  input  logic        bad,
  input  logic [31:0] bad_a, input logic [63:0] bad_e, bad_g,
  output logic        txd, pass, fail, busy
);
  localparam int ML = 96;
  localparam logic [8*ML-1:0] M_HEAD = {"5-SIPP-AF DDR3 TEST, RUN ", 8'h80, ", BYTES ", 8'h81, "\015\012", {(ML-37){8'd0}}};
  localparam logic [8*ML-1:0] M_NOC  = {"CALIBRATION FAILED\015\012", {(ML-20){8'd0}}};
  localparam logic [8*ML-1:0] M_TEST = {"TEST ", 8'h82, " ERRORS ", 8'h83, " WRITE CYCLES ", 8'h84, " READ CYCLES ", 8'h85, " LATENCY ", 8'h86, " TO ", 8'h87, "\015\012", {(ML-61){8'd0}}};
  localparam logic [8*ML-1:0] M_BAD  = {"FIRST ERROR AT ", 8'h88, " EXPECTED ", 8'h89, 8'h8A, " READ ", 8'h8B, 8'h8C, "\015\012", {(ML-38){8'd0}}};
  localparam logic [8*ML-1:0] M_PASS = {"ALL TESTS PASSED\015\012", {(ML-18){8'd0}}};
  localparam logic [8*ML-1:0] M_FAIL = {"MEMORY TEST FAILED\015\012", {(ML-20){8'd0}}};
  typedef enum logic [3:0] { S_CAL, S_HEAD, S_GO, S_RUN, S_TEST, S_BAD, S_END, S_WAIT, S_DEAD } st_e;
  st_e st;
  logic [31:0] tmr, run; logic any;
  // printer
  logic [8*ML-1:0] sh; logic pr; logic [2:0] nib; logic tx_rdy, tx_v; logic [7:0] tx_d;
  logic [31:0] val;
  wire  [7:0]  ch = sh[8*ML-1 -: 8];
  always_comb case (ch[3:0])
    4'd0: val = run; 4'd1: val = 32'd1 << AW; 4'd2: val = {30'd0, test}; 4'd3: val = errs; 4'd4: val = wcyc; 4'd5: val = rcyc;
    4'd6: val = lmin; 4'd7: val = lmax; 4'd8: val = bad_a; 4'd9: val = bad_e[63:32]; 4'd10: val = bad_e[31:0];
    4'd11: val = bad_g[63:32]; default: val = bad_g[31:0];
  endcase
  wire  [3:0]  n4 = val[4*(3'd7 - nib) +: 4];
  assign tx_v = pr && (ch != 8'd0);
  assign tx_d = ch[7] ? ((n4 < 4'd10) ? 8'h30 + {4'd0, n4} : 8'h37 + {4'd0, n4}) : ch;
  wire prdone = pr && (ch == 8'd0);
  // UART transmitter
  logic [9:0] fr; logic [3:0] nb; logic [15:0] dv;
  assign tx_rdy = (nb == 4'd0); assign txd = (nb == 4'd0) ? 1'b1 : fr[0];
  always_ff @(posedge clk) begin
    if (nb == 4'd0) begin if (tx_v) begin fr <= {1'b1, tx_d, 1'b0}; nb <= 4'd10; dv <= 16'(DIV-1); end end
    else if (dv != 16'd0) dv <= dv - 1'b1;
    else begin dv <= 16'(DIV-1); fr <= {1'b1, fr[9:1]}; nb <= nb - 1'b1; end
    if (rst) nb <= 4'd0;
  end
  assign busy = (st == S_RUN);
  always_ff @(posedge clk) begin
    start <= 1'b0; next <= 1'b0; tmr <= tmr + 1'b1;
    if (tx_v && tx_rdy) begin
      if (ch[7] && nib != 3'd7) nib <= nib + 1'b1; else begin nib <= 3'd0; sh <= sh << 8; end
    end
    if (prdone) pr <= 1'b0;
    case (st)
      S_CAL: if (calib) begin sh <= M_HEAD; pr <= 1'b1; st <= S_HEAD; end
             else if (tmr == 32'(CAL_WAIT)) begin sh <= M_NOC; pr <= 1'b1; fail <= 1'b1; st <= S_DEAD; end
      S_HEAD: if (prdone) begin any <= 1'b0; start <= 1'b1; st <= S_RUN; end
      S_RUN: if (tdone) begin sh <= M_TEST; pr <= 1'b1; any <= any || (errs != 32'd0); st <= S_TEST; end
      S_TEST: if (prdone) begin
        next <= 1'b1; st <= S_RUN;
        if (test == 2'd3) begin
          if (bad) begin sh <= M_BAD; pr <= 1'b1; st <= S_BAD; end
          else begin sh <= any ? M_FAIL : M_PASS; pr <= 1'b1; st <= S_END; end
        end
      end
      S_BAD: if (prdone) begin sh <= M_FAIL; pr <= 1'b1; st <= S_END; end
      S_END: if (prdone) begin tmr <= '0; pass <= !any; fail <= fail || any; run <= run + 1'b1; st <= S_WAIT; end
      S_WAIT: if (tmr == 32'(PAUSE)) begin sh <= M_HEAD; pr <= 1'b1; st <= S_HEAD; end
      default: if (tmr == 32'(CAL_WAIT) + 32'(PAUSE)) begin tmr <= 32'(CAL_WAIT); sh <= M_NOC; pr <= 1'b1; end
    endcase
    if (rst) begin st <= S_CAL; tmr <= '0; run <= 32'd1; pr <= 1'b0; nib <= '0; pass <= 1'b0; fail <= 1'b0; any <= 1'b0; end
  end
endmodule
