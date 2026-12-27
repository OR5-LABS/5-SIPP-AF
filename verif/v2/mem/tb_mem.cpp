// tb_mem.cpp - random test of af2_mem_top against an independent reference model.
// The model has byte memory, the Sv39 rules, PMP and the reservation, all written from the
// privileged specification and the interface contract, not from the RTL. Every data access is
// checked in the cycle of dm_valid; every fetch in the cycle of if_valid; uncached accesses must
// reach the bus exactly once; at the end the memory behind the bus must equal the model.
//   tb_mem [seed] [cycles] [-v]
#include "Vaf2_mem_top.h"
#include "Vaf2_mem_top___024root.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <set>
#include <string>
#include <vector>
typedef uint64_t u64; typedef uint32_t u32; typedef uint8_t u8;
#define R(x) t->rootp->af2_mem_top__DOT__##x

static u64 rs; static u64 rnd64(){ rs ^= rs<<13; rs ^= rs>>7; rs ^= rs<<17; return rs*0x2545F4914F6CDD1DULL; }
static u32 rn(u32 n){ return (rnd64()>>32)%n; }
static bool pc(int p){ return rn(1000) < (u32)p; }          // probability in 1/1000

static Vaf2_mem_top *t; static u64 cyc; static bool verbose;
static std::map<std::string,u64> cov;
static void context();
[[noreturn]] static void fail(const std::string &m){ printf("FAIL cycle %lu: %s\n", cyc, m.c_str()); context(); exit(1); }
static std::string hx(u64 v){ char b[32]; snprintf(b,32,"%lx",v); return b; }

// ---- memory map --------------------------------------------------------------------------------
static const u64 RAM=0x80000000ULL, RAMSZ=0x200000, DEV=0x10000000ULL, DEVSZ=0x4000, PTB=0x80010000ULL, DATA=0x80100000ULL;
static const int NDP=24;
struct Mem { std::vector<u8> ram, dev; Mem():ram(RAMSZ),dev(DEVSZ){}
  u8 *p(u64 a){ if(a>=RAM && a<RAM+RAMSZ) return &ram[a-RAM]; if(a>=DEV && a<DEV+DEVSZ) return &dev[a-DEV]; return nullptr; }
  u64 rd(u64 a,int n){ u64 v=0; for(int i=0;i<n;i++) v|=(u64)*p(a+i)<<(8*i); return v; } };
static Mem ref, bus;                                          // model, memory behind the DUT

// ---- PMP model: byte addresses, lowest matching entry ----------------------------------------------
struct Pmp { u8 cfg[8]; u64 addr[8]; } pmp;
static bool pmp_ok(u64 pa, int prv, int need){                // need: 1 r, 2 w, 4 x
  for(int i=0;i<8;i++){ int A=(pmp.cfg[i]>>3)&3; __uint128_t lo,hi;
    if(A==0) continue;
    if(A==1){ lo = i ? (__uint128_t)(pmp.addr[i-1]>>10)<<12 : 0; hi=(__uint128_t)(pmp.addr[i]>>10)<<12; }
    else { u64 a=pmp.addr[i]|0x1ff; int k=0; while(k<54 && (a>>k&1)) k++; __uint128_t sz=(__uint128_t)1<<(k+3); lo=((__uint128_t)a<<2) & ~(sz-1); hi=lo+sz; }
    if((__uint128_t)pa>=lo && (__uint128_t)pa<hi){ if(prv==3 && !(pmp.cfg[i]&0x80)) return true; return (pmp.cfg[i]&need)==need; } }
  return prv==3; }

// ---- translation model ------------------------------------------------------------------------------
static u64 satp; static int ipriv=3, dpriv=3; static bool sum_, mxr_;
struct Tr { int fault; u64 pa; int lvl; const char *why; };
static Tr xlate(u64 va, bool sign, int prv, int kind /*1 r,2 w,4 x*/, bool amo){
  u64 pa; int lvl=-1; int need = kind | ((kind==2 && amo)?1:0);
  if((satp>>60)==8 && prv!=3){
    if(((va>>38)&1)!=sign) return {1,0,-1,"noncanonical"};
    u64 a=(satp&0xFFFFFFFFFFFULL)<<12, pte=0; int i=2;
    for(;;){ u64 pa_pte=a+((va>>(12+9*i))&511)*8;
      if(pa_pte<RAM || pa_pte>0xFFFFFFFFULL) return {2,0,i,"walk_pma"};
      if(!pmp_ok(pa_pte,1,1)) return {2,0,i,"walk_pmp"};
      if(!ref.p(pa_pte)) return {2,0,i,"walk_buserr"};
      pte=ref.rd(pa_pte,8);
      if(!(pte&1) || ((pte&6)==4)) return {1,0,i,"pte_invalid"};
      if(pte>>54) return {1,0,i,"pte_reserved"};
      if(pte&0xA) break;
      if(pte&0xD0) return {1,0,i,"pte_nonleaf_dau"};
      if(--i<0) return {1,0,0,"pte_nonleaf_l0"};
      a=((pte>>10)&0xFFFFFFFFFFFULL)<<12; }
    u64 ppn=(pte>>10)&0xFFFFFFFFFFFULL;
    if(ppn & ((1ULL<<(9*i))-1)) return {1,0,i,"superpage_misaligned"};
    bool r=pte&2,w=pte&4,x=pte&8,u=pte&16,A=pte&64,D=pte&128;
    if(prv==0 && !u) return {1,0,i,"perm_u"};
    if(prv==1 && u && (kind==4 || !sum_)) return {1,0,i,"perm_sum"};
    if(kind==4 && !x) return {1,0,i,"perm_x"};
    if(kind==2 && !w) return {1,0,i,"perm_w"};
    if(kind==1 && !(r || (mxr_ && x))) return {1,0,i,"perm_r"};
    if(!A) return {1,0,i,"a_clear"};
    if(kind==2 && !D) return {1,0,i,"d_clear"};
    u64 m=(1ULL<<(12+9*i))-1; pa=((ppn<<12)&~m)|(va&m); lvl=i;
  } else { if(sign) return {2,0,-1,"bare_high"}; pa=va; }
  if(pa>>32) return {2,pa,lvl,"pa_high"};
  if(!pmp_ok(pa,prv,need)) return {2,pa,lvl,"pmp"};
  return {0,pa,lvl,"ok"};
}

// ---- AXI slave --------------------------------------------------------------------------------------
struct Rb { u64 a; int len, burst, size, beat; int wait; bool act; } rq[2];
struct Dev { bool wr; u64 a; int size; u64 d; int strb; };
static std::deque<Dev> devlog_; static std::set<u64> dreads;
static bool aw_have; static u64 aw_a; static int aw_len, aw_size, w_beat, b_wait=-1; static bool b_err_;
struct Wb { u64 d; int s; bool l; }; static std::deque<Wb> wq;
static int lat=5, bp=0; static int rsel=-1;                      // latency, back-pressure (1/1000)
static void rphase(){ lat = pc(500)?0 : pc(500)?rn(8) : rn(60); bp = pc(400)?0 : rn(700); }
struct Chan { bool v; u64 a,b; } p_ar, p_aw, p_w;               // stability checks
static u64 readbeat(Rb &q,bool &err){ u64 a;
  if(q.burst==2){ u64 base=q.a&~63ULL; a=base|((q.a+8*q.beat)&63); } else a=q.a&~7ULL;
  if(!bus.p(a)){ err=true; return rnd64(); } err=false; return bus.rd(a,8); }
static void axi_drive(){
  t->m_arready = !pc(bp); t->m_awready = !aw_have && !pc(bp); t->m_wready = wq.size()<16 && !pc(bp);
  if(rsel<0){ int f=rn(2); for(int k=0;k<2;k++){ int i=(f+k)&1; if(rq[i].act && rq[i].wait<=0 && !pc(bp)){ rsel=i; break; } } }
  t->m_rvalid = rsel>=0;
  if(rsel>=0){ bool e; t->m_rdata=readbeat(rq[rsel],e); t->m_rresp=e?2:0; t->m_rid=rsel; t->m_rlast=rq[rsel].beat==rq[rsel].len; }
  else { t->m_rdata=rnd64(); t->m_rid=rn(2); t->m_rresp=rn(4); }
  t->m_bvalid = b_wait==0; t->m_bresp = b_err_?2:0; }
static void axi_edge(){                                         // uses the values before the clock edge
  if(p_ar.v && !(t->m_arvalid && p_ar.a==t->m_araddr && p_ar.b==(u64)(t->m_arid|t->m_arlen<<1))) fail("AR not stable");
  if(p_aw.v && !(t->m_awvalid && p_aw.a==t->m_awaddr)) fail("AW not stable");
  if(p_w.v && !(t->m_wvalid && p_w.a==t->m_wdata && p_w.b==t->m_wstrb)) fail("W not stable");
  p_ar={t->m_arvalid&&!t->m_arready,t->m_araddr,(u64)(t->m_arid|t->m_arlen<<1)};
  p_aw={t->m_awvalid&&!t->m_awready,t->m_awaddr,0}; p_w={t->m_wvalid&&!t->m_wready,t->m_wdata,t->m_wstrb};
  for(auto &q:rq) if(q.act && q.wait>0) q.wait--;
  if(t->m_rvalid && t->m_rready){ Rb &q=rq[t->m_rid]; if(q.beat==q.len) q.act=false; q.beat++; rsel=-1; }
  if(t->m_arvalid && t->m_arready){ Rb &q=rq[t->m_arid]; if(q.act) fail("second read outstanding on one id");
    q={t->m_araddr,t->m_arlen,t->m_arburst,t->m_arsize,0,lat?(int)rn(lat+1):0,true};
    bool line=t->m_arlen==7;
    if(line && (t->m_arburst!=2 || t->m_arsize!=3 || (t->m_araddr&7) || t->m_araddr<RAM)) fail("bad line read");
    if(!line && (t->m_arlen!=0 || t->m_araddr>=RAM || (t->m_araddr&((1<<t->m_arsize)-1)))) fail("bad single read");
    if(!line && t->m_arid) devlog_.push_back({false,t->m_araddr,(int)t->m_arsize,0,0});
    if(line && t->m_arid) dreads.insert(t->m_araddr>>6);
    cov[line?(t->m_arid?"axi_refill_d":"axi_refill_i"):(t->m_arid?"axi_uncached_load":"axi_uncached_fetch")]++; }
  if(b_wait==0 && t->m_bready) b_wait=-1; else if(b_wait>0) b_wait--;
  if(t->m_awvalid && t->m_awready){ aw_have=true; aw_a=t->m_awaddr; aw_len=t->m_awlen; aw_size=t->m_awsize; w_beat=0; }
  if(t->m_wvalid && t->m_wready) wq.push_back({t->m_wdata,t->m_wstrb,(bool)t->m_wlast});
  while(aw_have && !wq.empty()){ Wb w=wq.front(); wq.pop_front(); u64 a=(aw_a&~7ULL)+8*w_beat; bool last=w_beat==aw_len;
    if(w.l!=last) fail("WLAST wrong");
    if(aw_len==0){ devlog_.push_back({true,aw_a,aw_size,w.d,w.s}); cov["axi_uncached_store"]++; if(aw_a>=RAM) fail("bad single write"); }
    b_err_=!bus.p(a);
    if(aw_len==7 && b_err_) fail("write-back outside memory "+hx(a));
    if(!b_err_) for(int i=0;i<8;i++) if(w.s>>i&1) *bus.p(a+i)=w.d>>(8*i);
    w_beat++; if(last){ aw_have=false; b_wait=lat?(int)rn(lat+1):0; if(aw_len==7) cov["axi_writeback"]++; } } }

// ---- address spaces ------------------------------------------------------------------------------------
struct Ent { u64 va; int lvl; bool glob; u64 pte[3]; };           // pte: address of the leaf PTE per space
static std::vector<Ent> ents; static u64 root[3]; static u64 pt_next=PTB; static int cur_as;
static void both(u64 a,u64 v){ for(int i=0;i<8;i++) *ref.p(a+i)=*bus.p(a+i)=v>>(8*i); }
static u64 rnd_pte(int lvl,bool glob){
  u64 ppn; int k=rn(100);
  if(lvl==0) ppn = k<80 ? (DATA>>12)+rn(NDP) : k<88 ? (DEV>>12)+rn(4) : k<91 ? 0x90000+rn(4) : k<93 ? 0x20000 : k<95 ? 0x100000+rn(9) : (DATA>>12)+rn(NDP);
  else ppn = k<85 ? 0x80000 : k<90 ? (lvl==1?0x90000:0x80000) : k<94 ? 0x80000|(1u<<rn(lvl==1?9:18)) : k<97 ? 0x10000000 : 0x80000;
  u64 f=0xCF;                                                    // V R W X A D
  if(pc(250)) f&=~2ULL; if(pc(250)) f&=~4ULL; if(pc(250)) f&=~8ULL; if(pc(80)) f&=~0x40ULL; if(pc(120)) f&=~0x80ULL; if(pc(30)) f&=~1ULL;
  if(pc(500)) f|=0x10; if(glob) f|=0x20;
  u64 p=(ppn<<10)|f|((u64)rn(4)<<8); if(pc(20)) p|=1ULL<<(54+rn(10));
  return p; }
static u64 ptpage(){ u64 p=pt_next; pt_next+=4096; if(p>=DATA) fail("bench: table space"); return p; }
static u64 slot(u64 rt,u64 va,int lvl,bool &ok){                 // creates the tables on the way
  u64 a=rt; ok=true;
  for(int i=2;i>lvl;i--){ u64 e=a+((va>>(12+9*i))&511)*8, v=ref.rd(e,8);
    if(v==0){ u64 n=ptpage(); both(e,(n>>12)<<10|1); a=n; } else if((v&0xF)!=1){ ok=false; return 0; } else a=((v>>10)&0xFFFFFFFFFFFULL)<<12;
    if(a<PTB || a>=pt_next){ ok=false; return 0; } }
  u64 e=a+((va>>(12+9*lvl))&511)*8; if(ref.rd(e,8)!=0) ok=false; return e; }
static void build(){
  for(auto &r:root) r=ptpage();
  static const int v2[5]={0,2,3,256,511}, v1[3]={0,1,257};
  for(int n=0;n<60;n++){ Ent e; int k=rn(10); e.lvl = k<7?0:k<9?1:2; e.glob=pc(200);
    u64 a=(u64)v2[rn(5)]<<30; if(e.lvl<2) a|=(u64)v1[rn(3)]<<21; if(e.lvl<1) a|=(u64)rn(10)<<12; if(pc(100)&&e.lvl==0) a^=(1ULL<<rn(9))<<12;
    e.va=a; bool all=true; u64 g=rnd_pte(e.lvl,true); 
    u64 s[3]; for(int i=0;i<3;i++){ bool ok; s[i]=slot(root[i],a,e.lvl,ok); all&=ok; }
    if(!all) continue;
    for(int i=0;i<3;i++){ e.pte[i]=s[i]; both(s[i], e.glob?g:rnd_pte(e.lvl,false)); }
    ents.push_back(e); }
  // broken tables: pointers to a bus error, to uncached memory, beyond the address space, with A set, a loop at level 0
  static const u64 bad[6]={(0x90000ULL<<10)|1,(0x10000ULL<<10)|1,(0x180000ULL<<10)|1,(0x80010ULL<<10)|0x41,0x7,(0x90001ULL<<10)|1};
  for(int k=0;k<6;k++) for(int i=0;i<3;i++) both(root[i]+(100+k)*8, bad[k]);
  for(int i=0;i<3;i++){ bool ok; u64 e=slot(root[i],106ULL<<30,0,ok); both(e,(0x80100ULL<<10)|1); } }
static void rnd_pmp(){
  for(int i=0;i<8;i++){ pmp.cfg[i]=(rn(8)); if((pmp.cfg[i]&3)==2) pmp.cfg[i]|=1; if(pc(150)) pmp.cfg[i]|=0x80;
    int k=rn(10); u64 pg = pc(800)?(DATA>>12)+rn(NDP) : (PTB>>12)+rn(16);
    if(k<4){ pmp.addr[i]=rnd64()>>20; }                                               // off
    else if(k<7){ int sz=rn(4); pmp.addr[i]=((pg<<10)&~((1ULL<<(sz+10))-1))|((1ULL<<(sz+9))-1); if(pc(500)) pmp.addr[i]&=~0x1ffULL,pmp.addr[i]|=rn(512); pmp.cfg[i]|=0x18; }
    else { pmp.addr[i]=(pg<<10)|rn(1024); pmp.cfg[i]|=0x08; if(i && !(pmp.cfg[i-1]>>3&3)) pmp.addr[i-1]=((pg-rn(5))<<10)|rn(1024); } }
  if(pc(900)){ int k=rn(4); pmp.cfg[7]=0x1F|(rn(8)==0?0x80:0); pmp.addr[7]= k==0?(1ULL<<54)-1 : k==1?(1ULL<<34)-1 : k==2? ((0x80000000ULL>>2)|((1ULL<<28)-1)) : (1ULL<<31)-1; }
  if(pc(500)) for(int i=0;i<7;i++) pmp.cfg[i]&=~0x18; }

// ---- fetch model: a word may show any value it had since the last FENCE.I ----------------------------------
static std::map<u64,std::vector<u32>> hist;
static void store(u64 pa,int n,u64 v){ std::set<u64> ws; for(int i=0;i<n;i++) ws.insert((pa+i)>>2);
  for(u64 w:ws){ auto &h=hist[w]; if(h.empty()) h.push_back(ref.rd(w<<2,4)); }
  for(int i=0;i<n;i++) *ref.p(pa+i)=v>>(8*i);
  for(u64 w:ws) hist[w].push_back(ref.rd(w<<2,4)); }

// ---- data accesses ---------------------------------------------------------------------------------------
struct Op { int op, amo, size; u64 va; bool sign; u64 d; };        // d: right-aligned operand
static std::deque<Op> todo;
static bool resv; static u64 resv_a, resv_cyc; static std::map<u64,u64> lastw;   // line -> va page of the last store
static int hotidx[6], npg=NDP, nent=4, ent0=0;                 // size of the working set, changed at random
static u64 pick_va(bool &sign,bool data){
  u64 off = ((u64)hotidx[rn(6)]<<6)|rn(64); if(pc(100)) off=rn(4096);
  bool tr=(satp>>60)==8 && (data?dpriv:ipriv)!=3; u64 va;
  if(tr && !pc(20)){
    if(pc(15)) va=(u64)(100+rn(7))<<30|off;
    else { Ent &e=ents[(ent0+rn(nent))%ents.size()]; va=e.va+off; if(e.lvl) va+=(DATA-RAM)+((u64)rn(npg)<<12); }
    sign=(va>>38)&1; if(pc(8)) sign=!sign;
  } else { int k=rn(100); va = k<84 ? DATA+((u64)rn(npg)<<12) : k<90 ? DEV+((u64)rn(4)<<12) : k<92 ? 0x90000000ULL+((u64)rn(3)<<12) : k<93 ? 0x20000000ULL : k<94 ? 0x180000000ULL : k<97 ? PTB+((u64)rn(8)<<12) : DATA+((u64)rn(NDP)<<12);
    va+=off; sign=pc(5); }
  return va; }
static void fix(Op &o){                                           // the core never sends line crossings or misaligned atomics
  int n=1<<o.size; if(o.op>=2 || !pc(120)) o.va&=~(u64)(n-1); if((o.va&63)+n>64) o.va&=~(u64)(n-1); }
static Op rnd_op(){
  static u64 lva; static bool lsg; Op o; int k=rn(100);
  o.op = k<48?0 : k<82?1 : k<86?2 : k<90?3 : 4; o.size = o.op>=2 ? 2+rn(2) : rn(4);
  static const int am[9]={1,0,4,12,8,16,20,24,28}; o.amo = o.op==4?am[rn(9)] : o.op==3?3 : o.op==2?2 : rn(32); o.d=rnd64(); if(pc(200)) o.d=(int64_t)(int)rn(3)-1;
  if(pc(300)){ o.va=(lva&~63ULL)|((pc(600)?(lva&56):rn(64)&56)|rn(8)); o.sign=lsg; } else o.va=pick_va(o.sign,true);
  // no random store may hit the page tables: they are only read here
  fix(o); lva=o.va; lsg=o.sign; return o; }
static bool hits_tables(const Op &o){ if(o.op==0||o.op==2) return false; Tr r=xlate(o.va,o.sign,dpriv,2,o.op==4); return !r.fault && r.pa>=PTB-0x10000 && r.pa<DATA; }
static void lrsc_script(){ bool s; u64 va=pick_va(s,true); Op a={2,2,2+(int)rn(2),va,s,0}; fix(a); todo.push_back(a);
  int n=rn(12); for(int i=0;i<n;i++){ Op l=rnd_op(); if(l.op==3||l.op==2) l.op=0; l.va=(l.va&~0xFC0ULL)|(va&0xFC0); fix(l); todo.push_back(l); }
  Op c=a; c.op=3; c.amo=3; c.d=rnd64(); if(pc(150)) c.va^=64; todo.push_back(c); }

static u64 sx32(u64 v){ return (int64_t)(int32_t)v; }
static u64 amo(int f,int sz,u64 m,u64 r){ if(sz==2){ m=sx32(m); r=sx32(r); } u64 v;
  switch(f){ case 1: v=r; break; case 0: v=m+r; break; case 4: v=m^r; break; case 8: v=m|r; break; case 12: v=m&r; break;
    case 16: v=(int64_t)m<(int64_t)r?m:r; break; case 20: v=(int64_t)m>(int64_t)r?m:r; break;
    case 24: v= sz==2 ? ((u32)m<(u32)r?m:r) : (m<r?m:r); break; default: v= sz==2 ? ((u32)m>(u32)r?m:r) : (m>r?m:r); }
  return v; }

// Permitted results of one access. The first is a walk of the current tables. Others exist in two cases:
//  - a global page: a translation cached through another address space that was in use since the last
//    flush may serve every ASID (privileged specification, G bit), even if PMP now denies this space's walk;
//  - fetches between a page-table write and the SFENCE.VMA that follows: the old entry may still be used.
static int used; static std::vector<std::pair<u64,u64>> oldpte;
static std::vector<Tr> results(u64 va,bool sign,int prv,int kind,bool am){
  std::vector<Tr> v; v.push_back(xlate(va,sign,prv,kind,am));
  auto add_old=[&]{ if(oldpte.empty()) return; std::vector<u64> now; for(auto &o:oldpte){ now.push_back(ref.rd(o.first,8)); for(int i=0;i<8;i++) *ref.p(o.first+i)=o.second>>(8*i); }
    v.push_back(xlate(va,sign,prv,kind,am)); for(size_t k=0;k<now.size();k++) for(int i=0;i<8;i++) *ref.p(oldpte[k].first+i)=now[k]>>(8*i); };
  add_old();
  if((satp>>60)==8 && prv!=3) for(auto &e:ents) if(e.glob && (va>>(12+9*e.lvl))==(e.va>>(12+9*e.lvl))){ u64 s0=satp;
    for(int a=0;a<3;a++) if(used>>a&1){ satp=(8ULL<<60)|(root[a]>>12); if((s0^satp)<<20){ v.push_back(xlate(va,sign,prv,kind,am)); add_old(); } } satp=s0; break; }
  return v; }

static u64 last_pmp, last_satp, last_sf;
static void context(){                                          // what is needed to judge a failure
  printf("  satp %lx ipriv %d dpriv %d sum %d mxr %d; last pmp write %lu, satp write %lu, sfence %lu\n",satp,ipriv,dpriv,sum_,mxr_,last_pmp,last_satp,last_sf);
  for(int i=0;i<8;i++) printf("  pmp%d cfg %02x addr %lx (byte %lx)\n",i,pmp.cfg[i],pmp.addr[i],pmp.addr[i]<<2);
  for(int d=0;d<2;d++){ u64 va = d?(R(u_d__DOT__q_va)):((u64)R(u_i__DOT__q_va)<<2);
    for(auto &e:ents) if((va>>(12+9*e.lvl))==(e.va>>(12+9*e.lvl))){ printf("  %s va %lx: entry lvl %d global %d\n",d?"D":"I",va,e.lvl,e.glob);
      u64 s0=satp; for(int a=0;a<3;a++){ satp=(8ULL<<60)|(root[a]>>12); Tr r=xlate(va,va>>38&1,d?dpriv:ipriv,d?1:4,false); printf("    space %d root %lx leaf pte @%lx = %lx: model fault %d (%s)\n",a,root[a],e.pte[a],ref.rd(e.pte[a],8),r.fault,r.why); } satp=s0; } } }

int main(int argc,char **argv){
  u64 seed = argc>1?strtoull(argv[1],0,0):1, maxc = argc>2?strtoull(argv[2],0,0):200000; verbose = argc>3;
  rs=seed*0x9E3779B97F4A7C15ULL+1; for(int i=0;i<10;i++) rnd64();
  Verilated::randReset(2); Verilated::randSeed(seed&0x7fffffff); t=new Vaf2_mem_top;
  for(size_t i=0;i<RAMSZ;i++) ref.ram[i]= (RAM+i<DATA)?0:rnd64(); for(auto &b:ref.dev) b=rnd64(); bus=ref;
  build(); for(auto &h:hotidx) h=rn(64); rnd_pmp();
  t->rst=1; t->clk=0; for(int i=0;i<4;i++){ t->clk=0; t->eval(); t->clk=1; t->eval(); }
  t->rst=0;
  bool d_out=false, d_first=false, i_out=false, i_chk=false; Op d{}; u64 iva=0; bool isg=false; u32 ihold=0; int ihf=0;
  u64 n_load=0,n_store=0,n_amo=0,n_lr=0,n_sc=0,n_fetch=0,n_kill=0,n_redir=0,n_state=0,n_fault=0,n_iflt=0, n_window=0;
  int cm=0; bool cm_f=false, window=false, finish=false; u64 d_start=0, stall=0, istall=0; std::deque<int> prevop; Op last{}; u64 last_done=0;
  std::vector<std::pair<u64,u64>> ptw;                          // page-table writes to do, then SFENCE.VMA
  int save_dp=3; bool upd=false; int p_req=900,p_ireq=900,p_kill=30,p_red=40;
  auto kindof=[&](const Op&o){ return (o.op==0||o.op==2)?1:2; };
  for(cyc=0;;cyc++){
    if(cyc%1000==0){ rphase(); if(pc(200)) for(auto &h:hotidx) h=rn(64); npg=1+rn(pc(500)?4:NDP); nent=1+rn(pc(600)?6:ents.size()); ent0=rn(ents.size()); p_req=pc(500)?1000:rn(1000)+1; p_ireq=pc(500)?1000:rn(1000)+1; p_kill=pc(400)?0:rn(150); p_red=pc(300)?0:rn(30); }
    t->clk=0; axi_drive();
    t->if_req=0; t->if_flush=0; t->dm_req=0; t->dm_kill=0; t->cm_req=0; t->pmp_upd=0; t->eval();
    // ---- data port: results ----
    bool can=!d_out; auto st=R(u_d__DOT__st); auto wst=R(u_w__DOT__s);
    if(d_out){
      int n=1<<d.size, lane=d.va&7; auto cand=results(d.va,d.sign,dpriv,kindof(d),d.op==4); Tr r=cand[0]; bool unc=false; for(auto &c:cand) unc|=!c.fault && c.pa<RAM;
      if(t->dm_valid && cand.size()>1){                         // take the permitted result that was seen, else keep the first
        auto fits=[&](const Tr&c){ bool u=!c.fault && c.pa<RAM; int f=c.fault; if(!f && u && (d.op>=2 || (c.pa&(n-1)))) f=2,u=false; if(!f && !ref.p(c.pa)) f=2; return f==(int)t->dm_fault && u==!devlog_.empty(); };
        if(!fits(r)) for(auto &c:cand) if(fits(c)){ r=c; cov["d_global_entry_of_other_space"]++; break; } }
      bool kill = !upd && pc((d_first||t->dm_valid)?p_kill:(p_kill+9)/10) && (d_first || !unc);
      if(t->dm_valid && !kill){
        int xf=r.fault; const char *why=r.why;
        if(!xf && r.pa<RAM && (d.op>=2 || (r.pa&(n-1)))) xf=2,why="pma_uncached";
        bool dev=!xf && r.pa<RAM;
        if(!xf && !ref.p(r.pa)) xf=2,why="bus_error";
        if(dev){ if(devlog_.size()!=1) fail("uncached access reached the bus "+std::to_string(devlog_.size())+" times, pa "+hx(r.pa)); Dev e=devlog_.front(); devlog_.pop_front();
          if(e.a!=r.pa || e.size!=d.size || e.wr!=(d.op==1)) fail("uncached access: wrong bus request");
          if(e.wr) for(int i=0;i<8;i++) if((e.strb>>i&1)!=(i>=lane&&i<lane+n)) fail("uncached store: strobes"); }
        if((int)t->dm_fault!=xf) fail("dm_fault "+std::to_string(t->dm_fault)+" expected "+std::to_string(xf)+" ("+why+") va "+hx(d.va)+" pa "+hx(r.pa)+" op "+std::to_string(d.op));
        if(xf){ n_fault++; cov[std::string("d_fault_")+why]++; }
        else {
          if(r.lvl>0) cov[r.lvl==1?"d_superpage_2M":"d_superpage_1G"]++;
          u64 got=0; for(int i=0;i<n;i++) got|=((t->dm_rdata>>(8*((lane+i)&7)))&0xff)<<(8*i);
          u64 cur=ref.rd(r.pa,n), msk=n==8?~0ULL:(1ULL<<(8*n))-1, ln=r.pa>>6;
          if(d.op!=1 && d.op!=3 && got!=cur) fail("load data "+hx(got)+" expected "+hx(cur)+" va "+hx(d.va)+" pa "+hx(r.pa)+" size "+std::to_string(n)+" op "+std::to_string(d.op));
          if(lane+n>8) cov[d.op?"store_cross_dw":"load_cross_dw"]++; else if(r.pa&(n-1)) cov["misaligned_in_dw"]++;
          auto lw=lastw.find(ln); if(lw!=lastw.end() && lw->second!=(d.va>>12)) cov[d.op==0?"alias_load_after_store":"alias_other"]++;
          if(d.op==0 && last.op==1 && last_done && (last.va>>6)==(d.va>>6)){ if(cyc-last_done==1) cov["load_1_after_store_same_line"]++; else if(cyc-last_done==2) cov["load_2_after_store_same_line"]++;
            if((last.va>>3)==(d.va>>3) && cyc-last_done<=2) cov["load_after_store_same_dword"]++; }
          if(!unc && d_first) cov["hit_first_cycle"]++;
          if(d.op==2){ resv=true; resv_a=ln; dreads.erase(ln); resv_cyc=cyc; n_lr++; }
          else if(d.op==3){ bool ok=resv && resv_a==ln; if(ok!=!t->dm_sc_fail) fail("SC result, va "+hx(d.va)); if(ok){ store(r.pa,n,d.d&msk); if(dreads.count(ln)) cov["sc_success_after_eviction"]++; cov["sc_success"]++; } else cov["sc_fail"]++; resv=false; n_sc++; }
          else if(d.op==4){ store(r.pa,n,amo(d.amo,d.size,cur,d.d)&msk); n_amo++; }
          else if(d.op==1){ store(r.pa,n,d.d&msk); n_store++; } else n_load++;
          if(d.op==1||d.op==4) lastw[ln]=d.va>>12;
        }
        last=d; last_done=xf?0:cyc; if(d.op==3 && !xf) last_done=0;
        d_out=false; can=true; stall=0;
      } else {
        if(t->dm_valid) cov["kill_with_valid"]++;
        if(kill){ t->dm_kill=1; n_kill++; can=t->dm_valid; d_out=false; stall=0;
          if(st==4||st==5||st==6) cov["kill_during_refill"]++; else if(R(u_d__DOT__q_walk)) cov["kill_during_walk"]++; else if(st==7) cov["kill_atomic_last_cycle"]++; else if(st==10) cov["kill_crossing_store_last_cycle"]++; else if(st==2) cov["kill_in_check_cycle"]++;
          if(unc) cov["kill_uncached"]++; }
        else if(++stall>5000) fail("data port hangs, state "+std::to_string(st)+" walker "+std::to_string(wst));
      }
      d_first=false;
    } else if(t->dm_valid) fail("dm_valid without an access");
    if(!d_out && !devlog_.empty()) fail("uncached access on the bus for a killed or finished access");

    // ---- instruction port: results ----
    if(i_out && t->if_valid){
      if(!i_chk){ i_chk=true; istall=0; ihold=t->if_rdata; ihf=t->if_fault;
        if(window) n_window++;
        auto cand=results(iva,isg,ipriv,4,false); int seen=-1; std::string msg;
        for(size_t k=0;k<cand.size() && seen<0;k++){ Tr r=cand[k]; int xf=r.fault; const char *why=r.why; if(!xf && !ref.p(r.pa&~3ULL)) xf=2,why="bus_error";
          bool ok=(int)t->if_fault==xf, oldv=false; u32 c=0; u64 w=r.pa>>2;
          if(ok && !xf){ c=ref.rd(w<<2,4); ok=t->if_rdata==c; auto h=hist.find(w); if(!ok && h!=hist.end()) for(u32 v:h->second) if(v==t->if_rdata){ ok=oldv=true; break; }
            // An uncached store that has reached the device but is not acknowledged yet: it can no longer be killed, and
            // fetches are not ordered against it without FENCE.I, so the new value is allowed too.
            if(!ok && !devlog_.empty() && devlog_.front().wr && (devlog_.front().a>>3)==(w>>1)){ const Dev &e=devlog_.front(); u32 n=c;
              for(int b=0;b<4;b++){ int l=(w&1)*4+b; if(e.strb>>l&1) n=(n&~(0xffu<<(8*b)))|((u32)(e.d>>(8*l)&0xff)<<(8*b)); }
              if(t->if_rdata==n){ ok=true; cov["fetch_sees_store_on_bus"]++; } } }
          if(!ok){ if(k==0) msg="if_fault "+std::to_string(t->if_fault)+" expected "+std::to_string(xf)+" ("+why+") data "+hx(t->if_rdata)+" expected "+hx(c)+" va "+hx(iva)+" pa "+hx(r.pa); continue; }
          seen=k; if(k) cov[window?"i_other_result_in_window":"i_global_entry_of_other_space"]++; if(oldv) cov["fetch_old_before_fence_i"]++;
          if(xf){ n_iflt++; cov[std::string("i_fault_")+why]++; } else { if(r.lvl>0) cov["i_superpage"]++; n_fetch++; } }
        if(seen<0) fail("fetch: "+msg); }
      else { if(t->if_rdata!=ihold && !ihf) fail("if_rdata not held"); if((int)t->if_fault!=ihf) fail("if_fault not held"); cov["fetch_held"]++; }
    } else if(i_out){ if(i_chk) fail("if_valid not held"); if(++istall>5000) fail("instruction port hangs"); }
    else if(t->if_valid) fail("if_valid without an access");

    // ---- state changes: only with an idle data port ----
    bool redirect=false;
    if(cm==1 && t->cm_done){ cm=0; window=false; oldpte.clear(); if(t->rootp->cm_sfence) used=0; redirect=true; if(cm_f){ hist.clear(); cov["fence_i"]++; if(finish) break; } else cov["sfence_vma"]++; stall=0; last_sf=cyc; }
    else if(cm==1 && ++stall>20000) fail("cm_done missing");
    bool quiet=!d_out && can && cm==0 && !t->dm_kill;
    if(cyc>=maxc && quiet && !upd && ptw.empty()){ finish=true; cm=1; cm_f=true; window=true; t->cm_req=1; t->cm_fencei=1; t->cm_sfence=0; can=false; }
    else if(quiet && upd && ptw.empty()){ cm=1; cm_f=pc(100); t->cm_req=1; t->cm_fencei=cm_f; t->cm_sfence=1; t->cm_use_va=rn(2); t->cm_use_asid=rn(2); t->cm_va=rnd64()&0x7fffffffffULL; t->cm_asid=rn(3); dpriv=save_dp; upd=false; can=false; cov["pte_update_sfence"]++; }
    else if(quiet && !upd && pc(12)){ n_state++; int k=rn(100);
      if(k<20){ cm=1; cm_f=true; window=true; t->cm_req=1; t->cm_fencei=1; t->cm_sfence=rn(2); can=false; if(wst) cov["cm_during_walk"]++; }
      else if(k<26){ cm=1; cm_f=false; t->cm_req=1; t->cm_fencei=0; t->cm_sfence=1; can=false; if(wst) cov["cm_during_walk"]++; }
      else if(k<45){ upd=true; window=true; save_dp=dpriv; dpriv=3; Ent &e=ents[rn(ents.size())]; if(e.glob){ u64 v=rnd_pte(e.lvl,true); for(int i=0;i<3;i++) ptw.push_back({e.pte[i],v}); } else ptw.push_back({e.pte[rn(3)],rnd_pte(e.lvl,false)});
        for(auto &w:ptw) if(xlate(w.first,false,3,2,false).fault){ ptw.clear(); break; } todo.clear();
        for(auto &w:ptw) oldpte.push_back({w.first,ref.rd(w.first,8)}); }
      else if(k<70){ int a=rn(3); u64 old=satp; satp = pc(150)?((u64)rn(65536)<<44):(8ULL<<60)|((u64)(a*0x1235+1)<<44)|(root[a]>>12); cov["satp_write"]++; last_satp=cyc; if(wst) cov["satp_during_walk"]++; (void)old; redirect=true; todo.clear(); }
      else if(k<90){ static const int pv[8]={0,0,0,1,1,1,1,3}; ipriv=pv[rn(8)]; dpriv=pc(800)?ipriv:pv[rn(8)]; sum_=rn(2); mxr_=rn(2); redirect=true; cov["priv_change"]++; todo.clear(); }
      else { rnd_pmp(); t->pmp_upd=1; used=0; redirect=true; cov["pmp_write"]++; last_pmp=cyc; if(wst) cov["pmp_during_walk"]++; todo.clear(); } }
    if(cm) can=false;
    if((satp>>60)==8) for(int a=0;a<3;a++) if((satp&0xFFFFFFFFFFFULL)==root[a]>>12) used|=1<<a;
    t->satp=satp; t->if_priv=ipriv; t->dm_priv=dpriv; t->sum=sum_; t->mxr=mxr_;
    for(int i=0;i<8;i++) ((u8*)&t->pmpcfg)[i]=pmp.cfg[i];
    { u32 *w=(u32*)&t->pmpaddr[0]; memset(w,0,56); for(int i=0;i<8;i++) for(int b=0;b<54;b++) if(pmp.addr[i]>>b&1) w[(i*54+b)>>5]|=1u<<((i*54+b)&31); }

    // ---- data port: next request ----
    t->dm_va=rnd64()&0x7fffffffffULL; t->dm_op=rn(8); t->dm_size=rn(4); t->dm_wdata=rnd64(); t->dm_be=rn(256); t->dm_sign=rn(2); t->dm_amo=rn(32);
    if(can && pc(p_req)){
      bool go=true;
      if(upd){ if(ptw.empty()) go=false; else { d={1,0,3,ptw.front().first,false,ptw.front().second}; ptw.erase(ptw.begin()); } }
      else { if(todo.empty() && pc(15)) lrsc_script(); if(!todo.empty()){ d=todo.front(); todo.pop_front(); } else d=rnd_op(); if(hits_tables(d)) d.op=0; }
      if(go){ int n=1<<d.size, lane=d.va&7; t->dm_req=1; t->dm_va=d.va; t->dm_sign=d.sign; t->dm_op=d.op; t->dm_amo=d.amo; t->dm_size=d.size; u64 w=rnd64(); u8 be=0;
        for(int i=0;i<n;i++){ int l=(lane+i)&7; w=(w&~(0xffULL<<(8*l)))|((d.d>>(8*i)&0xff)<<(8*l)); be|=1<<l; } t->dm_wdata=w; t->dm_be=be; d_out=true; d_first=true; d_start=cyc; }
    }
    // ---- instruction port: next request ----
    t->if_va=rnd64()&0x7fffffffffULL; t->if_sign=rn(2);
    bool seq=i_out && t->if_valid;
    if(redirect || !i_out || (seq && pc(p_ireq)) || (!seq && pc(p_red))){
      if(i_out && !seq){ n_redir++; int is=R(u_i__DOT__st); if(is==4||is==5) cov["redirect_during_refill"]++; else if(R(u_i__DOT__q_walk)) cov["redirect_during_walk"]++; }
      if(seq && !redirect && !pc(120)) iva=(iva+4)&0x7fffffffffULL; else { bool s; iva=pick_va(s,false); isg=s; }
      if(redirect || pc(20)){ if((((satp>>60)==8&&ipriv!=3)) && !pc(5)) isg=(iva>>38)&1; }
      t->if_req=1; t->if_flush=!seq; t->if_va=iva; t->if_sign=isg; i_out=true; i_chk=false; istall=0;
    }
    // ---- internal coverage ----
    static int st_p; bool ent=st!=st_p; st_p=st;
    if(wst){ if(st==5 && ent) cov["eviction_during_walk"]++; if(R(u_d__DOT__pt) && st==6 && ent) cov["refill_of_page_table"]++; if(t->pmp_upd||R(sf)) cov["flush_during_walk"]++; }
    if(wst==6 && R(u_w__DOT__p_done) && !R(u_w__DOT__p_uni)) cov["superpage_split_by_pmp"]++;
    if(R(u_d__DOT__fast)&&R(u_d__DOT__fhit)){ if(R(u_d__DOT__a0)) cov["forward_s0"]++; if(R(u_d__DOT__a1)) cov["forward_s1"]++; } if(R(u_d__DOT__look)&&R(u_d__DOT__fconf)) cov["forward_conflict"]++;
    if(R(u_d__DOT__fast)) cov["d_virtual_tag_hit"]++; if(R(u_i__DOT__fast)) cov["i_virtual_tag_hit"]++; if(R(u_d__DOT__chk)&&!R(u_d__DOT__pt)&&R(u_d__DOT__chit)) cov["d_physical_tag_hit"]++; if(!R(u_d__DOT__u_vt__DOT__on)) cov["virtual_tags_clearing"]++;
    t->eval(); axi_edge(); t->clk=1; t->eval();
  }
  for(size_t i=0;i<RAMSZ;i++) if(ref.ram[i]!=bus.ram[i]) fail("final memory differs at "+hx(RAM+i));
  for(size_t i=0;i<DEVSZ;i++) if(ref.dev[i]!=bus.dev[i]) fail("final device memory differs at "+hx(DEV+i));
  printf("PASS seed %lu cycles %lu load %lu store %lu amo %lu lr %lu sc %lu dfault %lu fetch %lu ifault %lu kill %lu redirect %lu state %lu inwindow %lu\n",
         seed,cyc,n_load,n_store,n_amo,n_lr,n_sc,n_fault,n_fetch,n_iflt,n_kill,n_redir,n_state,n_window);
  if(verbose) for(auto &e:ents) printf("ent %lx lvl %d g %d: %lx %lx %lx\n",e.va,e.lvl,e.glob,ref.rd(e.pte[0],8),ref.rd(e.pte[1],8),ref.rd(e.pte[2],8));
  if(verbose) printf("ents %zu\n", ents.size());
  for(auto &c:cov) printf("COV %s %lu\n", c.first.c_str(), c.second);
  return 0;
}
