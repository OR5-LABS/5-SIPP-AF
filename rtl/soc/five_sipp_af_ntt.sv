// ============================================================================
// five_sipp_af_ntt.sv — Kyber NTT butterfly accelerator (q = 3329).
//
// Computes one Cooley-Tukey butterfly per access:
//   result_a = (a + zeta·b) mod q
//   result_b = (a - zeta·b) mod q     (in canonical [0, q-1] form)
//
// Kyber (FIPS-203) uses 256-point NTT over Z_q with q=3329; this block is
// the inner kernel of polynomial multiplication used by all Kyber operations
// (Encaps/Decaps inner products, BaseMul, etc.).
//
// Memory map (block-local offset):
//   0x00 W   a       (low 12 bits)
//   0x08 W   b       (low 12 bits)
//   0x10 W   zeta    (low 12 bits)
//   0x18 R   res_a   = (a + zeta·b) mod q
//   0x20 R   res_b   = (a - zeta·b) mod q
//   0x28 R   prod_mod = (zeta·b) mod q
//   0x30 R   q       (constant = 3329)
// ============================================================================

`default_nettype none

module five_sipp_af_ntt (
  input  logic        clk, rst,
  input  logic [5:0]  addr,        // 64-byte window
  input  logic [63:0] wdata,
  input  logic        we,
  output logic [63:0] rdata
);

  localparam logic [11:0] Q = 12'd3329;

  logic [11:0] a_r, b_r, zeta_r;

  always_ff @(posedge clk) begin
    if (rst) begin
      a_r <= 12'h0; b_r <= 12'h0; zeta_r <= 12'h0;
    end else if (we) begin
      case (addr[5:3])
        3'd0: a_r    <= (wdata[11:0] < Q) ? wdata[11:0] : (wdata[11:0] - Q);
        3'd1: b_r    <= (wdata[11:0] < Q) ? wdata[11:0] : (wdata[11:0] - Q);
        3'd2: zeta_r <= (wdata[11:0] < Q) ? wdata[11:0] : (wdata[11:0] - Q);
        default: ;
      endcase
    end
  end

  logic [23:0] prod;
  logic [11:0] prod_mod;
  logic [12:0] sum_pre;
  logic [11:0] res_a, res_b;

  assign prod     = zeta_r * b_r;
  assign prod_mod = prod % Q;
  assign sum_pre  = a_r + prod_mod;
  assign res_a    = (sum_pre >= {1'b0, Q}) ? sum_pre[11:0] - Q : sum_pre[11:0];
  // res_b = (a + q - prod_mod) mod q
  assign res_b    = (a_r >= prod_mod) ? (a_r - prod_mod) : (a_r + Q - prod_mod);

  always_comb begin
    case (addr[5:3])
      3'd3:    rdata = {52'h0, res_a};
      3'd4:    rdata = {52'h0, res_b};
      3'd5:    rdata = {52'h0, prod_mod};
      3'd6:    rdata = {52'h0, Q};
      default: rdata = 64'h0;
    endcase
  end

endmodule

`default_nettype wire
