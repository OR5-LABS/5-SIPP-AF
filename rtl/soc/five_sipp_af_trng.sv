// ============================================================================
// five_sipp_af_trng.sv — 64-bit LFSR pseudo-TRNG for simulation.
//   0x00 R: random read (advances LFSR; returns 64-bit word)
//   0x08 W: seed
//   0x10 R: status (1 = ready)
// ============================================================================

`default_nettype none

module five_sipp_af_trng (
  input  logic        clk, rst,
  input  logic [3:0]  addr,
  input  logic [63:0] wdata,
  input  logic        we, re,
  output logic [63:0] rdata
);

  // 64-bit maximal-length LFSR (xnor primitive polynomial — taps 64, 63, 61, 60)
  logic [63:0] lfsr;

  function automatic logic [63:0] step64 (input [63:0] x);
    logic nb;
    begin
      nb = ~(x[63] ^ x[62] ^ x[60] ^ x[59]);
      step64 = {x[62:0], nb};
    end
  endfunction

  always_ff @(posedge clk) begin
    if (rst) begin
      lfsr <= 64'hDEADBEEF_CAFEBABE;
    end else if (we && addr[3] == 1'b1) begin
      lfsr <= (wdata == 64'h0) ? 64'h1 : wdata;
    end else if (re && addr[3] == 1'b0) begin
      lfsr <= step64(lfsr);
    end
  end

  always_comb begin
    case (addr[3])
      1'b0: rdata = lfsr;
      default: rdata = 64'h0;
    endcase
  end

endmodule

`default_nettype wire
