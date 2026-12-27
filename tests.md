# 5-SIPP-AF v2: tests

What was run, on which version, with which result, and what was not run. The reference version is commit `e01d000` of `rtl/v2`: it is the
one in the bitstream that ran Linux and the benchmarks on the board. A line without a version means that version.

## On the board (Arty A7-100T, 50 MHz, DDR3)

| Test | Result | Log |
| :--- | :--- | :--- |
| Boot ROM: DDR3 address lines and 1 MB of data | ok | `fpga/arty_linux/results/boot_rom_board_50MHz.uart.txt` |
| DDR3 alone: 256 MB, 4 tests | 0 errors | `fpga/arty_ddr/results/ddr_test_3_50mhz_9578b66.uart.txt` |
| OpenSBI 1.6 and Linux 6.12.123, 11 checks in user space | 0 failed | `fpga/arty_linux/results/linux_first_boot_board_50MHz.uart.txt` |
| Typed commands and power-off under Linux | works | `fpga/arty_linux/results/linux_typed_commands_poweroff_50MHz.uart.txt` |
| CoreMark and Dhrystone from DDR3 | validated, see README | `fpga/arty_linux/results/coremark_*`, `dhrystone_*` |

## In simulation

| Test | Version | Result |
| :--- | :--- | :--- |
| riscv-tests rv64ui, um, ua, uc, uf, ud, mi, si (`-p-`), `verif/top/isa.sh` | `e01d000` | 134 of 135 pass |
| Random programs against Spike, every instruction compared, `verif/top/spike.sh` | `cb95b03` memory system, core before the FIOM change | 640,000 instructions, no difference; 1,661 interrupts injected in part of them |
| Random programs with interrupts against Spike | `e01d000` | 144,000 instructions, no difference |
| Directed privilege test, `verif/top/priv.sh` | `e01d000` | pass, on Spike as well |
| Core without FPU, MMU and caches: random lockstep with our own model, interrupts, faults, random waits, `verif/lockstep` | `2f07b8e` | 6,000,000 instructions, no difference |
| the same, shorter | `a4537cf` | 600,000 instructions with 3,834 interrupts, no difference |
| FPU alone: Berkeley TestFloat | see `verif/v2/fpu` | sampled level 1: no failure |
| Memory system alone: random traffic against a reference model, `verif/v2/mem` | `0f157a5` | 200 of 200 runs pass |
| RISC-V Architectural Certification Tests on the whole design, `verif/act` | `e01d000` | 572 of 579 pass; fixes pending |
| Linux boot on the simulated system, `verif/soc` | `e01d000` | 0 of 11 checks failed (`verif/results/linux_sim_first_boot.txt`) |
| Serial loader of the boot ROM, `verif/soc` | `e01d000` | pass |

The one failure in riscv-tests is `rv64ui-ma_data`: it needs accesses that cross a 64-byte line, which trap by design.

The 7 failures of the certification run (`verif/results/certification_e01d000_first_run.txt`): `scause` keeps only 4 bits of the code instead of
5 (2 tests, a bug); WFI in U-mode ends at once where the reference model expects an illegal instruction (3 tests, both are allowed); the
description of the core stated a reservation of 8 bytes, the cache reserves 64 (2 tests, no fault of the core).

Bugs put in on purpose to check the benches: a store behind a late branch that is not withdrawn, and a branch that never yields to an
interrupt; `verif/lockstep` finds both.

## Not done, or not finished

- Long random runs on the final version. The figures above are short runs on the versions named.
- Random programs with changing PMP settings, and interrupts that interrupt a handler, on the whole design. The second is covered on the core alone.
- Not generated in the comparison with Spike, because both behaviours are legal or configured differently: accesses that cross a line, a
  store-conditional without its load-reserved just before, arbitrary values in `mcause`, WFI, counters.
- Formal verification.
- Bus errors on write-backs (known to be ignored) and other bus masters.

## Figures of the earlier core

See [docs/old-core/tests.md](docs/old-core/tests.md); they do not apply to v2.
