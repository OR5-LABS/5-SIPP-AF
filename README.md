<div align="center">

# 5-SIPP-AF

**A 64-bit RISC-V application core that runs Linux: RV64GC, five stages in order, with MMU, FPU and caches**

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV64GC-orange?style=flat" alt="ISA"/>
  <img src="https://img.shields.io/badge/Pipeline-5--stage%20in--order-purple?style=flat" alt="Pipeline"/>
  <img src="https://img.shields.io/badge/CoreMark%2FMHz-2.95-0969da?style=flat" alt="CoreMark/MHz"/>
  <img src="https://img.shields.io/badge/DMIPS%2FMHz-1.81-0969da?style=flat" alt="DMIPS/MHz"/>
  <img src="https://img.shields.io/badge/Artix--7-70%20MHz-0969da?style=flat" alt="Artix-7 clock"/>
  <a href="https://github.com/OR5-LABS/5-SIPP-AF/actions/workflows/ci.yml"><img src="https://github.com/OR5-LABS/5-SIPP-AF/actions/workflows/ci.yml/badge.svg" alt="CI"/></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-green?style=flat" alt="License: MIT"/></a>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5?style=flat" alt="LinkedIn"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?style=flat" alt="or5.org"/></a>
</p>

</div>

![Block diagram of 5-SIPP-AF: five pipeline stages, caches, page-table walker and floating-point unit](diagram.svg)

## Overview

5-SIPP-AF is a single-issue, in-order RV64GC core with Sv39 virtual memory, a floating-point unit for both precisions, physical memory protection and first-level caches behind one AXI4 port. It boots Linux 6.12 on a Digilent Arty A7-100T with the board's DDR3 memory. The repository contains the core, a complete Linux system for the board and all test benches.

| | |
| :--- | :--- |
| **ISA** | `RV64IMAFDC_Zicsr_Zifencei_Zicntr` |
| **Pipeline** | 5 stages (`IF`, `ID`, `EX`, `MEM`, `WB`), in order, single issue |
| **Branch prediction** | Tagged predictor with three history lengths, 128-entry BTB, 8-entry return stack |
| **Virtual memory** | Sv39 with 4 KB, 2 MB and 1 GB pages, 8-entry instruction and data TLBs, hardware page-table walker, 16-bit ASID |
| **Caches** | 16 KB instruction and 16 KB write-back data cache, 4-way, 64-byte lines |
| **Floating point** | Single and double precision, fused multiply-add, division, square root, five rounding modes, subnormals in hardware |
| **Privilege modes** | Machine, Supervisor, User; privileged architecture 1.12; 8-entry PMP |
| **Interrupts** | Machine timer, software and external; supervisor external; delegation to supervisor mode |
| **Memory interface** | One AXI4 master, 64-bit data, 32-bit addresses |
| **Debug** | Retired-instruction trace port |
| **Target FPGA** | Digilent Arty A7-100T (`xc7a100tcsg324-1`) |

## Features

- **Late ALU:** a branch or ALU instruction that needs the result of the load or multiplication just before it executes in the memory stage and does not wait
- **Integer arithmetic:** pipelined 64-bit multiplier in 12 DSP blocks, divider with two bits per cycle and early finish
- **Floating point:** one shared datapath for both precisions, 9 DSP blocks
- **Cache hits in one cycle:** virtual tags answer a repeated access before the TLB
- **Memory protection:** PMP rules apply to instruction fetch, data and page-table reads
- **Linux system:** DDR3 interface with its own clock domain, UART, PLIC, timer and a boot ROM with serial loader
- **Plain SystemVerilog:** the core uses no vendor primitives

## Performance

Arty A7-100T at 70.18 MHz, code and data in DDR3, caches on, GCC 14.2.0.

| Benchmark | `rv64ima` | `rv64imac` |
| :--- | :---: | :---: |
| CoreMark | **2.953 CoreMark/MHz** | **2.909 CoreMark/MHz** |
| Dhrystone 2.1, no inlining | **1.813 DMIPS/MHz** | **1.757 DMIPS/MHz** |

## FPGA Implementation

The core inside the Linux system, placed and routed with AMD Vivado 2023.2, Artix-7 speed grade -1.

| | Core | Linux system with DDR3 |
| :--- | :---: | :---: |
| Clock | 70.18 MHz | 70.18 MHz |
| LUTs | 16,933 | 23,047 |
| Registers | 7,574 | 13,491 |
| DSP blocks | 21 | 21 |
| Block RAM (36 Kb / 18 Kb) | 8 / 8 | 12 / 8 |

## Verification

| Method | Result |
| :--- | :--- |
| RISC-V architecture tests, Sail reference | 579 / 579 |
| Random programs compared with Spike | 8,000,000 instructions, 0 differences |
| Memory system against a reference model | 200 / 200 runs, 61 / 61 planted faults found |
| FPU, Berkeley TestFloat level 1 | 247,530,864 vectors, 0 failures |
| All 2<sup>30</sup> 32-bit and all 16-bit instruction codes | 0 decoding errors |

Full report: [tests.md](tests.md)

## Linux

5-SIPP-AF boots Linux to an interactive console in less than three seconds after loading.

| | |
| :--- | :--- |
| **Kernel** | Linux 6.12.123, `rv64imafdc`, Sv39 |
| **Firmware** | OpenSBI 1.6 |
| **System** | 256 MB DDR3, UART, PLIC, timer, boot ROM with serial loader |
| **Clock** | 70.18 MHz |
| **Self-test at boot** | Processes, page faults, copy on write, floating-point state, signals, timers: all pass |

## Getting Started

### Requirements

| Tool | Version | Purpose |
| :--- | :--- | :--- |
| Verilator | 5.036 | Simulation |
| RISC-V GCC, bare metal | 14.2 | Test programs and benchmarks |
| `riscv64-linux-gnu` GCC, `dtc` | 13.3 (GCC) | Boot ROM, kernel, firmware |
| Python | 3 | Serial loader, image tools |
| Vivado | 2023.2 | FPGA builds |
| OpenSBI, Linux sources | 1.6, 6.12 | Linux system |

### Run the tests

```bash
bash verif/ci.sh build/ci
```

Runs lint, random programs in lockstep and the privilege test.

### Boot Linux on the Arty A7-100T

**1. Build the bitstream**

```bash
bash fpga/arty_linux/rtl/mkrom.sh bootrom.mem

vivado -mode batch -source fpga/arty_linux/build.tcl -tclargs \
    $PWD $PWD/build/arty $PWD/bootrom.mem 14.25 70175439
```

The last two values are the clock divider (1000 MHz / 14.25) and the core clock in Hz.

**2. Build the kernel and the firmware**

```bash
export LINUX=/path/to/linux-6.12
export OPENSBI=/path/to/opensbi-1.6

bash sw/linux/build_kernel.sh $LINUX build/kernel

CLK_HZ=70175439 bash sw/linux/build_fw.sh $OPENSBI \
    build/kernel/k/arch/riscv/boot/Image build/fw
```

**3. Load and start**

```bash
python3 fpga/arty_linux/load.py /dev/ttyUSB1 build/fw/fw.bin
```

Start the loader first, then program `build/arty/arty_linux.bit`. Loading takes about 35 seconds; the Linux console then appears in the same terminal.

## Integration

| Item | Behaviour |
| :--- | :--- |
| Top module | `af2_top`; parameters `RESET_PC` (`0x8000_0000`), `HART_ID` (0), `FETCH_UNC_END` (`0x8000_0000`) |
| Address map | Main memory from `0x8000_0000`, cached; device space below it, uncached |
| Misaligned accesses | In hardware within a 64-byte line; line crossings trap and OpenSBI emulates them |
| Page-table A and D bits | Managed by software (Svade) |
| PMP granularity | 4 KB |
| `FENCE.I` | Writes the data cache back to memory and empties the instruction cache |
| Buffers shared with other bus masters | Placed in the uncached space below `0x8000_0000` |
| Bus errors | Reads and uncached accesses give an access fault; write-back responses are not evaluated |

## Repository Layout

```text
5-SIPP-AF/
├── rtl/v2/                 the core
│   ├── af2_top.sv          top module with the AXI4 port
│   ├── af2_core.sv         pipeline
│   ├── af2_fpu.sv          floating-point unit
│   ├── af2_tage.sv         branch predictor
│   └── af2_mem_*.sv        caches, TLBs, page-table walker, PMP
├── fpga/
│   ├── arty_linux/         Linux system, build script, serial loader
│   ├── arty_ddr/           DDR3 interface and memory test
│   └── arty_bench/         CoreMark and Dhrystone from block RAM
├── sw/linux/               kernel configuration, device tree, firmware build
├── verif/                  test benches
└── tests.md                test report
```

## Documentation

- [tests.md](tests.md): test report
- [fpga/arty_ddr/README.md](fpga/arty_ddr/README.md): DDR3 interface and memory test

## License

[MIT License](LICENSE). The DDR3 controller is generated by Vivado under the AMD/Xilinx licence.
