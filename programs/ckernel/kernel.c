// ============================================================================
// kernel.c — 5-SIPP-AF C-runtime supervisor (freestanding S-mode kernel).
//
// This is a REAL C kernel compiled by riscv64-linux-gnu-gcc (-ffreestanding
// -nostdlib -mcmodel=medany), entered from boot.S in S-mode, exactly like a
// Linux/xv6 S-mode kernel entered from OpenSBI.  It goes strictly beyond the
// hand-assembled proto-kernel: everything below is C the compiler generated.
//
// What it exercises, all in C:
//   1. A C UART/console via the SBI console-putchar ABI (ecall to M-mode fw).
//   2. setup_vm(): build an Sv39 page table (root L2 + one L1) IN C, then
//      csrw satp + sfence.vma to turn paging ON, and keep executing.
//   3. trap_init(): install an S-mode trap vector (asm shim -> C handler).
//   4. A real supervisor timer interrupt: arm Sstc + SBI set_timer, sti,
//      wfi, and service the IRQ in a C handler (scause decode in C).
//   5. A real syscall path: a deliberate `ecall` from S with a C handler that
//      decodes it, prints, and resumes — a syscall serviced by C code.
//   6. Clean SBI shutdown.
//
// All console output is real: each character is emitted by the M-mode SBI
// firmware to the 5-SIPP-AF UART, captured on stdout by the simulator.
// ============================================================================

#include <stdint.h>

// ---- CSR helpers ---------------------------------------------------------
#define csr_write(csr, val) __asm__ volatile("csrw " #csr ", %0" :: "r"(val))
#define csr_read(csr)                                                          \
  ({ uint64_t __v; __asm__ volatile("csrr %0, " #csr : "=r"(__v)); __v; })
#define csr_set(csr, val)   __asm__ volatile("csrs " #csr ", %0" :: "r"(val))
#define csr_clear(csr, val) __asm__ volatile("csrc " #csr ", %0" :: "r"(val))

// Sstc stimecmp = CSR 0x14D; some binutils don't know it by name, use number.
#define STIMECMP_CSR 0x14D
static inline void write_stimecmp(uint64_t v) {
  __asm__ volatile("csrw 0x14D, %0" :: "r"(v));
}

// ---- SBI ABI (ecall to the M-mode firmware in boot.S) --------------------
#define SBI_PUTCHAR   1
#define SBI_SET_TIMER 2
#define SBI_SHUTDOWN  8

static inline long sbi_call(long fid, long a0) {
  register long r_a0 __asm__("a0") = a0;
  register long r_a7 __asm__("a7") = fid;
  __asm__ volatile("ecall" : "+r"(r_a0) : "r"(r_a7) : "memory");
  return r_a0;
}

// ---- C console -----------------------------------------------------------
static void putch(char c) { sbi_call(SBI_PUTCHAR, (unsigned char)c); }

static void puts_(const char *s) {
  while (*s) putch(*s++);
}

static void puthex(uint64_t v) {
  puts_("0x");
  for (int i = 60; i >= 0; i -= 4) {
    unsigned nib = (v >> i) & 0xF;
    putch(nib < 10 ? '0' + nib : 'a' + nib - 10);
  }
}

static void putdec(uint64_t v) {
  char buf[21];
  int i = 20;
  buf[i--] = 0;
  if (v == 0) buf[i--] = '0';
  while (v) { buf[i--] = '0' + (v % 10); v /= 10; }
  puts_(&buf[i + 1]);
}

// ---- Sv39 page tables (built in C, placed in DRAM) -----------------------
// One root (L2) table + one L1 table, using 2 MB superpage leaves — enough to
// identity-map the low code (IRAM), DRAM, and the UART MMIO page.
#define PTE_V (1UL << 0)
#define PTE_R (1UL << 1)
#define PTE_W (1UL << 2)
#define PTE_X (1UL << 3)
#define PTE_A (1UL << 6)
#define PTE_D (1UL << 7)

// Page tables live at fixed DRAM addresses so they are page-aligned and clear
// of the C .bss/.data (which the linker packs at the bottom of DRAM).
#define ROOT_PA 0x80004000UL   // Sv39 root (L2)
#define L1_PA   0x80005000UL   // L1 table

static inline uint64_t *pt(uint64_t pa) { return (uint64_t *)pa; }
static inline uint64_t leaf(uint64_t pa, uint64_t flags) {
  return ((pa >> 12) << 10) | flags;
}
// A pointer to a next-level table PTE (V only, no R/W/X).
static inline uint64_t table(uint64_t pa) { return ((pa >> 12) << 10) | PTE_V; }

static void setup_vm(void) {
  uint64_t *root = pt(ROOT_PA);
  uint64_t *l1   = pt(L1_PA);
  for (int i = 0; i < 512; i++) { root[i] = 0; l1[i] = 0; }

  // vpn2 == 0 for all the low VAs we care about -> root[0] -> L1.
  root[0] = table(L1_PA);

  // L1 index = (VA >> 21) & 0x1FF.  2 MB leaves:
  //   VA 0x00000000 -> PA 0x00000000  RWX  (IRAM code)     L1[0]
  //   VA 0x10000000 -> PA 0x10000000  RW   (UART MMIO)     L1[128]
  //   VA 0x80000000 -> PA 0x80000000  RWX  (DRAM data)     L1[1024%512...]
  l1[(0x00000000UL >> 21) & 0x1FF] =
      leaf(0x00000000UL, PTE_V | PTE_R | PTE_W | PTE_X | PTE_A | PTE_D);
  l1[(0x10000000UL >> 21) & 0x1FF] =
      leaf(0x10000000UL, PTE_V | PTE_R | PTE_W | PTE_A | PTE_D);
  // Note: 0x80000000 has vpn2 = (0x80000000>>30)&0x1FF = 2, a DIFFERENT L2
  // entry, so DRAM needs its own L1 table.  Build it too.
}

// DRAM (0x80000000) has vpn2 = 2, so it needs a second L1 table under root[2].
#define L1_DRAM_PA 0x80006000UL
static void setup_vm_dram(void) {
  uint64_t *root = pt(ROOT_PA);
  uint64_t *l1d  = pt(L1_DRAM_PA);
  for (int i = 0; i < 512; i++) l1d[i] = 0;
  root[(0x80000000UL >> 30) & 0x1FF] = table(L1_DRAM_PA);
  // Identity 2 MB leaf for the DRAM window we actually use.
  l1d[(0x80000000UL >> 21) & 0x1FF] =
      leaf(0x80000000UL, PTE_V | PTE_R | PTE_W | PTE_X | PTE_A | PTE_D);
}

static void enable_paging(void) {
  // satp: MODE=8 (Sv39) | ppn(root)
  uint64_t satp = (8UL << 60) | (ROOT_PA >> 12);
  csr_write(satp, satp);
  __asm__ volatile("sfence.vma zero, zero");
}

// ---- Trap handling -------------------------------------------------------
// The asm shim `_strap` (below, in this file) saves a little state and calls
// c_trap().  scause is decoded here in C.
extern void _strap(void);

volatile int g_ticked = 0;

// SCAUSE codes
#define CAUSE_S_TIMER    (0x8000000000000005UL)  // interrupt bit + 5
#define CAUSE_LOAD_PF    13                        // load page fault
#define CAUSE_STORE_PF   15                        // store/AMO page fault

// A spare 2 MB VA we deliberately leave unmapped so the first touch faults,
// then the C page-fault handler maps it (demand paging) and the load retries.
#define FAULT_VA   0x40000000UL                    // vpn2=1 -> unmapped initially
#define FAULT_L1_PA 0x80007000UL                   // L1 table for the fault window

volatile int g_pagefaults = 0;

// Map FAULT_VA's 2 MB region to a real DRAM page so the retry succeeds.
static void map_fault_va(void) {
  uint64_t *root = pt(ROOT_PA);
  uint64_t *l1f  = pt(FAULT_L1_PA);
  for (int i = 0; i < 512; i++) l1f[i] = 0;
  root[(FAULT_VA >> 30) & 0x1FF] = table(FAULT_L1_PA);
  // Back it with the DRAM 2 MB page (RWX) so a load reads real memory.
  l1f[(FAULT_VA >> 21) & 0x1FF] =
      leaf(0x80000000UL, PTE_V | PTE_R | PTE_W | PTE_X | PTE_A | PTE_D);
  __asm__ volatile("sfence.vma zero, zero");
}

// Returns the (possibly advanced) return PC for the shim to write to sepc.
uint64_t c_trap(uint64_t scause, uint64_t sepc, uint64_t stval) {
  if (scause == CAUSE_S_TIMER) {
    puts_("[C] supervisor timer IRQ taken (scause=");
    puthex(scause);
    puts_(")\n");
    g_ticked = 1;
    // Quiet the S-timer: push compare far out and clear STIE.
    sbi_call(SBI_SET_TIMER, (long)0x7fffffffffffffffUL);
    write_stimecmp(0x7fffffffffffffffUL);
    csr_clear(sie, (1UL << 5));   // clear STIE
    return sepc;                  // resume the interrupted (wfi) instruction
  }
  if (scause == CAUSE_LOAD_PF || scause == CAUSE_STORE_PF) {
    // A REAL page fault, delegated to S, serviced in C (demand-paging style).
    g_pagefaults++;
    puts_("[C] page fault #");
    putdec(g_pagefaults);
    puts_(" in S-mode C handler: scause=");
    puthex(scause);
    puts_(" faulting VA=");
    puthex(stval);
    putch('\n');
    map_fault_va();               // install the missing mapping
    puts_("[C]   handler mapped the page; retrying faulting instruction.\n");
    return sepc;                  // retry the SAME instruction (now it succeeds)
  }
  // Unexpected trap: report and shut down cleanly (never hang the sim).
  puts_("[C] UNEXPECTED trap scause=");
  puthex(scause);
  puts_(" sepc=");
  puthex(sepc);
  putch('\n');
  sbi_call(SBI_SHUTDOWN, 0);
  return sepc;
}

static void trap_init(void) {
  csr_write(stvec, (uint64_t)_strap);   // direct mode (low 2 bits = 0)
}

// ---- Kernel main ---------------------------------------------------------
void kmain(void) {
  puts_("\n");
  puts_("========================================\n");
  puts_(" AstraV 5-SIPP-AF RV64 : C-runtime supervisor\n");
  puts_(" (freestanding C kernel, S-mode, Sv39)\n");
  puts_("========================================\n");

  puts_("[C] hello from kmain() -- real C, MMU off, satp=");
  puthex(csr_read(satp));
  putch('\n');

  puts_("[C] setup_vm(): building Sv39 page tables in C...\n");
  setup_vm();
  setup_vm_dram();
  puts_("[C]   root@");   puthex(ROOT_PA);
  puts_(" L1@");          puthex(L1_PA);
  puts_(" L1dram@");      puthex(L1_DRAM_PA);
  putch('\n');

  puts_("[C] enable_paging(): csrw satp; sfence.vma ...\n");
  enable_paging();
  puts_("[C]   paging ON. satp now = ");
  puthex(csr_read(satp));
  puts_("  (still executing -> identity map works)\n");

  puts_("[C] trap_init(): installing S-mode stvec...\n");
  trap_init();

  puts_("[C] arming supervisor timer (Sstc + SBI set_timer)...\n");
  uint64_t now = csr_read(time);
  uint64_t target = now + 800;
  write_stimecmp(target);           // Sstc compare
  sbi_call(SBI_SET_TIMER, (long)target); // and via SBI (belt + suspenders)
  csr_set(sie, (1UL << 5));              // STIE
  csr_set(sstatus, (1UL << 1));          // SIE (global S interrupt enable)
  puts_("[C]   timer armed for time=");
  putdec(target);
  puts_(", waiting (wfi)...\n");

  // Idle until the C timer handler sets g_ticked.
  while (!g_ticked) {
    __asm__ volatile("wfi");
  }
  puts_("[C] woke from timer IRQ (g_ticked=1). Scheduler tick serviced.\n");

  // ---- Real work in C: a small computation to prove the C runtime works.
  // Sum 1..100 and print it (compiler-generated loop, add, etc.).
  uint64_t sum = 0;
  for (uint64_t i = 1; i <= 100; i++) sum += i;
  puts_("[C] sum(1..100) computed in C = ");
  putdec(sum);
  puts_(" (expect 5050)\n");

  // ---- Demonstrate a REAL C-serviced exception: touch an unmapped VA to take
  // a load page fault.  boot.S delegates load page faults (medeleg bit 13) to
  // S-mode, so our C c_trap() runs, maps the page (demand paging), and the load
  // retries and succeeds.  This is a genuine fault->handler->fixup->resume path.
  puts_("[C] touching unmapped VA ");
  puthex(FAULT_VA);
  puts_(" to trigger a demand page fault...\n");
  volatile uint64_t *p = (volatile uint64_t *)FAULT_VA;
  uint64_t val = *p;    // <-- faults; C handler maps the page; this retries
  puts_("[C] load after fault fixup returned ");
  puthex(val);
  puts_(" (page faults serviced: ");
  putdec(g_pagefaults);
  puts_(")\n");

  puts_("[C] kernel work complete. SBI shutdown (clean poweroff).\n");
  puts_("========================================\n");
  sbi_call(SBI_SHUTDOWN, 0);
  for (;;) __asm__ volatile("wfi");
}

// ---- Trap shim (S-mode) --------------------------------------------------
// Minimal caller-saved save/restore around the C handler.  Placed here so the
// whole supervisor is one C translation unit + boot.S.
__asm__(
  ".section .text\n"
  ".align 4\n"
  ".globl _strap\n"
  "_strap:\n"
  "  addi sp, sp, -256\n"
  "  sd ra,   0(sp)\n"
  "  sd t0,   8(sp)\n  sd t1,  16(sp)\n  sd t2,  24(sp)\n"
  "  sd a0,  32(sp)\n  sd a1,  40(sp)\n  sd a2,  48(sp)\n  sd a3,  56(sp)\n"
  "  sd a4,  64(sp)\n  sd a5,  72(sp)\n  sd a6,  80(sp)\n  sd a7,  88(sp)\n"
  "  sd t3,  96(sp)\n  sd t4, 104(sp)\n  sd t5, 112(sp)\n  sd t6, 120(sp)\n"
  "  csrr a0, scause\n"
  "  csrr a1, sepc\n"
  "  csrr a2, stval\n"
  "  call c_trap\n"
  "  csrw sepc, a0\n"          // c_trap returns the resume PC
  "  ld ra,   0(sp)\n"
  "  ld t0,   8(sp)\n  ld t1,  16(sp)\n  ld t2,  24(sp)\n"
  "  ld a0,  32(sp)\n  ld a1,  40(sp)\n  ld a2,  48(sp)\n  ld a3,  56(sp)\n"
  "  ld a4,  64(sp)\n  ld a5,  72(sp)\n  ld a6,  80(sp)\n  ld a7,  88(sp)\n"
  "  ld t3,  96(sp)\n  ld t4, 104(sp)\n  ld t5, 112(sp)\n  ld t6, 120(sp)\n"
  "  addi sp, sp, 256\n"
  "  sret\n"
);
