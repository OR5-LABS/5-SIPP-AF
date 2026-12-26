<div align="center">

# 5-SIPP-AF

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV64GC-green" alt="ISA"/>
  <img src="https://img.shields.io/badge/Extensions-Sv39%20%2B%20Zicsr%20%2B%20FPU-blue" alt="Extensions"/>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?logo=google-chrome" alt="Visit or5.org"/></a>
</p>

</div>

A compact **RV64GC** 64-bit application-class core written in SystemVerilog. Designed to run modern operating systems, it features a 5-stage in-order pipeline, single/double-precision FPU (`F`/`D`), Sv39 virtual memory MMU with hardware page-table walker, Machine/Supervisor/User privilege modes, coherent dual-core SMP, and post-quantum cryptographic accelerators.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV64IMAFDC` (`RV64GC`) + `Zicsr` |
| **Microarchitecture** | 5-stage in-order pipeline (`IF` → `ID` → `EX` → `MEM` → `WB`) |
| **Privilege Modes** | Machine (M), Supervisor (S), User (U) |
| **Supervisor Timer** | Sstc `stimecmp` supervisor timer interrupt (exercised by the proto-kernel and SBI OS runs) |
| **Branch Prediction** | Direction counters (256 x 2-bit) and 8-entry return address stack in IF; 32-entry BTB for other indirect jumps |
| **Floating-Point Unit** | Hardware single (`F`) and double (`D`) precision arithmetic; single precision is wrong for subnormal results (see Features) |
| **Virtual Memory** | Sv39 MMU with TLB and hardware page-table walker |
| **Security & Cryptography** | Keccak-f[1600] accelerator, NTT engine, TRNG, 8-entry PMP |
| **Multicore / SMP** | Dual-hart coherent SMP with bus snooping and AMOs |
| **Bus Interfaces** | AXI4-Lite master/slave interconnect with coherent L1 cache hierarchy |
| **Target FPGA** | Xilinx Kintex-7 (`xc7k325t-ffg900-2`) / UltraScale+ *(exceeds Artix-7 100T)* |

---

## Features

- **64-Bit Application Pipeline:** 5-stage in-order single-issue pipeline with full operand forwarding, hazard detection, hardware multiply/divide (`M`), atomics (`A`), and native 64-bit ALU operations
- **Floating-Point (`F` & `D`):** Hardware `FADD`, `FSUB`, `FMUL`, `FDIV`, `FSQRT`, fused multiply-add, conversions, and all five rounding modes. Double precision handles subnormal operands and results. **Single precision is not IEEE 754 compliant for subnormal results:** `fmul.s` and `fmadd.s` flush them to zero, and `fadd.s` and `fsub.s` can return a wrong normal number (`tests/fpu/run_sp_subnormal.sh`: 5 of 5 cases wrong). This unit is being replaced (`docs/V2_ARCHITECTURE.md`)
- **Sv39 Virtual Memory MMU:** 3-level page-table walker, associative TLB with `sfence.vma` invalidation, `mstatus.SUM`/`MXR` checks, and precise page-fault exceptions
- **Dual-Hart Coherent SMP:** Symmetric dual-core instantiation with bus snooping for atomic `lr.d`/`sc.d` and AMO consistency
- **Hardware Cryptography & PQC:** Memory-mapped Keccak-f[1600], NTT lattice cryptography accelerator, and TRNG entropy harvester
- **Clean Synthesizable RTL:** Pure SystemVerilog with no proprietary IP, verified across Verilator and Vivado

---

## Resource Utilization

> Measured before the speed-up changes; not re-measured.

Synthesized and characterized using **AMD Vivado 2023.2**. Designated target platform is **Xilinx Kintex-7** (`xc7k325t-ffg900-2`); out-of-context synthesis on **Artix-7 100T** (`xc7a100tcsg324-1`) confirms the core exceeds the 63,400-LUT Artix-7 100T capacity.

| Target Device | LUTs | BRAM | DSP | LUT Utilization |
| :--- | :---: | :---: | :---: | :---: |
| **Kintex-7** (`xc7k325t-ffg900-2`) | 78,204 | 0 | 71 | **24.0%** *(Production Target)* |
| **Artix-7 100T** (`xc7a100tcsg324-1` OOC) | 78,204 | 0 | 71 | **123.4%** *(Exceeds 63,400 LUT limit)* |

---

## Benchmark Metrics

Measured in cycle-accurate Verilator simulation (the core does not fit the Artix-7 100T). The faster load path reads block RAM on the falling clock edge and has **not** been timing analysed.

| Benchmark | Current core | Previous core (same flags) |
| :--- | :---: | :---: |
| **CoreMark 1.0** (10 iterations) | **2.87 CoreMark/MHz** | 2.31 |
| **Dhrystone 2.1** (no inlining) | **1.65 DMIPS/MHz** | 1.11 |

Compiler flags are listed in tests.md.

Detailed results: **[tests.md](tests.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.0 or later | Cycle-accurate RTL simulation |
| **Python** | 3.10 or later | Test orchestration and FPU vector generation (`numpy`) |
| **RISC-V GCC** | `riscv64-unknown-elf-*` or `riscv-none-elf-*` | RV64 bare-metal compilation |
| **Vivado / Yosys** | 2023.2+ *(optional)* | Synthesis and FPGA implementation (Kintex-7 / UltraScale+) |

Set `RISCV_TC=/path/to/toolchain/bin` to point at a non-`PATH` toolchain.

---

## Build & Test

A single top-level **Makefile** covers the most common workflows. For fine-grained control every action is also available directly through the shell runners.

### Makefile targets

```bash
make              # compile Verilator simulator + run smoke test
make fpu          # FPU unit verification (divsqrt, multiplier)
make kernel       # multi-stage proto-kernel virtual-memory boot
make sbi          # SBI runtime and supervisor mini-OS
make smp          # dual-core coherent SMP tests
make test         # full regression battery checked against tests/expected.txt
make clean        # remove build and simulation artifacts
make help         # list all targets
```

### All shell actions

```bash
./build.sh sim         # compile Verilator simulator and run smoke test
./run_fpu_units.sh     # FPU unit tests (FDIV, FSQRT, FMUL)
./run_protokernel.sh   # Sv39 MMU virtual-memory multi-stage boot
./run_sbi.sh           # M-mode SBI + S-mode OS
./run_smp.sh           # Dual-hart coherent SMP LR/SC atomic verification
./run_tests.sh         # full regression battery checked against tests/expected.txt
```

Every script exits non-zero if a testbench reports `FAIL`, `TIMEOUT`, `MISMATCH`, or does not print its `PASS` verdict.

For in depth results and per-test details: **[tests.md](tests.md)**.

---

## Repository Layout

```
5-SIPP-AF/
├── Makefile                    top-level build & test entry point
├── build.sh                    Verilator compilation & smoke test runner
├── run_fpu_units.sh            FPU unit-level verification (divsqrt, multiplier)
├── run_protokernel.sh          Sv39 virtual-memory proto-kernel test runner
├── run_sbi.sh                  SBI runtime & supervisor OS test runner
├── run_smp.sh                  dual-hart coherent SMP LR/SC test runner
├── run_tests.sh                regression runner (checks against tests/expected.txt)
├── tests.md                    verification results & benchmark numbers
├── rtl/
│   ├── five_sipp_af_core.sv    5-stage RV64GC core (datapath, hazard unit, CSRs)
│   ├── five_sipp_af_soc.sv     top-level SoC (core, MMU, CLINT, PLIC, UART, crypto)
│   ├── five_sipp_af_fpu.sv     IEEE 754 floating-point unit (F & D extensions)
│   ├── five_sipp_af_mmu.sv     Sv39 MMU with hardware page-table walker & TLB
│   ├── five_sipp_af_uart.sv    full-duplex UART controller
│   ├── five_sipp_af_keccak.sv  Keccak-f[1600] crypto accelerator
│   ├── five_sipp_af_ntt.sv     NTT lattice cryptography accelerator
│   └── five_sipp_af_trng.sv    true random number generator entropy block
├── shared/                     shared FPU modules (five_sipp_af_sp_fpu, five_sipp_af_sp_fdivsqrt)
├── tb/                         testbenches (SoC, FPU units, proto-kernel, SBI, SMP)
├── fpga/                       FPGA synthesis files & board constraints
└── tests/                      directed tests & expected golden outputs
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
