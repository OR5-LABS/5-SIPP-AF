# div_special.S -- Five-SIPP-AF directed test (not part of riscv-tests) for the
# iterative divider's special cases (divide by zero / signed overflow):
#   * a divide issued immediately after a special-case divide must get its own
#     result (the special-case path used to emit a second, stale `done` pulse);
#   * REMW by zero returns the sign-extended low 32 bits of the dividend even
#     when the upper 32 bits of the source register are not a sign extension.
# Built and run by run_isa.sh (suite "local") with the riscv-tests p env.

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV64U
RVTEST_CODE_BEGIN

  # Divide by zero, then an ordinary divide back-to-back.
  li TESTNUM, 2
  li a1, 7
  li a3, 100
  li a4, 7
  div a0, a1, zero
  div a2, a3, a4
  li t2, 14
  bne a2, t2, fail
  li t2, -1
  bne a0, t2, fail

  # Signed overflow, then an ordinary remainder back-to-back.
  li TESTNUM, 3
  li a1, 0x8000000000000000
  li a5, -1
  li a3, 100
  li a4, 7
  div a0, a1, a5
  rem a2, a3, a4
  li t2, 2
  bne a2, t2, fail
  li t2, 0x8000000000000000
  bne a0, t2, fail

  # REMW by zero: result is sext(rs1[31:0]).
  li TESTNUM, 4
  li a1, 0x0000000080000000
  remw a0, a1, zero
  li t2, 0xffffffff80000000
  bne a0, t2, fail

  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN

  TEST_DATA

RVTEST_DATA_END
