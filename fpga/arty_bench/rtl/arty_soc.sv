// arty_soc.sv - benchmark SoC for 5-SIPP-AF v2 (af2_top: core, FPU, MMU, caches) on the Arty A7-100T.
// One AXI slave: block RAM and a few devices. The system with DDR3 is fpga/arty_linux.
//   0x8000_0000 RAM 128 KB
//   0x0200_0000 msip   0x0200_4000 mtimecmp   0x0200_BFF8 mtime (core clock)
//   0x1000_0000 W: UART TX byte        0x1000_0004 R: bit0 = TX busy
//   0x2000_0000 W: done/result (LEDs)  0x2000_0008 R: free-running cycle counter (32 bits)
// Anything else answers with a bus error.
module arty_soc #(
  parameter int    CLK_HZ     = 100_000_000,
  parameter int    BAUD       = 115_200,
  parameter int    AW         = 17,
  parameter        MEMFILE    = "firmware.mem"
)(
  input  wire         clk,
  input  wire         rst,
  output wire         serial_tx,
  output logic [31:0] result,
  output logic        done
);
  wire        arvalid, rready, awvalid, wvalid, wlast, bready;
  wire [31:0] araddr, awaddr;
  wire [0:0]  arid;
  wire [7:0]  arlen, wstrb;
  wire [2:0]  arsize, awsize;
  wire [1:0]  arburst;
  wire [63:0] wdata;
  logic       r_v, r_last, r_err, b_v, b_err;
  logic [0:0] r_id;
  wire [63:0] r_data;
  logic [63:0] mtime, mtimecmp;
  logic        msip;

  logic arready, awready, wready;
  af2_top u_af2 (.clk, .rst, .mtip(mtime >= mtimecmp), .msip, .meip(1'b0), .seip(1'b0), .time_i(mtime),
    .m_arvalid(arvalid), .m_arready(arready), .m_araddr(araddr), .m_arid(arid), .m_arlen(arlen), .m_arsize(arsize), .m_arburst(arburst),
    .m_arcache(), .m_arprot(), .m_rvalid(r_v), .m_rready(rready), .m_rdata(r_data), .m_rid(r_id), .m_rresp({r_err, 1'b0}), .m_rlast(r_last),
    .m_awvalid(awvalid), .m_awready(awready), .m_awaddr(awaddr), .m_awid(), .m_awlen(), .m_awsize(awsize), .m_awburst(), .m_awcache(), .m_awprot(),
    .m_wvalid(wvalid), .m_wready(wready), .m_wdata(wdata), .m_wstrb(wstrb), .m_wlast(wlast), .m_bvalid(b_v), .m_bready(bready), .m_bresp({b_err, 1'b0}), .m_bid(1'b0),
    .retire_valid(), .retire_rd_we(), .retire_pc(), .retire_rd_val(), .retire_instr(), .retire_rd());

  // ---- reads: one burst at a time, one beat per cycle ---------------------------------
  logic        ra_v, ra_wrap;                    // burst in progress, address of its next beat
  logic [31:0] ra;
  logic [7:0]  ra_n;
  logic [2:0]  ra_sz;
  logic [0:0]  ra_id;
  logic [63:0] ram_q, dev_q;
  logic        q_ram;
  wire         adv  = !r_v || rready;
  assign arready = !ra_v;
  wire [31:0]  ra_inc = ra + (32'd1 << ra_sz);
  wire         ra_ram = (ra[31:AW] == (32'h8000_0000 >> AW));
  wire         tx_busy;
  always_ff @(posedge clk) begin
    if (rst) begin ra_v <= 1'b0; r_v <= 1'b0; end
    else begin
      if (arvalid && arready) begin
        ra_v <= 1'b1; ra <= araddr; ra_n <= arlen; ra_sz <= arsize; ra_id <= arid; ra_wrap <= (arburst == 2'b10);
      end else if (ra_v && adv) begin
        ra <= ra_wrap ? {ra[31:6], ra_inc[5:0]} : ra_inc;          // wrapping bursts are 64-byte lines
        ra_n <= ra_n - 8'd1; if (ra_n == 8'd0) ra_v <= 1'b0;
      end
      if (adv) begin r_v <= ra_v; r_last <= (ra_n == 8'd0); r_id <= ra_id; end
    end
    if (adv) begin
      q_ram <= ra_ram; r_err <= !ra_ram; dev_q <= 64'd0;
      case (ra[31:16])
        16'h0200: begin r_err <= 1'b0; dev_q <= (ra[15:3] == 13'h0) ? {63'd0, msip} : (ra[15:3] == 13'h0800) ? mtimecmp : mtime; end
        16'h1000: begin r_err <= 1'b0; dev_q <= {31'd0, tx_busy, 32'd0}; end
        16'h2000: begin r_err <= 1'b0; dev_q <= {2{mtime[31:0]}}; end
        default: ;
      endcase
    end
  end
  assign r_data = q_ram ? ram_q : dev_q;

  // ---- writes: address, then data, then the response --------------------------------------
  logic        wa_v;
  logic [31:0] wa;
  logic [2:0]  wa_sz;
  assign awready = !wa_v && !b_v; assign wready = wa_v;
  wire         w     = wvalid && wa_v;
  wire         w_ram = (wa[31:AW] == (32'h8000_0000 >> AW));
  wire         w_dev = (wa[31:16] == 16'h0200) || (wa[31:16] == 16'h1000) || (wa[31:16] == 16'h2000);
  always_ff @(posedge clk) begin
    if (rst) begin wa_v <= 1'b0; b_v <= 1'b0; end
    else begin
      if (awvalid && awready) begin wa_v <= 1'b1; wa <= awaddr; wa_sz <= awsize; b_err <= 1'b0; end
      else if (w) begin
        wa <= wa + (32'd1 << wa_sz); if (!w_ram && !w_dev) b_err <= 1'b1;
        if (wlast) begin wa_v <= 1'b0; b_v <= 1'b1; end
      end
      if (b_v && bready) b_v <= 1'b0;
    end
  end
  (* ram_style = "block" *) logic [63:0] ram [0:(1<<(AW-3))-1];
  initial $readmemh(MEMFILE, ram);
  always_ff @(posedge clk) begin
    if (adv) ram_q <= ram[ra[AW-1:3]];
  end
  always_ff @(posedge clk) begin
    for (int i = 0; i < 8; i++) if (w && w_ram && wstrb[i]) ram[wa[AW-1:3]][8*i +: 8] <= wdata[8*i +: 8];
  end

  // ---- devices -------------------------------------------------------------------------------
  wire tx_write   = w && (wa[31:16] == 16'h1000) && wstrb[0];
  wire done_write = w && (wa[31:16] == 16'h2000) && wstrb[0];
  always_ff @(posedge clk) begin
    if (rst) begin mtime <= 64'd0; mtimecmp <= '1; msip <= 1'b0; done <= 1'b0; result <= 32'd0; end
    else begin
      mtime <= mtime + 64'd1;
      if (w && wa[31:16] == 16'h0200) begin
        if (wa[15:3] == 13'h0 && wstrb[0]) msip <= wdata[0];
        for (int i = 0; i < 8; i++) if (wstrb[i]) begin
          if (wa[15:3] == 13'h0800) mtimecmp[8*i +: 8] <= wdata[8*i +: 8];
          if (wa[15:3] == 13'h17FF) mtime[8*i +: 8] <= wdata[8*i +: 8];
        end
      end
      if (done_write) begin done <= 1'b1; result <= wdata[31:0]; end
    end
  end

  localparam int DIV = CLK_HZ / BAUD;
  logic [9:0]  tx_shift;
  logic [3:0]  tx_bits;
  logic [15:0] tx_cnt;
  assign tx_busy   = (tx_bits != 0);
  assign serial_tx = (tx_bits != 0) ? tx_shift[0] : 1'b1;
  always_ff @(posedge clk) begin
    if (rst) begin tx_bits <= 0; tx_cnt <= 0; tx_shift <= '1; end
    else if (tx_write && tx_bits == 0) begin
      tx_shift <= {1'b1, wdata[7:0], 1'b0}; tx_bits <= 4'd10; tx_cnt <= 16'(DIV-1);
    end else if (tx_bits != 0) begin
      if (tx_cnt == 0) begin tx_shift <= {1'b1, tx_shift[9:1]}; tx_bits <= tx_bits - 4'd1; tx_cnt <= 16'(DIV-1); end
      else tx_cnt <= tx_cnt - 16'd1;
    end
  end
`ifdef VERILATOR
  always @(posedge clk) if (tx_write && tx_bits == 0) $write("%c", wdata[7:0]);
`endif
endmodule
