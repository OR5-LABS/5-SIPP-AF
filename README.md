<p align="center"><a href="https://or5.org"><img src="assets/or5-logo.png" alt="OR5 Labs" width="120"></a></p>

# Trishul

**64-bit application-class SoC**. Part of the OR5 Labs AstraV core family.

[![CI](https://github.com/OR5-LABS/trishul/actions/workflows/ci.yml/badge.svg)](https://github.com/OR5-LABS/trishul/actions/workflows/ci.yml)

> **Status: research prototype.** It builds and passes its own self-checking simulations (see [Test status](#test-status)). It has not been through architectural compliance testing, formal verification or silicon, and is not yet production-ready.

## Purpose

The family's 64-bit application core: the path toward running a full operating system.

| | |
|---|---|
| ISA | RV64IMAC with F/D floating point (see test results), M/S/U privilege |
| Specialty | RV64 with virtual memory. |
| License | MIT |

## Microarchitecture

- 5-stage in-order pipeline with forwarding, load-use stall and a 32-entry BTB branch predictor.
- Sv39 MMU with TLB and page-table walker; 8-entry PMP.
- SoC with CLINT, PLIC, UART, Keccak, NTT and an LFSR entropy block; FPGA wrappers for Nexys A7, iCEBreaker and ECP5.

## Build and test

Requirements: Icarus Verilog 12, Python 3 (with `numpy` for the FPU vectors), and a RISC-V GCC. Scripts look for `riscv-none-elf-gcc` on `PATH`, or in the directory given by `RISCV_TC`. On Ubuntu, `gcc-riscv64-unknown-elf` works once aliased to the `riscv-none-elf-` prefix (see `.github/workflows/ci.yml`).

```bash
./run_tests.sh             # run every test and compare with tests/expected.txt
./run_tests.sh --baseline  # re-record the baseline after an intended change
```

`run_tests.sh` compares each script's exit code and PASS/FAIL verdict counts with the recorded baseline, because most testbenches end with `$finish` and exit 0 even on failure. Some tests include deliberate negative controls, so a baseline can contain expected FAIL lines.

## Test status

Recorded in an Ubuntu 24.04 container (Icarus Verilog 12, GCC 13.2 for RISC-V) on 19 September 2026.

| Script | Exit | PASS lines | FAIL lines | Result |
|---|---|---|---|---|
| `build.sh` | 0 | 1 | 0 | Pass (baseline) |
| `run_fp.sh` | 0 | 23 | 0 | Pass (baseline) |
| `run_fpu_units.sh` | 0 | 2 | 0 | Pass (baseline) |
| `run_protokernel.sh` | 0 | 2 | 3 | Pass (baseline) |
| `run_sbi.sh` | 0 | 2 | 3 | Pass (baseline) |
| `run_smp.sh` | 0 | 1 | 1 | Pass (baseline) |

## Known limitations

- All 23 official `rv64uf`/`rv64ud` tests pass (fixed 20 Sep 2026: FSQRT.D exponent off by one; FMUL with a subnormal operand not normalised).
- Subnormal *results* are flushed to zero in add, multiply, fused multiply-add and divide/square-root, which is not IEEE-754/RISC-V compliant; subnormal inputs are handled.
- Has not booted Linux.
- The "TRNG" is a linear-feedback shift register: a deterministic pseudo-random sequence for simulation. It is **not** a true random number generator and must not be used for key generation.
- L1 caches and the AXI4-Lite wrapper exist as modules but are not in the default datapath (see `docs/design-notes.md`).
- No riscv-arch-test (RISCOF) results, riscv-formal proofs, coverage data, FPGA timing closure or ASIC results are published yet.

## Vendored dependencies

- The Nandaka FPU (`shared/fpu/rtl/`) is vendored.
- The official riscv-tests `rv64uf`/`rv64ud` sources and test environment are vendored in `third_party/compliance/` under their own license.

## Design notes

The original author notes are in [`docs/design-notes.md`](docs/design-notes.md). They have not been re-verified; where they disagree with this README, this README and the tests are authoritative.

## The AstraV family

See [or5.org](https://or5.org) and the other OR5-LABS repositories. Each core has a distinct role; pick the one whose purpose matches your workload.

## License

MIT. See [LICENSE](LICENSE).
