// ============================================================================
// five_sipp_af_core.sv — 5-SIPP-AF RV64IMAC 5-stage in-order pipeline.
// Same skeleton as Five-SIPP-ES but 64-bit datapath, RV64 memory widths, RV64 CSR.
// ============================================================================

`default_nettype none

module five_sipp_af_core
  import five_sipp_af_pkg::*;
#(parameter RESET_ADDR = 64'h0, parameter int HART_ID = 0,
  parameter bit FAST_STORE = 0)       // 1: bus never refuses a write
(
  input  logic        clk, rst,
  output logic [63:0] imem_addr,
  input  logic [31:0] imem_rdata,         // instruction word(s); RVC is expanded inline in IF
  output logic [63:0] dmem_addr,
  output logic [63:0] dmem_wdata,
  output logic [7:0]  dmem_be,
  output logic        dmem_we,
  output logic        dmem_re,
  input  logic [63:0] dmem_rdata,
  // optional same-cycle (falling-edge) read path for plain loads
  input  logic        dmem_fast_ok,
  input  logic [63:0] dmem_fast_rdata,
  input  logic        dmem_valid,
  input  logic        mtip, msip, meip, seip,
  input  logic [63:0] time_i,           // Sstc: machine time for stimecmp compare
  // External snoop-invalidate (SMP coherence).  When another hart commits a
  // store to the word this hart holds an LR reservation on, the wrapper pulses
  // snoop_we with snoop_addr = that store's address, breaking the reservation
  // so a racing SC correctly fails.  Single-hart instantiators tie these to 0.
  input  logic        snoop_we,
  input  logic [63:0] snoop_addr,
  output logic        amo_busy,         // high while this hart is mid AMO RMW
  output logic        halted
);

  // ==========================================================================
  // IF
  // ==========================================================================
  logic [63:0] pc_if, pc_if_next;
  logic        ex_redirect;
  logic [63:0] ex_target;
  logic        stall_if, stall_id, flush_id, flush_ex;
  logic        hz_stall_if, hz_stall_id, hz_flush_id;   // from integer hazard unit
  logic        fp_load_use;                              // FP load-use (FLD -> FP use)
  logic        mem_stall, full_stall;
  logic        div_stall;          // declared here, driven below
  logic        fdiv_stall;         // FP divide/sqrt multi-cycle stall
  logic        ifetch_stall;       // IF-stage Sv39 walk in progress (holds pipe)
  assign full_stall = mem_stall | div_stall | fdiv_stall | ifetch_stall;

  // -----------------------------------------------------------------------
  // Forward declarations -- required by stricter SV elaborators (slang,
  // Vivado XSV2012) that flag use-before-decl errors.  These signals are
  // driven by sub-blocks lower in the file but referenced above.
  // -----------------------------------------------------------------------
  logic [63:0] csr_satp;
  logic        csr_mxr, csr_sum;
  logic        csr_tvm, csr_tsr;       // mstatus.TVM / mstatus.TSR
  logic [63:0] mmu_resp_paddr;
  logic        walker_cycle;
  logic        cboz_stall;             // Zicboz cbo.zero multi-beat FSM stall
  logic        is_rvc;                 // fetched instruction is 16-bit RVC (IF)

  // Speculative fetch: forward declarations from the BP block at the bottom.
  logic        bpred_predicted_taken;
  logic [63:0] bpred_predicted_target;

  always_comb begin
    if      (full_stall)             pc_if_next = pc_if;
    else if (ex_redirect)            pc_if_next = ex_target;
    else if (stall_if)               pc_if_next = pc_if;
    else if (bpred_predicted_taken)  pc_if_next = bpred_predicted_target;
    else                             pc_if_next = pc_if + (is_rvc ? 64'd2 : 64'd4);
  end

  always_ff @(posedge clk) begin
    if (rst) pc_if <= RESET_ADDR;
    else     pc_if <= pc_if_next;
  end

  // ==========================================================================
  // IF — Sv39 instruction-fetch translation.
  //
  // The instruction fetch presents a VIRTUAL pc_if.  A dedicated instruction
  // MMU (I-TLB + shared page walker) translates it to the physical address that
  // indexes IRAM port A.  Because port A is a COMBINATIONAL read, on an I-TLB
  // hit the translated PA is available in the same cycle and fetch proceeds with
  // zero added latency.  On an I-TLB miss the walker runs on the (idle) data bus
  // and `ifetch_stall` freezes the pipeline until the translation settles; the
  // resolved PPN is then cached in the I-TLB.  When satp.MODE==0 or in M-mode
  // the I-MMU is a pass-through (imm_paddr == pc_if).
  //
  // A fetch that resolves to a page fault (unmapped or no-execute page) sets
  // `if_page_fault`; the faulting VA and cause-12 are latched into IF/ID with
  // the (bubble) instruction and delivered as an instruction page fault when it
  // reaches EX (see ex_trap_en).  The fetched instruction bits are irrelevant on
  // a faulting fetch — the pipeline slot carries only the fault.
  // ==========================================================================
  logic [63:0] imm_paddr;      // translated physical fetch address
  logic        imm_resp_valid;
  logic        imm_resp_fault;
  logic [3:0]  imm_resp_cause;
  logic [63:0] imm_walker_addr;
  logic        imm_walker_re;
  logic        imm_walker_rdata_valid;   // walker data belongs to the I-walker
  logic        walker_cycle_i;           // registered: last dmem cycle was I-walk

  // The I-MMU issues a translation request whenever we are fetching under
  // translation (MODE==8, priv!=M).  We suppress the request while a data-side
  // walk owns the bus so the two walkers never contend (data has priority; the
  // pipeline is stalled during a data walk anyway, so IF is held regardless).
  logic        imm_req_valid;
  assign imm_req_valid = !mmu_walker_re && !walker_cycle;  // I-walk only when D-bus free

  five_sipp_af_mmu u_immu (
    .clk(clk), .rst(rst),
    .satp           (csr_satp),
    .priv           (csr_priv),
    .mxr            (csr_mxr),
    .sum            (csr_sum),
    .is_inst_fetch  (1'b1),
    .req_valid      (imm_req_valid),
    .req_vaddr      (pc_if),
    .req_is_write   (1'b0),
    .tlb_flush      (mmu_flush),
    .flush_vaddr    (mmu_flush_vaddr),
    .flush_asid     (mmu_flush_asid),
    .flush_all_addr (mmu_flush_all_addr),
    .flush_all_asid (mmu_flush_all_asid),
    .walker_addr    (imm_walker_addr),
    .walker_re      (imm_walker_re),
    .walker_rdata   (dmem_rdata),
    .walker_valid   (imm_walker_rdata_valid),
    .resp_paddr     (imm_paddr),
    .resp_valid     (imm_resp_valid),
    .resp_fault     (imm_resp_fault),
    .resp_cause     (imm_resp_cause)
  );

  // walker_cycle_i: the previous dmem cycle was an I-walk request, so this
  // cycle's registered dmem_valid belongs to the I-walker (mirror of the
  // data-side walker_cycle).
  always_ff @(posedge clk) begin
    if (rst) walker_cycle_i <= 1'b0;
    else     walker_cycle_i <= imm_walker_re;
  end
  assign imm_walker_rdata_valid = dmem_valid && walker_cycle_i;

  // Stall the pipeline whenever the I-walker is running (issuing PT reads) OR the
  // translation has not settled yet this cycle.  A settled fetch means resp_valid
  // with the walker idle; only then is imm_paddr the true PA (or a fault).
  logic imm_settled;
  assign imm_settled = imm_resp_valid && !imm_walker_re;
  // Only stall for translation when enabled (otherwise imm_resp_valid tracks
  // req_valid and never blocks).  Also do not fight a data-side walk: when the
  // D-bus is busy, ifetch simply holds via full_stall(mem_stall) instead.
  assign ifetch_stall = imm_req_valid && !imm_settled;

  // Instruction page fault detected on a settled fetch translation.
  logic        if_page_fault;
  logic [63:0] if_fault_va;
  logic [3:0]  if_fault_cause;
  assign if_page_fault  = imm_settled && imm_resp_fault;
  assign if_fault_va    = pc_if;
  assign if_fault_cause = imm_resp_cause;   // 12 for I-fetch

  assign imem_addr = imm_paddr;

  // ==========================================================================
  // IF — decompress pass: if the fetched word's low 2 bits are not 11, the
  // lower 16 bits are a compressed (RVC) instruction.  Expand it inline.
  // Instruction memory returns the 32 bits at any halfword address, so an
  // RVC instruction advances the PC by 2 and a 32-bit instruction may start on
  // a 2-byte boundary (and straddle a 64-bit memory word).  The RVC flag rides
  // down the pipe (ifid_rvc/idex_rvc) so the fall-through / link address is
  // pc+2 for compressed instructions (c.jal/c.jalr link, not-taken branches).
  // ==========================================================================
  logic [31:0] expanded_instr;
  logic        rvc_illegal;
  five_sipp_af_compress u_compress (
    .instr16        (imem_rdata[15:0]),
    .instr32        (expanded_instr),
    .is_compressed  (is_rvc),
    .decomp_illegal (rvc_illegal)
  );

  logic [31:0] fetched_instr;
  assign fetched_instr = is_rvc ? expanded_instr : imem_rdata;

  // --------------------------------------------------------------------------
  // IF-stage prediction.  JAL / Bxx targets come from the fetched instruction,
  // Bxx direction from 2-bit counters, returns from a return-address stack; the
  // BTB serves other indirect jumps only.  EX checks every prediction.
  // --------------------------------------------------------------------------
  logic        btb_taken;
  logic [63:0] btb_tgt;
  logic [1:0]  bht [0:255];
  logic [63:0] ras [0:7];
  logic [2:0]  ras_ptr;
  logic [3:0]  ras_cnt;
  wire f_jal   = fetched_instr[6:0] == 7'b1101111;
  wire f_jalr  = fetched_instr[6:0] == 7'b1100111;
  wire f_br    = fetched_instr[6:0] == 7'b1100011;
  wire rd_link = (fetched_instr[11:7]  == 5'd1) || (fetched_instr[11:7]  == 5'd5);
  wire rs_link = (fetched_instr[19:15] == 5'd1) || (fetched_instr[19:15] == 5'd5);
  wire f_ret   = f_jalr && rs_link && !rd_link;
  wire f_call  = (f_jal || f_jalr) && rd_link;
  wire ras_hit = f_ret && (ras_cnt != 4'd0);
  wire [63:0] f_imm = f_jal
    ? {{44{fetched_instr[31]}}, fetched_instr[19:12], fetched_instr[20], fetched_instr[30:21], 1'b0}
    : {{52{fetched_instr[31]}}, fetched_instr[7], fetched_instr[30:25], fetched_instr[11:8], 1'b0};
  wire [63:0] f_seq_pc = pc_if + (is_rvc ? 64'd2 : 64'd4);

  assign bpred_predicted_taken  = !if_page_fault &&
      (f_jal || (f_br && bht[pc_if[8:1]][1]) || ras_hit || (f_jalr && btb_taken));
  assign bpred_predicted_target = (f_jal || f_br) ? pc_if + f_imm
                                : ras_hit ? ras[ras_ptr - 3'd1] : btb_tgt;

  always_ff @(posedge clk) begin
    if (rst) begin
      ras_ptr <= 3'd0; ras_cnt <= 4'd0;
    end else if (!full_stall && !ex_redirect && !stall_if && !if_page_fault) begin
      if (f_call) begin
        ras[ras_ptr] <= f_seq_pc;
        ras_ptr      <= ras_ptr + 3'd1;
        if (ras_cnt != 4'd8) ras_cnt <= ras_cnt + 4'd1;
      end else if (ras_hit) begin
        ras_ptr <= ras_ptr - 3'd1;
        ras_cnt <= ras_cnt - 4'd1;
      end
    end
  end

  initial for (int i = 0; i < 256; i++) bht[i] = 2'b01;   // weakly not-taken
  always_ff @(posedge clk)
    if (!rst && idex_valid && idex_ctrl.is_branch && !full_stall) begin
      if (branch_taken) begin
        if (bht[idex_pc[8:1]] != 2'b11) bht[idex_pc[8:1]] <= bht[idex_pc[8:1]] + 2'b01;
      end else if (bht[idex_pc[8:1]] != 2'b00) bht[idex_pc[8:1]] <= bht[idex_pc[8:1]] - 2'b01;
    end

  // ==========================================================================
  // IF/ID register
  // ==========================================================================
  logic [63:0] ifid_pc;
  logic        ifid_valid;
  logic [31:0] ifid_instr;
  logic        ifid_bp_taken;       // predictor said "taken" for this fetch
  logic [63:0] ifid_bp_target;      // predicted target (only meaningful if bp_taken)
  logic        ifid_rvc;            // instruction was fetched as 16-bit RVC
  logic        ifid_ifault;         // this fetch took an instruction page fault
  logic [63:0] ifid_ifault_va;      // faulting virtual PC (-> stval)
  logic [3:0]  ifid_ifault_cause;   // 12 (instruction page fault)
  localparam logic [31:0] NOP_INSTR = 32'h0000_0013;

  logic flush_ifid;
  assign flush_ifid = ex_redirect && !full_stall;

  always_ff @(posedge clk) begin
    if (rst) begin
      ifid_pc <= 64'h0; ifid_valid <= 1'b0; ifid_instr <= NOP_INSTR;
      ifid_bp_taken <= 1'b0; ifid_bp_target <= 64'h0; ifid_rvc <= 1'b0;
      ifid_ifault <= 1'b0; ifid_ifault_va <= 64'h0; ifid_ifault_cause <= 4'h0;
    end else if (full_stall) begin
      // hold
    end else if (flush_ifid) begin
      ifid_pc <= 64'h0; ifid_valid <= 1'b0; ifid_instr <= NOP_INSTR;
      ifid_bp_taken <= 1'b0; ifid_bp_target <= 64'h0; ifid_rvc <= 1'b0;
      ifid_ifault <= 1'b0; ifid_ifault_va <= 64'h0; ifid_ifault_cause <= 4'h0;
    end else if (stall_if) begin
      // hold
    end else begin
      ifid_pc        <= pc_if;
      ifid_valid     <= 1'b1;
      // A faulting fetch carries a NOP payload; the fault flag drives the trap.
      ifid_instr     <= if_page_fault ? NOP_INSTR : fetched_instr;
      ifid_bp_taken  <= bpred_predicted_taken;
      ifid_bp_target <= bpred_predicted_target;
      ifid_rvc       <= is_rvc;
      ifid_ifault       <= if_page_fault;
      ifid_ifault_va    <= if_fault_va;
      ifid_ifault_cause <= if_fault_cause;
    end
  end

  // ==========================================================================
  // ID
  // ==========================================================================
  logic [4:0]  id_rs1, id_rs2, id_rd;
  logic [63:0] id_imm;
  ctrl_t       id_ctrl;
  logic [11:0] id_csr_addr;
  logic [2:0]  id_funct3;
  logic [6:0]  id_funct7;
  logic [4:0]  id_amo_op;
  priv_t       id_priv;

  logic [63:0] id_rs1_data, id_rs2_data;

  logic        wb_reg_we;
  logic [4:0]  wb_rd;
  logic [63:0] wb_wdata;

  five_sipp_af_decode u_decode (
    .instr    (ifid_instr),
    .priv     (id_priv),
    .rs1      (id_rs1),     .rs2      (id_rs2),     .rd       (id_rd),
    .imm      (id_imm),     .ctrl     (id_ctrl),
    .csr_addr (id_csr_addr),.funct3   (id_funct3),  .funct7   (id_funct7),
    .amo_op   (id_amo_op)
  );

  five_sipp_af_regfile u_regfile (
    .clk      (clk),
    .we       (wb_reg_we),
    .rs1      (id_rs1),     .rs2      (id_rs2),     .rd       (wb_rd),
    .wdata    (wb_wdata),
    .rs1_data (id_rs1_data),.rs2_data (id_rs2_data)
  );

  // ---- 'D' extension: floating-point register file ----
  logic        wb_freg_we;
  logic [4:0]  wb_frd;
  logic [63:0] wb_fwdata;
  logic [63:0] id_frs1_data, id_frs2_data, id_frs3_data;
  wire  [4:0]  id_rs3 = ifid_instr[31:27];   // FMA third source

  five_sipp_af_fregfile u_fregfile (
    .clk      (clk),
    .we       (wb_freg_we),
    .rs1      (id_rs1),     .rs2      (id_rs2),     .rs3 (id_rs3),
    .rd       (wb_frd),
    .wdata    (wb_fwdata),
    .rs1_data (id_frs1_data), .rs2_data (id_frs2_data), .rs3_data (id_frs3_data)
  );

  // ==========================================================================
  // ID/EX
  // ==========================================================================
  logic [63:0] idex_pc;
  logic [31:0] idex_instr;
  logic [63:0] idex_rs1_data, idex_rs2_data;
  logic [63:0] idex_frs1_data, idex_frs2_data, idex_frs3_data;   // F operands (+FMA rs3)
  logic [4:0]  idex_rs3;
  logic [4:0]  idex_rs1, idex_rs2, idex_rd;
  logic [63:0] idex_imm;
  ctrl_t       idex_ctrl;
  logic [11:0] idex_csr_addr;
  logic [2:0]  idex_funct3;
  logic        idex_valid;
  logic        idex_bp_taken;       // predictor's verdict at fetch time
  logic        idex_rvc;            // 16-bit (RVC) instruction: next PC is pc+2
  logic [63:0] idex_bp_target;      // predictor's target
  logic        idex_ifault;         // instruction page fault carried from IF
  logic [63:0] idex_ifault_va;      // faulting virtual PC (-> stval)
  logic [3:0]  idex_ifault_cause;   // 12 (instruction page fault)

  logic flush_idex;
  // NOTE: never flush IDEX while the pipeline is frozen by a full_stall.
  // The load-use hazard asserts flush_id to inject a bubble into EX *as the
  // load advances into MEM*.  But if MEM is busy (full_stall from a prior
  // multi-cycle memory op), the load cannot advance yet — flushing here would
  // silently drop the load (its ctrl) before it ever reaches MEM.  This is
  // exactly what broke LR.D in amo_basic (seed SD stalls MEM, the following
  // LR.D + dependent SUB triggers load-use, LR got flushed away).  Gating the
  // whole flush with !full_stall makes IDEX simply hold during the freeze.
  assign flush_idex = (flush_id || ex_redirect) && !full_stall;

  always_ff @(posedge clk) begin
    if (rst || flush_idex) begin
      idex_pc <= 64'h0; idex_instr <= NOP_INSTR;
      idex_rs1_data <= 64'h0; idex_rs2_data <= 64'h0;
      idex_frs1_data <= 64'h0; idex_frs2_data <= 64'h0; idex_frs3_data <= 64'h0;
      idex_rs3 <= 5'h0;
      idex_rs1 <= 5'h0; idex_rs2 <= 5'h0; idex_rd <= 5'h0;
      idex_imm <= 64'h0; idex_ctrl <= '0;
      idex_csr_addr <= 12'h0; idex_funct3 <= 3'h0; idex_valid <= 1'b0;
      idex_bp_taken <= 1'b0; idex_bp_target <= 64'h0; idex_rvc <= 1'b0;
      idex_ifault <= 1'b0; idex_ifault_va <= 64'h0; idex_ifault_cause <= 4'h0;
    end else if (full_stall || stall_id) begin
      // hold
    end else begin
      idex_pc        <= ifid_pc;
      idex_instr     <= ifid_instr;
      idex_rs1_data  <= id_rs1_data;
      idex_rs2_data  <= id_rs2_data;
      idex_frs1_data <= id_frs1_data;
      idex_frs2_data <= id_frs2_data;
      idex_frs3_data <= id_frs3_data;
      idex_rs3       <= id_rs3;
      idex_rs1       <= id_rs1;
      idex_rs2       <= id_rs2;
      idex_rd        <= id_rd;
      idex_imm       <= id_imm;
      idex_ctrl      <= id_ctrl;
      idex_csr_addr  <= id_csr_addr;
      idex_funct3    <= id_funct3;
      idex_valid     <= ifid_valid;
      idex_bp_taken  <= ifid_bp_taken;
      idex_bp_target <= ifid_bp_target;
      idex_rvc       <= ifid_rvc;
      idex_ifault       <= ifid_ifault;
      idex_ifault_va    <= ifid_ifault_va;
      idex_ifault_cause <= ifid_ifault_cause;
    end
  end

  // ==========================================================================
  // EX
  // ==========================================================================
  logic [63:0] ex_fwd_rs1, ex_fwd_rs2;

  logic        exmem_valid, exmem_reg_write;
  logic [4:0]  exmem_rd;
  logic [63:0] exmem_result;
  logic        memwb_valid, memwb_reg_write;
  logic [4:0]  memwb_rd;
  logic [63:0] memwb_result;

  // Forwarded EX/MEM result.  For a store-conditional the architected rd value
  // is the 0/1 success code (computed in MEM), NOT the ALU address that sits in
  // exmem_result.  A dependent op immediately after SC (e.g. `bnez rd`) must be
  // forwarded that code.  is_sc / sc_fail are driven in the MEM block below.
  logic        is_sc, sc_fail;        // fwd-decl (assigned in MEM stage)
  logic [63:0] exmem_fwd_result;
  assign exmem_fwd_result = is_sc ? {63'h0, sc_fail} : exmem_result;

  // A load-use hazard exists for anything that writes back memory-read data:
  // plain loads (is_load) AND read-modify-write AMOs (AMOSWAP/AMOADD/... which
  // set wb_sel=WB_MEM but not is_load).  Without including the AMOs, a dependent
  // op right after e.g. AMOSWAP would be forwarded the EX-stage ALU result (the
  // address) instead of the loaded old value.
  logic idex_is_load_producer;
  assign idex_is_load_producer = idex_ctrl.is_load ||
                                 (idex_ctrl.is_amo && idex_ctrl.mem_read &&
                                  idex_ctrl.wb_sel == WB_MEM);

  five_sipp_af_hazard u_hazard (
    .idex_valid       (idex_valid),
    .idex_mem_read    (idex_is_load_producer),
    .idex_rd          (idex_rd),
    .exmem_valid      (exmem_valid),
    .exmem_reg_write  (exmem_reg_write),
    .exmem_rd         (exmem_rd),
    .exmem_result     (exmem_fwd_result),
    .memwb_valid      (memwb_valid),
    .memwb_reg_write  (memwb_reg_write),
    .memwb_rd         (memwb_rd),
    .memwb_result     (memwb_result),
    .id_rs1           (id_rs1),
    .id_rs2           (id_rs2),
    .ex_rs1           (idex_rs1),
    .ex_rs2           (idex_rs2),
    .ex_rs1_orig      (idex_rs1_data),
    .ex_rs2_orig      (idex_rs2_data),
    .stall_if         (hz_stall_if),
    .stall_id         (hz_stall_id),
    .flush_id         (hz_flush_id),
    .flush_ex         (flush_ex),
    .fwd_rs1          (ex_fwd_rs1),
    .fwd_rs2          (ex_fwd_rs2)
  );

  // -------------------------------------------------------------------------
  // FP load-use hazard.  An FLD in EX produces its F-register value from
  // memory (available only at MEM/WB), so an immediately-following instruction
  // that reads that F register (fp_rs1/fp_rs2) must stall one cycle exactly
  // like the integer load-use case.  FP-arith/FMV producers do NOT need this
  // (they are covered by the EX/MEM + MEM/WB FP forwarding muxes).
  logic idex_is_fp_load;
  assign idex_is_fp_load = idex_valid && idex_ctrl.is_load && idex_ctrl.fp_reg_write;
  always_comb begin
    fp_load_use = idex_is_fp_load &&
                  ((id_ctrl.fp_rs1 && (idex_rd == id_rs1)) ||
                   (id_ctrl.fp_rs2 && (idex_rd == id_rs2)));
  end

  // Combine integer + FP hazards into the shared stall/flush controls.
  assign stall_if = hz_stall_if | fp_load_use;
  assign stall_id = hz_stall_id | fp_load_use;
  assign flush_id = hz_flush_id | fp_load_use;

  logic [63:0] alu_a, alu_b, alu_result;
  logic        alu_zero;

  always_comb begin
    if (idex_ctrl.is_auipc || idex_ctrl.is_jal) alu_a = idex_pc;
    else                                        alu_a = ex_fwd_rs1;
    alu_b = idex_ctrl.use_imm ? idex_imm : ex_fwd_rs2;
  end

  five_sipp_af_alu u_alu (.a(alu_a), .b(alu_b), .op(idex_ctrl.alu_op),
                     .result(alu_result), .zero(alu_zero));

  // =========================================================================
  // EX — 'D' extension double-precision FPU datapath.
  //
  // FP arithmetic (FADD.D/FSUB.D/FMUL.D) routes F operands through the
  // combinational five_sipp_af_fpu_dp unit, using the CSR dynamic rounding mode
  // (frm) when funct3==111, otherwise the instruction's static rm (funct3).
  // FMV.D.X / FMV.X.D are plain bit moves (no rounding).
  //
  // FP operand forwarding: an in-flight FP producer (in EX/MEM or MEM/WB)
  // that writes the same F register is forwarded into the EX FP operands so
  // back-to-back FP dependencies need no stall.  Integer operands for FMV.D.X
  // already come forwarded via ex_fwd_rs1.
  // =========================================================================
  logic [2:0]  csr_frm;                 // fwd-decl (driven by CSR block below)

  // FP result pipe destinations (fwd-decl; driven in EX/MEM + MEM/WB blocks).
  //   *_fp_result   : the FP datum (arith / move / loaded), always piped.
  //   *_fp_reg_write: destination is the F regfile (FLD/arith/FMV.D.X).
  // FMV.X.D writes an INTEGER register instead, taken from the WB_FPU mux case.
  logic        exmem_fp_reg_write;
  logic [4:0]  exmem_fp_rd;
  logic [63:0] exmem_fp_result;
  logic        memwb_fp_reg_write;
  logic [4:0]  memwb_fp_rd;
  logic [63:0] memwb_fp_result;
  logic [63:0] memwb_fpu_int_result;      // FMV.X.D value for integer WB mux
  // FP exception-flag pipe (EX-computed -> accumulate into fcsr.fflags at WB).
  logic [4:0]  exmem_fp_flags,  memwb_fp_flags;
  logic        exmem_fp_flag_v, memwb_fp_flag_v;

  logic [63:0] ex_ffwd_rs1, ex_ffwd_rs2, ex_ffwd_rs3;
  always_comb begin
    // rs1 (F) forwarding
    if      (exmem_fp_reg_write && exmem_fp_rd == idex_rs1) ex_ffwd_rs1 = exmem_fp_result;
    else if (memwb_fp_reg_write && memwb_fp_rd == idex_rs1) ex_ffwd_rs1 = memwb_fp_result;
    else                                                    ex_ffwd_rs1 = idex_frs1_data;
    // rs2 (F) forwarding
    if      (exmem_fp_reg_write && exmem_fp_rd == idex_rs2) ex_ffwd_rs2 = exmem_fp_result;
    else if (memwb_fp_reg_write && memwb_fp_rd == idex_rs2) ex_ffwd_rs2 = memwb_fp_result;
    else                                                    ex_ffwd_rs2 = idex_frs2_data;
    // rs3 (F) forwarding (fused multiply-add third operand)
    if      (exmem_fp_reg_write && exmem_fp_rd == idex_rs3) ex_ffwd_rs3 = exmem_fp_result;
    else if (memwb_fp_reg_write && memwb_fp_rd == idex_rs3) ex_ffwd_rs3 = memwb_fp_result;
    else                                                    ex_ffwd_rs3 = idex_frs3_data;
  end

  // Effective rounding mode: funct3==111 selects the CSR dynamic mode (frm).
  logic [2:0]  ex_fp_rm;
  assign ex_fp_rm = (idex_funct3 == 3'b111) ? csr_frm : idex_funct3;

  // Map the pipeline's fpu_op_t arith selector to the FPU unit's dp_op_e
  // encoding (DP_ADD=0, DP_SUB=1, DP_MUL=2).  A plain 2-bit value is used so
  // the core does not reference the fpu package type directly (keeps iverilog
  // elaboration happy); it connects to the enum port by width.
  logic [1:0]  ex_fpu_dp_op;
  always_comb begin
    case (idex_ctrl.fpu_op)
      FPU_SUB: ex_fpu_dp_op = 2'd1;   // DP_SUB
      FPU_MUL: ex_fpu_dp_op = 2'd2;   // DP_MUL
      default: ex_fpu_dp_op = 2'd0;   // DP_ADD
    endcase
  end

  logic [63:0] fpu_dp_y;
  logic [4:0]  fpu_dp_flags;
  five_sipp_af_fpu_dp u_fpu_dp (
    .op    (ex_fpu_dp_op),
    .rm    (ex_fp_rm),
    .a     (ex_ffwd_rs1),
    .b     (ex_ffwd_rs2),
    .y     (fpu_dp_y),
    .flags (fpu_dp_flags)
  );

  // Double-precision fused multiply-add.
  logic [1:0] ex_fma_op;
  always_comb begin
    case (idex_ctrl.fpu_op)
      FPU_FMSUB_D:  ex_fma_op = 2'd1;
      FPU_FNMADD_D: ex_fma_op = 2'd2;
      FPU_FNMSUB_D: ex_fma_op = 2'd3;
      default:      ex_fma_op = 2'd0;   // FMADD
    endcase
  end
  logic [63:0] fma_y;
  logic [4:0]  fma_flags;
  five_sipp_af_fpu_fma u_fpu_fma (
    .op (ex_fma_op), .rm (ex_fp_rm),
    .a (ex_ffwd_rs1), .b (ex_ffwd_rs2), .c (ex_ffwd_rs3),
    .y (fma_y), .flags (fma_flags)
  );

  // Non-arithmetic double-precision FP ops (sign-inject / min-max / compare /
  // classify).  DC_* encoding: SGNJ=0 SGNJN=1 SGNJX=2 MIN=3 MAX=4 EQ=5 LT=6
  // LE=7 CLASS=8.  Driven by width to avoid referencing the package enum here.
  logic [3:0] ex_dc_op;
  always_comb begin
    case (idex_ctrl.fpu_op)
      FPU_SGNJN: ex_dc_op = 4'd1;
      FPU_SGNJX: ex_dc_op = 4'd2;
      FPU_MIN:   ex_dc_op = 4'd3;
      FPU_MAX:   ex_dc_op = 4'd4;
      FPU_EQ:    ex_dc_op = 4'd5;
      FPU_LT:    ex_dc_op = 4'd6;
      FPU_LE:    ex_dc_op = 4'd7;
      FPU_CLASS: ex_dc_op = 4'd8;
      default:   ex_dc_op = 4'd0;   // SGNJ
    endcase
  end
  logic [63:0] dcmp_f_result, dcmp_x_result;
  logic [4:0]  dcmp_flags;
  five_sipp_af_fpu_dcmp u_fpu_dcmp (
    .op       (ex_dc_op),
    .a        (ex_ffwd_rs1),
    .b        (ex_ffwd_rs2),
    .f_result (dcmp_f_result),
    .x_result (dcmp_x_result),
    .flags    (dcmp_flags)
  );

  // Integer <-> double conversions.  CVT op: W_D=0 WU_D=1 L_D=2 LU_D=3
  // D_W=4 D_WU=5 D_L=6 D_LU=7.  Source is the F operand for double->int and the
  // (forwarded) INTEGER operand for int->double.
  // 64-bit single<->int conversions chain the exact widen/narrow (f2f) with the
  // double<->int converter (cvt): L.S/LU.S = widen(single->double) then d2i;
  // S.L/S.LU = i2d then narrow(double->single).
  wire ex_is_ls = (idex_ctrl.fpu_op == FPU_CVT_L_S) || (idex_ctrl.fpu_op == FPU_CVT_LU_S);
  wire ex_is_sl = (idex_ctrl.fpu_op == FPU_CVT_S_L) || (idex_ctrl.fpu_op == FPU_CVT_S_LU);

  logic [3:0]  ex_cvt_op;
  logic        ex_cvt_i2d;
  logic [63:0] f2f_y;            // fwd-decl (f2f drives the widen for L.S/LU.S)
  always_comb begin
    case (idex_ctrl.fpu_op)
      FPU_CVT_WU_D:              ex_cvt_op = 4'd1;
      FPU_CVT_L_D,  FPU_CVT_L_S: ex_cvt_op = 4'd2;   // d2l
      FPU_CVT_LU_D, FPU_CVT_LU_S:ex_cvt_op = 4'd3;   // d2lu
      FPU_CVT_D_W:               ex_cvt_op = 4'd4;
      FPU_CVT_D_WU:              ex_cvt_op = 4'd5;
      FPU_CVT_D_L,  FPU_CVT_S_L: ex_cvt_op = 4'd6;   // i64->double (d_l)
      FPU_CVT_D_LU, FPU_CVT_S_LU:ex_cvt_op = 4'd7;   // u64->double
      default:                   ex_cvt_op = 4'd0;   // W_D
    endcase
  end
  always_comb begin
    case (idex_ctrl.fpu_op)
      FPU_CVT_D_W, FPU_CVT_D_WU, FPU_CVT_D_L, FPU_CVT_D_LU,
      FPU_CVT_S_L, FPU_CVT_S_LU: ex_cvt_i2d = 1'b1;   // integer-sourced
      default:                   ex_cvt_i2d = 1'b0;
    endcase
  end
  logic [63:0] cvt_x_result, cvt_f_result;
  logic [4:0]  cvt_flags;
  five_sipp_af_fpu_cvt u_fpu_cvt (
    .op       (ex_cvt_op),
    .rm       (ex_fp_rm),
    // L.S/LU.S feed the widened double; i2d ops feed the integer; else the F double
    .src      (ex_is_ls ? f2f_y : (ex_cvt_i2d ? ex_fwd_rs1 : ex_ffwd_rs1)),
    .x_result (cvt_x_result),
    .f_result (cvt_f_result),
    .flags    (cvt_flags)
  );

  // --------------------------------------------------------------------------
  // Single-precision 'F' extension datapath (via the proven five_sipp_af_sp_fpu).
  // Operands are NaN-unboxed from the 64-bit F registers: a properly boxed SP
  // value has all-ones upper 32 bits; anything else feeds the canonical NaN.
  // FCVT.S.W/S.WU take an INTEGER source (low 32 bits of the integer operand).
  // --------------------------------------------------------------------------
  wire [31:0] sp_unbox_rs1 = (ex_ffwd_rs1[63:32] == 32'hFFFF_FFFF) ? ex_ffwd_rs1[31:0]
                                                                   : 32'h7FC0_0000;
  wire [31:0] sp_unbox_rs2 = (ex_ffwd_rs2[63:32] == 32'hFFFF_FFFF) ? ex_ffwd_rs2[31:0]
                                                                   : 32'h7FC0_0000;
  wire        sp_int_src = (idex_ctrl.fp_sp_op == SP_FCVT_SW)
                         || (idex_ctrl.fp_sp_op == SP_FCVT_SWU);
  wire [31:0] sp_unbox_rs3 = (ex_ffwd_rs3[63:32] == 32'hFFFF_FFFF) ? ex_ffwd_rs3[31:0]
                                                                   : 32'h7FC0_0000;
  wire [31:0] sp_a = sp_int_src ? ex_fwd_rs1[31:0] : sp_unbox_rs1;
  wire [31:0] sp_b = sp_unbox_rs2;
  logic [31:0] sp_y;
  logic [4:0]  sp_flags;
  five_sipp_af_sp_fpu #(.DIVSQRT(0)) u_sp_fpu (   // FDIV.S/FSQRT.S handled by iterative unit
    .op    (idex_ctrl.fp_sp_op),         // connect by width to fpu_op_e
    .rm    (ex_fp_rm),
    .a     (sp_a), .b (sp_b), .c (sp_unbox_rs3),   // c = FMA third operand
    .y     (sp_y), .flags (sp_flags)
  );
  // Float format conversions FCVT.S.D / FCVT.D.S, and the widen/narrow legs of
  // the 64-bit single<->int chains.  op=1 widens (single->double), op=0 narrows.
  //   D.S, L.S, LU.S -> widen the (unboxed) single;  S.D -> narrow the F double;
  //   S.L, S.LU      -> narrow cvt's i2d double result.
  wire        f2f_op = (idex_ctrl.fpu_op == FPU_CVT_D_S) || ex_is_ls;   // 1 = widen
  wire [63:0] f2f_a  = ex_is_sl ? cvt_f_result
                     : (idex_ctrl.fpu_op == FPU_CVT_S_D) ? ex_ffwd_rs1
                     : {32'h0, sp_unbox_rs1};
  logic [4:0]  f2f_flags;
  five_sipp_af_fpu_f2f u_fpu_f2f (
    .op (f2f_op), .rm (ex_fp_rm), .a (f2f_a), .y (f2f_y), .flags (f2f_flags)
  );

  // SP result routed to F (boxed) or integer rd (compare/class/cvt-to-int).
  logic [63:0] sp_result;
  always_comb begin
    unique case (idex_ctrl.fp_sp_op)
      SP_FEQ, SP_FLT, SP_FLE: sp_result = {63'b0, sp_y[0]};             // 0/1
      SP_FCLASS:              sp_result = {54'b0, sp_y[9:0]};           // mask
      SP_FCVT_WS, SP_FCVT_WUS:sp_result = {{32{sp_y[31]}}, sp_y};       // sign-ext int
      default:                sp_result = {32'hFFFF_FFFF, sp_y};        // NaN-box (F)
    endcase
  end

  // EX-stage FP result: arithmetic -> FPU output; moves -> raw bit copies.
  //   FMV.X.D : F[rs1] bits into integer rd  (uses forwarded F rs1).
  //   FMV.D.X : X[rs1] bits into F rd         (uses forwarded integer rs1).
  // Note: fpu_dp_flags (NV/DZ/OF/UF/NX) are produced by the unit but not yet
  // accumulated into fcsr.fflags; the fcsr/frm CSRs are SW read/write and frm
  // steers rounding.  fflags accumulation is a follow-on (does not affect the
  // arithmetic result checked here).
  // -------------------------------------------------------------------------
  // Multi-cycle FP divide / square root (iterative units, start/busy/done).
  // Mirrors the integer divider's stall: the op holds in EX (fdiv_stall) until
  // the active unit pulses done, at which point its result is latched onward.
  // -------------------------------------------------------------------------
  wire ex_is_fdiv_sp = idex_valid && (idex_ctrl.fpu_op == FPU_FDIV_S || idex_ctrl.fpu_op == FPU_FSQRT_S);
  wire ex_is_fdiv_dp = idex_valid && (idex_ctrl.fpu_op == FPU_FDIV_D || idex_ctrl.fpu_op == FPU_FSQRT_D);
  wire ex_is_fdiv    = ex_is_fdiv_sp || ex_is_fdiv_dp;
  wire ex_is_fsqrt   = (idex_ctrl.fpu_op == FPU_FSQRT_S) || (idex_ctrl.fpu_op == FPU_FSQRT_D);
  logic        sp_fds_busy, sp_fds_done, dp_fds_busy, dp_fds_done, fdiv_inflight;
  logic [31:0] sp_fds_y;   logic [4:0] sp_fds_flags;
  logic [63:0] dp_fds_y;   logic [4:0] dp_fds_flags;
  wire fdiv_busy = sp_fds_busy | dp_fds_busy;
  wire fdiv_done = sp_fds_done | dp_fds_done;
  wire fdiv_start = ex_is_fdiv && !fdiv_busy && !fdiv_inflight;
  assign fdiv_stall = ex_is_fdiv && !fdiv_done;
  always_ff @(posedge clk) begin
    if (rst)             fdiv_inflight <= 1'b0;
    else if (fdiv_start) fdiv_inflight <= 1'b1;
    else if (fdiv_done)  fdiv_inflight <= 1'b0;
  end
  five_sipp_af_sp_fdivsqrt u_sp_fds (
    .clk(clk), .rst(rst), .start(fdiv_start && ex_is_fdiv_sp), .is_sqrt(ex_is_fsqrt),
    .rm(ex_fp_rm), .a(sp_unbox_rs1), .b(sp_unbox_rs2),
    .busy(sp_fds_busy), .done(sp_fds_done), .y(sp_fds_y), .flags(sp_fds_flags)
  );
  five_sipp_af_fdivsqrt_dp u_dp_fds (
    .clk(clk), .rst(rst), .start(fdiv_start && ex_is_fdiv_dp), .is_sqrt(ex_is_fsqrt),
    .rm(ex_fp_rm), .a(ex_ffwd_rs1), .b(ex_ffwd_rs2),
    .busy(dp_fds_busy), .done(dp_fds_done), .y(dp_fds_y), .flags(dp_fds_flags)
  );

  logic [63:0] ex_fp_result;
  always_comb begin
    if (idex_ctrl.fp_is_sp) ex_fp_result = sp_result;
    else case (idex_ctrl.fpu_op)
      FPU_MVXD: ex_fp_result = ex_ffwd_rs1;   // F -> X, bit-exact
      FPU_MVDX: ex_fp_result = ex_fwd_rs1;    // X -> F, bit-exact
      FPU_MVXW: ex_fp_result = {{32{ex_ffwd_rs1[31]}}, ex_ffwd_rs1[31:0]}; // FMV.X.W
      FPU_MVWX: ex_fp_result = {32'hFFFF_FFFF, ex_fwd_rs1[31:0]};          // FMV.W.X box
      FPU_ADD, FPU_SUB, FPU_MUL:
                ex_fp_result = fpu_dp_y;
      FPU_FMADD_D, FPU_FMSUB_D, FPU_FNMADD_D, FPU_FNMSUB_D:
                ex_fp_result = fma_y;
      FPU_FDIV_S, FPU_FSQRT_S:
                ex_fp_result = {32'hFFFF_FFFF, sp_fds_y};  // boxed single
      FPU_FDIV_D, FPU_FSQRT_D:
                ex_fp_result = dp_fds_y;
      FPU_SGNJ, FPU_SGNJN, FPU_SGNJX, FPU_MIN, FPU_MAX:
                ex_fp_result = dcmp_f_result;  // F destination
      FPU_EQ, FPU_LT, FPU_LE, FPU_CLASS:
                ex_fp_result = dcmp_x_result;  // integer destination (via WB_FPU)
      FPU_CVT_D_W, FPU_CVT_D_WU, FPU_CVT_D_L, FPU_CVT_D_LU:
                ex_fp_result = cvt_f_result;   // int -> double (F destination)
      FPU_CVT_W_D, FPU_CVT_WU_D, FPU_CVT_L_D, FPU_CVT_LU_D:
                ex_fp_result = cvt_x_result;   // double -> int (integer dest)
      FPU_CVT_S_D, FPU_CVT_D_S, FPU_CVT_S_L, FPU_CVT_S_LU:
                ex_fp_result = f2f_y;          // -> F: format conv / i64->single
      FPU_CVT_L_S, FPU_CVT_LU_S:
                ex_fp_result = cvt_x_result;   // single -> i64 (integer dest)
      default:  ex_fp_result = 64'h0;
    endcase
  end

  // Per-op FP exception flags + a valid pulse, computed in EX and piped to WB
  // where they accumulate into fcsr.fflags (in program order, at retire).
  //   arithmetic (ADD/SUB/MUL) -> fpu_dp_flags;  MIN/MAX + compares -> dcmp_flags
  //   moves / sign-inject / classify raise no flags.
  logic [4:0] ex_fp_flags;
  logic       ex_fp_flag_valid;
  always_comb begin
    if (idex_ctrl.fp_is_sp) begin
      ex_fp_flags = sp_flags; ex_fp_flag_valid = 1'b1;
    end else
    case (idex_ctrl.fpu_op)
      FPU_ADD, FPU_SUB, FPU_MUL:
        begin ex_fp_flags = fpu_dp_flags; ex_fp_flag_valid = 1'b1; end
      FPU_FMADD_D, FPU_FMSUB_D, FPU_FNMADD_D, FPU_FNMSUB_D:
        begin ex_fp_flags = fma_flags;    ex_fp_flag_valid = 1'b1; end
      FPU_FDIV_S, FPU_FSQRT_S:
        begin ex_fp_flags = sp_fds_flags; ex_fp_flag_valid = fdiv_done; end
      FPU_FDIV_D, FPU_FSQRT_D:
        begin ex_fp_flags = dp_fds_flags; ex_fp_flag_valid = fdiv_done; end
      FPU_MIN, FPU_MAX, FPU_EQ, FPU_LT, FPU_LE:
        begin ex_fp_flags = dcmp_flags;   ex_fp_flag_valid = 1'b1; end
      FPU_CVT_W_D, FPU_CVT_WU_D, FPU_CVT_L_D, FPU_CVT_LU_D,
      FPU_CVT_D_W, FPU_CVT_D_WU, FPU_CVT_D_L, FPU_CVT_D_LU:
        begin ex_fp_flags = cvt_flags;    ex_fp_flag_valid = 1'b1; end
      FPU_CVT_S_D, FPU_CVT_D_S:
        begin ex_fp_flags = f2f_flags;    ex_fp_flag_valid = 1'b1; end
      FPU_CVT_L_S, FPU_CVT_LU_S, FPU_CVT_S_L, FPU_CVT_S_LU:
        begin ex_fp_flags = cvt_flags | f2f_flags; ex_fp_flag_valid = 1'b1; end
      default:
        begin ex_fp_flags = 5'b0;         ex_fp_flag_valid = 1'b0; end
    endcase
  end

  // ------------------------------------------------------------------------
  // Iterative divider (multi-cycle EX path for DIV/REM ops).
  // The combinational alu_result for these ops is overridden by div_result
  // once `div_done` pulses.  div_stall stalls the whole EX pipeline meanwhile.
  // ------------------------------------------------------------------------
  logic        ex_is_div;
  always_comb begin
    ex_is_div = idex_valid && !flush_idex && (
        idex_ctrl.alu_op == ALU_DIV   || idex_ctrl.alu_op == ALU_DIVU  ||
        idex_ctrl.alu_op == ALU_REM   || idex_ctrl.alu_op == ALU_REMU  ||
        idex_ctrl.alu_op == ALU_DIVW  || idex_ctrl.alu_op == ALU_DIVUW ||
        idex_ctrl.alu_op == ALU_REMW  || idex_ctrl.alu_op == ALU_REMUW);
  end

  logic        div_start, div_busy, div_done, div_inflight;
  logic [63:0] div_result;

  // Pulse start the cycle we first observe a div op in EX (no in-flight, no busy).
  assign div_start = ex_is_div && !div_busy && !div_inflight;
  // Stall the EX pipeline until the iterative divider asserts `done`.
  assign div_stall = ex_is_div && !div_done;

  always_ff @(posedge clk) begin
    if (rst || flush_idex)        div_inflight <= 1'b0;
    else if (div_start)           div_inflight <= 1'b1;
    else if (div_done)            div_inflight <= 1'b0;
  end

  five_sipp_af_div u_div (
    .clk(clk), .rst(rst || flush_idex),
    .start(div_start),
    .op(idex_ctrl.alu_op),
    .a(alu_a),
    .b(alu_b),
    .result(div_result),
    .busy(div_busy),
    .done(div_done)
  );

  // Effective ALU result feeding the rest of the EX/forward paths
  logic [63:0] eff_alu_result;
  assign eff_alu_result = (ex_is_div && div_done) ? div_result : alu_result;

  logic branch_taken;
  always_comb begin
    case (idex_funct3)
      3'b000:  branch_taken = (ex_fwd_rs1 == ex_fwd_rs2);
      3'b001:  branch_taken = (ex_fwd_rs1 != ex_fwd_rs2);
      3'b100:  branch_taken = ($signed(ex_fwd_rs1) <  $signed(ex_fwd_rs2));
      3'b101:  branch_taken = ($signed(ex_fwd_rs1) >= $signed(ex_fwd_rs2));
      3'b110:  branch_taken = (ex_fwd_rs1 <  ex_fwd_rs2);
      3'b111:  branch_taken = (ex_fwd_rs1 >= ex_fwd_rs2);
      default: branch_taken = 1'b0;
    endcase
  end

  logic [63:0] jalr_target_pre;
  logic [63:0] jalr_target;
  assign jalr_target_pre = ex_fwd_rs1 + idex_imm;
  assign jalr_target     = {jalr_target_pre[63:1], 1'b0};

  logic [63:0] ex_pc4;
  assign ex_pc4 = idex_pc + (idex_rvc ? 64'd2 : 64'd4);   // fall-through / link

  logic [63:0] branch_target;
  assign branch_target = idex_pc + idex_imm;

  logic is_ecall, is_ebreak, is_mret, is_sret, is_wfi, is_sfence;
  always_comb begin
    is_ecall  = idex_ctrl.is_system && (idex_instr[31:20] == 12'h000);
    is_ebreak = idex_ctrl.is_system && (idex_instr[31:20] == 12'h001);
    is_mret   = idex_ctrl.is_system && (idex_instr[31:20] == 12'h302);
    is_sret   = idex_ctrl.is_system && (idex_instr[31:20] == 12'h102);
    is_wfi    = idex_ctrl.is_system && (idex_instr[31:20] == 12'h105);
    // SFENCE.VMA: funct7=0b0001001, funct3=000 (rs1/rs2 vary, so match only
    // the fixed fields).  Treated as a whole-TLB flush pulse.
    is_sfence = idex_ctrl.is_system && (idex_instr[31:25] == 7'b0001001) &&
                (idex_instr[14:12] == 3'b000);
  end

  // SFENCE.VMA whole-TLB flush pulse — gated like the neighbouring system
  // instructions (valid, not stalled).  Wired into BOTH the I-side and D-side
  // MMUs.  Re-clearing valid bits is idempotent, so an over-broad pulse is
  // harmless; ASID tagging (not a satp-write auto-flush) lets context switches
  // skip the SFENCE — but only while ASIDs are not reused.  On ASID rollover
  // (reusing a value for a new address space) software must still SFENCE, else a
  // stale same-ASID entry could hit.  A satp *root* change without an SFENCE is
  // likewise a software bug per the spec, same as every superpage/ASID TLB.
  logic mmu_flush;
  assign mmu_flush = is_sfence && idex_valid && !full_stall;

  // SFENCE.VMA SELECTIVE operands (CVA6-style), valid while mmu_flush pulses:
  //   rs1 value = VA to invalidate (all-addresses when rs1==x0)
  //   rs2 value = ASID to invalidate (all-ASIDs when rs2==x0)
  logic [63:0] mmu_flush_vaddr;
  logic [15:0] mmu_flush_asid;
  logic        mmu_flush_all_addr;
  logic        mmu_flush_all_asid;
  assign mmu_flush_vaddr    = ex_fwd_rs1;
  assign mmu_flush_asid     = ex_fwd_rs2[15:0];
  assign mmu_flush_all_addr = (idex_rs1 == 5'd0);
  assign mmu_flush_all_asid = (idex_rs2 == 5'd0);

  logic        csr_we;
  logic [63:0] csr_rdata;
  logic        csr_illegal;
  logic [1:0]  csr_fs;                 // mstatus.FS
  // Any F/D instruction (loads/stores, FMA group, OP-FP) is illegal while FS=Off
  logic        fp_instr_fs_off;
  always_comb begin
    case (idex_instr[6:0])
      7'h07, 7'h27, 7'h43, 7'h47, 7'h4B, 7'h4F, 7'h53: fp_instr_fs_off = (csr_fs == 2'b00);
      default:                                         fp_instr_fs_off = 1'b0;
    endcase
  end
  logic [63:0] csr_tvec;
  logic [63:0] csr_epc;
  logic        csr_int_pending;
  logic [63:0] csr_int_cause;
  priv_t       csr_priv;
  logic [PMP_N*8-1:0]  pmpcfg_flat;
  logic [PMP_N*64-1:0] pmpaddr_flat;

  assign csr_we = idex_ctrl.is_csr && idex_valid && !full_stall;

  logic        ex_trap_en;
  logic [63:0] ex_trap_cause, ex_trap_tval;

  always_comb begin
    ex_trap_en    = 1'b0;
    ex_trap_cause = 64'h0;
    ex_trap_tval  = 64'h0;
    if (csr_int_pending && idex_valid) begin
      ex_trap_en    = 1'b1;
      ex_trap_cause = csr_int_cause;
    end else if (idex_valid && idex_ifault) begin
      // Instruction page fault (cause 12) carried from the IF-stage Sv39 walk.
      // stval = the faulting virtual PC.  This precedes any decode-time
      // exception because the faulting fetch never produced a real instruction.
      ex_trap_en    = 1'b1;
      ex_trap_cause = {60'h0, idex_ifault_cause};
      ex_trap_tval  = idex_ifault_va;
    end else if (idex_valid && is_ecall) begin
      ex_trap_en    = 1'b1;
      case (csr_priv)
        PRIV_U:  ex_trap_cause = CAUSE_ECALL_U;
        PRIV_S:  ex_trap_cause = CAUSE_ECALL_S;
        default: ex_trap_cause = CAUSE_ECALL_M;
      endcase
    end else if (idex_valid && is_ebreak) begin
      ex_trap_en    = 1'b1;
      ex_trap_cause = CAUSE_BREAKPOINT;
      ex_trap_tval  = idex_pc;
    end else if (idex_valid && (idex_ctrl.is_illegal || fp_instr_fs_off ||
                                (idex_ctrl.is_csr && csr_illegal) ||
                                ((csr_priv == PRIV_S) && csr_tvm && is_sfence) ||
                                ((csr_priv == PRIV_S) && csr_tsr && is_sret))) begin
      // csr_illegal: CSR access above the current privilege level, a write
      // to a read-only CSR, or S-mode satp access with mstatus.TVM=1 (see
      // five_sipp_af_csr.sv).  mstatus.TVM also traps S-mode SFENCE.VMA and
      // mstatus.TSR traps S-mode SRET.
      ex_trap_en    = 1'b1;
      ex_trap_cause = CAUSE_ILLEGAL;
      ex_trap_tval  = {32'h0, idex_instr};
    end
  end

  logic        mem_trap_en;
  logic [63:0] mem_trap_cause, mem_trap_tval, mem_trap_pc;

  logic        trap_en_csr;
  logic [63:0] trap_cause_csr, trap_tval_csr, trap_pc_csr;
  always_comb begin
    if (mem_trap_en) begin
      trap_en_csr    = 1'b1;
      trap_cause_csr = mem_trap_cause;
      trap_tval_csr  = mem_trap_tval;
      trap_pc_csr    = mem_trap_pc;
    end else begin
      trap_en_csr    = ex_trap_en;
      trap_cause_csr = ex_trap_cause;
      trap_tval_csr  = ex_trap_tval;
      trap_pc_csr    = idex_pc;
    end
  end

  five_sipp_af_csr #(.HART_ID(HART_ID)) u_csr (
    .clk         (clk),         .rst         (rst),
    .csr_we      (csr_we),
    .csr_addr    (idex_csr_addr),
    .csr_op      (idex_funct3),
    // CSRR[WSC]I (funct3[2]=1) take the 5-bit zimm from the rs1 field, not
    // the value of register x[rs1].
    .csr_wdata   (idex_funct3[2] ? {59'h0, idex_rs1} : ex_fwd_rs1),
    .csr_no_write(idex_funct3[1] && (idex_rs1 == 5'd0)),
    .csr_rdata   (csr_rdata),
    .csr_illegal (csr_illegal),
    .trap_en     (trap_en_csr),
    .trap_cause  (trap_cause_csr),
    .trap_pc     (trap_pc_csr),
    .trap_tval   (trap_tval_csr),
    .tvec_out    (csr_tvec),
    .mret_en     (is_mret && idex_valid && !full_stall),
    .sret_en     (is_sret && idex_valid && !full_stall),
    .epc_out     (csr_epc),
    .mtip        (mtip),        .msip        (msip),
    .meip        (meip),        .seip        (seip),
    .time_i      (time_i),
    .int_pending (csr_int_pending),
    .int_cause   (csr_int_cause),
    .instret_inc (wb_reg_we),
    .pmpcfg_out  (pmpcfg_flat),
    .pmpaddr_out (pmpaddr_flat),
    .satp_out         (csr_satp),
    .mstatus_mxr_out  (csr_mxr),
    .mstatus_sum_out  (csr_sum),
    .mstatus_tvm_out  (csr_tvm),
    .mstatus_tsr_out  (csr_tsr),
    .frm_out          (csr_frm),
    .mstatus_fs_out   (csr_fs),
    .fp_dirty_i       (idex_ctrl.fp_reg_write && idex_valid && !ex_trap_en),
    // The DP/DCMP FPUs are combinational (complete in EX), so accumulate their
    // exception flags from the EX stage — a following fsflags/csrr sees them
    // one cycle later (a WB-stage accumulate would lose the RAW hazard race).
    // In-order EX is non-speculative here (branches resolve in EX and only
    // flush YOUNGER stages), so an FP op reaching EX will retire barring a trap
    // on itself (gated by ex_trap_en); OR-accumulation is idempotent under stall.
    .fp_flags_i       (ex_fp_flags),
    .fp_flags_we      (ex_fp_flag_valid && idex_valid && !ex_trap_en),
    .priv_out    (csr_priv)
  );

  // Wires from CSR for MMU (declarations hoisted above for slang)

  assign id_priv = csr_priv;

  // EX-stage result mux for forwarding/EXMEM.  Uses the muxed ALU/div result.
  logic [63:0] ex_result;
  always_comb begin
    case (idex_ctrl.wb_sel)
      WB_CSR : ex_result = csr_rdata;
      WB_PC4 : ex_result = ex_pc4;
      WB_FPU : ex_result = ex_fp_result;   // FMV.X.D: F bits -> integer rd
      default: ex_result = eff_alu_result;
    endcase
  end

  // -------------------------------------------------------------------------
  // Speculative-fetch resolution
  //   speculated_next = what the predictor said we'd execute after idex.
  //   correct_next    = the real successor PC after idex resolves.
  //   redirect only when these disagree.  Saves a flush on correctly-
  //   predicted taken branches / jumps.
  // -------------------------------------------------------------------------
  logic [63:0] speculated_next, correct_next;
  logic        mispredict;

  always_comb begin
    speculated_next = idex_bp_taken ? idex_bp_target : ex_pc4;

    correct_next = ex_pc4;
    if (idex_valid) begin
      if      (idex_ctrl.is_jalr)                    correct_next = jalr_target;
      else if (idex_ctrl.is_jal)                     correct_next = eff_alu_result;
      else if (idex_ctrl.is_branch && branch_taken)  correct_next = branch_target;
    end

    // FENCE.I always refetches from pc+4 (already-fetched younger instructions may be stale)
    mispredict = idex_valid && ((speculated_next != correct_next) || idex_ctrl.is_fence_i);
  end

  // Pipeline redirect
  always_comb begin
    ex_redirect = 1'b0;
    ex_target   = 64'h0;
    if (full_stall) begin
      ex_redirect = 1'b0;
    end else if (trap_en_csr) begin
      ex_redirect = 1'b1;
      ex_target   = csr_tvec;
    end else if (idex_valid && (is_mret || is_sret)) begin
      ex_redirect = 1'b1;
      ex_target   = csr_epc;
    end else if (mispredict) begin
      ex_redirect = 1'b1;
      ex_target   = correct_next;
    end
  end

  // ==========================================================================
  // EX/MEM
  // ==========================================================================
  logic [63:0] exmem_pc, exmem_fwd_rs2, exmem_pc4, exmem_csr_rdata;
  logic [63:0] exmem_alu_result;
  ctrl_t       exmem_ctrl;
  logic [2:0]  exmem_funct3;
  priv_t       exmem_priv;
  logic [4:0]  exmem_amo_op;          // funct5 of the AMO (instr[31:27])

  // Only a trap (on the EX instruction itself or on the older MEM
  // instruction) or an xRET kills the EX instruction.  A plain misprediction
  // redirect must still let the EX instruction retire: a mispredicted JAL/JALR
  // writes its link register, and an older MEM op must still update the LR/SC
  // reservation (mem_retire).  Flushing EX/MEM on every redirect used to drop
  // the link write of every mispredicted JAL/JALR (riscv-tests rv64ui jal,
  // jalr, fence_i).
  logic ex_redirect_kills_ex;
  assign ex_redirect_kills_ex = trap_en_csr || (idex_valid && (is_mret || is_sret));

  logic flush_exmem;
  assign flush_exmem = flush_ex || (ex_redirect && ex_redirect_kills_ex && !full_stall);

  // Store data: FSD sources its 64-bit datum from the (forwarded) F register;
  // every other store uses the integer rs2.
  logic [63:0] ex_store_data;
  assign ex_store_data = idex_ctrl.fp_rs2 ? ex_ffwd_rs2 : ex_fwd_rs2;

  always_ff @(posedge clk) begin
    if (rst || flush_exmem) begin
      exmem_pc <= 64'h0; exmem_alu_result <= 64'h0; exmem_fwd_rs2 <= 64'h0;
      exmem_rd <= 5'h0;  exmem_ctrl <= '0; exmem_pc4 <= 64'h0;
      exmem_csr_rdata <= 64'h0; exmem_valid <= 1'b0;
      exmem_funct3 <= 3'h0; exmem_reg_write <= 1'b0;
      exmem_priv   <= PRIV_M;
      exmem_result <= 64'h0;
      exmem_amo_op <= 5'h0;
      exmem_fp_reg_write <= 1'b0; exmem_fp_rd <= 5'h0; exmem_fp_result <= 64'h0;
      exmem_fp_flags <= 5'h0; exmem_fp_flag_v <= 1'b0;
    end else if (full_stall) begin
      // hold
    end else begin
      exmem_pc         <= idex_pc;
      exmem_alu_result <= eff_alu_result;
      exmem_fwd_rs2    <= ex_store_data;
      exmem_rd         <= idex_rd;
      exmem_ctrl       <= idex_ctrl;
      exmem_pc4        <= ex_pc4;
      exmem_csr_rdata  <= csr_rdata;
      exmem_valid      <= idex_valid && !ex_trap_en;
      exmem_funct3     <= idex_funct3;
      exmem_reg_write  <= idex_ctrl.reg_write;
      exmem_priv       <= csr_priv;
      exmem_result     <= ex_result;
      exmem_amo_op     <= idex_instr[31:27];
      // FP writeback pipe.  FLD's F result is the loaded memory data (resolved
      // in MEM), so exmem_fp_result is only meaningful for FP-arith/FMV.D.X
      // producers; the forwarding muxes above never match an FLD in EX/MEM
      // because FLD data is not yet available — its consumer is guarded by the
      // FP load-use stall in the hazard logic below.
      exmem_fp_reg_write <= idex_ctrl.fp_reg_write && idex_valid && !ex_trap_en
                            && (idex_ctrl.fpu_op != FPU_NONE || idex_ctrl.fp_is_sp);
      exmem_fp_rd        <= idex_rd;
      exmem_fp_result    <= ex_fp_result;
      exmem_fp_flags     <= ex_fp_flags;
      exmem_fp_flag_v    <= ex_fp_flag_valid && idex_valid && !ex_trap_en;
    end
  end

  // ==========================================================================
  // MEM
  // ==========================================================================
  logic [63:0] mem_addr;
  logic        misalign_load, misalign_store;

  // -------------------------------------------------------------------------
  // LR/SC reservation (single global reservation, address-granular).
  //   LR.W/LR.D  : arm the reservation for its address.
  //   SC.W/SC.D  : succeeds (writes memory, rd=0) iff the reservation is valid
  //                and matches; otherwise fails (no write, rd=1).
  //   Any store (or a successful/failed SC) clears the reservation, per spec.
  // In this in-order single-hart core there is no external agent, so a matching
  // SC right after its LR always succeeds -- but we still model the state so rd
  // carries the architected 0/1 success code.
  // -------------------------------------------------------------------------
  logic        resv_valid;
  logic [63:0] resv_addr;
  logic        is_lr, sc_success;      // is_sc, sc_fail declared near hazard above
  assign mem_addr = exmem_alu_result;

  // LR/SC classification (mem_trap gating added after mem_trap_en is computed
  // below is unnecessary: a trapping op sets exmem paths dead anyway, but we
  // keep these purely address/ctrl based and let mem_trap_en suppress the
  // actual bus + retire downstream).
  assign is_lr = exmem_valid && exmem_ctrl.is_amo &&
                 exmem_ctrl.mem_read && !exmem_ctrl.mem_write;
  assign is_sc = exmem_valid && exmem_ctrl.is_amo &&
                 exmem_ctrl.mem_write && !exmem_ctrl.mem_read;
  assign sc_success = is_sc && resv_valid && (resv_addr == mem_addr);
  assign sc_fail    = is_sc && !sc_success;

  always_comb begin
    misalign_load  = 1'b0;
    misalign_store = 1'b0;
    if (exmem_valid) begin
      case (exmem_ctrl.mem_width)
        MW_HALF: begin
          misalign_load  = exmem_ctrl.mem_read  && mem_addr[0];
          misalign_store = exmem_ctrl.mem_write && mem_addr[0];
        end
        MW_WORD: begin
          misalign_load  = exmem_ctrl.mem_read  && (mem_addr[1:0] != 2'b00);
          misalign_store = exmem_ctrl.mem_write && (mem_addr[1:0] != 2'b00);
        end
        MW_DWORD: begin
          misalign_load  = exmem_ctrl.mem_read  && (mem_addr[2:0] != 3'b000);
          misalign_store = exmem_ctrl.mem_write && (mem_addr[2:0] != 3'b000);
        end
        default: ;
      endcase
    end
  end

  logic        pmp_load_ok, pmp_store_ok;
  logic [2:0]  pmp_size_log2;
  always_comb begin
    case (exmem_ctrl.mem_width)
      MW_BYTE:  pmp_size_log2 = 3'd0;
      MW_HALF:  pmp_size_log2 = 3'd1;
      MW_WORD:  pmp_size_log2 = 3'd2;
      MW_DWORD: pmp_size_log2 = 3'd3;
      default:  pmp_size_log2 = 3'd3;
    endcase
  end

  // PMP checks the physical address (post-MMU translation), per spec.
  five_sipp_af_pmp u_pmp_r (
    .pmpcfg_flat(pmpcfg_flat), .pmpaddr_flat(pmpaddr_flat),
    .addr(mmu_resp_paddr), .size_log2(pmp_size_log2),
    .acc(PMP_ACC_R), .priv(exmem_priv), .allow(pmp_load_ok)
  );
  five_sipp_af_pmp u_pmp_w (
    .pmpcfg_flat(pmpcfg_flat), .pmpaddr_flat(pmpaddr_flat),
    .addr(mmu_resp_paddr), .size_log2(pmp_size_log2),
    .acc(PMP_ACC_W), .priv(exmem_priv), .allow(pmp_store_ok)
  );

  // ----- MMU translation-settled gating (fixes the walk-completion glitch) --
  //  While the page walker is running, mmu_resp_valid==0 and mmu_resp_paddr is
  //  the *untranslated* virtual address.  Sampling PMP (or declaring a fault)
  //  on that transient makes an S-mode access spuriously trap mid-walk.  We
  //  therefore only sample PMP faults when translation has SETTLED — i.e. the
  //  MMU asserts resp_valid, the walker is idle this cycle, and the MMU itself
  //  did not raise a page fault.  A page fault from the MMU is delivered on its
  //  own settled cycle with the architectural page-fault cause.
  //  (mmu_resp_valid / mmu_resp_fault / mmu_walker_re are declared below near
  //   the MMU instance; forward-referencing nets is legal in SystemVerilog.)
  logic mmu_xlate_settled;   // paddr is the real translated PA this cycle
  logic mmu_page_fault;      // MMU raised a page fault this (settled) cycle
  assign mmu_xlate_settled = mmu_resp_valid && !mmu_walker_re && !mmu_resp_fault;
  assign mmu_page_fault    = mmu_resp_valid && !mmu_walker_re &&  mmu_resp_fault;

  logic load_fault, store_fault;
  //  PMP is checked on the settled physical address only.
  assign load_fault  = exmem_valid && exmem_ctrl.mem_read  && mmu_xlate_settled
                       && !pmp_load_ok  && !misalign_load;
  assign store_fault = exmem_valid && exmem_ctrl.mem_write && mmu_xlate_settled
                       && !pmp_store_ok && !misalign_store;

  //  MMU page fault → cause 13 (load) / 15 (store).  is_inst_fetch is 0 here
  //  (data-side MMU), so the MMU already distinguishes load vs store via
  //  req_is_write; resp_cause carries 13 or 15 accordingly.
  logic mmu_pf_load, mmu_pf_store;
  assign mmu_pf_load  = mmu_page_fault && exmem_ctrl.mem_read;
  assign mmu_pf_store = mmu_page_fault && exmem_ctrl.mem_write;

  always_comb begin
    if (misalign_load) begin
      mem_trap_en = 1'b1; mem_trap_cause = CAUSE_LOAD_ALIGN;
      mem_trap_tval = mem_addr; mem_trap_pc = exmem_pc;
    end else if (misalign_store) begin
      mem_trap_en = 1'b1; mem_trap_cause = CAUSE_STORE_ALIGN;
      mem_trap_tval = mem_addr; mem_trap_pc = exmem_pc;
    end else if (mmu_pf_load) begin
      mem_trap_en = 1'b1; mem_trap_cause = CAUSE_LOAD_PAGE;
      mem_trap_tval = mem_addr; mem_trap_pc = exmem_pc;
    end else if (mmu_pf_store) begin
      mem_trap_en = 1'b1; mem_trap_cause = CAUSE_STORE_PAGE;
      mem_trap_tval = mem_addr; mem_trap_pc = exmem_pc;
    end else if (load_fault) begin
      mem_trap_en = 1'b1; mem_trap_cause = CAUSE_LOAD_FAULT;
      mem_trap_tval = mem_addr; mem_trap_pc = exmem_pc;
    end else if (store_fault) begin
      mem_trap_en = 1'b1; mem_trap_cause = CAUSE_STORE_FAULT;
      mem_trap_tval = mem_addr; mem_trap_pc = exmem_pc;
    end else begin
      mem_trap_en = 1'b0; mem_trap_cause = 64'h0;
      mem_trap_tval = 64'h0; mem_trap_pc = 64'h0;
    end
  end

  // A CPU data access must be held in MEM until a valid response for ITS OWN
  // request comes back.  The SoC's dmem_valid is a *registered* echo of the
  // previous cycle's b_re|b_we, so in the FIRST MEM cycle of a new op it still
  // reflects the PRIOR op (e.g. a seeding store immediately before an LR to the
  // same line).  Using it raw lets a fresh read sample stale/uninitialised
  // rdata a cycle early.  We therefore always stall a mem op on its first MEM
  // cycle (request just presented, BRAM read-latency not yet elapsed) and only
  // let it complete from the second cycle on, when the incoming dmem_valid
  // truly belongs to this op.  `mem_wait_q` records "we were already stalling
  // on this same mem op last cycle", i.e. its request has been outstanding for
  // >=1 cycle.  This is what makes LR.D (and any load directly after a store)
  // wait the one BRAM read-latency cycle.
  logic mem_is_access;
  // A failed SC performs no bus transaction, so it is not a memory access and
  // must not wait for a dmem handshake (it would hang the pipeline otherwise).
  // cbo.zero has its own dedicated multi-beat FSM below, so it is excluded from
  // the normal single-access handshake.
  assign mem_is_access = (exmem_ctrl.mem_read || exmem_ctrl.mem_write)
                       && exmem_valid && !mem_trap_en && !sc_fail
                       && !exmem_ctrl.is_cboz;

  // -------------------------------------------------------------------------
  // Atomic read-modify-write (RV64A AMO<op>.W/.D) MEM-stage state machine.
  //
  //   LR.D    : plain load  (mem_read only)              -- no FSM needed.
  //   SC.D    : plain store (mem_write only)             -- no FSM needed.
  //   AMO<op> : read old -> compute op(old,rs2) -> write -- 2-phase, here.
  //
  // AMO<op> is decoded with BOTH mem_read and mem_write set.  We must NOT drive
  // dmem_re and dmem_we simultaneously (bus contention, and no place to insert
  // the ALU op).  So we sequence two single-cycle-latency BRAM transactions:
  //   phase 0 (READ) : drive dmem_re, capture the old value into amo_old.
  //   phase 1 (WRITE): drive dmem_we with amo_result = op(amo_old, rs2).
  // The old value is what gets written back to rd.  For .W ops the operation is
  // on the sign-extended low 32 bits and the write only touches those 4 bytes.
  // -------------------------------------------------------------------------
  localparam logic AMO_RD = 1'b0, AMO_WR = 1'b1;

  logic        is_amo_rmw;
  assign is_amo_rmw = exmem_valid && exmem_ctrl.is_amo
                    && exmem_ctrl.mem_read && exmem_ctrl.mem_write
                    && !mem_trap_en;

  // Expose the in-flight AMO RMW to the SMP wrapper so its bus arbiter can hold
  // the grant across the READ->WRITE pair (atomicity — the other hart must not
  // interpose a transaction between an AMO's two beats).
  assign amo_busy = is_amo_rmw;

  logic        amo_phase;             // AMO_RD / AMO_WR
  logic [63:0] amo_old;               // latched old (memory) value, raw 64-bit

  // Old value positioned to the low bits of the accessed lane, per width.
  logic [63:0] amo_old_lane;
  always_comb begin
    if (exmem_ctrl.mem_width == MW_WORD)
      amo_old_lane = mem_addr[2] ? {32'h0, amo_old[63:32]} : {32'h0, amo_old[31:0]};
    else
      amo_old_lane = amo_old;
  end

  // amo_src = rs2 operand, sign-context-normalised for the width.
  logic [63:0] amo_a, amo_b, amo_res_lane;
  assign amo_a = amo_old_lane;
  assign amo_b = exmem_fwd_rs2;

  // Compute the AMO result on the accessed width.  For .W we compute on the low
  // 32 bits; MIN/MAX signedness follows the funct5.
  logic [63:0] amo_w_res, amo_d_res;
  logic signed [31:0] amo_a_w, amo_b_w;
  logic signed [63:0] amo_a_d, amo_b_d;
  assign amo_a_w = amo_a[31:0];
  assign amo_b_w = amo_b[31:0];
  assign amo_a_d = amo_a;
  assign amo_b_d = amo_b;
  always_comb begin
    // .D (64-bit) result
    case (exmem_amo_op)
      5'b00001: amo_d_res = amo_b;                                   // SWAP
      5'b00000: amo_d_res = amo_a + amo_b;                           // ADD
      5'b00100: amo_d_res = amo_a ^ amo_b;                           // XOR
      5'b01100: amo_d_res = amo_a & amo_b;                           // AND
      5'b01000: amo_d_res = amo_a | amo_b;                           // OR
      5'b10000: amo_d_res = (amo_a_d < amo_b_d) ? amo_a : amo_b;     // MIN  (signed)
      5'b10100: amo_d_res = (amo_a_d > amo_b_d) ? amo_a : amo_b;     // MAX  (signed)
      5'b11000: amo_d_res = (amo_a   < amo_b)   ? amo_a : amo_b;     // MINU (unsigned)
      5'b11100: amo_d_res = (amo_a   > amo_b)   ? amo_a : amo_b;     // MAXU (unsigned)
      default:  amo_d_res = amo_b;
    endcase
    // .W (32-bit) result, sign-extended to 64 for the write lane replication.
    case (exmem_amo_op)
      5'b00001: amo_w_res = {{32{amo_b_w[31]}}, amo_b_w};                          // SWAP
      5'b00000: amo_w_res = {{32{1'b0}}, (amo_a_w + amo_b_w)};                     // ADD (low32)
      5'b00100: amo_w_res = {{32{1'b0}}, (amo_a[31:0] ^ amo_b[31:0])};             // XOR
      5'b01100: amo_w_res = {{32{1'b0}}, (amo_a[31:0] & amo_b[31:0])};             // AND
      5'b01000: amo_w_res = {{32{1'b0}}, (amo_a[31:0] | amo_b[31:0])};             // OR
      5'b10000: amo_w_res = {32'h0, ((amo_a_w < amo_b_w) ? amo_a[31:0] : amo_b[31:0])}; // MIN
      5'b10100: amo_w_res = {32'h0, ((amo_a_w > amo_b_w) ? amo_a[31:0] : amo_b[31:0])}; // MAX
      5'b11000: amo_w_res = {32'h0, ((amo_a[31:0] < amo_b[31:0]) ? amo_a[31:0] : amo_b[31:0])}; // MINU
      5'b11100: amo_w_res = {32'h0, ((amo_a[31:0] > amo_b[31:0]) ? amo_a[31:0] : amo_b[31:0])}; // MAXU
      default:  amo_w_res = {{32{amo_b_w[31]}}, amo_b_w};
    endcase
  end
  assign amo_res_lane = (exmem_ctrl.mem_width == MW_WORD) ? amo_w_res : amo_d_res;

  // Completion tracking.  A single non-AMO access takes one stall cycle (the
  // registered BRAM latency).  An AMO takes the READ access, then the WRITE
  // access, and only completes when the WRITE returns valid.
  logic mem_wait_q;                   // request outstanding >=1 cycle this phase
  logic mem_phase_done;               // this cycle a valid returns for the phase
  logic mem_op_done;                  // the whole MEM op is finished

  assign mem_phase_done = mem_wait_q && dmem_valid && !walker_cycle;

  // Non-AMO op: done when its single access completes.
  // AMO op: done only when the WRITE phase (amo_phase==AMO_WR) completes.
  // FAST_STORE: a plain store is finished in the cycle it drives the write
  // (dmem_we already implies translation settled and no fault).  Only for a
  // bus that accepts every write at once, so not for the SMP arbiter.
  logic fast_store_done;
  assign fast_store_done = FAST_STORE && exmem_valid && exmem_ctrl.mem_write &&
                           !exmem_ctrl.mem_read && !exmem_ctrl.is_cboz && !is_sc &&
                           dmem_we && !mmu_walker_re;

  logic fast_load_done;
  assign fast_load_done = dmem_fast_ok && exmem_valid && exmem_ctrl.mem_read &&
                          !exmem_ctrl.mem_write && !is_amo_rmw && !is_lr && !is_sc &&
                          !exmem_ctrl.is_cboz && dmem_re && !mmu_walker_re &&
                          !imm_walker_re && !mem_wait_q;

  assign mem_op_done = is_amo_rmw
                     ? (mem_phase_done && amo_phase == AMO_WR)
                     : ((mem_is_access && mem_phase_done) || fast_store_done || fast_load_done);

  // mem_stall holds the pipeline until the CPU's own dmem transaction completes.
  // cbo.zero holds via its own multi-beat FSM (cboz_stall).
  assign mem_stall = (mem_is_access && !mem_op_done) || cboz_stall;

  always_ff @(posedge clk) begin
    if (rst) begin
      mem_wait_q <= 1'b0;
      amo_phase  <= AMO_RD;
      amo_old    <= 64'h0;
    end else if (is_amo_rmw) begin
      // ---- READ phase ----
      if (amo_phase == AMO_RD) begin
        if (mem_phase_done) begin
          amo_old    <= dmem_rdata;   // capture old value
          amo_phase  <= AMO_WR;       // advance to write
          mem_wait_q <= 1'b0;         // restart wait-counter for write access
        end else begin
          mem_wait_q <= 1'b1;         // read request now outstanding
        end
      end
      // ---- WRITE phase ----
      else begin
        if (mem_phase_done) begin
          amo_phase  <= AMO_RD;       // op complete, reset for next AMO
          mem_wait_q <= 1'b0;
        end else begin
          mem_wait_q <= 1'b1;         // write request now outstanding
        end
      end
    end else begin
      // Plain load / store single-access handshake.
      amo_phase <= AMO_RD;
      if (mem_op_done)         mem_wait_q <= 1'b0;
      else if (mem_is_access)  mem_wait_q <= 1'b1;
      else                     mem_wait_q <= 1'b0;
    end
  end

  // -------------------------------------------------------------------------
  // Reservation bookkeeping.  Retire pulse = the MEM op finishes this cycle
  // (mem_op_done) and is not being flushed / trapped.  Update once per op.
  // -------------------------------------------------------------------------
  logic mem_retire;
  assign mem_retire = mem_op_done && !flush_exmem && !mem_trap_en;

  always_ff @(posedge clk) begin
    if (rst) begin
      resv_valid <= 1'b0;
      resv_addr  <= 64'h0;
    end else if (mem_retire) begin
      if (is_lr) begin
        resv_valid <= 1'b1;           // arm reservation
        resv_addr  <= mem_addr;
      end else if (is_sc) begin
        resv_valid <= 1'b0;           // SC always clears the reservation
      end else if (exmem_ctrl.mem_write) begin
        // A plain store to the reserved address breaks the reservation.
        if (resv_valid && (resv_addr == mem_addr)) resv_valid <= 1'b0;
      // An external snoop (another hart's committed store to the reserved word)
      // also breaks this hart's reservation — this is what makes LR/SC coherent
      // across harts in the SMP wrapper.  On a single-hart SoC snoop_we is 0.
      end else if (snoop_we && resv_valid && (resv_addr == snoop_addr)) begin
        resv_valid <= 1'b0;
      end
    // The snoop must fire even on cycles this hart does not itself retire a MEM
    // op, so it is not gated on mem_retire (an LR arms, then the hart spins on
    // compute while the OTHER hart's store must still invalidate the reservation).
    end else if (snoop_we && resv_valid && (resv_addr == snoop_addr)) begin
      resv_valid <= 1'b0;
    end
  end

  // -------------------------------------------------------------------------
  // Zicboz cbo.zero — MEM-stage multi-beat block-zeroing FSM.
  //   Writes CBO_BEATS (=8) consecutive 64-bit zeros to the naturally-aligned
  //   CBO_BLOCK_BYTES (=64) block containing X[rs1].  Each beat is one BRAM
  //   write with all byte-enables set.  The pipeline is held (cboz_stall) until
  //   the final beat's write handshake returns.  cbo.clean/flush/inval are
  //   write-through no-ops and do not enter this FSM.
  // -------------------------------------------------------------------------
  logic        is_cboz_op;
  assign is_cboz_op = exmem_valid && exmem_ctrl.is_cboz && !mem_trap_en;

  logic [63:0] cboz_base;              // block-aligned base of the target block
  assign cboz_base = {mem_addr[63:6], 6'b000000};   // 64-byte aligned

  logic [3:0]  cboz_beat;             // 0..CBO_BEATS-1
  logic        cboz_wait_q;           // this beat's write request outstanding
  logic        cboz_done;             // whole block zeroed
  logic        cboz_beat_done;        // this beat's write handshake returned

  assign cboz_beat_done = cboz_wait_q && dmem_valid && !walker_cycle;
  assign cboz_done      = is_cboz_op && cboz_beat_done &&
                          (cboz_beat == (CBO_BEATS-1));

  assign cboz_stall = is_cboz_op && !cboz_done;

  logic [63:0] cboz_addr;
  assign cboz_addr = cboz_base + {57'h0, cboz_beat, 3'b000};   // beat*8

  always_ff @(posedge clk) begin
    if (rst) begin
      cboz_beat   <= 4'h0;
      cboz_wait_q <= 1'b0;
    end else if (is_cboz_op) begin
      if (cboz_beat_done) begin
        if (cboz_beat == (CBO_BEATS-1)) begin
          cboz_beat   <= 4'h0;        // done — reset for next cbo.zero
          cboz_wait_q <= 1'b0;
        end else begin
          cboz_beat   <= cboz_beat + 4'h1;   // advance to next beat
          cboz_wait_q <= 1'b0;               // restart wait for next beat
        end
      end else begin
        cboz_wait_q <= 1'b1;          // current beat's write outstanding
      end
    end else begin
      cboz_beat   <= 4'h0;
      cboz_wait_q <= 1'b0;
    end
  end

  // 8-bit byte enable, generated based on address LSBs and access width
  logic [7:0] mem_be;
  always_comb begin
    case (exmem_ctrl.mem_width)
      MW_BYTE:  mem_be = 8'b00000001 << mem_addr[2:0];
      MW_HALF:  mem_be = (mem_addr[2:1] == 2'b00) ? 8'b00000011 :
                         (mem_addr[2:1] == 2'b01) ? 8'b00001100 :
                         (mem_addr[2:1] == 2'b10) ? 8'b00110000 :
                                                    8'b11000000;
      MW_WORD:  mem_be = mem_addr[2] ? 8'b11110000 : 8'b00001111;
      MW_DWORD: mem_be = 8'b11111111;
      default:  mem_be = 8'b11111111;
    endcase
  end

  // Replicate write data across the 64-bit lane based on the access size
  logic [63:0] mem_wdata_aligned;
  always_comb begin
    case (exmem_ctrl.mem_width)
      MW_BYTE:  mem_wdata_aligned = {8{exmem_fwd_rs2[ 7: 0]}};
      MW_HALF:  mem_wdata_aligned = {4{exmem_fwd_rs2[15: 0]}};
      MW_WORD:  mem_wdata_aligned = {2{exmem_fwd_rs2[31: 0]}};
      default:  mem_wdata_aligned = exmem_fwd_rs2;
    endcase
  end

  // -------------------------------------------------------------------------
  // Sv39 MMU translation.  When satp.MODE == 0 (bare), this is pass-through.
  // When MODE == 8, the TLB resolves the translation on hit; on TLB miss the
  // page walker drives walker_re and uses the data bus directly (bypassing
  // its own translation).  CPU data accesses are stalled until walker is
  // idle and the MMU returns mmu_resp_valid.
  // -------------------------------------------------------------------------
  logic        mmu_req_valid;
  // mmu_resp_paddr declared above
  logic        mmu_resp_valid;
  logic        mmu_resp_fault;
  logic [3:0]  mmu_resp_cause;
  logic [63:0] mmu_walker_addr;
  logic        mmu_walker_re;

  assign mmu_req_valid = (exmem_ctrl.mem_read || exmem_ctrl.mem_write) &&
                         exmem_valid && !misalign_load && !misalign_store;

  // Track if the LAST dmem cycle was a walker request (so this cycle's
  // dmem_valid belongs to the walker, not the CPU's data op).
  // (walker_cycle declared above)
  always_ff @(posedge clk) begin
    if (rst) walker_cycle <= 1'b0;
    else     walker_cycle <= mmu_walker_re;
  end

  five_sipp_af_mmu u_mmu (
    .clk(clk), .rst(rst),
    .satp           (csr_satp),
    .priv           (exmem_priv),
    .mxr            (csr_mxr),
    .sum            (csr_sum),
    .is_inst_fetch  (1'b0),
    .req_valid      (mmu_req_valid),
    .req_vaddr      (mem_addr),
    .req_is_write   (exmem_ctrl.mem_write),
    .tlb_flush      (mmu_flush),
    .flush_vaddr    (mmu_flush_vaddr),
    .flush_asid     (mmu_flush_asid),
    .flush_all_addr (mmu_flush_all_addr),
    .flush_all_asid (mmu_flush_all_asid),
    .walker_addr    (mmu_walker_addr),
    .walker_re      (mmu_walker_re),
    .walker_rdata   (dmem_rdata),
    .walker_valid   (dmem_valid && walker_cycle),
    .resp_paddr     (mmu_resp_paddr),
    .resp_valid     (mmu_resp_valid),
    .resp_fault     (mmu_resp_fault),
    .resp_cause     (mmu_resp_cause)
  );

  // Bus arbitration: walker request wins when active.  Otherwise the CPU's
  // data access drives the bus iff the MMU has finished translating.
  logic cpu_can_access;
  assign cpu_can_access = mmu_resp_valid && !mmu_walker_re && !mmu_resp_fault;

  // AMO<op> write data: the computed result, replicated into the accessed lane.
  logic [63:0] amo_wdata_aligned;
  always_comb begin
    if (exmem_ctrl.mem_width == MW_WORD)
      amo_wdata_aligned = {2{amo_res_lane[31:0]}};
    else
      amo_wdata_aligned = amo_res_lane;
  end

  // cbo.zero writes the current beat of the (physical, block-aligned) block.
  logic [63:0] cboz_paddr;
  assign cboz_paddr = {mmu_resp_paddr[63:6], 6'b000000} + {57'h0, cboz_beat, 3'b000};

  // Bus arbitration includes the INSTRUCTION-side page walker.  The I-walker is
  // only permitted to request (imm_req_valid) when the data-side walker is idle,
  // so mmu_walker_re and imm_walker_re are mutually exclusive.  Priority: data
  // walker > instruction walker > cbo.zero > CPU data access.
  assign dmem_addr  = mmu_walker_re ? mmu_walker_addr :
                      imm_walker_re ? imm_walker_addr :
                      is_cboz_op    ? cboz_paddr      : mmu_resp_paddr;
  assign dmem_wdata = is_cboz_op ? 64'h0 :
                      (is_amo_rmw && amo_phase == AMO_WR) ? amo_wdata_aligned
                                                          : mem_wdata_aligned;
  assign dmem_be    = is_cboz_op ? 8'hFF : mem_be;

  // For AMO<op> the read and write are strictly sequenced by amo_phase so re/we
  // are never asserted together.  Plain loads/stores use their ctrl bits.
  logic cpu_do_read, cpu_do_write;
  always_comb begin
    if (is_cboz_op) begin
      cpu_do_read  = 1'b0;
      cpu_do_write = 1'b1;              // every beat is a zeroing write
    end else if (is_amo_rmw) begin
      cpu_do_read  = (amo_phase == AMO_RD);
      cpu_do_write = (amo_phase == AMO_WR);
    end else if (is_sc) begin
      // SC only commits its store when the reservation is valid.
      cpu_do_read  = 1'b0;
      cpu_do_write = sc_success;
    end else begin
      cpu_do_read  = exmem_ctrl.mem_read;
      cpu_do_write = exmem_ctrl.mem_write;
    end
  end

  // A CPU data write must never fire while the instruction walker owns the bus
  // (the walker is a read-only PT fetch; a store would corrupt whatever line the
  // I-walk address points at).  Gate dmem_we on no I-walk in progress.
  assign dmem_we    = !imm_walker_re &&
                      cpu_can_access && cpu_do_write && exmem_valid && !mem_trap_en;
  assign dmem_re    = mmu_walker_re || imm_walker_re ||
                      (cpu_can_access && cpu_do_read && exmem_valid && !mem_trap_en);

  // ==========================================================================
  // MEM/WB
  // ==========================================================================
  logic [63:0] memwb_pc, memwb_alu_result, memwb_mem_rdata_raw, memwb_pc4, memwb_csr_rdata;
  ctrl_t       memwb_ctrl;
  logic [2:0]  memwb_funct3;
  logic [2:0]  memwb_addr_lsb;       // 3 bits to select byte position within 64-bit

  // Value that becomes the loaded result written back to rd.  For plain loads
  // (and LR) it is the raw dmem_rdata.  For AMO<op> it is the latched OLD value
  // (amo_old) -- the memory value BEFORE the RMW, which is the architected rd
  // result -- captured during the READ phase and held through the WRITE phase.
  logic [63:0] mem_rdata_for_wb;
  logic [63:0] mem_load_data;
  assign mem_load_data    = fast_load_done ? dmem_fast_rdata : dmem_rdata;
  assign mem_rdata_for_wb = is_amo_rmw ? amo_old : mem_load_data;

  always_ff @(posedge clk) begin
    if (rst) begin
      memwb_pc <= 64'h0; memwb_alu_result <= 64'h0;
      memwb_mem_rdata_raw <= 64'h0; memwb_rd <= 5'h0;
      memwb_ctrl <= '0; memwb_pc4 <= 64'h0; memwb_csr_rdata <= 64'h0;
      memwb_valid <= 1'b0; memwb_funct3 <= 3'h0;
      memwb_addr_lsb <= 3'h0; memwb_reg_write <= 1'b0;
      memwb_fp_reg_write <= 1'b0; memwb_fp_rd <= 5'h0; memwb_fp_result <= 64'h0;
      memwb_fpu_int_result <= 64'h0;
      memwb_fp_flags <= 5'h0; memwb_fp_flag_v <= 1'b0;
    end else if (full_stall) begin
      // While stalling, latch the loaded data as soon as it is valid.  For a
      // plain load this is mem_load_data; for an AMO it is the latched old value
      // (which is stable once the READ phase has completed).
      if (dmem_valid && exmem_ctrl.mem_read && !is_amo_rmw)
        memwb_mem_rdata_raw <= mem_load_data;
      else if (is_amo_rmw)
        memwb_mem_rdata_raw <= amo_old;
    end else begin
      memwb_pc            <= exmem_pc;
      // SC.W/SC.D write the success code (0 = success, 1 = failure) to rd via
      // the WB_ALU path; all other ops keep their ALU result.
      memwb_alu_result    <= is_sc ? {63'h0, sc_fail} : exmem_alu_result;
      memwb_mem_rdata_raw <= mem_rdata_for_wb;
      memwb_rd            <= exmem_rd;
      memwb_ctrl          <= exmem_ctrl;
      memwb_pc4           <= exmem_pc4;
      memwb_csr_rdata     <= exmem_csr_rdata;
      memwb_valid         <= exmem_valid && !mem_trap_en;
      memwb_funct3        <= exmem_funct3;
      memwb_addr_lsb      <= mem_addr[2:0];
      memwb_reg_write     <= exmem_ctrl.reg_write && !mem_trap_en;
      // FP writeback: destination is the F regfile.  FLD's datum resolves in
      // MEM (raw mem_load_data, full 64-bit DWORD); arith/FMV.D.X carry their
      // EX-stage FP result forward.
      memwb_fp_reg_write  <= exmem_ctrl.fp_reg_write && exmem_valid && !mem_trap_en;
      memwb_fp_rd         <= exmem_rd;
      memwb_fp_result     <= (exmem_ctrl.is_load)
                             ? (exmem_ctrl.fp_sp_load
                                // FLW: NaN-box the addr[2]-selected 32-bit word
                                ? {32'hFFFF_FFFF, (mem_addr[2] ? mem_load_data[63:32]
                                                               : mem_load_data[31:0])}
                                : mem_load_data)                              // FLD: 64-bit
                             : exmem_fp_result;
      // FMV.X.D result (integer destination) rides the piped ex_result value.
      memwb_fpu_int_result <= exmem_result;
      memwb_fp_flags       <= exmem_fp_flags;
      memwb_fp_flag_v      <= exmem_fp_flag_v && exmem_valid && !mem_trap_en;
    end
  end

  // ==========================================================================
  // WB
  // ==========================================================================
  logic [63:0] mem_rdata_ext;
  logic [7:0]  mem_byte;
  logic [15:0] mem_half;
  logic [31:0] mem_word;

  always_comb begin
    case (memwb_addr_lsb)
      3'd0: mem_byte = memwb_mem_rdata_raw[ 7: 0];
      3'd1: mem_byte = memwb_mem_rdata_raw[15: 8];
      3'd2: mem_byte = memwb_mem_rdata_raw[23:16];
      3'd3: mem_byte = memwb_mem_rdata_raw[31:24];
      3'd4: mem_byte = memwb_mem_rdata_raw[39:32];
      3'd5: mem_byte = memwb_mem_rdata_raw[47:40];
      3'd6: mem_byte = memwb_mem_rdata_raw[55:48];
      3'd7: mem_byte = memwb_mem_rdata_raw[63:56];
      default: mem_byte = 8'h0;
    endcase
    case (memwb_addr_lsb[2:1])
      2'd0: mem_half = memwb_mem_rdata_raw[15: 0];
      2'd1: mem_half = memwb_mem_rdata_raw[31:16];
      2'd2: mem_half = memwb_mem_rdata_raw[47:32];
      2'd3: mem_half = memwb_mem_rdata_raw[63:48];
      default: mem_half = 16'h0;
    endcase
    mem_word = memwb_addr_lsb[2] ? memwb_mem_rdata_raw[63:32]
                                 : memwb_mem_rdata_raw[31:0];

    case (memwb_ctrl.mem_width)
      MW_BYTE: mem_rdata_ext = memwb_ctrl.mem_signed ? {{56{mem_byte[7]}},  mem_byte}
                                                     : {56'h0, mem_byte};
      MW_HALF: mem_rdata_ext = memwb_ctrl.mem_signed ? {{48{mem_half[15]}}, mem_half}
                                                     : {48'h0, mem_half};
      MW_WORD: mem_rdata_ext = memwb_ctrl.mem_signed ? {{32{mem_word[31]}}, mem_word}
                                                     : {32'h0, mem_word};
      default: mem_rdata_ext = memwb_mem_rdata_raw;
    endcase
  end

  always_comb begin
    case (memwb_ctrl.wb_sel)
      WB_MEM : memwb_result = mem_rdata_ext;
      WB_PC4 : memwb_result = memwb_pc4;
      WB_CSR : memwb_result = memwb_csr_rdata;
      WB_FPU : memwb_result = memwb_fpu_int_result;   // FMV.X.D -> integer rd
      default: memwb_result = memwb_alu_result;
    endcase
  end

  assign wb_wdata  = memwb_result;
  assign wb_rd     = memwb_rd;
  assign wb_reg_we = memwb_valid && memwb_reg_write && (memwb_rd != 5'h0);

  // ---- 'D' extension: FP register writeback ----
  // f0 is a real register (no rd!=0 guard).  For FLD the WB_MEM extension path
  // already yields the raw 64-bit DWORD in memwb_result, but we use the
  // dedicated memwb_fp_result for both FLD and arith/move producers so the
  // integer WB mux is untouched.
  assign wb_fwdata  = memwb_fp_result;
  assign wb_frd     = memwb_fp_rd;
  assign wb_freg_we = memwb_valid && memwb_fp_reg_write;

  // halted on trap with no handler
  always_ff @(posedge clk) begin
    if (rst) halted <= 1'b0;
    else if (trap_en_csr && (csr_tvec == 64'h0)) halted <= 1'b1;
  end

  // =========================================================================
  // Branch predictor — BTB + bimodal counters.
  // Speculative fetch ENABLED: predictor steers pc_if_next; misprediction
  // is detected and flushed in EX.  See mispredict logic above.
  // =========================================================================
  logic        bpred_upd_valid;
  logic        bpred_upd_taken;
  logic [63:0] bpred_upd_target;

  five_sipp_af_bpred u_bpred (
    .clk(clk), .rst(rst),
    .lookup_pc        (pc_if),
    .predicted_taken  (btb_taken),
    .predicted_target (btb_tgt),
    .upd_valid        (bpred_upd_valid),
    .upd_pc           (idex_pc),
    .upd_taken        (bpred_upd_taken),
    .upd_target       (bpred_upd_target)
  );

  // Update predictor for resolved branch/JAL/JALR in EX.
  always_comb begin
    bpred_upd_valid = 1'b0;
    bpred_upd_taken = 1'b0;
    bpred_upd_target = 64'h0;
    if (idex_valid && !full_stall) begin
      if (idex_ctrl.is_jalr) begin
        bpred_upd_valid  = 1'b1;
        bpred_upd_taken  = 1'b1;
        bpred_upd_target = jalr_target;
      end
    end
  end

endmodule

`default_nettype wire
