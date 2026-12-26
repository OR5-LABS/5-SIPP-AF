// ============================================================================
// five_sipp_af_soc.sv — 5-SIPP-AF SoC top-level (64-bit bus).
//
// Memory map:
//   0x00000000 – 0x0000FFFF : IRAM (64 KB, port A = ifetch, port B = data)
//   0x02000000 – 0x0200FFFF : CLINT
//   0x0C000000 – 0x0CFFFFFF : PLIC
//   0x10000000              : UART (low 16 bytes)
//   0x20000000              : Tohost (sim handshake)
//   0x30000000 – 0x30000FFF : Keccak-f[1600] (PQC)
//   0x30001000 – 0x3000100F : TRNG (PQC)
//   0x30002000 – 0x3000203F : Kyber NTT butterfly (PQC)
//   0x80000000 – 0x8000FFFF : DRAM (64 KB)
// ============================================================================

`default_nettype none

module five_sipp_af_soc #(
  parameter int CLK_HZ     = 50_000_000,
  parameter int UART_BAUD  = 115_200,
  parameter int IRAM_WORDS = 8192,
  parameter int DRAM_WORDS = 8192
)(
  input  logic        clk, rst,
  output logic [7:0]  leds,
  output logic [63:0] tohost,
  output logic        tohost_we,
  output logic        halted_o,
  // Real serial pins.  Drive rx=1 in TBs.
  output logic        serial_tx,
  input  logic        serial_rx
);

  import five_sipp_af_pkg::*;

  logic [63:0] imem_addr;
  logic [31:0] imem_rdata;
  logic [63:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic [7:0]  dmem_be;
  logic        dmem_we, dmem_re, dmem_valid;

  logic mtip, msip, meip, seip;
  logic [63:0] clint_mtime;            // Sstc: mtime from CLINT into the core

  five_sipp_af_core #(.RESET_ADDR(64'h0), .FAST_STORE(1'b1)) u_core (
    .dmem_fast_ok(iram_sel || dram_sel), .dmem_fast_rdata(iram_sel ? iram_fast : dram_fast),
    .clk(clk), .rst(rst),
    .imem_addr(imem_addr), .imem_rdata(imem_rdata),
    .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
    .dmem_be(dmem_be), .dmem_we(dmem_we), .dmem_re(dmem_re),
    .dmem_rdata(dmem_rdata), .dmem_valid(dmem_valid),
    .mtip(mtip), .msip(msip), .meip(meip), .seip(seip),
    .time_i(clint_mtime),
    // Single-hart SoC: no external snoop agent, amo_busy unused.
    .snoop_we(1'b0), .snoop_addr(64'h0),
    .amo_busy(/*unconnected*/),
    .halted(halted_o)
  );

  // Address decode
  logic [63:0] iram_fast, dram_fast;
  logic iram_sel, dram_sel, uart_sel, clint_sel, plic_sel, tohost_sel;
  logic keccak_sel, trng_sel, ntt_sel;
  always_comb begin
    iram_sel = 1'b0; dram_sel = 1'b0; uart_sel = 1'b0;
    clint_sel = 1'b0; plic_sel = 1'b0; tohost_sel = 1'b0;
    keccak_sel = 1'b0; trng_sel = 1'b0; ntt_sel = 1'b0;
    if (dmem_addr[63:32] == 32'h0) begin
      casez (dmem_addr[31:24])
        8'h00:   iram_sel  = (dmem_addr[23:16] == 8'h00);
        8'h02:   clint_sel = (dmem_addr[23:16] == 8'h00);
        8'h0C:   plic_sel  = 1'b1;
        8'h10:   uart_sel  = 1'b1;
        8'h20:   tohost_sel = (dmem_addr[23:0] == 24'h0);
        8'h30: begin
          if (dmem_addr[23:12] == 12'h000) keccak_sel = 1'b1;
          if (dmem_addr[23:12] == 12'h001) trng_sel   = 1'b1;
          if (dmem_addr[23:12] == 12'h002) ntt_sel    = 1'b1;
        end
        8'h80:   dram_sel = (dmem_addr[23:16] == 8'h00);
        default: ;
      endcase
    end
  end

  // IRAM
  logic [63:0] iram_b_rdata;
  logic        iram_b_valid;
  five_sipp_af_bram #(.DEPTH(IRAM_WORDS)) u_iram (
    .clk(clk), .rst(rst),
    .a_addr(imem_addr), .a_rdata(imem_rdata),
    .b_addr(dmem_addr), .b_wdata(dmem_wdata), .b_be(dmem_be),
    .b_we(dmem_we && iram_sel), .b_re(dmem_re && iram_sel),
    .b_rdata(iram_b_rdata), .b_valid(iram_b_valid), .b_rdata_n(iram_fast)
  );

  // DRAM
  logic [63:0] dram_b_rdata;
  logic        dram_b_valid;
  five_sipp_af_bram #(.DEPTH(DRAM_WORDS)) u_dram (
    .clk(clk), .rst(rst),
    .a_addr(64'h0), .a_rdata(/*unused*/),
    .b_addr(dmem_addr), .b_wdata(dmem_wdata), .b_be(dmem_be),
    .b_we(dmem_we && dram_sel), .b_re(dmem_re && dram_sel),
    .b_rdata(dram_b_rdata), .b_valid(dram_b_valid), .b_rdata_n(dram_fast)
  );

  // UART
  logic [7:0] uart_rdata;
  logic       uart_tx_irq, uart_rx_irq;
  five_sipp_af_uart #(.CLK_HZ(CLK_HZ), .BAUD(UART_BAUD)) u_uart (
    .clk(clk), .rst(rst),
    .addr(dmem_addr[3:0]),
    .wdata(dmem_wdata[7:0]),
    .we(dmem_we && uart_sel),
    .re(dmem_re && uart_sel),
    .rdata(uart_rdata),
    .serial_tx(serial_tx),
    .serial_rx(serial_rx),
    .tx_irq(uart_tx_irq),
    .rx_irq(uart_rx_irq)
  );

  // CLINT
  logic [63:0] clint_rdata;
  five_sipp_af_clint u_clint (
    .clk(clk), .rst(rst),
    .addr(dmem_addr[15:0]),
    .wdata(dmem_wdata),
    .we(dmem_we && clint_sel),
    .rdata(clint_rdata),
    .mtip(mtip), .msip(msip),
    .mtime_o(clint_mtime)
  );

  // PLIC
  logic [63:0] plic_rdata;
  logic [7:0]  plic_src;
  always_comb begin
    plic_src = 8'h0;
    plic_src[0] = uart_tx_irq;
    plic_src[1] = uart_rx_irq;
  end
  five_sipp_af_plic #(.N_SOURCES(8)) u_plic (
    .clk(clk), .rst(rst),
    .addr(dmem_addr[23:0]),
    .wdata(dmem_wdata),
    .we(dmem_we && plic_sel),
    .re(dmem_re && plic_sel),
    .rdata(plic_rdata),
    .src(plic_src),
    .meip(meip), .seip(seip)
  );

  // Keccak
  logic [63:0] keccak_rdata;
  logic        keccak_busy;
  five_sipp_af_keccak u_keccak (
    .clk(clk), .rst(rst),
    .addr(dmem_addr[11:0]),
    .wdata(dmem_wdata),
    .we(dmem_we && keccak_sel),
    .rdata(keccak_rdata),
    .busy(keccak_busy)
  );

  // TRNG
  logic [63:0] trng_rdata;
  five_sipp_af_trng u_trng (
    .clk(clk), .rst(rst),
    .addr(dmem_addr[3:0]),
    .wdata(dmem_wdata),
    .we(dmem_we && trng_sel),
    .re(dmem_re && trng_sel),
    .rdata(trng_rdata)
  );

  // NTT
  logic [63:0] ntt_rdata;
  five_sipp_af_ntt u_ntt (
    .clk(clk), .rst(rst),
    .addr(dmem_addr[5:0]),
    .wdata(dmem_wdata),
    .we(dmem_we && ntt_sel),
    .rdata(ntt_rdata)
  );

  // Read mux
  always_comb begin
    dmem_rdata = 64'h0;
    dmem_valid = 1'b0;
    if (iram_sel) begin
      dmem_rdata = iram_b_rdata; dmem_valid = iram_b_valid;
    end else if (dram_sel) begin
      dmem_rdata = dram_b_rdata; dmem_valid = dram_b_valid;
    end else if (uart_sel) begin
      dmem_rdata = {56'h0, uart_rdata}; dmem_valid = 1'b1;
    end else if (clint_sel) begin
      dmem_rdata = clint_rdata; dmem_valid = 1'b1;
    end else if (plic_sel) begin
      dmem_rdata = plic_rdata; dmem_valid = 1'b1;
    end else if (keccak_sel) begin
      dmem_rdata = keccak_rdata; dmem_valid = 1'b1;
    end else if (trng_sel) begin
      dmem_rdata = trng_rdata; dmem_valid = 1'b1;
    end else if (ntt_sel) begin
      dmem_rdata = ntt_rdata; dmem_valid = 1'b1;
    end else if (tohost_sel) begin
      dmem_rdata = 64'h0; dmem_valid = 1'b1;
    end else begin
      dmem_valid = 1'b1;
    end
  end

  // tohost
  always_ff @(posedge clk) begin
    if (rst) begin
      tohost <= 64'h0; tohost_we <= 1'b0;
    end else begin
      tohost_we <= 1'b0;
      if (dmem_we && tohost_sel) begin
        tohost    <= dmem_wdata;
        tohost_we <= 1'b1;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) leds <= 8'h0;
    else if (dmem_we && (dmem_addr == 64'h2000_1000)) leds <= dmem_wdata[7:0];
  end

endmodule

`default_nettype wire
