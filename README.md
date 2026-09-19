# Trishul

**64-bit application-class SoC**. Part of the OR5 Labs AstraV core family.

[![CI](https://github.com/OR5-LABS/trishul/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/trishul/actions/workflows/ci.yml)

> **Status: research prototype.** It builds, passes its own self-checking simulations and passes the official riscv-tests suites listed under [ISA test results](#isa-test-results). It has not been through riscv-arch-test (RISCOF) compliance testing, formal verification or silicon, and is not yet production-ready.

## Purpose

The family's 64-bit application core: the path toward running a full operating system.

| | |
|---|---|
| ISA | RV64IMAC with F/D floating point (see test results), M/S/U privilege |
| Specialty | RV64 with virtual memory. |
| License | MIT |

## Microarchitecture

- 5-stage in-order pipeline with forwarding, load-use stall and a 32-entry BTB branch predictor.
- Compressed (C) instructions at any 2-byte boundary: instruction fetch returns 32 bits from any halfword, and a 32-bit instruction may straddle a 64-bit memory word.
- Sv39 MMU with TLB and page-table walker; 8-entry PMP.
- SoC with CLINT, PLIC, UART, Keccak, NTT and an LFSR entropy block; FPGA wrappers for Nexys A7, iCEBreaker and ECP5.

## Build and test

Requirements: Icarus Verilog 12, Python 3 (with `numpy` for the FPU vectors), and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Every script also exits non-zero on its own when a testbench reports FAIL, a timeout, an assertion error or no PASS verdict. Some tests include deliberate negative controls: the script passes only when the control fails in the expected way, so a baseline can contain expected FAIL lines.

The Windows scripts `build.ps1` and `run_suite.ps1` follow the same exit-code rule (checked with Icarus Verilog 12 on Windows; `run_suite.ps1` passed 37 of 37). `run_cosim.ps1` now also exits non-zero on any FAIL or DIFF, but it needs the external Python golden model and was not run here.

## Test status

Recorded in an Ubuntu 24.04 container (Icarus Verilog 12, GCC 13.2 for RISC-V) on 20 September 2026.

| Script | What it runs | Exit | PASS lines | FAIL lines | Result |
|---|---|---|---|---|---|
| `build.sh` | Smoke program on `tb_trishul` | 0 | 2 | 0 | Pass |
| `run_isa.sh` | Official riscv-tests (integer, atomic, compressed, privileged) plus directed tests | 0 | 123 | 0 | Pass |
| `run_fp.sh` | Official riscv-tests `rv64uf`/`rv64ud` | 0 | 23 | 0 | Pass |
| `run_fpu_units.sh` | FPU divide/square-root and multiply against reference values | 0 | 2 | 0 | Pass |
| `run_protokernel.sh` | Multi-stage boot with an Sv39 jump to a high virtual address, plus negative control | 0 | 2 | 3 | Pass (the FAIL lines come from the negative control failing as designed) |
| `run_sbi.sh` | M-mode SBI and S-mode mini-OS, plus negative control | 0 | 2 | 3 | Pass (the FAIL lines come from the negative control failing as designed) |
| `run_smp.sh` | Two-hart LR/SC counter, plus snoop-disabled negative control | 0 | 1 | 2 | Pass (the FAIL lines come from the negative control failing as designed) |

## ISA test results

`run_isa.sh` builds the official [riscv-tests](https://github.com/riscv-software-src/riscv-tests) sources against the riscv-tests "p" environment adapted to this SoC (`third_party/compliance/env_p/`). The image is linked at 0x0 in IRAM and results go to the tohost register at 0x2000_0000. Reset, trap handling and privilege set-up match upstream, so `rv64u*` tests run in U-mode, `rv64si` in S-mode and `rv64mi` in M-mode. The tests run on the unmodified `tb/tb_trishul.sv` and `trishul_soc`. A negative control (`rv64ui/add` with a corrupted expected value) must be reported as failing, which shows that the test bodies really execute.

| Suite | Passed | Failed | Skipped |
|---|---|---|---|
| `rv64ui` | 53 | 0 | 1 (`ma_data`) |
| `rv64um` | 13 | 0 | 0 |
| `rv64ua` | 19 | 0 | 0 |
| `rv64uc` | 1 | 0 | 0 |
| `rv64mi` | 17 | 0 | 0 |
| `rv64si` | 5 | 0 | 2 (`dirty`, `icache-alias`) |
| `rv64ud` built for RV64GC (exercises C.FLD) | 12 | 0 | 0 |
| Directed tests in `tests/isa/` | 3 | 0 | 0 |
| **Total (`run_isa.sh`)** | **123** | **0** | **3** |
| `rv64uf` + `rv64ud` (`run_fp.sh`) | 23 | 0 | 0 |

Skipped tests (the script prints each one with its reason):

- `rv64ui/ma_data` needs misaligned loads and stores in hardware or a trap-and-emulate handler. Trishul raises address-misaligned exceptions instead, which the ISA allows and which `rv64mi/ma_addr` and the `rv64mi/*-misaligned` tests check.
- `rv64si/dirty` needs `mstatus.MPRV` (not implemented) and the test image at 0x8000_0000.
- `rv64si/icache-alias` needs the test image at 0x8000_0000: it remaps virtual pages 0x0 and 0x1000, which overlap an image linked at 0x0.
- The `-v-` (virtual-memory environment) variants are not run, because the riscv-tests `env/v` sources are not vendored. The "p" runs above execute the same test bodies.

The directed tests in `tests/isa/` cover what no official source reaches: C.FSD, C.FLDSP and C.FSDSP; a divide issued right after a divide-by-zero or overflow divide; REMW by zero; and writing `sstatus.SUM`.

### RTL bugs found and fixed (20 September 2026)

Each fix was checked both ways: the listed tests fail with the fix reverted and pass with it.

| Bug | Tests that failed before the fix |
|---|---|
| A mispredicted JAL/JALR lost its link-register write, because every redirect flushed the EX/MEM register, including the redirecting instruction itself | `rv64ui/jal`, `jalr`, `fence_i` |
| DIVW/DIVUW/REMW/REMUW gave wrong results: the 32-bit dividend sat in the low half of the shift register and only 32 steps ran | `rv64um/divw`, `divuw`, `remw`, `remuw` |
| A divide right after a divide-by-zero or overflow divide took a stale result (a second `done` pulse), and REMW by zero did not sign-extend | `tests/isa/div_special` |
| CSRRWI/CSRRSI/CSRRCI used the value of register x[rs1] instead of the 5-bit immediate | `rv64mi/csr`, `rv64si/csr` |
| No CSR privilege check: U-mode could read and write machine CSRs, and read-only CSRs could be written | `rv64mi/csr` |
| `mip.SSIP` was not writable, so supervisor software interrupts could not be raised | `rv64mi/illegal` |
| `mstatus.TVM` and `mstatus.TSR` were not implemented, and `mstatus.SUM` could not be set | `rv64mi/illegal`, `tests/isa/sstatus_sum` |
| `sstatus` did not show the UXL field | `rv64si/csr` |
| Compressed instructions only worked at 4-byte-aligned addresses: fetch could not return an instruction starting at a 2-byte offset, and the PC always advanced by 4 | `rv64uc/rvc`, `rv64mi/ma_fetch` |
| RVC decoder: C.ADDI4SPN wrote the wrong register, C.BEQZ/C.BNEZ expanded to a malformed branch, and C.ADDW/C.SUBW and C.FLD/C.FSD/C.FLDSP/C.FSDSP were missing | `rv64uc/rvc`, `rv64ud` built for RV64GC, `tests/isa/rvc_fp` |

## Known limitations

- All 23 official `rv64uf`/`rv64ud` tests pass (fixed 20 Sep 2026: FSQRT.D exponent off by one; FMUL with a subnormal operand not normalized).
- Misaligned loads and stores trap with an address-misaligned exception; there is no hardware support and no emulation handler.
- Not implemented: `mstatus.MPRV`, `mstatus.TW` and `mstatus.FS` (read-only 0; the FPU is always enabled), `mcounteren`/`scounteren`, and the user counters `cycle`/`time`/`instret`, which read as 0. `misa` does not report F or D. Unimplemented CSRs read as 0 and ignore writes instead of trapping.
- `minstret` counts only instructions that write an integer register.
- Under Sv39 translation, a 32-bit instruction that straddles a page boundary fetches its second half from the next physical address instead of translating it separately.
- Subnormal *results* are flushed to zero in add, multiply, fused multiply-add and divide/square-root, which is not IEEE-754/RISC-V compliant; subnormal inputs are handled.
- Has not booted Linux.
- The "TRNG" is a linear-feedback shift register: a deterministic pseudo-random sequence for simulation. It is **not** a true random number generator and must not be used for key generation.
- L1 caches and the AXI4-Lite wrapper exist as modules but are not in the default datapath (see `docs/design-notes.md`).
- No riscv-arch-test (RISCOF) results, riscv-formal proofs, coverage data, FPGA timing closure or ASIC results are published yet.

## Vendored dependencies

- The Nandaka FPU (`shared/fpu/rtl/`) is vendored.
- The official riscv-tests sources (`rv64ui`, `rv64um`, `rv64ua`, `rv64uc`, `rv64mi`, `rv64si`, `rv64uf`, `rv64ud` and the scalar test macros) are vendored in `third_party/compliance/riscv-tests/` under their own license (see the `LICENSE` file there). The "p" environment adapted to this SoC is in `third_party/compliance/env_p/`. Its `encoding.h` holds only the constants these tests use, because the upstream environment submodule was not available.

## Design notes

The original author notes are in [`docs/design-notes.md`](docs/design-notes.md). They have not been re-verified; where they disagree with this README, this README and the tests are authoritative.

## The AstraV family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).
