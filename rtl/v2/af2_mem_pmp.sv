// af2_mem_pmp.sv - sequential PMP check of one naturally aligned page (4 KB, 2 MB or 1 GB).
// Grain is 4 KB (G = 10): TOR ignores pmpaddr[9:0], NAPOT takes pmpaddr[8:0] as ones, NA4 does
// not exist. One entry per cycle; stops at the first entry that overlaps the page.
`include "af2_mem_pkg.sv"
module af2_mem_pmp import af2_mem_pkg::*; #(parameter int N = 8) (
  input  logic               clk, rst,
  input  logic [N-1:0][7:0]  cfg,
  input  logic [N-1:0][53:0] addr,
  input  logic               start,
  input  logic [PPN_W-1:0]   page,
  input  logic [1:0]         lvl,
  output logic               done,       // one cycle
  output logic               uniform,    // one rule covers the whole page
  output logic [2:0]         pm, ps      // {x,w,r} for M-mode, S/U-mode
);
  localparam int NW = $clog2(N), IW = NW + 1;
  logic           run, st_v, act;
  logic [IW-1:0]  i;
  logic [PPN_W:0] prv;                   // top of the previous entry
  logic [PPN_W:0] lo, hi, b, t;          // ranges in pages, one bit more than a page number
  logic [3:0]     c;                     // {l,x,w,r}
  logic [N-1:0]   on;
  always_comb for (int k = 0; k < N; k++) on[k] = (cfg[k][4:3] != 2'd0);

  wire [NW-1:0] ix  = i[NW-1:0];
  wire [53:0] cur = addr[ix];
  function automatic logic [PPN_W:0] sat(input logic [53:0] a);
    sat = (|a[53:PPN_W+10]) ? {1'b1, {PPN_W{1'b0}}} : {1'b0, a[PPN_W+9:10]};
  endfunction
  wire [44:0] n  = cur[53:9];
  wire [44:0] nm = n ^ (n + 45'd1);      // the trailing ones and the first zero
  wire [44:0] nl = n & ~nm, nh = n | nm;
  wire        napot = cfg[ix][4];

  always_ff @(posedge clk) begin
    done <= 1'b0; st_v <= 1'b0;
    if (start) begin
      run <= 1'b1; i <= '0; prv <= '0;
      b   <= {1'b0, page};
      t   <= {1'b0, page} + (lvl == 2'd2 ? (PPN_W+1)'(1 << 18) : lvl == 2'd1 ? (PPN_W+1)'(1 << 9) : (PPN_W+1)'(1));
    end else if (run) begin
      if (!i[NW]) begin                                    // stage 1: range of entry i
        st_v <= 1'b1; i <= i + 1'b1; prv <= sat(cur);
        act  <= on[ix] && !(napot && (|nl[44:PPN_W+1]));
        lo   <= napot ? {1'b0, nl[PPN_W:1]} : prv;
        hi   <= napot ? ({1'b0, nh[PPN_W:1]} + 1'b1) : sat(cur);
        c    <= {cfg[ix][7], cfg[ix][2:0]};
      end
      if (st_v && act && (b < hi) && (t > lo) && (lo < hi)) begin   // stage 2: compare
        run <= 1'b0; st_v <= 1'b0; done <= 1'b1;
        uniform <= (b >= lo) && (t <= hi);
        ps <= c[2:0]; pm <= c[3] ? c[2:0] : 3'b111;
      end else if (!st_v && i[NW]) begin                   // no entry: M-mode only
        run <= 1'b0; done <= 1'b1; uniform <= 1'b1; pm <= 3'b111; ps <= 3'b000;
      end
    end
    if (rst) begin run <= 1'b0; done <= 1'b0; st_v <= 1'b0; end
  end
endmodule
