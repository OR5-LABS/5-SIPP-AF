// af2_core with 16 MB of RAM (af2_tcm) and test devices, for complete programs.
//   0x0200_0000 msip   0x0200_4000 mtimecmp   0x0200_BFF8 mtime
//   0x1000_0000 W character   0x1000_0010 W external interrupt M   0x1000_0018 W external interrupt S
// Any other address below 0x8000_0000 gives an access fault.
module vtop (input wire clk, rst, wait_i, wait_d,
  output wire st, output wire [31:0] st_a, output wire [63:0] st_d, output wire ch_v, output wire [7:0] ch,
  output wire rv, output wire [63:0] rpc);
  wire if_req, if_sign, if_valid, dm_req, dm_kill, dm_sign, dm_sc_fail, cm_done, ram_valid;
  wire [38:0] if_va, dm_va; wire [31:0] if_rdata; wire [1:0] if_fault, dm_size, ram_fault; wire [2:0] dm_op; wire [4:0] dm_amo;
  wire [63:0] dm_wdata, ram_rdata; wire [7:0] dm_be;
  logic [63:0] mtime, mtimecmp, per_rdata, per_wdata; logic msip, meip, seip, per_v, per_we; logic [28:3] per_a; logic [7:0] per_be;
  af2_core u_core (.clk, .rst, .if_req, .if_flush(), .if_va, .if_sign, .if_valid, .if_rdata, .if_fault,
    .dm_req, .dm_kill, .dm_va, .dm_sign, .dm_op, .dm_amo, .dm_size, .dm_wdata, .dm_be,
    .dm_valid(per_v | ram_valid), .dm_rdata(per_v ? per_rdata : ram_rdata), .dm_fault(per_v ? 2'd0 : ram_fault), .dm_sc_fail,
    .cm_req(), .cm_fencei(), .cm_sfence(), .cm_use_va(), .cm_use_asid(), .cm_va(), .cm_asid(), .cm_done,
    .satp(), .if_priv(), .dm_priv(), .sum(), .mxr(), .pmpcfg(), .pmpaddr(), .pmp_upd(),
    .mtip(mtime >= mtimecmp), .msip, .meip, .seip, .time_i(mtime),
    .retire_valid(rv), .retire_rd_we(), .retire_pc(rpc), .retire_rd_val(), .retire_instr(), .retire_rd());
  // plain loads and stores only: atomics on devices go to the RAM model, which faults them
  wire per = !dm_sign && (dm_op < 3'd2) && (dm_va[38:24] == 15'h02 || dm_va[38:24] == 15'h10);
  af2_tcm #(.AW(24)) u_ram (.clk, .rst, .wait_i, .wait_d, .if_req, .if_sign, .if_va, .if_valid, .if_rdata, .if_fault,
    .dm_req(dm_req && !per), .dm_kill, .dm_sign, .dm_va, .dm_op, .dm_amo, .dm_size, .dm_wdata, .dm_be,
    .dm_valid(ram_valid), .dm_rdata(ram_rdata), .dm_fault(ram_fault), .dm_sc_fail, .cm_done);
  function automatic logic [63:0] mrg(input logic [63:0] o, n, input logic [7:0] b);
    for (int i = 0; i < 8; i++) mrg[8*i +: 8] = b[i] ? n[8*i +: 8] : o[8*i +: 8];
  endfunction
  wire w = per_v && per_we && !dm_kill;
  always_ff @(posedge clk) begin
    per_v <= !rst && dm_req && per; per_we <= (dm_op == 3'd1); per_a <= dm_va[28:3]; per_wdata <= dm_wdata; per_be <= dm_be;
    if (rst) begin mtime <= 0; mtimecmp <= '1; {msip, meip, seip} <= 0; end
    else begin
      mtime <= mtime + 1;
      if (w && !per_a[28]) case (per_a[15:3])
        13'h0000: if (per_be[0]) msip <= per_wdata[0];
        13'h0800: mtimecmp <= mrg(mtimecmp, per_wdata, per_be);
        13'h17FF: mtime <= mrg(mtime, per_wdata, per_be);
        default: ;
      endcase
      if (w && per_a[28]) case (per_a[15:3]) 13'h2: meip <= per_wdata[0]; 13'h3: seip <= per_wdata[0]; default: ; endcase
    end
  end
  assign per_rdata = per_a[28] ? 64'd0 : (per_a[15:3] == 13'h0800) ? mtimecmp : (per_a[15:3] == 13'h17FF) ? mtime : {63'd0, msip};
  assign ch_v = w && per_a[28] && per_a[15:3] == 0; assign ch = per_wdata[7:0];
  assign st = ram_valid && !dm_kill && ram_fault == 0 && u_ram.op == 3'd1; assign st_a = {8'h80, u_ram.a, 3'd0}; assign st_d = u_ram.wd;
endmodule
