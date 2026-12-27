// init.c - first process for the Linux bring-up of 5-SIPP-AF v2: prints what it finds, checks a few things the
// hardware must get right, then runs a small command loop on the console.
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
static int bad; static void ck(const char *n, int ok) { printf("%-34s %s\n", n, ok ? "ok" : "FAILED"); bad += !ok; }
static void cat(const char *f) { char b[512]; int d = open(f, O_RDONLY), n; if (d < 0) { printf("%s: %s\n", f, strerror(errno)); return; } while ((n = read(d, b, sizeof b)) > 0) fwrite(b, 1, n, stdout); close(d); }
static volatile sig_atomic_t ticks; static volatile double sink;
static void on_alarm(int s) { (void)s; ticks++; sink = sqrt(2.0) * ticks; }             // uses FP registers inside a handler
static void on_segv(int s) { (void)s; _exit(42); }
static double series(int n) { double a = 0; for (int i = 1; i <= n; i++) a += 1.0 / ((double)i * i); return a; }
static void tests(void) {
  int st; pid_t p;
  ck("fork and wait", (p = fork()) == 0 ? (_exit(7), 0) : (p > 0 && waitpid(p, &st, 0) == p && WEXITSTATUS(st) == 7));
  if (!(p = fork())) { signal(SIGSEGV, on_segv); *(volatile int *)8 = 1; _exit(1); } waitpid(p, &st, 0); ck("page fault gives SIGSEGV", WIFEXITED(st) && WEXITSTATUS(st) == 42);
  volatile int *cow = mmap(0, 8192, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0); cow[0] = 1;
  if (!(p = fork())) { cow[0] = 2; _exit(cow[0] == 2 ? 0 : 1); } waitpid(p, &st, 0); ck("copy on write", WEXITSTATUS(st) == 0 && cow[0] == 1);
  double ref = series(20000); int same = 1; pid_t c[3];                                 // FP state across context switches
  for (int i = 0; i < 3; i++) if (!(c[i] = fork())) { for (int k = 0; k < 5; k++) if (series(20000) != ref) _exit(1); _exit(0); }
  for (int i = 0; i < 3; i++) { waitpid(c[i], &st, 0); same &= WIFEXITED(st) && !WEXITSTATUS(st); } ck("FP results in 3 processes", same && fabs(ref - 1.6448840680982) < 1e-9);
  struct itimerval it = {{0, 4000}, {0, 4000}}, off = {{0, 0}, {0, 0}}; signal(SIGALRM, on_alarm); setitimer(ITIMER_REAL, &it, 0);
  int k = 0; same = 1; while (ticks < 3 && k++ < 100000) same &= series(500) == series(500); setitimer(ITIMER_REAL, &off, 0); ck("timer signals during FP work", same && ticks >= 3);
  unsigned char raw[24] = {0}; for (int i = 0; i < 24; i++) raw[i] = i; uint64_t v; asm volatile("ld %0, 5(%1)" : "=r"(v) : "r"(raw), "m"(raw)); ck("misaligned load", v == 0x0c0b0a0908070605ull);
  unsigned char *line = aligned_alloc(64, 128); for (int i = 0; i < 128; i++) line[i] = i; asm volatile("ld %0, 60(%1)" : "=r"(v) : "r"(line), "m"(line[0])); ck("load across a cache line", v == 0x434241403f3e3d3cull);
  uint64_t w = 0x1122334455667788ull; asm volatile("sd %0, 61(%1)" :: "r"(w), "r"(line) : "memory"); ck("store across a cache line", line[61] == 0x88 && line[64] == 0x55 && line[68] == 0x11 && line[60] == 60 && line[69] == 69);
  size_t z = 2 << 20; uint32_t *m = mmap(0, z, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0); for (size_t i = 0; i < z / 4; i++) m[i] = i * 2654435761u; same = 1; for (size_t i = 0; i < z / 4; i++) same &= m[i] == (uint32_t)(i * 2654435761u); ck("2 MB of memory", same);
  struct timespec a, b, d = {0, 5000000}; clock_gettime(CLOCK_MONOTONIC, &a); nanosleep(&d, 0); clock_gettime(CLOCK_MONOTONIC, &b); ck("sleep and clock", (b.tv_sec - a.tv_sec) * 1000000000l + b.tv_nsec - a.tv_nsec >= 5000000);
}
int main(int argc, char **argv) {
  mkdir("/proc", 0755); mkdir("/sys", 0755); mount("proc", "/proc", "proc", 0, 0); mount("sysfs", "/sys", "sysfs", 0, 0); setvbuf(stdout, 0, _IOLBF, 0);
  struct utsname u; uname(&u); printf("\n%s %s %s, user space is running (pid %d)\n", u.sysname, u.release, u.machine, getpid()); cat("/proc/cpuinfo"); tests(); printf("INIT: %d checks failed\n", bad); fflush(stdout);
  if (argc > 1 && !strcmp(argv[1], "poweroff")) { sync(); reboot(RB_POWER_OFF); }
  char l[128]; for (;;) { printf("# "); fflush(stdout); if (!fgets(l, sizeof l, stdin)) { sleep(1); clearerr(stdin); continue; } l[strcspn(l, "\r\n")] = 0;
    if (!strcmp(l, "test")) { bad = 0; tests(); printf("%d checks failed\n", bad); } else if (!strcmp(l, "poweroff")) { sync(); reboot(RB_POWER_OFF); } else if (!strncmp(l, "cat ", 4)) cat(l + 4); else if (*l) printf("commands: test, cat <file>, poweroff\n"); }
}
