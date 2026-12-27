// af2_core.sv - 5-SIPP-AF v2: RV64IMAFDC_Zicsr_Zifencei_Zicntr, M/S/U modes, 5 stages in order.
//
// Pipeline of 5-SIPP-ESR widened to 64 bits: the next fetch address comes from registers (PC, BTB,
// BHT, RAS); JAL, returns and predicted branches that the BTB missed redirect from ID; everything
// is checked in EX and a misprediction is applied from a register (3 bubbles). Forwarding selects
// are decided in ID. A branch or ALU instruction that needs the result of the load, atomic,
// multiplication or late ALU instruction just before it does not wait: it executes in MEM, one cycle
// later than usual, on a second comparator and ALU. Multiplier products are registered at the end of EX.
// Exceptions are found in EX, except memory faults, which arrive in MEM; both are recorded one
// cycle later. Memory ports follow docs/V2_ARCHITECTURE.md: an address phase, then a data phase
// that lasts until valid. The wait never enters an address path, only the request lines.
`include "af2_pkg.sv"
module af2_core import af2_pkg::*; #(
  parameter bit          FPU      = 1'b0,     // F and D (af2_fpu.sv); 0 leaves misa.F and misa.D clear
  parameter logic [63:0] RESET_PC = 64'h8000_0000,
  parameter logic [63:0] HART_ID  = 64'd0,
  parameter bit          MMU      = 1'b0,
  parameter bit          PMP      = 1'b0,     // pmpcfg/pmpaddr exist (the memory side checks them)
  parameter int unsigned BTB_BITS = 7
)(
  input  wire         clk, rst,
  // instruction port
  output wire         if_req, if_flush,
  output wire  [38:0] if_va,
  output wire         if_sign,
  input  wire         if_valid,
  input  wire  [31:0] if_rdata,
  input  wire  [1:0]  if_fault,
  // data port
  output wire         dm_req, dm_kill,
  output wire  [38:0] dm_va,
  output wire         dm_sign,
  output wire  [2:0]  dm_op,
  output wire  [4:0]  dm_amo,
  output wire  [1:0]  dm_size,
  output wire  [63:0] dm_wdata,
  output wire  [7:0]  dm_be,
  input  wire         dm_valid,
  input  wire  [63:0] dm_rdata,
  input  wire  [1:0]  dm_fault,
  input  wire         dm_sc_fail,
  // cache and TLB maintenance: one-cycle request, then wait for done
  output wire         cm_req, cm_fencei, cm_sfence, cm_use_va, cm_use_asid,
  output wire  [63:0] cm_va,
  output wire  [15:0] cm_asid,
  input  wire         cm_done,
  // translation and protection context
  output wire  [63:0] satp,
  output wire  [1:0]  if_priv, dm_priv,
  output wire         sum, mxr,
  output wire  [7:0][7:0]  pmpcfg,
  output wire  [7:0][53:0] pmpaddr,
  output wire         pmp_upd,
  // interrupts and time
  input  wire         mtip, msip, meip, seip,
  input  wire  [63:0] time_i,
  // retired instructions
  output wire         retire_valid, retire_rd_we,
  output wire  [63:0] retire_pc, retire_rd_val,
  output wire  [31:0] retire_instr,
  output wire  [5:0]  retire_rd             // bit 5: floating-point register
);
  // ==========================================================================
  // Pipeline registers and control
  // ==========================================================================
  logic [63:0] ifid_pc, ifid_pred_target, idex_pc, idex_pred_target, idex_imm, idex_rdata1, idex_rdata2, idex_br_target, idex_seq_next;
  logic [31:0] ifid_word, ifid_lo, ifid_hi, idex_instr, exmem_instr, memwb_instr;
  logic        ifid_half;
  logic        ifid_valid, ifid_comp, ifid_fhi, ifid_pred_taken, idex_valid, idex_fhi, idex_pred_taken;
  logic [1:0]  ifid_flt, idex_flt, idex_fsel1, idex_fsel2;
  logic [31:0] ifid_ghist, idex_ghist, exmem_ghist, ghist;     // outcomes of the last branches
  bp_info_t    ifid_bp, idex_bp, exmem_bp;
  logic        idex_x_alu, idex_x_mem, idex_x_link, idex_x_csr, idex_x_div, idex_x_fpu, idex_x_late, idex_x_limm;   // source of the EX result
  logic        ifid_dir, idex_late1, idex_late2;               // operands that are not known in EX
  logic [4:0]  idex_rs1;
  logic [5:0]  idex_rd, exmem_rd, memwb_rd;                    // 32..63: floating-point registers
  logic [63:0] idex_rdata3;                                    // third operand (fused multiply-add)
  logic [1:0]  idex_fsel3;
  logic [15:0] ifid_raw, idex_raw;                             // compressed instruction as fetched
  logic        idex_comp;
  ctl_t        idex;
  logic [63:0] exmem_pc, exmem_result, memwb_pc, memwb_result;
  logic        exmem_valid, exmem_reg_we, exmem_mem, exmem_st, exmem_uns, exmem_nocount;
  logic [1:0]  exmem_size;
  // branches and jumps also carry what the predictor update and a late comparison need
  logic        exmem_x_sc, exmem_x_mul, exmem_x_lalu, exmem_x_pass, exmem_w;   // source of the MEM result
  logic [3:0]  exmem_lm, exmem_ls;                                             // load: byte groups
  alu_op_e     exmem_alu_op;
  logic        exmem_cti, exmem_br, exmem_jr, exmem_ret, exmem_taken, exmem_late1, exmem_late2, exmem_pt, exmem_ptok;
  logic [63:0] exmem_tgt, exmem_seq;
  logic        memwb_valid, memwb_reg_we;

  logic        rdr_q;                 // redirect from EX, applied one cycle later
  logic [63:0] rdr_tgt_q;
  logic        tq_valid /*verilator public_flat_rd*/, tq_irq /*verilator public_flat_rd*/, tq_mem /*verilator public_flat_rd*/;   // trap being recorded
  logic [3:0]  tq_cause /*verilator public_flat_rd*/;
  logic [63:0] tq_epc /*verilator public_flat_rd*/, tq_tval /*verilator public_flat_rd*/;
  wire  [63:0] trap_vec;
  wire         load_use, ex_wait, mem_stall, mem_trap, late_miss, m_nc, m_acc, m_late;
  wire         mem_kill = mem_trap | late_miss;               // the instruction in EX is squashed
  logic        kill_q;
  wire         m_done;
  wire  [3:0]  mem_cause;
  wire         ex_hold  = ex_wait | mem_stall;
  wire         fe_stall = load_use | ex_hold;
  wire         ex_v     = idex_valid && !rdr_q;               // right-path instruction in EX
  wire         ex_go    = ex_v && !ex_hold && !mem_kill;      // it leaves EX and takes effect

  // ==========================================================================
  // IF: next fetch address and branch prediction
  // ==========================================================================
  // The BTB keeps partial tags and the low target bits. A wrong hit costs cycles, never
  // correctness: EX compares the full predicted address, also for non-branches.
  localparam int unsigned TAGW = 14, TGTW = 32;
  localparam logic [1:0] BT_BRANCH = 2'd0, BT_JUMP = 2'd1, BT_RET = 2'd2;
  function automatic logic [BTB_BITS-1:0] btb_idx(input logic [63:0] a);
    btb_idx = a[BTB_BITS+1:2] ^ {a[1], {(BTB_BITS-1){1'b0}}};
  endfunction
  function automatic logic [TAGW-1:0] btb_tagf(input logic [63:0] a);
    btb_tagf = {a[BTB_BITS+2 +: TAGW-1], a[1]};
  endfunction
  (* ram_style = "distributed" *) logic [TAGW-1:0] btb_tag [0:(1<<BTB_BITS)-1];
  (* ram_style = "distributed" *) logic [TGTW-1:1] btb_tgt [0:(1<<BTB_BITS)-1];
  (* ram_style = "distributed" *) logic [1:0]      btb_typ [0:(1<<BTB_BITS)-1];
  logic [(1<<BTB_BITS)-1:0] btb_valid;

  logic [63:0] pc;                    // instruction whose word is on if_rdata
  logic [63:2] faddr;                 // word address that produced if_rdata
  logic        straddle;              // low half of a 32-bit instruction is saved
  logic [15:0] strad_lo;

  wire [BTB_BITS-1:0] btb_ri  = btb_idx(pc);
  wire [1:0]          btb_rt  = btb_typ[btb_ri];
  bp_info_t           if_bp;
  wire                if_dir;
  wire                btb_hit = btb_valid[btb_ri] && (btb_tag[btb_ri] == btb_tagf(pc));

  // return address stack: updated in ID, not check-pointed
  localparam int unsigned RAS_PW = 3;
  (* ram_style = "distributed" *) logic [63:1] ras [0:(1<<RAS_PW)-1];
  logic [RAS_PW-1:0] ras_ptr;
  logic [63:1]       ras_top;
  logic [RAS_PW:0]   ras_cnt;
  logic              ras_valid;

  wire        if_pred_taken  = btb_hit && ((btb_rt == BT_JUMP) || (btb_rt == BT_RET && ras_valid) || (btb_rt == BT_BRANCH && if_dir));
  wire [63:0] if_pred_target = (btb_rt == BT_RET) ? {ras_top, 1'b0} : {pc[63:TGTW], btb_tgt[btb_ri], 1'b0};

  wire        pc_nc   = !((&pc[63:39]) || !(|pc[63:39]));     // not a sign-extended 40-bit address
  wire        xlat_i  = MMU && satp[63] && (if_priv != PRV_M);
  wire        xlat_d  = MMU && satp[63] && (dm_priv != PRV_M);
  wire        if_ok   = if_valid || pc_nc;
  wire [1:0]  if_flt  = pc_nc ? (xlat_i ? FLT_PAGE : FLT_ACCESS) : if_fault;

  wire [15:0] fetch_half = pc[1] ? if_rdata[31:16] : if_rdata[15:0];
  // both halves are expanded; ID selects, so that the selection does not lengthen the fetch path
  wire [31:0] c_lo, c_hi;
  af2_rvc #(.FPU(FPU)) u_rvc_lo (.i(if_rdata[15:0]),  .o(c_lo));
  af2_rvc #(.FPU(FPU)) u_rvc_hi (.i(if_rdata[31:16]), .o(c_hi));
  wire        lo_comp = (if_rdata[1:0] != 2'b11), hi_comp = (if_rdata[17:16] != 2'b11);
  wire        need_strad = pc[1] && !straddle && !hi_comp;
  wire        is_comp    = !straddle && (pc[1] ? hi_comp : lo_comp);
  wire [63:0] pc_p2 = pc + 64'd2, pc_p4 = pc + 64'd4;        // ready before the length is known
  // when the upper half of this word starts the next instruction, a compressed one needs the
  // same word again; otherwise that half is saved and the following word is fetched
  wire        next_in_hi = straddle || (!pc[1] && lo_comp);
  wire        seq_same   = next_in_hi && hi_comp;

  wire         id_redir_sel, id_redir;
  wire  [63:0] id_redir_tgt;
  logic [63:2] faddr_n;
  always_comb begin
    if      (rdr_q)                        faddr_n = rdr_tgt_q[63:2];
    else if (id_redir_sel)                 faddr_n = id_redir_tgt[63:2];
    else if (if_pred_taken && !need_strad) faddr_n = if_pred_target[63:2];
    else if (seq_same)                     faddr_n = faddr;
    else                                   faddr_n = faddr + 62'd1;
  end
  // a trap takes one cycle to be recorded: its flush makes no request, the next cycle fetches
  assign if_req   = !rst && (rdr_q ? !tq_valid : (!fe_stall && (if_ok || id_redir_sel)));
  assign if_flush = rdr_q || id_redir;
  assign if_va    = {faddr_n[38:2], 2'b00};
  assign if_sign  = faddr_n[39];

  always_ff @(posedge clk) begin
    if (if_req) faddr <= faddr_n;
    if (rst) begin
      pc <= RESET_PC; ifid_valid <= 1'b0; straddle <= 1'b0;
    end else if (rdr_q) begin
      pc <= rdr_tgt_q; ifid_valid <= 1'b0; straddle <= 1'b0;
    end else if (fe_stall) begin
      // hold
    end else if (id_redir) begin
      pc <= id_redir_tgt; ifid_valid <= 1'b0; straddle <= 1'b0;
    end else if (!if_ok) begin
      ifid_valid <= 1'b0;
    end else if (need_strad && if_flt == FLT_NONE) begin
      strad_lo <= if_rdata[31:16]; straddle <= 1'b1; ifid_valid <= 1'b0;
    end else begin
      ifid_valid <= 1'b1; ifid_pc <= pc; ifid_comp <= is_comp;
      ifid_word <= straddle ? {if_rdata[15:0], strad_lo} : if_rdata; ifid_lo <= c_lo; ifid_hi <= c_hi; ifid_half <= pc[1];
      ifid_raw <= fetch_half; ifid_flt <= if_flt; ifid_fhi <= straddle;
      ifid_pred_taken <= if_pred_taken; ifid_pred_target <= if_pred_target; ifid_ghist <= ghist; ifid_bp <= if_bp; ifid_dir <= if_dir;
      straddle <= next_in_hi && !hi_comp && !if_pred_taken; strad_lo <= if_rdata[31:16];
      pc <= if_pred_taken ? if_pred_target : is_comp ? pc_p2 : pc_p4;
    end
  end

  // ==========================================================================
  // ID: decode, register read, late branch prediction
  // ==========================================================================
  wire [31:0] ifid_instr = !ifid_comp ? ifid_word : ifid_half ? ifid_hi : ifid_lo;
  wire [5:0]  rs1, rs2, rd;
  wire [5:0]  rs3 = {1'b1, ifid_instr[31:27]};
  wire [11:0] id_csr = ifid_instr[31:20];
  ctl_t       d;
  wire        uses_rs1, uses_rs2, uses_rs3;
  wire [63:0] id_imm;
  af2_decode #(.FPU(FPU)) u_dec (.instr(ifid_instr), .c(d), .uses_rs1, .uses_rs2, .uses_rs3, .rs1, .rs2, .rd, .imm(id_imm));

  (* ram_style = "distributed" *) logic [63:0] rf [0:31];
  initial for (int i = 0; i < 32; i++) rf[i] = 64'd0;
  wire        rf_we = memwb_valid && memwb_reg_we && (memwb_rd != 6'd0);
  always_ff @(posedge clk) if (rf_we && !memwb_rd[5]) rf[memwb_rd[4:0]] <= memwb_result;
  wire [63:0] frf_rd1, frf_rd2, frf_rd3;
  if (FPU) begin : g_frf
    (* ram_style = "distributed" *) logic [63:0] frf [0:31];
    initial for (int i = 0; i < 32; i++) frf[i] = 64'd0;
    always_ff @(posedge clk) if (rf_we && memwb_rd[5]) frf[memwb_rd[4:0]] <= memwb_result;
    assign frf_rd1 = frf[rs1[4:0]]; assign frf_rd2 = frf[rs2[4:0]];
    assign frf_rd3 = (rf_we && memwb_rd == rs3) ? memwb_result : frf[rs3[4:0]];
  end else begin : g_nofrf
    assign frf_rd1 = 64'd0; assign frf_rd2 = 64'd0; assign frf_rd3 = 64'd0;
  end
  wire [63:0] rf_rd1 = (rf_we && memwb_rd == rs1) ? memwb_result : rs1[5] ? frf_rd1 : rf[rs1[4:0]];
  wire [63:0] rf_rd2 = (rf_we && memwb_rd == rs2) ? memwb_result : rs2[5] ? frf_rd2 : rf[rs2[4:0]];

  // loads, atomics, multiplications and late ALU instructions deliver their result at the end of MEM
  wire idex_late = idex_late1 | idex_late2;
  wire ex_late = idex.load | idex.lr | idex.sc | idex.amo | idex.mul | (idex_late && !idex.branch);
  wire dep   = idex_valid && ex_late && idex.reg_we && (idex_rd != 6'd0);
  wire late1 = dep && (idex_rd == rs1) && uses_rs1, late2 = dep && (idex_rd == rs2) && uses_rs2;
  wire late3 = dep && (idex_rd == rs3) && uses_rs3;
  // with an interrupt pending the branch waits, so that a polling loop can be interrupted at it
  logic irq_pend_q;
  wire  d_mem = d.load | d.store | d.lr | d.sc | d.amo;
  wire  d_alu = d.reg_we && d.wb_sel == WB_ALU && !(d.load | d.lr | d.sc | d.amo | d.mul);
  assign load_use = ifid_valid && (late1 || late2 || late3) && !(d.branch && !irq_pend_q) && !d_alu;

  wire [63:0] id_br_target = ifid_pc + id_imm;
  wire [63:0] id_seq_next  = ifid_pc + (ifid_comp ? 64'd2 : 64'd4);
  wire id_rd_link = (rd == 6'd1) || (rd == 6'd5), id_rs1_link = (rs1 == 6'd1) || (rs1 == 6'd5);
  wire id_is_ret  = d.jalr && id_rs1_link && !id_rd_link;
  wire id_is_call = (d.jal || d.jalr) && id_rd_link;
  wire id_go      = ifid_valid && !rdr_q && !fe_stall;        // leaves ID
  assign id_redir_sel = ifid_valid && !ifid_pred_taken && (d.jal || (d.branch && ifid_dir) || (id_is_ret && ras_valid));
  assign id_redir     = id_go && id_redir_sel;
  assign id_redir_tgt = d.jalr ? {ras_top, 1'b0} : id_br_target;

  wire [RAS_PW-1:0] ras_ptr_m2 = ras_ptr - RAS_PW'(2);
  always_ff @(posedge clk) begin
    if (id_go && id_is_call) ras[ras_ptr] <= id_seq_next[63:1];
    if (rst) begin
      ras_ptr <= '0; ras_cnt <= '0; ras_valid <= 1'b0; ras_top <= '0;
    end else if (id_go && id_is_call) begin
      ras_top <= id_seq_next[63:1]; ras_ptr <= ras_ptr + 1'b1; ras_valid <= 1'b1;
      if (!ras_cnt[RAS_PW]) ras_cnt <= ras_cnt + 1'b1;
    end else if (id_go && id_is_ret && ras_valid) begin
      ras_top <= ras[ras_ptr_m2]; ras_ptr <= ras_ptr - 1'b1; ras_cnt <= ras_cnt - 1'b1; ras_valid <= (ras_cnt > 1);
    end
  end

  // CSRs of this core; any other address is an illegal instruction. Registers that the
  // privileged architecture requires but that have no function here read as zero.
  function automatic logic csr_exists(input logic [11:0] a);
    case (a)
      12'h100, 12'h104, 12'h105, 12'h106, 12'h10A, 12'h140, 12'h141, 12'h142, 12'h143, 12'h144, 12'h180,
      12'h300, 12'h301, 12'h302, 12'h303, 12'h304, 12'h305, 12'h306, 12'h30A, 12'h320,
      12'h340, 12'h341, 12'h342, 12'h343, 12'h344, 12'hB00, 12'hB02, 12'hC00, 12'hC01, 12'hC02,
      12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hF15: csr_exists = 1'b1;
      12'h001, 12'h002, 12'h003: csr_exists = FPU;
      12'h7A0, 12'h7A1, 12'h7A2, 12'h7A3: csr_exists = 1'b1;    // tselect, tdata1..3 read zero: no triggers
      12'h3A0, 12'h3A2: csr_exists = PMP;                       // 8 entries, 16 addresses
      default: csr_exists = (((a[11:5] == 7'b0011001) || (a[11:5] == 7'b1011000)) && (a[4:0] >= 5'd3)) ||  // mhpmevent, mhpmcounter
                            (PMP && a[11:4] == 8'h3B);
    endcase
  endfunction

  function automatic logic [1:0] fwd_sel(input logic [5:0] r);   // 01: from EX/MEM, 10: from MEM/WB
    if      (idex_valid  && idex.reg_we  && idex_rd  != 6'd0 && idex_rd  == r) fwd_sel = 2'b01;
    else if (exmem_valid && exmem_reg_we && exmem_rd != 6'd0 && exmem_rd == r) fwd_sel = 2'b10;
    else                                                                       fwd_sel = 2'b00;
  endfunction
  wire [63:0] fwd1 = idex_fsel1[0] ? exmem_result : idex_fsel1[1] ? memwb_result : idex_rdata1;
  wire [63:0] fwd3 = idex_fsel3[0] ? exmem_result : idex_fsel3[1] ? memwb_result : idex_rdata3;
  wire [63:0] fwd2 = idex_fsel2[0] ? exmem_result : idex_fsel2[1] ? memwb_result : idex_rdata2;

  always_ff @(posedge clk) begin
    if (rst || rdr_q) idex_valid <= 1'b0;
    else if (ex_hold) begin            // the producers move on: keep the values forwarded now
      idex_rdata1 <= fwd1; idex_fsel1 <= 2'b00;
      idex_rdata2 <= fwd2; idex_fsel2 <= 2'b00;
      idex_rdata3 <= fwd3; idex_fsel3 <= 2'b00;
    end else if (load_use || !ifid_valid) idex_valid <= 1'b0;
    else begin
      idex_valid <= 1'b1; idex_pc <= ifid_pc; idex_instr <= ifid_instr; idex_imm <= id_imm;
      idex <= d; idex.illegal <= d.illegal || (d.csr && !csr_exists(id_csr));
      idex_flt <= ifid_flt; idex_fhi <= ifid_fhi;
      idex_rs1 <= rs1[4:0]; idex_rd <= rd; idex_raw <= ifid_raw; idex_comp <= ifid_comp;
      idex_rdata3 <= frf_rd3; idex_fsel3 <= fwd_sel(rs3);
      idex_rdata1 <= rf_rd1; idex_fsel1 <= fwd_sel(rs1);
      idex_rdata2 <= rf_rd2; idex_fsel2 <= fwd_sel(rs2);
      idex_br_target <= id_br_target; idex_seq_next <= id_seq_next;
      idex_pred_taken <= ifid_pred_taken | id_redir; idex_pred_target <= id_redir ? id_redir_tgt : ifid_pred_target;
      idex_ghist <= ifid_ghist; idex_bp <= ifid_bp; idex_late1 <= (d.branch || d_alu) && late1; idex_late2 <= (d.branch || d_alu) && late2;
      idex_x_mem  <= d_mem;
      idex_x_late <= (d.branch || d_alu) && (late1 || late2); idex_x_limm <= d.use_imm && !d.branch;
      idex_x_link <= !d_mem && d.wb_sel == WB_LINK; idex_x_csr <= !d_mem && d.wb_sel == WB_CSR;
      idex_x_div  <= !d_mem && d.wb_sel == WB_DIV;  idex_x_fpu <= !d_mem && d.wb_sel == WB_FPU;
      idex_x_alu  <= !d_mem && d.wb_sel == WB_ALU && !((d.branch || d_alu) && (late1 || late2));
    end
  end

  // ==========================================================================
  // EX
  // ==========================================================================
  wire [63:0] alu_y, div_y, csr_rd, mul_y;
  af2_alu u_alu (.op(idex.alu_op), .w(idex.w), .a(idex.use_pc ? idex_pc : fwd1), .b(idex.use_imm ? idex_imm : fwd2), .y(alu_y));
  af2_mul u_mul (.clk, .en(!mem_stall), .op(idex.md_op), .w(idex.w), .a(fwd1), .b(fwd2), .y(mul_y));
  wire [63:0] ls_addr = fwd1 + idex_imm;        // load, store, atomic, JALR

  // ---- divider: started when nothing older can still stall or fault ----------
  logic div_run;
  wire  div_done;
  wire  div_start = ex_v && idex.div && !div_run && !div_done && !mem_stall && !mem_kill && idex_flt == FLT_NONE;
  af2_div u_div (.clk, .rst, .start(div_start), .kill(rdr_q), .op(idex.md_op), .w(idex.w), .a(fwd1), .b(fwd2), .done(div_done), .result(div_y));
  always_ff @(posedge clk) div_run <= !rst && !rdr_q && !div_done && (div_run || div_start);

  // ---- floating-point unit: one operation at a time, started like the divider ----
  wire        fs_off, fp_bad, fpu_done;
  wire [2:0]  frm;
  wire [2:0]  fp_rm = (idex_instr[14:12] == 3'b111) ? frm : idex_instr[14:12];
  wire [63:0] fpu_y;
  wire [4:0]  fpu_flags;
  logic       fpu_run;
  assign      fp_bad    = (idex.fpi && fs_off) || (idex.fp_rm && fp_rm > 3'd4);
  wire        fpu_ok    = idex.fpu && idex_flt == FLT_NONE && !fp_bad;
  // started only when MEM holds neither an access nor a late branch: independent of the data port
  wire        fpu_start = ex_v && fpu_ok && !fpu_run && !fpu_done && !m_acc && !(exmem_valid && m_late);
  always_ff @(posedge clk) fpu_run <= !rst && !rdr_q && !fpu_done && (fpu_run || fpu_start);
  if (FPU) begin : g_fpu
    af2_fpu u_fpu (.clk, .rst, .start(fpu_start), .kill(rdr_q), .op(af2_fpu_pkg::fop_e'(idex.fop)), .fmt(idex.fmt), .rm(fp_rm),
      .a(fwd1), .b(fwd2), .c(fwd3), .busy(), .done(fpu_done), .result(fpu_y), .flags(fpu_flags));
  end else begin : g_nofpu
    assign fpu_done = 1'b0; assign fpu_y = 64'd0; assign fpu_flags = 5'd0;
  end

  // ---- privilege checks ------------------------------------------------------
  wire [1:0]  priv;
  wire        tvm, tw, tsr;
  wire [2:0]  cnt_ok;
  wire [11:0] csr_a  = idex_instr[31:20];
  wire        csr_wr = idex.csr && !(idex_instr[13] && idex_rs1 == 5'd0);   // CSRRS/C with x0 or 0 do not write
  wire        csr_bad = idex.csr && ((csr_a[9:8] > priv) || (csr_wr && csr_a[11:10] == 2'b11) ||
                                     (csr_a == 12'h180 && priv == PRV_S && tvm) ||
                                     (csr_a[11:2] == 10'h000 && fs_off) ||      // fflags, frm, fcsr
                                     (csr_a[11:2] == 10'h300 && !cnt_ok[csr_a[1:0]]));
  wire        illegal = idex.illegal || csr_bad || fp_bad || (idex.mret && priv != PRV_M) ||
                        (idex.sret && (priv == PRV_U || (priv == PRV_S && tsr))) ||
                        (idex.sfence && (priv == PRV_U || (priv == PRV_S && tvm))) ||
                        (idex.wfi && (priv == PRV_U || (priv == PRV_S && tw)));      // otherwise WFI ends at once
  // ---- misaligned: atomics always, others only when they cross a 64-byte line --
  wire        is_at   = idex.lr | idex.sc | idex.amo;
  wire        is_mem  = idex.load | idex.store | is_at;
  wire        ex_rd_mem = idex.load | idex.lr | idex.amo;                   // delivers memory data
  wire [2:0]  szm     = {&idex.size, idex.size[1], |idex.size};              // bytes - 1
  wire [6:0]  last    = {1'b0, ls_addr[5:0]} + {4'd0, szm};
  wire        misal   = is_mem && (is_at ? |(ls_addr[2:0] & szm) : last[6]);

  wire ex_trap = ex_v && ((idex_flt != FLT_NONE) || illegal || idex.ecall || idex.ebreak || misal);
  logic [3:0]  ex_cause;
  logic [63:0] ex_tval;
  always_comb begin
    if (idex_flt != FLT_NONE) begin ex_cause = (idex_flt == FLT_PAGE) ? 4'd12 : 4'd1; ex_tval = idex_fhi ? idex_pc + 64'd2 : idex_pc; end
    else if (illegal)         begin ex_cause = 4'd2;                                  ex_tval = idex_comp ? {48'd0, idex_raw} : {32'd0, idex_instr}; end
    else if (idex.ecall)      begin ex_cause = {2'b10, priv};                         ex_tval = 64'd0; end
    else if (idex.ebreak)     begin ex_cause = 4'd3;                                  ex_tval = idex_pc; end
    else                      begin ex_cause = (idex.load | idex.lr) ? 4'd4 : 4'd6;   ex_tval = ls_addr; end
  end

  // ---- waits in EX -----------------------------------------------------------
  // instret is counted when an instruction leaves MEM, so its reader waits for the older ones;
  // FENCE.I and SFENCE.VMA wait for older accesses, then for the memory system.
  logic retire_q, cm_sent, fp_wr_q;
  wire  is_inst = idex.csr && (csr_a == 12'hB02 || csr_a == 12'hC02);
  // CSR instructions and trap returns wait until MEM is empty. Nothing older can fault, stall or
  // redirect then, so their effects need not look at the data port (and mstatus.FS, which a load
  // sets when it completes, is up to date).
  wire  is_sys  = idex.csr | idex.mret | idex.sret;
  wire  sys_go  = ex_v && !exmem_valid && !fp_wr_q && !ex_trap && !(is_inst && retire_q);
  wire  is_cm   = (idex.fencei | idex.sfence) && idex_flt == FLT_NONE && !illegal;
  assign cm_req = ex_v && is_cm && !cm_sent && !exmem_valid;
  assign ex_wait = ex_v && ((idex.div && idex_flt == FLT_NONE && !div_done) || (is_inst && retire_q) || (is_sys && (exmem_valid || fp_wr_q)) ||
                            (fpu_ok && !fpu_done) ||
                            (is_cm && !(cm_sent && cm_done)));
  always_ff @(posedge clk) cm_sent <= !rst && !rdr_q && (cm_req || (cm_sent && !cm_done));
  assign cm_fencei = idex.fencei; assign cm_sfence = idex.sfence;
  assign cm_va = fwd1; assign cm_asid = fwd2[15:0];
  assign cm_use_va = (idex_rs1 != 5'd0); assign cm_use_asid = (idex_instr[24:20] != 5'd0);

  // ---- interrupts: taken after an instruction that cannot fault in MEM and does not change
  // the interrupt state; mepc is that instruction's successor -------------------
  wire        irq_req;
  wire [3:0]  irq_cause;
  wire        ex_late_br = idex.branch && idex_late;     // direction not known in EX
  always_ff @(posedge clk) irq_pend_q <= !rst && irq_req;
  wire        take_irq = ex_go && irq_req && !ex_trap && !is_mem && !ex_late_br && !idex.csr && !idex.mret && !idex.sret && !idex.fencei && !idex.sfence;

  // ---- CSR file ---------------------------------------------------------------
  wire [63:0] mepc, sepc;
  wire        csr_we = sys_go && csr_wr;
  af2_csr #(.HART_ID(HART_ID), .MMU(MMU), .PMP(PMP), .FPU(FPU)) u_csr (
    .clk, .rst, .addr(csr_a), .rdata(csr_rd), .we(csr_we), .fn(idex_instr[13:12]),
    .wsrc(idex_instr[14] ? {59'd0, idex_rs1} : fwd1),
    .trap(tq_valid), .trap_irq(tq_irq), .trap_cause(tq_cause), .trap_epc(tq_epc), .trap_tval(tq_tval), .trap_vec,
    .mret(sys_go && idex.mret), .sret(sys_go && idex.sret), .mepc_o(mepc), .sepc_o(sepc),
    .priv_o(priv), .priv_d_o(dm_priv), .tvm_o(tvm), .tw_o(tw), .tsr_o(tsr), .sum_o(sum), .mxr_o(mxr), .satp_o(satp), .cnt_ok,
    .pmpcfg, .pmpaddr, .pmp_upd,
    .fp_done(ex_go && !ex_trap && idex.fpu), .fp_flags(fpu_flags), .fp_wr(fp_wr_q), .fs_off_o(fs_off), .frm_o(frm),
    .retire(retire_q), .time_i, .mtip, .msip, .meip, .seip, .irq_req, .irq_cause);
  assign if_priv = priv;

  // ---- branches ----------------------------------------------------------------
  wire        beq = (fwd1 == fwd2), bltu = (fwd1 < fwd2);
  wire        blt = (!idex_instr[13] && (fwd1[63] ^ fwd2[63])) ? fwd1[63] : bltu;
  wire        br_cond  = idex_instr[12] ^ (idex_instr[14] ? blt : beq);
  wire        br_taken = idex.jal || (idex.branch && br_cond);
  wire        is_cti   = idex.branch | idex.jal | idex.jalr;
  wire [63:0] br_next  = br_taken ? idex_br_target : idex_seq_next;
  wire        br_ptok  = (idex_pred_target == idex_br_target);
  wire        br_miss  = !ex_late_br && (br_taken ? !(idex_pred_taken && br_ptok) : idex_pred_taken);
  // rs1 + imm == predicted target, tested without a carry chain (bit 0 of the target is cleared)
  wire [63:0] jk = {idex_pred_target[63:1], fwd1[0] ^ idex_imm[0]};
  wire [63:0] jx = fwd1 ^ idex_imm ^ jk;
  wire [63:0] jc = {((fwd1[62:0] & idex_imm[62:0]) | ((fwd1[62:0] | idex_imm[62:0]) & ~jk[62:0])), 1'b0};
  wire        jr_miss = !(idex_pred_taken && jx == jc);
  wire [63:0] jr_next = {ls_addr[63:1], 1'b0};
  // instructions after which younger ones must be fetched again
  wire        refetch = idex.fencei || idex.sfence || (idex.csr && (csr_a == 12'h180 || csr_a[11:5] == 7'b0011101));

  wire redirect = ex_go && (ex_trap || take_irq || idex.mret || idex.sret || refetch ||
                            (idex.jalr ? jr_miss : (idex.jal || idex.branch) ? br_miss : idex_pred_taken));
  always_ff @(posedge clk) begin
    rdr_q <= rst || redirect || mem_kill || tq_valid;
    kill_q <= !rst && mem_kill;
    rdr_tgt_q <= rst ? RESET_PC : tq_valid ? trap_vec : late_miss ? (m_taken ? exmem_tgt : exmem_seq) : idex.mret ? mepc : idex.sret ? sepc : idex.jalr ? jr_next : br_next;
    tq_valid <= !rst && (mem_trap || (ex_go && ex_trap) || take_irq);
    tq_mem   <= !rst && mem_trap;
    tq_irq   <= !mem_trap && !ex_trap;
    tq_cause <= mem_trap ? mem_cause : ex_trap ? ex_cause : irq_cause;
    tq_epc   <= mem_trap ? exmem_pc : ex_trap ? idex_pc : idex.jalr ? jr_next : br_next;
    tq_tval  <= mem_trap ? exmem_result : ex_trap ? ex_tval : 64'd0;
  end

  wire is_ret = idex.jalr && (idex_rs1 == 5'd1 || idex_rs1 == 5'd5) && !(idex_rd == 6'd1 || idex_rd == 6'd5);

  // ---- data port, address phase -------------------------------------------------
  // The request does not wait for the fault of the access in MEM: dm_kill withdraws it.
  wire [2:0]   off = ls_addr[2:0];
  wire [7:0]   bm  = {{4{&idex.size}}, {2{idex.size[1]}}, |idex.size, 1'b1};
  wire [15:0]  bmr = {8'd0, bm} << off;
  wire [127:0] wdr = {64'd0, fwd2} << {off, 3'b000};
  // No request next to the withdrawal of a non-canonical access: the port may not have answered it.
  assign dm_req   = ex_v && !mem_stall && !ex_trap && is_mem && !m_nc;
  assign dm_va    = ls_addr[38:0];
  assign dm_sign  = ls_addr[39];
  assign dm_op    = idex.store ? DM_STORE : idex.lr ? DM_LR : idex.sc ? DM_SC : idex.amo ? DM_AMO : DM_LOAD;
  assign dm_amo   = idex_instr[31:27];
  assign dm_size  = idex.size;
  assign dm_be    = bmr[15:8] | bmr[7:0];                  // rotated inside the 64-bit lane
  assign dm_wdata = wdr[127:64] | wdr[63:0];

  // selects are registered (decided in ID); the ALU and the address join in the last gate
  wire [63:0] ex_other = ({64{idex_x_link}} & idex_seq_next) | ({64{idex_x_csr}} & csr_rd) | ({64{idex_x_div}} & div_y) | ({64{idex_x_fpu}} & fpu_y) |
                         ({64{idex_x_late}} & (!idex_late1 ? fwd1 : idex_x_limm ? idex_imm : fwd2));

  always_ff @(posedge clk) begin
    if (rst) exmem_valid <= 1'b0;
    else if (!mem_stall) begin
      exmem_valid <= ex_go && !ex_trap;
      exmem_pc <= idex_pc; exmem_instr <= idex_instr; exmem_rd <= idex_rd; exmem_reg_we <= idex.reg_we;
      exmem_result <= ({64{idex_x_alu}} & alu_y) | ({64{idex_x_mem}} & ls_addr) | ex_other;
      exmem_mem <= is_mem; exmem_st <= idex.store | idex.sc | idex.amo;
      exmem_x_sc <= idex.sc; exmem_x_mul <= idex.mul; exmem_x_lalu <= idex_x_late && !idex.branch;
      exmem_x_pass <= !is_mem && !idex.mul && !(idex_x_late && !idex.branch);
      exmem_lm <= {4{ex_rd_mem}} & {&idex.size, idex.size[1], |idex.size, 1'b1}; exmem_ls <= {4{ex_rd_mem}} & ~{&idex.size, idex.size[1], |idex.size, 1'b1};
      exmem_size <= idex.size; exmem_uns <= idex.uns;
      exmem_cti <= is_cti; exmem_br <= idex.branch; exmem_jr <= idex.jalr; exmem_ret <= is_ret; exmem_taken <= br_taken;
      exmem_w <= idex.w; exmem_alu_op <= idex.alu_op;
      exmem_late1 <= idex_late1; exmem_late2 <= idex_late2; exmem_pt <= idex_pred_taken; exmem_ptok <= br_ptok;
      exmem_tgt <= idex.jalr ? jr_next : idex_br_target; exmem_seq <= idex_seq_next; exmem_bp <= idex_bp; exmem_ghist <= idex_ghist;
      exmem_nocount <= is_inst && csr_wr;       // a write of minstret replaces its own increment
    end
  end

  // ==========================================================================
  // MEM: data phase
  // ==========================================================================
  assign      m_acc = exmem_valid && exmem_mem;
  assign      m_nc  = m_acc && !((&exmem_result[63:39]) || !(|exmem_result[63:39]));
  assign mem_stall  = m_acc && !m_nc && !dm_valid;
  assign mem_trap   = m_nc || (m_acc && dm_valid && dm_fault != FLT_NONE);
  wire        m_pf  = m_nc ? xlat_d : (dm_fault == FLT_PAGE);
  assign mem_cause  = m_pf ? (exmem_st ? 4'd15 : 4'd13) : (exmem_st ? 4'd7 : 4'd5);
  assign dm_kill    = m_nc || kill_q;

  // ---- late instructions: the missing operand is in MEM/WB now, the other one in EX/MEM ----
  assign      m_late = exmem_br && (exmem_late1 | exmem_late2);
  wire [63:0] mx = exmem_late1 ? memwb_result : exmem_result, my = exmem_late2 ? memwb_result : exmem_result;
  wire [63:0] lalu_y;
  af2_alu u_late_alu (.op(exmem_alu_op), .w(exmem_w), .a(mx), .b(my), .y(lalu_y));
  wire        meq = (mx == my), mltu = (mx < my);
  wire        mlt = (!exmem_instr[13] && (mx[63] ^ my[63])) ? mx[63] : mltu;
  wire        m_taken = m_late ? exmem_instr[12] ^ (exmem_instr[14] ? mlt : meq) : exmem_taken;
  assign late_miss = exmem_valid && m_late && (m_taken ? !(exmem_pt && exmem_ptok) : exmem_pt);

  wire [127:0] ld_rot = {dm_rdata, dm_rdata} >> {exmem_result[2:0], 3'b000};
  // byte groups 7:0, 15:8, 31:16, 63:32: from the access (exmem_lm) or sign, zero or NaN-box (exmem_ls); one last gate
  wire         ld_sgn  = (exmem_size == 2'd0) ? ld_rot[7] : (exmem_size == 2'd1) ? ld_rot[15] : ld_rot[31];
  wire         ld_fill = exmem_rd[5] | (!exmem_uns & ld_sgn);
  wire [63:0]  ld_m    = {{32{exmem_lm[3]}}, {16{exmem_lm[2]}}, {8{exmem_lm[1]}}, {8{exmem_lm[0]}}};
  wire [63:0]  ld_s    = {{32{exmem_ls[3]}}, {16{exmem_ls[2]}}, {8{exmem_ls[1]}}, 8'd0};
  wire [63:0]  m_other = ({64{exmem_x_mul}} & mul_y) | ({64{exmem_x_lalu}} & lalu_y) | ({64{exmem_x_pass}} & exmem_result) |
                         {63'd0, exmem_x_sc & dm_sc_fail};

  assign m_done = exmem_valid && !mem_stall && !mem_trap;
  always_ff @(posedge clk) begin
    memwb_valid  <= !rst && m_done;
    retire_q     <= !rst && m_done && !exmem_nocount;
    fp_wr_q      <= !rst && m_done && exmem_reg_we && exmem_rd[5];
    memwb_pc     <= exmem_pc; memwb_instr <= exmem_instr; memwb_rd <= exmem_rd; memwb_reg_we <= exmem_reg_we;
    memwb_result <= (ld_rot[63:0] & ld_m) | ({64{ld_fill}} & ld_s) | m_other;
  end

  // ==========================================================================
  // Predictor update, from MEM
  // ==========================================================================
  wire bp_upd = m_done && exmem_cti;
  wire btb_we = bp_upd && (m_taken || exmem_jr);
  wire [BTB_BITS-1:0] btb_wi = btb_idx(exmem_pc);
  af2_tage u_tage (.clk, .rst, .pc, .hist(ghist), .info(if_bp), .taken(if_dir),
    .upd(bp_upd && exmem_br), .upd_taken(m_taken), .upd_pc(exmem_pc), .upd_hist(exmem_ghist), .upd_info(exmem_bp));
  always_ff @(posedge clk) begin
    if (btb_we) begin
      btb_tag[btb_wi] <= btb_tagf(exmem_pc);
      btb_tgt[btb_wi] <= exmem_tgt[TGTW-1:1];
      btb_typ[btb_wi] <= exmem_ret ? BT_RET : exmem_br ? BT_BRANCH : BT_JUMP;
    end
    if (rst) begin ghist <= '0; btb_valid <= '0; end
    else begin
      if (bp_upd && exmem_br) ghist <= {ghist[30:0], m_taken};
      if (btb_we) btb_valid[btb_wi] <= 1'b1;
    end
  end

  assign retire_valid = memwb_valid; assign retire_pc = memwb_pc; assign retire_instr = memwb_instr;
  assign retire_rd_we = rf_we; assign retire_rd = memwb_rd; assign retire_rd_val = memwb_result;
endmodule
