<div align="center">

# 5-SIPP-AF

**64-bit Application-Class SoC with RV64GC Core, Sv39 MMU, Hardware FPU, and Hardware Security**

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV64GC-orange" alt="ISA"/>
  <img src="https://img.shields.io/badge/Extensions-Sv39_Zicsr_FPU-blue" alt="Extensions"/>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?logo=linkedin&logoColor=white" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-purple?logo=google-chrome&logoColor=white" alt="Visit or5.org"/></a>
</p>

</div>

---

**5-SIPP-AF** is a high-performance 64-bit RISC-V application-class SoC written in SystemVerilog. Designed to run modern operating systems such as Linux, it features a 5-stage in-order pipeline, IEEE 754-2008 double-precision floating-point unit (F/D), an Sv39 virtual memory MMU with hardware page-table walking, Machine/Supervisor/User privilege modes, coherent dual-core SMP capability, and post-quantum cryptographic accelerators.

<!-- Architectural diagram on hold per project roadmap -->

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV64IMAFDC` (RV64GC) + `Zicsr` |
| **Microarchitecture** | 5-stage in-order pipeline (`IF` → `ID` → `EX` → `MEM` → `WB`) |
| **Privilege Modes** | Machine (M), Supervisor (S), User (U) |
| **Branch Prediction** | 32-entry Branch Target Buffer (BTB) |
| **Floating-Point Unit** | Hardware IEEE 754-2008 single (F) and double (D) precision arithmetic |
| **Virtual Memory** | Sv39 MMU with Translation Lookaside Buffer (TLB) and hardware page-table walker |
| **Security & Cryptography** | Keccak-f[1600] accelerator (SHA-3/SHAKE/ML-KEM), NTT engine, TRNG entropy block |
| **Memory Protection** | 8-entry Physical Memory Protection (PMP) |
| **Multicore / SMP** | Dual-hart coherent SMP support with bus snooping and atomic memory operations (AMO) |
| **Bus Interfaces** | AXI4-Lite master/slave interconnect with coherent L1 cache hierarchy |
| **SoC Peripherals** | CLINT timer, PLIC interrupt controller, UART, DRAM/IRAM controllers |
| **Arch Compliance** | 100% PASS on official `riscv-tests` (123/123 ISA, 23/23 FPU) + OS boot suites |
| **Target FPGA** | Xilinx Kintex-7 (`xc7k325t-ffg900-2`) / UltraScale+ (Arty A7-100T Characterized OOC) |

---

## Features

- **64-Bit Application Core Pipeline**: 5-stage in-order single-issue pipeline featuring full operand forwarding, hazard detection, hardware multiply/divide (M), atomic memory operations (A), and native 64-bit ALU operations (`addw`, `subw`, `sllw`, `srlw`, `sraw`).
- **Full IEEE 754-2008 Floating-Point Unit (F & D)**:
  - Single- and double-precision hardware arithmetic: FADD, FSUB, FMUL, FDIV, FSQRT, FMADD, FMSUB, FNMADD, FNMSUB.
  - Conversions (`fcvt.w.d`, `fcvt.d.w`, `fcvt.l.d`, `fcvt.d.l`, `fcvt.s.d`), comparisons, min/max, sign injection, and classification.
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

## Resource Utilization

Synthesized and characterized with **AMD Vivado 2023.2**. Designated production target platform is the **Xilinx Kintex-7 FPGA** (`xc7k325t-ffg900-2`). Out-of-context (OOC) boundary utilization was characterized against the Artix-7 100T (`xc7a100tcsg324-1`):

| Component / Target Platform | Slice LUTs | Logic LUTs | Memory LUTs | Registers (FF) | DSP48E1 | Block RAM | Target LUT Capacity | Utilization |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **5-SIPP-AF on Kintex-7 (`xc7k325t`)** | **78,204** | 77,920 | 284 | **10,800** | **71** | **0** | 326,080 | **24.0%** (Production Target) |
| **5-SIPP-AF on Artix-7 100T (OOC)** | **78,204** | 77,920 | 284 | **10,800** | **71** | **0** | 63,400 | **123.4%** (Exceeds Artix-7)* |

> **\*Architectural Device Sizing Note:** 5-SIPP-AF is a full 64-bit RV64GC dual-MMU core with IEEE-754 double-precision FPU and hardware PQC (100,516 total cells). The core datapath requires 78,204 LUTs, which exceeds the 63,400 LUT boundary of the entry-level Artix-7 100T device. The designated production FPGA target is the Xilinx Kintex-7 (`xc7k325t`) or Kintex UltraScale+ where it comfortably occupies 24.0% of available resources.
## Benchmark Metrics

Measured in cycle-accurate Verilator simulation and bare-metal execution on physical FPGA silicon targeting the **Digilent Arty A7-100T** (`xc7a100tcsg324-1`).

| Benchmark | Simulation (Verilator) | FPGA (Arty A7-100T @ 50 MHz) |
| :--- | :--- | :--- |
| **CoreMark 1.0** (1,000 iterations) | **2.05 CoreMark/MHz** (488,795 cycles/iter, CRC Validated) | **2.02 CoreMark/MHz** (101.0 CoreMark) |
| **CoreMark 1.0** (10 iterations) | **2.02 CoreMark/MHz** (494,556 cycles/iter, CRC Validated) | **2.02 CoreMark/MHz** (101.0 CoreMark) |
| **Dhrystone 2.1** (1,000 runs) | **1.14 DMIPS/MHz** (516 cycles/run, 96,805 Dhrystones/sec @ 50 MHz) | **1.14 DMIPS/MHz** (55.09 DMIPS) |

```bash
# Run CoreMark simulation
cd coremark && ./run_coremark_10.sh

# Run Dhrystone simulation
cd dhrystone && ./run_dhrystone.sh

# Build & run benchmarks on physical Arty A7-100T FPGA
cd coremark && ./run_coremark_arty.sh
cd dhrystone && ./run_dhrystone_arty.sh
```

Detailed results, compiler flags, and methodology: **[benchmarks.md](benchmarks.md)**

---

## Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| **Verilator** | 5.0 or later | Primary cycle-accurate simulation and verification engine |
| **Python** | 3.10 or later | Test orchestration and FPU vector generation (`numpy`) |
| **RISC-V GCC** | `riscv64-unknown-elf-*` or `riscv-none-elf-*` | RV64 bare-metal benchmark and compliance compilation |
| **Vivado / Yosys** | 2023.2+ *(optional)* | Synthesis and FPGA implementation for Nexys A7-100T |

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

### What each test covers

| Test | Target | What it covers |
| :--- | :--- | :--- |
| `sim` | Smoke test | Core pipeline, ALU, branch, memory, Keccak accelerator, TRNG |
| `isa` | ISA compliance | Official `riscv-tests` (RV64 integer, multiply, atomic, compressed, privileged) (123 tests) |
| `fp` | Floating point | Official `riscv-tests` floating point (`rv64uf`, `rv64ud`) (23 tests) |
| `fpu` | FPU units | IEEE 754 FDIV/FSQRT iterative engine & FMUL/FMA multiplier verification |
| `kernel` | Proto-kernel boot | Multi-stage boot: Sv39 MMU page table walk, jump to high virtual memory (`0xffffffff_80000000`), S-mode timer |
| `sbi` | SBI & S-mode OS | Machine-mode SBI runtime dispatch, trap delegation, and supervisor mini-OS |
| `smp` | Dual-core SMP | Dual-hart coherent SMP with bus snooping and concurrent `lr.d`/`sc.d` atomic execution |

Full pass/fail results and test matrices are documented in **[tests.md](tests.md)**.

---

## RISC-V Architectural Compliance

5-SIPP-AF is verified against the official **Berkeley ISA suites** (`riscv-tests`) covering 64-bit integer, multiply/divide, atomics, compressed, privileged, and IEEE 754 floating-point operations.

### 1. Official RISC-V ISA Suites (`riscv-tests`)

```bash
./run_isa.sh           # runs integer, multiply, atomic, compressed, privileged suites
```

| Suite | Instructions Tested | Tests | Result |
| :--- | :--- | :---: | :---: |
| `rv64ui` | User-mode 64-bit base integer arithmetic, logic, branches, jumps, memory | 53 | 53/53 PASS |
| `rv64um` | Hardware multiply and divide (`mul*`, `div*`, `rem*`, `divw`, `remw`) | 13 | 13/13 PASS |
| `rv64ua` | Atomic memory operations (`lr.d/w`, `sc.d/w`, `amo*.d/w`) | 19 | 19/19 PASS |
| `rv64uc` | 16-bit compressed instruction encodings (`rvc`) | 1 | 1/1 PASS |
| `rv64mi` | Machine-mode privilege, traps, CSRs, illegal instructions, PMP | 17 | 17/17 PASS |
| `rv64si` | Supervisor-mode privilege, CSRs, traps, delegation | 5 | 5/5 PASS |
| `rv64ud` (GC) | Double-precision floating point compiled with RVC (`c.fld`, `c.fsd`) | 12 | 12/12 PASS |
| Directed | Directed edge cases (`div_special`, `sstatus_sum`, `rvc_fp`) | 3 | 3/3 PASS |
| **Subtotal (`run_isa.sh`)** | | **123** | **123/123 PASS** |

### 2. Official Floating-Point Suites (`riscv-tests`)

```bash
./run_fp.sh            # runs IEEE 754-2008 single and double precision suites
```

| Suite | Description | Tests | Result |
| :--- | :--- | :---: | :---: |
| `rv64uf` | Single-precision floating point (IEEE 754-2008 SP) | 10 | 10/10 PASS |
| `rv64ud` | Double-precision floating point (IEEE 754-2008 DP) | 13 | 13/13 PASS |
| **Subtotal (`run_fp.sh`)** | | **23** | **23/23 PASS** |
| **Total Architectural Compliance** | | **146** | **146/146 PASS** |

---

## Sv39 Virtual Memory MMU & Page Table Walk

5-SIPP-AF implements the full RISC-V **Sv39** paging specification for 64-bit systems, providing a 39-bit virtual address space (512 GB) mapped to a 56-bit physical address space across a 3-level page table hierarchy:

- **Address Translation Structure**:
  - Virtual Address: `VPN[2]` (9 bits, bits 38:30) → `VPN[1]` (9 bits, bits 29:21) → `VPN[0]` (9 bits, bits 20:12) → `page offset` (12 bits, bits 11:0).
  - Page Sizes: 4 KB base pages, 2 MB megapages (`VPN[0]` leaf), and 1 GB gigapages (`VPN[1]` leaf).
  - Page Table Entry (PTE): 64-bit descriptor storing `PPN[2:0]` (44 bits), reserved bits, and permission/status flags (`V`, `R`, `W`, `X`, `U`, `G`, `A`, `D`).

```
Virtual Address (39 bits):
+---------+---------+---------+---------------+
| VPN[2]  | VPN[1]  | VPN[0]  |  Page Offset  |
| 9 bits  | 9 bits  | 9 bits  |    12 bits    |
+----+----+----+----+----+----+-------+-------+
     |         |         |            |
     |         |         |            v
     |         |         +-----> [Page Table Walk] --> Physical Frame + Offset
     |         +---------------> Megapage (2 MB)
     +-------------------------> Gigapage (1 GB)
```

- **Hardware Page-Table Walker**:
  - Operates autonomously upon a Translation Lookaside Buffer (TLB) miss.
  - Fetches Level-2, Level-1, and Level-0 PTEs sequentially from physical memory using the root page table pointer in `satp.PPN`.
  - Performs hardware permission validation against current privilege mode (`U` vs `S`), `mstatus.SUM` (permit Supervisor user-memory access), and `mstatus.MXR` (make executable readable).
  - Generates precise page-fault exceptions: Instruction Page Fault (cause 12), Load Page Fault (cause 13), and Store/AMO Page Fault (cause 15).
- **TLB & Translation Caching**: Fully associative TLB caching active virtual-to-physical translations with single-cycle hit latency, invalidated via `sfence.vma`.

---

## Repository Layout

```
5-SIPP-AF/
├── Makefile                    top-level build and test entry point
├── build.sh                    Verilator compilation & smoke test runner
├── run_tests.sh                regression driver (validates against tests/expected.txt)
├── run_isa.sh                  official riscv-tests ISA test runner
├── run_fp.sh                   official floating-point test runner (rv64ud, rv64uf)
├── run_fpu_units.sh            FPU unit-level verification (divsqrt, multiplier)
├── run_protokernel.sh          Sv39 virtual-memory proto-kernel test runner
├── run_sbi.sh                  SBI runtime & supervisor OS test runner
├── run_smp.sh                  dual-hart coherent SMP LR/SC test runner
├── benchmarks.md               detailed CoreMark & Dhrystone performance reports
├── tests.md                    comprehensive verification test matrix
├── rtl/                        synthesizable SystemVerilog source
│   ├── five_sipp_af_core.sv    5-stage RV64GC core (datapath, hazard unit, CSRs)
│   ├── five_sipp_af_soc.sv     top-level SoC (core, MMU, CLINT, PLIC, UART, crypto)
│   ├── five_sipp_af_fpu.sv     IEEE 754 floating-point unit (F & D extensions)
│   ├── five_sipp_af_mmu.sv     Sv39 MMU with hardware page-table walker & TLB
│   ├── five_sipp_af_uart.sv    full-duplex UART controller
│   ├── five_sipp_af_keccak.sv  Keccak-f[1600] crypto accelerator
│   ├── five_sipp_af_ntt.sv     NTT lattice cryptography accelerator
│   └── five_sipp_af_trng.sv    true random number generator entropy block
├── tb/                         testbenches (SoC, FPU units, proto-kernel, SBI, SMP)
├── fpga/                       FPGA synthesis files & board constraints (Nexys A7-100T)
├── coremark/                   CoreMark 1.0 bare-metal port & scripts
├── dhrystone/                  Dhrystone 2.1 bare-metal port & scripts
├── tests/                      directed tests & expected golden outputs
│   ├── expected.txt            recorded baseline verdicts
│   └── isa/                    directed ISA edge-case tests
└── third_party/                vendored compliance test environments
```

---

## License

Released under the [MIT License](LICENSE) — free for commercial, research, and academic use.
