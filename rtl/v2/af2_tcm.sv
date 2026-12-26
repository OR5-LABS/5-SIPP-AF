// af2_tcm.sv - on-chip RAM behind the instruction and data ports of af2_core, without wait states
// except for atomics (2) and doubleword-crossing accesses (1). It stands in for the caches and
// serves as reference behaviour for the ports. Port A of the RAM fetches, port B is the data side.
// A store is written at the end of its data phase, so that dm_kill can still stop it. If a load
// needs the RAM port in that cycle the store waits in a one-entry buffer, where loads see it. wait_i / wait_d stretch the data phases (tests).
`include "af2_pkg.sv"
module af2_tcm import af2_pkg::*; #(parameter int unsigned AW = 17, parameter logic [39:0] BASE = 40'h00_8000_0000,
                                          parameter MEMFILE = "") (
  input  wire         clk, rst, wait_i, wait_d,
  input  wire         if_req, if_sign,
  input  wire  [38:0] if_va,
  output wire         if_valid,
  output wire  [31:0] if_rdata,
  output wire  [1:0]  if_fault,
  input  wire         dm_req, dm_kill, dm_sign,
  input  wire  [38:0] dm_va,
  input  wire  [2:0]  dm_op,
  input  wire  [4:0]  dm_amo,
  input  wire  [1:0]  dm_size,
  input  wire  [63:0] dm_wdata,
  input  wire  [7:0]  dm_be,
  output wire         dm_valid,
  output wire  [63:0] dm_rdata,
  output wire  [1:0]  dm_fault,
  output wire         dm_sc_fail,
  output wire         cm_done
);
  (* ram_style = "block" *) logic [63:0] mem [0:(1<<(AW-3))-1] /*verilator public_flat_rw*/;
  initial if (MEMFILE != "") $readmemh(MEMFILE, mem);

  // ---- instruction side --------------------------------------------------------
  logic [63:0] iq;
  logic        i_hi, i_flt;
  always_ff @(posedge clk) if (if_req) begin
    iq <= mem[if_va[AW-1:3]]; i_hi <= if_va[2]; i_flt <= ({if_sign, if_va[38:AW]} != BASE[39:AW]);
  end
  assign if_rdata = i_hi ? iq[63:32] : iq[31:0];
  assign if_fault = i_flt ? FLT_ACCESS : FLT_NONE;
  assign if_valid = !wait_i;

  // ---- data side: one access in its data phase (s1) ------------------------------
  logic          v, flt;
  logic [1:0]    st, sz;
  logic [2:0]    op, off;
  logic [4:0]    f5;
  logic [AW-1:3] a;
  logic [63:0]   wd, dq, old;
  logic [7:0]    be;
  logic          sb_v;                         // store buffer: always older than s1
  logic [AW-1:3] sb_a;
  logic [63:0]   sb_d;
  logic [7:0]    sb_be;
  logic          rsv;
  logic [AW-1:3] rsv_a;

  wire act   = v && !dm_kill && !wait_d;
  wire xdw = (sz == 2'd3 && off != 3'd0) || (sz == 2'd2 && off > 3'd4) || (sz == 2'd1 && off == 3'd7);
  wire is_st = (op == DM_STORE), is_sc = (op == DM_SC), is_amo = (op == DM_AMO);
  wire sc_ok = rsv && (rsv_a == a);
  wire [7:0] be_lo = 8'hFF << off;             // lanes of the first doubleword when crossing
  wire last  = flt || (is_amo ? st == 2'd2 : xdw ? st == 2'd1 : 1'b1);
  assign dm_valid = v && !wait_d && last;
  assign dm_fault = flt ? FLT_ACCESS : FLT_NONE;
  assign dm_sc_fail = !sc_ok;

  // RAM output with the buffered store merged in
  wire [AW-1:3] a1 = a + 1'b1;
  wire [AW-1:3] ra = (xdw && st == 2'd1) ? a1 : a;
  logic [63:0] rd, ld;
  always_comb for (int i = 0; i < 8; i++) rd[8*i +: 8] = (sb_v && sb_a == ra && sb_be[i]) ? sb_d[8*i +: 8] : dq[8*i +: 8];
  always_comb for (int i = 0; i < 8; i++) ld[8*i +: 8] = (xdw && be_lo[i]) ? old[8*i +: 8] : rd[8*i +: 8];
  assign dm_rdata = is_amo ? old : ld;

  // read-modify-write, on the 32- or 64-bit operand (sign extension keeps unsigned order)
  wire [31:0] ow = off[2] ? old[63:32] : old[31:0], ww = off[2] ? wd[63:32] : wd[31:0];
  wire [63:0] x = (sz == 2'd2) ? {{32{ow[31]}}, ow} : old, y = (sz == 2'd2) ? {{32{ww[31]}}, ww} : wd;
  wire        lt = (x[63] ^ y[63]) ? (f5[3] ? y[63] : x[63]) : (x < y);
  logic [63:0] am;
  always_comb case (f5)
    5'b00001: am = y;
    5'b00000: am = x + y;
    5'b00100: am = x ^ y;
    5'b01100: am = x & y;
    5'b01000: am = x | y;
    default:  am = (lt ^ f5[2]) ? x : y;       // MIN 10000, MAX 10100, MINU 11000, MAXU 11100
  endcase
  wire [63:0] amw = (sz == 2'd2) ? {am[31:0], am[31:0]} : am;

  // port B: address phase of a load, second read of a crossing load, first write of a crossing
  // store, write of an atomic, otherwise the store buffer
  wire rd2   = act && !flt && xdw && !is_st && st == 2'd0;
  wire wr1   = act && !flt && xdw && is_st && st == 2'd0;
  wire wra   = act && !flt && is_amo && st == 2'd1;
  wire rd0   = dm_req && (dm_op != DM_STORE) && (dm_op != DM_SC);
  wire drain = sb_v && !rd0 && !rd2 && !wr1 && !wra && !(v && wait_d);   // a waiting load still merges it
  wire put   = act && !flt && last && (is_st || (is_sc && sc_ok));
  // direct write; the buffer is empty then: it fills only next to a load, and the store after
  // that load has its address phase in a cycle that leaves the port free
  wire wrs   = put && !rd0;
  wire [AW-1:3] pa = rd2 ? a1 : (wr1 | wra) ? a : rd0 ? dm_va[AW-1:3] : wrs ? ra : sb_a;
  wire [7:0]    pbe = xdw ? (be & ~be_lo) : be;
  wire [7:0]    pw = wr1 ? (be & be_lo) : wra ? be : wrs ? pbe : drain ? sb_be : 8'd0;
  wire [63:0]   pd = wra ? amw : (wr1 | wrs) ? wd : sb_d;
  always_ff @(posedge clk) begin
    for (int i = 0; i < 8; i++) if (pw[i]) mem[pa][8*i +: 8] <= pd[8*i +: 8];
    if (rd0 | rd2) dq <= mem[pa];
  end

  always_ff @(posedge clk) begin
    if (rst) begin v <= 1'b0; sb_v <= 1'b0; rsv <= 1'b0; st <= 2'd0; end
    else begin
      if (drain) sb_v <= 1'b0;
      if (put && rd0) begin sb_v <= 1'b1; sb_a <= ra; sb_d <= wd; sb_be <= pbe; end
      if (act && !flt && last) begin
        if (op == DM_LR) begin rsv <= 1'b1; rsv_a <= a; end
        else if (op != DM_LOAD) rsv <= 1'b0;
      end
      if (act && !last) begin st <= st + 2'd1; if (st == 2'd0) old <= rd; end
      if (dm_kill || dm_valid) begin v <= 1'b0; st <= 2'd0; end
      if (dm_req) begin
        v <= 1'b1; st <= 2'd0; op <= dm_op; sz <= dm_size; off <= dm_va[2:0]; f5 <= dm_amo; a <= dm_va[AW-1:3];
        wd <= dm_wdata; be <= dm_be; flt <= ({dm_sign, dm_va[38:AW]} != BASE[39:AW]);
      end
    end
  end
  assign cm_done = !sb_v && !v;
endmodule
