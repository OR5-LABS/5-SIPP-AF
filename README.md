<div align="center">

# 5-SIPP-AF

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV64GC-2ea44f" alt="ISA"/>
  <img src="https://img.shields.io/badge/Linux-boots%20on%20FPGA-2ea44f" alt="Linux"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-2.95-0969da" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-1.81-0969da" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/riscv--arch--test-579%2F579-2ea44f" alt="riscv-arch-test"/>
  <img src="https://img.shields.io/badge/License-MIT-lightgrey" alt="License"/>
</p>

<p align="center">
  <a href="#performance">Performance</a> ·
  <a href="#linux">Linux</a> ·
  <a href="#verification">Verification</a> ·
  <a href="#getting-started">Getting started</a> ·
  <a href="tests.md">Test report</a> ·
  <a href="https://or5.org">or5.org</a> ·
  <a href="https://www.linkedin.com/company/open-risc-v/">LinkedIn</a>
</p>

</div>

**A 64-bit RISC-V application core that boots Linux.** 5-SIPP-AF is an RV64GC core with Sv39 virtual memory, L1 caches and a double-precision FPU, written in SystemVerilog. It runs Linux 6.12 on a Digilent Arty A7-100T with the board's DDR3 memory.

---

## Overview

| | |
| :--- | :--- |
| **ISA** | `RV64IMAFDC_Zicsr_Zifencei_Zicntr` |
| **Privilege** | Machine, Supervisor, User; privileged architecture 1.12 |
| **Pipeline** | 5 stages, in order, single issue |
| **Branch prediction** | Tagged predictor with three history lengths, 128-entry BTB, 8-entry return stack |
| **Virtual memory** | Sv39 with 4 KB, 2 MB and 1 GB pages, 8-entry instruction and data TLBs, hardware page-table walker, 16-bit ASID |
| **Caches** | 16 KB instruction and 16 KB write-back data cache, 4-way, 64-byte lines |
| **Floating point** | Single and double precision, fused multiply-add, division, square root, all rounding modes, subnormals in hardware |
| **Memory protection** | 8-entry PMP, applied to page-table reads as well |
| **Bus** | One AXI4 master, 64-bit data, 32-bit addresses |
| **Target FPGA** | Digilent Arty A7-100T |

---

## Features

- **Low load-use cost:** an instruction that needs the result of the load or multiplication just before it executes on a second ALU in the memory stage instead of waiting
- **Fast integer arithmetic:** pipelined 64-bit multiplier in 12 DSP blocks; divider with two bits per cycle and early finish
- **Compact FPU:** one shared datapath for both precisions, 5,067 LUTs and 9 DSP blocks
- **Complete Linux system:** DDR3 controller interface with its own clock domain, UART, PLIC, timer and a boot ROM with a serial loader
- **Clean RTL:** SystemVerilog without vendor primitives in the core

---

## Performance

Measured on the Arty A7-100T at 70.18 MHz, **code and data in DDR3**, caches on, GCC 14.2.0. Each CoreMark run takes 12 seconds.

| Benchmark | `rv64ima` | `rv64imac` |
| :--- | :---: | :---: |
| CoreMark | **2.953 CoreMark/MHz** | **2.909 CoreMark/MHz** |
| Dhrystone 2.1, no inlining | **1.812 DMIPS/MHz** | **1.756 DMIPS/MHz** |

Board logs: [fpga/arty_linux/results/](fpga/arty_linux/results/).

---

## FPGA Implementation

Placed and routed with AMD Vivado 2023.2 for the Artix-7 `xc7a100tcsg324-1` (slowest speed grade). Timing is met at 70.18 MHz with 0.48 ns to spare; a 74.77 MHz build also meets timing and passes the same board tests.

| | LUTs | DSP blocks | Block RAM (36 Kb / 18 Kb) |
| :--- | ---: | ---: | ---: |
| **Core** with FPU, MMU, PMP and caches | **16,933** | 21 | 8 / 8 |
| FPU | 5,067 | 9 | 0 |
| Caches, TLBs, page-table walker, PMP | 3,827 | 0 | 8 / 8 |
| Whole Linux system with DDR3 controller | 23,047 | 21 | 12 / 8 |

---

## Linux

OpenSBI 1.6 and Linux 6.12.123 boot to user space on the board in about three seconds after loading. The system runs an interactive console and passes a self-test of process creation, page faults, copy on write, floating-point state across context switches, signals and timers.

```
Linux 6.12.123 riscv64, user space is running (pid 1)
isa             : rv64imafdc_zicntr_zicsr_zifencei_zca_zcd
mmu             : sv39
...
INIT: 0 checks failed
```

---

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests (`riscv-arch-test`, Sail reference) | **579 / 579** |
| Random programs compared with Spike, whole design | 8 million instructions, 21,251 interrupts, no difference |
| Random-instruction lockstep, core alone | 6 million instructions, 37,408 interrupts, 0 mismatches |
| Memory system against a reference model | 200 / 200 runs of 200,000 cycles |
| Fault injection in the memory system | 61 / 61 faults detected |
| FPU, TestFloat level 1, all rounding modes | 247.5 million vectors, 0 failures |
| Upstream `riscv-tests` | 134 / 135 |
| Hardware | Linux, CoreMark and Dhrystone on the Arty A7-100T |

The full test report, with the versions, commands and logs behind each result, is in [tests.md](tests.md).

---

## Getting Started

Linux on the board needs Vivado 2023.2, a `riscv64-linux-gnu` GCC, and the sources of OpenSBI 1.6 and Linux 6.12:

```bash
bash fpga/arty_linux/rtl/mkrom.sh bootrom.mem
vivado -mode batch -source fpga/arty_linux/build.tcl -tclargs $PWD $PWD/build/arty $PWD/bootrom.mem 14.25 70175439
bash sw/linux/build_kernel.sh <linux source> build/kernel
CLK_HZ=70175439 bash sw/linux/build_fw.sh <opensbi source> build/kernel/k/arch/riscv/boot/Image build/fw
python3 fpga/arty_linux/load.py /dev/ttyUSB1 build/fw/fw.bin       # then program build/arty/arty_linux.bit; loading takes about 35 s
```

---

## Integration Notes

- Accesses that cross a 64-byte line trap and are emulated by software; OpenSBI does this. Misaligned accesses within a line run in hardware, misaligned atomics always trap.
- The page-table A and D bits are managed by software (Svade).
- The caches do not observe other bus masters; use `FENCE.I` for software cache maintenance.
- Bus errors on reads and uncached accesses give an access fault; an error on the write-back of a cache line is not reported.

Interfaces between core, FPU and memory system: [docs/V2_ARCHITECTURE.md](docs/V2_ARCHITECTURE.md).

---

## Repository Layout

```
rtl/v2/af2_top.sv          the core with its AXI4 port; af2_*.sv in the same directory belong to it
docs/V2_ARCHITECTURE.md    interfaces between core, FPU and memory system
fpga/arty_linux            Linux system for the Arty A7-100T: UART, PLIC, timer, boot ROM with serial loader
fpga/arty_ddr              DDR3 controller (Xilinx MIG), clock crossing and memory test
fpga/arty_bench            the core with block RAM, CoreMark and Dhrystone
sw/linux                   kernel configuration, first process, device tree, firmware build
verif                      test benches
```

The RTL in `rtl/v2` is the second generation of 5-SIPP-AF. Documents of the first one are in [docs/old-core](docs/old-core).

---

## License

[MIT License](LICENSE). The DDR3 controller is generated by Vivado and is under the AMD/Xilinx licence; it is not part of this repository.
