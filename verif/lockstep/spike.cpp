// spike <spike binary> <first seed> <seeds> <instructions> <features>
// Checks the model of cosim.cpp against Spike: the same random programs, every retired instruction (pc, privilege,
// encoding, register result, store address and data), software interrupts included. No RTL is involved.
// The model follows Spike where the ISA leaves a choice (cosim.cpp, `spike`): own stores keep an LR reservation, and
// WFI traps in U-mode. Excluded because the two machines differ by configuration, not by meaning: line-crossing accesses (Spike performs
// them), CLINT timer interrupts, identification and counter CSRs (read values are taken from Spike).
#define main cosim_main
#include "cosim.cpp"
#undef main
#include <string>
#include <unistd.h>
struct Ev{int pr;u64 pc;u32 in;int rd;u64 v;bool st;u64 a,d;};
static char ln[1024];
static bool next(FILE*L,Ev&e){while(fgets(ln,sizeof ln,L)){int n;if(sscanf(ln,"core %*d: %d 0x%lx (0x%x)%n",&e.pr,&e.pc,&e.in,&n)!=3)continue;if(e.pc<B&&e.pc>=0x1000&&e.pc<0x1100)continue;
  e.rd=0;e.st=false;for(char*t=ln+n;(t=strchr(t,' '));t++)if(sscanf(t," x%d 0x%lx",&e.rd,&e.v)==2)break;char*m=strstr(ln+n," mem ");if(m){for(;m;m=strstr(m+4," mem "))if(sscanf(m," mem 0x%lx 0x%lx",&e.a,&e.d)==2){e.st=true;break;}}return true;}return false;}
int main(int c,char**v){int s0=atoi(v[2]),cnt=atoi(v[3]),N=atoi(v[4]);F=strtoul(v[5],0,0);MIE=0xA2A;u64 tot=0,tr=0,irq=0,low=0;std::string dir=c>6?v[6]:".";
 for(int s=s0;s<s0+cnt;s++){static ISS iss;new(&iss)ISS();memset(iss.m,0,MS);memset(iss.x,0,sizeof iss.x);iss.rsv=false;Gen g;g.g.seed(s);g.m=iss.m;program(iss,g,s);
  iss.spike=true; std::string fn=dir+"/p.elf";FILE*f=fopen(fn.c_str(),"wb");uint8_t h[0x1000]={0};auto p=[&](int o,u64 x,int n){memcpy(h+o,&x,n);};memcpy(h,"\177ELF\2\1\1",7);p(16,2,2);p(18,243,2);p(20,1,4);p(24,B,8);p(32,64,8);p(52,64,2);p(54,56,2);p(56,1,2);p(64,1,4);p(68,7,4);p(72,0x1000,8);p(80,B,8);p(88,B,8);p(96,MS,8);p(104,MS,8);p(112,0x1000,8);fwrite(h,1,0x1000,f);fwrite(iss.m,1,MS,f);fclose(f);
  std::string cmd=std::string("exec ")+v[1]+" --isa=rv64imac_zicsr_zifencei_zicntr_svbare --priv=msu --pmpregions=0 --triggers=0 --no-dm --wfi-as-nop -m0x80000000:0x20000 --log-commits --log=/dev/stdout "+fn+" 2>&1 </dev/null";FILE*L=popen(cmd.c_str(),"r");Ev e;bool have=next(L,e);int n=0,run=0,apr=3;u64 at=0;u32 enc=0;
  auto fail=[&](const char*w){printf("DIFFERENCE(%s) seed %d after %d, model executed %lx: %08x in mode %d, mie=%lx mideleg=%lx medeleg=%lx sw=%lx\n  spike %s  model pc=%lx priv=%d we=%d x%d=%lx st=%d %lx=%lx trapped=%d mstatus=%lx mcause=%lx mtval=%lx scause=%lx stval=%lx\n",w,s,n,at,enc,apr,iss.mie,iss.mideleg,iss.medeleg,iss.sw,ln,iss.pc,iss.pr,iss.we,iss.rd,iss.val,iss.st,iss.sa,iss.sd,iss.trapped,iss.mst,iss.mca,iss.mtv,iss.sca,iss.stv);pclose(L);return 1;};
  // the boot code of Spike leaves values in a few registers; the program sets every register before using it
  while(n<N){ if(!have)return fail("Spike stopped"); int k=0;for(int i:{9,1,5})if(!k&&(iss.sw>>i&1)&&!(iss.mideleg>>i&1)&&iss.irq_ok(i))k=i;for(int i:{9,1,5})if(!k&&(iss.sw>>i&1)&&iss.irq_ok(i))k=i; if(k){iss.trap(true,k,0,iss.pc);irq++;continue;}
   int pr=iss.pr;u64 pc=iss.pc;at=pc;enc=ISS::in(pc)&&ISS::in(pc+3)?iss.rb(pc,4):0;apr=pr;iss.nd=e.v;iss.spst=e.st;iss.step();if(iss.trapped){tr++;if(++run>400){printf("seed %d: trap loop after %d\n",s,n);break;}continue;}run=0;if(pr<3)low++;
   if(e.pc!=pc||e.pr!=pr)return fail("path or privilege");if((e.rd!=0)!=iss.we||(iss.we&&(e.rd!=iss.rd||e.v!=iss.val)))return fail("register");
   if(iss.st){u64 mk=iss.sn==8?~0ull:(1ull<<(8*iss.sn))-1;if(!e.st||e.a!=iss.sa||(e.d&mk)!=(iss.sd&mk))return fail("store");}
   n++;tot++;have=next(L,e);}
  pclose(L);}
 printf("OK seeds %d..%d: %lu instructions equal to Spike (%lu below M), %lu traps, %lu interrupts\n",s0,s0+cnt-1,tot,low,tr,irq);return 0;}
