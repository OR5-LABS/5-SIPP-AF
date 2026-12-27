// tb_lat.cpp - directed latency measurement of af2_mem_top. The bus answers a read with its first
// beat L cycles after the address handshake, then one beat per cycle; writes are always accepted.
// Latency 1 = valid in the first data cycle (no extra cycle for the core).   tb_lat [L ...]
#include "Vaf2_mem_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <vector>
typedef uint64_t u64;
static Vaf2_mem_top *t; static std::vector<u64> mem(1<<18); static int L; static u64 now;
struct Rd { bool on; u64 a; int len, beat, w; } r[2]; static int bw=-1; static u64 wa; static int wn; static bool aw;
static void tick(){
  t->clk=0; t->m_arready=1; t->m_awready=!aw; t->m_wready=1; int s=-1; for(int i=1;i>=0;i--) if(r[i].on && r[i].w<=0){ s=i; break; }
  t->m_rvalid=s>=0; if(s>=0){ Rd &q=r[s]; u64 a=q.len?((q.a&~63ULL)|((q.a+8*q.beat)&63)):(q.a&~7ULL); t->m_rid=s; t->m_rdata=mem[(a>>3)&0x3ffff]; t->m_rlast=q.beat==q.len; } t->m_rresp=0;
  t->m_bvalid=bw==0; t->eval();
  for(auto &q:r) if(q.on && q.w>0) q.w--;
  if(t->m_rvalid&&t->m_rready){ Rd &q=r[t->m_rid]; if(q.beat++==q.len) q.on=false; }
  if(t->m_arvalid) r[t->m_arid]={true,t->m_araddr,t->m_arlen,0,L-1};
  if(bw==0) bw=-1; else if(bw>0) bw--;
  if(t->m_awvalid&&t->m_awready){ aw=true; wa=t->m_awaddr; wn=0; }
  if(t->m_wvalid){ static std::vector<u64> d; d.push_back(t->m_wdata); if(t->m_wlast){ if(aw) for(auto v:d){ mem[(wa>>3)&0x3ffff]=v; wa+=8; } d.clear(); aw=false; bw=L; } }
  t->clk=1; t->eval(); now++; t->clk=0; t->eval(); }
static int dacc(u64 va,int op,int amo=0,int size=3){ t->dm_req=1; t->dm_va=va; t->dm_sign=0; t->dm_op=op; t->dm_amo=amo; t->dm_size=size; t->dm_be=0xff; t->dm_wdata=0; tick(); t->dm_req=0; int n=1; while(!t->dm_valid){ tick(); if(++n>5000){ puts("hang"); exit(1);} }
  if(t->dm_fault){ printf("unexpected fault %d\n",t->dm_fault); exit(1); } tick(); return n; }
static int fetch(u64 va){ t->if_req=1; t->if_va=va; t->if_flush=1; tick(); t->if_req=0; t->if_flush=0; int n=1; while(!t->if_valid){ tick(); if(++n>5000){ puts("hang"); exit(1);} }
  if(t->if_fault){ printf("unexpected fetch fault %d\n",t->if_fault); exit(1); } return n; }
static void idle(int n){ while(n--) tick(); }
int main(int c,char **v){ std::vector<int> ls; for(int i=1;i<c;i++) ls.push_back(atoi(v[i])); if(ls.empty()) ls={1,10,20,30};
  for(int l:ls){ L=l; t=new Vaf2_mem_top; for(auto &q:r) q.on=false; bw=-1; aw=false;
    for(auto &x:mem) x=0; const u64 B=0x80000000ULL;        // Sv39: root 0x80010000, one table per level, 4 KB pages, identity
    mem[(0x10000+2*8)>>3]=(0x80011ULL<<10)|1; mem[0x11000>>3]=(0x80012ULL<<10)|1; for(int i=0;i<512;i++) mem[(0x12000>>3)+i]=((0x80000ULL+i)<<10)|0xCF;
    t->rst=1; idle(4); t->rst=0; t->if_priv=3; t->dm_priv=3; t->pmpaddr[0]=~0u; t->pmpaddr[1]=0x3fffff; t->pmpcfg=0x1f; t->satp=0; idle(80);
    printf("bus latency %d cycles\n",L);
    printf("  first access without translation (PMP check, refill): load %d, fetch %d\n",dacc(B+0x20000,0),fetch(B+0x20000)); idle(100);
    int m=dacc(B+0x21040,0); idle(60); int h=dacc(B+0x21040,0); printf("  load: hit %d, miss (clean victim) %d\n",h,m);
    m=dacc(B+0x21058,1); int sm=dacc(B+0x22040,1); idle(60); h=dacc(B+0x22040,1); printf("  store: hit %d, miss %d\n",h,sm); (void)m;
    int f1=fetch(B+0x21040); idle(60); int f2=fetch(B+0x21040); printf("  fetch: hit %d, miss %d\n",f2,f1);
    h=dacc(B+0x22040,4,0); int lr=dacc(B+0x22040,2,2), sc=dacc(B+0x22040,3,3); printf("  hit: AMO %d, LR %d, SC %d, load across a doubleword %d, store across a doubleword %d\n",h,lr,sc,dacc(B+0x22044,0),dacc(B+0x22044,1));
    for(int i=0;i<4;i++){ dacc(B+0x23080+i*0x1000,1); idle(60+2*L); } m=dacc(B+0x28080,0); idle(60+2*L); printf("  load miss, dirty victim: %d\n",m);
    int u1=dacc(0x10000000ULL,0,0,2); idle(20); u1=dacc(0x10000000ULL,0,0,2); int u2=dacc(0x10000000ULL,1,0,2); printf("  uncached: load %d, store %d\n",u1,u2); idle(100);
    t->satp=(8ULL<<60)|0x80010; t->if_priv=1; t->dm_priv=1;
    m=dacc(B+0x20000,0); idle(60); h=dacc(B+0x21040,0); idle(20); int f=fetch(B+0x20000); printf("  Sv39 TLB miss, data in the cache: page tables not cached %d, cached %d (load), %d (fetch)\n",m,h,f); idle(100);
    // Directed: a table of 4 KB pages is replaced by a 2 MB page and there is no SFENCE.VMA yet. Until then the old or
    // the new translation may be used, but never a mixture of both.
    { auto store=[&](u64 va,u64 d){ t->dm_req=1; t->dm_va=va; t->dm_op=1; t->dm_size=3; t->dm_be=0xff; t->dm_wdata=d; tick(); t->dm_req=0; while(!t->dm_valid) tick(); int f=t->dm_fault; tick(); return f; };
      auto load=[&](u64 va){ t->dm_req=1; t->dm_va=va; t->dm_op=0; t->dm_size=3; tick(); t->dm_req=0; while(!t->dm_valid) tick(); if(t->dm_fault){ puts("FAIL fault"); exit(1); } u64 d=t->dm_rdata; tick(); return d; };
      const u64 V=0xC0000000ULL, T1=B+0x14000, T2=B+0x15000; t->dm_priv=3;
      store(B+0x10000+3*8,((T1>>12)<<10)|1); store(T1,((T2>>12)<<10)|1); store(T2,((0x80043ULL)<<10)|0xCF); store(T2+8,((0x80044ULL)<<10)|0xCF);
      store(B+0x43000,0x111); store(B+0x44000,0x222); store(B,0x333); store(B+0x1000,0x444);
      t->cm_req=1; t->cm_sfence=1; t->cm_fencei=0; tick(); t->cm_req=0; while(!t->cm_done) tick(); tick(); t->dm_priv=1;
      if(load(V)!=0x111){ puts("FAIL old mapping"); exit(1); }
      t->dm_priv=3; store(T1,(0x80000ULL<<10)|0xCF); t->dm_priv=1;                                      // now a 2 MB page
      u64 y=load(V+0x1000), x=load(V); if((y!=0x222&&y!=0x444)||(x!=0x111&&x!=0x333)){ printf("FAIL mixed translation: %lx %lx\n",x,y); exit(1); }
      printf("  superpage replaces a table without SFENCE.VMA: ok (%lx %lx)\n",x,y);
      // Directed: a read-only page becomes a writable page elsewhere, again without SFENCE.VMA. The line of the old page is still
      // in the cache under the same virtual address; afterwards one of the two may answer, not both.
      const u64 V2=V+0x200000, T3=B+0x16000; t->dm_priv=3; store(T1+8,((T3>>12)<<10)|1); store(T3,(0x80045ULL<<10)|0x43); store(B+0x45140,0x555); store(B+0x46140,0x111);   // another set than the tables
      t->cm_req=1; tick(); t->cm_req=0; while(!t->cm_done) tick(); tick(); t->dm_priv=1;
      if(load(V2+0x140)!=0x555){ puts("FAIL read-only mapping"); exit(1); }
      t->dm_priv=3; store(T3,(0x80046ULL<<10)|0xCF); t->dm_priv=1;
      int k=0; while(store(V2+0x140,0x222)) if(++k>3){ puts("FAIL store keeps faulting"); exit(1); }
      idle(6); x=load(V2+0x140); if(x!=0x222&&x!=0x555){ printf("FAIL two lines answer: %lx\n",x); exit(1); }
      printf("  read-only page replaced without SFENCE.VMA: ok (%lx, %d faults before)\n",x,k); }
    // Directed checks of rare protections in the TLB and the virtual tags (found missing by bug injection).
    { auto store=[&](u64 va,u64 d){ t->dm_req=1; t->dm_va=va; t->dm_op=1; t->dm_size=3; t->dm_be=0xff; t->dm_wdata=d; tick(); t->dm_req=0; while(!t->dm_valid) tick(); int f=t->dm_fault; tick(); return f; };
      auto load=[&](u64 va){ t->dm_req=1; t->dm_va=va; t->dm_op=0; t->dm_size=3; tick(); t->dm_req=0; while(!t->dm_valid) tick(); if(t->dm_fault){ puts("FAIL fault"); exit(1); } u64 d=t->dm_rdata; tick(); return d; };
      auto fence=[&](bool fi){ t->cm_req=1; t->cm_sfence=1; t->cm_fencei=fi; tick(); t->cm_req=0; while(!t->cm_done) tick(); tick(); t->cm_fencei=0; };
      auto pte=[&](u64 a,u64 v){ t->dm_priv=3; store(a,v); t->dm_priv=1; };
      const u64 P=0xCF, T1=B+0x14000, T4=B+0x17000, V4=0xC0400000ULL; auto leaf=[&](u64 pa){ return ((pa>>12)<<10)|P; };
      // (a) two TLB entries for one address: page 3 of a table, then the table becomes a 2 MB page. Old 0x80044000, new 0x80003000.
      t->dm_priv=3; store(T4+3*8,leaf(B+0x44000)); store(T4+4*8,leaf(B+0x45000)); store(T1+2*8,((T4>>12)<<10)|1);
      store(B+0x44180,0xa1); store(B+0x03180,0xa2); store(B+0x47180,0xbad); store(B+0x441c0,0xa3); store(B+0x031c0,0xa4); store(B+0x471c0,0xbad); t->dm_priv=1; fence(false);
      if(load(V4+0x3180)!=0xa1){ puts("FAIL (a) old mapping"); exit(1); }
      pte(T1+2*8,leaf(B)); load(V4+0x4200);                       // fills the 2 MB entry; the 4 KB entry of page 3 is still there
      u64 x=load(V4+0x31c0); if(x!=0xa3&&x!=0xa4){ printf("FAIL two TLB entries mixed: %lx\n",x); exit(1); }
      printf("  two TLB entries for one address: ok (%lx)\n",x);
      // (b) a virtual tag that is as old as the generation counter is long, used while the tags are being cleared (set 63 is last)
      pte(T1+2*8,((T4>>12)<<10)|1); fence(false); t->dm_priv=3; store(B+0x44fc0,0xb1); store(B+0x45fc0,0xb2); t->dm_priv=1; int bad=0;
      for(int k=0;k<9;k++){ pte(T4+3*8,leaf(B+0x44000)); fence(false); if(load(V4+0x3fc0)!=0xb1||load(V4+0x3fc0)!=0xb1) bad|=1;
        pte(T4+3*8,leaf(B+0x45000)); for(int i=0;i<8;i++) fence(false); if(load(V4+0x3fc0)!=0xb2) bad|=2; }
      if(bad){ printf("FAIL old virtual tag used after 8 fences: %d\n",bad); exit(1); } puts("  virtual tags after 8 fences: ok");
      // (c) a fetch lookup in the same cycle as the flush of SFENCE.VMA must not leave a tag with the old translation
      t->dm_priv=3; store(B+0x44240,0xc1); store(B+0x45240,0xc2); store(B+0x44280,0xc5); store(B+0x45280,0xc6); t->dm_priv=1; fence(true); int hitc=0;
      for(int d=0;d<14;d++){ pte(T4+3*8,leaf(B+0x44000)); fence(false); idle(150);
        if(fetch(V4+0x3240)) {} if((t->if_rdata&0xff)!=0xc1){ puts("FAIL (c) old mapping"); exit(1); } fetch(V4+0x3280); idle(60);
        pte(T4+3*8,leaf(B+0x45000)); idle(60); u64 sp=t->satp; t->satp=sp^(1ULL<<44); idle(2); t->satp=sp; idle(3);   // tags dropped, TLB kept
        for(int c=0;c<40;c++){ t->cm_req=(c==8); t->cm_sfence=1; t->cm_fencei=0; t->if_req=(c==d); t->if_flush=(c==d); t->if_va=V4+0x3240; if(t->cm_done) hitc++; tick(); }
        t->cm_req=0; t->if_req=0; t->if_flush=0; idle(100); fetch(V4+0x3240); if((t->if_rdata&0xff)!=0xc2){ printf("FAIL fetch uses the old translation after SFENCE.VMA (offset %d): %x\n",d,t->if_rdata); exit(1); } }
      if(hitc!=14){ printf("FAIL (c) bench: %d fences\n",hitc); exit(1); } puts("  fetch lookup during SFENCE.VMA: ok"); }
    dacc(B+0x21040,0); u64 s0=now; int n=0; t->dm_op=0; t->dm_size=3; for(int i=0;i<64;i++){ t->dm_req=1; t->dm_va=B+0x21040+8*(i&7); tick(); n+=t->dm_valid; } t->dm_req=0; printf("  64 loads back to back: %lu cycles, %d answers\n",now-s0,n); delete t; }
}
