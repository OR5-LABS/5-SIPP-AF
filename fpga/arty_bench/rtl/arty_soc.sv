// arty_soc.sv - benchmark SoC for the 5-SIPP-AF v2 core on the Arty A7-100T.
//   0x8000_0000 RAM 128 KB (af2_tcm, no wait states)
//   0x1000_0000 W: UART TX byte        0x1000_0004 R: bit0 = TX busy
//   0x2000_0000 W: done/result (LEDs)  0x2000_0008 R: free-running cycle counter (32 bits)
module arty_soc #(
  parameter int    CLK_HZ     = 100_000_000,
  parameter int    BAUD       = 115_200,
  parameter        MEMFILE    = "firmware.mem"
)(
  input  wire         clk,
  input  wire         rst,
  output wire         serial_tx,
  output logic [31:0] result,
  output logic        done
);
  wire        if_req, if_sign, if_valid, dm_req, dm_kill, dm_sign, dm_sc_fail, cm_req, cm_done, ram_valid;
  wire [38:0] if_va, dm_va;
  wire [31:0] if_rdata;
  wire [1:0]  if_fault, dm_size, ram_fault;
  wire [2:0]  dm_op;
  wire [4:0]  dm_amo;
  wire [63:0] dm_wdata, ram_rdata;
  wire [7:0]  dm_be;
  logic [63:0] cycles;
  logic        per_v, per_we;
  wire  [31:0] per_rdata;
  logic [31:0] per_wdata;
  logic [31:2] per_a;

  af2_core u_core (.clk, .rst, .if_req, .if_flush(), .if_va, .if_sign, .if_valid, .if_rdata, .if_fault,
    .dm_req, .dm_kill, .dm_va, .dm_sign, .dm_op, .dm_amo, .dm_size, .dm_wdata, .dm_be,
    .dm_valid(per_v | ram_valid), .dm_rdata(per_v ? {2{per_rdata}} : ram_rdata), .dm_fault(per_v ? 2'd0 : ram_fault), .dm_sc_fail,
    .cm_req, .cm_fencei(), .cm_sfence(), .cm_use_va(), .cm_use_asid(), .cm_va(), .cm_asid(), .cm_done,
    .satp(), .if_priv(), .dm_priv(), .sum(), .mxr(), .pmpcfg(), .pmpaddr(), .pmp_upd(),
    .mtip(1'b0), .msip(1'b0), .meip(1'b0), .seip(1'b0), .time_i(cycles),
    .retire_valid(), .retire_rd_we(), .retire_pc(), .retire_rd_val(), .retire_instr(), .retire_rd());

  wire dm_per = !dm_sign && dm_va[38:30] == 9'd0;      // below 0x4000_0000: peripherals
  af2_tcm #(.MEMFILE(MEMFILE)) u_ram (.clk, .rst, .wait_i(1'b0), .wait_d(1'b0),
    .if_req, .if_sign, .if_va, .if_valid, .if_rdata, .if_fault,
    .dm_req(dm_req && !dm_per), .dm_kill, .dm_sign, .dm_va, .dm_op, .dm_amo, .dm_size, .dm_wdata, .dm_be,
    .dm_valid(ram_valid), .dm_rdata(ram_rdata), .dm_fault(ram_fault), .dm_sc_fail, .cm_done);

  // ---- peripherals: registered address phase, effect in the data phase ------------
  always_ff @(posedge clk) begin
    cycles    <= rst ? 64'd0 : cycles + 64'd1;
    per_v     <= !rst && dm_req && dm_per;
    per_we    <= (dm_op == 3'd1);
    per_a     <= dm_va[31:2];
    per_wdata <= dm_wdata[31:0];
  end
  wire tx_write   = per_v && per_we && !dm_kill && per_a[28] && !per_a[2];
  wire done_write = per_v && per_we && !dm_kill && per_a[29] && !per_a[3];

  localparam int DIV = CLK_HZ / BAUD;
  logic [9:0] tx_shift;
  logic [3:0] tx_bits;
  logic [15:0] tx_cnt;
  wire tx_busy  = (tx_bits != 0);
  assign serial_tx = (tx_bits != 0) ? tx_shift[0] : 1'b1;

  always_ff @(posedge clk) begin
    if (rst) begin
      tx_bits <= 0; tx_cnt <= 0; tx_shift <= '1;
    end else if (tx_write && tx_bits == 0) begin
      tx_shift <= {1'b1, per_wdata[7:0], 1'b0}; tx_bits <= 4'd10; tx_cnt <= 16'(DIV-1);
    end else if (tx_bits != 0) begin
      if (tx_cnt == 0) begin
        tx_shift <= {1'b1, tx_shift[9:1]}; tx_bits <= tx_bits - 4'd1; tx_cnt <= 16'(DIV-1);
      end else tx_cnt <= tx_cnt - 16'd1;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin done <= 1'b0; result <= '0; end
    else if (done_write) begin done <= 1'b1; result <= per_wdata; end
  end

  assign per_rdata = per_a[29] ? cycles[31:0] : {31'd0, tx_busy};

`ifdef VERILATOR
  always @(posedge clk) if (tx_write && tx_bits == 0) $write("%c", per_wdata[7:0]);
`endif
endmodule
