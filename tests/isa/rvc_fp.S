# rvc_fp.S -- Five-SIPP-AF directed test (not part of riscv-tests) for the
# compressed double-precision loads/stores C.FLD, C.FSD, C.FLDSP and C.FSDSP.
# The official rv64uc test has no FP cases and the rv64ud sources assembled for
# RV64GC only produce C.FLD, so C.FSD/C.FLDSP/C.FSDSP are covered here.
# Built and run by run_isa.sh (suite "local") with the riscv-tests p env.

#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV64UF
RVTEST_CODE_BEGIN

  la a0, tdat
  la sp, tdat
  .option push
  .option rvc

  # C.FLD + C.FSD (a0 = x10 and fa0 = f10 are in the compressed register set)
  li TESTNUM, 2
  c.fld fa0, 0(a0)
  c.fsd fa0, 16(a0)
  ld a1, 16(a0)
  li t2, 0x0123456789abcdef
  bne a1, t2, fail

  # C.FLDSP + C.FSDSP (sp-relative, any f register)
  li TESTNUM, 3
  c.fldsp ft1, 8(sp)
  c.fsdsp ft1, 24(sp)
  ld a1, 24(sp)
  li t2, 0xfedcba9876543210
  bne a1, t2, fail

  # The loaded value is usable as a double: 1.5 + 2.25 = 3.75
  li TESTNUM, 4
  c.fldsp fs0, 32(sp)
  c.fld fs1, 40(a0)
  fadd.d fs0, fs0, fs1
  fmv.x.d a1, fs0
  li t2, 0x400e000000000000
  bne a1, t2, fail

  .option pop
  TEST_PASSFAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN

  TEST_DATA
  .align 3
tdat:
  .dword 0x0123456789abcdef
  .dword 0xfedcba9876543210
  .dword 0
  .dword 0
  .dword 0x3ff8000000000000   # 1.5
  .dword 0x4002000000000000   # 2.25

RVTEST_DATA_END
