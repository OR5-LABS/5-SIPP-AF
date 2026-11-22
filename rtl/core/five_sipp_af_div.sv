// ============================================================================
// five_sipp_af_div.sv — Iterative 64-bit divider (non-restoring, 64 cycles).
//
// Interface
//   start  — pulse one cycle to begin
//   op     — selects signed/unsigned and W (32-bit) variant
//   a, b   — operands
//   busy   — high while computing
//   done   — single-cycle pulse when result is ready
//   result — quotient or remainder (depends on op)
//
// W-variants (DIVW/DIVUW/REMW/REMUW) operate on the lower 32 bits then
// sign-extend the result to 64 bits.
//
// Integration: five_sipp_af_core.sv instantiates this unit (u_div); the EX stage
// stalls (div_stall) until `done` and then takes `result` in place of the
// combinational ALU value.
// ============================================================================

`default_nettype none

module five_sipp_af_div
  import five_sipp_af_pkg::*;
(
  input  logic        clk, rst,
  input  logic        start,
  input  alu_op_t     op,
  input  logic [63:0] a,
  input  logic [63:0] b,
  output logic [63:0] result,
  output logic        busy,
  output logic        done
);

  typedef enum logic [1:0] {S_IDLE, S_BUSY, S_DONE} state_t;
  state_t state;
  logic [6:0] cnt;                // 0..64

  // Internal accumulator (Q, R) and divisor.  We do unsigned divison after
  // recording the signs and operand widths.
  logic [63:0] dividend, divisor, quotient;
  logic [127:0] remainder_w;       // wide accumulator
  logic        sign_q, sign_r;     // expected signs of quotient/remainder
  logic        is_w;               // W-variant
  logic        want_rem;           // op is REM/REMU/REMW/REMUW
  logic        is_signed;

  function automatic logic op_is_w (input alu_op_t o);
    case (o)
      ALU_DIVW, ALU_DIVUW, ALU_REMW, ALU_REMUW: op_is_w = 1'b1;
      default: op_is_w = 1'b0;
    endcase
  endfunction

  function automatic logic op_is_signed (input alu_op_t o);
    case (o)
      ALU_DIV, ALU_REM, ALU_DIVW, ALU_REMW: op_is_signed = 1'b1;
      default: op_is_signed = 1'b0;
    endcase
  endfunction

  function automatic logic op_is_rem (input alu_op_t o);
    case (o)
      ALU_REM, ALU_REMU, ALU_REMW, ALU_REMUW: op_is_rem = 1'b1;
      default: op_is_rem = 1'b0;
    endcase
  endfunction

  logic [63:0] a_abs, b_abs;
  always_comb begin
    if (op_is_signed(op)) begin
      if (op_is_w(op)) begin
        a_abs = a[31] ? {32'h0, ~a[31:0] + 32'd1} : {32'h0, a[31:0]};
        b_abs = b[31] ? {32'h0, ~b[31:0] + 32'd1} : {32'h0, b[31:0]};
      end else begin
        a_abs = a[63] ? (~a + 64'd1) : a;
        b_abs = b[63] ? (~b + 64'd1) : b;
      end
    end else begin
      if (op_is_w(op)) begin
        a_abs = {32'h0, a[31:0]};
        b_abs = {32'h0, b[31:0]};
      end else begin
        a_abs = a;
        b_abs = b;
      end
    end
  end

  // Special cases (b==0 or signed overflow): produce result combinationally
  // and skip the iteration.
  logic        b_zero, overflow;
  logic [63:0] special_q, special_r;
  always_comb begin
    b_zero   = op_is_w(op) ? (b[31:0] == 32'h0) : (b == 64'h0);
    overflow = 1'b0;
    if (op_is_signed(op)) begin
      if (op_is_w(op))
        overflow = (a[31:0] == 32'h8000_0000) && (b[31:0] == 32'hFFFF_FFFF);
      else
        overflow = (a == 64'h8000_0000_0000_0000) && (b == 64'hFFFF_FFFF_FFFF_FFFF);
    end
    // RISC-V spec: div-by-zero quotient = all-ones, remainder = dividend.
    // Overflow: quotient = INT_MIN, remainder = 0.
    if (b_zero) begin
      special_q = 64'hFFFF_FFFF_FFFF_FFFF;
      // W-variants return the sign-extended 32-bit dividend.
      special_r = op_is_w(op) ? {{32{a[31]}}, a[31:0]} : a;
    end else if (overflow) begin
      special_q = op_is_w(op) ? {32'hFFFF_FFFF, 32'h8000_0000} : 64'h8000_0000_0000_0000;
      special_r = 64'h0;
    end else begin
      special_q = 64'h0;
      special_r = 64'h0;
    end
  end

  // Locals hoisted to module scope (iverilog 12 prefers this).
  logic [127:0] shifted;
  logic [63:0]  q_final, r_final;

  // Main FSM
  always_ff @(posedge clk) begin
    if (rst) begin
      state <= S_IDLE; cnt <= 7'h0;
      dividend <= 64'h0; divisor <= 64'h0; quotient <= 64'h0;
      remainder_w <= 128'h0;
      sign_q <= 1'b0; sign_r <= 1'b0;
      is_w <= 1'b0; want_rem <= 1'b0; is_signed <= 1'b0;
      done <= 1'b0; result <= 64'h0;
    end else begin
      done <= 1'b0;
      case (state)
        S_IDLE: if (start) begin
          is_w      <= op_is_w(op);
          want_rem  <= op_is_rem(op);
          is_signed <= op_is_signed(op);
          dividend  <= a_abs;
          divisor   <= b_abs;
          // W-variants iterate only 32 times, so the 32-bit dividend must sit
          // in the TOP half of the low word to be shifted out MSB-first.
          remainder_w <= op_is_w(op) ? {64'h0, a_abs[31:0], 32'h0} : {64'h0, a_abs};
          quotient  <= 64'h0;
          cnt       <= 7'h0;
          if (op_is_signed(op)) begin
            sign_q <= (op_is_w(op) ? (a[31] ^ b[31]) : (a[63] ^ b[63]));
            sign_r <= (op_is_w(op) ? a[31]           : a[63]);
          end else begin
            sign_q <= 1'b0; sign_r <= 1'b0;
          end
          if (b_zero || overflow) begin
            // shortcut -- use combinational op_is_rem(op) here, NOT the
            // registered `want_rem` (which still holds the previous op's value
            // because the assignment above is non-blocking).
            result <= op_is_rem(op) ? special_r : special_q;
            done   <= 1'b1;
            // Result is final: return to IDLE directly.  Going through S_DONE
            // would emit a second `done` pulse with a stale quotient, which
            // a back-to-back divide in EX would consume as its own result.
            state  <= S_IDLE;
          end else begin
            state <= S_BUSY;
          end
        end

        S_BUSY: begin
          // Restoring division step
          shifted = remainder_w << 1;
          if (shifted[127:64] >= {64'h0, divisor}) begin
            remainder_w[127:64] <= shifted[127:64] - divisor;
            quotient            <= {quotient[62:0], 1'b1};
            remainder_w[63:0]   <= shifted[63:0];
          end else begin
            remainder_w <= shifted;
            quotient    <= {quotient[62:0], 1'b0};
          end
          cnt <= cnt + 7'd1;
          if (cnt == (is_w ? 7'd31 : 7'd63)) begin
            state <= S_DONE;
          end
        end

        S_DONE: begin
          q_final = sign_q ? (~quotient            + 64'd1) : quotient;
          r_final = sign_r ? (~remainder_w[127:64] + 64'd1) : remainder_w[127:64];
          if (want_rem) result <= is_w ? {{32{r_final[31]}}, r_final[31:0]} : r_final;
          else          result <= is_w ? {{32{q_final[31]}}, q_final[31:0]} : q_final;
          done  <= 1'b1;
          state <= S_IDLE;
        end

        default: state <= S_IDLE;
      endcase
    end
  end

  assign busy = (state != S_IDLE);

endmodule

`default_nettype wire
