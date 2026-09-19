#include <stdint.h>
#define SBI_PUTCHAR 1
#define SBI_SHUTDOWN 8
static inline long sbi_call(long fid,long a0){register long r0 __asm__("a0")=a0;register long r7 __asm__("a7")=fid;__asm__ volatile("ecall":"+r"(r0):"r"(r7):"memory");return r0;}
static void putch(char c){sbi_call(SBI_PUTCHAR,(unsigned char)c);}
static void puts_(const char*s){while(*s)putch(*s++);}
#define csr_write(c,v) __asm__ volatile("csrw " #c ", %0"::"r"(v))
#define csr_read(c) ({uint64_t v;__asm__ volatile("csrr %0, " #c:"=r"(v));v;})
void kmain(void){
  puts_("MIN: hello\n");
  puts_("MIN: storing to DRAM 0x80004000...\n");
  volatile uint64_t*p=(volatile uint64_t*)0x80004000UL;
  *p=0xdeadbeef;
  puts_("MIN: DRAM store OK, readback=");
  uint64_t v=*p;
  putch((v==0xdeadbeef)?'Y':'N'); putch('\n');
  puts_("MIN: enabling paging...\n");
  uint64_t*root=(uint64_t*)0x80004000UL;
  uint64_t*l1=(uint64_t*)0x80005000UL;
  for(int i=0;i<512;i++){root[i]=0;l1[i]=0;}
  root[0]=((0x80005000UL>>12)<<10)|1;
  l1[0]=((0UL>>12)<<10)|0xCF; // V R W X A D
  l1[128]=((0x10000000UL>>12)<<10)|0xC7;
  csr_write(satp,(8UL<<60)|(0x80004000UL>>12));
  __asm__ volatile("sfence.vma zero,zero");
  puts_("MIN: paging ON, satp readback works if this prints\n");
  puts_("MIN: shutdown\n");
  sbi_call(SBI_SHUTDOWN,0);
  for(;;);
}
