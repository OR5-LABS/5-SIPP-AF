# 5-SIPP-AF v2: tests

What was run, on which version, with which result, and what was not run. Version: commit `b9d7e1f` of `rtl/v2`. A line that names another
commit was run on that one.

## On the board (Arty A7-100T, 70.18 MHz, DDR3)

Logs: `fpga/arty_linux/results/b9d7e1f_70MHz`. The same steps also pass at 74.77 MHz (`b9d7e1f_75MHz`), where timing has only 0.01 ns to spare.

| Test | Result |
| :--- | :--- |
| Boot ROM: DDR3 address lines and 1 MB of data | ok |
| OpenSBI 1.6 and Linux 6.12.123, 11 checks in user space | 0 failed |
| Typed commands, the same checks again, power-off | works |
| CoreMark and Dhrystone from DDR3, rv64ima and rv64imac | validated; figures in README |
| DDR3 controller alone: 256 MB, 4 tests, 50 MHz core clock (`9578b66`) | 0 errors (`fpga/arty_ddr/results`) |

## In simulation

Log: `verif/results/final_round_b9d7e1f.txt`.

| Test | Result |
| :--- | :--- |
| RISC-V Architectural Certification Tests, `verif/act`: Sm, S, U, interrupts, exceptions, PMP, Sv39, IMAFDC, Zicsr, Zifencei, Zicntr | 579 of 579 pass |
| riscv-tests rv64ui, um, ua, uc, uf, ud, mi, si (`-p-`), `verif/top/isa.sh` | 134 of 135 pass |
| Random programs against Spike, every instruction compared, `verif/top/spike.sh` | 200 programs, 4,000,000 instructions, no difference |
| The same with interrupts injected at random times | 200 programs, 4,000,000 instructions, 21,251 interrupts, no difference |
| Core without FPU, MMU and caches: random lockstep with our own model, interrupts, faults, random waits, `verif/lockstep` | 6,000,000 instructions, 37,408 interrupts, no difference |
| Directed privilege test, `verif/top/priv.sh` | pass, on Spike as well |
| Memory system alone: random traffic against a reference model, `verif/v2/mem` (`4e6a5d2`, same memory sources; `verif/results/mem_4e6a5d2_full.txt`) | 200 of 200 runs pass, 40,091,380 cycles |
| The same with 61 faults put into copies of the memory system, one at a time | all 61 found; 3 of them only after the bench was extended |
| FPU alone, Berkeley TestFloat, full level 1, `verif/v2/fpu` (`ef2f562`, same FPU sources; `verif/results/fpu_testfloat_level1_ef2f562.txt`) | 247,530,864 vectors, 0 failures |

The failure in riscv-tests is `rv64ui-ma_data`: it needs accesses that cross a 64-byte line, which trap by design; OpenSBI emulates them.

`verif/ci.sh` runs lint, a short lockstep and the privilege test in about two minutes. The CI job uses it; it has not run on GitHub yet.

### What the tests found

- Certification, first full run on `e01d000`: 572 of 579 (`verif/results/certification_e01d000_first_run.txt`). `scause` kept 4 bits of the code instead
  of 5: a bug, fixed. WFI in U-mode ended at once: allowed, but changed to an illegal instruction. The description of the core stated a reservation of
  8 bytes, the cache reserves 64: description corrected.
- The certification framework itself pointed out that `menvcfg.FIOM` must be writable: fixed before that run.
- Bugs put in on purpose to check `verif/lockstep`: a store behind a late branch that is not withdrawn, and a branch that never yields to an interrupt.
  Both are found.

## Not covered

- Random programs that change PMP settings, and interrupts that interrupt a handler, on the whole design. The first is covered by the certification
  tests, the second on the core alone.
- Not generated in the comparison with Spike, because both behaviours are legal or configured differently: accesses that cross a line, a
  store-conditional without its load-reserved just before, WFI, counters.
- Formal verification.
- Bus errors on write-backs (known to be ignored) and other bus masters.

## Figures of the earlier core

See [docs/old-core/tests.md](docs/old-core/tests.md); they do not apply to v2.
