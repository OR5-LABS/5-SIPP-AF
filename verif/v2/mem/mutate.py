#!/usr/bin/env python3
# mutate.py <rtl dir> <work dir> [seeds] [cycles] [first] [last] : bug injection. One fault at a time goes
# into a copy of the RTL; the random test must fail. Prints one line per fault; exit 1 if one is not found.
import subprocess, sys, os, shutil
rtl, work = sys.argv[1:3]; seeds = int((sys.argv[3:] or [40])[0]); cyc = (sys.argv[4:] or ['200000'])[0]
lo = int((sys.argv[5:] or [0])[0]); hi = int((sys.argv[6:] or [999])[0])
D, I, T, W, P, TOP, V = ['af2_mem_%s.sv' % x for x in ('dcache', 'icache', 'tlb', 'walker', 'pmp', 'top', 'vtag')]
M = [  # name, file, text (must occur once), replacement
 ('no forwarding from the store buffer', D, "wire       a0    = s0_v &&", "wire       a0    = 1'b0 &&"),
 ('no forwarding from the write of the last cycle', D, "a1 = s1_v &&", "a1 = 1'b0 &&"),
 ('store forwarding ignores the way', D, "fway  = a0 ? s0.way : s1.way;", "fway  = 4'hF;"),
 ('killed store is written', D, "s0_v <= fast && !dm_kill && q_op == OP_STORE", "s0_v <= fast && q_op == OP_STORE"),
 ('killed atomic is written', D, "        if (!dm_kill) begin\n          s0_v <= (q_op == OP_AMO)", "        if (1'b1) begin\n          s0_v <= (q_op == OP_AMO)"),
 ('killed crossing store is written', D, "s0_v <= !dm_kill; m_be", "s0_v <= 1'b1; m_be"),
 ('kill does not cancel the reply of a miss', D, "if (dm_kill) ret_v <= 1'b0;", ""),   # second place in X: either check alone is enough
 ('stores do not set the dirty bit', D, "dirty_we  = (s0_v && s0_st) || ", "dirty_we  = "),
 ('dirty bit kept after FENCE.I only', D, "|| (st == SW_E);\n", ";\n"),
 ('victim not written back', D, "(|(dirty & sel_q)) ? COPY : REFILL", "REFILL"),
 ('miss does not wait for the last write-back', D, "if (!wbusy) begin ar_v <= 1'b1; ar_line", "if (1'b1) begin ar_v <= 1'b1; ar_line"),
 ('SC ignores the reservation address', D, "rs_v && (rs_a == m_pa[PA_W-1:6])", "rs_v"),
 ('SC keeps the reservation', D, "if (q_op == OP_SC) rs_v <= 1'b0;", ""),
 ('killed LR sets the reservation', D, "if (cfast && !dm_kill && q_op == OP_LR)", "if (cfast && q_op == OP_LR)"),
 ('refill error ignored', D, "tag_wd = {rl && !rerr,", "tag_wd = {rl,"),
 ('uncached atomics allowed', D, "(!main && (q_at || q_mis))", "(!main && q_mis)"),
 ('minu and maxu compare signed', D, "(q_amo[3] ? a_y[63] : a_x[63])", "a_x[63]"),
 ('FENCE.I cleans only 63 sets', D, "st <= SW_A; if (&m_idx) cnt", "st <= SW_A; if (m_idx == 6'd62) cnt"),
 # not injected: need_r without AMO. It only matters for a PMP entry with W=1, R=0, which is reserved.
 ('atomics do not need write permission', D, ".is_w(q_st)", ".is_w(q_op == OP_STORE)"),
 ('sign bit not checked', D, "q_trans ? (q_sign != q_va[38]) : q_sign", "1'b0"),
 ('TLB ignores the ASID', T, "(bare_n || e[i].g || (e[i].asid == asid))", "1'b1"),
 ('TLB entry valid for bare and translated', T, "(e[i].bare == bare_n) && ", ""),
 ('S-mode may execute user pages', T, "(is_x || !sum)", "!(is_x || sum)"),
 ('MXR ignored', T, "(mxr && e[i].x)", "1'b0"),
 ('A bit ignored', T, "(!e[i].a || (is_w", "((is_w"),
 ('D bit ignored', T, "(is_w && !e[i].d)", "1'b0"),
 ('2 MB page part of a 1 GB page lost', T, "vpn[17:9] & {9{m2}}", "9'd0"),
 ('SFENCE.VMA and PMP writes do not flush', T, "if (rst || flush) v <= '0;\n    if (rst || flush || fill", "if (rst) v <= '0;\n    if (rst || fill"),
 ('overlapping entries stay', T, "wire  multi = |(m & (m - 1'b1));", "wire  multi = 1'b0;"),
 ('walk not stale after a flush', W, "if (flush) stale <= 1'b1;", ""),
 ('page-table read without PMP check', W, "if (!p_s[0]) begin", "if (1'b0) begin"),
 ('misaligned superpage accepted', W, "(leaf && misal)", "1'b0"),
 ('reserved PTE bits accepted', W, "|| (|pte[63:54])", ""),
 ('superpage not split at a PMP border', W, "if (p_uni) s <= FILL;", "if (1'b1) s <= FILL;"),
 ('bus error in a walk ignored', W, "if (rd_err) begin", "if (1'b0) begin"),
 ('abandoned walk reports its fault', W, "done_i <= !who_d && !gone; done_d <= who_d && !gone;", "done_i <= !who_d; done_d <= who_d;"),
 ('PA above 32 bits accepted', W, "fe.pa_bad <= |ppn[43:PPN_W];", "fe.pa_bad <= 1'b0;"),
 ('PMP lock ignored for M-mode', P, "pm <= c[3] ? c[2:0] : 3'b111;", "pm <= 3'b111;"),
 ('PMP TOR lower bound ignored', P, ": prv;", ": '0;"),
 ('PMP last entry skipped', P, "act  <= on[ix] && ", "act  <= on[ix] && !(&ix) && "),
 ('I-cache not emptied by FENCE.I', TOP, "assign inv_req   = clean_done;\n", "assign inv_req   = clean_done;\n  // inv\n"),
 ('I-cache read during the last refill write', I, "st <= DRAIN; m_own", "st <= (q_v && !drop) ? REPLAY : RUN; m_own"),
 ('fetch result not dropped by a redirect', I, "ret_v <= 1'b0; m_own <= 1'b0; end\n    if (rst)", "ret_v <= 1'b0; end\n    if (rst)"),
 ('killed slow store is written', D, "s0_v <= cfast && !dm_kill && q_op == OP_STORE", "s0_v <= cfast && q_op == OP_STORE"),
 ('store in s1 lost for the check cycle', D, "else if (a1) st <= REPLAY;", "else if (1'b0) st <= REPLAY;"),
 ('stores to two ways at one address both forwarded', D, "fconf = a0 && a1 && (s0.way != s1.way);", "fconf = 1'b0;"),
 ('virtual tag: flush ignored', V, "{gen, key, 1'b1});", "{rd[w][35:33], key, 1'b1});"),
 ('virtual tag: used while clearing', D, "look && vt_on && !pt && q_vt", "look && !pt && q_vt"),
 ('virtual tag: entry gets the generation after a flush', V, "{gen_q, key,", "{gen, key,"),
 ('virtual tag: second entry with the same key stays', V, "(set_way[w] || same_q[w])", "set_way[w]"),
 ('virtual tag: store permission ignored', D, ".need_w(q_st)", ".need_w(1'b0)"),
 ('virtual tag: privilege not compared, data', D, ".key({q_sign, q_trans, q_priv,", ".key({q_sign, q_trans, 2'b00,"),
 ('virtual tag: privilege not compared, fetch', I, ".key({q_sign, q_trans, q_priv,", ".key({q_sign, q_trans, 2'b00,"),
 ('virtual tag: stays when the line is replaced, data', D, ".clr(rl)", ".clr(1'b0)"),
 ('virtual tag: stays when the line is replaced, fetch', I, ".clr(rl)", ".clr(1'b0)"),
 ('virtual tag: satp write ignored, data', TOP, ".ctx_new(satp_new || perm_new)", ".ctx_new(perm_new)"),
 ('virtual tag: satp write ignored, fetch', TOP, ".ctx_new(satp_new), .inv_req", ".ctx_new(1'b0), .inv_req"),
 ('virtual tag: SUM and MXR change ignored', TOP, ".ctx_new(satp_new || perm_new)", ".ctx_new(satp_new)"),
 ('virtual tag: FENCE.I does not clear them', I, "tlb_flush || ctx_new || inv_run", "tlb_flush || ctx_new"),
 ('page-table read takes a virtual tag', D, "vt_on && !pt && q_vt", "vt_on && q_vt"),
 ('early instruction word from the wrong half', I, "hold <= m_pa[2] ? r_d[63:32] : r_d[31:0]; q_v <= 1'b0; m_own", "hold <= r_d[31:0]; q_v <= 1'b0; m_own"),
]
# faults that need a second place
X = {'kill does not cancel the reply of a miss': (D, "wire         own  = m_own && !dm_kill;", "wire         own  = m_own;"),
     'I-cache not emptied by FENCE.I': (I, "(st == INIT)),\n", "((st == INIT) && !inv_run)),\n")}
LAT = ['overlapping entries stay', 'virtual tag: second entry with the same key stays', 'virtual tag: used while clearing',
       'virtual tag: entry gets the generation after a flush']
here = os.path.dirname(os.path.abspath(__file__)); missed = 0; n = 0
for k, (name, f, a, b) in enumerate(M):
    if not lo <= k <= hi: continue
    d = '%s/m' % work; shutil.rmtree(d, ignore_errors=True); os.makedirs(d); r = d + '/rtl'; shutil.copytree(rtl, r)
    for (ff, aa, bb) in [(f, a, b)] + ([X[name]] if name in X else []):
        s = open(r + '/' + ff).read(); assert s.count(aa) == 1, (name, s.count(aa)); open(r + '/' + ff, 'w').write(s.replace(aa, bb))
    subprocess.run(['bash', here + '/build.sh', r, d + '/b'], check=True)
    res = 'NOT FOUND'
    if name in LAT:                      # needs the directed check of tb_lat
        o = subprocess.run(['bash', here + '/lat.sh', r, d + '/l', '10'], capture_output=True, text=True).stdout
        if 'FAIL' in o: res = 'found by tb_lat: ' + [l for l in o.splitlines() if 'FAIL' in l][0]
    for sd in range(1, 0 if name in LAT else seeds + 1):
        o = subprocess.run([d + '/b/tb_mem', str(sd), cyc], capture_output=True, text=True).stdout
        if 'PASS' not in o: res = 'found by seed %d: %s' % (sd, (o.splitlines() or ['crash'])[0][:90]); break
    n += 1; missed += res == 'NOT FOUND'; print('%2d %-50s %s' % (k, name, res), flush=True)
print('faults injected %d, found %d' % (n, n - missed)); sys.exit(missed != 0)
