// ============================================================================
// five_sipp_af_mmu.sv — Sv39+Sv48 MMU with 16-entry fully-associative TLB + walker.
//
// Sv39: 39-bit virtual address, 3-level page table.
//   VA  =  VPN[2] (9b) || VPN[1] (9b) || VPN[0] (9b) || offset (12b)
// Sv48: 48-bit virtual address, 4-level page table.
//   VA  =  VPN[3] (9b) || VPN[2] (9b) || VPN[1] (9b) || VPN[0] (9b) || off (12b)
//   PTE =  RSW(2) || PPN(44b) || flags(8b)  (same PTE format for both modes)
//   PA  =  PPN(44b) || offset(12b)
//
// UNIFIED design: the TLB stores the FULL Sv48 VPN (vaddr[47:12], 36 bits) for
// BOTH modes, and a leaf `level` L (= number of low 9-bit VPN groups folded
// into the offset: 0=4KB, 1=2MB, 2=1GB, 3=512GB).  The TLB match masks off the
// low L*9 bits of the 36-bit VPN, and compose folds the low (L*9+12) vaddr bits
// into the PA.  This works for Sv39 too: Sv39 VAs are canonical-low so their
// vpn3 slot is 0 and matches fine, and Sv39's max leaf level stays 2.
//
// Inputs:
//   satp.MODE (4b): 0=Bare (no translation), 8=Sv39, 9=Sv48.
//   satp.ASID (16b): captured per TLB entry at fill; MATCH is ASID-agnostic in
//                    this wave (a later wave gates lookups on the stored ASID).
//   satp.PPN  (44b): root page-table physical page number.
//   priv: M-mode = no translation regardless of satp.
//
// Outputs:
//   On hit: translated physical address.
//   On miss: page walker pulls PTEs from memory.
//   On fault: page_fault asserted with cause = 12 (instr), 13 (load), 15 (store).
//
// Implementation note: this is a functional model intended for simulation +
// later silicon-grade re-implementation.  Page walker uses the same dmem
// path as data accesses (not a separate port).  Walker takes up to 3 reads.
//
// 5-SIPP-AF v2 status: TLB + walker is INTEGRATED and verified END-TO-END through
// the core's MEM stage.  S-mode Sv39 loads/stores translate correctly through
// L2->L1->L0 (4 KB leaf) and L2->L1 (2 MB / 1 GB super-page leaves); the happy
// path (sv39_walk) and the demand-paging fault path (sv39_fault: unmapped VA ->
// load page fault -> S-handler installs PTE -> SRET retry succeeds) both pass
// with load-bearing negative controls.  When satp.MODE == 0 (or in M-mode) the
// module is a pass-through.
//
// Bus timing (important): the walker shares the CPU data bus.  Because the SoC
// read-data MUX is COMBINATIONAL on the live bus address while the BRAM read is
// REGISTERED (1-cycle latency), `walker_re` is held across BOTH the REQ and
// WAIT states of each level so the PT physical address (and hence the device
// select) stays stable until the registered PTE data is sampled.  The core
// gates PMP + page-fault delivery on a "translation settled" condition
// (resp_valid && !walker_re && !resp_fault) so no spurious fault fires during
// the multi-cycle walk.
// ============================================================================

`default_nettype none

module five_sipp_af_mmu (
  input  logic        clk, rst,

  // satp register
  input  logic [63:0] satp,
  input  logic [1:0]  priv,           // current privilege (00=U,01=S,11=M)
  input  logic        mxr,            // mstatus.MXR
  input  logic        sum,            // mstatus.SUM
  input  logic        is_inst_fetch,  // 1=I-fetch, 0=data

  // Request from core
  input  logic        req_valid,
  input  logic [63:0] req_vaddr,
  input  logic        req_is_write,   // for fault cause distinction

  // SFENCE.VMA — SELECTIVE (CVA6-style) TLB invalidation.  tlb_flush pulses for
  // one cycle; the four operand signals below carry the decoded rs1/rs2 fence
  // semantics so we clear ONLY the matching entries (never under-flush).
  input  logic        tlb_flush,
  input  logic [63:0] flush_vaddr,      // SFENCE rs1 value (VA); valid when tlb_flush
  input  logic [15:0] flush_asid,       // SFENCE rs2 value (ASID)
  input  logic        flush_all_addr,   // rs1 == x0  → "all addresses"
  input  logic        flush_all_asid,   // rs2 == x0  → "all ASIDs"

  // Walker memory port (single-cycle reads assumed for simplicity)
  output logic [63:0] walker_addr,
  output logic        walker_re,
  input  logic [63:0] walker_rdata,
  input  logic        walker_valid,

  // Response back to core
  output logic [63:0] resp_paddr,
  output logic        resp_valid,
  output logic        resp_fault,
  output logic [3:0]  resp_cause      // 12=instr, 13=load, 15=store page fault
);

  // satp fields
  logic [3:0]  mode;
  logic [43:0] root_ppn;
  logic [15:0] asid_cur;
  assign mode     = satp[63:60];
  assign root_ppn = satp[43:0];
  assign asid_cur = satp[59:44];

  logic enable_xlate;
  assign enable_xlate = ((mode == 4'd8) || (mode == 4'd9)) && (priv != 2'b11); // Sv39/Sv48 + not M
  logic is_sv48;
  assign is_sv48 = (mode == 4'd9);   // Sv48 (4-level) vs Sv39 (3-level)

  // Pass-through if disabled
  // -------------------------
  //   When enable_xlate==0, resp_paddr = req_vaddr (truncated to 64), valid=req_valid.
  //   No fault.

  // ---- TLB (16 entries, fully associative) -------------------------------
  // Each entry stores the RAW leaf PPN plus the leaf LEVEL, and lookup does a
  // SUPERPAGE-AWARE partial-VPN match (CVA6/Rocket style).  One entry therefore
  // covers an entire 2 MB / 1 GB superpage, and the physical address is composed
  // AT HIT TIME via compose_paddr() using the stored level.
  localparam int TLB_N = 16;
  logic           tlb_valid [0:TLB_N-1];
  logic [35:0]    tlb_vpn   [0:TLB_N-1];   // 36-bit virtual page number (Sv48 VPN)
  logic [43:0]    tlb_ppn   [0:TLB_N-1];   // RAW leaf PPN (not 4 KB-normalized)
  logic [7:0]     tlb_flags [0:TLB_N-1];
  logic [1:0]     tlb_lvl   [0:TLB_N-1];   // leaf level: 0=4KB,1=2MB,2=1GB,3=512GB
  logic [15:0]    tlb_asid  [0:TLB_N-1];   // ASID at fill (satp[59:44]); match is ASID-agnostic this wave

  logic [35:0] req_vpn;
  logic [11:0] req_off;
  assign req_vpn = req_vaddr[47:12];
  assign req_off = req_vaddr[11:0];

  // TLB lookup — SUPERPAGE-AWARE partial match on the 36-bit Sv48 VPN.  The
  // level mask has the low L*9 bits = 0 (don't-care) and the rest = 1, so one
  // entry covers a whole 4KB/2MB/1GB/512GB region.  Implemented by comparing
  // masked WHOLE words (no part-selects inside the always_*), so the scheme is
  // immune-by-construction to the superpage-aliasing bug class.  Match is
  // ASID-tagged (a global PTE matches any ASID).
  //   L0 (4KB)   mask = 36'hFFFFFFFFF (all)
  //   L1 (2MB)   mask = 36'hFFFFFFE00 (drop low 9)
  //   L2 (1GB)   mask = 36'hFFFFC0000 (drop low 18)
  //   L3 (512GB) mask = 36'hFF8000000 (drop low 27)
  logic tlb_hit;
  logic [3:0]  tlb_hit_idx;
  logic [35:0] vpn_mask;
  integer ti;
  always_comb begin
    tlb_hit = 1'b0;
    tlb_hit_idx = 4'h0;
    for (ti = 0; ti < TLB_N; ti = ti + 1) begin
      vpn_mask = (tlb_lvl[ti] == 2'd3) ? 36'hFF8000000 :  // 512 GB: vpn3 only
                 (tlb_lvl[ti] == 2'd2) ? 36'hFFFFC0000 :  // 1 GB: vpn3+vpn2
                 (tlb_lvl[ti] == 2'd1) ? 36'hFFFFFFE00 :  // 2 MB: vpn3+vpn2+vpn1
                                         36'hFFFFFFFFF;    // 4 KB: all
      // ASID-tagged match: an entry hits only if its stored ASID equals the
      // current satp ASID, OR the entry is GLOBAL (PTE G-bit, flags[5]) which
      // matches any ASID.  ANDed onto the superpage-aware masked-VPN match, so
      // two address spaces with different ASIDs no longer alias in the TLB.
      if (!tlb_hit && tlb_valid[ti] &&
          ((tlb_vpn[ti] & vpn_mask) == (req_vpn & vpn_mask)) &&
          ((tlb_asid[ti] == asid_cur) || tlb_flags[ti][5])) begin
        tlb_hit     = 1'b1;
        tlb_hit_idx = ti[3:0];
      end
    end
  end

  logic [43:0] hit_ppn;
  logic [7:0]  hit_flags;
  logic [1:0]  hit_lvl;
  assign hit_ppn   = tlb_ppn  [tlb_hit_idx];
  assign hit_flags = tlb_flags[tlb_hit_idx];
  assign hit_lvl   = tlb_lvl  [tlb_hit_idx];

  // Permission check on the cached entry
  logic perm_ok;
  always_comb begin
    perm_ok = 1'b0;
    if (tlb_hit) begin
      // PTE flags: V(0), R(1), W(2), X(3), U(4), G(5), A(6), D(7)
      if (is_inst_fetch) begin
        perm_ok = hit_flags[3];                                       // X
        if (priv == 2'b00) perm_ok = perm_ok && hit_flags[4];         // U-bit
      end else if (req_is_write) begin
        perm_ok = hit_flags[2];
        if (priv == 2'b00) perm_ok = perm_ok && hit_flags[4];
        if (priv == 2'b01 && hit_flags[4] && !sum) perm_ok = 1'b0;
      end else begin
        perm_ok = hit_flags[1] || (mxr && hit_flags[3]);
        if (priv == 2'b00) perm_ok = perm_ok && hit_flags[4];
        if (priv == 2'b01 && hit_flags[4] && !sum) perm_ok = 1'b0;
      end
      // Svade A/D fault scheme: fault (drop perm_ok -> page fault with the
      // existing cause) if the Accessed bit is clear on ANY access, or if a
      // write hits a page with the Dirty bit clear.  Software then sets A/D
      // and retries.  (Svadu HW A/D-update is a possible future option.)
      perm_ok = perm_ok && hit_flags[6] && (!req_is_write || hit_flags[7]);
    end
  end

  // ---- FSM: walker for TLB miss --------------------------------------------
  typedef enum logic [3:0] {
    M_IDLE, M_L3_REQ, M_L3_WAIT, M_L2_REQ, M_L2_WAIT, M_L1_REQ, M_L1_WAIT,
    M_L0_REQ, M_L0_WAIT, M_DONE_FAULT, M_DONE_OK
  } mstate_t;
  mstate_t mstate;

  logic [43:0] walk_ppn;
  logic [63:0] walk_pte;
  logic [3:0]  walk_level;             // 3=L3, 2=L2, 1=L1, 0=L0
  logic [43:0] resolved_ppn;
  logic [7:0]  resolved_flags;
  logic        fault_r;
  logic [3:0]  fault_cause_r;

  logic [8:0] vpn3, vpn2, vpn1, vpn0;
  assign vpn3 = req_vaddr[47:39];
  assign vpn2 = req_vaddr[38:30];
  assign vpn1 = req_vaddr[29:21];
  assign vpn0 = req_vaddr[20:12];

  logic [63:0] pt_addr;
  always_comb begin
    case (walk_level)
      4'd3:    pt_addr = {walk_ppn, 12'h0} + {52'h0, vpn3, 3'b000};
      4'd2:    pt_addr = {walk_ppn, 12'h0} + {52'h0, vpn2, 3'b000};
      4'd1:    pt_addr = {walk_ppn, 12'h0} + {52'h0, vpn1, 3'b000};
      default: pt_addr = {walk_ppn, 12'h0} + {52'h0, vpn0, 3'b000};
    endcase
  end

  // We replace one entry on TLB fill — simple round-robin replacement.
  logic [3:0] fill_idx;

  // Level at which the leaf was found (0=4KB, 1=2MB, 2=1GB).  Used to compose
  // the physical address by overriding the corresponding PPN bits with the
  // matching slice of vaddr.
  logic [1:0] leaf_level;

  integer ki;
  // SELECTIVE-flush per-entry temporaries (declared at module scope to avoid the
  // iverilog-12 "sorry:" on constant-part-selecting a loop-indexed array elem).
  logic [35:0] fmask;
  logic        f_addr_hit;
  logic        f_asid_hit;
  always_ff @(posedge clk) begin
    if (rst) begin
      for (ki = 0; ki < TLB_N; ki = ki + 1) tlb_valid[ki] <= 1'b0;
      mstate <= M_IDLE; walk_ppn <= 44'h0; walk_pte <= 64'h0; walk_level <= 4'd2;
      resolved_ppn <= 44'h0; resolved_flags <= 8'h0;
      fault_r <= 1'b0; fault_cause_r <= 4'h0;
      fill_idx <= 4'h0;
      leaf_level <= 2'd0;
    end else begin
      case (mstate)
        M_IDLE: begin
          fault_r <= 1'b0;
          if (req_valid && enable_xlate && !tlb_hit) begin
            walk_ppn <= root_ppn;
            if (is_sv48) begin
              walk_level <= 4'd3;
              mstate     <= M_L3_REQ;   // Sv48 walk starts one level higher
            end else begin
              walk_level <= 4'd2;
              mstate     <= M_L2_REQ;   // Sv39 walk starts at L2 (unchanged)
            end
          end
        end
        M_L3_REQ: mstate <= M_L3_WAIT;
        M_L3_WAIT: if (walker_valid) begin
          walk_pte <= walker_rdata;
          if (!walker_rdata[0]) begin
            // V=0 → fault
            fault_r       <= 1'b1;
            fault_cause_r <= is_inst_fetch ? 4'd12 : (req_is_write ? 4'd15 : 4'd13);
            mstate        <= M_DONE_FAULT;
          end else if (walker_rdata[3] || walker_rdata[1]) begin
            // L3 leaf — 512 GB superpage
            resolved_ppn   <= walker_rdata[53:10];
            resolved_flags <= walker_rdata[7:0];
            leaf_level     <= 2'd3;
            mstate         <= M_DONE_OK;
          end else begin
            walk_ppn   <= walker_rdata[53:10];
            walk_level <= 4'd2;
            mstate     <= M_L2_REQ;
          end
        end
        M_L2_REQ: mstate <= M_L2_WAIT;
        M_L2_WAIT: if (walker_valid) begin
          walk_pte <= walker_rdata;
          if (!walker_rdata[0]) begin
            // V=0 → fault
            fault_r       <= 1'b1;
            fault_cause_r <= is_inst_fetch ? 4'd12 : (req_is_write ? 4'd15 : 4'd13);
            mstate        <= M_DONE_FAULT;
          end else if (walker_rdata[3] || walker_rdata[1]) begin
            // L2 leaf — 1 GB superpage
            resolved_ppn   <= walker_rdata[53:10];
            resolved_flags <= walker_rdata[7:0];
            leaf_level     <= 2'd2;
            mstate         <= M_DONE_OK;
          end else begin
            walk_ppn   <= walker_rdata[53:10];
            walk_level <= 4'd1;
            mstate     <= M_L1_REQ;
          end
        end
        M_L1_REQ: mstate <= M_L1_WAIT;
        M_L1_WAIT: if (walker_valid) begin
          walk_pte <= walker_rdata;
          if (!walker_rdata[0]) begin
            fault_r <= 1'b1;
            fault_cause_r <= is_inst_fetch ? 4'd12 : (req_is_write ? 4'd15 : 4'd13);
            mstate <= M_DONE_FAULT;
          end else if (walker_rdata[3] || walker_rdata[1]) begin
            // L1 leaf — 2 MB superpage
            resolved_ppn   <= walker_rdata[53:10];
            resolved_flags <= walker_rdata[7:0];
            leaf_level     <= 2'd1;
            mstate         <= M_DONE_OK;
          end else begin
            walk_ppn   <= walker_rdata[53:10];
            walk_level <= 4'd0;
            mstate     <= M_L0_REQ;
          end
        end
        M_L0_REQ: mstate <= M_L0_WAIT;
        M_L0_WAIT: if (walker_valid) begin
          if (!walker_rdata[0] || (!walker_rdata[3] && !walker_rdata[1])) begin
            // Not a leaf at L0 — fault
            fault_r <= 1'b1;
            fault_cause_r <= is_inst_fetch ? 4'd12 : (req_is_write ? 4'd15 : 4'd13);
            mstate <= M_DONE_FAULT;
          end else begin
            // L0 leaf — 4 KB page
            resolved_ppn   <= walker_rdata[53:10];
            resolved_flags <= walker_rdata[7:0];
            leaf_level     <= 2'd0;
            mstate         <= M_DONE_OK;
          end
        end
        M_DONE_OK: begin
          // Install the SUPERPAGE-AWARE entry (CVA6/Rocket style): store the RAW
          // resolved leaf PPN plus the leaf LEVEL and the ASID.  The full 27-bit
          // VPN is stored, but the superpage-aware lookup ignores the don't-care
          // VPN slices for a 2 MB / 1 GB leaf, so ONE entry covers the entire
          // superpage.  The PA is composed AT HIT TIME via compose_paddr() using
          // the stored level — no 4 KB-normalized fill is needed, and the entry
          // is immune-by-construction to the superpage-aliasing bug class.
          tlb_valid[fill_idx] <= 1'b1;
          tlb_vpn  [fill_idx] <= req_vpn;
          tlb_ppn  [fill_idx] <= resolved_ppn;   // RAW leaf PPN
          tlb_flags[fill_idx] <= resolved_flags;
          tlb_lvl  [fill_idx] <= leaf_level;
          tlb_asid [fill_idx] <= asid_cur;
          fill_idx            <= fill_idx + 4'd1;
          mstate              <= M_IDLE;
        end
        M_DONE_FAULT: mstate <= M_IDLE;
        default: mstate <= M_IDLE;
      endcase
      // SFENCE.VMA — SELECTIVE (CVA6-style) TLB invalidation.  Placed AFTER the
      // case so its nonblocking writes to tlb_valid[] win over a same-cycle
      // M_DONE_OK fill (last-nonblocking-assignment-wins); flushing an entry we
      // just filled is correct — the mapping may have changed underneath us.
      //
      // Per-entry decision (never under-flush; over-flushing is always legal):
      //   f_addr_hit = rs1==x0 (all addresses)  OR  the entry's level-masked VPN
      //                matches flush_vaddr[38:12] under the SAME vpn_mask idiom
      //                the lookup uses.
      //   f_asid_hit = rs2==x0 (all ASIDs)  OR  the entry's ASID == flush_asid
      //                OR the entry is GLOBAL (flags[5]) — globals are flushed on
      //                any asid-specific fence (safe over-flush, avoids under-flush).
      //   rs1==x0 && rs2==x0 ⇒ both hits are 1 for every entry ⇒ whole-TLB flush
      //   (preserves the old sfence_invalidate behavior exactly).
      if (tlb_flush) begin
        for (ki = 0; ki < TLB_N; ki = ki + 1) begin
          fmask = (tlb_lvl[ki] == 2'd3) ? 36'hFF8000000 :  // 512 GB: vpn3 only
                  (tlb_lvl[ki] == 2'd2) ? 36'hFFFFC0000 :  // 1 GB: vpn3+vpn2
                  (tlb_lvl[ki] == 2'd1) ? 36'hFFFFFFE00 :  // 2 MB: vpn3+vpn2+vpn1
                                          36'hFFFFFFFFF;    // 4 KB: all
          f_addr_hit = flush_all_addr ||
                       ((tlb_vpn[ki] & fmask) == (flush_vaddr[47:12] & fmask));
          f_asid_hit = flush_all_asid || (tlb_asid[ki] == flush_asid) || tlb_flags[ki][5];
          if (f_addr_hit && f_asid_hit) tlb_valid[ki] <= 1'b0;
        end
      end
    end
  end

  assign walker_addr = pt_addr;
  // walker_re drives the shared data bus address-select, the read-enable, AND
  // (via the core's registered `walker_cycle`) the walker's data-capture gate.
  // The SoC read-data mux is COMBINATIONAL on the live bus address while the
  // BRAM read is REGISTERED (1-cycle latency).  If we dropped walker_re after
  // the REQ cycle, the bus address would revert to the CPU's VA during the WAIT
  // cycle and the mux would select the wrong device, returning 0 to the walker
  // (observed: L2 PTE read back as 0 -> spurious page fault).  We therefore
  // hold walker_re asserted across BOTH the REQ and WAIT states so the PT
  // physical address (and hence the device selection) stays stable until the
  // registered PTE data has been sampled.  Re-reading the same PT address for
  // one extra cycle is side-effect-free.
  assign walker_re   = (mstate == M_L3_REQ) || (mstate == M_L2_REQ) || (mstate == M_L1_REQ) || (mstate == M_L0_REQ) ||
                       (mstate == M_L3_WAIT) || (mstate == M_L2_WAIT) || (mstate == M_L1_WAIT) || (mstate == M_L0_WAIT);

  // Super-page-aware paddr composition: for L1 leaves we keep PPN[2:9] of the
  // PTE and pull bits [20:12] of vaddr in for what would have been PPN[0];
  // for L2 leaves we keep PPN[2] (PTE bits [53:28]) and pull vaddr[29:12] for
  // PPN[1:0].  L0 leaves use the PTE PPN as-is.
  function automatic logic [55:0] compose_paddr (
      input logic [43:0] ppn,
      input logic [1:0]  level,
      input logic [38:0] vaddr39
  );
    case (level)
      2'd0: compose_paddr = {ppn,                   vaddr39[11:0]};  // 4 KB
      2'd1: compose_paddr = {ppn[43:9],  vaddr39[20:12], vaddr39[11:0]}; // 2 MB
      2'd2: compose_paddr = {ppn[43:18], vaddr39[29:21], vaddr39[20:12], vaddr39[11:0]}; // 1 GB
      2'd3: compose_paddr = {ppn[43:27], vaddr39[38:0]}; // 512 GB (offset fits in va[38:0])
      default: compose_paddr = {ppn, vaddr39[11:0]};
    endcase
  endfunction

  // Leaf permission check for a JUST-WALKED entry (M_DONE_OK).  A page walk that
  // reaches a valid leaf must still honour R/W/X/U/SUM/MXR before the access is
  // allowed — otherwise the FIRST access to a no-execute / no-write / no-read
  // page would wrongly succeed and only fault on a later TLB hit.  This mirrors
  // the perm_ok logic above but operates on resolved_flags (the freshly walked
  // leaf's flags).
  logic walk_perm_ok;
  always_comb begin
    walk_perm_ok = 1'b0;
    // PTE flags: V(0), R(1), W(2), X(3), U(4), G(5), A(6), D(7)
    if (is_inst_fetch) begin
      walk_perm_ok = resolved_flags[3];                                  // X
      if (priv == 2'b00) walk_perm_ok = walk_perm_ok && resolved_flags[4]; // U-bit
    end else if (req_is_write) begin
      walk_perm_ok = resolved_flags[2];
      if (priv == 2'b00) walk_perm_ok = walk_perm_ok && resolved_flags[4];
      if (priv == 2'b01 && resolved_flags[4] && !sum) walk_perm_ok = 1'b0;
    end else begin
      walk_perm_ok = resolved_flags[1] || (mxr && resolved_flags[3]);
      if (priv == 2'b00) walk_perm_ok = walk_perm_ok && resolved_flags[4];
      if (priv == 2'b01 && resolved_flags[4] && !sum) walk_perm_ok = 1'b0;
    end
    // Svade A/D fault scheme (same rule as perm_ok, on the freshly walked leaf):
    // fault if Accessed is clear on any access, or a write hits a clear Dirty.
    // (Svadu HW A/D-update is a possible future option.)
    walk_perm_ok = walk_perm_ok && resolved_flags[6] && (!req_is_write || resolved_flags[7]);
  end

  // Response
  always_comb begin
    resp_paddr  = req_vaddr;
    resp_valid  = 1'b0;
    resp_fault  = 1'b0;
    resp_cause  = 4'h0;
    if (!enable_xlate) begin
      resp_paddr = req_vaddr;
      resp_valid = req_valid;
    end else if (tlb_hit) begin
      if (perm_ok) begin
        // Superpage-aware hit: the entry stores the RAW leaf PPN and its level,
        // so compose the PA at hit time (identical to the walk-complete branch
        // below).  One entry covers the whole 4 KB / 2 MB / 1 GB region.
        resp_paddr = {8'h0, compose_paddr(hit_ppn, hit_lvl, req_vaddr[38:0])};
        resp_valid = req_valid;
      end else begin
        resp_fault  = 1'b1;
        resp_valid  = 1'b1;
        resp_cause  = is_inst_fetch ? 4'd12 : (req_is_write ? 4'd15 : 4'd13);
      end
    end else if (mstate == M_DONE_OK) begin
      if (walk_perm_ok) begin
        resp_paddr = {8'h0, compose_paddr(resolved_ppn, leaf_level, req_vaddr[38:0])};
        resp_valid = 1'b1;
      end else begin
        // Freshly-walked leaf lacks the required permission → page fault on the
        // first access (do not accelerate through the TLB with a bad access).
        resp_fault  = 1'b1;
        resp_valid  = 1'b1;
        resp_cause  = is_inst_fetch ? 4'd12 : (req_is_write ? 4'd15 : 4'd13);
      end
    end else if (mstate == M_DONE_FAULT || fault_r) begin
      resp_fault = 1'b1;
      resp_valid = 1'b1;
      resp_cause = fault_cause_r;
    end
  end

endmodule

`default_nettype wire
