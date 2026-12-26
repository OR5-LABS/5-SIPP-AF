// af2_mem_pkg.sv - types of the 5-SIPP-AF v2 memory system.
`ifndef AF2_MEM_PKG_SV
`define AF2_MEM_PKG_SV
package af2_mem_pkg;
  localparam int PA_W   = 32;          // implemented physical address bits; above: access fault
  localparam int PPN_W  = PA_W - 12;
  localparam int ASID_W = 16;
  localparam logic [2:0] OP_LOAD = 3'd0, OP_STORE = 3'd1, OP_LR = 3'd2, OP_SC = 3'd3, OP_AMO = 3'd4;
  localparam logic [1:0] F_NONE = 2'd0, F_PAGE = 2'd1, F_ACCESS = 2'd2;
  localparam logic [1:0] M_U = 2'd0, M_S = 2'd1, M_M = 2'd3;

  // One translation, as produced by the walker. Accesses without translation use identity
  // entries: the PMP result is part of the entry, so the PMP costs no time on a hit.
  typedef struct packed {
    logic              bare;
    logic [ASID_W-1:0] asid;
    logic [26:0]       vpn;
    logic [1:0]        lvl;            // 0: 4 KB, 1: 2 MB, 2: 1 GB
    logic [PPN_W-1:0]  ppn;            // bits inside a superpage are 0
    logic              pa_bad;         // physical address beyond PA_W
    logic              d, a, g, u, x, w, r;
    logic [2:0]        pm, ps;         // PMP permission {x,w,r} for M-mode and for S/U-mode
  } tlb_entry_t;
endpackage
`endif
