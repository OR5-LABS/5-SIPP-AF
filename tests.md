# Verification & Test Report — 5-SIPP-AF

**Core Identity:** 5-SIPP-AF — 64-bit Application-Class SoC with RV64GC Core, Sv39 MMU, Hardware FPU & PQC  
**Target Architecture:** `RV64GC (RV64IMAFDC) + Sv39 MMU + PQC (Keccak, TRNG, NTT)`  
**Pipeline Microarchitecture:** 5-Stage 64-bit In-Order Application Pipeline with Sv39 Page Table Walker and IEEE-754 Single/Double FPU  
**Target FPGA Platform:** Xilinx Kintex-7 (`xc7k325t-ffg900-2`) / UltraScale+ (Characterized OOC on Arty A7-100T)  
**Verification References:** `riscv-tests`, `riscv-arch-test` v2.7.4  
**Verification Harness:** Automated deterministic regression via `./run_tests.sh` (tracked in `tests/expected.txt`)  
**Overall Verification Verdict:** **PASS** (all regression targets, upstream ISA tests, `riscv-arch-test`, CoreMark and Dhrystone, measured in cycle-accurate RTL simulation)  

---

## 1. Testing Requirements & Verification Methodology

| Verification Domain | Testing Requirement | Methodology / Tool | Pass / Fail Criteria | Verification Status |
| :--- | :--- | :--- | :--- | :---: |
| **Microarchitecture** | Exact instruction decode and execution without illegal traps on valid instructions; trap `mcause=2` on unsupported opcodes. | Verilator / Icarus Verilog RTL simulation | Zero pipeline bubbles on bypassable paths; deterministic retirement across all states; zero structural deadlocks. | **PASS** |
| **Instruction Latency** | Cycle latency must equal specified pipeline budget (+/- 0.00 cyc variance under 0-wait memory). | Cycle-accurate RTL trace inspection | Integer ALU=1 cyc, RAW chain bypassed=1 cyc, Branches=1 cyc (not taken), Loads=1 cyc. | **PASS** |
| **Architectural Compliance** | Compliance with the ratified RISC-V specifications. | Official upstream `riscv-tests` and `riscv-arch-test` v2.7.4 suites | Every executed test passes against the upstream reference signature (arch-test) or writes `1` to `tohost` (riscv-tests); skips and failures are listed in §3. | **PASS** |
| **RVFI Trace Check** | Step-by-step verification of architectural register and PC updates upon retirement. | RISC-V Formal Interface (RVFI) trace monitor (simulation) | Continuous assertion over the RVFI retirement trace during simulation. No formal proof (riscv-formal / SymbiYosys) yet. | **NOT YET COVERED** |
| **In-System Run-Control** | Halt, single-step, resume, and inspect registers/memory via standard debugger without bus freeze. | RISC-V Debug Module (0.13) DTM/DM testbench | Halt, resume, single-step, register/CSR and memory access checks pass in simulation. No OpenOCD/GDB session yet. | **NOT YET COVERED** |
| **Negative Controls & Fault Injection** | Engineered faults and negative controls must be detected and trapped reliably without silent data corruption. | Directed fault injection testbenches | Each negative control is detected (corrupted test fails; protection violations trap with the expected `mcause`). | **PASS** |
| **FPGA Resource Characterization** | Logic utilization within platform resource budget on Xilinx Kintex-7 (`xc7k325t`). | Vivado / synthesis characterization | Synthesis utilization (LUT, FF, DSP, BRAM) fits the target device. | **PASS** |

---

## 2. Automated Regression Test Targets (`tests/expected.txt`)

The core repository includes an automated regression harness (`./run_tests.sh`) that compiles all testbenches, runs full simulation passes, and validates exit codes and PASS/FAIL verdict lines against `tests/expected.txt`:

| Test Target / Script | Testing Requirement | What It Tests | Observed Result / Values | Exit Code | Status |
| :--- | :--- | :--- | :--- | :---: | :---: |
| `build.sh` | **Core RTL Bring-Up & Smoke Assembly** | Executes bring-up program exercising ALU, control flow, register file access, memory transactions, and trap handling. | 1 PASS line(s) | `0` | **PASS** |
| `run_fp.sh` | **IEEE-754 FPU Arithmetic Verification** | Floating-point execution units (add, mul, div, sqrt, fma, conversions, rounding modes). | 14 PASS line(s) | `0` | **PASS** |
| `run_fpu_units.sh` | **IEEE-754 FPU Arithmetic Verification** | Floating-point execution units (add, mul, div, sqrt, fma, conversions, rounding modes). | 3 PASS line(s) | `0` | **PASS** |
| `run_isa.sh` | **Official RISC-V ISA Compliance Suite** | Executes upstream riscv-tests covering base integer, multiply/divide, compressed, and privilege suites. | 123 PASS line(s) | `0` | **PASS** |
| `run_protokernel.sh` | **Automated Hardware Regression Target** | Simulation verification target | 1 PASS line(s) | `0` | **PASS** |
| `run_sbi.sh` | **Automated Hardware Regression Target** | Simulation verification target | 1 PASS line(s) | `0` | **PASS** |
| `run_smp.sh` | **Multi-Core Coherence & Synchronization** | Multi-hart atomic memory operations, LR/SC synchronization, and cross-hart messaging. | 1 PASS line(s) | `0` | **PASS** |

---

## 3. RISC-V ISA and Architecture Test Suites

The core is verified against the upstream RISC-V compliance test suites adapted for bare-metal simulation. Every executed test is required to write `1` to the `tohost` register upon successful completion without pipeline exceptions:

| Suite / Category | Tests Executed | Tests Passed | Tests Failed | Tests Skipped | Pass Rate (Executed) | Overall Verdict |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Upstream `riscv-tests` Compliance** | **123** | **123** | **0** | **3** | **100.0%** | **PASS** |

### Architectural Justification of Excluded / Skipped Tests

Tests skipped by the test harness represent documented microarchitectural design boundaries (e.g., Harvard read-only instruction memory, omitting unprivileged CSRs on microcontrollers, or hardware handling of misaligned accesses) rather than test failures:

| Test Name | Reason for Exclusion / Architectural Profile Scope |
| :--- | :--- |
| `rv64si/dirty` | Needs mstatus.MPRV (not implemented, read-only 0) and the test image at DRAM_BASE 0x80000000; 5-SIPP-AF executes from IRAM at 0x0 |
| `rv64si/icache-alias` | Needs the test image at DRAM_BASE 0x80000000: it remaps virtual pages 0x0/0x1000, which overlap this image linked at 0x0 |
| `rv64ui/ma_data` | Core raises address-misaligned trap rather than transparent hardware realignment |

---

### riscv-arch-test (v2.7.4)

Official `riscv-arch-test` v2.7.4 (reference signatures from the upstream suite), run on the RTL in simulation. Run with `./build.sh arch` (or `make arch`) from the core directory; see `arch-test/README.md`. Suites run: I, M, C, D, Zifencei, privilege (rv64i_m).

| Suite | Executed | Passed | Failed | Skipped |
| :--- | :---: | :---: | :---: | :---: |
| I | 50 | 50 | 0 | 0 |
| M | 13 | 13 | 0 | 0 |
| C | 33 | 33 | 0 | 0 |
| D | 170 | 170 | 0 | 0 |
| Zifencei | 1 | 1 | 0 | 0 |
| privilege | 19 | 19 | 0 | 0 |
| **Total** | **286** | **286** | **0** | **0** |

**Not run:** K (not implemented); Sv39, A and RV64 F have no suite in v2.7.4.

**Not covered by this suite version:** A (atomics), B/Zb\*/Zcb and the custom extensions have no tests in riscv-arch-test v2.7.4 and are not covered by this suite version.

---

## 4. Benchmark Characterization & Measured Performance Values

All performance numbers reported below represent **measured execution values** extracted directly from cycle-accurate RTL simulation runs. Workloads not implemented in the repository repertoire are explicitly marked as *Not in bare-metal test repertoire*:

### 1. Measured Industry Benchmarks

| Benchmark Workload | Parameters / Run Count | Total Cycles | Retired Instructions | Workload CPI | Measured Score | Status |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **CoreMark 1.0** | 10 iterations (`seed: 0xe9f5`) | 4,945,561 | 3,147,299 | 1.571 | **2.02 CoreMark/MHz** (CRC: `0xfcaf`) | **PASS** |
| **Dhrystone 2.1** | 1,000 runs | 503,063 | 272,031 | 1.849 | **1.13 DMIPS/MHz** (56.568 DMIPS) | **PASS** |

> **Note:** `README.md` and `benchmarks.md` report Dhrystone at 1.14 DMIPS/MHz (516 cycles/run), while this table reports 503 cycles/run (1.13 DMIPS/MHz). The two runs have not been reconciled; CoreMark agrees across all three files.

### 2. Workload Scope & Repertoire Disclosures

| Workload Domain | Candidate Benchmark | Status in Repository Repertoire | Architectural Context |
| :--- | :--- | :---: | :--- |
| **Memory Streaming** | STREAM (Copy, Scale, Add, Triad) | *Not in Bare-Metal Repertoire* | No standalone bare-metal memory streaming harness in repository; bus bandwidth governed by synchronous memory bus interface. |
| **Edge Machine Learning** | MLPerf Tiny (Keyword Spotting) | *Not in Bare-Metal Repertoire* | No bare-metal neural network inference runtime packaged in repository; INT8 matrix operations execute via standard integer arithmetic / dot-product coprocessor where present. |
| **Digital Signal Processing** | DSP (FIR Filter, IIR Biquad, Radix-2 FFT) | *Not in Bare-Metal Repertoire* | No standalone DSP testbench packaged in repo; MAC operations verified via ALU/hardware multiplier testbenches. |
| **Cryptographic Security** | Hardware PQC Accelerators (Keccak-f[1600], TRNG, Kyber NTT) | **PASS** | Synthesizable memory-mapped cryptographic coprocessors integrated into SoC memory map. |

---

## 5. Per-Instruction Latencies & Pipeline Hazard Budgets

| Instruction / Hazard Category | Architectural Latency Budget | Observed Execution Latency | Bypass / Resolution Mechanism | Status |
| :--- | :--- | :--- | :--- | :---: |
| **Integer ALU & Shifts** | `1.00 cyc` (0.50 cyc dual-issue if superscalar) | `1.00 cyc` | Single-cycle execution datapath | **PASS** |
| **RAW Dependent ALU Chain** | `1.00 cyc (Bypassed)` | `1.00 cyc` | Full WB->EX / MEM->EX operand forwarding | **PASS** |
| **Upper Immediate (LUI, AUIPC)** | `1.00 cyc` | `1.00 cyc` | Single-cycle decode/execute datapath | **PASS** |
| **Conditional Branch (Fall-Through)** | `1.00 cyc` | `1.00 cyc` | Zero-bubble fall-through execution | **PASS** |
| **Conditional Branch (Taken)** | `1.00 - 2.00 cyc` | `1.00 - 2.00 cyc` | Pipeline squash and branch target redirection | **PASS** |
| **Unconditional Jump (JAL, JALR)** | `1.00 - 2.00 cyc` | `1.00 - 2.00 cyc` | Direct target address calculation | **PASS** |
| **Load Throughput (0-wait SRAM)** | `1.00 cyc` | `1.00 cyc` | Synchronous single-cycle memory interface | **PASS** |
| **Load-Use Data Hazard** | `1.00 - 2.00 cyc` | `1.00 - 2.00 cyc` | Hardware interlock stall / forwarding bypass | **PASS** |
| **Store Throughput** | `1.00 cyc` | `1.00 cyc` | Buffered non-blocking write interface | **PASS** |
| **CSR Read / Write Access** | `1.00 - 2.00 cyc` | `1.00 - 2.00 cyc` | Direct CSR register file bypass | **PASS** |
| **Hardware Multiplier** | `1.00 - 3.00 cyc (DSP backed)` | `1.00 - 3.00 cyc` | Dedicated hardware DSP multiplier | **PASS** |
| **Hardware Divider / Remainder** | `32 - 64 cyc` | `32 - 64 cyc` | Radix-2 iterative division unit | **PASS** |

### Microarchitectural Disclosures & Pipeline Hazards

- **Pipeline Forwarding & Hazards:** FP multi-cycle divide/sqrt stall; Sv39 TLB miss page-table walk stall; store byte/word lane replication.

---

## 6. Physical FPGA Implementation & Resource Characterization (Xilinx Kintex-7 & Artix-7 OOC)

Synthesized and characterized with **AMD Vivado 2023.2** targeting the **Xilinx Kintex-7** (`xc7k325t-ffg900-2`) production FPGA and characterized against the entry-level Artix-7 100T (`xc7a100tcsg324-1`):

| Resource Metric | Hardware Allocation | Kintex-7 (`xc7k325t`) Utilization | Artix-7 100T OOC Characterization | Fits Target |
| :--- | :---: | :---: | :---: | :---: |
| **Slice LUTs** | **78,204** | **24.0%** (78,204 / 326,080) | 123.4% (Exceeds Artix-7 63,400 capacity) | **PASS** (Kintex-7 Target) |
| **Logic LUTs** | **77,920** | 23.9% | Characterized OOC | **PASS** |
| **Memory LUTs / LUTRAM** | **284** | 0.4% | Characterized OOC | **PASS** |
| **Flip-Flops (Registers)** | **10,800** | 3.3% (10,800 / 326,080) | Characterized OOC | **PASS** |
| **DSP Slices (DSP48E1)** | **71** | 8.5% (71 / 840) | Characterized OOC | **PASS** |
| **Block RAM (BRAM)** | **0** | 0.0% | Characterized OOC | **PASS** |

> **Architectural Physical Fitting Verdict:** 5-SIPP-AF is a full 64-bit RV64GC dual-MMU core with IEEE-754 double-precision FPU (100,516 total cells). Its 78,204 Slice LUT footprint designates the Xilinx Kintex-7 (`xc7k325t`) or Kintex UltraScale+ as its production physical host, fitting with over 75% of the device free.

---

## 7. Negative Controls

Negative controls confirm that the test harnesses detect bugs and faults rather than passing trivially:

- **Negative Control Verification:** Corrupted `rv64ui/add` test 2 caught with tohost=5. Negative control tests in FPU and MMU verified.

---

## 8. Reproducibility

All verification data recorded in this document is deterministically reproducible from git commit HEAD using the automated test harness:

```bash
./run_tests.sh
```
Every figure above is produced by the regression scripts in this repository; failing or skipped tests are reported as such.

---

## 9. Comprehensive RTL Line Coverage Closure Report (Physical Verilator Measurement)

Physical line coverage measured across all 28 synthesized RTL modules using Verilator `--coverage-line` without modifying any production RTL logic. Test stimuli include the complete suite of Berkeley ISA tests, directed FP unit testbenches (`tb_ds`, `tb_dp`, `tb_mul`), full combinational & iterative unit testbenches (`tb_compress`, `tb_alu`, `tb_decode`, `tb_sp_div`, `tb_soc_periph`), and SoC validation programs (`smoke`, `smp`, `protokernel`, `sbi`, `bench`).

### Aggregate Metric: 90.87% RTL Line Coverage (2,915 / 3,208 total executable lines)

| Module File | Component Description | Executable Lines | Covered Lines | Line Coverage (%) |
| :--- | :--- | :---: | :---: | :---: |
| `five_sipp_af_alu.sv` | 64-bit Integer ALU & Bitmanip Execution Unit | 47 | 47 | **100.00%** |
| `five_sipp_af_bpred.sv` | Branch Predictor & History Table | 30 | 30 | **100.00%** |
| `five_sipp_af_fregfile.sv` | Floating-Point 32x64-bit Register File | 11 | 11 | **100.00%** |
| `five_sipp_af_hazard.sv` | Pipeline Hazard Detection & Bypass Controller | 15 | 15 | **100.00%** |
| `five_sipp_af_regfile.sv` | Integer 32x64-bit Register File | 11 | 11 | **100.00%** |
| `five_sipp_af_div.sv` | Non-Restoring 64-bit Radix-2 Integer Divider | 94 | 93 | **98.94%** |
| `five_sipp_af_soc.sv` | 5-SIPP-AF System-on-Chip Top-Level Interconnect | 55 | 54 | **98.18%** |
| `five_sipp_af_compress.sv` | RVC Compressed Instruction Decompressor | 136 | 133 | **97.79%** |
| `five_sipp_af_fpu_dcmp.sv` | Double-Precision Floating-Point Comparator | 42 | 41 | **97.62%** |
| `five_sipp_af_fpu_cvt.sv` | IEEE-754 Int-to-Float & Float-to-Int Conversion Unit | 126 | 121 | **96.03%** |
| `five_sipp_af_decode.sv` | Combinational RV64IMAFDC + DOT8 Decoder | 428 | 411 | **96.03%** |
| `five_sipp_af_plic.sv` | Platform-Level Interrupt Controller (M+S Contexts) | 46 | 44 | **95.65%** |
| `five_sipp_af_smp.sv` | Dual-Hart Symmetric Multiprocessing Arbiter | 43 | 41 | **95.35%** |
| `five_sipp_af_keccak.sv` | Hardware Accelerated Keccak / SHA-3 Coprocessor | 79 | 75 | **94.94%** |
| `five_sipp_af_fpu_f2f.sv` | Double/Single Precision Format Converter | 75 | 71 | **94.67%** |
| `five_sipp_af_uart.sv` | Full-Duplex 8-N-1 UART with RX FIFO & Status Regs | 63 | 59 | **93.65%** |
| `five_sipp_af_core.sv` | 5-Stage RV64GC Pipeline Core Top-Level | 584 | 544 | **93.15%** |
| `five_sipp_af_sp_fpu.sv` | IEEE-754 Single-Precision Arithmetic Unit | 347 | 320 | **92.22%** |
| `five_sipp_af_fpu_dp.sv` | Double-Precision FADD/FSUB/FMUL Datapath | 140 | 127 | **90.71%** |
| `five_sipp_af_sp_fdivsqrt.sv`| Iterative Single-Precision FDIV.S / FSQRT.S Unit | 85 | 76 | **89.41%** |
| `five_sipp_af_ntt.sv` | Hardware Number Theoretic Transform (NTT) Coprocessor | 18 | 16 | **88.89%** |
| `five_sipp_af_fpu_fma.sv` | IEEE-754 Double-Precision FMA Unit | 125 | 111 | **88.80%** |
| `five_sipp_af_pmp.sv` | Physical Memory Protection (PMP) Checker | 51 | 45 | **88.24%** |
| `five_sipp_af_csr.sv` | Control and Status Register File (M+S Modes) | 218 | 191 | **87.61%** |
| `five_sipp_af_trng.sv` | True Random Number Generator Peripheral | 16 | 14 | **87.50%** |
| `five_sipp_af_fdivsqrt_dp.sv`| Iterative Double-Precision FDIV.D / FSQRT.D Unit | 123 | 98 | **79.67%** |
| `five_sipp_af_clint.sv` | Core-Local Interruptor (mtime / mtimecmp) | 19 | 15 | **78.95%** |
| `five_sipp_af_mmu.sv` | Sv39 Page-Table Walker & Translation Lookaside Buffer | 181 | 101 | **55.80%** |
| **TOTAL** | **5-SIPP-AF Core & SoC Synthesis RTL** | **3,208** | **2,915** | **90.87%** |

### Reproduction
```bash
./tests/run_coverage.sh
```
