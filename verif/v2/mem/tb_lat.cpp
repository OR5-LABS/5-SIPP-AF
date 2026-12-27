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
    u64 s0=now; int n=0; t->dm_op=0; t->dm_size=3; for(int i=0;i<64;i++){ t->dm_req=1; t->dm_va=B+0x21040+8*(i&7); tick(); n+=t->dm_valid; } t->dm_req=0; printf("  64 loads back to back: %lu cycles, %d answers\n",now-s0,n); delete t; }
}
