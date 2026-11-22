// ============================================================================
// five_sipp_af_pmp.sv — Physical Memory Protection check unit (8 entries, RV64).
// pmpaddr[i] in RV64 encodes phys-addr[55:2] (low 54 bits).  We accept and
// pass through 64 bits but only check the low bits typical for our memory map.
// ============================================================================

`default_nettype none

module five_sipp_af_pmp
  import five_sipp_af_pkg::*;
(
  // PACKED config buses (entry i in bits [i*W +: W]).  See five_sipp_af_csr.sv for
  // why the port boundary is packed rather than an unpacked array.
  input  logic [PMP_N*8-1:0]  pmpcfg_flat,
  input  logic [PMP_N*64-1:0] pmpaddr_flat,
  input  logic [63:0] addr,
  input  logic [2:0]  size_log2,
  input  pmp_access_t acc,
  input  priv_t       priv,
  output logic        allow
);

  // Unpack the packed config buses into per-entry arrays for the checker logic.
  logic [7:0]  pmpcfg  [0:PMP_N-1];
  logic [63:0] pmpaddr [0:PMP_N-1];
  integer up;
  always_comb begin
    for (up = 0; up < PMP_N; up = up + 1) begin
      pmpcfg [up] = pmpcfg_flat [up*8  +: 8];
      pmpaddr[up] = pmpaddr_flat[up*64 +: 64];
    end
  end

  function automatic logic byte_match(input int unsigned i,
                                      input logic [63:0] a);
    logic [53:0] this_addr54, prev_addr54, addr54;
    logic [1:0]  mode;
    logic [53:0] trailing, mask;
    begin
      addr54      = a[55:2];
      this_addr54 = pmpaddr[i][53:0];
      prev_addr54 = (i == 0) ? 54'h0 : pmpaddr[i-1][53:0];
      mode        = pmpcfg[i][4:3];
      case (mode)
        PMP_OFF: byte_match = 1'b0;
        PMP_TOR: byte_match = (addr54 >= prev_addr54) && (addr54 < this_addr54);
        PMP_NA4: byte_match = (addr54 == this_addr54);
        PMP_NAPOT: begin
          trailing   = this_addr54 & (~(this_addr54 + 54'h1));
          mask       = ~trailing;
          byte_match = ((this_addr54 & mask) == (addr54 & mask));
        end
        default: byte_match = 1'b0;
      endcase
    end
  endfunction

  // size in bytes from log2
  logic [3:0] nbytes;
  always_comb begin
    case (size_log2)
      3'd0:    nbytes = 4'd1;
      3'd1:    nbytes = 4'd2;
      3'd2:    nbytes = 4'd4;
      3'd3:    nbytes = 4'd8;
      default: nbytes = 4'd8;
    endcase
  end

  // Check each of up to 8 access bytes.  In practice misaligned accesses are
  // caught earlier by the misalign trap, so within-aligned-natural-size is
  // the only path checked here.
  logic       byte_allow [0:7];
  integer     b, i;
  logic [7:0] cfg_b;
  logic       matched_b;
  logic       perm_b;

  always_comb begin
    for (b = 0; b < 8; b = b + 1) begin
      byte_allow[b] = 1'b1;
      matched_b     = 1'b0;
      cfg_b         = 8'h0;
      if (b < nbytes) begin
        for (i = 0; i < PMP_N; i = i + 1) begin
          if (!matched_b && pmpcfg[i][4:3] != PMP_OFF &&
              byte_match(i, addr + {56'h0, b[7:0]})) begin
            matched_b = 1'b1;
            cfg_b     = pmpcfg[i];
          end
        end
        if (!matched_b) begin
          byte_allow[b] = (priv == PRIV_M);
        end else if (priv == PRIV_M && !cfg_b[7]) begin
          byte_allow[b] = 1'b1;
        end else begin
          case (acc)
            PMP_ACC_R: perm_b = cfg_b[0];
            PMP_ACC_W: perm_b = cfg_b[1];
            PMP_ACC_X: perm_b = cfg_b[2];
            default:   perm_b = 1'b0;
          endcase
          byte_allow[b] = perm_b;
        end
      end
    end
  end

  assign allow = byte_allow[0] & byte_allow[1] & byte_allow[2] & byte_allow[3] &
                 byte_allow[4] & byte_allow[5] & byte_allow[6] & byte_allow[7];

endmodule

`default_nettype wire
