// af2_mem_walker.sv - Sv39 page-table walker shared by both TLBs, with the PMP checker.
// PTEs are read through the D-cache. Svade: A and D are never written; the TLB raises the page
// fault. An access without translation gets an identity entry (after the PMP check). A superpage
// that no single PMP rule covers is split into smaller entries.
`include "af2_mem_pkg.sv"
module af2_mem_walker import af2_mem_pkg::*; #(parameter int NPMP = 8) (
  input  logic                  clk, rst,
  input  logic                  flush,                    // a walk in progress becomes stale
  input  logic [ASID_W-1:0]     satp_asid,
  input  logic [43:0]           satp_ppn,
  input  logic [NPMP-1:0][7:0]  pmpcfg,
  input  logic [NPMP-1:0][53:0] pmpaddr,
  // requests: level, held until done_*; dropping it earlier abandons the walk
  input  logic                  req_i, req_d,
  input  logic [26:0]           vpn_i, vpn_d,
  input  logic                  bare_i, bare_d,
  output logic                  done_i, done_d,           // one cycle
  output logic [1:0]            fault,                    // with done_*
  output logic                  fill_i, fill_d,
  output tlb_entry_t            fe,
  // PTE read through the D-cache
  output logic                  rd_req,
  output logic [PA_W-1:0]       rd_pa,
  input  logic                  rd_ack, rd_err,
  input  logic [63:0]           rd_data
);
  typedef enum logic [3:0] { IDLE, PTE_A, PTE_P, PTE_R, DEC, LEAF, LEAF_P, FILL, FIN } st_e;
  st_e         s;
  logic        who_d, bare, stale, lost;
  logic [26:0] vpn;
  logic [1:0]  lvl;
  logic [43:0] ppn;
  logic [63:0] pte;
  logic        p_start, p_done, p_uni;
  logic [2:0]  p_m, p_s;
  logic [PPN_W-1:0] p_page;
  logic [1:0]  p_lvl;

  af2_mem_pmp #(.N(NPMP)) u_pmp (.clk, .rst, .cfg(pmpcfg), .addr(pmpaddr), .start(p_start), .page(p_page),
    .lvl(p_lvl), .done(p_done), .uniform(p_uni), .pm(p_m), .ps(p_s));

  wire [8:0]  vi    = (lvl == 2'd2) ? vpn[26:18] : (lvl == 2'd1) ? vpn[17:9] : vpn[8:0];
  wire        leaf  = pte[1] || pte[3];
  wire        bad   = !pte[0] || (!pte[1] && pte[2]) || (|pte[63:54]);       // reserved, N, PBMT
  wire        misal = (lvl == 2'd2 && |pte[27:10]) || (lvl == 2'd1 && |pte[18:10]);
  wire        gone  = lost || (who_d ? !req_d : !req_i);

  always_ff @(posedge clk) begin
    done_i <= 1'b0; done_d <= 1'b0; fill_i <= 1'b0; fill_d <= 1'b0; p_start <= 1'b0;
    if (flush) stale <= 1'b1;
    lost <= gone;
    case (s)
      IDLE: if ((req_d || req_i) && !done_i && !done_d) begin
        who_d <= req_d; fault <= F_NONE; stale <= flush; lost <= 1'b0;
        vpn   <= req_d ? vpn_d : vpn_i;
        bare  <= req_d ? bare_d : bare_i;
        lvl   <= 2'd2;
        fe.asid <= satp_asid;
        if (req_d ? bare_d : bare_i) begin                 // identity: the PMP decides alone
          ppn <= {17'd0, req_d ? vpn_d : vpn_i}; pte <= 64'hDF; s <= LEAF;
        end else begin
          ppn <= satp_ppn; s <= PTE_A;
        end
      end
      PTE_A: if (|ppn[43:PPN_W] || !ppn[PPN_W-1]) begin     // page tables live in main memory
        fault <= F_ACCESS; s <= FIN;
      end else begin
        rd_pa  <= {ppn[PPN_W-1:0], vi, 3'b000};
        p_page <= ppn[PPN_W-1:0]; p_lvl <= 2'd0; p_start <= 1'b1; s <= PTE_P;
      end
      PTE_P: if (p_done) begin
        if (!p_s[0]) begin fault <= F_ACCESS; s <= FIN; end
        else begin rd_req <= 1'b1; s <= PTE_R; end
      end
      PTE_R: if (rd_ack) begin
        rd_req <= 1'b0; pte <= rd_data;
        if (rd_err) begin fault <= F_ACCESS; s <= FIN; end else s <= DEC;
      end
      DEC: if (bad || (leaf && misal) || (!leaf && (lvl == 2'd0 || pte[4] || pte[6] || pte[7]))) begin
        fault <= F_PAGE; s <= FIN;
      end else begin
        ppn <= pte[53:10];
        if (leaf) s <= LEAF; else begin lvl <= lvl - 1'b1; s <= PTE_A; end
      end
      LEAF: begin                                          // PMP check of the page or a part of it
        p_page <= {ppn[PPN_W-1:18], (lvl == 2'd2) ? 18'd0 : (lvl == 2'd1) ? {ppn[17:9], 9'd0} : ppn[17:0]};
        p_lvl  <= lvl; p_start <= 1'b1; s <= LEAF_P;
      end
      LEAF_P: if (p_done) begin
        if (p_uni) s <= FILL;
        else begin                                         // the next smaller piece at this address
          lvl <= lvl - 1'b1; s <= LEAF;
          if (lvl == 2'd2) ppn[17:9] <= vpn[17:9]; else ppn[8:0] <= vpn[8:0];
        end
      end
      FILL: begin
        fe.bare <= bare; fe.vpn <= vpn; fe.lvl <= lvl;
        fe.ppn  <= {ppn[PPN_W-1:18], (lvl == 2'd2) ? 9'd0 : ppn[17:9], (lvl != 2'd0) ? 9'd0 : ppn[8:0]};
        fe.pa_bad <= |ppn[43:PPN_W];
        {fe.d, fe.a, fe.g, fe.u, fe.x, fe.w, fe.r} <= pte[7:1];
        fe.pm <= p_m; fe.ps <= p_s;
        fill_i <= !who_d && !stale && !flush; fill_d <= who_d && !stale && !flush;
        s <= FIN;
      end
      default: begin                                       // FIN: a stale walk is simply repeated
        if (stale || flush) fault <= F_NONE;
        done_i <= !who_d && !gone; done_d <= who_d && !gone; s <= IDLE;
      end
    endcase
    if (rst) begin
      s <= IDLE; rd_req <= 1'b0; done_i <= 1'b0; done_d <= 1'b0; fill_i <= 1'b0; fill_d <= 1'b0; stale <= 1'b0; lost <= 1'b0;
    end
  end
endmodule
