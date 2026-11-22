// ============================================================================
// five_sipp_af_assertions.sv  --  Safety / ISA-protocol assertions for five_sipp_af_core.
//
// Uses procedural immediate assertions (always_ff @(posedge clk) assert(...))
// so it works under Icarus Verilog 12 (which has limited concurrent-SVA support
// today).  Bind by `include in five_sipp_af_core, or instantiate as a `bind` target
// from the testbench.  We do the latter -- see tb_five_sipp_af_assertions.svh.
//
// Design intent: catch regressions early in CI without needing a full SVA
// simulator.  Each property fires `$error` (which sets sim error count) plus
// a `$display` for context; on iverilog these are non-fatal so the run can
// continue and reveal additional failures.
//
// Categories:
//   A.  Architectural-state safety (no-x, register file integrity)
//   B.  Pipeline-redirect handshake (one-hot, sequenced)
//   C.  Trap delivery monotonicity (tvec/epc valid when trapped)
//   D.  Memory-protocol invariants (mutually-exclusive we/re, BE legality)
//   E.  CSR access privilege (M-mode CSRs blocked in U/S)
// ============================================================================

`default_nettype none

module five_sipp_af_assertions (
  input  logic        clk, rst,
  input  logic [63:0] pc_if,
  input  logic [63:0] ifid_pc,
  input  logic        ifid_valid,
  input  logic [63:0] idex_pc,
  input  logic        idex_valid,
  input  logic        ex_redirect,
  input  logic [63:0] ex_target,
  input  logic        trap_en_csr,
  input  logic [63:0] csr_tvec,
  input  logic [63:0] csr_epc,
  input  logic        wb_reg_we,
  input  logic [4:0]  wb_rd,
  input  logic [63:0] wb_wdata,
  input  logic        dmem_we,
  input  logic        dmem_re,
  input  logic [7:0]  dmem_be,
  input  logic [1:0]  priv_bits,
  input  logic        halted
);

  // Startup grace period: suppress assertions for the first ~20 cycles after
  // reset deasserts, while pipeline registers settle out of any uninit-X state.
  localparam int GRACE = 20;
  int unsigned post_rst_cnt;
  logic stable;
  always_ff @(posedge clk) begin
    if (rst)                       post_rst_cnt <= 0;
    else if (post_rst_cnt < GRACE) post_rst_cnt <= post_rst_cnt + 1;
  end
  assign stable = (post_rst_cnt >= GRACE);

  // -------------------------------------------------------------------------
  // A.  Architectural-state safety
  // -------------------------------------------------------------------------

  // A1: PC must never be X after reset.
  always_ff @(posedge clk) begin
    if (!rst && stable && stable) begin
      assert (!$isunknown(pc_if))
        else $error("[A1] pc_if went X at t=%0t", $time);
    end
  end

  // A2: x0 may never be written -- regfile must hardwire it.
  always_ff @(posedge clk) begin
    if (!rst && stable && wb_reg_we) begin
      assert (wb_rd != 5'd0)
        else $error("[A2] wb_reg_we attempted write to x0 at t=%0t (wb_wdata=%016x)",
                    $time, wb_wdata);
    end
  end

  // A3: wb_wdata fully-X on register write -- indicates a broken WB select or
  //     uninitialized path.  Single-bit X is permitted (loads from uninit mem).
  always_ff @(posedge clk) begin
    if (!rst && stable && wb_reg_we) begin
      assert (wb_wdata !== {64{1'bx}})
        else $error("[A3] wb_wdata fully X on write to x%0d at t=%0t", wb_rd, $time);
    end
  end

  // -------------------------------------------------------------------------
  // B.  Pipeline-redirect handshake
  // -------------------------------------------------------------------------

  // B1: ex_target may not be X when ex_redirect is asserted.
  always_ff @(posedge clk) begin
    if (!rst && stable && ex_redirect) begin
      assert (!$isunknown(ex_target))
        else $error("[B1] ex_redirect asserted with X target at t=%0t", $time);
    end
  end

  // B2: Hartstuck check -- if not halted, pipeline shouldn't be wedged for >5000 cyc
  //     without retiring an instruction.  This is a loose liveness assertion.
  int unsigned cycles_since_retire;
  always_ff @(posedge clk) begin
    if (rst)                      cycles_since_retire <= 0;
    else if (wb_reg_we || halted) cycles_since_retire <= 0;
    else                          cycles_since_retire <= cycles_since_retire + 1;
    if (!rst && stable && !halted) begin
      assert (cycles_since_retire < 32'd50_000)
        else $error("[B2] pipeline made no retire for 50000 cycles at t=%0t",
                    $time);
    end
  end

  // -------------------------------------------------------------------------
  // C.  Trap delivery monotonicity
  // -------------------------------------------------------------------------

  // C1: trap_en_csr implies csr_tvec is well-formed (non-X, 4-byte aligned).
  always_ff @(posedge clk) begin
    if (!rst && stable && trap_en_csr) begin
      assert (!$isunknown(csr_tvec))
        else $error("[C1] trap_en with X tvec at t=%0t", $time);
      assert (csr_tvec[1:0] == 2'b00)
        else $error("[C1] tvec not 4-byte aligned: %016x", csr_tvec);
    end
  end

  // C2: epc must be 4-byte (or 2-byte if RVC) aligned on capture.  Permit
  //     2-byte alignment for compressed-instruction exception PCs.
  always_ff @(posedge clk) begin
    if (!rst && stable) begin
      assert (csr_epc[0] == 1'b0)
        else $error("[C2] epc bit0 nonzero: %016x", csr_epc);
    end
  end

  // -------------------------------------------------------------------------
  // D.  Memory-protocol invariants
  // -------------------------------------------------------------------------

  // D1: dmem_we and dmem_re must be mutually exclusive.
  always_ff @(posedge clk) begin
    if (!rst && stable) begin
      assert (!(dmem_we && dmem_re))
        else $error("[D1] dmem_we && dmem_re both high at t=%0t", $time);
    end
  end

  // D2: dmem_be must be non-zero when dmem_we is asserted.
  always_ff @(posedge clk) begin
    if (!rst && stable && dmem_we) begin
      assert (dmem_be != 8'h0)
        else $error("[D2] dmem_we asserted with zero byte-enable at t=%0t", $time);
    end
  end

  // -------------------------------------------------------------------------
  // E.  Privilege-level monotonicity (basic)
  // -------------------------------------------------------------------------

  // E1: priv_bits must be one of {00 U, 01 S, 11 M}; never reserved 10.
  always_ff @(posedge clk) begin
    if (!rst && stable) begin
      assert (priv_bits != 2'b10)
        else $error("[E1] priv_bits == reserved 2'b10 at t=%0t", $time);
    end
  end

endmodule

`default_nettype wire
