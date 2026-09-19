#include <stdint.h>
#define SBI_PUTCHAR 1
#define SBI_SHUTDOWN 8
static inline long sbi_call(long fid,long a0){register long r0 __asm__("a0")=a0;register long r7 __asm__("a7")=fid;__asm__ volatile("ecall":"+r"(r0):"r"(r7):"memory");return r0;}
static void putch(char c){sbi_call(SBI_PUTCHAR,(unsigned char)c);}
static void puts_(const char*s){while(*s)putch(*s++);}
#define csr_read(c) ({uint64_t v;__asm__ volatile("csrr %0, " #c:"=r"(v));v;})
static void puthex(uint64_t v){puts_("0x");for(int i=60;i>=0;i-=4){unsigned n=(v>>i)&0xF;putch(n<10?'0'+n:'a'+n-10);}}
static void putdec(uint64_t v){char b[21];int i=20;b[i--]=0;if(!v)b[i--]='0';while(v){b[i--]='0'+(v%10);v/=10;}puts_(&b[i+1]);}
void kmain(void){
  puts_("K2: hello satp=");
  puthex(csr_read(satp));
  putch('\n');
  puts_("K2: putdec test = ");
  putdec(5050);
  putch('\n');
  puts_("K2: shutdown\n");
  sbi_call(SBI_SHUTDOWN,0);
  for(;;);
}
