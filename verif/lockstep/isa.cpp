// isa <image.bin> [max cycles]: runs one riscv-tests image (base 0x8000_0000) on af2_core + af2_tcm.
// The result is the value written to the tohost symbol, given as argument 3 (hex address).
#include "Vdut.h"
#include "Vdut___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
int main(int c,char**v){ VerilatedContext x; Vdut t{&x}; auto*r=t.rootp; FILE*f=fopen(v[1],"rb"); if(!f)return 2; long n=fread(&r->dut__DOT__m__DOT__mem[0],1,0x20000,f); fclose(f); if(n<=0)return 2;
 long mx=c>2?atol(v[2]):200000; unsigned long th=strtoul(v[3],0,16)&~7ul; int w=c>4?atoi(v[4]):0; srand(1); t.rst=1;t.mtip=t.msip=t.meip=t.seip=t.wait_i=t.wait_d=0;
 for(long k=0;k<mx;k++){ t.clk=1;t.eval();t.clk=0;if(k==4)t.rst=0;t.time_i=k; if(w){t.wait_i=rand()%3==0;t.wait_d=rand()%3==0;} t.eval();
  if(t.sv&&(0x80000000ul|(t.sa&0x7fffffff))==th){ unsigned long d=t.sd; if(d==1){printf("PASS %ld\n",k);return 0;} printf("FAIL test %lu\n",d>>1);return 1;} }
 printf("TIMEOUT pc=%lx\n",(unsigned long)t.rpc); return 3; }
