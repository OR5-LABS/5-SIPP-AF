// af2_mem_tlb.sv - small fully associative TLB (I or D side), 4 KB / 2 MB / 1 GB pages.
// The lookup is combinational from registered inputs. At most one entry can match, because a
// fill removes every entry that overlaps the new one.
`include "af2_mem_pkg.sv"
module af2_mem_tlb import af2_mem_pkg::*; #(parameter int N = 8) (
  input  logic              clk, rst,
  input  logic              flush,                       // SFENCE.VMA, PMP change: drop everything
  input  logic [ASID_W-1:0] asid,
  input  logic              bare_n,                      // value of bare in the next cycle
  input  logic [26:0]       vpn,
  input  logic [1:0]        priv,
  input  logic              sum, mxr,
  input  logic              is_x, is_ld, is_w, need_r,   // is_ld: load or LR; need_r: AMO too
  output logic              ok,                          // translation present and access allowed
  output logic              hit, pf, af,
  output logic              wok,                         // a store would be allowed too
  output logic [PPN_W-1:0]  ppn,
  input  logic              drop,                        // forget the entry that matched in the last cycle (page fault)
  input  logic              fill,
  input  tlb_entry_t        fe
);
  localparam int LW = $clog2(N);
  tlb_entry_t   e [N];
  logic [N-1:0] v, cand, m, m_q, wokv, okv, pfv, afv, ovl;
  logic [LW-1:0] rr, slot;

  always_comb for (int i = 0; i < N; i++) begin
    m[i]   = cand[i] &&
             (e[i].vpn[26:18] == vpn[26:18]) &&
             (e[i].lvl == 2'd2 || e[i].vpn[17:9] == vpn[17:9]) &&
             (e[i].lvl != 2'd0 || e[i].vpn[8:0] == vpn[8:0]);
    pfv[i] = !e[i].bare && (!e[i].a || (is_w && !e[i].d) ||
             (priv == M_U && !e[i].u) || (priv == M_S && e[i].u && (is_x || !sum)) ||
             (is_x && !e[i].x) || (is_w && !e[i].w) || (is_ld && !(e[i].r || (mxr && e[i].x))));
    afv[i] = e[i].pa_bad || (|({is_x, is_w, need_r} & ~(priv == M_M ? e[i].pm : e[i].ps)));
    okv[i] = m[i] && !pfv[i] && !afv[i];
    wokv[i] = okv[i] && (e[i].bare || (e[i].w && e[i].d)) && (priv == M_M ? e[i].pm[1] : e[i].ps[1]);
  end
  assign hit = |m;
  assign pf  = |(m & pfv);
  assign af  = |(m & ~pfv & afv);
  assign ok  = |okv;
  assign wok = |wokv;

  logic [PPN_W-1:0] o; logic m1, m2;
  always_comb begin
    o = '0; m1 = 1'b0; m2 = 1'b0;
    for (int i = 0; i < N; i++) begin
      o  |= {PPN_W{m[i]}} & e[i].ppn;
      m1 |= m[i] && (e[i].lvl != 2'd0);
      m2 |= m[i] && (e[i].lvl == 2'd2);
    end
  end
  assign ppn = o | {{(PPN_W-18){1'b0}}, vpn[17:9] & {9{m2}}, vpn[8:0] & {9{m1}}};

  // fill: first free entry, else round robin
  always_comb begin
    slot = rr;
    for (int i = N-1; i >= 0; i--) if (!v[i]) slot = LW'(i);
    for (int i = 0; i < N; i++)
      ovl[i] = (e[i].vpn[26:18] == fe.vpn[26:18]) &&
               (e[i].lvl == 2'd2 || fe.lvl == 2'd2 || e[i].vpn[17:9] == fe.vpn[17:9]) &&
               (e[i].lvl != 2'd0 || fe.lvl != 2'd0 || e[i].vpn[8:0] == fe.vpn[8:0]);
  end
  always_ff @(posedge clk) begin
    // entries that can match in the next cycle: valid, same mode, same ASID
    for (int i = 0; i < N; i++) cand[i] <= v[i] && (e[i].bare == bare_n) && (bare_n || e[i].g || (e[i].asid == asid));
    m_q <= m;
    if (drop) v <= v & ~m_q;
    if (fill) begin
      v       <= v & ~ovl;
      v[slot] <= 1'b1;
      e[slot] <= fe;
      rr      <= rr + 1'b1;
    end
    if (rst || flush) v <= '0;
    if (rst || flush || fill || drop) cand <= '0;            // the walk or the replay takes longer than this
    if (rst) rr <= '0;
  end
endmodule
