module tb_mul;
  import five_sipp_af_sp_fpu_pkg::*; import five_sipp_af_fpu_dp_pkg::*;
  logic [31:0] sa, sb, sy; logic [4:0] sf; logic [63:0] da, db, dy; logic [4:0] df;
  five_sipp_af_sp_fpu #(.DIVSQRT(0)) u_s(.op(fpu_op_e'(5'd2)), .rm(3'd0), .a(sa), .b(sb), .c(32'h0), .y(sy), .flags(sf));
  five_sipp_af_fpu_dp u_d(.op(dp_op_e'(2'd2)), .rm(3'd0), .a(da), .b(db), .y(dy), .flags(df));
  integer fd, n, es=0, ed=0, cs=0, cd=0, nx; reg [7:0] t; reg [63:0] x, y2, ey;
  initial begin
    fd = $fopen("build/fpu/mul_vec.txt", "r");
    while (!$feof(fd)) begin
      n = $fscanf(fd, "%c %h %h %h %d\n", t, x, y2, ey, nx);
      if (n == 5) begin
        if (t == "S") begin sa = x[31:0]; sb = y2[31:0]; #1; cs = cs + 1;
          if (sy !== ey[31:0] || sf[0] !== nx[0]) begin es = es + 1; if (es <= 3) $display("S %h*%h got %h/%b exp %h nx=%0d", sa, sb, sy, sf, ey[31:0], nx); end
        end else begin da = x; db = y2; #1; cd = cd + 1;
          if (dy !== ey || df[0] !== nx[0]) begin ed = ed + 1; if (ed <= 3) $display("D %h*%h got %h/%b exp %h nx=%0d", da, db, dy, df, ey, nx); end
        end
      end
    end
    $display("single: checked=%0d errors=%0d | double: checked=%0d errors=%0d", cs, es, cd, ed); $finish;
  end
endmodule
