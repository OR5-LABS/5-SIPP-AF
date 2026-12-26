// single-precision results that are subnormal: expected values are exact IEEE-754 results
module tb_sp_subnormal; import five_sipp_af_sp_fpu_pkg::*;
 fpu_op_e op; logic [2:0] rm=0; logic [31:0] a,b,c,y; logic [4:0] fl; int bad=0;
 five_sipp_af_sp_fpu #(.DIVSQRT(0)) u(.op,.rm,.a,.b,.c,.y,.flags(fl));
 task t(string n, fpu_op_e o, logic [31:0] x,z,w,e, logic [4:0] ef); op=o;a=x;b=z;c=w; #1; $display("%s %h %h %h -> %h flags %b, IEEE %h flags %b %s",n,x,z,w,y,fl,e,ef,(y===e&&fl===ef)?"ok":"WRONG"); if(y!==e||fl!==ef)bad++; endtask
 initial begin
  t("fmul.s 2^-126 * 0.5",FMUL,32'h00800000,32'h3f000000,0,32'h00400000,0);
  t("fmul.s 2^-100 * 2^-40",FMUL,32'h0d800000,32'h2b800000,0,32'h00000200,0);
  t("fsub.s 1.5*2^-126 - 2^-126",FSUB,32'h00c00000,32'h00800000,0,32'h00400000,0);
  t("fadd.s 2^-149 + 2^-149",FADD,32'h00000001,32'h00000001,0,32'h00000002,0);
  t("fmadd.s 2^-126 * 0.5 + 0",FMADD,32'h00800000,32'h3f000000,0,32'h00400000,0);
  $display("wrong: %0d of 5",bad); $finish; end
endmodule
