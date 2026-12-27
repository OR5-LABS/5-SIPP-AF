// af2_linux_soc.sv - SoC for OpenSBI and Linux: af2_top, boot ROM, CLINT, PLIC, 16550 UART; memory outside, on AXI4.
//   0x0001_0000 boot ROM (reset)      0x0010_0000 test finisher (SiFive layout: 0x5555 power off, 0x7777 reset)
//   0x0200_0000 CLINT: msip 0x0, mtimecmp 0x4000, mtime 0xBFF8 (counts core clocks)
//   0x0C00_0000 PLIC, source 1: UART  0x1000_0000 UART, one register per 32-bit word
//   0x8000_0000 main memory, 2^MEM_AW bytes (s_* names as in fpga/arty_ddr: offset addresses)
// Any other address answers with a bus error. Devices take single 32-bit or 64-bit accesses.
module af2_linux_soc #(
  parameter int MEM_AW = 28,
  parameter int CLK_HZ = 50_000_000,
  parameter     ROMFILE = "bootrom.mem"
)(
  input  wire         clk, rst,
  input  wire         uart_rx,
  output wire         uart_tx,
  output logic        off, reboot,                                   // written by the test finisher
  output wire         mem_awvalid, input wire mem_awready, output wire [MEM_AW-1:0] mem_awaddr, output wire [0:0] mem_awid,
  output wire  [7:0]  mem_awlen, output wire [2:0] mem_awsize, output wire [1:0] mem_awburst,
  output wire         mem_wvalid, input wire mem_wready, output wire [63:0] mem_wdata, output wire [7:0] mem_wstrb, output wire mem_wlast,
  input  wire         mem_bvalid, output wire mem_bready, input wire [1:0] mem_bresp, input wire [0:0] mem_bid,
  output wire         mem_arvalid, input wire mem_arready, output wire [MEM_AW-1:0] mem_araddr, output wire [0:0] mem_arid,
  output wire  [7:0]  mem_arlen, output wire [2:0] mem_arsize, output wire [1:0] mem_arburst,
  input  wire         mem_rvalid, output wire mem_rready, input wire [63:0] mem_rdata, input wire [1:0] mem_rresp, input wire [0:0] mem_rid, input wire mem_rlast
);
  wire        arv, rr, awv, wv, wl, br; wire [31:0] ara, awa; wire [0:0] arid, awid; wire [7:0] arlen, awlen, ws;
  wire [2:0]  arsize, awsize; wire [1:0] arburst, awburst; wire [63:0] wd;
  wire        arr, awr, wr, rv, rl, bv; wire [63:0] rd; wire [0:0] rid; wire [1:0] rresp, bresp;
  logic [63:0] mtime, mtimecmp; logic msip; wire [1:0] ext;
  af2_top #(.RESET_PC(64'h1_0000), .FETCH_UNC_END(32'h0002_0000)) u_af2 (.clk, .rst, .mtip(mtime >= mtimecmp), .msip, .meip(ext[0]), .seip(ext[1]), .time_i(mtime),
    .m_arvalid(arv), .m_arready(arr), .m_araddr(ara), .m_arid(arid), .m_arlen(arlen), .m_arsize(arsize), .m_arburst(arburst), .m_arcache(), .m_arprot(),
    .m_rvalid(rv), .m_rready(rr), .m_rdata(rd), .m_rid(rid), .m_rresp(rresp), .m_rlast(rl),
    .m_awvalid(awv), .m_awready(awr), .m_awaddr(awa), .m_awid(awid), .m_awlen(awlen), .m_awsize(awsize), .m_awburst(awburst), .m_awcache(), .m_awprot(),
    .m_wvalid(wv), .m_wready(wr), .m_wdata(wd), .m_wstrb(ws), .m_wlast(wl), .m_bvalid(bv), .m_bready(br), .m_bresp(bresp), .m_bid(1'b0),
    .retire_valid(), .retire_rd_we(), .retire_pc(), .retire_rd_val(), .retire_instr(), .retire_rd());

  // ---- address decoding. Memory answers in order; a device access waits until no memory read is outstanding,
  // and the other way round, so the two read channels never overlap ------------------------------------------
  wire ar_mem = ara[31] && (ara[30:MEM_AW] == '0), aw_mem = awa[31] && (awa[30:MEM_AW] == '0);
  logic [2:0] mr_n;                                                      // memory read bursts outstanding
  logic       dr_v, dr_err, dw_v, dw_err, db_v, w_mem;  logic [31:0] dr_a, dw_a; logic [0:0] dr_id; logic dr_q; logic [63:0] dr_d; logic [7:0] dr_left;
  wire dev_busy = dr_v || dr_q;
  assign mem_arvalid = arv && ar_mem && !dev_busy && mr_n != 3'd7;
  wire   dev_ar      = arv && !ar_mem && !dev_busy && mr_n == 3'd0;
  assign arr = ar_mem ? (mem_arready && !dev_busy && mr_n != 3'd7) : dev_ar;
  assign mem_araddr = ara[MEM_AW-1:0]; assign mem_arid = arid; assign mem_arlen = arlen; assign mem_arsize = arsize; assign mem_arburst = arburst;
  assign rv = dr_q ? 1'b1 : mem_rvalid; assign rd = dr_q ? dr_d : mem_rdata; assign rid = dr_q ? dr_id : mem_rid;
  assign rresp = dr_q ? {dr_err, 1'b0} : mem_rresp; assign rl = dr_q ? (dr_left == 0) : mem_rlast; assign mem_rready = rr && !dr_q;
  always_ff @(posedge clk) mr_n <= rst ? 3'd0 : mr_n + 3'(mem_arvalid && mem_arready) - 3'(mem_rvalid && mem_rready && mem_rlast);

  // writes: one at a time; w_open says where the data goes
  logic w_open;
  assign mem_awvalid = awv && aw_mem && !w_open && !db_v; assign mem_awaddr = awa[MEM_AW-1:0]; assign mem_awid = awid; assign mem_awlen = awlen;
  assign mem_awsize = awsize; assign mem_awburst = awburst;
  assign awr = !w_open && !db_v && (aw_mem ? mem_awready : 1'b1);
  assign mem_wvalid = wv && w_open && w_mem; assign wr = w_open && (w_mem ? mem_wready : 1'b1); assign mem_wdata = wd; assign mem_wstrb = ws; assign mem_wlast = wl;
  assign bv = db_v || mem_bvalid; assign bresp = db_v ? {dw_err, 1'b0} : mem_bresp; assign mem_bready = br && !db_v;
  wire   dev_w = wv && w_open && !w_mem;
  always_ff @(posedge clk) begin
    if (rst) begin w_open <= 1'b0; db_v <= 1'b0; w_mem <= 1'b0; dw_err <= 1'b0; end
    else begin
      if (awv && awr) begin w_open <= 1'b1; w_mem <= aw_mem; dw_a <= awa; dw_err <= 1'b0; end
      if (wv && wr) begin
        if (!w_mem) dw_err <= dw_err || !hit(dw_a) || is_rom(dw_a);
        if (wl) begin w_open <= 1'b0; db_v <= !w_mem; end
      end
      if (db_v && br) db_v <= 1'b0;
    end
  end

  // ---- devices ------------------------------------------------------------------------------------------------
  function automatic logic is_rom(input logic [31:0] a);   is_rom   = (a[31:14] == 18'h4);    endfunction   // 16 KB
  function automatic logic is_fin(input logic [31:0] a);   is_fin   = (a[31:12] == 20'h00100); endfunction
  function automatic logic is_clint(input logic [31:0] a); is_clint = (a[31:16] == 16'h0200); endfunction
  function automatic logic is_plic(input logic [31:0] a);  is_plic  = (a[31:26] == 6'b000011); endfunction
  function automatic logic is_uart(input logic [31:0] a);  is_uart  = (a[31:12] == 20'h10000); endfunction
  function automatic logic hit(input logic [31:0] a); hit = is_rom(a) || is_fin(a) || is_clint(a) || is_plic(a) || is_uart(a); endfunction
  (* ram_style = "block" *) logic [63:0] rom [0:2047];
  initial $readmemh(ROMFILE, rom);
  logic [63:0] rom_q; logic dr_s;                                          // dr_s: ROM word is being read
  always_ff @(posedge clk) rom_q <= rom[dr_a[13:3]];

  wire        d_re = dr_v && dr_s;                                         // read strobe, once per beat
  wire        wlo  = dw_a[2] ? |ws[7:4] : |ws[3:0];
  wire [31:0] w32  = dw_a[2] ? wd[63:32] : wd[31:0];
  wire [31:0] plic_rd; wire [7:0] uart_rd; wire uart_irq;
  wire        p_we = dev_w && is_plic(dw_a) && wlo, u_we = dev_w && is_uart(dw_a) && (dw_a[2] ? ws[4] : ws[0]);
  af2_plic #(.N(7)) u_plic (.clk, .rst, .src({6'd0, uart_irq}), .we(p_we), .re(d_re && is_plic(dr_a) && !p_we), .a(p_we ? dw_a[23:2] : dr_a[23:2]), .wd(w32), .rd(plic_rd), .irq(ext));
  af2_uart16550 #(.CLK_HZ(CLK_HZ)) u_uart (.clk, .rst, .we(u_we), .re(d_re && is_uart(dr_a) && !u_we), .a(u_we ? dw_a[4:2] : dr_a[4:2]), .wd(w32[7:0]), .rd(uart_rd), .irq(uart_irq), .rx(uart_rx), .tx(uart_tx));
  wire        stall = (p_we && is_plic(dr_a)) || (u_we && is_uart(dr_a));  // the write uses the register port
  always_ff @(posedge clk) begin
    if (rst) begin dr_v <= 1'b0; dr_q <= 1'b0; dr_s <= 1'b0; end
    else begin
      if (dev_ar && arr) begin dr_v <= 1'b1; dr_s <= 1'b0; dr_a <= ara; dr_id <= arid; dr_left <= arlen; end
      else if (dr_v && !dr_s) dr_s <= 1'b1;
      else if (dr_v && !stall) begin
        dr_v <= 1'b0; dr_q <= 1'b1; dr_err <= !hit(dr_a);
        dr_d <= is_rom(dr_a) ? rom_q : is_clint(dr_a) ? ((dr_a[15:3] == 13'h0) ? {63'd0, msip} : (dr_a[15:3] == 13'h0800) ? mtimecmp : (dr_a[15:3] == 13'h17FF) ? mtime : 64'd0)
              : is_plic(dr_a) ? {2{plic_rd}} : is_uart(dr_a) ? {2{24'd0, uart_rd}} : 64'd0;
      end
      if (dr_q && rr) begin                                               // next beat of a burst, or the end
        dr_q <= 1'b0;
        if (dr_left != 0) begin dr_left <= dr_left - 8'd1; dr_v <= 1'b1; dr_s <= 1'b0; dr_a <= {dr_a[31:6], dr_a[5:0] + 6'd8}; end
      end
    end
    if (rst) begin mtime <= 64'd0; mtimecmp <= '1; msip <= 1'b0; off <= 1'b0; reboot <= 1'b0; end
    else begin
      mtime <= mtime + 64'd1; reboot <= 1'b0;
      if (dev_w && is_clint(dw_a)) begin
        if (dw_a[15:3] == 13'h0 && ws[0]) msip <= wd[0];
        for (int i = 0; i < 8; i++) if (ws[i]) begin
          if (dw_a[15:3] == 13'h0800) mtimecmp[8*i +: 8] <= wd[8*i +: 8];
          if (dw_a[15:3] == 13'h17FF) mtime[8*i +: 8] <= wd[8*i +: 8];
        end
      end
      if (dev_w && is_fin(dw_a) && ws[0]) begin if (w32[15:0] == 16'h5555 || w32[15:0] == 16'h3333) off <= 1'b1; if (w32[15:0] == 16'h7777) reboot <= 1'b1; end
    end
  end
endmodule
