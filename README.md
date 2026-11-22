<div align="center">

# 5-SIPP-AF

**64-bit Application-Class SoC with RV64GC Core, Sv39 MMU, Hardware FPU, and Hardware Security**

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?logo=linkedin&logoColor=white" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-purple?logo=google-chrome&logoColor=white" alt="Visit or5.org"/></a>
</p>

</div>

---

**5-SIPP-AF** (formerly *5-SIPP-AF*) is a high-performance 64-bit RISC-V application-class SoC written in SystemVerilog. Designed to run modern operating systems such as Linux, it features a 5-stage in-order pipeline, IEEE 754-2008 double-precision floating-point unit (F/D), an Sv39 virtual memory MMU with hardware page-table walking, Machine/Supervisor/User privilege modes, coherent dual-core SMP capability, and post-quantum cryptographic accelerators.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV64IMAFDC` (RV64GC) + `Zicsr` |
| **Privilege Modes** | Machine (M), Supervisor (S), User (U) |
| **Pipeline** | 5-stage in-order (IF / ID / EX / MEM / WB) with forwarding and load-use stall |
| **Branch Prediction** | 32-entry Branch Target Buffer (BTB) |
| **Floating-Point Unit** | Hardware IEEE 754-2008 single (F) and double (D) precision arithmetic |
| **Virtual Memory** | Sv39 MMU with Translation Lookaside Buffer (TLB) and hardware page-table walker |
| **Security & Cryptography** | Keccak-f[1600] accelerator (SHA-3/SHAKE/ML-KEM), NTT engine, TRNG entropy block |
| **Memory Protection** | 8-entry Physical Memory Protection (PMP) |
| **Multicore / SMP** | Dual-hart coherent SMP support with bus snooping and atomic memory operations (AMO) |
| **SoC Peripherals** | CLINT timer, PLIC interrupt controller, UART, DRAM/IRAM controllers |
| **Arch Compliance** | 100% PASS on official `riscv-tests` (123/123 ISA, 23/23 FPU) + OS boot suites |
| **Simulation Platform** | Verilator 5.0+ bare-metal simulator with self-checking testbenches |

---

## Features

- **64-Stage Application Core Pipeline**: 5-stage in-order pipeline with full operand forwarding, hazard detection, hardware multiply/divide (M), atomic memory operations (A), and 64-bit ALU operations (`addw`, `subw`, `sllw`, `srlw`, `sraw`, etc.).
- **Full IEEE 754-2008 Floating-Point Unit (F & D)**:
  - Single- and double-precision hardware arithmetic: FADD, FSUB, FMUL, FDIV, FSQRT, FMADD, FMSUB, FNMADD, FNMSUB.
  - Conversions (`fcvt.w.d`, `fcvt.d.w`, `fcvt.l.d`, `fcvt.d.l`, `fcvt.s.d`, etc.), comparisons, min/max, sign injection, and classification.
  - Meets all IEEE 754 rounding modes (RNE, RTZ, RDN, RUP, RMM) with subnormal support.
- **Sv39 Virtual Memory MMU**:
  - 3-level page tables for 39-bit virtual address space (512 GB).
  - Hardware page-table walker with TLB caching and access/dirty bit fault management.
  - Multi-stage OS boot verified: Machine-mode bootstrap, page-table setup, drop to S-mode, and execution in high virtual addresses (`0xffffffff_80000000`).
- **Compressed Instruction Handling (C / RVC)**: Instruction fetch stage handles halfword alignment and instruction straddling seamlessly, decoding 32-bit instructions straddling 64-bit memory word boundaries. Supports standard RVC plus compressed floating-point loads/stores (`c.fld`, `c.fsd`, `c.fldsp`, `c.fsdsp`).
- **Dual-Hart Coherent SMP**:
  - Symmetric multiprocessing support with dual-core instantiation.
  - Coherent memory bus with snooping to guarantee atomic `lr.d`/`sc.d` and AMO consistency across cores.
- **Hardware Cryptography & PQC Acceleration**:
  - Memory-mapped **Keccak-f[1600]** permutation engine (accelerates SHA-3, SHAKE, and ML-KEM/Kyber).
  - Number Theoretic Transform (**NTT**) engine for lattice-based cryptography.
  - Hardware True Random Number Generator (**TRNG**) entropy harvester.
- **Privilege & System Software Support**:
  - Machine (M), Supervisor (S), and User (U) privilege levels.
  - Trap delegation (`medeleg`, `mideleg`), vectored interrupts via `mtvec`/`stvec`.
  - Machine-mode SBI runtime support powering Supervisor OS payloads.

---

## Benchmark Metrics

Measured in Verilator bare-metal simulation.

| Benchmark | Result |
| :--- | :--- |
| **CoreMark 1.0** (10 iterations) | **2.02 CoreMark/MHz** |
| **Dhrystone 2.1** (1,000 runs) | **1.14 DMIPS/MHz** |

```bash
cd coremark  && ./run_coremark.sh
cd dhrystone && ./run_dhrystone.sh
```

Detailed results, compiler flags, and methodology: **[benchmarks.md](benchmarks.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.0 or later | Primary cycle-accurate simulation and verification engine |
| **Python** | 3.10 or later | Test orchestration and FPU vector generation (`numpy`) |
| **RISC-V GCC** | `riscv64-unknown-elf-*` or `riscv-none-elf-*` | RV64 bare-metal benchmark and compliance compilation |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A top-level **Makefile** covers all standard simulation and verification workflows:

### Makefile targets

```bash
make              # compile Verilator simulator + run smoke test
make bench        # run CoreMark 1.0 and Dhrystone 2.1 benchmarks
make coremark     # run CoreMark 1.0 benchmark
make dhrystone    # run Dhrystone 2.1 benchmark
make fp           # run official riscv-tests floating point (rv64ud, rv64uf)
make fpu          # run FPU unit verification (divsqrt, multiplier)
make isa          # run official riscv-tests ISA suite (123 tests)
make kernel       # run multi-stage proto-kernel virtual-memory boot
make sbi          # run SBI runtime and supervisor mini-OS
make smp          # run dual-core coherent SMP tests
make test         # run complete regression battery checked by run_tests.sh
make clean        # remove build and simulation artifacts
make help         # display target help
```

### Verification Scripts

```bash
./build.sh sim         # compile Verilator simulator and run smoke test
./run_isa.sh           # official riscv-tests ISA suites (RV64GC privileged)
./run_fp.sh            # official riscv-tests floating-point suites (rv64uf, rv64ud)
./run_fpu_units.sh     # FPU unit tests (FDIV, FSQRT, FMUL)
./run_protokernel.sh   # Sv39 MMU virtual-memory multi-stage boot
./run_sbi.sh           # M-mode SBI + S-mode OS
./run_smp.sh           # Dual-hart coherent SMP LR/SC atomic verification
./run_tests.sh         # run all suites and compare against tests/expected.txt
```

Every script exits non-zero if a testbench reports `FAIL`, `TIMEOUT`, `MISMATCH`, or fails to output its expected `PASS` token.

Full pass/fail results and test matrices are documented in **[tests.md](tests.md)**.

---

## Repository Layout

```
5-SIPP-AF/
├── Makefile                top-level build and test entry point
├── build.sh                Verilator compilation & smoke test runner
├── run_tests.sh            regression driver (validates against tests/expected.txt)
├── run_isa.sh              official riscv-tests ISA test runner
├── run_fp.sh               official floating-point test runner (rv64ud, rv64uf)
├── run_fpu_units.sh        FPU unit-level verification (divsqrt, multiplier)
├── run_protokernel.sh      Sv39 virtual-memory proto-kernel test runner
├── run_sbi.sh              SBI runtime & supervisor OS test runner
├── run_smp.sh              dual-hart coherent SMP LR/SC test runner
├── benchmarks.md           detailed CoreMark & Dhrystone performance reports
├── tests.md                comprehensive verification test matrix
├── rtl/                    synthesizable SystemVerilog source
│   ├── five_sipp_af_core.sv     5-stage RV64GC core (datapath, hazard unit, CSRs)
│   ├── five_sipp_af_soc.sv      top-level SoC (core, MMU, CLINT, PLIC, UART, crypto)
│   ├── five_sipp_af_fpu.sv      IEEE 754 floating-point unit
│   ├── five_sipp_af_mmu.sv      Sv39 MMU with hardware page-table walker & TLB
│   ├── five_sipp_af_uart.sv     full-duplex UART controller
│   ├── five_sipp_af_keccak.sv   Keccak-f[1600] crypto accelerator
│   ├── five_sipp_af_ntt.sv      NTT lattice cryptography accelerator
│   └── ...
├── tb/                     testbenches (SoC, FPU units, proto-kernel, SBI, SMP)
├── coremark/               CoreMark 1.0 bare-metal port & scripts
├── dhrystone/              Dhrystone 2.1 bare-metal port & scripts
├── tests/                  directed tests & expected golden outputs
│   ├── expected.txt        recorded baseline verdicts
│   └── isa/                directed ISA edge-case tests
└── third_party/            vendored compliance test environments
```

---

## License

Released under the [MIT License](LICENSE).
