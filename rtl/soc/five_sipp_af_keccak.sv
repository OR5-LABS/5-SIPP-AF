// ============================================================================
// five_sipp_af_keccak.sv — Keccak-f[1600] permutation accelerator (PQC).
// 64-bit MMIO: each lane is naturally one MMIO word.
//
// Memory map (offset within block base):
//   0x000 .. 0x0C7   state (25 × 64-bit lanes, lane[i] at i*8)
//   0x100  W         ctrl  — write 1 to start a permutation
//   0x108  R         status — bit0 = busy
// ============================================================================

`default_nettype none

module five_sipp_af_keccak (
  input  logic        clk, rst,
  input  logic [11:0] addr,
  input  logic [63:0] wdata,
  input  logic        we,
  output logic [63:0] rdata,
  output logic        busy
);

  logic [63:0] state [0:24];
  logic [4:0]  round_cnt;
  logic        running;
  assign busy = running;

  function automatic logic [63:0] rc (input [4:0] r);
    case (r)
      5'd0 : rc = 64'h0000000000000001; 5'd1 : rc = 64'h0000000000008082;
      5'd2 : rc = 64'h800000000000808A; 5'd3 : rc = 64'h8000000080008000;
      5'd4 : rc = 64'h000000000000808B; 5'd5 : rc = 64'h0000000080000001;
      5'd6 : rc = 64'h8000000080008081; 5'd7 : rc = 64'h8000000000008009;
      5'd8 : rc = 64'h000000000000008A; 5'd9 : rc = 64'h0000000000000088;
      5'd10: rc = 64'h0000000080008009; 5'd11: rc = 64'h000000008000000A;
      5'd12: rc = 64'h000000008000808B; 5'd13: rc = 64'h800000000000008B;
      5'd14: rc = 64'h8000000000008089; 5'd15: rc = 64'h8000000000008003;
      5'd16: rc = 64'h8000000000008002; 5'd17: rc = 64'h8000000000000080;
      5'd18: rc = 64'h000000000000800A; 5'd19: rc = 64'h800000008000000A;
      5'd20: rc = 64'h8000000080008081; 5'd21: rc = 64'h8000000000008080;
      5'd22: rc = 64'h0000000080000001; 5'd23: rc = 64'h8000000080008008;
      default: rc = 64'h0;
    endcase
  endfunction

  function automatic logic [63:0] rotl64 (input [63:0] x, input [5:0] n);
    rotl64 = (n == 6'd0) ? x : ((x << n) | (x >> (7'd64 - n)));
  endfunction

  logic [63:0] C  [0:4];
  logic [63:0] D  [0:4];
  logic [63:0] th [0:24];
  logic [63:0] B  [0:24];
  logic [63:0] next_state [0:24];

  integer x, y, i;
  always_comb begin
    for (x = 0; x < 5; x = x + 1) begin
      C[x] = state[x] ^ state[x+5] ^ state[x+10] ^ state[x+15] ^ state[x+20];
    end
    for (x = 0; x < 5; x = x + 1) begin
      D[x] = C[(x+4) % 5] ^ rotl64(C[(x+1) % 5], 6'd1);
    end
    for (i = 0; i < 25; i = i + 1) begin
      th[i] = state[i] ^ D[i % 5];
    end

    for (i = 0; i < 25; i = i + 1) B[i] = 64'h0;
    B[ 0] = rotl64(th[ 0], 6'd0);
    B[10] = rotl64(th[ 1], 6'd1);
    B[20] = rotl64(th[ 2], 6'd62);
    B[ 5] = rotl64(th[ 3], 6'd28);
    B[15] = rotl64(th[ 4], 6'd27);
    B[16] = rotl64(th[ 5], 6'd36);
    B[ 1] = rotl64(th[ 6], 6'd44);
    B[11] = rotl64(th[ 7], 6'd6);
    B[21] = rotl64(th[ 8], 6'd55);
    B[ 6] = rotl64(th[ 9], 6'd20);
    B[ 7] = rotl64(th[10], 6'd3);
    B[17] = rotl64(th[11], 6'd10);
    B[ 2] = rotl64(th[12], 6'd43);
    B[12] = rotl64(th[13], 6'd25);
    B[22] = rotl64(th[14], 6'd39);
    B[23] = rotl64(th[15], 6'd41);
    B[ 8] = rotl64(th[16], 6'd45);
    B[18] = rotl64(th[17], 6'd15);
    B[ 3] = rotl64(th[18], 6'd21);
    B[13] = rotl64(th[19], 6'd8);
    B[14] = rotl64(th[20], 6'd18);
    B[24] = rotl64(th[21], 6'd2);
    B[ 9] = rotl64(th[22], 6'd61);
    B[19] = rotl64(th[23], 6'd56);
    B[ 4] = rotl64(th[24], 6'd14);

    for (y = 0; y < 5; y = y + 1) begin
      for (x = 0; x < 5; x = x + 1) begin
        next_state[y*5 + x] = B[y*5 + x] ^
                              ((~B[y*5 + ((x+1)%5)]) & B[y*5 + ((x+2)%5)]);
      end
    end
    next_state[0] = next_state[0] ^ rc(round_cnt);
  end

  integer wi;
  always_ff @(posedge clk) begin
    if (rst) begin
      for (wi = 0; wi < 25; wi = wi + 1) state[wi] <= 64'h0;
      round_cnt <= 5'h0;
      running   <= 1'b0;
    end else if (running) begin
      for (wi = 0; wi < 25; wi = wi + 1) state[wi] <= next_state[wi];
      if (round_cnt == 5'd23) begin
        running   <= 1'b0;
        round_cnt <= 5'h0;
      end else begin
        round_cnt <= round_cnt + 5'd1;
      end
    end else if (we) begin
      casez (addr)
        12'h100: if (wdata[0]) running <= 1'b1;
        12'h0??: begin
          if (addr[7:3] < 5'd25) state[addr[7:3]] <= wdata;
        end
        default: ;
      endcase
    end
  end

  always_comb begin
    rdata = 64'h0;
    casez (addr)
      12'h108: rdata = {63'h0, running};
      12'h0??: begin
        if (addr[7:3] < 5'd25) rdata = state[addr[7:3]];
      end
      default: ;
    endcase
  end

endmodule

`default_nettype wire
