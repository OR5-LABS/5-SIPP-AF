// af2_mem_dcache.sv - L1 data cache: 16 KB, 4 ways, 64-byte lines, virtually indexed, physically
// tagged, write-back, write-allocate, with D-TLB, atomics, uncached accesses and page-table reads.
//
// Timing. The data RAMs and the virtual tags (af2_mem_vtag) are read with the EX address (dm_va). In the
// next cycle a load or store whose virtual tag matches is answered: nothing but one compare and the way
// select. In the same cycle the TLB looks up the page; without a match the state CHK uses its registered
// result and the physical tags one cycle later, and enters the virtual tag.
// The RAM address is selected by registered state only, never by a hit.
// A store hit goes to a one-entry buffer (s0) at the end of its data phase, unless it is killed,
// and from there to the RAM in the next cycle. Reads forward from s0 and from the write of the
// previous cycle (s1).
//   load, store hit: dm_valid in the first data cycle; one more if the virtual tag does not match.
//   LR: one more; SC, AMO: two more; store across a doubleword: two more, load: four more; faults: two more.
// Refills start with the wanted doubleword; a plain load gets it at once.
`include "af2_mem_pkg.sv"
module af2_mem_dcache import af2_mem_pkg::*; #(parameter int TLB_N = 8) (
  input  logic              clk, rst,
  // core
  input  logic              dm_req,
  input  logic [38:0]       dm_va,
  input  logic              dm_sign,
  input  logic [2:0]        dm_op,
  input  logic [4:0]        dm_amo,
  input  logic [1:0]        dm_size,
  input  logic [63:0]       dm_wdata,
  input  logic [7:0]        dm_be,
  input  logic              dm_kill,
  output logic              dm_valid,
  output logic [63:0]       dm_rdata,
  output logic [1:0]        dm_fault,
  output logic              dm_sc_fail,
  input  logic              trans_on,            // satp selects Sv39
  input  logic [ASID_W-1:0] asid,
  input  logic [1:0]        priv,
  input  logic              sum, mxr,
  // maintenance
  input  logic              tlb_flush,
  input  logic              ctx_new,             // satp, SUM or MXR changed
  input  logic              clean_req,           // pulse: write back every dirty line
  output logic              clean_done,          // pulse, the memory has everything
  // walker
  output logic              w_req,
  output logic [26:0]       w_vpn,
  output logic              w_bare,
  input  logic              w_done, w_fill,
  input  logic [1:0]        w_fault,
  input  tlb_entry_t        w_fe,
  input  logic              pt_req,
  input  logic [PA_W-1:0]   pt_pa,
  output logic              pt_ack, pt_err,
  output logic [63:0]       pt_data,
  // AXI4 side (one read and one write outstanding)
  output logic              ar_v,
  output logic [PA_W-1:0]   ar_a,
  output logic              ar_line,             // 1: 8-beat wrapping burst, 0: one beat
  output logic [1:0]        ar_size,
  input  logic              ar_rdy,
  input  logic              r_v, r_err,
  input  logic [63:0]       r_d,
  output logic              r_rdy,
  output logic              aw_v,
  output logic [PA_W-1:0]   aw_a,
  output logic              aw_line,
  output logic [1:0]        aw_size,
  input  logic              aw_rdy,
  output logic              wr_v, wr_last,
  output logic [63:0]       wr_d,
  output logic [7:0]        wr_s,
  input  logic              wr_rdy,
  input  logic              b_v, b_err
);
  typedef enum logic [4:0] { INIT, RUN, CHK, REPLAY, MISS, COPY, REFILL, AMO, X_RD, X_LD, X_S1, X_S2,
                             U_RD, U_WR, SW_A, SW_B, SW_E } st_e;
  st_e st;

  // ---- the access of the core -------------------------------------------------------------
  logic        q_v, q_walk, q_sign, q_trans, q_sum, q_mxr, q_cross, q_fast, q_vt, q_mis;
  logic [38:0] q_va;
  logic [2:0]  q_op;
  logic [4:0]  q_amo;
  logic [1:0]  q_size, q_priv;
  logic [63:0] q_wd;
  logic [7:0]  q_be;
  logic        pt;                               // the engine works for the walker
  logic [PA_W-1:3] pt_a;
  wire  [3:0]  end_b = {1'b0, dm_va[2:0]} + (4'd1 << dm_size);
  wire         crs   = end_b > 4'd8;
  wire         trans = trans_on && (priv != M_M);
  always_ff @(posedge clk) if (dm_req) begin
    q_va <= dm_va; q_sign <= dm_sign; q_op <= dm_op; q_amo <= dm_amo; q_size <= dm_size; q_wd <= dm_wdata; q_be <= dm_be;
    q_trans <= trans; q_priv <= priv; q_sum <= sum; q_mxr <= mxr; q_cross <= crs;
    q_fast <= !crs && (dm_op == OP_LOAD || dm_op == OP_STORE || dm_op == OP_LR);
    q_vt   <= !crs && (dm_op == OP_LOAD || dm_op == OP_STORE);  // may use the virtual tag
    q_mis  <= |(dm_va[2:0] & {dm_size == 2'd3, dm_size[1], |dm_size});
  end
  wire q_ld = (q_op == OP_LOAD) || (q_op == OP_LR), q_st = !q_ld;
  wire q_at = (q_op != OP_LOAD) && (q_op != OP_STORE);

  // ---- translation --------------------------------------------------------------------------
  logic tok, thit, tpf, taf, twok, tdrop, look;
  logic t_ok, t_hit, t_pf, t_wok;                // registered for CHK
  logic [PPN_W-1:0] ppn;
  af2_mem_tlb #(.N(TLB_N)) u_tlb (.clk, .rst, .flush(tlb_flush), .asid, .vpn(q_va[38:12]), .bare_n(dm_req ? !trans : !q_trans),
    .priv(q_priv), .sum(q_sum), .mxr(q_mxr), .is_x(1'b0), .is_ld(q_ld), .is_w(q_st), .need_r(q_ld || q_op == OP_AMO),
    .ok(tok), .hit(thit), .pf(tpf), .af(taf), .wok(twok), .ppn, .drop(tdrop),
    .fill(w_fill), .fe(w_fe));
  wire q_badva = q_trans ? (q_sign != q_va[38]) : q_sign;       // not canonical
  assign w_vpn = q_va[38:12]; assign w_bare = !q_trans;
  assign w_req = q_walk;                         // a kill is seen one cycle later: the walk is abandoned then

  // ---- arrays ---------------------------------------------------------------------------------
  typedef struct packed { logic [3:0] way; logic [8:0] a; logic [7:0] be; logic [63:0] d; } sbuf_t;
  logic        s0_v, s0_st, s1_v;                // s0_st: a store, not a refill beat
  logic [7:0]  m_be;
  sbuf_t       s0, s1;
  logic [8:0]  ra, ra_int, ra_q;
  logic [63:0] rd [4];
  logic [3:0]  sel_q;                            // way in work: hit way, or the victim
  logic [PA_W-1:0] m_pa;                         // physical address in work
  logic [2:0]  m_plru;
  logic [18:0] m_vtag;
  logic [5:0]  m_idx;
  logic [19:0] tag [4];                          // {valid, PA[30:12]}; PA[31] is 1 in main memory
  logic [3:0]  hit, vh, dirty, vic;
  logic [2:0]  plru;
  logic        tag_we, dirty_we, pl_we;
  logic [3:0]  tag_way, dirty_way;
  logic [19:0] tag_wd;
  logic        dirty_wd;
  logic [5:0]  dirty_wa, pl_wa;
  logic [2:0]  pl_wd;
  logic [2:0]  cnt;

  wire chk    = (st == CHK);
  wire fast;
  wire ren    = !look || fast;                    // keep the data for CHK
  wire a_core = ((st == RUN || st == CHK) && !pt) || (st == AMO);
  assign ra = a_core ? dm_va[11:3] : ra_int;
  always_ff @(posedge clk) if (ren) ra_q <= ra;
  for (genvar w = 0; w < 4; w++) begin : g_way
    af2_mem_bram u_d (.clk, .en(ren), .ra, .rd(rd[w]), .we({8{s0_v && s0.way[w]}} & s0.be), .wa(s0.a), .wd(s0.d));
    af2_mem_lram #(.W(20)) u_t (.clk, .ra(m_idx), .rd(tag[w]), .we(tag_we && tag_way[w]), .wa(m_idx), .wd(tag_wd));
    af2_mem_lram #(.W(1)) u_m (.clk, .ra(m_idx), .rd(dirty[w]), .we(dirty_we && dirty_way[w]), .wa(dirty_wa), .wd(dirty_wd));
    assign hit[w] = (tag[w] == {1'b1, m_pa[30:12]});
  end
  af2_mem_lram #(.W(3)) u_p (.clk, .ra(ra_q[8:3]), .rd(plru), .we(pl_we), .wa(pl_wa), .wd(pl_wd));
  // tree replacement: plru[0] = 1: ways 2,3 are older; plru[1], plru[2]: older way in each pair
  assign vic = m_plru[0] ? (m_plru[2] ? 4'b1000 : 4'b0100) : (m_plru[1] ? 4'b0010 : 4'b0001);
  function automatic logic [2:0] touch(input logic [2:0] p, input logic [3:0] w);
    touch = {(|w[3:2]) ? w[2] : p[2], (|w[1:0]) ? w[0] : p[1], |w[1:0]};
  endfunction

  logic [63:0] old;                              // slow results: AMO, crossing, first refill beat, uncached

  // ---- hit path ---------------------------------------------------------------------------------
  wire       main  = m_pa[PA_W-1];                                 // in CHK
  wire       any   = |hit;
  wire       tgood = pt || (t_ok && !q_badva);
  wire       chit  = chk && tgood && main && any;                  // physical tag hit with permission
  wire       cfast = chit && !pt && q_fast;
  // Forwarding is decided per way before the hit is known. If s0 and s1 hold the same doubleword address in
  // different ways, the fast path is not used.
  wire       a0    = s0_v && (s0.a == ra_q), a1 = s1_v && (s1.a == ra_q);
  wire       fconf = a0 && a1 && (s0.way != s1.way);
  wire       vt_on;
  assign     fast  = look && vt_on && !pt && q_vt && !fconf && (|vh);
  af2_mem_vtag u_vt (.clk, .rst, .flush(tlb_flush || ctx_new), .en(ren), .ra(ra[8:3]), .key({q_sign, q_trans, q_priv, q_va[38:12]}), .need_w(q_st),
    .hit(vh), .on(vt_on), .look, .set(chit && !pt), .set_way(hit), .set_wok(t_wok), .clr(rl), .clr_way(sel_q), .idx(m_idx));
  wire [3:0] fway  = a0 ? s0.way : s1.way;
  // way select: the hit is the last signal to arrive, everything else is prepared from registers
  wire       lk    = look && vt_on;
  wire       gold  = !look && !chk && (st != COPY) && (st != X_LD);  // dm_rdata comes from old
  wire [3:0] nsel  = (look || gold) ? 4'd0 : chk ? hit : sel_q;
  wire [3:0] rsel  = (vh & {4{lk}}) | nsel;
  wire       fhit  = |(rsel & fway) && (a0 || a1);                   // for the coverage counters only
  logic [63:0] rdat;
  always_comb for (int b = 0; b < 8; b++) begin
    logic fb0, fb; logic [7:0] fd, md;
    fb0 = a0 && s0.be[b]; fb = fb0 || (a1 && s1.be[b]);
    fd  = fb0 ? s0.d[8*b +: 8] : s1.d[8*b +: 8];
    rdat[8*b +: 8] = old[8*b +: 8] & {8{gold}};
    for (int w = 0; w < 4; w++) begin
      md = (fb && fway[w]) ? fd : rd[w][8*b +: 8];
      rdat[8*b +: 8] |= md & {8{rsel[w]}};
    end
  end
  logic        ret_v;
  logic [1:0]  ret_f;
  logic        rs_v;                             // reservation, on the physical line
  logic [PA_W-1:6] rs_a;
  wire         rs_ok = rs_v && (rs_a == m_pa[PA_W-1:6]);
  assign dm_valid   = fast || cfast || ret_v || (st == AMO) || (st == X_S1);
  assign dm_rdata   = rdat;
  assign dm_fault   = ret_v ? ret_f : F_NONE;
  assign dm_sc_fail = (st == AMO) && (q_op == OP_SC) && !rs_ok;
  assign tdrop      = chk && !pt && t_pf;

  // ---- atomic operation ---------------------------------------------------------------------------
  wire         aw64 = q_size[0];
  wire  [63:0] a_x  = aw64 ? old  : m_pa[2] ? {{32{old[63]}}, old[63:32]}   : {{32{old[31]}}, old[31:0]};
  wire  [63:0] a_y  = aw64 ? q_wd : m_pa[2] ? {{32{q_wd[63]}}, q_wd[63:32]} : {{32{q_wd[31]}}, q_wd[31:0]};
  wire         a_lt = (a_x[63] != a_y[63]) ? (q_amo[3] ? a_y[63] : a_x[63]) : (a_x[62:0] < a_y[62:0]);
  logic [63:0] a_r;
  always_comb case ((q_op == OP_SC) ? 3'd0 : q_amo[4:2])
    3'd0:    a_r = (q_amo[0] || q_op == OP_SC) ? a_y : a_x + a_y;   // swap, SC; add
    3'd1:    a_r = a_x ^ a_y;
    3'd2:    a_r = a_x | a_y;
    3'd3:    a_r = a_x & a_y;
    3'd4, 3'd6: a_r = a_lt ? a_x : a_y;                             // min, minu
    default: a_r = a_lt ? a_y : a_x;                               // max, maxu
  endcase
  wire [63:0] a_w = aw64 ? a_r : {2{a_r[31:0]}};

  // ---- write engine: victim buffer (one line) and uncached stores -----------------------------------
  logic        wbusy, wunc, wstart, cp_v;
  logic [2:0]  wcnt, cp_a;
  logic [63:0] vbuf_q;
  logic [18:0] wb_tag; logic [5:0] wb_idx;
  af2_mem_lram #(.W(64), .AW(3)) u_vb (.clk, .ra(wcnt), .rd(vbuf_q), .we(cp_v), .wa(cp_a), .wd(rdat));
  assign wr_d = wunc ? q_wd : vbuf_q; assign wr_s = wunc ? q_be : 8'hFF;
  assign wr_last = wunc || (wcnt == 3'd7);
  assign aw_line = !wunc; assign aw_size = wunc ? q_size : 2'd3;
  assign aw_a = wunc ? m_pa : {1'b1, wb_tag, wb_idx, 6'd0};
  assign wstart = (st == COPY) && cp_v && (cp_a == 3'd7);
  wire   ustart = (st == U_WR) && !wbusy;

  assign pt_data = old;

  // ---- refill -----------------------------------------------------------------------------------------
  logic        m_own, m_err, sweep, clean_p;
  logic [2:0]  rcnt; logic [3:0] beats;
  assign ar_a = ar_line ? {m_pa[PA_W-1:3], 3'd0} : m_pa; assign ar_size = ar_line ? 2'd3 : q_size;
  assign r_rdy = (st == REFILL) || (st == U_RD);
  wire         rf   = (st == REFILL) && r_v;
  wire         rl   = rf && (beats == 4'd7);
  wire         own  = m_own && !dm_kill;
  wire         rerr = m_err || r_err;

  always_comb begin
    case (st)
      REPLAY:  ra_int = pt ? pt_a[11:3] : q_va[11:3];
      X_RD:    ra_int = m_pa[11:3] + 9'd1;                         // never leaves the line
      COPY:    ra_int = {m_idx, cnt};
      default: ra_int = {m_idx, 3'd0};
    endcase
    tag_we = rl || (st == INIT); tag_way = (st == INIT) ? 4'hF : sel_q;
    tag_wd = {rl && !rerr, m_pa[30:12]};
    // dirty: set by the store buffer, cleared by a refill, the reset and the sweep
    dirty_we  = (s0_v && s0_st) || (st == INIT) || (st == REFILL) || (st == SW_E);
    dirty_way = (st == INIT) ? 4'hF : (st == REFILL || st == SW_E) ? sel_q : s0.way;
    dirty_wa  = (st == INIT || st == REFILL || st == SW_E) ? m_idx : s0.a[8:3];
    dirty_wd  = !(st == INIT || st == REFILL || st == SW_E);
  end
  wire [3:0] fdirty = dirty[0] ? 4'b0001 : dirty[1] ? 4'b0010 : dirty[2] ? 4'b0100 : 4'b1000;
  wire [3:0] pick   = (st == SW_B) ? fdirty : vic;
  assign clean_done = (st == SW_A) && (cnt == 3'd1) && !wbusy;     // reached with cnt = 1 only at the end

  always_ff @(posedge clk) begin
    s0_v <= 1'b0; s1_v <= s0_v; s1 <= s0; ret_v <= 1'b0; pt_ack <= 1'b0; pl_we <= 1'b0; look <= 1'b0;
    if (dm_kill) begin q_v <= 1'b0; q_walk <= 1'b0; m_own <= 1'b0; end
    if (clean_req) clean_p <= 1'b1;
    if (!pt) pt_a <= pt_pa[PA_W-1:3];
    if (chk || st == X_LD) for (int b = 0; b < 8; b++)
      if (st != X_LD || 3'(b) < m_pa[2:0]) old[8*b +: 8] <= rdat[8*b +: 8];
    if (look) begin
      m_pa   <= pt ? {pt_a, 3'd0} : {ppn, q_va[11:0]};
      t_ok   <= tok; t_hit <= thit; t_pf <= tpf; t_wok <= twok;
      m_idx  <= ra_q[8:3]; m_plru <= plru;
      pl_we  <= fast; pl_wa <= ra_q[8:3]; pl_wd <= touch(plru, vh);
    end
    if (chk) begin
      sel_q  <= any ? hit : vic;
      pl_we  <= chit; pl_wa <= m_idx; pl_wd <= touch(m_plru, hit);
    end
    if (chk || st == SW_B) begin
      m_vtag <= '0;
      for (int w = 0; w < 4; w++) if (pick[w]) m_vtag <= tag[w][18:0];
    end

    // store buffer input: data by state, valid below
    s0_st  <= (st != REFILL);
    s0.way <= (look || chk) ? rsel : sel_q;
    s0.a   <= (look || chk) ? ra_q : (st == REFILL) ? {m_idx, rcnt} : (st == X_S2) ? m_pa[11:3] + 9'd1 : m_pa[11:3];
    s0.d   <= (st == REFILL) ? r_d : (st == AMO) ? a_w : (st == X_S2) ? s0.d : q_wd;
    for (int b = 0; b < 8; b++)
      s0.be[b] <= (st == REFILL) ? 1'b1 : (st == X_S1) ? (q_be[b] && 3'(b) >= m_pa[2:0]) : (st == X_S2) ? (m_be[b] && 3'(b) < m_pa[2:0]) : q_be[b];

    case (st)
      INIT: begin m_idx <= m_idx + 1'b1; if (&m_idx) st <= RUN; end
      RUN: if (look) begin
        if (!pt && (dm_kill || fast)) begin
          q_v <= 1'b0; look <= dm_req && fast;                     // without fast the RAMs did not read dm_va
          s0_v <= fast && !dm_kill && q_op == OP_STORE;
        end else if (a1) st <= REPLAY;           // s1 is needed and gone in CHK
        else st <= CHK;
      // these do not look at dm_req (it depends on the hit); a request in the same cycle waits in q
      end else if (pt_req && !pt_ack && (q_walk || !q_v)) begin pt <= 1'b1; st <= REPLAY; end
      else if (q_v && !q_walk) st <= REPLAY;
      else if (clean_p && !q_v && !s0_v) begin clean_p <= 1'b0; sweep <= 1'b1; m_idx <= '0; cnt <= '0; st <= SW_A; end
      else look <= dm_req;
      CHK: if (pt) begin
        if (any) begin pt_ack <= 1'b1; pt_err <= 1'b0; pt <= 1'b0; st <= (q_v && !q_walk && !dm_kill) ? REPLAY : RUN; end
        else begin m_own <= 1'b0; st <= MISS; end
      end else if (dm_kill || cfast) begin
        q_v <= 1'b0; look <= dm_req; st <= RUN;
        s0_v <= cfast && !dm_kill && q_op == OP_STORE;
        if (cfast && !dm_kill && q_op == OP_LR) begin rs_v <= 1'b1; rs_a <= m_pa[PA_W-1:6]; end
      end else if (!q_badva && !t_hit) begin q_walk <= 1'b1; st <= RUN; end
      else if (!tgood || (!main && (q_at || q_mis))) begin
        ret_v <= 1'b1; ret_f <= ((q_badva && q_trans) || (t_pf && !q_badva)) ? F_PAGE : F_ACCESS; q_v <= 1'b0; st <= RUN;
      end else if (!main) begin
        m_own <= 1'b1; st <= (q_op == OP_STORE) ? U_WR : U_RD; ar_v <= (q_op == OP_LOAD); ar_line <= 1'b0;
      end else if (!any) begin
        m_own <= 1'b1; st <= MISS;
      end else st <= q_at ? AMO : q_st ? X_S1 : X_RD;
      REPLAY: begin st <= RUN; look <= pt || (q_v && !dm_kill && !dm_req); end
      MISS: begin                                                 // the previous victim must be in memory
        cnt <= '0; beats <= '0; m_err <= 1'b0; rcnt <= m_pa[5:3];
        if (!wbusy) begin ar_v <= 1'b1; ar_line <= 1'b1; st <= (|(dirty & sel_q)) ? COPY : REFILL; end
      end
      COPY: begin                                                 // victim line to the buffer
        cnt <= cnt + 1'b1;
        if (wstart) st <= sweep ? SW_E : REFILL;
      end
      REFILL: if (r_v) begin
        s0_v <= 1'b1; rcnt <= rcnt + 1'b1; beats <= beats + 1'b1; m_err <= rerr;
        if (beats == 4'd0 && own && !r_err && q_op == OP_LOAD && !q_cross) begin
          ret_v <= 1'b1; ret_f <= F_NONE; old <= r_d; q_v <= 1'b0; m_own <= 1'b0;
        end
        if (rl) begin
          pl_we <= 1'b1; pl_wa <= m_idx; pl_wd <= touch(m_plru, sel_q);
          st <= RUN;
          if (!rerr) begin if (pt || (q_v && !dm_kill)) st <= REPLAY; end
          else if (pt) begin pt_ack <= 1'b1; pt_err <= 1'b1; pt <= 1'b0; end
          else if (own) begin ret_v <= 1'b1; ret_f <= F_ACCESS; q_v <= 1'b0; end
          m_own <= 1'b0;
        end
      end
      AMO: begin
        st <= RUN; look <= dm_req; q_v <= 1'b0;
        if (!dm_kill) begin
          s0_v <= (q_op == OP_AMO) || rs_ok;
          if (q_op == OP_SC) rs_v <= 1'b0;
        end
      end
      X_RD: st <= dm_kill ? RUN : X_LD;
      X_LD: begin st <= RUN; if (!dm_kill) begin ret_v <= 1'b1; ret_f <= F_NONE; q_v <= 1'b0; end end
      X_S1: begin q_v <= 1'b0; s0_v <= !dm_kill; m_be <= q_be; st <= dm_kill ? RUN : X_S2; end
      X_S2: begin s0_v <= 1'b1; st <= (q_v && !dm_kill) ? REPLAY : RUN; end
      U_RD: if (r_v) begin
        st <= RUN; m_own <= 1'b0; old <= r_d;
        if (own) begin ret_v <= 1'b1; ret_f <= r_err ? F_ACCESS : F_NONE; q_v <= 1'b0; end
      end
      U_WR: if (b_v && wunc) begin
        st <= RUN; m_own <= 1'b0;
        if (own) begin ret_v <= 1'b1; ret_f <= b_err ? F_ACCESS : F_NONE; q_v <= 1'b0; end
      end
      SW_A: begin                                                 // sweep: tags of the set are read
        if (cnt == 3'd1) begin if (!wbusy) begin sweep <= 1'b0; cnt <= '0; st <= RUN; end end
        else st <= SW_B;
      end
      SW_B: begin
        cnt <= '0;
        if (dirty == 4'd0) begin
          m_idx <= m_idx + 1'b1; st <= SW_A; if (&m_idx) cnt <= 3'd1;
        end else if (!wbusy) begin sel_q <= fdirty; st <= COPY; end
      end
      default: begin cnt <= '0; st <= SW_A; end                    // SW_E: the line is clean now
    endcase

    if (ar_v && ar_rdy) ar_v <= 1'b0;
    if (w_done) begin
      q_walk <= 1'b0;
      if (w_fault != F_NONE && q_walk && !dm_kill) begin ret_v <= 1'b1; ret_f <= w_fault; q_v <= 1'b0; end
    end
    if (dm_req) q_v <= 1'b1;
    if (dm_kill) ret_v <= 1'b0;

    // write engine
    cp_v <= (st == COPY) && !wstart; cp_a <= cnt;
    if (wstart) begin wbusy <= 1'b1; wunc <= 1'b0; aw_v <= 1'b1; wr_v <= 1'b1; wcnt <= '0; wb_tag <= m_vtag; wb_idx <= m_idx; end
    if (ustart) begin wbusy <= 1'b1; wunc <= 1'b1; aw_v <= 1'b1; wr_v <= 1'b1; wcnt <= '0; end
    if (aw_v && aw_rdy) aw_v <= 1'b0;
    if (wr_v && wr_rdy) begin wcnt <= wcnt + 1'b1; if (wr_last) wr_v <= 1'b0; end
    if (b_v) begin wbusy <= 1'b0; wunc <= 1'b0; end

    if (rst) begin
      st <= INIT; m_idx <= '0; q_v <= 1'b0; q_walk <= 1'b0; look <= 1'b0; pt <= 1'b0; ret_v <= 1'b0; rs_v <= 1'b0; pt_ack <= 1'b0;
      s0_v <= 1'b0; s1_v <= 1'b0; ar_v <= 1'b0; aw_v <= 1'b0; wr_v <= 1'b0; wbusy <= 1'b0; wunc <= 1'b0; cp_v <= 1'b0;
      m_own <= 1'b0; sweep <= 1'b0; clean_p <= 1'b0; cnt <= '0;
    end
  end
endmodule
