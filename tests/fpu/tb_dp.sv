// Checks five_sipp_af_fpu_dp (add/sub/mul), five_sipp_af_fpu_fma and the
// narrowing path of five_sipp_af_fpu_f2f against build/fpu/dp_vec.txt.
module tb_dp;
  import five_sipp_af_fpu_dp_pkg::*;
  logic [2:0] rm; logic [63:0] a, b, c, ydp, yfma, yf2f; logic [4:0] fdp, ffma, ff2f; dp_op_e dop; logic [1:0] fop;
  five_sipp_af_fpu_dp  u_d (.op(dop), .rm(rm), .a(a), .b(b), .y(ydp), .flags(fdp));
  five_sipp_af_fpu_fma u_f (.op(fop), .rm(rm), .a(a), .b(b), .c(c), .y(yfma), .flags(ffma));
  five_sipp_af_fpu_f2f u_n (.op(1'b0), .rm(rm), .a(a), .y(yf2f), .flags(ff2f));
  integer fd, n, cnt = 0, err = 0, r; reg [7:0] k; reg [63:0] ea, eb, ec, ey; integer ef;
  logic [63:0] gy; logic [4:0] gf;
  initial begin
    fd = $fopen("build/fpu/dp_vec.txt", "r");
    while (!$feof(fd)) begin
      n = $fscanf(fd, "%c %d %h %h %h %h %d\n", k, r, ea, eb, ec, ey, ef);
      if (n == 7) begin
        rm = r[2:0]; a = ea; b = eb; c = ec; fop = 2'd0; dop = DP_ADD;
        case (k)
          "A": begin dop = DP_ADD; #1; gy = ydp; gf = fdp; end
          "S": begin dop = DP_SUB; #1; gy = ydp; gf = fdp; end
          "M": begin dop = DP_MUL; #1; gy = ydp; gf = fdp; end
          "F": begin fop = 2'd0; #1; gy = yfma; gf = ffma; end
          "G": begin fop = 2'd1; #1; gy = yfma; gf = ffma; end
          "H": begin fop = 2'd2; #1; gy = yfma; gf = ffma; end
          "I": begin fop = 2'd3; #1; gy = yfma; gf = ffma; end
          default: begin #1; gy = {32'd0, yf2f[31:0]}; gf = ff2f; end
        endcase
        cnt = cnt + 1;
        if (gy !== ey || gf !== ef[4:0]) begin
          err = err + 1;
          if (err <= 8) $display("%c rm=%0d a=%h b=%h c=%h got %h/%h exp %h/%h", k, r, ea, eb, ec, gy, gf, ey, ef[4:0]);
        end
      end
    end
    $display("dp vectors: checked=%0d errors=%0d", cnt, err); $finish;
  end
endmodule
