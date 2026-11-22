// ============================================================================
// five_sipp_af_clint.sv — Core-Local Interruptor for RV64 (64-bit MMIO).
//   0x0000 MSIP (32-bit field in 64-bit lane)
//   0x4000 MTIMECMP (64-bit)
//   0xBFF8 MTIME    (64-bit)
// ============================================================================

`default_nettype none

module five_sipp_af_clint (
  input  logic        clk, rst,
  input  logic [15:0] addr,
  input  logic [63:0] wdata,
  input  logic        we,
  output logic [63:0] rdata,
  output logic        mtip, msip,
  output logic [63:0] mtime_o          // Sstc: exposed to core for stimecmp compare
);

  logic [63:0] mtime, mtimecmp;
  assign mtime_o = mtime;
  logic [3:0]  msip_reg;

  always_ff @(posedge clk) begin
    if (rst) mtime <= 64'h0;
    else     mtime <= mtime + 64'd1;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      mtimecmp <= 64'hFFFF_FFFF_FFFF_FFFF;
      msip_reg <= 4'h0;
    end else if (we) begin
      case (addr)
        16'h0000: msip_reg <= wdata[3:0];
        16'h4000: mtimecmp <= wdata;
        16'hBFF8: mtime    <= wdata;
        default: ;
      endcase
    end
  end

  always_comb begin
    case (addr)
      16'h0000: rdata = {60'h0, msip_reg};
      16'h4000: rdata = mtimecmp;
      16'hBFF8: rdata = mtime;
      default:  rdata = 64'h0;
    endcase
  end

  assign mtip = (mtime >= mtimecmp);
  assign msip = msip_reg[0];

endmodule

`default_nettype wire
