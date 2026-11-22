# Test Results

Full pass/fail results for all verification suites on **5-SIPP-AF** (formerly *5-SIPP-AF*, RV64GC Application-Class SoC). Recorded against **Verilator 5.020** and **RISC-V GCC 13.2**. The full regression battery is verified by `./run_tests.sh` against recorded baselines in `tests/expected.txt`.

---

## Verification Suites Overview

Every testbench reports `PASS` or `FAIL` upon completion, and each test script exits non-zero if an unexpected failure, assertion, or timeout occurs. Several suites include deliberate negative controls to verify that test bodies truly execute and fail when expected.

| Suite Script | Description | Exit Code | PASS lines | FAIL lines (Controls) | Verdict |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `build.sh` | Smoke test: core pipeline, ALU, branch, memory, Keccak accelerator, TRNG | 0 | 2 | 0 | **PASS** |
| `run_isa.sh` | Official `riscv-tests` (RV64 integer, multiply, atomic, compressed, privileged) + directed | 0 | 123 | 0 | **PASS** |
| `run_fp.sh` | Official `riscv-tests` floating-point (`rv64uf`, `rv64ud`) | 0 | 23 | 0 | **PASS** |
| `run_fpu_units.sh` | FPU unit verification: FDIV/FSQRT and FMUL engines against reference vectors | 0 | 2 | 0 | **PASS** |
| `run_protokernel.sh`| Multi-stage boot with Sv39 MMU jump to high virtual memory + S-mode timer | 0 | 2 | 3 | **PASS (gated)** |
| `run_sbi.sh` | M-mode SBI runtime and S-mode mini-OS execution | 0 | 2 | 3 | **PASS (gated)** |
| `run_smp.sh` | Dual-core SMP coherent LR/SC atomic counter + snoop check | 0 | 1 | 2 | **PASS (gated)** |

---

## Official RISC-V ISA Suites (`riscv-tests`)

Run with `make isa` (`./run_isa.sh`) and `make fp` (`./run_fp.sh`).

Images are linked at `0x0000_0000` in IRAM and results are reported to the `tohost` register at `0x2000_0000`. Reset, trap handling, and privilege setup match upstream RISC-V definitions: `rv64u*` tests execute in User (U) mode, `rv64si` in Supervisor (S) mode, and `rv64mi` in Machine (M) mode.

| Suite | Category | Passed | Skipped | Status |
| :--- | :--- | :---: | :---: | :---: |
| **`rv64ui`** | User-mode 64-bit base integer arithmetic, logic, branches, jumps, memory | 53 | 1* | **53/53 PASS** |
| **`rv64um`** | Hardware multiply and divide (`mul*`, `div*`, `rem*`, `divw`, `remw`) | 13 | 0 | **13/13 PASS** |
| **`rv64ua`** | Atomic memory operations (`lr.d/w`, `sc.d/w`, `amo*.d/w`) | 19 | 0 | **19/19 PASS** |
| **`rv64uc`** | 16-bit compressed instruction encodings (`rvc`) | 1 | 0 | **1/1 PASS** |
| **`rv64mi`** | Machine-mode privilege, traps, CSRs, illegal instructions, PMP, unaligned | 17 | 0 | **17/17 PASS** |
| **`rv64si`** | Supervisor-mode privilege, CSRs, traps, delegation | 5 | 2* | **5/5 PASS** |
| **`rv64ud` (GC)** | Double-precision floating point compiled with RVC (exercises `c.fld`) | 12 | 0 | **12/12 PASS** |
| **Directed** | Directed edge cases (`div_special`, `sstatus_sum`, `rvc_fp`) | 3 | 0 | **3/3 PASS** |
| **Negative Control**| Corrupted `rv64ui/add` image | — | — | **Correctly Fails (PASS)** |
| **Subtotal (`run_isa.sh`)** | | **123** | **3** | **123/123 PASS** |
| **`rv64uf`** | Single-precision floating point (IEEE 754-2008 SP) | 10 | 0 | **10/10 PASS** |
| **`rv64ud`** | Double-precision floating point (IEEE 754-2008 DP) | 13 | 0 | **13/13 PASS** |
| **Subtotal (`run_fp.sh`)** | | **23** | **0** | **23/23 PASS** |

### Skipped Tests & Architectural Rationale

- `rv64ui/ma_data`: Requires misaligned loads/stores in hardware or a kernel trap-and-emulate handler. 5-SIPP-AF cleanly raises address-misaligned exceptions as permitted by the RISC-V specification (thoroughly validated by `rv64mi/ma_addr` and misaligned trap suites).
- `rv64si/dirty`: Requires `mstatus.MPRV` and an image linked at `0x8000_0000`.
- `rv64si/icache-alias`: Requires the test image to reside at `0x8000_0000` because it remaps virtual pages `0x0000` and `0x1000`, which overlap an image linked at `0x0000_0000`.

---

## FPU Unit-Level Verification (`run_fpu_units.sh`)

Run with `make fpu`.

- **FDIV / FSQRT Unit (`tb_ds`)**: Tests IEEE 754 double-precision iterative divider and square-root engine against comprehensive corner cases (subnormals, infinities, NaNs, rounding modes, divide-by-zero).
- **FMUL Unit (`tb_mul`)**: Tests IEEE 754 double-precision fused multiply-add/multiply engine against generated test vectors with subnormal normalization.

---

## Operating System & System Architecture Verification

### 1. Proto-Kernel Multi-Stage Boot (`run_protokernel.sh`)
- Boots in Machine mode, configures Sv39 3-level page tables with identity and high-memory virtual mappings.
- Drops to Supervisor mode and jumps to high virtual memory (`0xffffffff_80000000`).
- Configures and receives a delegated S-mode timer interrupt.
- Verified with negative controls: an unmapped virtual address correctly faults and is caught.

### 2. SBI Runtime & S-Mode OS (`run_sbi.sh`)
- Machine-mode supervisor binary interface (SBI) runtime initializes CLINT timer and delegates traps.
- Launches an S-mode mini-OS payload, executes SBI timer calls, handles virtual memory context switches, and emits banner over UART.

### 3. Dual-Core Coherent SMP (`run_smp.sh`)
- Dual-hart configuration sharing L2/bus.
- Hart 0 and Hart 1 execute concurrent atomic increment loops using `lr.d`/`sc.d`.
- Coherence snooping verified: disabling snooping in negative control correctly causes atomicity loss and fails simulation.

---

## Summary of Regression Status

| Suite Category | Executable | Test Count | Pass Rate |
| :--- | :--- | :---: | :---: |
| Smoke SoC Gate | `build.sh sim` | 2 | **100%** |
| Official riscv-tests (RV64IMAC Privileged) | `run_isa.sh` | 123 | **100%** |
| Official riscv-tests (Floating Point) | `run_fp.sh` | 23 | **100%** |
| FPU Unit-Level Engines | `run_fpu_units.sh` | 2 | **100%** |
| Proto-Kernel MMU Virtual Memory | `run_protokernel.sh` | 2 | **100%** |
| SBI Runtime & Supervisor OS | `run_sbi.sh` | 2 | **100%** |
| Dual-Core SMP Coherent Memory | `run_smp.sh` | 1 | **100%** |
| **Total Test Suites** | `run_tests.sh` | **155+** | **100% PASS** |
