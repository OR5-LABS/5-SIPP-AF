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
L1 caches. It boots Linux on a Digilent Arty A7-100T at 70 MHz with the board's DDR3.

The RTL is in `rtl/v2`: it is the second version, written new. For the first one see [The earlier core](#the-earlier-core).

## Results

Version: commit `b9d7e1f` of `rtl/v2`. It has passed the complete test round described in [tests.md](tests.md).

All figures are measured on a Digilent Arty A7-100T (xc7a100t-1) at 70.18 MHz, code and data in DDR3, 16 KB instruction cache and 16 KB
data cache, GCC 14.2.0. Console logs: [fpga/arty_linux/results/b9d7e1f_70MHz](fpga/arty_linux/results/b9d7e1f_70MHz).

| | rv64ima | rv64imac |
| :--- | ---: | ---: |
| CoreMark/MHz (2,500 iterations, 12 s) | 2.953 | 2.909 |
| DMIPS/MHz (Dhrystone 2.1, no inlining, 3,000,000 runs) | 1.812 | 1.756 |

For comparison, published figures of SHAKTI C-class: CoreMark/MHz 2.84 (rv64imac) to 2.90 or 2.91 (rv64ima), DMIPS/MHz 1.68 to
1.72. Those are its authors' numbers; we did not run that core. Compiler and memory system differ between the two.

| Implementation, Vivado 2023.2, place and route for 70.18 MHz | LUT | DSP | Block RAM (36 Kb / 18 Kb) |
| :--- | ---: | ---: | ---: |
| Core with FPU, MMU, PMP and caches (`af2_top`) | 16,933 | 21 | 8 / 8 |
| of these: FPU | 5,067 | 9 | 0 |
| of these: caches, TLBs, page-table walker, PMP | 3,827 | 0 | 8 / 8 |
| Whole Linux system with DDR3 controller, timing met with 0.48 ns to spare | 23,047 | 21 | 12 / 8 |

A build for 74.77 MHz also meets timing, with only 0.01 ns to spare, and passes the same round on the board
([logs](fpga/arty_linux/results/b9d7e1f_75MHz)). 70.18 MHz is the recommended clock.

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

RTL commit `b9d7e1f`. All tests are simulations except the last line.

| Test | Result |
| :--- | :--- |
| RISC-V certification tests (`riscv-arch-test`, expected results from the Sail model) | **579 of 579** |
| Random programs compared with Spike, whole design | 8,000,000 instructions in 400 programs, half of them with interrupts (21,251 taken), no difference |
| Random programs in lockstep with an instruction-set model, core alone | 6,000,000 instructions, 37,408 interrupts, 0 mismatches |
| Upstream `riscv-tests` | 134 of 135; the one failure needs accesses that cross a cache line, which trap by design |
| Memory system alone, random traffic against a reference model | 200 of 200 runs of 200,000 cycles |
| Faults put into the memory system on purpose | 61 of 61 found |
| FPU, TestFloat level 1, all rounding modes | 247,530,864 vectors, 0 failures |
| Arty A7-100T, 70.18 and 74.77 MHz | Linux boots with 0 checks failed; CoreMark and Dhrystone validated |

Not covered: formal checks, bus errors on write-backs, other bus masters. Details, commands and open points: [tests.md](tests.md).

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
vivado -mode batch -source fpga/arty_linux/build.tcl -tclargs $PWD $PWD/build/arty $PWD/bootrom.mem 14.25 70175439
bash sw/linux/build_kernel.sh <linux source> build/kernel
CLK_HZ=70175439 bash sw/linux/build_fw.sh <opensbi source> build/kernel/k/arch/riscv/boot/Image build/fw
python3 fpga/arty_linux/load.py /dev/ttyUSB1 build/fw/fw.bin       # then program build/arty/arty_linux.bit; loading takes about 35 s
```

## The earlier core

The first version of 5-SIPP-AF is no longer in this branch; its last state here is commit `00f6ede`. It is not recommended: among other
faults it computes wrong single-precision results near zero, its caches were never connected, and its random number generator is predictable.
[docs/old-core](docs/old-core) keeps its documents, with a list of statements that turned out to be wrong. It had parts that v2 does not
have: a two-core configuration, and Keccak and NTT accelerators.

## License

[MIT License](LICENSE). The DDR3 controller is generated by Vivado and is under the AMD/Xilinx licence; it is not part of this repository.
