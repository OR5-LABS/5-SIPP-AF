// Bench of af2_fpu.
//   tb_fpu tf <function> <rm> <variant> [kill]   vectors of testfloat_gen on stdin
//        variant: fma only, 0..3 = MADD MSUB NMSUB NMADD (signs adjusted so that the expected result holds)
//        kill: before one operation in eight, another one is started and killed after 0..34 cycles
//   tb_fpu misc <count>                          boxing, class, min/max, sgnj, moves, kill, back-to-back
//   FAULT=1 flips one result bit in every 1000th operation (the bench must then fail)
#include "Vaf2_fpu.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <string>
#include <map>
typedef uint64_t u64; typedef uint32_t u32;
enum { ADD,SUB,MUL,MADD,MSUB,NMSUB,NMADD,DIV,SQRT,MIN,MAX,EQ,LT,LE,CLASS,SGNJ,SGNJN,SGNJX,
       TO_W,TO_WU,TO_L,TO_LU,FROM_W,FROM_WU,FROM_L,FROM_LU,CVT_FF,MV_X,MV_F,NOPS };
static Vaf2_fpu *d; static u64 fails, ops, kills, opno; static int lmin=999,lmax; static bool fault;
static std::map<int,u64> hist;
static u64 rs=0x9E3779B97F4A7C15ull; static u64 rnd(){ rs^=rs<<13; rs^=rs>>7; rs^=rs<<17; return rs; }
static void tick(){ d->clk=0; d->eval(); d->clk=1; d->eval(); }
static void put(int op,int fmt,int rm,u64 a,u64 b,u64 c){ d->op=op; d->fmt=fmt; d->rm=rm; d->a=a; d->b=b; d->c=c; }
static void scramble(){ put(rnd()%NOPS,rnd()&1,rnd()%5,rnd(),rnd(),rnd()); }
static void bad(const char*m){ fails++; if(fails<=10) printf("  FAIL %s\n",m); }
// one operation; called with the previous `done` still high, so all starts are back to back
static void run(int op,int fmt,int rm,u64 a,u64 b,u64 c,u64&r,int&f){
  if(d->busy) bad("busy before start");
  put(op,fmt,rm,a,b,c); d->start=1; tick(); d->start=0; int n=1;
  while(!d->done){ if(!d->busy){ bad("idle without done"); break; } scramble(); tick(); if(++n>60){ bad("timeout"); break; } }
  r=d->result; f=d->flags; ops++; hist[n]++; if(n<lmin)lmin=n; if(n>lmax)lmax=n;
  if(fault && ++opno%1000==0) r^=1;
}
static void killed(){
  scramble(); d->start=1; int n=rnd()%35;
  if(n==0){ d->kill=1; tick(); d->kill=0; d->start=0; }           // start and kill together: ignored
  else { tick(); d->start=0; int i=1; while(i<n && d->busy){ tick(); i++; } d->kill=1; tick(); d->kill=0; }
  kills++;
  if(d->busy) bad("busy after kill");
  if(d->done) bad("done after kill");
  if(rnd()&1){ for(int i=0;i<3;i++){ tick(); if(d->done||d->busy) bad("activity after kill"); } }
}
static u64 box(u32 x){ return 0xffffffff00000000ull|x; }
static u64 sx(u64 x){ return (u64)(int64_t)(int32_t)(u32)x; }

static int tf(const char*fn,int rm,int var,bool kl){
  std::string s(fn); int op=-1, fmt=0, nop=2; char ka='f', kr='f'; int sa=0; // sa: source is D
  bool d64 = s.compare(0,3,"f64")==0; fmt=d64; sa=d64;
  auto has=[&](const char*x){ return s.find(x)!=std::string::npos; };
  if(has("_to_")){ nop=1; std::string from=s.substr(0,s.find("_to_")), to=s.substr(s.find("_to_")+4);
    if(from[0]=='f'&&to[0]=='f'){ op=CVT_FF; fmt=to=="f64"; }
    else if(from[0]=='f'){ kr=to[0]=='i'||to[0]=='u'?'i':'?'; op= to=="i32"?TO_W:to=="ui32"?TO_WU:to=="i64"?TO_L:TO_LU; }
    else { ka='i'; fmt=to=="f64"; op= from=="i32"?FROM_W:from=="ui32"?FROM_WU:from=="i64"?FROM_L:FROM_LU; } }
  else if(has("mulAdd")){ op=MADD+var; nop=3; } else if(has("add")) op=ADD; else if(has("sub")) op=SUB;
  else if(has("mul")) op=MUL; else if(has("div")) op=DIV; else if(has("sqrt")){ op=SQRT; nop=1; }
  else if(has("_eq")){ op=EQ; kr='b'; } else if(has("_le")){ op=LE; kr='b'; } else if(has("_lt")){ op=LT; kr='b'; }
  if(op<0){ printf("unknown %s\n",fn); return 2; }
  char line[256]; u64 v[5];
  while(fgets(line,sizeof line,stdin)){
    char*p=line; for(int i=0;i<nop+2;i++) v[i]=strtoull(p,&p,16);
    u64 x[3]={rnd(),rnd(),rnd()};
    for(int i=0;i<nop;i++) x[i]= ka=='i' ? ((op==FROM_W||op==FROM_WU)? ((rnd()<<32)|(u32)v[i]) : v[i]) : (sa? v[i]: box(v[i]));
    u64 sg=sa?1ull<<63:1ull<<31;
    if(op==MSUB||op==NMADD) x[2]^=sg;
    if(op==NMSUB||op==NMADD) x[0]^=sg;
    u64 er=v[nop]; int ef=v[nop+1];
    if(kr=='f'){ if(!fmt) er=box(er); } else if(kr=='i'&&(op==TO_W||op==TO_WU)) er=sx(er);
    if(kl && !(rnd()&7)) killed();
    u64 r; int f; run(op,fmt,rm,x[0],x[1],x[2],r,f);
    if(r!=er||f!=ef){ fails++; if(fails<=5) printf("  FAIL %s rm%d var%d a=%016lx b=%016lx c=%016lx got %016lx/%02x want %016lx/%02x\n",fn,rm,var,x[0],x[1],x[2],r,f,er,ef); }
  }
  printf("%-14s rm%d v%d vectors %9lu failures %lu kills %lu latency",fn,rm,var,ops,fails,kills);
  for(auto&h:hist) printf(" %d:%lu",h.first,h.second);
  printf("\n"); return ops==0 || fails;
}

// ---- model of the operations TestFloat does not cover ------------------------------
struct F { bool s,nan,snan,inf,zero,sub; };
static F cls(u64 x,int D){ F f; u64 m=D? x&0xfffffffffffffull : x&0x7fffff; int e=D? (x>>52)&0x7ff : (x>>23)&0xff; int em=D?0x7ff:0xff;
  f.s=D? x>>63 : (x>>31)&1; f.nan=e==em&&m; f.snan=f.nan&&!((m>>(D?51:22))&1); f.inf=e==em&&!m; f.zero=!e&&!m; f.sub=!e&&m; return f; }
static double val(u64 x,int D){ if(D){ double y; memcpy(&y,&x,8); return y; } float y; u32 z=x; memcpy(&y,&z,4); return y; }
static u64 pick(int D){
  static const u64 dv[]={0,1,0xfffffffffffffull,0x10000000000000ull,0x3ff0000000000000ull,0x3ff0000000000001ull,0x7fefffffffffffffull,0x7ff0000000000000ull,0x7ff0000000000001ull,0x7ff8000000000000ull,0x7fffffffffffffffull,0x4000000000000000ull};
  static const u64 sv[]={0,1,0x7fffff,0x800000,0x3f800000,0x3f800001,0x7f7fffff,0x7f800000,0x7f800001,0x7fc00000,0x7fffffff,0x40000000};
  u64 r=rnd(); if(D) return (r&3)? dv[(r>>8)%12]|((r>>40)&1)<<63 : rnd();
  u32 s=(r&3)? sv[(r>>8)%12]|((r>>40)&1)<<31 : rnd(); return box(s);
}
static int misc(long cnt){
  u64 boxn=0, n_k=0; 
  for(long i=0;i<cnt;i++){
    int D=rnd()&1; static const int L[]={MIN,MAX,CLASS,SGNJ,SGNJN,SGNJX,MV_X,MV_F,EQ,LT,LE}; int op=L[rnd()%11];
    u64 a=pick(D), b=pick(D); if(!(rnd()&7)) b=a;
    if(!D && !(rnd()&3)) a=(rnd()&~(1ull<<(32+rnd()%32)));        // not NaN-boxed
    if(!D && !(rnd()&7)) b=(rnd()&~(1ull<<(32+rnd()%32)));
    bool ab=D||(a>>32)==0xffffffffu, bb=D||(b>>32)==0xffffffffu; if(!ab||!bb) boxn++;
    u64 ua=D?a:(ab?(u32)a:0x7fc00000), ub=D?b:(bb?(u32)b:0x7fc00000), sg=D?1ull<<63:1ull<<31, can=D?0x7ff8000000000000ull:0x7fc00000;
    F x=cls(ua,D), y=cls(ub,D); double p=val(ua,D), q=val(ub,D); u64 e=0; int f=0; bool fr=true;
    switch(op){
      case MIN: case MAX: { f=(x.snan||y.snan)?16:0;
        if(x.nan&&y.nan) e=can; else if(x.nan) e=ub; else if(y.nan) e=ua;
        else { bool less= p<q || (p==q && x.s && !y.s); e=(op==MIN)==less? ua:ub; } break; }
      case CLASS: fr=false; e= x.snan?1<<8: x.nan?1<<9: x.inf?(x.s?1:1<<7): x.zero?(x.s?1<<3:1<<4): x.sub?(x.s?1<<2:1<<5):(x.s?1<<1:1<<6); break;
      case SGNJ: e=(ua&~sg)|(ub&sg); break; case SGNJN: e=(ua&~sg)|(~ub&sg); break; case SGNJX: e=ua^(ub&sg); break;
      case MV_X: fr=false; e=D?a:sx(a); break; case MV_F: e=D?a:(u32)a; break;
      case EQ: fr=false; e=p==q; f=(x.snan||y.snan)?16:0; break;
      case LT: fr=false; e=p<q; f=(x.nan||y.nan)?16:0; break;
      case LE: fr=false; e=p<=q; f=(x.nan||y.nan)?16:0; break; }
    if(fr&&!D) e=box(e);
    if(!(rnd()&15)) killed();
    u64 r; int g; run(op,D,rnd()%5,a,b,rnd(),r,g);
    if(r!=e||g!=f){ fails++; if(fails<=10) printf("  FAIL op%d D%d a=%016lx b=%016lx got %016lx/%02x want %016lx/%02x\n",op,D,a,b,r,g,e,f); }
    // an improperly boxed operand of any S operation acts as the canonical NaN
    if(!(i&3)){ static const int S[]={ADD,SUB,MUL,MADD,MSUB,NMSUB,NMADD,DIV,SQRT,TO_W,TO_WU,TO_L,TO_LU,CVT_FF}; int o=S[rnd()%14]; int fm=o==CVT_FF?1:0;
      u64 z[3]={pick(0),pick(0),pick(0)}, w[3]; int k=(o==SQRT||o>=TO_W)?0:(o>=MADD&&o<=NMADD)?rnd()%3:rnd()%2;
      memcpy(w,z,sizeof z); z[k]=rnd()&~(1ull<<(32+rnd()%32)); w[k]=box(0x7fc00000); int m=rnd()%5; u64 r2; int g2;
      run(o,fm,m,z[0],z[1],z[2],r,g); run(o,fm,m,w[0],w[1],w[2],r2,g2); boxn++;
      u64 want= o==TO_W?0x7fffffff: o==TO_WU||o==TO_LU?~0ull: o==TO_L?0x7fffffffffffffffull: o==CVT_FF?0x7ff8000000000000ull: box(0x7fc00000);
      if(r!=want||r!=r2||g!=g2) bad("boxing"); }
  }
  printf("misc           operations %lu unboxed %lu failures %lu kills %lu\n",ops,boxn,fails,kills); return fails!=0;
}
int main(int c,char**v){
  fault=getenv("FAULT"); d=new Vaf2_fpu; d->rst=1; d->start=0; d->kill=0; put(0,0,0,0,0,0); tick(); tick(); d->rst=0;
  if(c>=5&&!strcmp(v[1],"tf")) return tf(v[2],atoi(v[3]),atoi(v[4]),c>5);
  if(c>=3&&!strcmp(v[1],"misc")) return misc(atol(v[2]));
  return 2;
}
