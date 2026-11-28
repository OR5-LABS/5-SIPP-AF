// ============================================================================
// five_sipp_af_csr.sv — RV64 CSR file with M+S+U + PMP + HPM + trap delegation.
//
//   • All CSRs are 64-bit.
//   • PMP layout (RV64): pmpcfg0 (0x3A0) packs all 8 byte-cfgs.  pmpaddr0..7 at 0x3B0..7.
//   • MISA encodes MXL=10 (RV64) in bits [63:62], plus extension bits.
//   • Counters are single 64-bit registers (no _H aliases in RV64).
// ============================================================================

`default_nettype none

module five_sipp_af_csr
  import five_sipp_af_pkg::*;
#(parameter HART_ID = 0)
(
  input  logic        clk, rst,

  input  logic        csr_we,
  input  logic [11:0] csr_addr,
  input  logic [2:0]  csr_op,
  input  logic [63:0] csr_wdata,
  input  logic        csr_no_write,     // CSRRS/CSRRC[I] with rs1/zimm == 0
  output logic [63:0] csr_rdata,
  output logic        csr_illegal,

  input  logic        trap_en,
  input  logic [63:0] trap_cause,
  input  logic [63:0] trap_pc,
  input  logic [63:0] trap_tval,
  output logic [63:0] tvec_out,

  input  logic        mret_en,
  input  logic        sret_en,
  output logic [63:0] epc_out,

  input  logic        mtip, msip, meip, seip,
  input  logic [63:0] time_i,          // Sstc: machine time for stimecmp compare
  output logic        int_pending,
  output logic [63:0] int_cause,

  input  logic        instret_inc,

  // PMP config exported as PACKED vectors (entry i in bits [i*W +: W]).  Packed
  // buses are used across the module boundary because iverilog does not reliably
  // propagate unpacked-array ports, which silently delivered X to the PMP
  // checker and denied every S-mode access (M-mode masked the bug via bypass).
  output logic [PMP_N*8-1:0]  pmpcfg_out,
  output logic [PMP_N*64-1:0] pmpaddr_out,

  output logic [63:0] satp_out,           // for MMU
  output logic        mstatus_mxr_out,
  output logic        mstatus_sum_out,
  output logic        mstatus_tvm_out,    // trap S-mode satp / SFENCE.VMA
  output logic        mstatus_tsr_out,    // trap S-mode SRET

  output logic [2:0]  frm_out,            // 'D' extension dynamic rounding mode
  output logic [1:0]  mstatus_fs_out,     // mstatus.FS (0 = FP disabled)
  input  logic        fp_dirty_i,         // an FP register is being written: FS <- Dirty
  input  logic [4:0]  fp_flags_i,         // per-op FP exception flags (from FPU)
  input  logic        fp_flags_we,        // accumulate fp_flags_i into fflags

  output priv_t       priv_out
);

  // Floating-point CSRs ('D' extension).  fcsr = {frm[2:0], fflags[4:0]}.
  localparam ADDR_FFLAGS    = 12'h001;
  localparam ADDR_FRM       = 12'h002;
  localparam ADDR_FCSR      = 12'h003;

  localparam ADDR_SSTATUS   = 12'h100;
  localparam ADDR_SIE       = 12'h104;
  localparam ADDR_STVEC     = 12'h105;
  localparam ADDR_SSCRATCH  = 12'h140;
  localparam ADDR_SEPC      = 12'h141;
  localparam ADDR_SCAUSE    = 12'h142;
  localparam ADDR_STVAL     = 12'h143;
  localparam ADDR_SIP       = 12'h144;
  localparam ADDR_SATP      = 12'h180;
  localparam ADDR_STIMECMP  = 12'h14D;   // Sstc: supervisor timer-compare

  localparam ADDR_MSTATUS   = 12'h300;
  localparam ADDR_MISA      = 12'h301;
  localparam ADDR_MEDELEG   = 12'h302;
  localparam ADDR_MIDELEG   = 12'h303;
  localparam ADDR_MIE       = 12'h304;
  localparam ADDR_MTVEC     = 12'h305;
  localparam ADDR_MSCRATCH  = 12'h340;
  localparam ADDR_MEPC      = 12'h341;
  localparam ADDR_MCAUSE    = 12'h342;
  localparam ADDR_MTVAL     = 12'h343;
  localparam ADDR_MIP       = 12'h344;

  localparam ADDR_PMPCFG0   = 12'h3A0;

  localparam ADDR_MCYCLE    = 12'hB00;
  localparam ADDR_MINSTRET  = 12'hB02;
  localparam ADDR_MHPM3     = 12'hB03;

  localparam ADDR_MHARTID   = 12'hF14;
  localparam ADDR_MVENDORID = 12'hF11;
  localparam ADDR_MARCHID   = 12'hF12;
  localparam ADDR_MIMPID    = 12'hF13;

  // mstatus writable mask — same fields as RV32; in RV64 also UXL/SXL in [33:32]/[35:34]
  // but we hardwire those to 10 (RV64).  Writable: SIE, MIE, SPIE, MPIE, SPP,
  // MPP, FS (14:13), SUM (18), MXR (19), TVM (20), TSR (22).  TW (21), MPRV are
  // read-only 0.  SD (63) is derived from FS.  sstatus also shows the read-only UXL field ([33:32]).
  localparam logic [63:0] MSTATUS_WMASK = 64'h0000_0000_005C_79AA;
  localparam logic [63:0] SSTATUS_RMASK = 64'h0000_0003_000C_6122;
  localparam logic [63:0] SSTATUS_WMASK = 64'h0000_0000_000C_6122;

  // MISA: MXL=10 (RV64) in [63:62]; bits set: A(0), C(2), D(3), F(5), I(8), M(12), S(18), U(20)
  localparam logic [63:0] MISA_VAL = 64'h8000_0000_0014_112D;

  logic [63:0] mstatus_r;
  logic        ssip_r;          // mip.SSIP: software-writable S-mode software interrupt
  logic [63:0] medeleg_r, mideleg_r, mie_r;
  logic [63:0] mtvec_r, mscratch_r, mepc_r, mcause_r, mtval_r;
  logic [63:0] stvec_r, sscratch_r, sepc_r, scause_r, stval_r;
  logic [63:0] satp_r;          // 0 = bare mode (no translation)
  logic [63:0] stimecmp_r;      // Sstc: supervisor timer-compare
  logic [4:0]  fflags_r;        // {NV,DZ,OF,UF,NX}
  logic [2:0]  frm_r;           // rounding mode
  logic [63:0] mcycle_r, minstret_r, mhpm3_r;

  logic [7:0]  pmpcfg_r  [0:PMP_N-1];
  logic [63:0] pmpaddr_r [0:PMP_N-1];

  priv_t       priv_r;

  // Sstc: supervisor timer interrupt pending = (time >= stimecmp).
  // Per the Sstc spec this drives mip.STIP (bit 5) as a read-only view.
  logic sstc_stip;
  assign sstc_stip = (time_i >= stimecmp_r);

  // mip combinational view
  logic [63:0] mip_comb;
  always_comb begin
    mip_comb       = 64'h0;
    mip_comb[1]    = ssip_r;         // SSIP (written via mip, or sip when delegated)
    mip_comb[3]    = msip;
    mip_comb[5]    = sstc_stip;      // Sstc supervisor-timer pending
    mip_comb[7]    = mtip;
    mip_comb[9]    = seip;
    mip_comb[11]   = meip;
  end

  // sstatus = mstatus & SSTATUS_RMASK
  logic [63:0] sstatus_r;
  wire         mstatus_sd = (mstatus_r[14:13] == 2'b11);
  always_comb sstatus_r = (mstatus_r & SSTATUS_RMASK) | {mstatus_sd, 63'b0};
  assign mstatus_fs_out = mstatus_r[14:13];
  logic [63:0] sie_r, sip_r;
  always_comb sie_r = mie_r    & mideleg_r;
  always_comb sip_r = mip_comb & mideleg_r;

  // Illegal CSR access (raised as an illegal-instruction trap by the core):
  //   * csr_addr[9:8] encodes the lowest privilege allowed to access the CSR;
  //     accessing it from a lower privilege is illegal (e.g. U-mode reading
  //     sstatus or writing mscratch).
  //   * csr_addr[11:10] == 2'b11 marks a read-only CSR; any access that
  //     writes it (CSRRW/CSRRWI always, CSRRS/CSRRC[I] with a nonzero source)
  //     is illegal.
  always_comb begin
    csr_illegal = (priv_r < csr_addr[9:8]) ||
                  ((csr_addr[11:10] == 2'b11) && !csr_no_write) ||
                  // mstatus.TVM: S-mode access to satp traps.
                  ((csr_addr == ADDR_SATP) && (priv_r == PRIV_S) && mstatus_r[20]) ||
                  // FP CSRs trap while mstatus.FS is Off
                  ((csr_addr == ADDR_FFLAGS || csr_addr == ADDR_FRM || csr_addr == ADDR_FCSR) &&
                   (mstatus_r[14:13] == 2'b00));
  end

  // Read mux
  always_comb begin
    case (csr_addr)
      ADDR_FFLAGS   : csr_rdata = {59'h0, fflags_r};
      ADDR_FRM      : csr_rdata = {61'h0, frm_r};
      ADDR_FCSR     : csr_rdata = {56'h0, frm_r, fflags_r};

      ADDR_SSTATUS  : csr_rdata = sstatus_r;
      ADDR_SIE      : csr_rdata = sie_r;
      ADDR_STVEC    : csr_rdata = stvec_r;
      ADDR_SSCRATCH : csr_rdata = sscratch_r;
      ADDR_SEPC     : csr_rdata = sepc_r;
      ADDR_SCAUSE   : csr_rdata = scause_r;
      ADDR_STVAL    : csr_rdata = stval_r;
      ADDR_SIP      : csr_rdata = sip_r;
      ADDR_SATP     : csr_rdata = satp_r;
      ADDR_STIMECMP : csr_rdata = stimecmp_r;

      ADDR_MSTATUS  : csr_rdata = {mstatus_sd, mstatus_r[62:0]};
      ADDR_MISA     : csr_rdata = MISA_VAL;
      ADDR_MEDELEG  : csr_rdata = medeleg_r;
      ADDR_MIDELEG  : csr_rdata = mideleg_r;
      ADDR_MIE      : csr_rdata = mie_r;
      ADDR_MTVEC    : csr_rdata = mtvec_r;
      ADDR_MSCRATCH : csr_rdata = mscratch_r;
      ADDR_MEPC     : csr_rdata = mepc_r;
      ADDR_MCAUSE   : csr_rdata = mcause_r;
      ADDR_MTVAL    : csr_rdata = mtval_r;
      ADDR_MIP      : csr_rdata = mip_comb;

      ADDR_PMPCFG0  : csr_rdata = {pmpcfg_r[7], pmpcfg_r[6], pmpcfg_r[5], pmpcfg_r[4],
                                   pmpcfg_r[3], pmpcfg_r[2], pmpcfg_r[1], pmpcfg_r[0]};

      12'h3B0       : csr_rdata = pmpaddr_r[0];
      12'h3B1       : csr_rdata = pmpaddr_r[1];
      12'h3B2       : csr_rdata = pmpaddr_r[2];
      12'h3B3       : csr_rdata = pmpaddr_r[3];
      12'h3B4       : csr_rdata = pmpaddr_r[4];
      12'h3B5       : csr_rdata = pmpaddr_r[5];
      12'h3B6       : csr_rdata = pmpaddr_r[6];
      12'h3B7       : csr_rdata = pmpaddr_r[7];

      ADDR_MCYCLE   : csr_rdata = mcycle_r;
      ADDR_MINSTRET : csr_rdata = minstret_r;
      ADDR_MHPM3    : csr_rdata = mhpm3_r;

      ADDR_MHARTID  : csr_rdata = 64'(HART_ID);
      ADDR_MVENDORID: csr_rdata = 64'h0;
      ADDR_MARCHID  : csr_rdata = 64'h0;
      ADDR_MIMPID   : csr_rdata = 64'h0001_0000;

      default       : csr_rdata = 64'h0;
    endcase
  end

  logic [63:0] wdata_eff, csr_new;
  always_comb begin
    wdata_eff = (csr_op[2]) ? {59'b0, csr_wdata[4:0]} : csr_wdata;
    case (csr_op)
      CSR_RW,  CSR_RWI : csr_new = wdata_eff;
      CSR_RS,  CSR_RSI : csr_new = csr_rdata | wdata_eff;
      CSR_RC,  CSR_RCI : csr_new = csr_rdata & ~wdata_eff;
      default          : csr_new = csr_rdata;
    endcase
  end

  // Trap delegation decision
  logic        is_int;
  logic [4:0]  cause_idx_exc;
  logic [3:0]  cause_idx_int;
  logic        deleg_to_s;
  always_comb begin
    is_int        = trap_cause[63];
    cause_idx_exc = trap_cause[4:0];
    cause_idx_int = trap_cause[3:0];
    if (priv_r == PRIV_M) begin
      deleg_to_s = 1'b0;
    end else if (is_int) begin
      deleg_to_s = mideleg_r[cause_idx_int];
    end else begin
      deleg_to_s = medeleg_r[cause_idx_exc];
    end
  end

  logic [63:0] mtvec_base, stvec_base;
  always_comb mtvec_base = {mtvec_r[63:2], 2'b00};
  always_comb stvec_base = {stvec_r[63:2], 2'b00};

  always_comb begin
    if (trap_en) begin
      if (deleg_to_s) begin
        if (stvec_r[1:0] == 2'b01 && is_int)
          tvec_out = stvec_base + {56'h0, cause_idx_int, 2'b00};
        else
          tvec_out = stvec_base;
      end else begin
        if (mtvec_r[1:0] == 2'b01 && is_int)
          tvec_out = mtvec_base + {56'h0, cause_idx_int, 2'b00};
        else
          tvec_out = mtvec_base;
      end
    end else begin
      tvec_out = mtvec_base;
    end
  end

  always_comb begin
    if      (mret_en) epc_out = mepc_r;
    else if (sret_en) epc_out = sepc_r;
    else              epc_out = 64'h0;
  end

  // Interrupt detection
  logic [63:0] m_active, s_active;
  always_comb begin
    m_active = mip_comb & mie_r & ~mideleg_r;
    s_active = mip_comb & mie_r &  mideleg_r;
  end
  logic m_globally_enabled, s_globally_enabled;
  always_comb begin
    m_globally_enabled = (priv_r != PRIV_M) || mstatus_r[3];
    s_globally_enabled = (priv_r == PRIV_U) ||
                         ((priv_r == PRIV_S) && mstatus_r[1]);
  end
  always_comb begin
    int_pending = 1'b0;
    int_cause   = 64'h0;
    if (m_globally_enabled && (|m_active)) begin
      int_pending = 1'b1;
      if      (m_active[11]) int_cause = CAUSE_INT_MEXT;
      else if (m_active[3])  int_cause = CAUSE_INT_MSW;
      else if (m_active[7])  int_cause = CAUSE_INT_MTIMER;
      else if (m_active[9])  int_cause = CAUSE_INT_SEXT;
      else if (m_active[5])  int_cause = CAUSE_INT_STIMER;  // Sstc taken in M
      else if (m_active[1])  int_cause = CAUSE_INT_SSW;
    end else if (s_globally_enabled && (|s_active)) begin
      int_pending = 1'b1;
      if      (s_active[9])  int_cause = CAUSE_INT_SEXT;
      else if (s_active[1])  int_cause = CAUSE_INT_SSW;
      else if (s_active[5])  int_cause = CAUSE_INT_STIMER;
    end
  end

  assign priv_out        = priv_r;
  assign satp_out        = satp_r;
  assign frm_out         = frm_r;
  assign mstatus_mxr_out = mstatus_r[19];      // bit 19 = MXR
  assign mstatus_sum_out = mstatus_r[18];      // bit 18 = SUM
  assign mstatus_tvm_out = mstatus_r[20];      // bit 20 = TVM
  assign mstatus_tsr_out = mstatus_r[22];      // bit 22 = TSR

  integer po;
  always_comb begin
    for (po = 0; po < PMP_N; po = po + 1) begin
      pmpcfg_out [po*8  +: 8]  = pmpcfg_r [po];
      pmpaddr_out[po*64 +: 64] = pmpaddr_r[po];
    end
  end

  integer pi;
  always_ff @(posedge clk) begin
    if (rst) begin
      mstatus_r  <= 64'h0000_000A_0000_3800;  // SXL=10, UXL=10, MPP=11, FS=Initial
      ssip_r     <= 1'b0;
      medeleg_r  <= 64'h0; mideleg_r <= 64'h0;
      mie_r      <= 64'h0; mtvec_r   <= 64'h0;
      mscratch_r <= 64'h0; mepc_r    <= 64'h0;
      mcause_r   <= 64'h0; mtval_r   <= 64'h0;
      stvec_r    <= 64'h0; sscratch_r<= 64'h0;
      sepc_r     <= 64'h0; scause_r  <= 64'h0; stval_r <= 64'h0;
      mcycle_r   <= 64'h0; minstret_r<= 64'h0; mhpm3_r <= 64'h0;
      satp_r     <= 64'h0;                       // bare mode after reset
      stimecmp_r <= 64'hFFFF_FFFF_FFFF_FFFF;     // Sstc: no S-timer pending at reset
      fflags_r   <= 5'h0;  frm_r <= 3'h0;
      priv_r     <= PRIV_M;
      for (pi = 0; pi < PMP_N; pi = pi + 1) begin
        pmpcfg_r [pi] <= 8'h0;
        pmpaddr_r[pi] <= 64'h0;
      end
    end else begin
      mcycle_r <= mcycle_r + 64'h1;
      if (instret_inc) begin
        minstret_r <= minstret_r + 64'h1;
        mhpm3_r    <= mhpm3_r    + 64'h1;
      end

      if (trap_en) begin
        if (deleg_to_s) begin
          sepc_r           <= {trap_pc[63:1], 1'b0};
          scause_r         <= trap_cause;
          stval_r          <= trap_tval;
          mstatus_r[5]     <= mstatus_r[1];
          mstatus_r[1]     <= 1'b0;
          mstatus_r[8]     <= priv_r[0];
          priv_r           <= PRIV_S;
        end else begin
          mepc_r           <= {trap_pc[63:1], 1'b0};
          mcause_r         <= trap_cause;
          mtval_r          <= trap_tval;
          mstatus_r[7]     <= mstatus_r[3];
          mstatus_r[3]     <= 1'b0;
          mstatus_r[12:11] <= priv_r;
          priv_r           <= PRIV_M;
        end
      end else if (mret_en) begin
        mstatus_r[3]     <= mstatus_r[7];
        mstatus_r[7]     <= 1'b1;
        mstatus_r[12:11] <= 2'b00;
        priv_r           <= priv_t'(mstatus_r[12:11]);
      end else if (sret_en) begin
        mstatus_r[1]     <= mstatus_r[5];
        mstatus_r[5]     <= 1'b1;
        mstatus_r[8]     <= 1'b0;
        priv_r           <= priv_t'({1'b0, mstatus_r[8]});
      end else if (csr_we) begin
        case (csr_addr)
          ADDR_FFLAGS   : fflags_r <= csr_new[4:0];
          ADDR_FRM      : frm_r    <= csr_new[2:0];
          ADDR_FCSR     : begin fflags_r <= csr_new[4:0]; frm_r <= csr_new[7:5]; end
          ADDR_MSTATUS  : mstatus_r <= (mstatus_r & ~MSTATUS_WMASK) |
                                       (csr_new   &  MSTATUS_WMASK);
          ADDR_SSTATUS  : mstatus_r <= (mstatus_r & ~SSTATUS_WMASK) |
                                       (csr_new   &  SSTATUS_WMASK);
          ADDR_MEDELEG  : medeleg_r <= csr_new & 64'h0000_B3FF;
          ADDR_MIDELEG  : mideleg_r <= csr_new & 64'h0000_0222;
          ADDR_MIE      : mie_r     <= csr_new & 64'h0000_0AAA;
          ADDR_MIP      : ssip_r    <= csr_new[1];   // only SSIP is writable
          ADDR_SIP      : if (mideleg_r[1]) ssip_r <= csr_new[1];
          ADDR_MTVEC    : mtvec_r   <= {csr_new[63:2], csr_new[1:0] & 2'b01};
          ADDR_MSCRATCH : mscratch_r <= csr_new;
          ADDR_MEPC     : mepc_r    <= {csr_new[63:1], 1'b0};
          ADDR_MCAUSE   : mcause_r  <= csr_new;
          ADDR_MTVAL    : mtval_r   <= csr_new;
          ADDR_SIE      : mie_r     <= (mie_r & ~mideleg_r) | (csr_new & mideleg_r);
          ADDR_STVEC    : stvec_r   <= {csr_new[63:2], csr_new[1:0] & 2'b01};
          ADDR_SSCRATCH : sscratch_r<= csr_new;
          ADDR_SEPC     : sepc_r    <= {csr_new[63:1], 1'b0};
          ADDR_SCAUSE   : scause_r  <= csr_new;
          ADDR_STVAL    : stval_r   <= csr_new;
          ADDR_SATP     : satp_r <= csr_new;
          ADDR_STIMECMP : stimecmp_r <= csr_new;    // Sstc
          ADDR_PMPCFG0  : begin
            if (!pmpcfg_r[0][7]) pmpcfg_r[0] <= csr_new[ 7: 0];
            if (!pmpcfg_r[1][7]) pmpcfg_r[1] <= csr_new[15: 8];
            if (!pmpcfg_r[2][7]) pmpcfg_r[2] <= csr_new[23:16];
            if (!pmpcfg_r[3][7]) pmpcfg_r[3] <= csr_new[31:24];
            if (!pmpcfg_r[4][7]) pmpcfg_r[4] <= csr_new[39:32];
            if (!pmpcfg_r[5][7]) pmpcfg_r[5] <= csr_new[47:40];
            if (!pmpcfg_r[6][7]) pmpcfg_r[6] <= csr_new[55:48];
            if (!pmpcfg_r[7][7]) pmpcfg_r[7] <= csr_new[63:56];
          end
          12'h3B0: if (!pmpcfg_r[0][7]) pmpaddr_r[0] <= csr_new;
          12'h3B1: if (!pmpcfg_r[1][7]) pmpaddr_r[1] <= csr_new;
          12'h3B2: if (!pmpcfg_r[2][7]) pmpaddr_r[2] <= csr_new;
          12'h3B3: if (!pmpcfg_r[3][7]) pmpaddr_r[3] <= csr_new;
          12'h3B4: if (!pmpcfg_r[4][7]) pmpaddr_r[4] <= csr_new;
          12'h3B5: if (!pmpcfg_r[5][7]) pmpaddr_r[5] <= csr_new;
          12'h3B6: if (!pmpcfg_r[6][7]) pmpaddr_r[6] <= csr_new;
          12'h3B7: if (!pmpcfg_r[7][7]) pmpaddr_r[7] <= csr_new;
          ADDR_MCYCLE   : mcycle_r   <= csr_new;
          ADDR_MINSTRET : minstret_r <= csr_new;
          default: ;
        endcase
      end else if (fp_flags_we) begin
        // Accumulate FP exception flags from a retiring FP op (lowest priority;
        // an explicit csrw fflags/fcsr in the same cycle wins).
        fflags_r <= fflags_r | fp_flags_i;
      end
      // FS <- Dirty whenever FP state is modified (FP register write, fflags
      // accumulate, fcsr/fflags/frm CSR write).  Lowest priority except that it
      // overrides a same-cycle mstatus write of FS.
      if (fp_dirty_i || fp_flags_we ||
          (csr_we && (mstatus_r[14:13] != 2'b00) && (csr_addr == ADDR_FFLAGS || csr_addr == ADDR_FRM || csr_addr == ADDR_FCSR)))
        mstatus_r[14:13] <= 2'b11;
    end
  end

endmodule

`default_nettype wire
