// ============================================================================
// trishul_bram.sv — Dual-port BRAM, 64-bit word addressing.
//   Port A: instruction fetch read (32-bit instr, combinational).
//   Port B: data RW (64-bit word with byte enables, registered).
// ============================================================================

`default_nettype none

module trishul_bram #(
  parameter int DEPTH = 8192          // 64 KB / 8 bytes
)(
  input  logic        clk,
  input  logic        rst /*verilator public*/,
  input  logic [63:0] a_addr,
  output logic [31:0] a_rdata,
  input  logic [63:0] b_addr,
  input  logic [63:0] b_wdata,
  input  logic [7:0]  b_be,
  input  logic        b_we,
  input  logic        b_re,
  output logic [63:0] b_rdata,
  output logic        b_valid
);

  (* ram_style = "block" *)
  logic [63:0] mem [0:DEPTH-1];

  // Port A: combinational instruction read.  Lower 32 bits or upper 32 bits
  // of the 64-bit word, selected by bit[2] of the address.
  logic [12:0] a_word_addr;
  assign a_word_addr = a_addr[15:3];
  assign a_rdata = a_addr[2] ? mem[a_word_addr][63:32] : mem[a_word_addr][31:0];

  logic [12:0] b_word_addr;
  assign b_word_addr = b_addr[15:3];

  always_ff @(posedge clk) begin
    if (b_we) begin
      if (b_be[0]) mem[b_word_addr][ 7: 0] <= b_wdata[ 7: 0];
      if (b_be[1]) mem[b_word_addr][15: 8] <= b_wdata[15: 8];
      if (b_be[2]) mem[b_word_addr][23:16] <= b_wdata[23:16];
      if (b_be[3]) mem[b_word_addr][31:24] <= b_wdata[31:24];
      if (b_be[4]) mem[b_word_addr][39:32] <= b_wdata[39:32];
      if (b_be[5]) mem[b_word_addr][47:40] <= b_wdata[47:40];
      if (b_be[6]) mem[b_word_addr][55:48] <= b_wdata[55:48];
      if (b_be[7]) mem[b_word_addr][63:56] <= b_wdata[63:56];
    end
    if (b_re) b_rdata <= mem[b_word_addr];
  end

  always_ff @(posedge clk) begin
    b_valid <= b_re | b_we;
  end

endmodule

`default_nettype wire
