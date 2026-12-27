// gen <seed> <features> <out.elf>: random RV64GC program for comparison with Spike (vtop +spike).
// Features: 1 F and D, 2 exceptions, 4 atomics, 8 U and S mode, 16 Sv39 (4 KB pages with random permissions and A/D bits,
// superpages), 32 self-modifying code with FENCE.I, 64 FMA third operand right after its load, 128 AMO right after a load,
// 512 reserved rounding modes, 2048 data accesses spread over 26 pages, so that cache lines are replaced,
// 8192 interrupts allowed: vtop +irq raises them at random times. Their handlers use x30, x31 and their own data and return, so
// the program must continue as in Spike, which has no interrupts. CSRs that a trap changes are not read then.
// Not generated, because the two machines may legally differ: line-crossing accesses, SC without an LR just before it,
// writes of mcause (any value), counters, WFI, interrupts.
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <random>
typedef uint32_t u32; typedef int32_t s32; typedef uint64_t u64; typedef int64_t s64;
static uint8_t m[0x40000]; static u32 F; static const u64 B=0x80000000ull;
struct G{ std::mt19937_64 g; u32 pc=0; int last=0; u32 R(u32 n){return g()%n;}
 void h(u32 v){m[pc]=v;m[pc+1]=v>>8;pc+=2;} void w(u32 v){h(v&65535);h(v>>16);}
 u32 rd(){u32 r;do r=R(4)?5+R(14):R(32);while((r>=1&&r<=4)||r==8||r==9||r>=26);return r;} u32 rs(){return R(3)?5+R(14):R(26);}
 static u32 I(s32 im,u32 a,u32 f,u32 d,u32 o){return (u32)im<<20|a<<15|f<<12|d<<7|o;}
 static u32 Bt(s32 o,u32 a,u32 b,u32 f){u32 u=o;return ((u>>12)&1)<<31|((u>>5)&63)<<25|b<<20|a<<15|f<<12|((u>>1)&15)<<8|((u>>11)&1)<<7|0x63;}
 static u32 Jt(s32 o,u32 d){u32 u=o;return ((u>>20)&1)<<31|((u>>1)&0x3ff)<<21|((u>>11)&1)<<20|((u>>12)&255)<<12|d<<7|0x6f;}
 static u32 S(s32 im,u32 r2,u32 a,u32 f,u32 op=0x23){u32 u=im;return ((u>>5)&127)<<25|r2<<20|a<<15|f<<12|(u&31)<<7|op;}
 static u32 C(u32 a,u32 s,u32 f,u32 d){return a<<20|s<<15|f<<12|d<<7|0x73;}
 static u32 RR(u32 f7,u32 b,u32 a,u32 f,u32 d,u32 op){return f7<<25|b<<20|a<<15|f<<12|d<<7|op;}
 void li32(u32 r,u32 v){ w((v+0x800)&~0xfffu|r<<7|0x37); w(I((s32)(v<<20)>>20,r,0,r,0x1b)); }
 void li(u32 r,u64 v){ li32(r,v>>32); w(I(32,r,1,r,0x13)); li32(31,(u32)v); w(I(32,31,1,31,0x13)); w(I(32,31,5,31,0x13)); w(RR(0,31,r,6,r,0x33)); }
 s32 off(u32 sz){ s32 o=R(128); if(!(F&1024)||R(10))o&=~((1<<sz)-1); return o; }
 u32 bs(){return (F&2048)?8+R(2):R(5)?8:((F&1024)?9:8);}
 u32 rm(){ u32 r=R(8); if((r==5||r==6)&&!((F&512)&&R(3)==0))r=7; return r; }
 void fp(){ u32 k=R(24),d=R(32),a=R(32),b=R(32),c=R(32); u32 dp=R(2);
  if(k<6){w(RR((R(3)<<2)|dp,b,a,rm(),d,0x53));}                                 // add sub mul
  else if(k==6)w(RR(0x0C|dp,b,a,rm(),d,0x53));                                    // div
  else if(k==7)w(RR(0x2C|dp,0,a,rm(),d,0x53));                                    // sqrt
  else if(k<11)w(c<<27|dp<<25|b<<20|a<<15|rm()<<12|d<<7|(0x43+4*R(4)));          // fma
  else if(k==11)w(RR(0x10|dp,b,a,R(3),d,0x53)); else if(k==12)w(RR(0x14|dp,b,a,R(2),d,0x53));
  else if(k==13)w(RR(0x50|dp,b,a,R(3),rd(),0x53)); else if(k==14)w(RR(0x70|dp,0,a,1,rd(),0x53));
  else if(k==15)w(RR(0x60|dp,R(4),a,rm(),rd(),0x53)); else if(k==16)w(RR(0x68|dp,R(4),rs(),rm(),d,0x53));
  else if(k==17)w(dp?RR(0x21,0,a,0,d,0x53):RR(0x20,1,a,rm(),d,0x53));
  else if(k==18)w(RR(0x70|dp,0,a,0,rd(),0x53)); else if(k==19)w(RR(0x78|dp,0,rs(),0,d,0x53));
  else if(k==20){u32 z=2+R(2);w(I(off(z),bs(),z,d,0x07)); if((F&64)&&R(2))w(d<<27|(z-2)<<25|b<<20|a<<15|rm()<<12|R(32)<<7|0x43); else w(0x13);}
  else if(k==21){u32 z=2+R(2);w(S(off(z),d,bs(),z,0x27));}
  else if(k==22)w(C(1+R(3),0,2,rd()));                                            // read fflags/frm/fcsr
  else w(R(2)?C(1,R(32),5,rd()):C(2,R(5),5,rd())); }
 void simple(){ last=0; if((F&1)&&R(3)==0){fp();return;} switch(R(26)){
  case 0:case 1:case 2:{static const u32 f7[]={0,0x20,1,1};u32 f=f7[R(4)],f3=R(8); if(f==0x20)f3=R(2)?0:5; w(RR(f,rs(),rs(),f3,rd(),0x33));break;}
  case 3:case 4:{static const u32 op[]={0,0x100,1,5,0x105,8,12,13,14,15}; u32 o=op[R(10)]; w(RR(o>>3,rs(),rs(),o&7,rd(),0x3b));break;}
  case 5:case 6:case 7:{static const u32 f[]={0,2,3,4,6,7};w(I(R(4096),rs(),f[R(6)],rd(),0x13));break;}
  case 8:w((R(2)?0x40000000u:0)|R(64)<<20|rs()<<15|5<<12|rd()<<7|0x13);break; case 9:w(R(64)<<20|rs()<<15|1<<12|rd()<<7|0x13);break;
  case 10:w(R(2)?I(R(4096),rs(),0,rd(),0x1b):(R(2)?0x40000000u:0)|R(32)<<20|rs()<<15|5<<12|rd()<<7|0x1b);break;
  case 11:case 12:case 13:{u32 f=R(7);u32 d=rd();w(I(off(f&3),bs(),f,d,3)); if((F&128)&&R(4)==0)w(0<<27|0<<20|8<<15|(2+R(2))<<12|rd()<<7|0x2f);else if(F&4)w(0x13);break;}
  case 14:case 15:{u32 f=R(4);w(S(off(f),rs(),bs(),f));break;}
  case 16:if(F&4){static const u32 f5[]={1,0,4,12,8,16,20,24,28,2};u32 f=f5[R(10)];w(0x13);if(R(6)==0){u32 z=2+R(2);w(2<<27|8<<15|z<<12|rd()<<7|0x2f);w(3<<27|rs()<<20|8<<15|z<<12|rd()<<7|0x2f);}w(f<<27|(f==2?0:rs())<<20|((F&1024)&&!R(8)?9:8)<<15|(2+R(2))<<12|rd()<<7|0x2f);}else w(0x13);break;
  case 17:w(((u32)g()&~0xfffu)|rd()<<7|(R(2)?0x37:0x17));break;
  case 18:{u32 r=rd();if(!r)r=5;u32 k=R(3);h(1|r<<7|(k==0?0:k==1?1:2)<<13|R(32)<<2|R(2)<<12);break;} // c.addi c.addiw c.li
  case 19:{u32 r=rd(),q=5+R(14);if(!r)r=6;h(2|4<<13|R(2)<<12|r<<7|q<<2);break;}
  case 20:{u32 r=2+R(6);u32 s=R(6);h(1|4<<13|3<<10|r<<7|(s<4?s<<5:(1<<12|(s-4)<<5))|R(8)<<2);break;} // sub xor or and subw addw
  case 21:{u32 k=R(6);u32 im=R(8)<<10|R(4)<<5; if(k==0)h(2<<13|im|(2+R(6))<<2);else if(k==1)h(3<<13|im|(2+R(6))<<2);else if(k==2)h(6<<13|im|R(8)<<2);else if(k==3)h(7<<13|im|R(8)<<2);else if((F&1)&&k==4)h(1<<13|im|R(8)<<2);else if((F&1)&&k==5)h(5<<13|im|R(8)<<2);else h(1);break;}
  case 22:{u32 r=2+R(6);h(1|4<<13|R(3)<<10|r<<7|(1+R(31))<<2|R(2)<<12);break;}
  case 23:{u32 k=R(4);u32 r=10+R(6); if(k==0)h(2|2<<13|r<<7|R(128)<<2&0x7c|R(2)<<12);else if(k==1)h(2|3<<13|r<<7|(R(4)<<5)|(R(8)<<2)|R(2)<<12);else if(k==2)h(2|6<<13|R(64)<<7|rs()<<2);else h(2|7<<13|R(64)<<7|rs()<<2);break;}
  case 24:{u32 r=rd();if(!r)r=7;h(2|r<<7|(1+R(31))<<2|R(2)<<12);break;}
  default:w(RR(1,rs(),rs(),4+R(4),rd(),0x33)); } }
 u32 uva(u32 off){return 0x40000000u+off;}
 void block(){ u32 k=R(36); if(k<18){simple();return;}
  if(k<22){u32 at=pc;bool c=R(3)==0;if(c)h(0);else w(0);u32 n=R(6);for(u32 i=0;i<n;i++)simple();s32 o=pc-at;u32 sv=pc;pc=at;static const u32 f[]={0,1,4,5,6,7};if(c){u32 u=o;h(1|(6+R(2))<<13|((u>>8)&1)<<12|((u>>3)&3)<<10|(2+R(6))<<7|((u>>6)&3)<<5|((u>>1)&3)<<3|((u>>5)&1)<<2);}else w(Bt(o,rs(),rs(),f[R(6)]));pc=sv;return;}
  if(k<24){w(I(1+R(9),0,0,4,0x13));if(R(2))h(1);u32 t=pc;u32 n=1+R(6);for(u32 i=0;i<n;i++)simple();w(I(-1,4,0,4,0x13));w(Bt((s32)t-(s32)pc,4,0,1));return;}
  if(k<26){u32 a=pc;w(0);u32 b=pc;w(0);u32 f=pc;u32 n=R(4);for(u32 i=0;i<n;i++)simple();if(R(2))h(0x8082);else w(0x8067);u32 e=pc;pc=a;w(Jt(f-a,1));pc=b;w(Jt(e-b,0));pc=e;return;}
  if(k==26){u32 a=pc;w(0x17|3<<7);w(0);u32 n=R(3);for(u32 i=0;i<n;i++)simple();u32 s=pc;pc=a+4;w(I(s-a,3,0,R(2)?1:0,0x67));pc=s;return;}
  if(k==27){static const u32 c[]={0x340,0x341,0x343};u32 a=c[(F&8192)?0:R(3)];w(C(a,rs(),1+R(3)+4*R(2),rd()));return;}
  if((F&2048)&&R(6)==0){u32 pg=0x20+R(28);if(pg>=0x28)pg+=pg>=0x30?4:1;if(pg>0x3f)pg=0x3f;li32(27,(pg<<12)+8*R(400)-0x28000);w(RR(0,27,2,0,9,0x33));return;} // x9 = x2 (stack pointer) + distance
  if(k==28&&(F&256)){w(C(0xB02,0,2,rd()));return;}
  if(k==29&&(F&2)){static const u32 t[]={0x73,0x100073,0xffffffff,0,0x0000100f,0x0ff0000f};u32 r=R(8);if(r<6)w(t[r]);else if(r==6)h(0x9002);else h(0x8000);return;}
  if(k==30&&(F&32)){if(pc&2)h(1);u32 a=pc;w(0x17|3<<7);u32 ni=I(R(2048),5+R(14),0,rd(),0x13);li32(4,ni);u32 s=pc;w(0);w(0x100f);u32 t=pc;w(R(2)?Bt(8,0,0,0):I(1,5,0,5,0x13));w(I(1,6,0,6,0x13));u32 e=pc;pc=s;w(S(t-a,4,3,2));pc=e;return;}
  if(k<34&&(F&8)){ bool U=R(2)||!(F&16)?R(2):0; bool vm=(F&16); // run some instructions in U or S, ecall returns to M
   // x28 = saved x8, x29 = saved x9; in U with Sv39 use the user alias
   if(F&8192){w(C(0x300,8,7,0));w(I(0x80,0,0,27,0x13));w(C(0x300,27,2,0));} // MIE off, MPIE on
   li32(27,0x1800); w(C(0x300,27,3,0)); if(!U){li32(27,0x800);w(C(0x300,27,2,0));} if(R(2)){li32(27,0x40000);w(C(0x300,27,R(2)?2:3,0));} if(R(2)){li32(27,0x80000);w(C(0x300,27,R(2)?2:3,0));}
   if(U&&vm){ li32(27,0x40000000); w(RR(0x20,27,8,0,8,0x33)); w(RR(0x20,27,9,0,9,0x33)); w(RR(0x20,27,2,0,2,0x33)); }
   u32 a=pc; w(0x17|3<<7); w(0); if(U&&vm)w(RR(0x20,27,3,0,3,0x33)); w(C(0x341,3,1,0)); w(0x30200073); u32 t=pc; pc=a+4; w(I(t-a,3,0,3,0x13)); pc=t;
   u32 n=1+R(12);for(u32 i=0;i<n;i++)simple(); w(0x13); w(0x73); w(0x13);
   if(U&&vm){ li32(27,0x40000000); w(RR(0,27,8,0,8,0x33)); w(RR(0,27,9,0,9,0x33)); w(RR(0,27,2,0,2,0x33)); }
   if(vm&&R(3)==0)w(0x12000073); return; }
  simple(); } };
int main(int c,char**v){ G g; u32 s=atoi(v[1]); F=strtoul(v[2],0,0); g.g.seed(s); typedef G X; memset(m,0,sizeof m);
 // M handler at 0x8000: x26 scratch via mscratch-free absolute save area at 0x38000
 g.pc=0x8000; auto w=[&](u32 i){g.w(i);}; 
 w(0x17|30<<7|0x30000000&0); // auipc x30,0 (x30/x31 are never used by random code)
 w(X::C(0x342,0,2,31)); u32 b=g.pc; w(0); // cause; ecall from U/S -> return to M
 g.pc=g.pc; u32 cont=g.pc; 
 w(X::C(0x341,0,2,30)); w(X::I(30,30,5,31,0x13)); w(X::I(2,31,3,31,0x13)); w(X::I(30,31,1,31,0x13)); w(X::RR(0,31,30,0,31,0x33)); // mepc<0x80000000 -> +0x40000000 (user alias)
 w(X::I(0,31,5,31,3)); w(X::I(3,31,7,31,0x13)); w(X::I(2,30,0,30,0x13)); w(X::I(-3,31,0,31,0x13)); w(X::Bt(8,31,0,1)); w(X::I(2,30,0,30,0x13)); w(X::C(0x341,30,1,0)); w(0x30200073);
 u32 ec=g.pc; // ecall from U/S: resume in M at the physical address
 w(X::C(0x341,0,2,30)); w(X::I(30,30,5,31,0x13)); w(X::I(2,31,3,31,0x13)); w(X::I(30,31,1,31,0x13)); w(X::RR(0,31,30,0,30,0x33)); w(X::I(4,30,0,30,0x13)); w(X::C(0x341,30,1,0));
 g.li32(31,0x1800); w(X::C(0x300,31,2,0)); w(0x30200073);
 u32 tramp=g.pc; w(X::I(-8,31,0,31,0x13)); w(X::I(2,31,3,31,0x13)); w(X::Bt((s32)ec-(s32)g.pc,31,0,1)); w(X::Jt((s32)cont-(s32)g.pc,0)); g.pc=b; w(X::Jt((s32)tramp-(s32)b,0));
 g.pc=0; // init
 w(0x17|5<<7); w(X::I(0,5,0,5,0x13)); g.li32(6,0x8000); w(X::RR(0,6,5,0,5,0x33)); w(X::C(0x305,5,1,0)); g.li32(5,0x6000); w(X::C(0x300,5,2,0)); // FS dirty
 w(X::I(-1,0,0,5,0x13)); w(X::C(0x3B0,5,1,0)); w(X::I(0x1f,0,0,5,0x13)); w(X::C(0x3A0,5,1,0)); w(X::C(0x302,0,1,0)); w(X::C(0x303,0,1,0)); w(X::C(0x304,0,1,0)); w(X::C(0x003,0,1,0)); w(X::C(0x340,0,1,0)); w(X::C(0x341,0,1,0)); w(X::C(0x342,0,1,0)); w(X::C(0x343,0,1,0));
 if(F&8192){ // vectored traps: exceptions go to 0x8000 through slot 0, interrupts to handlers at 0x9000 (M) and 0x9800 (S)
  u32 sv=g.pc; auto body=[&](u32 at,u32 ret,u32 data,u32 x){ g.pc=at; w(0x17|30<<7); g.li32(31,data-at); w(X::RR(0,31,30,0,30,0x33)); w(X::I(0,30,3,31,3)); w(X::I(1,31,0,31,0x13)); w(X::S(0,31,30,3)); w(X::S(8,31,30,3)); w(x); w(X::RR(1,31,31,0,31,0x33)); w(0x0ff0000f); w(1<<20|30<<15|3<<12|31<<7|0x2f); w(X::I(8,30,2,31,3)); w(ret); };
  body(0x9000,0x30200073,0x29000,0x12000073); body(0x9800,0x10200073,0x29100,0x13);
  g.pc=0x8800; w(X::Jt(0x8000-0x8800,0)); for(int k=1;k<16;k++){g.pc=0x8800+4*k;w(X::Jt(0x9000-(s32)g.pc,0));} g.pc=0x8900; w(X::Jt(0x8000-0x8900,0)); for(int k=1;k<16;k++){g.pc=0x8900+4*k;w(X::Jt(0x9800-(s32)g.pc,0));}
  g.pc=sv; g.li(5,B+0x8801); w(X::C(0x305,5,1,0)); g.li(5,B+0x8901); w(X::C(0x105,5,1,0)); g.li(5,0xA08); w(X::C(0x304,5,1,0)); w(X::I(0x200,0,0,5,0x13)); w(X::C(0x303,5,1,0)); }
 if(F&16){ g.li(5,8ull<<60|(B+0x30000)>>12); w(X::C(0x180,5,1,0)); w(0x12000073); }
 static const u64 sp[]={0,0x8000000000000000ull,0x3ff0000000000000ull,0xbff0000000000000ull,0x7ff0000000000000ull,0xfff0000000000000ull,0x7ff8000000000000ull,0x7ff0000000000001ull,1,0x000fffffffffffffull,0x0010000000000000ull,0x7fefffffffffffffull,0xffffffff3f800000ull,0xffffffff7fc00000ull,0xffffffff7f800001ull,0xffffffff00000001ull,0xffffffff7f7fffffull,0xffffffff007fffffull,0xffffffffff800000ull,0x43e0000000000000ull,0xc3e0000000000000ull,0x41dfffffffc00000ull,0xffffffff4f000000ull,0xffffffffcf000000ull};
 for(int r=0;r<32;r++){ u64 v=g.R(2)?sp[g.R(24)]:g.R(2)?g.g():(g.R(2)?0x3ff0000000000000ull+(g.g()>>g.R(50)):0xffffffff00000000ull|(u32)(0x3f800000+(g.g()&0xffffff))); g.li(5,v); w(X::RR(0x79,0,5,0,r,0x53)); }
 for(int r=1;r<32;r++) g.li(r==31?30:r, r==2?B+0x28000:r==8?B+0x20000+8*g.R(64):r==9?B+0x20000+((F&1024)?g.R(400):8*g.R(50)):g.R(3)?g.g():g.R(2)?(u64)(s64)(s32)g.g():(u64)(s64)((int)g.R(8)-4));
 if(F&8192) w(X::C(0x300,8,6,0)); u32 loop=g.pc; while(g.pc<0x1800+g.R(0x5000))g.block(); if(g.pc>=0x7ff0){fprintf(stderr,"too long\n");return 1;} w(X::Jt((s32)loop-(s32)g.pc,0));
 for(u32 a=0x20000;a<0x20400;a+=8){u64 v=g.R(2)?sp[g.R(24)]:g.g();memcpy(m+a,&v,8);}
 if(F&16){ auto pte=[&](u32 at,u64 v){memcpy(m+at,&v,8);}; const u64 AD=0xC0; pte(0x30000+8*2,(B>>12)<<10|AD|0xF); // identity gigapage, supervisor RWX
  pte(0x30000+8*1,((B+0x31000)>>12)<<10|1); pte(0x31000,((B+0x32000)>>12)<<10|1); // user alias 0x40000000 -> 0x80000000, 4 KB pages
  for(int i=0;i<64;i++){ u64 f=AD|0x1F; if(i>=0x20&&i<0x22&&g.R(3)==0){ static const u64 x[]={0x19,0x13,0x17,0x0,0x1F}; f=x[g.R(5)]|(g.R(3)?0x40:0)|(g.R(3)?0x80:0); } pte(0x32000+8*i,((B+0x1000ull*i)>>12)<<10|f); } }
 FILE*f=fopen(v[3],"wb"); uint8_t e[0x1000]={0}; auto p16=[&](int o,u32 x){e[o]=x;e[o+1]=x>>8;}; auto p64=[&](int o,u64 x){memcpy(e+o,&x,8);}; memcpy(e,"\x7f""ELF\2\1\1",7); p16(16,2);p16(18,243);e[20]=1;p64(24,B);p64(32,64);p16(48,5);p16(52,64);p16(54,56);p16(56,1);
 e[64]=1;e[68]=7;p64(72,0x1000);p64(80,B);p64(88,B);p64(96,sizeof m);p64(104,sizeof m);p64(112,0x1000); fwrite(e,1,0x1000,f);fwrite(m,1,sizeof m,f);fclose(f);return 0; }
