// ooc_top.sv - registers around af2_mem_top for out-of-context timing. The data address comes from
// a 64-bit adder behind registers and dm_req is gated by dm_valid, as in a core; the fetch address
// comes from registers and if_valid only enables it (contract). Every output ends in a register. The PMP registers and satp are plain registers here and belong to the core's area.
module ooc_top (input logic clk, rst, input logic [63:0] din, input logic [5:0] sel, input logic we, output logic [63:0] dout);
  logic [63:0] a, b, satp, wd;  logic [38:0] iva, pc4; logic [31:0] ctl; logic [7:0][7:0] pc; logic [7:0][53:0] pa;
  logic d_req, i_req, d_v, i_v, scf, cmd, busy, ibusy; logic [1:0] d_f, i_f; logic [63:0] d_r; logic [31:0] i_r;
  logic arv, awv, wv, rr, br, wl; logic [31:0] ara, awa; logic [63:0] wdt; logic [7:0] ws, arl, awl; logic [0:0] arid, awid;
  logic [2:0] ars, aws, arp, awp; logic [1:0] arb, awb; logic [3:0] arc, awc; logic [63:0] rd; logic [15:0] axi;
  always_ff @(posedge clk) begin
    if (we) case (sel)
      0: a <= din; 1: b <= din; 2: satp <= din; 3: wd <= din; 4: iva <= din[38:0]; 5: ctl <= din[31:0]; 6: rd <= din; 7: axi <= din[15:0];
      8,9,10,11,12,13,14,15: begin pa[sel[2:0]] <= din[53:0]; pc[sel[2:0]] <= din[61:54]; end default: ; endcase
    else if (i_v) iva <= pc4;
    pc4 <= iva + 39'd8;                                           // next address from registers, if_valid only enables
    d_req <= we; i_req <= din[0]; busy <= !d_v; ibusy <= !i_v;
  end
  wire [63:0] va = a + b;
  af2_mem_top u (.clk, .rst, .if_req(i_req && (i_v || !ibusy)), .if_flush(ctl[31]), .if_va(iva), .if_sign(ctl[30]), .if_valid(i_v), .if_rdata(i_r), .if_fault(i_f),
    .dm_req(d_req && (d_v || !busy)), .dm_va(va[38:0]), .dm_sign(va[39]), .dm_op(ctl[2:0]), .dm_amo(ctl[7:3]), .dm_size(ctl[9:8]), .dm_wdata(wd), .dm_be(ctl[17:10]),
    .dm_kill(ctl[18]), .dm_valid(d_v), .dm_rdata(d_r), .dm_fault(d_f), .dm_sc_fail(scf), .satp, .if_priv(ctl[20:19]), .dm_priv(ctl[22:21]), .sum(ctl[23]), .mxr(ctl[24]),
    .pmpcfg(pc), .pmpaddr(pa), .pmp_upd(ctl[25]), .cm_req(ctl[26]), .cm_fencei(ctl[27]), .cm_sfence(ctl[28]), .cm_use_va(1'b0), .cm_use_asid(1'b0), .cm_va('0), .cm_asid('0), .cm_done(cmd),
    .m_arvalid(arv), .m_arready(axi[0]), .m_araddr(ara), .m_arid(arid), .m_arlen(arl), .m_arsize(ars), .m_arburst(arb), .m_arcache(arc), .m_arprot(arp),
    .m_rvalid(axi[1]), .m_rready(rr), .m_rdata(rd), .m_rid(axi[2]), .m_rresp(axi[4:3]), .m_rlast(axi[5]), .m_awvalid(awv), .m_awready(axi[6]), .m_awaddr(awa), .m_awid(awid),
    .m_awlen(awl), .m_awsize(aws), .m_awburst(awb), .m_awcache(awc), .m_awprot(awp), .m_wvalid(wv), .m_wready(axi[7]), .m_wdata(wdt), .m_wstrb(ws), .m_wlast(wl),
    .m_bvalid(axi[8]), .m_bready(br), .m_bresp(axi[10:9]), .m_bid(axi[11]));
  logic [63:0] q1; logic [31:0] q2; logic [63:0] q3, q4; logic [31:0] q5, q6; logic [40:0] q7;
  always_ff @(posedge clk) begin
    q1 <= d_r; q2 <= i_r; q3 <= wdt; q5 <= ara; q6 <= awa;
    q7 <= {d_v, i_v, d_f, i_f, scf, cmd, arv, arid, arl[3:0], ars, arb, arc, awv, awl[3:0], aws, wv, ws, wl, rr, br};
    dout <= sel[0] ? q1 : sel[1] ? {q2, q5} : sel[2] ? q3 : {q6, q7[31:0]} ^ {55'd0, q7[40:32]};
  end
endmodule
