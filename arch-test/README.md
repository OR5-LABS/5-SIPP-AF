# 5-SIPP-AF architecture tests (riscv-arch-test 2.7.4)

Runs the official RISC-V Architecture Test suite (tag 2.7.4, in-repo reference
signatures, `rv64i_m`) on the 5-SIPP-AF RTL under Verilator.

    ./build.sh arch          # build tb_five_sipp_af_arch and run the suites
    make arch                # same
    python3 arch-test/run_arch_test.py --suite D -v   # one suite, with first mismatch

The suite is cloned on demand (`git clone --branch 2.7.4`) into
`arch-test/riscv-arch-test`; the local checkout and the `riscv-test-suite` /
`riscv-test-env` links are gitignored. A local checkout can be linked in place
of the clone: `ln -s <path-to-riscv-arch-test> arch-test/riscv-arch-test`.

Target files (`target/five_sipp_af/`): `model_test.h` (XLEN 64), `link.ld`,
`entry.S`. `tb/tb_five_sipp_af_arch.sv` wraps `five_sipp_af_core` directly on
one 4 MB RAM at 0x0 (reset PC 0, same fetch/data-port timing as
`five_sipp_af_bram`; the 64 KB IRAM of the SoC is too small for the suite) with
tohost at 0x2000_0000. The signature is dumped as 32-bit words, low word first
(the `rv64i_m` reference format) on the tohost write. The D suite is compiled
with `-DFLEN=64`, the privilege suite with `-Drvtest_mtrap_routine=True`.

## Suites

| Suite     | Executed | Passed | Failed |
|-----------|----------|--------|--------|
| I         | 50  | 50  | 0  |
| M         | 13  | 13  | 0  |
| C         | 33  | 32  | 1  |
| D         | 170 | 144 | 26 |
| Zifencei  | 1   | 0   | 1  |
| privilege | 19  | 19  | 0  |

No tests are skipped. The privilege suite uses the upstream trap-based
expectations for misaligned loads/stores (5-SIPP-AF raises address-misaligned
exceptions; no hardware-misaligned override is applied).

Not run: K (scalar crypto is not implemented). Not covered by suite version
2.7.4: A, B/Zb*, an RV64 F-only suite, Sv39 virtual memory (A and Sv39 are
exercised by `run_isa.sh` instead).

## Failures (RTL, left failing)

- `C/clui-01`: `c.lui x0, 1` (0x6005, a HINT that must execute as a NOP) takes an
  illegal-instruction trap at pc 0x4e0 (trap with mtvec = 0, the core halts).
- `Zifencei/Fencei`: `fence.i` does not flush the pipeline. The test stores a
  new instruction two slots ahead of `fence.i`; the old instruction has already
  been fetched and executes (signature word 1: expected 0x12, got 0).
- `D/*` (26 tests), first mismatching signature word per test, expected vs got:
  - `fcvt.s.d` b23: `0x5f000000` vs `0x5f400000`. Converting
    0x43dffffffffffffc (2^63 - 2^11) with RNE must round up to 2^63; the result
    mantissa is wrong when rounding carries into the exponent.
  - `fcvt.s.d` b1/b22: fflags `0x3` (NX|UF) vs `0x9` (NX|OF), underflow reported
    as overflow.
  - `fcvt.lu.d` b1/b22, `fcvt.wu.d` b1: fflags `0x10` (NV) expected, `0` got
    (out-of-range/negative to unsigned does not raise invalid).
  - `fadd`/`fsub` b1, b2, b11: results/flags near the subnormal range differ
    (e.g. `0x80000000` vs `0x80100000`, `0x00000000` vs `0x00100000`).
  - `fmul` b1, b2, b8; `fdiv` b1, b2, b8, b9, b21; `fmadd`/`fmsub`/`fnmadd`/
    `fnmsub` b2: missing or wrong fflags (UF/NX) and subnormal results.
  - `fsqrt` b1, b20: result differs from the reference (e.g. `0xffffffff` vs
    `0x667f3bcc`).
  Failing D tests: d_fadd_b1/b2/b11, d_fsub_b1/b2/b11, d_fmul_b1/b2/b8,
  d_fdiv_b1/b2/b8/b9/b21, d_fmadd_b2, d_fmsub_b2, d_fnmadd_b2, d_fnmsub_b2,
  d_fsqrt_b1/b20, d_fcvt.s.d_b1/b22/b23, d_fcvt.lu.d_b1/b22, d_fcvt.wu.d_b1.

misa reads 0x8000000000141105 (A, C, I, M, S, U); the F and D bits are not set
although the core executes F/D instructions.
