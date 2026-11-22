// 5-SIPP-AF (RV64) bare-metal env for the official riscv-tests. Identical to the
// shared RV32 env but writes the 64-bit tohost with `sd` (not `sw`), so the
// full 64-bit result lands cleanly (a 32-bit sw replicates the datum across the
// bus, corrupting 5-SIPP-AF's 64-bit tohost). PASS=1, FAIL=(TESTNUM<<1)|1, trap=0x1337.
#ifndef _ENV_FIVE_SIPP_AF_TEST_H
#define _ENV_FIVE_SIPP_AF_TEST_H
#define TESTNUM gp
#define RVTEST_RV32U
#define RVTEST_RV64U
#define RVTEST_RV32M
#define RVTEST_RV64M
#define RVTEST_RV32S
#define RVTEST_RV64S
#define RVTEST_RV32UF
#define RVTEST_RV64UF
#define RVTEST_CODE_BEGIN          \
        .section .text.init;       \
        .align 6;                  \
        .globl _start;             \
_start:                            \
        la   t0, _astrav_trap;     \
        csrw mtvec, t0;            \
        j    _astrav_test;         \
        .align 2;                  \
_astrav_trap:                      \
        li   t1, 0x20000000;       \
        li   t2, 0x1337;           \
        sd   t2, 0(t1);            \
1:      j    1b;                   \
        .align 2;                  \
_astrav_test:
#define RVTEST_CODE_END
#define RVTEST_PASS                \
        li   t1, 0x20000000;       \
        li   t2, 1;                \
        sd   t2, 0(t1);            \
1:      j    1b;
#define RVTEST_FAIL                \
        li   t1, 0x20000000;       \
        slli t2, TESTNUM, 1;       \
        ori  t2, t2, 1;            \
        sd   t2, 0(t1);            \
1:      j    1b;
#define RVTEST_DATA_BEGIN .align 4; .global begin_signature; begin_signature:
#define RVTEST_DATA_END   .align 4; .global end_signature;   end_signature:
#endif
