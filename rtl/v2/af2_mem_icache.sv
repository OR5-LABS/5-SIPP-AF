// af2_mem_icache.sv - L1 instruction cache: 16 KB, 4 ways, 64-byte lines, virtually indexed,
// physically tagged, with I-TLB. Same timing as the D-cache: RAMs read with if_va, if_valid in the
// next cycle if the virtual tag matches, else one cycle later from the TLB and the physical tags. A result is held until the next if_req. A new request replaces the old one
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
  input  logic              ctx_new,             // satp changed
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
  typedef enum logic [2:0] { INIT, RUN, CHK, REPLAY, MISS, REFILL, DRAIN, U_RD } st_e;
  st_e st;
  logic        q_v, q_walk, q_sign, q_trans, look;
  logic [38:2] q_va;
  logic [1:0]  q_priv;
  wire         drop = if_req || if_flush;         // the outstanding access is not wanted any more
  always_ff @(posedge clk) if (if_req) begin
    q_va <= if_va[38:2]; q_sign <= if_sign; q_trans <= trans_on && (priv != M_M); q_priv <= priv;
  end

  logic tok, thit, tpf, taf, t_ok, t_hit, t_pf;
  wire  chk = (st == CHK);
  logic [PPN_W-1:0] ppn;
  af2_mem_tlb #(.N(TLB_N)) u_tlb (.clk, .rst, .flush(tlb_flush), .asid, .vpn(q_va[38:12]), .bare_n(if_req ? !(trans_on && (priv != M_M)) : !q_trans),
    .priv(q_priv), .sum(1'b0), .mxr(1'b0), .is_x(1'b1), .is_ld(1'b0), .is_w(1'b0), .need_r(1'b0),
    .ok(tok), .hit(thit), .pf(tpf), .af(taf), .wok(), .ppn, .drop(chk && t_pf),
    .fill(w_fill), .fe(w_fe));
  wire q_badva = q_trans ? (q_sign != q_va[38]) : q_sign;
  assign w_vpn = q_va[38:12]; assign w_bare = !q_trans;
  assign w_req = q_walk;                         // a redirect is seen one cycle later: the walk is abandoned then

  logic [8:0]  ra, ra_q, wa;
  logic [63:0] rd [4], wd;
  logic [3:0]  wway, hit, vh, vic, sel_q;
  logic        wv;
  logic [19:0] tag [4];
  logic [2:0]  plru, m_plru, pl_wd;
  logic        pl_we;
  logic [5:0]  pl_wa;
  logic [PA_W-1:2] m_pa;
  logic [5:0]  m_idx;
  logic [2:0]  rcnt, beats;
  logic        m_own, m_err, inv_p, inv_run;

  assign ra = (st == RUN || st == CHK) ? if_va[11:3] : q_va[11:3];    // registered state only
  wire   vt_on;
  wire   fast = look && vt_on && (|vh);
  wire   ren  = !look || fast;                                       // keep the data for CHK
  always_ff @(posedge clk) if (ren) ra_q <= ra;
  af2_mem_vtag u_vt (.clk, .rst, .flush(tlb_flush || ctx_new || inv_run), .en(ren), .ra(ra[8:3]), .key({q_sign, q_trans, q_priv, q_va[38:12]}), .need_w(1'b0),
    .hit(vh), .on(vt_on), .look, .set(chit), .set_way(hit), .set_wok(1'b0), .clr(rl), .clr_way(sel_q), .idx(m_idx));
  wire rl   = (st == REFILL) && r_v && (&beats);
  wire rerr = m_err || r_err;
  for (genvar w = 0; w < 4; w++) begin : g_way
    af2_mem_bram u_d (.clk, .en(ren), .ra, .rd(rd[w]), .we({8{wv && wway[w]}}), .wa, .wd);
    af2_mem_lram #(.W(20)) u_t (.clk, .ra(m_idx), .rd(tag[w]), .we((rl && sel_q[w]) || (st == INIT)),
                                .wa(m_idx), .wd({rl && !rerr, m_pa[30:12]}));
    assign hit[w] = (tag[w] == {1'b1, m_pa[30:12]});
  end
  af2_mem_lram #(.W(3)) u_p (.clk, .ra(ra_q[8:3]), .rd(plru), .we(pl_we), .wa(pl_wa), .wd(pl_wd));
  assign vic = m_plru[0] ? (m_plru[2] ? 4'b1000 : 4'b0100) : (m_plru[1] ? 4'b0010 : 4'b0001);
  function automatic logic [2:0] touch(input logic [2:0] p, input logic [3:0] w);
    touch = {(|w[3:2]) ? w[2] : p[2], (|w[1:0]) ? w[0] : p[1], |w[1:0]};
  endfunction

  wire         main = m_pa[PA_W-1];                                 // in CHK
  wire         any  = |hit;
  wire         tgood = t_ok && !q_badva;
  wire         chit = chk && tgood && main && any;
  wire         good = fast || chit;
  logic        ret_v; logic [1:0] ret_f; logic [31:0] hold;
  logic [31:0] rw;
  // The virtual tag hit is the last signal to arrive: it meets words that are already selected and gated, and
  // the slow sources (physical tag hit, hold) are combined before it.
  always_comb begin
    logic [31:0] ws [4]; logic [31:0] slow;
    slow = hold & {32{!look && !chk}};
    for (int w = 0; w < 4; w++) begin
      ws[w] = q_va[2] ? rd[w][63:32] : rd[w][31:0];
      slow |= ws[w] & {32{hit[w] && chk}};
    end
    rw = slow;
    for (int w = 0; w < 4; w++) rw |= ws[w] & {32{look && vt_on}} & {32{vh[w]}};
  end
  assign if_valid = good || ret_v;
  assign if_rdata = rw;
  assign if_fault = ret_v ? ret_f : F_NONE;
  assign ar_a     = ar_line ? {m_pa[PA_W-1:3], 3'd0} : {m_pa, 2'd0};
  assign r_rdy    = (st == REFILL) || (st == U_RD);
  assign inv_done = inv_run && (st == INIT) && (&m_idx);
  wire   own      = m_own && !drop;

  always_ff @(posedge clk) begin
    look <= 1'b0; pl_we <= 1'b0;
    wv <= (st == REFILL) && r_v; wway <= sel_q; wa <= {m_idx, rcnt}; wd <= r_d;
    if (inv_req) inv_p <= 1'b1;
    if (look || chk) hold <= rw;
    if (good) begin ret_v <= 1'b1; ret_f <= F_NONE; q_v <= 1'b0; end
    if (look) begin
      m_pa <= {ppn, q_va[11:2]}; m_idx <= ra_q[8:3]; m_plru <= plru;
      t_ok <= tok; t_hit <= thit; t_pf <= tpf;
      pl_we <= fast; pl_wa <= ra_q[8:3]; pl_wd <= touch(plru, vh);
    end
    if (chk) begin
      sel_q <= vic;
      pl_we <= chit; pl_wa <= m_idx; pl_wd <= touch(m_plru, hit);
    end
    case (st)
      INIT: begin m_idx <= m_idx + 1'b1; if (&m_idx) begin st <= RUN; inv_run <= 1'b0; end end
      RUN: if (look) begin
        look <= if_req && fast;                                      // without fast the RAMs did not read if_va
        if (!drop && !fast) st <= CHK;
      end else if (if_req) look <= 1'b1;
      else begin
        if (inv_p && !wv) begin inv_p <= 1'b0; inv_run <= 1'b1; m_idx <= '0; st <= INIT; end
        else if (q_v && !q_walk) st <= REPLAY;
      end
      CHK: if (drop || chit) begin st <= RUN; look <= if_req; end
      else if (!q_badva && !t_hit) begin q_walk <= 1'b1; st <= RUN; end
      else if (!tgood || (!main && m_pa[31:12] >= UNC_END[31:12])) begin
        ret_v <= 1'b1; ret_f <= ((q_badva && q_trans) || (t_pf && !q_badva)) ? F_PAGE : F_ACCESS; q_v <= 1'b0; st <= RUN;
      end else begin
        m_own <= 1'b1; st <= main ? MISS : U_RD; ar_v <= 1'b1; ar_line <= main;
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
          st <= DRAIN; m_own <= 1'b0;
        end
      end
      DRAIN: st <= (q_v && !drop) ? REPLAY : RUN;                    // the last beat goes into the RAM now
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
      wv <= 1'b0; inv_p <= 1'b0; inv_run <= 1'b0;
    end
  end
endmodule
