// ============================================================================
// five_sipp_af_axi4lite.sv — AXI4-Lite master wrapper around the core's flat dmem
// interface.
//
// Translates the core's (addr, wdata, be, we, re, rdata, valid) one-shot
// transactions into AXI4-Lite handshakes (AWVALID/AWREADY, WVALID/WREADY,
// BVALID/BREADY, ARVALID/ARREADY, RVALID/RREADY).
//
// This is a minimal blocking wrapper: each core transaction completes before
// the next is accepted.  For SoC integration with AXI-aware peripherals.
//
// In simulation our existing SoC uses the flat bus directly so this wrapper
// is not in the default datapath.  It's provided here as a synthesis path
// option, demonstrating that the core can drive AXI4-Lite.
// ============================================================================

`default_nettype none

module five_sipp_af_axi4lite (
  input  logic        clk, rst,

  // ---- Core-side flat dmem interface ----
  input  logic [63:0] dmem_addr,
  input  logic [63:0] dmem_wdata,
  input  logic [7:0]  dmem_be,
  input  logic        dmem_we,
  input  logic        dmem_re,
  output logic [63:0] dmem_rdata,
  output logic        dmem_valid,

  // ---- AXI4-Lite master interface ----
  output logic [63:0] axi_awaddr,
  output logic        axi_awvalid,
  input  logic        axi_awready,
  output logic [63:0] axi_wdata,
  output logic [7:0]  axi_wstrb,
  output logic        axi_wvalid,
  input  logic        axi_wready,
  input  logic [1:0]  axi_bresp,
  input  logic        axi_bvalid,
  output logic        axi_bready,
  output logic [63:0] axi_araddr,
  output logic        axi_arvalid,
  input  logic        axi_arready,
  input  logic [63:0] axi_rdata,
  input  logic [1:0]  axi_rresp,
  input  logic        axi_rvalid,
  output logic        axi_rready
);

  typedef enum logic [2:0] {
    S_IDLE, S_AW, S_W, S_B, S_AR, S_R
  } state_t;
  state_t state;

  logic [63:0] addr_r, wdata_r;
  logic [7:0]  be_r;

  always_ff @(posedge clk) begin
    if (rst) begin
      state <= S_IDLE;
      addr_r <= 64'h0; wdata_r <= 64'h0; be_r <= 8'h0;
      dmem_rdata <= 64'h0; dmem_valid <= 1'b0;
    end else begin
      dmem_valid <= 1'b0;
      case (state)
        S_IDLE: begin
          if (dmem_we) begin
            addr_r  <= dmem_addr;
            wdata_r <= dmem_wdata;
            be_r    <= dmem_be;
            state   <= S_AW;
          end else if (dmem_re) begin
            addr_r  <= dmem_addr;
            state   <= S_AR;
          end
        end
        S_AW: if (axi_awready) state <= S_W;
        S_W : if (axi_wready ) state <= S_B;
        S_B : if (axi_bvalid ) begin dmem_valid <= 1'b1; state <= S_IDLE; end
        S_AR: if (axi_arready) state <= S_R;
        S_R : if (axi_rvalid ) begin
          dmem_rdata <= axi_rdata;
          dmem_valid <= 1'b1;
          state      <= S_IDLE;
        end
        default: state <= S_IDLE;
      endcase
    end
  end

  assign axi_awaddr  = addr_r;
  assign axi_awvalid = (state == S_AW);
  assign axi_wdata   = wdata_r;
  assign axi_wstrb   = be_r;
  assign axi_wvalid  = (state == S_W);
  assign axi_bready  = (state == S_B);
  assign axi_araddr  = addr_r;
  assign axi_arvalid = (state == S_AR);
  assign axi_rready  = (state == S_R);

endmodule

`default_nettype wire
