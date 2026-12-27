// Random lockstep for af2_core: RV64IMAC_Zicsr_Zifencei_Zicntr, M/S/U, delegation, interrupts, access
// faults, misaligned accesses, random waits. The model below is written from the ISA manuals.
// usage: cosim <first seed> <seeds> <instructions per seed> <features>
#include "Vdut.h"
#include "Vdut___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <random>
typedef uint32_t u32; typedef int32_t s32; typedef uint64_t u64; typedef int64_t s64; typedef unsigned __int128 u128; typedef __int128 s128;
static const u64 B=0x80000000ull; static const u64 MS=0x20000;
enum{F_IRQ=1,F_WAITI=2,F_WAITD=4,F_PRIV=8,F_CSR=16,F_FAULT=32,F_SMC=64,F_MISAL=128,F_AMO=256};
static u32 F, MIE=0xAAA; // MIE: interrupts that programs may enable
static s64 sx(u64 v,int b){return (s64)(v<<(64-b))>>(64-b);}
struct ISS{
  uint8_t m[MS]; u64 x[32]; u64 pc=B; int pr=3; u64 mst=0,medeleg=0,mideleg=0,mie=0,sw=0,mtvec=0,stvec=0,mscr=0,sscr=0,mepc=0,sepc=0,mca=0,sca=0,mtv=0,stv=0,inst=0,mcen=0,scen=0; bool rsv=false; u64 ra=0;
  bool spike=false,spst=false; // follow Spike in two choices the ISA leaves open: a store of this hart keeps the reservation, WFI traps in U-mode
  bool we,trapped,st,isfi; int rd; u64 val,sa,sd; int sn; u64 nd; bool usend; // nd: value read by the DUT for free-running counters
  static bool in(u64 a){return a>=B&&a<B+MS;}
  u64 rb(u64 a,int n){u64 v=0;for(int i=0;i<n;i++)v|=(u64)m[a-B+i]<<(8*i);return v;}
  void wr(u64 a,u64 v,int n){for(int i=0;i<n;i++)m[a-B+i]=v>>(8*i);}
  void trap(bool in_,int c,u64 tv,u64 epc){ bool s=pr<3&&(((in_?mideleg:medeleg)>>c)&1); u64 ca=(u64)in_<<63|c;
    if(s){sepc=epc&~1ull;sca=ca;stv=tv;mst=(mst&~0x122ull)|((mst>>1&1)<<5)|((u64)(pr&1)<<8);pr=1;pc=(stvec&~3ull)+(in_&&(stvec&1)?4*c:0);}
    else{mepc=epc&~1ull;mca=ca;mtv=tv;mst=(mst&~0x1888ull)|((mst>>3&1)<<7)|((u64)pr<<11);pr=3;pc=(mtvec&~3ull)+(in_&&(mtvec&1)?4*c:0);} trapped=true; }
  bool irq_ok(int c){ if(!(mie>>c&1))return false; if(!(mideleg>>c&1))return pr<3||(mst>>3&1); return pr==0||(pr==1&&(mst>>1&1)); }
  bool csr(u32 a,u64&v){ if((int)(a>>8&3)>pr)return false; const u64 XL=0xA00000000ull;
    switch(a){ case 0x100:v=(mst&0x80122)|0x200000000ull;return true; case 0x104:v=mie&mideleg;return true;case 0x105:v=stvec;return true;case 0x106:v=scen;return true;case 0x140:v=sscr;return true;case 0x141:v=sepc;return true;case 0x142:v=sca;return true;case 0x143:v=stv;return true;
     case 0x144:v=((nd&0x200)|sw)&mideleg;return true; case 0x344:v=(nd&0x888)|(nd&0x200)|sw;return true;
     case 0x180:if(pr==1&&(mst>>20&1))return false;v=0;return true; case 0x300:v=mst|XL;return true;case 0x301:v=0x8000000000141105ull;return true;case 0x302:v=medeleg;return true;case 0x303:v=mideleg;return true;case 0x304:v=mie;return true;case 0x305:v=mtvec;return true;case 0x306:v=mcen;return true;
     case 0x340:v=mscr;return true;case 0x341:v=mepc;return true;case 0x342:v=mca;return true;case 0x343:v=mtv;return true;
     case 0xB00:v=nd;return true;case 0xB02:v=inst;return true;
     case 0xC00:case 0xC01:case 0xC02:{int k=a&3;if(pr<3&&!(mcen>>k&1))return false;if(pr==0&&!(scen>>k&1))return false;v=k==2?inst:nd;return true;}
     case 0x7A0:case 0x7A1:case 0x7A2:case 0x7A3:case 0x10A:case 0x30A:case 0x320:case 0xF11:case 0xF12:case 0xF13:case 0xF14:case 0xF15:v=0;return true; }
    if((a>=0x323&&a<0x340)||(a>=0xB03&&a<0xB20)){v=0;return true;} return false; }
  void csrw(u32 a,u64 v){ switch(a){ case 0x100:mst=(mst&~0x80122ull)|(v&0x80122);break;case 0x104:mie=(mie&~mideleg)|(v&mideleg);break;case 0x105:stvec=v&~2ull;break;case 0x106:scen=v&7;break;case 0x140:sscr=v;break;case 0x141:sepc=v&~1ull;break;case 0x142:sca=v&0x800000000000000Full;break;case 0x143:stv=v;break;case 0x144:if(mideleg&2)sw=(sw&~2ull)|(v&2);break;
     case 0x300:{u64 k=0x7A01AA;mst=(mst&~k)|(v&k);if((v>>11&3)!=2)mst=(mst&~0x1800ull)|(v&0x1800);break;} case 0x302:medeleg=v&0x3FE;break;case 0x303:mideleg=v&0x222;break;case 0x304:mie=v&0xAAA;break;case 0x305:mtvec=v&~2ull;break;case 0x306:mcen=v&7;break;case 0x340:mscr=v;break;case 0x341:mepc=v&~1ull;break;case 0x342:mca=v&0x800000000000000Full;break;case 0x343:mtv=v;break;case 0x344:sw=v&0x222;break; } }
  static u32 Ie(s32 im,u32 a,u32 f,u32 d,u32 o){return (u32)im<<20|a<<15|f<<12|d<<7|o;}
  static u32 Se(u32 im,u32 r2,u32 a,u32 f){return (im>>5&127)<<25|r2<<20|a<<15|f<<12|(im&31)<<7|0x23;}
  static u32 Re(u32 f7,u32 b,u32 a,u32 f,u32 d,u32 o){return f7<<25|b<<20|a<<15|f<<12|d<<7|o;}
  // compressed instruction -> 32-bit equivalent, 0 if illegal
  static u32 rvc(u32 c){ auto b=[&](int p,int to){return (c>>p&1)<<to;}; u32 f=c>>13,q=c&3,r=c>>7&31,r2=c>>2&31,p=8+(c>>2&7),s=8+(c>>7&7); s32 i6=sx(b(12,5)|r2,6);
    if(q==0)switch(f){ case 0:{u32 i=b(12,5)|b(11,4)|b(10,9)|b(9,8)|b(8,7)|b(7,6)|b(6,2)|b(5,3);return i?Ie(i,2,0,p,0x13):0;}
      case 2:return Ie(b(12,5)|b(11,4)|b(10,3)|b(6,2)|b(5,6),s,2,p,3); case 3:return Ie(b(12,5)|b(11,4)|b(10,3)|b(6,7)|b(5,6),s,3,p,3);
      case 6:return Se(b(12,5)|b(11,4)|b(10,3)|b(6,2)|b(5,6),p,s,2); case 7:return Se(b(12,5)|b(11,4)|b(10,3)|b(6,7)|b(5,6),p,s,3); default:return 0;}
    if(q==1)switch(f){ case 0:return Ie(i6,r,0,r,0x13); case 1:return r?Ie(i6,r,0,r,0x1b):0; case 2:return Ie(i6,0,0,r,0x13);
      case 3:if(!(i6))return 0; if(r==2)return Ie(sx(b(12,9)|b(6,4)|b(5,6)|b(4,8)|b(3,7)|b(2,5),10),2,0,2,0x13); return (u32)i6<<12|r<<7|0x37;
      case 4:{u32 k=c>>10&3,sh=i6&63; if(k==0)return Ie(sh,s,5,s,0x13);if(k==1)return Ie(0x400|sh,s,5,s,0x13);if(k==2)return Ie(i6,s,7,s,0x13); u32 g=c>>5&3; if(c>>12&1)return g==0?Re(32,p,s,0,s,0x3b):g==1?Re(0,p,s,0,s,0x3b):0; return g==0?Re(32,p,s,0,s,0x33):Re(0,p,s,g==1?4:g==2?6:7,s,0x33);}
      case 5:{s32 o=sx(b(12,11)|b(11,4)|b(10,9)|b(9,8)|b(8,10)|b(7,6)|b(6,7)|b(5,3)|b(4,2)|b(3,1)|b(2,5),12);u32 u=o;return (u>>20&1)<<31|(u>>1&0x3ff)<<21|(u>>11&1)<<20|(u>>12&255)<<12|0x6f;}
      default:{s32 o=sx(b(12,8)|b(11,4)|b(10,3)|b(6,7)|b(5,6)|b(4,2)|b(3,1)|b(2,5),9);u32 u=o;return (u>>12&1)<<31|(u>>5&63)<<25|s<<15|(f&1)<<12|(u>>1&15)<<8|(u>>11&1)<<7|0x63;} }
    if(q==2)switch(f){ case 0:return Ie(i6&63,r,1,r,0x13); case 2:return r?Ie(b(12,5)|b(6,4)|b(5,3)|b(4,2)|b(3,7)|b(2,6),2,2,r,3):0; case 3:return r?Ie(b(12,5)|b(6,4)|b(5,3)|b(4,8)|b(3,7)|b(2,6),2,3,r,3):0;
      case 4:if(!(c>>12&1)){if(!r2)return r?Ie(0,r,0,0,0x67):0;return Re(0,r2,0,0,r,0x33);} if(!r2)return r?Ie(0,r,0,1,0x67):0x100073; return Re(0,r2,r,0,r,0x33);
      case 6:return Se(b(12,5)|b(11,4)|b(10,3)|b(9,2)|b(8,7)|b(7,6),r2,2,2); case 7:return Se(b(12,5)|b(11,4)|b(10,3)|b(9,8)|b(8,7)|b(7,6),r2,2,3); default:return 0;}
    return 0; }
  void step(){ we=trapped=st=isfi=false; u64 p=pc; if(!in(p)){trap(false,1,p,p);return;} u32 h=rb(p,2),i,raw,len=4; if((h&3)!=3){raw=h;i=rvc(h);len=2;} else { if(!in(p+2)){trap(false,1,p+2,p);return;} i=raw=rb(p,4);}
    u32 op=i&127,d=i>>7&31,f3=i>>12&7,r1=i>>15&31,r2=i>>20&31,f7=i>>25; u64 a=x[r1],b=x[r2],n=p+len,r=0; s64 im=(s32)i>>20; bool w=false; auto ill=[&]{trap(false,2,raw,p);};
    switch(op){
     case 0x37:r=(s64)(s32)(i&~0xfffu);w=1;break; case 0x17:r=p+(s64)(s32)(i&~0xfffu);w=1;break;
     case 0x6f:{u32 o=(i>>21&0x3ff)<<1|(i>>20&1)<<11|(i>>12&255)<<12|(i>>31)<<20;r=n;w=1;n=p+sx(o,21);break;}
     case 0x67:if(f3){ill();return;}r=n;w=1;n=(a+im)&~1ull;break;
     case 0x63:{u32 o=(i>>8&15)<<1|(i>>25&63)<<5|(i>>7&1)<<11|(i>>31)<<12;bool t;switch(f3){case 0:t=a==b;break;case 1:t=a!=b;break;case 4:t=(s64)a<(s64)b;break;case 5:t=(s64)a>=(s64)b;break;case 6:t=a<b;break;case 7:t=a>=b;break;default:ill();return;}if(t)n=p+sx(o,13);break;}
     case 3:{if(f3==7){ill();return;}u64 q=a+im;int k=1<<(f3&3);if((q&63)+k>64){trap(false,4,q,p);return;}if(!in(q)||!in(q+k-1)){trap(false,5,q,p);return;}u64 v=rb(q,k);r=(f3&4)?v:sx(v,8*k);w=1;break;}
     case 0x23:{if(f3>3){ill();return;}u64 q=a+sx((i>>25)<<5|d,12);int k=1<<f3;if((q&63)+k>64){trap(false,6,q,p);return;}if(!in(q)||!in(q+k-1)){trap(false,7,q,p);return;}wr(q,b,k);st=true;sa=q;sd=b;sn=k;if(!spike)rsv=false;break;}
     case 0x13:{w=1;u32 sh=i>>20&63,t=i>>26;switch(f3){case 0:r=a+im;break;case 2:r=(s64)a<im;break;case 3:r=a<(u64)im;break;case 4:r=a^im;break;case 6:r=a|im;break;case 7:r=a&im;break;case 1:if(t){ill();return;}r=a<<sh;break;default:if(t==0)r=a>>sh;else if(t==16)r=(s64)a>>sh;else{ill();return;}}break;}
     case 0x1b:{w=1;switch(f3){case 0:r=(s32)(a+im);break;case 1:if(f7){ill();return;}r=(s32)((u32)a<<r2);break;case 5:if(f7==0)r=(s32)((u32)a>>r2);else if(f7==32)r=(s32)a>>r2;else{ill();return;}break;default:ill();return;}break;}
     case 0x33:{w=1;u32 sh=b&63;s64 A=a,C=b;switch(f7<<3|f3){case 0:r=a+b;break;case 0x100:r=a-b;break;case 1:r=a<<sh;break;case 2:r=A<C;break;case 3:r=a<b;break;case 4:r=a^b;break;case 5:r=a>>sh;break;case 0x105:r=A>>sh;break;case 6:r=a|b;break;case 7:r=a&b;break;
        case 8:r=a*b;break;case 9:r=(u64)(((s128)A*(s128)C)>>64);break;case 10:r=(u64)(((s128)A*(s128)(u128)b)>>64);break;case 11:r=(u64)(((u128)a*b)>>64);break;
        case 12:r=!b?~0ull:(a==1ull<<63&&C==-1)?a:A/C;break;case 13:r=b?a/b:~0ull;break;case 14:r=!b?a:(a==1ull<<63&&C==-1)?0:A%C;break;case 15:r=b?a%b:a;break;default:ill();return;}break;}
     case 0x3b:{w=1;u32 sh=b&31;u32 q=a,t=b;s32 A=q,C=t;switch(f7<<3|f3){case 0:r=(s32)(q+t);break;case 0x100:r=(s32)(q-t);break;case 1:r=(s32)(q<<sh);break;case 5:r=(s32)(q>>sh);break;case 0x105:r=A>>sh;break;case 8:r=(s32)(q*t);break;
        case 12:r=!t?~0ull:(q==1u<<31&&C==-1)?(s64)A:(s64)(A/C);break;case 13:r=t?(s64)(s32)(q/t):~0ull;break;case 14:r=!t?(s64)A:(q==1u<<31&&C==-1)?0:(s64)(A%C);break;case 15:r=t?(s64)(s32)(q%t):(s64)A;break;default:ill();return;}break;}
     case 0x2f:{u32 f5=i>>27;if(f3!=2&&f3!=3){ill();return;}if(f5==2){if(r2){ill();return;}}else if(f5!=3&&f5!=1&&((f5&3)||0)){ill();return;}int k=1<<f3;bool lr=f5==2;if(a&(k-1)){trap(false,lr?4:6,a,p);return;}if(!in(a)){trap(false,lr?5:7,a,p);return;}
        w=1;if(lr){r=sx(rb(a,k),8*k);rsv=true;ra=a>>3;break;}if(f5==3){r=!(rsv&&ra==a>>3);if(spike&&!r&&!spst)r=1; /* Spike also drops it now and then */if(!r)wr(a,b,k);rsv=false;break;}
        u64 o=rb(a,k),bb=b;if(k==4){o=(u32)o;bb=(u32)b;}s64 so=sx(o,8*k),sb=sx(bb,8*k);u64 q;switch(f5){case 1:q=bb;break;case 0:q=o+bb;break;case 4:q=o^bb;break;case 12:q=o&bb;break;case 8:q=o|bb;break;case 16:q=so<sb?o:bb;break;case 20:q=so>sb?o:bb;break;case 24:q=o<bb?o:bb;break;case 28:q=o>bb?o:bb;break;default:ill();return;}
        wr(a,q,k);r=so;if(!spike)rsv=false;break;}
     case 0x0f:if(f3>1){ill();return;}isfi=f3==1;break;
     case 0x73:{if(!f3){ if(f7==9&&!d){if(pr==0||(pr==1&&(mst>>20&1))){ill();return;}break;}
          switch(i){case 0x73:trap(false,8+pr,0,p);return;case 0x100073:trap(false,3,p,p);return;
           case 0x30200073:{if(pr<3){ill();return;}n=mepc;int np=mst>>11&3;mst=(mst&~0x1888ull)|((mst>>7&1)<<3)|0x80;if(np!=3)mst&=~0x20000ull;pr=np;break;}
           case 0x10200073:{if(pr==0||(pr==1&&(mst>>22&1))){ill();return;}n=sepc;int np=mst>>8&1;mst=(mst&~0x20122ull)|((mst>>5&1)<<1)|0x20;pr=np;break;}
           case 0x10500073:if(pr<3&&((mst>>21&1)||(spike&&!pr))){ill();return;}break; default:ill();return;}break;}
        if(f3==4){ill();return;}u32 c=i>>20;u64 v,s=(f3&4)?r1:a;bool wt=(f3&3)==1||r1;if(!csr(c,v)||(wt&&(c>>10)==3)){ill();return;}
        r=v;w=1;if(wt){u64 o=c==0x344?((v&~0x200ull)|(sw&0x200)):v;u64 q=(f3&3)==1?s:(f3&3)==2?o|s:o&~s;if(c==0xB02)inst=q-1;else csrw(c,q);}break;} // a write of minstret replaces its own increment
     default:ill();return;}
    inst++;
    if(w&&d){x[d]=r;we=true;rd=d;val=r;} pc=n; }
};
struct Gen{ std::mt19937_64 g; uint8_t*m; u32 pc=0; u32 R(u32 n){return g()%n;}
 void h(u32 v){m[pc]=v;m[pc+1]=v>>8;pc+=2;} void w(u32 v){h(v&65535);h(v>>16);}
 u32 rd(){u32 r;do r=R(4)?5+R(14):R(32);while((r>=1&&r<=4)||r==8||r==9||r==27);return r;} u32 rs(){return R(3)?5+R(14):R(32);}
 static u32 I(s32 im,u32 a,u32 f,u32 d,u32 o){return ISS::Ie(im,a,f,d,o);} static u32 S(s32 im,u32 r2,u32 a,u32 f){return ISS::Se(im,r2,a,f);} static u32 RR(u32 f7,u32 b,u32 a,u32 f,u32 d,u32 o){return ISS::Re(f7,b,a,f,d,o);}
 static u32 Bt(s32 o,u32 a,u32 b,u32 f){u32 u=o;return (u>>12&1)<<31|(u>>5&63)<<25|b<<20|a<<15|f<<12|(u>>1&15)<<8|(u>>11&1)<<7|0x63;}
 static u32 Jt(s32 o,u32 d){u32 u=o;return (u>>20&1)<<31|(u>>1&0x3ff)<<21|(u>>11&1)<<20|(u>>12&255)<<12|d<<7|0x6f;}
 static u32 C(u32 a,u32 s,u32 f,u32 d){return a<<20|s<<15|f<<12|d<<7|0x73;}
 void li32(u32 r,u32 v){w(((v+0x800)&~0xfffu)|r<<7|0x37);w(I((s32)(v<<20)>>20,r,0,r,0x1b));}
 void li(u32 r,u64 v){ if(v==(u64)(s64)(s32)v){li32(r,v);return;} u32 l=v; li32(r,v>>32); w(I(11,r,1,r,0x13));w(I(l>>21,r,0,r,0x13));w(I(11,r,1,r,0x13));w(I(l>>10&2047,r,0,r,0x13));w(I(10,r,1,r,0x13));w(I(l&1023,r,0,r,0x13)); w(0x13);} // 32 = 11+11+10
 s32 off(u32 z){s32 o=R(256);if(!(F&F_MISAL)||R(6))o&=~((1<<z)-1);return o;}
 void simple(){ switch(R(24)){
  case 0:case 1:case 2:{static const u32 f7[]={0,0x20,1,1};u32 f=f7[R(4)],f3=f==0x20?(R(2)?0:5):R(8);w(RR(f,rs(),rs(),f3,rd(),0x33));break;}
  case 3:case 4:{static const u32 o[]={0,0x100,1,5,0x105,8,12,13,14,15};u32 k=o[R(10)];w(RR(k>>3,rs(),rs(),k&7,rd(),0x3b));break;}
  case 5:case 6:case 7:{static const u32 f[]={0,2,3,4,6,7};w(I(R(4096),rs(),f[R(6)],rd(),0x13));break;}
  case 8:w((R(2)?0x40000000u:0)|R(64)<<20|rs()<<15|5<<12|rd()<<7|0x13);break; case 9:w(R(64)<<20|rs()<<15|1<<12|rd()<<7|0x13);break;
  case 10:{u32 k=R(4);w(k<2?I(R(4096),rs(),0,rd(),0x1b):k==2?(R(2)?0x40000000u:0)|R(32)<<20|rs()<<15|5<<12|rd()<<7|0x1b:R(32)<<20|rs()<<15|1<<12|rd()<<7|0x1b);break;}
  case 11:case 12:case 13:{u32 f=R(7);w(I(off(f&3),(F&F_MISAL)&&R(5)==0?9:8,f,rd(),3));break;}
  case 14:case 15:{u32 f=R(4);w(S(off(f),rs(),(F&F_MISAL)&&R(5)==0?9:8,f));break;}
  case 16:if(F&F_AMO){static const u32 f5[]={1,0,4,12,8,16,20,24,28,2,3,3};u32 f=f5[R(12)];w(f<<27|(f==2?0:rs())<<20|((F&F_MISAL)&&!R(8)?9:8)<<15|(2+R(2))<<12|rd()<<7|0x2f);if(f==2&&R(2))w(3<<27|rs()<<20|8<<15|(2+R(2))<<12|rd()<<7|0x2f);}break;
  case 17:w(((u32)g()&~0xfffu)|rd()<<7|(R(2)?0x37:0x17));break;
  case 18:{u32 r=rd();if(!r)r=5;h(1|r<<7|R(3)<<13|R(32)<<2|R(2)<<12);break;}
  case 19:{u32 r=rd(),q=5+R(14);if(!r)r=6;h(2|4<<13|R(2)<<12|r<<7|q<<2);break;}
  case 20:{u32 r=2+R(6),s=R(6);h(1|4<<13|3<<10|r<<7|(s<4?s<<5:(1<<12|(s-4)<<5))|R(8)<<2);break;}
  case 21:{u32 im=R(8)<<10|R(4)<<5;static const u32 f[]={2,3,6,7};u32 k=f[R(4)];h(k<<13|im|(k<4?2+R(6):R(8))<<2);break;}
  case 22:{u32 k=R(5);if(k==0)h(1|4<<13|R(3)<<10|(2+R(6))<<7|R(32)<<2|R(2)<<12);else if(k==1){u32 r=rd();if(!r)r=7;h(2|r<<7|R(32)<<2|R(2)<<12);}else if(k==2)h(R(255)<<5|(2+R(6))<<2|0x20);else if(k==3){u32 r=rd();if(!r)r=5;u32 q=R(63)+1;h(1|3<<13|r<<7|(q&31)<<2|(q>>5)<<12);}else h(1|R(32)<<2|R(2)<<12);break;} // shifts, slli, addi4spn, lui, nop hints
  case 23:{u32 k=R(4),r=10+R(6);if(k==0)h(2|2<<13|r<<7|R(32)<<2|R(2)<<12);else if(k==1)h(2|3<<13|r<<7|R(32)<<2|R(2)<<12);else if(k==2)h(2|6<<13|R(64)<<7|rs()<<2);else h(2|7<<13|R(64)<<7|rs()<<2);break;} } }
 u32 lowcsr(){static const u32 c[]={0x100,0x104,0x105,0x140,0x141,0x142,0x143,0x144,0x180,0x106,0xC00,0xC01,0xC02,0x300,0x340,0xF14};return c[R(16)];}
 // a branch on the result of the instruction just before it, with side effects on the wrong path
 void latebr(){ u32 d=5+R(14);while(d==8||d==9)d=5+R(14); u32 q=R(6),z=R(4); if(q==0&&(F&F_AMO))w((R(2)?1:0)<<27|rs()<<20|8<<15|(2+R(2))<<12|d<<7|0x2f);else if(q==1)w(RR(1,rs(),rs(),R(4),d,0x33));else if(q==2&&(F&F_AMO)){w(2<<27|8<<15|3<<12|10<<7|0x2f);w(3<<27|rs()<<20|8<<15|3<<12|d<<7|0x2f);}else w(I(R(32)*8,8,z?3:R(7),d,3));
  for(u32 c=R(3);c;c--){u32 o=5+R(14);while(o==8||o==9)o=5+R(14);u32 y=R(4);static const u32 g[]={0,0x100,1,5,0x105};u32 x=g[R(5)]; // chain of ALU instructions, each on the result before it
   if(y==0)w(I(R(4096),d,0,o,R(2)?0x13:0x1b));else if(y==1)w((R(2)?0x40000000u:0)|R(32)<<20|d<<15|5<<12|o<<7|(R(2)?0x13:0x1b));else if(y==2)w(RR(x>>3,R(2)?d:rs(),R(3)?d:rs(),x&7,o,0x3b));else{u32 z=R(8);w(RR(z==0||z==5?(R(2)?0x20:0):0,R(2)?d:rs(),R(3)?d:rs(),z,o,0x33));}d=o;}
  static const u32 f[]={0,1,4,5,6,7};u32 e=R(5);u32 at=pc;w(0);u32 n=1+R(4);for(u32 i=0;i<n;i++){u32 y=R(6);if(y<2)w(S(R(32)*8,rs(),8,3));else if(y==2&&(F&F_CSR))w(C(0x340,rs(),1,rd()));else if(y==3&&(F&F_CSR))w(R(2)?0x100073:0xffffffff);else if(y==4&&(F&F_AMO))w(rs()<<20|8<<15|3<<12|rd()<<7|0x2f);else simple();}
  u32 sv=pc;pc=at;w(Bt((s32)sv-(s32)at,e==0?rs():d,e==1?d:e==2?0:e==0?d:rs(),f[R(6)]));pc=sv; }
 void block(){ u32 k=R(44); if(k>=40){ if(k<43||!(F&F_AMO)){latebr();return;}
   w(I(30+R(60),0,0,4,0x13));w(S(0,4,8,3));w(I(-1,0,0,3,0x13));u32 t=pc;w(3<<20|8<<15|3<<12|27<<7|0x2f);w(Bt((s32)t-(s32)pc,27,0,1));return;} // counts down in memory: only an atomic and its branch
  if(k<18){simple();return;}
  if(k<22){u32 at=pc;bool c=R(3)==0;if(c)h(0);else w(0);u32 n=R(6);for(u32 i=0;i<n;i++)simple();s32 o=pc-at;u32 sv=pc;pc=at;static const u32 f[]={0,1,4,5,6,7};if(c){u32 u=o;h(1|(6+R(2))<<13|(u>>8&1)<<12|(u>>3&3)<<10|(2+R(6))<<7|(u>>6&3)<<5|(u>>1&3)<<3|(u>>5&1)<<2);}else w(Bt(o,rs(),rs(),f[R(6)]));pc=sv;return;}
  if(k<24){w(I(1+R(9),0,0,4,0x13));if(R(2))h(1);u32 t=pc,n=1+R(6);for(u32 i=0;i<n;i++)simple();w(I(-1,4,0,4,0x13));w(Bt((s32)t-(s32)pc,4,0,1));return;}
  if(k<26){u32 a=pc;w(0);u32 b=pc;w(0);u32 f=pc,n=R(4);for(u32 i=0;i<n;i++)simple();if(R(2))h(0x8082);else w(0x8067);u32 e=pc;pc=a;w(Jt(f-a,1));pc=b;if(R(2)&&e-b<2048){u32 u=e-b;h(1|5<<13|(u>>11&1)<<12|(u>>4&1)<<11|(u>>8&3)<<9|(u>>10&1)<<8|(u>>6&1)<<7|(u>>7&1)<<6|(u>>1&7)<<3|(u>>5&1)<<2);h(1);}else w(Jt(e-b,0));pc=e;return;}
  if(k==26){u32 a=pc;w(0x17|3<<7);w(0);u32 n=R(3);for(u32 i=0;i<n;i++)simple();u32 s=pc;pc=a+4;w(I(s-a,3,0,R(2)?1:0,0x67));pc=s;return;}
  if(k<29&&(F&F_CSR)){static const u32 c[]={0x340,0x343,0x342,0xB02,0x140,0x142,0x143,0x104,0x141,0x341,0x306,0x106,0x180,0xB00,0x323,0xB05,0x344,0x144,0x300,0x100,0x301,0x302,0x303,0x304,0x305,0x105,0xC00,0xC01,0xC02,0xF11,0xF14,0x7C0,0x001,0x3A0,0x10A,0x30A,0x7A0,0x744,0xB01,0x5A8};u32 a=c[R(40)];bool ro=a==0x100||a==0x300||a==0x104||a==0x302||a==0x303||a==0x304||a==0x305||a==0x105||a==0x344||a==0x144||((a>>10)==3&&R(3));w(ro?C(a,0,2,rd()):C(a,rs(),1+R(3)+4*R(2),rd()));return;}
  if(k==29&&(F&F_CSR)){static const u32 t[]={0x73,0x100073,0xffffffff,0,0x0000100f,0x0ff0000f,0x10500073,0x12000073,0x0000200f,0x02001033|1u<<27,0x4000101b,0x0200301b,0x06005013};u32 r=R(16);if(r<13)w(t[r]);else if(r==13)h(0x9002);else h(r==14?0x8000:0x2000);return;}
  if(k==30&&(F&F_SMC)){if(pc&2)h(1);u32 a=pc;w(0x17|3<<7);li32(4,I(R(2048),5+R(14),0,rd(),0x13));u32 s=pc;w(0);w(0x100f);u32 t=pc;w(R(2)?Bt(8,0,0,0):I(1,5,0,5,0x13));w(I(1,6,0,6,0x13));u32 e=pc;pc=s;w(S(t-a,4,3,2));pc=e;return;}
  if(k==31){w(C(0x300,8,R(3)?6:7,0));return;} // MIE on/off
  if(k<35&&(F&F_PRIV)){ li32(27,0x1800);w(C(0x300,27,3,0));if(R(2)){li32(27,0x800);w(C(0x300,27,2,0));}
   u32 a=pc;w(0x17|3<<7);w(I(16,3,0,3,0x13));w(C(0x341,3,1,0));w(0x30200073);
   u32 n=1+R(12);for(u32 i=0;i<n;i++){u32 q=R(10);if(q==0){u32 a=lowcsr();w(a==0x105?C(a,0,2,rd()):C(a,rs(),1+R(3),rd()));}else if(q==1){static const u32 t[]={0x30200073,0x12000073,0x10500073,0x100073,0xffffffff,0x10200073};u32 v=t[R(6)];if(v==0x10200073){u32 b=pc;w(0x17|3<<7);w(I(20,3,0,3,0x13));w(C(0x141,3,1,0));w(0x10200073);w(0x13);(void)b;}else w(v);}else if(q==2)w(C(0x100,2,R(2)?6:7,0));else simple();} w(0x73);w(0x73);return;}
  if(k==35&&(F&F_PRIV)){li32(27,g()&0x3FF&~0x200u);w(C(0x302,27,1,rd()));li32(27,g()&0x222);w(C(0x303,27,1,rd()));li32(27,0x700000);w(C(0x300,27,3,0));li32(27,(g()&7)<<20);if(R(2))w(C(0x300,27,2,rd()));w(C(0x306,R(8),5,0));w(C(0x106,R(8),5,0));if(R(3)==0)w(C(0x344,2,6,0));li32(27,g()&MIE);w(C(0x304,27,R(2)?1:2,0));return;}
  if(k==36&&(F&F_PRIV)){li32(27,0x20000);w(C(0x300,27,2+R(2),0));li32(27,g()&0x222);w(C(0x344,27,2,rd()));u32 n=R(4);for(u32 i=0;i<n;i++)simple();li32(27,0x222);w(C(0x344,27,3,rd()));return;}
  if(k<39&&(F&F_FAULT)){static const u64 bad[]={0,0x7ffffff8ull,0x80020000ull,0x100000000ull,0x8000000000000000ull,0x8080000000ull,0xffffff8080000000ull,0xffffffff80000000ull,0x8001fffeull,0x8000080000000ull,0x4080000000ull};u64 a=bad[R(11)];
   if(k==37){li(27,a);u32 n=1+R(3);for(u32 i=0;i<n;i++){u32 q=R(4);if(q==0)w(I(R(2)?0:8,27,R(7),rd(),3));else if(q==1)w(S(R(2)?0:8,rs(),27,R(4)));else if(q==2&&(F&F_AMO))w((R(2)?0:2)<<27|27<<15|3<<12|rd()<<7|0x2f);else simple();if(R(2))w(S(off(3),rs(),8,3));} return;}
   li(27,a);u32 q=pc;w(0x17|3<<7);w(I(12,3,0,3,0x13));w(I(0,27,0,R(2)?1:0,0x67));(void)q;return;}
  simple(); } };
// writes the random program of seed s, its trap handlers and its data into the model's memory
static void program(ISS&iss,Gen&g,int s){ typedef Gen G;
  auto handler=[&](u32 at,bool M){u32 X=M?0x300:0x100;g.pc=at;g.w(G::I(-32,2,0,2,0x13));g.w(G::S(0,5,2,3));g.w(G::S(8,6,2,3));g.w(G::C(X+0x42,0,2,5));u32 b1=g.pc;g.w(0);
   g.w(G::I(-1,5,0,6,0x13));u32 b2=g.pc;g.w(0); // cause 1: continue at x3
   g.w(G::I(-8,5,0,6,0x13));g.w(G::I(4,6,3,6,0x13));u32 b3=g.pc;g.w(0);if(M){g.li32(6,0x1800);g.w(G::C(0x300,6,2,0));}else{g.w(G::I(0x100,0,0,6,0x13));g.w(G::C(0x100,6,2,0));}u32 e=g.pc;g.pc=b3;g.w(G::Bt(e-b3,6,0,0));g.pc=e;
   g.w(G::C(X+0x41,0,2,6));g.w(G::I(0,6,5,5,3));g.w(G::I(3,5,7,5,0x13));g.w(G::I(2,6,0,6,0x13));g.w(G::I(-3,5,0,5,0x13));g.w(G::Bt(8,5,0,1));g.w(G::I(2,6,0,6,0x13));g.w(G::C(X+0x41,6,1,0));u32 j=g.pc;g.w(0);
   e=g.pc;g.pc=b2;g.w(G::Bt(e-b2,6,0,0));g.pc=e;g.w(G::C(X+0x41,3,1,0));u32 j2=g.pc;g.w(0);
   e=g.pc;g.pc=b1;g.w(G::Bt(e-b1,5,0,4));g.pc=e;g.w(M?G::C(0x344,0,1,0):G::C(0x144,2,7,0)); // interrupt: drop software bits
   e=g.pc;g.pc=j;g.w(G::Jt(e-j,0));g.pc=j2;g.w(G::Jt(e-j2,0));g.pc=e;g.w(G::I(0,2,3,5,3));g.w(G::I(8,2,3,6,3));g.w(G::I(32,2,0,2,0x13));g.w(M?0x30200073:0x10200073);};
  handler(0x10000,true);handler(0x11000,false);for(int i=1;i<16;i++){g.pc=0x10100+4*i;g.w(G::Jt(-0x100-4*i,0));g.pc=0x11100+4*i;g.w(G::Jt(-0x100-4*i,0));}g.pc=0x10100;g.w(G::Jt(-0x100,0));g.pc=0x11100;g.w(G::Jt(-0x100,0));
  g.pc=0;g.li(5,B+(s&1?0x10101:0x10000));g.w(G::C(0x305,5,1,0));g.li(5,B+(s&2?0x11101:0x11000));g.w(G::C(0x105,5,1,0));g.li(5,MIE);g.w(G::C(0x304,5,1,0));
  static const u64 sp[]={0,1,~0ull,1ull<<63,0x7fffffffffffffffull,0x80000000ull,0xffffffff80000000ull,0x7fffffffull,0xffffffffull,2,3,0xfffffffffffffffeull};
  for(int r=1;r<32;r++)g.li(r,r==2?B+0x1F000:r==8?B+0x18000+8*g.R(64):r==9?B+0x18000+g.R(400):g.R(2)?g.g():g.R(2)?sp[g.R(12)]:g.g()>>g.R(64));
  u32 loop=g.pc,end=3000+g.R(14000);while(g.pc<end)g.block();g.w(0x100f);g.w(G::Jt((s32)loop-(s32)g.pc,0)); for(u32 a=0x18000;a<0x18400;a++)iss.m[a]=g.g();
}
int main(int argc,char**argv){ int s0=atoi(argv[1]),cnt=atoi(argv[2]),N=atoi(argv[3]);F=strtoul(argv[4],0,0); u64 tot=0,cyc=0,traps=0,irqs=0,low=0,memcmps=0,hist[2][16]={{0}}; VerilatedContext ctx;
 for(int s=s0;s<s0+cnt;s++){ static ISS iss;new(&iss)ISS();memset(iss.m,0,MS);memset(iss.x,0,sizeof iss.x);iss.rsv=false;Gen g;g.g.seed(s);g.m=iss.m;typedef Gen G;
  program(iss,g,s);
  Vdut t{&ctx};auto*rt=t.rootp;for(u32 a=0;a<MS;a+=8)rt->dut__DOT__m__DOT__mem[a/8]=iss.rb(B+a,8);
  std::mt19937 q(s*7+1);t.rst=1;t.mtip=t.msip=t.meip=t.seip=0;t.wait_i=t.wait_d=0;t.time_i=0;int n=0,idle=0,hold[4]={0},rec[16]={0},stall=0,run=0;bool pq=false;int pc_=0;u64 pe=0;u64 hp[16];u32 hi[16];int hn=0;int wm=q()%4;
  auto fail=[&](const char*w){printf("MISMATCH(%s) seed %d after %d: dut retire v=%d pc=%lx in=%08x x%d=%lx we=%d | trap v=%d irq=%d cause=%d epc=%lx tval=%lx\n   model pc=%lx priv=%d x%d=%lx we=%d mstatus=%lx mcause=%lx mtval=%lx mepc=%lx scause=%lx stval=%lx\n",w,s,n,t.rv,(u64)t.rpc,t.rin,t.rrd,(u64)t.rval,t.rwe,t.tv,t.tirq,t.tca,(u64)t.tepc,(u64)t.ttv,iss.pc,iss.pr,iss.rd,iss.val,iss.we,iss.mst,iss.mca,iss.mtv,iss.mepc,iss.sca,iss.stv);for(int k=12;k>0;k--)if(hn>=k)printf("   %lx %08x\n",hp[(hn-k)&15],hi[(hn-k)&15]);};
  auto exec=[&]{hp[hn&15]=iss.pc;hi[hn&15]=ISS::in(iss.pc)&&ISS::in(iss.pc+3)?iss.rb(iss.pc,4):0;hn++;if(iss.pr<3)low++;iss.step();};
  for(u64 c=0;n<N;c++){ t.clk=1;t.eval();t.clk=0;if(c==4)t.rst=0;t.time_i=c/7;
   if(F&F_WAITI)t.wait_i=wm==0?0:wm==1?q()%2:wm==2?q()%8==0:(q()%5!=0); if(F&F_WAITD)t.wait_d=wm==0?q()%3==0:wm==3?0:q()%(1+wm*2)!=0;
   if((F&F_IRQ)&&c>300){for(int k=0;k<4;k++){if(hold[k])hold[k]--;else if(q()%900==0)hold[k]=1+q()%80;}t.mtip=hold[0]>0;t.msip=hold[1]>0;t.meip=hold[2]>0;t.seip=hold[3]>0;}
   t.eval();if(c<5)continue;cyc++;
   int ln[4]={7,3,11,9};bool lv[4]={(bool)t.mtip,(bool)t.msip,(bool)t.meip,(bool)t.seip};
   bool act=false;
   if(t.rv){act=true;run=0;iss.nd=t.rval;u64 p=iss.pc;exec();n++;tot++;
     if(iss.trapped){fail("retired an instruction that must trap");return 1;} if(p!=t.rpc){fail("pc");return 1;} if((bool)t.rwe!=iss.we||(iss.we&&(t.rrd!=iss.rd||t.rval!=iss.val))){fail("register");return 1;}
     if(iss.st!=(bool)t.sv){fail("store presence");return 1;} if(iss.st){u64 mk=0,dv=0;u32 be=0;for(int k=0;k<iss.sn;k++){int l=(iss.sa+k)&7;be|=1u<<l;mk|=255ull<<(8*l);dv|=(iss.sd>>(8*k)&255)<<(8*l);}if(t.sa!=(iss.sa&0x7fffffffffull)||t.sb!=be||(t.sd&mk)!=dv){fail("store data");return 1;}}
     if(iss.isfi){memcmps++;for(u32 a=0;a<MS;a+=8)if(rt->dut__DOT__m__DOT__mem[a/8]!=iss.rb(B+a,8)){printf("memory %lx dut %lx model %lx\n",B+a,(u64)rt->dut__DOT__m__DOT__mem[a/8],iss.rb(B+a,8));fail("memory");return 1;}}
     bool pend=false;for(int k=0;k<4;k++)if(lv[k]&&iss.irq_ok(ln[k]))pend=true;for(int k:{1,5,9})if((iss.sw>>k&1)&&iss.irq_ok(k))pend=true;stall=pend?stall+1:0;if(stall>48){fail("pending interrupt not taken");return 1;} }
   if(pq){act=true;pq=false;stall=0; if(!iss.irq_ok(pc_)||(!rec[pc_]&&!(iss.sw>>pc_&1))){fail("interrupt not allowed");return 1;}if(iss.pc!=pe){fail("interrupt return address");return 1;}iss.trap(true,pc_,0,iss.pc);irqs++;hist[1][pc_]++;}
   if(t.tv&&t.tirq){pq=true;pc_=t.tca;pe=t.tepc;act=true;}
   else if(t.tv){act=true;stall=0;if(++run>200){fail("trap loop");return 1;}u64 p=iss.pc;exec();traps++;if(!iss.trapped||p!=t.tepc){fail("unexpected trap");return 1;}u64 ca=iss.pr==1?iss.sca:iss.mca,tv=iss.pr==1?iss.stv:iss.mtv;if(ca!=t.tca||tv!=t.ttv){fail("cause or tval");return 1;}hist[0][ca&15]++;}
   for(int k=0;k<4;k++){if(lv[k])rec[ln[k]]=8;else if(rec[ln[k]])rec[ln[k]]--;}
   if(act)idle=0;else if(++idle>2000){fail("hang");return 1;} } }
 printf("OK seeds %d..%d: %lu instructions (%lu below M), %lu cycles, %lu traps, %lu interrupts, %lu memory compares\n  traps by cause:",s0,s0+cnt-1,tot,low,cyc,traps,irqs,memcmps);for(int i=0;i<16;i++)printf(" %lu",hist[0][i]);printf("\n  interrupts by cause:");for(int i=0;i<16;i++)printf(" %lu",hist[1][i]);printf("\n");return 0; }
