// af2_csr.sv - machine, supervisor and user level CSRs with trap delegation. Traps arrive from
// registers one cycle after they are detected. MMU=0: satp is read-only zero and SUM does not exist.
// PMP=1: 8 entries with a 4 KB grain; the checks are done where physical addresses are known.
`include "af2_pkg.sv"
module af2_csr import af2_pkg::*; #(parameter logic [63:0] HART_ID = 64'd0, parameter bit MMU = 1'b0, parameter bit PMP = 1'b0, parameter bit FPU = 1'b0) (
  input  wire         clk, rst,
  input  wire  [11:0] addr,
  output logic [63:0] rdata,
  input  wire         we,
  input  wire  [1:0]  fn,             // 01 write, 10 set, 11 clear
  input  wire  [63:0] wsrc,
  input  wire         trap, trap_irq,
  input  wire  [3:0]  trap_cause,
  input  wire  [63:0] trap_epc, trap_tval,
  output wire  [63:0] trap_vec,       // valid together with trap
  input  wire         mret, sret,
  output wire  [63:0] mepc_o, sepc_o,
  output wire  [1:0]  priv_o, priv_d_o,   // current mode; mode of loads and stores (MPRV)
  output wire         tvm_o, tw_o, tsr_o, sum_o, mxr_o,
  output wire  [63:0] satp_o,
  output wire  [7:0][7:0]  pmpcfg,
  output wire  [7:0][53:0] pmpaddr,      // as written; readers see the grain
  output logic        pmp_upd,
  output wire  [2:0]  cnt_ok,         // cycle, time, instret readable at this privilege
  input  wire         fp_done,        // an FPU instruction completes: accumulate its flags
  input  wire  [4:0]  fp_flags,
  input  wire         fp_wr,          // a floating-point register was written
  output wire         fs_off_o,
  output wire  [2:0]  frm_o,
  input  wire         retire,
  input  wire  [63:0] time_i,
  input  wire         mtip, msip, meip, seip,
  output wire         irq_req,
  output wire  [3:0]  irq_cause
);
  localparam logic [63:0] MISA = (64'd2 << 62) | 64'h0014_1105 | (FPU ? 64'h28 : 64'h0);   // RV64 A C (D F) I M S U
  localparam logic [15:0] DELEG_MASK = MMU ? 16'hB3FE : 16'h03FE; // causes possible below M-mode
  logic [1:0]  priv, mpp;
  logic        sie, mie, spie, mpie, spp, mprv, sum, mxr, tvm, tw, tsr;
  logic [15:0] medeleg;
  logic [2:0]  mideleg;                       // SEI, STI, SSI
  logic [5:0]  ie;                            // MEI, SEI, MTI, STI, MSI, SSI
  logic        ssip, stip, seip_sw;
  logic [1:0]  fs;
  logic [2:0]  frm;
  logic [4:0]  fflags;
  assign fs_off_o = (fs == 2'd0); assign frm_o = frm;
  logic [63:0] mtvec, stvec, mscratch, sscratch, mepc, sepc, mtval, stval, cycle, instret;
  logic [4:0]  mcause, scause;                // {interrupt, code}: holds every cause this core has
  logic [2:0]  mcen, scen;
  logic        mfiom, sfiom;                  // envcfg.FIOM: must exist with Sv39; accesses are in order anyway
  logic        satp_m; logic [15:0] asid; logic [43:0] ppn;
  logic [7:0][7:0]  pcfg;
  logic [7:0][53:0] padr;
  assign pmpcfg = PMP ? pcfg : '0;
  assign pmpaddr = PMP ? padr : '0;
  // stored form of a configuration byte: bits 6:5 are reserved, W needs R, NA4 becomes NAPOT
  function automatic logic [7:0] cfg_legal(input logic [7:0] c);
    cfg_legal = {c[7], 2'b00, c[4], c[3] | c[4], c[2], c[1] & c[0], c[0]};
  endfunction
  wire [2:0]  pi = addr[2:0];
  // a locked entry protects its address; a locked TOR entry also the address below it
  wire        pa_lock = pcfg[pi][7] || (pi != 3'd7 && pcfg[pi + 3'd1][7] && pcfg[pi + 3'd1][4:3] == 2'b01);
  wire [53:0] pa_rd   = pcfg[pi][4] ? {padr[pi][53:9], 9'h1FF} : {padr[pi][53:10], 10'd0};

  wire [63:0] mstatus = {&fs, 27'd0, 2'b10, 2'b10, 9'd0, tsr, tw, tvm, mxr, sum, mprv, 2'd0, fs, mpp, 2'd0, spp, mpie, 1'b0, spie, 1'b0, mie, 1'b0, sie, 1'b0};
  wire [63:0] sstatus = {&fs, 29'd0, 2'b10, 12'd0, mxr, sum, 3'd0, fs, 4'd0, spp, 2'd0, spie, 3'd0, sie, 1'b0};
  assign satp_o = {satp_m, 3'd0, asid, ppn};
  function automatic logic [63:0] pos(input logic [5:0] v);   // interrupt bits at their mip positions
    pos = {52'd0, v[5], 1'b0, v[4], 1'b0, v[3], 1'b0, v[2], 1'b0, v[1], 1'b0, v[0], 1'b0};
  endfunction
  wire [5:0] ip   = {meip, seip | seip_sw, mtip, stip, msip, ssip};
  wire [5:0] dlg  = {1'b0, mideleg[2], 1'b0, mideleg[1], 1'b0, mideleg[0]};

  always_comb case (addr)
    12'h100: rdata = sstatus;                             12'h300: rdata = mstatus;
    12'h104: rdata = pos(ie & dlg);                       12'h304: rdata = pos(ie);
    12'h105: rdata = stvec;                               12'h305: rdata = mtvec;
    12'h106: rdata = {61'd0, scen};                       12'h306: rdata = {61'd0, mcen};
    12'h140: rdata = sscratch;                            12'h340: rdata = mscratch;
    12'h141: rdata = sepc;                                12'h341: rdata = mepc;
    12'h142: rdata = {scause[4], 59'd0, scause[3:0]};     12'h342: rdata = {mcause[4], 59'd0, mcause[3:0]};
    12'h143: rdata = stval;                               12'h343: rdata = mtval;
    12'h144: rdata = pos(ip & dlg);                       12'h344: rdata = pos(ip);
    12'h001: rdata = {59'd0, fflags};                     12'h002: rdata = {61'd0, frm};
    12'h003: rdata = {56'd0, frm, fflags};
    12'h30A: rdata = {63'd0, mfiom};                      12'h10A: rdata = {63'd0, sfiom};
    12'h180: rdata = satp_o;                              12'h301: rdata = MISA;
    12'h302: rdata = {48'd0, medeleg};                    12'h303: rdata = pos(dlg);
    12'hB00, 12'hC00: rdata = cycle;                      12'hC01: rdata = time_i;
    12'hB02, 12'hC02: rdata = instret;                    12'hF14: rdata = HART_ID;
    12'h3A0: rdata = pmpcfg;
    12'h3B0, 12'h3B1, 12'h3B2, 12'h3B3, 12'h3B4, 12'h3B5, 12'h3B6, 12'h3B7: rdata = PMP ? {10'd0, pa_rd} : 64'd0;
    default: rdata = 64'd0;               // implemented as read-only zero, or absent (decided in ID)
  endcase

  // set/clear on mip works on the software bit of SEIP, not on the external line
  wire [63:0] old = (addr == 12'h344) ? {rdata[63:10], seip_sw, rdata[8:0]} : rdata;
  wire [63:0] nv  = (fn == 2'b01) ? wsrc : (fn == 2'b10) ? (old | wsrc) : (old & ~wsrc);
  wire [5:0]  nvi = {nv[11], nv[9], nv[7], nv[5], nv[3], nv[1]};

  // ---- traps -----------------------------------------------------------------
  wire [63:0] dlg_pos = pos(dlg);
  wire to_s = (priv != PRV_M) && (trap_irq ? dlg_pos[{2'd0, trap_cause}] : medeleg[trap_cause]);
  wire [63:0] tv = to_s ? stvec : mtvec;
  assign trap_vec = {tv[63:2], 2'b00} + ((tv[0] && trap_irq) ? {58'd0, trap_cause, 2'b00} : 64'd0);

  // ---- interrupts: MEI MSI MTI SEI SSI STI, machine level first ----------------
  wire [5:0] act = ip & ie, am = act & ~dlg, as = act & dlg;
  wire       en_m = (priv != PRV_M) || mie, en_s = (priv == PRV_U) || (priv == PRV_S && sie);
  wire       m_go = en_m && (am != 6'd0);
  wire [5:0] sel  = m_go ? am : as;
  assign irq_req   = m_go || (en_s && (as != 6'd0));
  assign irq_cause = sel[5] ? 4'd11 : sel[1] ? 4'd3 : sel[3] ? 4'd7 : sel[4] ? 4'd9 : sel[0] ? 4'd1 : 4'd5;

  assign mepc_o = mepc; assign sepc_o = sepc; assign priv_o = priv; assign priv_d_o = mprv ? mpp : priv;
  assign tvm_o = tvm; assign tw_o = tw; assign tsr_o = tsr; assign sum_o = sum; assign mxr_o = mxr;
  assign cnt_ok = {3{priv == PRV_M}} | (mcen & ({3{priv == PRV_S}} | scen));

  // CSRRS/CSRRC on pmpaddr act on the value read, so the grain bits can change the stored ones
  always_ff @(posedge clk) begin
    pmp_upd <= PMP && !rst && we && addr[11:5] == 7'b0011101;
    if (rst) begin pcfg <= '0; padr <= '0; end
    else if (PMP && we) begin
      if (addr == 12'h3A0) begin
        for (int i = 0; i < 8; i++) if (!pcfg[i][7]) pcfg[i] <= cfg_legal(nv[8*i +: 8]);
      end
      if (addr[11:3] == 9'h076 && !pa_lock) padr[pi] <= nv[53:0];
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      priv <= PRV_M; mpp <= PRV_U; {sie, mie, spie, mpie, spp, mprv, sum, mxr, tvm, tw, tsr} <= '0;
      medeleg <= '0; mideleg <= '0; ie <= '0; {ssip, stip, seip_sw} <= '0;
      mtvec <= '0; stvec <= '0; mscratch <= '0; sscratch <= '0; mepc <= '0; sepc <= '0; mtval <= '0; stval <= '0;
      mcause <= '0; scause <= '0; cycle <= '0; instret <= '0; mcen <= '0; scen <= '0; satp_m <= '0; asid <= '0; ppn <= '0; fs <= '0; frm <= '0; fflags <= '0; mfiom <= 1'b0; sfiom <= 1'b0;
    end else begin
      cycle <= cycle + 64'd1;
      if (fp_done) fflags <= fflags | fp_flags;
      if (fp_wr || (fp_done && fp_flags != 5'd0)) fs <= 2'd3;
      if (retire) instret <= instret + 64'd1;
      if (trap && to_s) begin
        sepc <= {trap_epc[63:1], 1'b0}; scause <= {trap_irq, trap_cause}; stval <= trap_tval;
        spie <= sie; sie <= 1'b0; spp <= priv[0]; priv <= PRV_S;
      end else if (trap) begin
        mepc <= {trap_epc[63:1], 1'b0}; mcause <= {trap_irq, trap_cause}; mtval <= trap_tval;
        mpie <= mie; mie <= 1'b0; mpp <= priv; priv <= PRV_M;
      end else if (mret) begin
        mie <= mpie; mpie <= 1'b1; priv <= mpp; mpp <= PRV_U; if (mpp != PRV_M) mprv <= 1'b0;
      end else if (sret) begin
        sie <= spie; spie <= 1'b1; priv <= {1'b0, spp}; spp <= 1'b0; mprv <= 1'b0;
      end else if (we) case (addr)
        12'h300: begin
          {sie, mie, spie, mpie, spp} <= {nv[1], nv[3], nv[5], nv[7], nv[8]};
          {mprv, mxr, tvm, tw, tsr}   <= {nv[17], nv[19], nv[20], nv[21], nv[22]};
          sum <= MMU && nv[18]; if (FPU) fs <= nv[14:13];
          if (nv[12:11] != 2'b10) mpp <= nv[12:11];
        end
        12'h100: begin {sie, spie, spp, mxr} <= {nv[1], nv[5], nv[8], nv[19]}; sum <= MMU && nv[18]; if (FPU) fs <= nv[14:13]; end
        12'h001: begin fflags <= nv[4:0]; fs <= 2'd3; end
        12'h002: begin frm <= nv[2:0]; fs <= 2'd3; end
        12'h003: begin {frm, fflags} <= nv[7:0]; fs <= 2'd3; end
        12'h30A: mfiom <= MMU && nv[0];
        12'h10A: sfiom <= MMU && nv[0];
        12'h302: medeleg <= nv[15:0] & DELEG_MASK;
        12'h303: mideleg <= {nv[9], nv[5], nv[1]};
        12'h304: ie <= nvi;
        12'h104: ie <= (ie & ~dlg) | (nvi & dlg);
        12'h305: mtvec <= {nv[63:2], 1'b0, nv[0]};
        12'h105: stvec <= {nv[63:2], 1'b0, nv[0]};
        12'h306: mcen <= nv[2:0];
        12'h106: scen <= nv[2:0];
        12'h340: mscratch <= nv;
        12'h140: sscratch <= nv;
        12'h341: mepc <= {nv[63:1], 1'b0};
        12'h141: sepc <= {nv[63:1], 1'b0};
        12'h342: mcause <= {nv[63], nv[3:0]};
        12'h142: scause <= {nv[63], nv[3:0]};
        12'h343: mtval <= nv;
        12'h143: stval <= nv;
        12'h344: {seip_sw, stip, ssip} <= {nv[9], nv[5], nv[1]};
        12'h144: if (mideleg[0]) ssip <= nv[1];
        12'h180: if (MMU && nv[62:60] == 3'd0) {satp_m, asid, ppn} <= {nv[63], nv[59:0]};  // Bare or Sv39
        12'hB00: cycle <= nv;
        12'hB02: instret <= nv;
        default: ;
      endcase
    end
  end
endmodule
