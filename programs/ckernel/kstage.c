// kstage.c — staged C supervisor built on the PROVEN kmin paging path, adding
// an S-mode trap handler + a real supervisor timer interrupt, one piece at a
// time.  Tested on Verilator (2-state, the real sim target).
#include <stdint.h>
#define SBI_PUTCHAR 1
#define SBI_SET_TIMER 2
#define SBI_SHUTDOWN 8
static inline long sbi_call(long fid,long a0){register long r0 __asm__("a0")=a0;register long r7 __asm__("a7")=fid;__asm__ volatile("ecall":"+r"(r0):"r"(r7):"memory");return r0;}
static void putch(char c){sbi_call(SBI_PUTCHAR,(unsigned char)c);}
static void puts_(const char*s){while(*s)putch(*s++);}
#define csr_write(c,v) __asm__ volatile("csrw " #c ", %0"::"r"(v))
#define csr_read(c) ({uint64_t v;__asm__ volatile("csrr %0, " #c:"=r"(v));v;})
#define csr_set(c,v) __asm__ volatile("csrs " #c ", %0"::"r"(v))
#define csr_clear(c,v) __asm__ volatile("csrc " #c ", %0"::"r"(v))
static void puthex(uint64_t v){puts_("0x");for(int i=60;i>=0;i-=4){unsigned n=(v>>i)&0xF;putch(n<10?'0'+n:'a'+n-10);}}
static void write_stimecmp(uint64_t v){__asm__ volatile("csrw 0x14D, %0"::"r"(v));}

extern void _strap(void);
volatile int g_ticked = 0;

// c_trap: returns resume PC.
uint64_t c_trap(uint64_t scause, uint64_t sepc, uint64_t stval){
  (void)stval;
  if(scause==0x8000000000000005UL){          // S-timer interrupt
    write_stimecmp(0x7fffffffffffffffUL);      // push Sstc compare far out FIRST
    csr_clear(sie,(1UL<<5));                    // disable STIE
    g_ticked=1;
    // No console I/O here: keep the handler short so nothing re-arms the timer.
    return sepc;
  }
  puts_("\n[C] other trap scause="); puthex(scause); puts_(" sepc="); puthex(sepc);
  puts_(" stval="); puthex(stval); putch('\n');
  sbi_call(SBI_SHUTDOWN,0);
  return sepc;
}

void kmain(void){
  puts_("STAGE: kmain up (C runtime)\n");

  // ---- Sv39 paging (proven kmin path) ----
  uint64_t*root=(uint64_t*)0x80004000UL;
  uint64_t*l1  =(uint64_t*)0x80005000UL;
  for(int i=0;i<512;i++){root[i]=0;l1[i]=0;}
  root[0]=((0x80005000UL>>12)<<10)|1;                 // L2[0]->L1 (low code + UART)
  // DRAM: map VA 0x80000000..0xBFFFFFFF as a single 1 GB L2 gigapage leaf
  // (vpn2 = 2), identity RWXAD.  Covers the stack + page tables in one PTE.
  root[2]=((0x80000000UL>>12)<<10)|0xCF;              // L2[2] = 1GB leaf -> PA 0x80000000
  l1[0]  =((0UL>>12)<<10)|0xCF;                        // VA 0..2M -> PA 0 RWXAD (code)
  l1[128]=((0x10000000UL>>12)<<10)|0xC7;              // UART RW AD
  csr_write(satp,(8UL<<60)|(0x80004000UL>>12));
  __asm__ volatile("sfence.vma zero,zero");
  puts_("STAGE: paging ON\n");

  // ---- trap vector ----
  csr_write(stvec,(uint64_t)_strap);
  puts_("STAGE: stvec installed = "); puthex((uint64_t)_strap); putch('\n');

  // ---- post-paging stack exercise (no timer yet) ----
  volatile uint64_t arr[8];
  for(int i=0;i<8;i++) arr[i]=i*i;           // stack stores after paging
  uint64_t s=0; for(int i=0;i<8;i++) s+=arr[i];
  puts_("STAGE: post-paging stack sum(0..7^2)="); puthex(s); putch('\n');

  puts_("STAGE: shutdown\n");
  sbi_call(SBI_SHUTDOWN,0);
  for(;;) __asm__ volatile("wfi");
}

// trap shim
__asm__(
 ".section .text\n.align 4\n.globl _strap\n_strap:\n"
 "  addi sp,sp,-256\n"
 "  sd ra,0(sp)\n  sd t0,8(sp)\n  sd t1,16(sp)\n  sd t2,24(sp)\n"
 "  sd a0,32(sp)\n  sd a1,40(sp)\n  sd a2,48(sp)\n  sd a3,56(sp)\n"
 "  sd a4,64(sp)\n  sd a5,72(sp)\n  sd a6,80(sp)\n  sd a7,88(sp)\n"
 "  sd t3,96(sp)\n  sd t4,104(sp)\n  sd t5,112(sp)\n  sd t6,120(sp)\n"
 "  csrr a0,scause\n  csrr a1,sepc\n  csrr a2,stval\n"
 "  call c_trap\n"
 "  csrw sepc,a0\n"
 "  ld ra,0(sp)\n  ld t0,8(sp)\n  ld t1,16(sp)\n  ld t2,24(sp)\n"
 "  ld a0,32(sp)\n  ld a1,40(sp)\n  ld a2,48(sp)\n  ld a3,56(sp)\n"
 "  ld a4,64(sp)\n  ld a5,72(sp)\n  ld a6,80(sp)\n  ld a7,88(sp)\n"
 "  ld t3,96(sp)\n  ld t4,104(sp)\n  ld t5,112(sp)\n  ld t6,120(sp)\n"
 "  addi sp,sp,256\n"
 "  sret\n"
);
