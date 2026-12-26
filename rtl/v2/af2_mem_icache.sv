// af2_mem_icache.sv - L1 instruction cache: 16 KB, 4 ways, 64-byte lines, virtually indexed,
// physically tagged, with I-TLB. Same timing as the D-cache: RAM read with if_va, if_valid in the
// next cycle on a hit. A result is held until the next if_req. A new request replaces the old one
// at any time; a refill in progress is completed first. Refills start with the wanted doubleword,
// which is passed on at once. Uncached addresses below UNC_END are read word by word.
`include "af2_mem_pkg.sv"
module af2_mem_icache import af2_mem_pkg::*; #(parameter int TLB_N = 8, parameter logic [31:0] UNC_END = 32'h8000_0000) (
  input  logic              clk, rst,
  input  logic              if_req, if_flush,
  input  logic [38:0]       if_va,
  input  logic              if_sign,
  output logic              if_valid,
  output logic [31:0]       if_rdata,
  output logic [1:0]        if_fault,
  input  logic              trans_on,
  input  logic [ASID_W-1:0] asid,
  input  logic [1:0]        priv,
  input  logic              tlb_flush,
  input  logic              inv_req,             // pulse: invalidate every line
  output logic              inv_done,            // pulse
  output logic              w_req,
  output logic [26:0]       w_vpn,
  output logic              w_bare,
  input  logic              w_done, w_fill,
  input  logic [1:0]        w_fault,
  input  tlb_entry_t        w_fe,
  output logic              ar_v,
  output logic [PA_W-1:0]   ar_a,
  output logic              ar_line,
  input  logic              ar_rdy,
  input  logic              r_v, r_err,
  input  logic [63:0]       r_d,
  output logic              r_rdy
);
  typedef enum logic [2:0] { INIT, RUN, REPLAY, MISS, REFILL, U_RD } st_e;
  st_e st;
  logic        q_v, q_walk, q_sign, q_trans, look;
  logic [38:2] q_va;
  logic [1:0]  q_priv;
  wire         drop = if_req || if_flush;         // the outstanding access is not wanted any more
  always_ff @(posedge clk) if (if_req) begin
    q_va <= if_va[38:2]; q_sign <= if_sign; q_trans <= trans_on && (priv != M_M); q_priv <= priv;
  end

  logic tok, thit, tpf, taf;
  logic [PPN_W-1:0] ppn;
  af2_mem_tlb #(.N(TLB_N)) u_tlb (.clk, .rst, .flush(tlb_flush), .asid, .vpn(q_va[38:12]), .bare(!q_trans),
    .priv(q_priv), .sum(1'b0), .mxr(1'b0), .is_x(1'b1), .is_ld(1'b0), .is_w(1'b0), .need_r(1'b0),
    .phys(1'b0), .phys_ppn('0), .ok(tok), .hit(thit), .pf(tpf), .af(taf), .ppn, .drop(look && tpf),
    .fill(w_fill), .fe(w_fe));
  wire q_badva = q_trans ? (q_sign != q_va[38]) : q_sign;
  assign w_vpn = q_va[38:12]; assign w_bare = !q_trans;
  assign w_req = q_walk && !drop;

  logic [8:0]  ra, ra_q, wa;
  logic [63:0] rd [4], wd;
  logic [3:0]  wway, hit, vic, sel_q;
  logic        wv;
  logic [19:0] tag [4];
  logic [2:0]  plru, m_plru, pl_wd;
  logic        pl_we;
  logic [5:0]  pl_wa;
  logic [PA_W-1:2] m_pa;
  logic [5:0]  m_idx;
  logic [2:0]  rcnt, beats;
  logic        m_own, m_err, inv_p, inv_run;

  assign ra = (st == RUN) ? if_va[11:3] : q_va[11:3];              // registered state only
  always_ff @(posedge clk) ra_q <= ra;
  wire rl   = (st == REFILL) && r_v && (&beats);
  wire rerr = m_err || r_err;
  for (genvar w = 0; w < 4; w++) begin : g_way
    af2_mem_bram u_d (.clk, .ra, .rd(rd[w]), .we({8{wv && wway[w]}}), .wa, .wd);
    af2_mem_lram #(.W(20)) u_t (.clk, .ra(ra_q[8:3]), .rd(tag[w]), .we((rl && sel_q[w]) || (st == INIT)),
                                .wa(m_idx), .wd({rl && !rerr, m_pa[30:12]}));
    assign hit[w] = (tag[w] == {1'b1, ppn[18:0]});
  end
  af2_mem_lram #(.W(3)) u_p (.clk, .ra(ra_q[8:3]), .rd(plru), .we(pl_we), .wa(pl_wa), .wd(pl_wd));
  assign vic = plru[0] ? (plru[2] ? 4'b1000 : 4'b0100) : (plru[1] ? 4'b0010 : 4'b0001);
  function automatic logic [2:0] touch(input logic [2:0] p, input logic [3:0] w);
    touch = {(|w[3:2]) ? w[2] : p[2], (|w[1:0]) ? w[0] : p[1], |w[1:0]};
  endfunction

  // the last beat of a refill reaches the RAM one cycle after REFILL: the replay read in that cycle
  // sees old data for this one doubleword, so it is forwarded
  logic        fw_v; logic [3:0] fw_way; logic [8:0] fw_a; logic [63:0] fw_d;
  wire         main = ppn[PPN_W-1];
  wire         any  = |hit;
  wire         lhit = look && tok && !q_badva && main && any;
  wire         fw   = fw_v && (fw_a == ra_q) && (|(fw_way & hit));
  logic [63:0] rdat;
  always_comb begin
    rdat = fw ? fw_d : '0;
    for (int w = 0; w < 4; w++) rdat |= rd[w] & {64{hit[w] && !fw}};
  end
  wire  [31:0] rw = q_va[2] ? rdat[63:32] : rdat[31:0];
  logic        ret_v; logic [1:0] ret_f; logic [31:0] hold;
  assign if_valid = lhit || ret_v;
  assign if_rdata = look ? rw : hold;
  assign if_fault = ret_v ? ret_f : F_NONE;
  assign ar_a     = ar_line ? {m_pa[PA_W-1:3], 3'd0} : {m_pa, 2'd0};
  assign r_rdy    = (st == REFILL) || (st == U_RD);
  assign inv_done = inv_run && (st == INIT) && (&m_idx);
  wire   own      = m_own && !drop;

  always_ff @(posedge clk) begin
    look <= 1'b0; pl_we <= 1'b0;
    wv <= (st == REFILL) && r_v; wway <= sel_q; wa <= {m_idx, rcnt}; wd <= r_d;
    fw_v <= wv; fw_way <= wway; fw_a <= wa; fw_d <= wd;
    if (inv_req) inv_p <= 1'b1;
    if (lhit) begin hold <= rw; ret_v <= 1'b1; ret_f <= F_NONE; q_v <= 1'b0; end
    if (look) begin
      m_pa <= {ppn, q_va[11:2]}; m_idx <= ra_q[8:3]; m_plru <= plru; sel_q <= vic;
      pl_we <= lhit; pl_wa <= ra_q[8:3]; pl_wd <= touch(plru, hit);
    end
    case (st)
      INIT: begin m_idx <= m_idx + 1'b1; if (&m_idx) begin st <= RUN; inv_run <= 1'b0; end end
      RUN: if (look && !drop && !lhit) begin
        if (!q_badva && !thit) q_walk <= 1'b1;
        else if (q_badva || !tok || (!main && ppn >= UNC_END[31:12])) begin
          ret_v <= 1'b1; ret_f <= ((q_badva && q_trans) || (tpf && !q_badva)) ? F_PAGE : F_ACCESS; q_v <= 1'b0;
        end else begin
          m_own <= 1'b1; st <= main ? MISS : U_RD; ar_v <= 1'b1; ar_line <= main;
        end
      end else if (if_req) look <= 1'b1;
      else if (!look) begin
        if (inv_p && !wv) begin inv_p <= 1'b0; inv_run <= 1'b1; m_idx <= '0; st <= INIT; end
        else if (q_v && !q_walk) st <= REPLAY;
      end
      REPLAY: begin st <= RUN; look <= q_v && !drop; end
      MISS: begin rcnt <= m_pa[5:3]; beats <= '0; m_err <= 1'b0; st <= REFILL; end
      REFILL: if (r_v) begin
        rcnt <= rcnt + 1'b1; beats <= beats + 1'b1; m_err <= rerr;
        if (beats == '0 && own) begin
          ret_v <= 1'b1; ret_f <= r_err ? F_ACCESS : F_NONE; hold <= m_pa[2] ? r_d[63:32] : r_d[31:0]; q_v <= 1'b0; m_own <= 1'b0;
        end
        if (rl) begin
          pl_we <= 1'b1; pl_wa <= m_idx; pl_wd <= touch(m_plru, sel_q);
          st <= (q_v && !drop) ? REPLAY : RUN; m_own <= 1'b0;
        end
      end
      default: if (r_v) begin                                       // U_RD
        st <= RUN; m_own <= 1'b0;
        if (own) begin ret_v <= 1'b1; ret_f <= r_err ? F_ACCESS : F_NONE; hold <= m_pa[2] ? r_d[63:32] : r_d[31:0]; q_v <= 1'b0; end
      end
    endcase
    if (ar_v && ar_rdy) ar_v <= 1'b0;
    if (w_done) begin
      q_walk <= 1'b0;
      if (w_fault != F_NONE && q_walk) begin ret_v <= 1'b1; ret_f <= w_fault; q_v <= 1'b0; end
    end
    if (drop) begin q_v <= if_req; q_walk <= 1'b0; ret_v <= 1'b0; m_own <= 1'b0; end
    if (rst) begin
      st <= INIT; m_idx <= '0; q_v <= 1'b0; q_walk <= 1'b0; ret_v <= 1'b0; look <= 1'b0; ar_v <= 1'b0; m_own <= 1'b0;
      wv <= 1'b0; fw_v <= 1'b0; inv_p <= 1'b0; inv_run <= 1'b0;
    end
  end
endmodule
