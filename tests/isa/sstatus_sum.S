# sstatus_sum.S -- Five-SIPP-AF directed test (not part of riscv-tests): S-mode can
# set and clear sstatus.SUM (bit 18), which the Sv39 MMU uses to allow
# supervisor access to user pages.  The bit used to be missing from the
# mstatus/sstatus write masks, so it always read 0.
# Built and run by run_isa.sh (suite "local") with the riscv-tests p env.

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV64S
RVTEST_CODE_BEGIN

  li TESTNUM, 2
  li t0, SSTATUS_SUM
  csrs sstatus, t0
  csrr t1, sstatus
  and t1, t1, t0
  beqz t1, fail

  li TESTNUM, 3
  csrc sstatus, t0
  csrr t1, sstatus
  and t1, t1, t0
  bnez t1, fail

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN

  TEST_DATA

RVTEST_DATA_END
