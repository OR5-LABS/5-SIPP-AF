`timescale 1ns/1ps
module tb_ds;
  reg clk=0, rst=1, start=0, is_sqrt=0; reg [2:0] rm=0; reg [63:0] a=0, b=0;
  wire busy, done; wire [63:0] y; wire [4:0] flags;
  five_sipp_af_fdivsqrt_dp dut(.clk(clk),.rst(rst),.start(start),.is_sqrt(is_sqrt),.rm(rm),.a(a),.b(b),.busy(busy),.done(done),.y(y),.flags(flags));
  always #5 clk=~clk;
  reg [1023:0] vecf; integer fd, n, sq, r; reg [63:0] ia, ib, ey; reg [4:0] ef; integer errs=0, cnt=0;
  initial begin
    if (!$value$plusargs("vec=%s", vecf)) vecf = "build/fpu/divsqrt_vec.txt";
    fd=$fopen(vecf,"r");
    #20 rst=0;
    while (!$feof(fd)) begin
      n=$fscanf(fd,"%d %d %h %h %h %h\n", sq, r, ia, ib, ey, ef);
      if (n==6) begin
        @(negedge clk); a=ia; b=ib; is_sqrt=sq; rm=r; start=1; @(negedge clk); start=0;
        wait(done); @(negedge clk); cnt=cnt+1;
        if (y!==ey || flags!==ef) begin errs=errs+1; if (errs<=12) $display("MISMATCH sqrt=%0d rm=%0d a=%h b=%h got y=%h f=%b exp y=%h f=%b",sq,r,ia,ib,y,flags,ey,ef); end
      end
    end
    $display("checked=%0d errors=%0d", cnt, errs); $finish;
  end
endmodule
