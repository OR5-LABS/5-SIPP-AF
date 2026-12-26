// af2_fpu_lzc.sv - leading-zero count of up to 256 bits (binary tree)
`default_nettype none
module af2_fpu_lzc #(parameter int W = 161) (
  input  wire logic [W-1:0] x,
  output logic [7:0]        n,      // leading zeros, 0 when x is zero
  output logic              zero
);
  // level k holds 256>>k nodes: v = some bit set, c = leading zeros inside the node (k bits)
  for (genvar k = 0; k <= 8; k++) begin : g
    logic [(256>>k)-1:0]      v;
    logic [(256>>k)-1:0][7:0] c;
    if (k == 0) begin : l0
      assign v = {x, {(256-W){1'b0}}};
      assign c = '0;
    end else begin : lk
      for (genvar i = 0; i < (256 >> k); i++) begin : nd
        assign v[i] = g[k-1].v[2*i+1] | g[k-1].v[2*i];
        assign c[i] = g[k-1].v[2*i+1] ? g[k-1].c[2*i+1] : (g[k-1].c[2*i] | (8'd1 << (k-1)));
      end
    end
  end
  assign zero = !g[8].v[0];
  assign n    = zero ? 8'd0 : g[8].c[0];
endmodule
`default_nettype wire
