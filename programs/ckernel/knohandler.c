#include <stdint.h>
#define SBI_PUTCHAR 1
#define SBI_SHUTDOWN 8
static inline long sbi_call(long fid,long a0){register long r0 __asm__("a0")=a0;register long r7 __asm__("a7")=fid;__asm__ volatile("ecall":"+r"(r0):"r"(r7):"memory");return r0;}
static void putch(char c){sbi_call(SBI_PUTCHAR,(unsigned char)c);}
static void puts_(const char*s){while(*s)putch(*s++);}
#define csr_write(c,v) __asm__ volatile("csrw " #c ", %0"::"r"(v))
static void puthex(uint64_t v){puts_("0x");for(int i=60;i>=0;i-=4){unsigned n=(v>>i)&0xF;putch(n<10?'0'+n:'a'+n-10);}}
extern void _strap(void);
extern volatile int g_ticked;
void kmain(void){
  puts_("NH: kmain up\n");
  uint64_t*root=(uint64_t*)0x80004000UL;
  uint64_t*l1=(uint64_t*)0x80005000UL;
  for(int i=0;i<512;i++){root[i]=0;l1[i]=0;}
  root[0]=((0x80005000UL>>12)<<10)|1;
  root[2]=((0x80000000UL>>12)<<10)|0xCF;   // 1GB DRAM leaf
  l1[0]=((0UL>>12)<<10)|0xCF;
  l1[128]=((0x10000000UL>>12)<<10)|0xC7;
  csr_write(satp,(8UL<<60)|(0x80004000UL>>12));
  __asm__ volatile("sfence.vma zero,zero");
  puts_("NH: paging ON\n");
  volatile uint64_t arr[8];
  for(int i=0;i<8;i++) arr[i]=i*i;
  uint64_t s=0; for(int i=0;i<8;i++) s+=arr[i];
  puts_("NH: stack sum="); puthex(s); putch('\n');
  csr_write(stvec,(uint64_t)_strap);
  puts_("NH: stvec installed\n");

  // Arm the S-timer to fire well after we reach the spin loop.
  uint64_t now; __asm__ volatile("csrr %0, time":"=r"(now));
  uint64_t target = now + 2000;
  __asm__ volatile("csrw 0x14D, %0"::"r"(target));   // stimecmp
  __asm__ volatile("csrs sie, %0"::"r"((uint64_t)(1UL<<5)));      // STIE
  __asm__ volatile("csrs sstatus, %0"::"r"((uint64_t)(1UL<<1)));  // SIE
  puts_("NH: timer armed, spinning...\n");
  while(!g_ticked){ }
  puts_("NH: woke, g_ticked set by C handler\n");

  puts_("NH: shutdown\n");
  sbi_call(SBI_SHUTDOWN,0);
  for(;;);
}
volatile int g_ticked=0;
uint64_t c_trap(uint64_t scause,uint64_t sepc,uint64_t stval){
  (void)stval;(void)scause;
  __asm__ volatile("csrw 0x14D, %0"::"r"((uint64_t)0x7fffffffffffffffUL)); // stimecmp far
  __asm__ volatile("csrc sie, %0"::"r"((uint64_t)(1UL<<5)));               // clear STIE
  g_ticked=1;
  return sepc;
}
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
 "  sret\n");
