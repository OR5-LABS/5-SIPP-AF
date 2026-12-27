// tb_soc <image.bin> [+max=<million cycles>] [+lat=<cycles>] [+uart] [+traps] [+utrace] [+type=<text>] [+at=<million cycles>]
// Runs a memory image (loaded at 0x8000_0000) on af2_linux_soc. Console output is what software writes to the UART.
// +uart: memory stays empty; the image goes through the boot ROM loader over the serial line, as on the board.
// +utrace: UART register accesses after cycle +at, on stderr.
// +type: text typed on the serial line at 115200 baud, one line ('|' ends it) at each prompt "# ". Every 50 M cycles a progress line on stderr.
#include "Vtb_soc.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <vector>
typedef uint64_t u64; typedef uint32_t u32; struct Rd{u64 a;int len,size,burst,id,beat;u64 at;};
// serial line, bit times in 1/1000 clocks
struct Line{ double bit=434.0; std::deque<int> q; int b=0; double t=0; int sh=1; bool lvl=true; void send(int c){q.push_back(c);} bool step(){ if(!b){if(q.empty())return lvl=true;sh=(q.front()<<1)|0x600;q.pop_front();b=11;t=bit;} lvl=sh&1; t-=1; if(t<=0){sh>>=1;b--;t+=bit;} return lvl; } };
struct Recv{ double bit=434.0; int b=0; double t=0; int sh=0; int step(bool l){ if(!b){if(!l){b=9;t=bit*1.5;sh=0;}return -1;} t-=1; if(t<=0){t+=bit; b--; if(b==0)return l?sh:-2; sh|=l<<(8-b);} return -1; } };
int main(int c,char**v){ setvbuf(stdout,0,_IONBF,0); u64 mx=400,lat=20,at=0; bool ser=false,tp=false,ut=false; const char*fn=0; std::string ty; for(int i=1;i<c;i++){std::string s=v[i];if(s.rfind("+max=",0)==0)mx=strtoull(v[i]+5,0,0);else if(s.rfind("+lat=",0)==0)lat=strtoull(v[i]+5,0,0);else if(s.rfind("+at=",0)==0)at=strtoull(v[i]+4,0,0);else if(s.rfind("+type=",0)==0)ty=v[i]+6;else if(s=="+uart")ser=true;else if(s=="+traps")tp=true;else if(s=="+utrace")ut=true;else fn=v[i];}
 mx*=1000000;at*=1000000;std::vector<uint8_t>ram(1u<<28);std::vector<uint8_t>im;FILE*f=fn?fopen(fn,"rb"):0;if(!f){fprintf(stderr,"no image\n");return 2;}{static uint8_t b[1<<16];size_t n;while((n=fread(b,1,sizeof b,f))>0)im.insert(im.end(),b,b+n);}fclose(f);
 if(!ser){memcpy(&ram[0],&im[0],im.size());u32 m=0x424F4F54;memcpy(&ram[0x0FFFFFF8],&m,4);}
 VerilatedContext x;Vtb_soc t{&x};std::deque<Rd>R;std::deque<u64>BQ;bool wo=false;u64 wa=0;int wsz=0;u64 ins=0,irq[16]={0},exc[16]={0},pc=0;Line L;Recv Q;std::string got;int phase=ser?0:9;size_t typed=0;bool go=false;u64 sum=0;
 t.rst=1;t.clk=0;t.uart_rx=1;t.eval();u64 k=0,quiet=0; bool off=false;
 for(;k<mx&&!off;k++){
  t.rv=0;if(!R.empty()&&k>=R.front().at){Rd&q=R.front();u64 d;memcpy(&d,&ram[q.a&~7ull],8);t.rv=1;t.rd=d;t.rid=q.id;t.rl=q.beat==q.len;}t.bv=!BQ.empty()&&k>=BQ.front();t.arr=R.size()<4;t.awr=!wo;t.wr=wo;
  // host side of the serial line
  if(phase<9||!ty.empty()||!L.q.empty()||L.b){ t.uart_rx=L.step(); }
  t.eval();
  if(phase<9){int ch=Q.step(t.uart_tx);if(ch>=0){got+=(char)ch;if(phase!=1)putchar(ch);}
   if(phase==0&&got.find("j = jump")!=std::string::npos&&got.back()=='\n'){L.send('l');phase=1;got.clear();Q.bit=L.bit; }
   else if(phase==1&&L.q.empty()&&!L.b){phase=2;Q.bit=50e6/1.5e6;got.clear();Q.b=0;}
   else if(phase==2&&!got.empty()&&got.back()=='R'){L.bit=50e6/1.5e6;u64 n=im.size();for(int i=0;i<8;i++)L.send(n>>(8*i)&255);for(auto b:im){L.send(b);sum+=b;}phase=3;got.clear();fprintf(stderr,"loader ready, sending %lu bytes\n",n);}
   else if(phase==3&&got.find('\n')!=std::string::npos){while(!got.empty()&&got[0]=='R')got.erase(0,1); // the ROM repeats 'R' until it hears the host
    char e[16];snprintf(e,16,"%08x\n",(u32)sum);printf("loader sum %s, expected %s",got.substr(0,8).c_str(),e);if(got!=e||memcmp(&ram[0],&im[0],0)){printf("LOAD FAILED\n");return 1;}phase=4;quiet=k;}
   else if(phase==4&&k-quiet>20000){L.bit=434.0;L.send('j');phase=9;} }
  else if(typed<ty.size()&&go&&L.q.empty()&&!L.b){if(ty[typed]=='|')go=false;L.send(ty[typed]=='|'?'\r':ty[typed]);typed++;}
  if(!t.rst&&t.tx_we&&phase==9){static int last=0;if(last=='#'&&t.tx_d==' ')go=true;last=t.tx_d;putchar(t.tx_d);if(t.tx_d=='\n')fflush(stdout);}
  if(t.t_v){ins++;pc=t.t_pc;}if(t.x_v){(t.x_irq?irq:exc)[t.x_ca]++;if(tp)fprintf(stderr,"%lu trap %s%d epc=%lx tval=%lx priv=%d\n",k,t.x_irq?"irq ":"",t.x_ca,(u64)t.x_epc,(u64)t.x_tval,t.priv);}
  if(ut&&k>at){static int prn=0,pi=0,lines=0;if(lines<4000&&(t.ua_we||t.ua_re||t.ua_rn!=prn||(t.ua_irq|t.pl_irq<<1)!=pi)){lines++;fprintf(stderr,"%lu %s%d %02x rx=%d ier=%x irq=%d plic=%d priv=%d\n",k,t.ua_we?"W":t.ua_re?"R":"-",t.ua_a,t.ua_we?t.ua_wd:t.ua_rd,t.ua_rn,t.ua_ier,t.ua_irq,t.pl_irq,t.priv);}prn=t.ua_rn;pi=t.ua_irq|t.pl_irq<<1;}
  if(t.off||t.reboot)off=true;
  if(t.arv&&t.arr){Rd q{t.ara,t.arlen,t.arsize,t.arburst,t.arid,0,k+lat};if(!R.empty()&&R.back().at>q.at)q.at=R.back().at;R.push_back(q);}
  if(t.rv&&t.rr){Rd&q=R.front();if(q.beat==q.len)R.pop_front();else{q.beat++;u64 s=1u<<q.size;if(q.burst==2){u64 w=s*(q.len+1);q.a=(q.a&~(w-1))|((q.a+s)&(w-1));}else q.a+=s;}}
  if(t.bv&&t.br)BQ.pop_front(); if(t.wv&&t.wr){for(int i=0;i<8;i++)if(t.ws>>i&1)ram[(wa&~7ull)+i]=t.wd>>(8*i);wa+=1u<<wsz;if(t.wl){wo=false;BQ.push_back(k+10);}} if(t.awv&&t.awr){wo=true;wa=t.awa;wsz=t.awsize;}
  t.clk=1;t.eval();t.clk=0;if(k==4)t.rst=0; if(k%50000000==49999999)fprintf(stderr,"[%lu M cycles, %lu M instructions, pc %lx priv %d]\n",(k+1)/1000000,ins/1000000,pc,t.priv); }
 printf("\nTB %s after %lu cycles, %lu instructions, last pc %lx\nTB exceptions",off?"power off":"END OF TIME",k,ins,pc);for(int i=0;i<16;i++)if(exc[i])printf(" %d:%lu",i,exc[i]);printf("; interrupts");for(int i=0;i<16;i++)if(irq[i])printf(" %d:%lu",i,irq[i]);printf("\n");return off?0:3; }
