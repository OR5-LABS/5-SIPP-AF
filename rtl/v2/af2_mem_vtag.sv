// af2_mem_vtag.sv - virtual tags for the hit path of both caches. Each line remembers the virtual page,
// the mode and the permission of its last access that went through the TLB, the PMP and the physical tag.
// If they match, the access hits without a TLB lookup. The physical tags stay in charge: a line has at most
// one virtual tag, and an access without a match takes the TLB and the physical tag one cycle later.
// Entries carry a generation number; a flush (SFENCE.VMA, PMP or satp write, SUM or MXR change, cache
// invalidation) starts a new one. When the numbers are used up, all entries are cleared in 64 cycles.
module af2_mem_vtag (
  input  logic        clk, rst,
  input  logic        flush,
  input  logic        en,                    // read enable: the outputs hold when 0
  input  logic [5:0]  ra,                    // address phase
  input  logic [30:0] key,                   // data phase: {sign, translated, privilege, page number}
  input  logic        need_w,
  output logic [3:0]  hit,                   // valid only while on = 1
  output logic        on,                    // 0: clearing
  input  logic        look,                  // this data phase is a lookup: remember it for set
  // one cycle after the lookup: the access was good, the line is in way set_way
  input  logic        set,
  input  logic [3:0]  set_way,
  input  logic        set_wok,               // stores are allowed too
  // a line is replaced
  input  logic        clr,
  input  logic [3:0]  clr_way,
  input  logic [5:0]  idx                    // set of set and clr
);
  logic [35:0] rd [4], wd [4];               // {generation, key, store allowed, load or fetch allowed}
  logic [3:0]  we, same, same_q;
  logic [5:0]  wa, cnt;
  logic [2:0]  gen, gen_q;
  for (genvar w = 0; w < 4; w++) begin : g_w
    (* ram_style = "block" *) logic [35:0] mem [64];
    initial for (int i = 0; i < 64; i++) mem[i] = 36'd0;
    always_ff @(posedge clk) begin
      if (we[w]) mem[wa] <= wd[w];
      if (en) rd[w] <= mem[ra];
    end
    assign same[w] = (rd[w][32:2] == key);
    assign hit[w]  = ({rd[w][35:2], need_w ? rd[w][1] : rd[w][0]} == {gen, key, 1'b1});
  end
  always_comb begin
    wa = on ? idx : cnt;
    for (int w = 0; w < 4; w++) begin
      // a second entry with the same key would give two hits, so set removes it
      we[w] = !on || (set && (set_way[w] || same_q[w])) || (clr && clr_way[w]);
      wd[w] = (on && set && set_way[w]) ? {gen_q, key, set_wok, 1'b1} : 36'd0;
    end
  end
  always_ff @(posedge clk) begin
    if (look) begin gen_q <= gen; same_q <= same; end
    if (!on) begin cnt <= cnt + 1'b1; if (&cnt) on <= 1'b1; end
    if (flush) begin
      gen <= gen + 1'b1;
      if (&gen) begin on <= 1'b0; cnt <= '0; end
    end
    if (rst) begin gen <= '0; cnt <= '0; on <= 1'b0; end
  end
endmodule
