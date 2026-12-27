// vtop <program> [+max=<cycles>] [+lat=<cycles>] [+jit=<n>] [+spike=<log>] [+n=<instructions>] [+irq=<cycles>] [+quiet]
// Runs an ELF file or a .mem image (64-bit hex words) on af2_top. Memory: 128 MB at 0x8000_0000 behind AXI; a read
// burst starts <lat> cycles after its address (plus up to <n>-1 random cycles) and then delivers one beat per cycle.
// Devices: 0x0200_0000 msip, 0x0200_4000 mtimecmp, 0x0200_BFF8 mtime; 0x1000_0000 W character, 0x1000_0010 / 18 W
// external interrupt M / S; 0x2000_0000 W end of run, 0x2000_0008 R cycle counter. Anything else: bus error.
// Ends at a store to `tohost` (1 = pass) or to 0x2000_0000. Exit: 0 pass, 1 fail, 2 cannot run, 3 timeout.
// +irq: raises msip, meip and seip at random, on average one per <cycles>, each until it is taken,
// one at a time (the handlers of gen.cpp are not reentrant). seip is dropped after 2000 cycles: M-mode never takes it. With +spike the handler
// (from the trap to its MRET or SRET) is left out of the comparison.
// +spike: every completed instruction is compared with a Spike commit log (pc, encoding, integer or FP result).
#include "Vvtop.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <vector>
typedef uint64_t u64; typedef uint32_t u32;
static const u64 B=0x80000000ull,SZ=1ull<<27; static std::vector<uint8_t> ram; static u64 cyc=0,mtime_=0,mtimecmp=~0ull; static bool msip,meip,seip,done; static int code;
static bool rd8(u64 a,u64&v){ if(a-B<SZ){memcpy(&v,&ram[(a&~7ull)-B],8);return true;} v=0; switch(a&~7ull){case 0x02000000:v=msip;return true;case 0x02004000:v=mtimecmp;return true;case 0x0200BFF8:v=mtime_;return true;case 0x10000000:case 0x10000010:case 0x10000018:return true;case 0x20000008:v=(u32)cyc|cyc<<32;return true;} return false; }
static bool wr8(u64 a,u64 d,u32 s){ auto mg=[&](u64 o){for(int i=0;i<8;i++)if(s>>i&1)o=(o&~(255ull<<(8*i)))|(d&(255ull<<(8*i)));return o;}; if(a-B<SZ){for(int i=0;i<8;i++)if(s>>i&1)ram[(a&~7ull)-B+i]=d>>(8*i);return true;}
 switch(a&~7ull){case 0x02000000:if(s&1)msip=d&1;return true;case 0x02004000:mtimecmp=mg(mtimecmp);return true;case 0x0200BFF8:mtime_=mg(mtime_);return true;case 0x10000000:if(s&1)putchar(d&255);return true;case 0x10000010:meip=d&1;return true;case 0x10000018:seip=d&1;return true;case 0x20000000:done=true;code=0;return true;} return false; }
struct Rd{u64 a;int len,size,burst,id;u64 at;int beat;}; struct Ev{int pr;u64 pc;u32 in;int rd;u64 v;};
static char ln[1024]; static bool next(FILE*L,Ev&e){while(fgets(ln,sizeof ln,L)){int n;if(sscanf(ln,"core %*d: %d 0x%lx (0x%x)%n",&e.pr,&e.pc,&e.in,&n)!=3)continue;if(e.pc>=0x1000&&e.pc<0x1100)continue;e.rd=-1;for(char*t=ln+n;(t=strchr(t,' '));t++){int r;if(sscanf(t," x%d 0x%lx",&r,&e.v)==2){e.rd=r;break;}if(sscanf(t," f%d 0x%lx",&r,&e.v)==2){e.rd=32+r;break;}}return true;}return false;}
int main(int c,char**v){ const char*fn=0,*sp=0; u64 mx=50000000,lat=20,jit=1,N=~0ull,irq=0;bool quiet=false; for(int i=1;i<c;i++){std::string s=v[i];auto g=[&](const char*k,u64&x){size_t n=strlen(k);if(s.compare(0,n,k)==0){x=strtoull(v[i]+n,0,0);return true;}return false;};if(g("+max=",mx)||g("+lat=",lat)||g("+jit=",jit)||g("+n=",N)||g("+irq=",irq))continue;if(s.rfind("+spike=",0)==0)sp=v[i]+7;else if(s=="+quiet")quiet=true;else fn=v[i];}
 ram.assign(SZ+8,0); FILE*f=fn?fopen(fn,"rb"):0; if(!f){fprintf(stderr,"VTOP cannot open the program\n");return 2;} std::vector<uint8_t>b;static uint8_t t0[1<<16];size_t n;while((n=fread(t0,1,sizeof t0,f))>0)b.insert(b.end(),t0,t0+n);fclose(f);u64 th=0;
 if(b.size()>64&&!memcmp(&b[0],"\177ELF\2",5)){auto q=[&](size_t o){u64 x;memcpy(&x,&b[o],8);return x;};auto w=[&](size_t o){u32 x;memcpy(&x,&b[o],4);return x;};auto h=[&](size_t o){uint16_t x;memcpy(&x,&b[o],2);return x;};
  for(int i=0;i<h(56);i++){size_t p=q(32)+i*h(54);if(w(p)!=1)continue;u64 off=q(p+8),pa=q(p+24),fs=q(p+32);if(fs){if(pa-B>=SZ||pa-B+fs>SZ){fprintf(stderr,"VTOP segment outside RAM\n");return 2;}memcpy(&ram[pa-B],&b[off],fs);}}
  u64 so=q(40);for(int i=0;i<h(60);i++){size_t s=so+i*h(58);if(w(s+4)!=2)continue;u64 o=q(s+24),z=q(s+32),st=q(so+w(s+40)*h(58)+24);for(u64 k=0;k<z;k+=24)if(!strcmp((char*)&b[st+w(o+k)],"tohost"))th=q(o+k+8);}
 } else {b.push_back(0);u64 a=0;for(char*p=strtok((char*)&b[0],"\n");p;p=strtok(0,"\n"),a+=8){u64 x=strtoull(p,0,16);memcpy(&ram[a],&x,8);}}
 FILE*L=0;Ev e;bool have=false;if(sp){L=!strcmp(sp,"-")?stdin:fopen(sp,"r");if(!L)return 2;have=next(L,e);}
 VerilatedContext x;Vvtop t{&x};srand(1);std::deque<Rd>R;std::deque<std::pair<u64,int>>BQ;bool awh=false;u64 awa=0;int awl=0,awsz=0;bool werr=false;u64 ret=0,cif=0,cdm=0,cm=0,rl=0,ru=0,wl=0,idle=0;std::string hist[16];u64 hn=0,nirq[16]={0},nexc[16]={0};bool inh=false,arm=false;int ln3=0;u64 since=0;
 t.rst=1;t.clk=0;t.mtip=t.msip=t.meip=t.seip=0;t.arr=t.awr=t.wr=1;t.rv=t.bv=0;t.time_i=0;t.eval();int rc=3;
 for(;cyc<mx&&!done;cyc++){ // inputs for this cycle
  t.rv=0;if(!R.empty()&&cyc>=R.front().at){Rd&q=R.front();u64 d;bool ok=rd8(q.a,d);t.rv=1;t.rd=d;t.rid=q.id;t.rresp=ok?0:2;t.rlast=q.beat==q.len;} t.bv=!BQ.empty()&&cyc>=BQ.front().first;t.bresp=t.bv?BQ.front().second:0; t.arr=R.size()<4;t.awr=!awh;t.wr=awh;
  t.mtip=mtime_>=mtimecmp;if(irq&&cyc>1500){static const int bit[]={3,11,9};int k=rand()%3;if(rand()%irq==0&&!ln3&&!inh&&!arm){ln3|=1<<bit[k];since=cyc;}if((ln3>>9&1)&&cyc-since>2000&&!inh&&!arm)ln3=0;} t.msip=msip||(ln3>>3&1);t.meip=meip||(ln3>>11&1);t.seip=seip||(ln3>>9&1);t.time_i=mtime_; t.eval();
  if(!t.rst){ if(t.t_v&&inh){idle=0;if(t.t_in==0x30200073||t.t_in==0x10200073)inh=false;} else if(t.t_v){ret++;idle=0;if(L){char z[200];snprintf(z,200,"pc=%lx in=%08x %s%d=%lx",(u64)t.t_pc,t.t_in,t.t_we?(t.t_rd>31?"f":"x"):"-",t.t_rd&31,t.t_we?(u64)t.t_val:0);hist[hn++&15]=z;if(!have){printf("VTOP log ended after %lu\n",ret);rc=0;break;}
      int rd=t.t_we?(int)t.t_rd:-1; bool sc=(e.in&0xf800007f)==0x1800002f; if(e.pc!=t.t_pc||e.rd!=rd||(rd>=0&&e.v!=t.t_val)){ if(sc&&e.pc==t.t_pc&&e.v==1&&t.t_val==0){printf("VTOP Spike dropped a reservation, stopped after %lu\n",ret);rc=0;break;} printf("MISMATCH after %lu\n  spike %s",ret,ln);for(int k=10;k>0;k--)if(hn>=(u64)k)printf("  dut %s\n",hist[(hn-k)&15].c_str());rc=1;break;} have=next(L,e);} if(ret>=N){rc=0;break;} }
   if(arm){arm=false;inh=true;} if(t.x_v){idle=0;(t.x_irq?nirq:nexc)[t.x_ca]++;if(t.x_irq){ln3&=~(1<<t.x_ca);if(irq&&L)arm=true;}if(L){char z[200];snprintf(z,200,"trap cause %d%s epc=%lx tval=%lx",t.x_ca,t.x_irq?" (interrupt)":"",(u64)t.x_epc,(u64)t.x_tval);hist[hn++&15]=z;}} if(++idle>200000){printf("VTOP HANG, last pc=%lx\n",(u64)t.t_pc);break;}
   if(t.s_v&&th&&t.s_a==(th&~7ull&0x7fffffffffull)&&(u32)(t.s_d)){done=true;code=(u32)t.s_d==1?0:1;if(code&&!quiet)printf("VTOP tohost=%lu\n",(u64)t.s_d);}
   cif+=t.c_if;cdm+=t.c_dm;cm+=t.c_mis; }
  // handshakes
  if(t.arv&&t.arr){Rd q{t.ara,t.arlen,t.arsize,t.arburst,t.arid,cyc+lat+(jit>1?rand()%jit:0),0};if(!R.empty()&&R.back().at>q.at)q.at=R.back().at;R.push_back(q);(q.len?rl:ru)++;}
  if(t.rv&&t.rr){Rd&q=R.front();if(q.beat==q.len)R.pop_front();else{q.beat++;u64 s=1u<<q.size;if(q.burst==2){u64 w=s*(q.len+1);q.a=(q.a&~(w-1))|((q.a+s)&(w-1));}else q.a+=s;}}
  if(t.bv&&t.br)BQ.pop_front(); bool w=t.wv&&t.wr; if(w){if(!wr8(awa,t.wd,t.ws))werr=true;awa+=1u<<awsz;if(t.wlast){awh=false;BQ.push_back({cyc+lat/2+1,werr?2:0});werr=false;}} if(t.awv&&t.awr){awh=true;awa=t.awa;awsz=t.awsize;wl++;}
  t.clk=1;t.eval();t.clk=0;if(cyc==4)t.rst=0;mtime_++; }
 if(done)rc=code; if(!quiet)printf("\nVTOP %s cycles=%lu instructions=%lu IPC=%.3f; cycles waiting: fetch %lu, data %lu; redirects %lu; AXI line reads %lu, single reads %lu, writes %lu\n",rc==0?"pass":rc==1?"FAIL":"TIMEOUT",cyc,ret,(double)ret/cyc,cif,cdm,cm,rl,ru,wl); if(!quiet){printf("VTOP exceptions");for(int i=0;i<16;i++)if(nexc[i])printf(" %d:%lu",i,nexc[i]);printf("; interrupts");for(int i=0;i<16;i++)if(nirq[i])printf(" %d:%lu",i,nirq[i]);printf("\n");}
 if(rc==3)printf("VTOP TIMEOUT last pc=%lx\n",(u64)t.t_pc); return rc; }
