<div align="center">

# 5-SIPP-AF

<p align="center">
  <img src="https://img.shields.io/badge/ISA-RV64GC-green" alt="ISA"/>
  <img src="https://img.shields.io/badge/Linux-boots%20on%20Arty%20A7--100T-blue" alt="Linux"/>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <a href="https://www.linkedin.com/company/open-risc-v/"><img src="https://img.shields.io/badge/LinkedIn-Follow-0077B5" alt="LinkedIn Follow"/></a>
  <a href="https://or5.org"><img src="https://img.shields.io/badge/Visit-or5.org-brightgreen?logo=google-chrome" alt="Visit or5.org"/></a>
</p>

</div>

A 64-bit RISC-V application core in SystemVerilog: RV64GC, five stages in order, machine, supervisor and user mode, Sv39,
L1 caches. It boots Linux on a Digilent Arty A7-100T at 50 MHz with the board's DDR3.

This README describes version 2 (`rtl/v2`). The earlier core is still in `rtl/core` and `rtl/soc`; see [The earlier core](#the-earlier-core).

## Results

All figures are measured. Unless stated otherwise: commit `e01d000` of `rtl/v2`, Arty A7-100T (xc7a100t-1), 50 MHz, code and data
in DDR3, 16 KB instruction cache and 16 KB data cache, GCC 14.2.0. Console logs: [fpga/arty_linux/results](fpga/arty_linux/results).

| | rv64ima | rv64imac |
| :--- | ---: | ---: |
| CoreMark/MHz (2,500 iterations, 17 and 16 s) | 2.954 | 2.909 |
| DMIPS/MHz (Dhrystone 2.1, no inlining, 2,000,000 runs) | 1.812 | 1.756 |

For comparison, published figures of SHAKTI C-class: CoreMark/MHz 2.84 (rv64imac) to 2.90 or 2.91 (rv64ima), DMIPS/MHz 1.68 to
1.72. Those are its authors' numbers; we did not run that core. Compiler and memory system differ between the two.

| Implementation, Vivado 2023.2 | LUT | DSP | Block RAM (36 Kb / 18 Kb) | Clock |
| :--- | ---: | ---: | ---: | :--- |
| Core with FPU, MMU, PMP and caches (`af2_top`) | 17,088 | 21 | 8 / 8 | |
| of these: FPU | 5,127 | 9 | 0 | |
| of these: caches, TLBs, page-table walker, PMP | 4,007 | 0 | 8 / 8 | |
| Whole Linux system with DDR3 controller | 23,174 | 21 | 12 / 8 | 50 MHz, met with 1.16 ns to spare |

The highest clock is not final. A quick place and route of a newer version of the core with block RAM reached 76.3 MHz; that version
has not passed the full tests and has not run on a board.

Linux 6.12.123 with OpenSBI 1.6 boots to user space. Its first process checks fork, page faults, copy on write, floating-point state across
context switches, signals, timers, misaligned accesses and memory: 0 checks failed, on the board and in simulation.

## What is in it

- **ISA:** RV64IMAFDC, Zicsr, Zifencei, Zicntr. Privileged architecture 1.12: M, S and U mode, trap delegation, vectored traps.
- **Pipeline:** IF, ID, EX, MEM, WB, one instruction per cycle. Tagged branch predictor with three history lengths, 128-entry branch target
  buffer, 8-entry return stack; a misprediction costs three cycles. An instruction that needs the result of the load or multiplication
  just before it executes in MEM on a second ALU instead of waiting.
- **Multiply and divide:** 64-bit multiplier in 12 DSP blocks, pipelined; divider with two bits per cycle and early end.
- **FPU:** one shared datapath for single and double precision, fused multiply-add, division and square root, all five rounding modes,
  subnormal operands and results. One operation at a time.
- **MMU:** Sv39 with 4 KB, 2 MB and 1 GB pages, separate 8-entry TLBs, shared hardware walker, 16-bit ASID. The A and D bits are not set by
  hardware: a clear bit gives a page fault (Svade).
- **Caches:** 16 KB instruction and 16 KB write-back data cache, 4-way, 64-byte lines.
- **PMP:** 8 entries, 4 KB grain, page-table reads included.
- **Bus:** one AXI4 master, 64-bit data, 32-bit addresses.

## What is not in it

- **Accesses that cross a 64-byte line trap.** Software must emulate them; OpenSBI does. Misaligned accesses inside a line run in hardware,
  misaligned atomics always trap.
- **No debug module and no hardware breakpoints.** The trigger registers read as zero.
- **A bus error on the write-back of a cache line is ignored.** Bus errors on reads and on uncached accesses give an access fault.
- **One core only.** The caches do not watch the bus: other bus masters need software cache maintenance, for which there is only FENCE.I.
- SFENCE.VMA empties both TLBs, whatever its operands are.
- No event counters (`mhpmcounter` reads zero), no Sstc, no vector or bit-manipulation instructions, no cryptography.
- Physical addresses above 32 bits give an access fault.

## Verification

RISC-V Architectural Certification Tests: 572 of 579 pass on `e01d000`; the fixes for the failures are pending. riscv-tests: 134 of 135.
Details, commands and open points: [tests.md](tests.md).

## Using it

```
rtl/v2/af2_top.sv          the core with its AXI4 port; af2_*.sv in the same directory belong to it
docs/V2_ARCHITECTURE.md    interfaces between core, FPU and memory system
fpga/arty_linux            Linux system for the Arty A7-100T: UART, PLIC, timer, boot ROM with serial loader
fpga/arty_ddr              DDR3 controller (Xilinx MIG), clock crossing and memory test
fpga/arty_bench            the core with block RAM, CoreMark and Dhrystone
sw/linux                   kernel configuration, first process, device tree, firmware build
verif                      test benches
```

Linux on the board, with Vivado 2023.2, a riscv64-linux-gnu GCC, and the sources of OpenSBI 1.6 and Linux 6.12:

```bash
bash fpga/arty_linux/rtl/mkrom.sh bootrom.mem
vivado -mode batch -source fpga/arty_linux/build.tcl -tclargs $PWD build/arty $PWD/bootrom.mem
bash sw/linux/build_kernel.sh <linux source> build/kernel
bash sw/linux/build_fw.sh <opensbi source> build/kernel/k/arch/riscv/boot/Image build/fw
python3 fpga/arty_linux/load.py /dev/ttyUSB1 build/fw/fw.bin       # then program build/arty/arty_linux.bit; loading takes about 35 s
```

## The earlier core

`rtl/core`, `rtl/soc`, `shared`, `tb`, `programs` and the `run_*.sh` scripts belong to the first version of 5-SIPP-AF. It is not maintained and
not recommended: among other faults it computes wrong single-precision results near zero, its caches were never connected, and its random
number generator is predictable. [docs/old-core](docs/old-core) keeps its documents, with a list of statements that turned out to be wrong.
It also has parts that v2 does not have: two cores with coherent memory, and Keccak and NTT accelerators.

## License

[MIT License](LICENSE). The DDR3 controller is generated by Vivado and is under the AMD/Xilinx licence; it is not part of this repository.
