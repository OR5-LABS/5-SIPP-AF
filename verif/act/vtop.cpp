// vtop <file.elf> [+max=<cycles>] [+wait]: runs a program until it writes 1 (pass) or 3 (fail) to tohost.
// Exit status 0 pass, 1 fail, 3 timeout, 2 cannot run.
#include "Vvtop.h"
#include "Vvtop___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <string>
#include <vector>
int main(int c,char**v){ const char*fn=0; uint64_t mx=20000000; bool wt=false; for(int i=1;i<c;i++){std::string s=v[i];if(s.rfind("+max=",0)==0)mx=strtoull(v[i]+5,0,0);else if(s=="+wait")wt=true;else if(v[i][0]!='+')fn=v[i];}
 FILE*f=fn?fopen(fn,"rb"):0; if(!f){fprintf(stderr,"VTOP cannot open the program\n");return 2;} std::vector<uint8_t>b;uint8_t t0[65536];size_t n;while((n=fread(t0,1,sizeof t0,f))>0)b.insert(b.end(),t0,t0+n);fclose(f);
 auto q=[&](size_t o){uint64_t x;memcpy(&x,&b[o],8);return x;};auto w=[&](size_t o){uint32_t x;memcpy(&x,&b[o],4);return x;};auto h=[&](size_t o){uint16_t x;memcpy(&x,&b[o],2);return x;};
 if(b.size()<64||memcmp(&b[0],"\177ELF\2",5)){fprintf(stderr,"VTOP not a 64-bit ELF\n");return 2;}
 VerilatedContext x;Vvtop t{&x};uint8_t*ram=(uint8_t*)&t.rootp->vtop__DOT__u_ram__DOT__mem[0];
 for(int i=0;i<h(56);i++){size_t p=q(32)+i*h(54);if(w(p)!=1)continue;uint64_t off=q(p+8),pa=q(p+24),fs=q(p+32);if(fs){if(pa-0x80000000u+fs>(1u<<24)){fprintf(stderr,"VTOP segment outside RAM\n");return 2;}memcpy(ram+pa-0x80000000u,&b[off],fs);}}
 uint32_t th=0;uint64_t so=q(40);for(int i=0;i<h(60);i++){size_t s=so+i*h(58);if(w(s+4)!=2)continue;uint64_t o=q(s+24),z=q(s+32),st=q(so+w(s+40)*h(58)+24);for(uint64_t k=0;k<z;k+=24)if(!strcmp((char*)&b[st+w(o+k)],"tohost"))th=q(o+k+8);}
 if(!th){fprintf(stderr,"VTOP no tohost symbol\n");return 2;} srand(1);t.rst=1;t.wait_i=t.wait_d=0;
 for(uint64_t k=0;k<mx;k++){t.clk=1;t.eval();t.clk=0;if(k==4)t.rst=0;if(wt){t.wait_i=rand()%4==0;t.wait_d=rand()%4==0;}t.eval();if(k<6)continue;if(t.ch_v)putchar(t.ch);
  if(t.st&&t.st_a==th&&(uint32_t)t.st_d){int r=(uint32_t)t.st_d==1?0:1;printf("\nVTOP %s after %lu cycles\n",r?"FAIL":"pass",k);return r;}}
 printf("\nVTOP TIMEOUT pc=%lx\n",(unsigned long)t.rpc);return 3; }
