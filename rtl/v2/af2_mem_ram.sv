// af2_mem_ram.sv - storage of the caches.
// Data way: 512 x 64 simple dual port block RAM with byte enables. A read and a write to the
// same address in one cycle return the old data.
module af2_mem_bram #(parameter int AW = 9) (
  input  logic          clk,
  input  logic          en,                  // read enable: rd holds when 0
  input  logic [AW-1:0] ra,
  output logic [63:0]   rd,
  input  logic [7:0]    we,
  input  logic [AW-1:0] wa,
  input  logic [63:0]   wd
);
  (* ram_style = "block" *) logic [63:0] mem [1 << AW];
  initial for (int i = 0; i < (1 << AW); i++) mem[i] = 64'd0;
  always_ff @(posedge clk) begin
    for (int b = 0; b < 8; b++) if (we[b]) mem[wa][8*b +: 8] <= wd[8*b +: 8];
    if (en) rd <= mem[ra];
  end
endmodule

// Small state (tags, dirty bits, replacement bits): LUT RAM with asynchronous read.
module af2_mem_lram #(parameter int W = 20, parameter int AW = 6) (
  input  logic          clk,
  input  logic [AW-1:0] ra,
  output logic [W-1:0]  rd,
  input  logic          we,
  input  logic [AW-1:0] wa,
  input  logic [W-1:0]  wd
);
  (* ram_style = "distributed" *) logic [W-1:0] mem [1 << AW];
  initial for (int i = 0; i < (1 << AW); i++) mem[i] = '0;
  always_ff @(posedge clk) if (we) mem[wa] <= wd;
  assign rd = mem[ra];
endmodule
