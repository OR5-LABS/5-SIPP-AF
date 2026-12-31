# Test report: 5-SIPP-AF

## 1. Summary

RTL under test: commit `b9d7e1f` of `rtl/v2`; later commits change comments only. Results that carry another commit used the same source files of the unit
under test. Simulator: Verilator 5.036. Compiler: GCC 14.2.0 for benchmarks.

| Test | What it checks | Amount | Result | Section |
| :--- | :--- | :--- | :--- | :---: |
| `verif/ci.sh` | Lint, short lockstep, privilege test | 300,000 instructions | pass | [2](#2-repository-regression) |
| Directed privilege test | Privilege controls, legal CSR values | 1 program, 2 memory delays | pass | [3](#3-directed-tests) |
| RISC-V architecture tests | Instructions, traps, PMP, Sv39 | 579 programs | 579 / 579 | [4](#4-risc-v-architecture-tests) |
| Random programs against Spike | Every completed instruction of the whole design | 8,000,000 instructions | 0 differences | [5](#5-random-programs) |
| Random lockstep, integer core | Traps, interrupts, delegation, wait states | 6,000,000 instructions | 0 differences | [5](#5-random-programs) |
| Upstream `riscv-tests` | Basic function of every instruction | 135 programs | 134 / 135 | [6](#6-upstream-riscv-tests) |
| Memory system | Caches, TLBs, walker, PMP against a model | 40,091,380 cycles | 200 / 200 runs | [7](#7-memory-system) |
| FPU | Berkeley TestFloat level 1 | 247,530,864 vectors | 0 failures | [8](#8-floating-point-unit) |
| Instruction codes | Decoder, every 32-bit and 16-bit code | 2<sup>30</sup> + all 16-bit codes | 0 errors | [9](#9-all-instruction-codes) |
| Planted faults | Quality of the benches | 61 + 46 + 2 | all found | [10](#10-planted-faults) |
| Linux, OP-TEE, DDR3 on the board | Whole system | see section | pass | [11](#11-board) |
| CoreMark, Dhrystone on the board | Speed | 4 programs, 2 clocks | validated | [11](#11-board) |

## 2. Repository regression

`verif/ci.sh` runs in a few minutes; the CI job (`.github/workflows/ci.yml`) uses it.

| Step | What it checks | Result |
| :--- | :--- | :--- |
| Lint | `verilator --lint-only -Wall` over the whole core | pass |
| Lockstep | 3 feature sets, 20 seeds each, 5,000 instructions per seed | 300,000 instructions, 0 differences |
| Privilege test | `verif/top/priv.sh`, memory delay 2 and 30 cycles | pass |

## 3. Directed tests

`verif/top/priv_test.S` runs on the RTL and on Spike; both pass.

| Part | Checks |
| :--- | :--- |
| Legal values | `mstatus`, `medeleg`, `mideleg`, `sie`, `sip`, `satp`, `scause`, `mcause`, `stval`, `sepc` and others keep legal values only |
| Privilege controls | TSR, TW, TVM, MXR, SUM and MPRV, with accesses in U-mode and S-mode |
| Traps | `WFI` in U-mode, `SRET`, `SFENCE.VMA` and `satp` accesses under the control bits, cause of the first trap |

`verif/v2/mem/tb_lat.cpp` holds the directed checks of the memory system:

| Check | Result |
| :--- | :--- |
| Hit latency | load, store, fetch 1 cycle; SC and AMO 3 cycles |
| 64 loads back to back | 64 cycles |
| A superpage replaces a page table before `SFENCE.VMA` | old or new translation, never a mixture |
| A read-only page is replaced before `SFENCE.VMA` | pass |
| Two TLB entries for one address | pass |
| Virtual tags after 8 fences; fetch during `SFENCE.VMA` | pass |

## 4. RISC-V architecture tests

Suite: `riscv-arch-test` at `ff048d2`; expected values from the Sail model. Configuration: [verif/act/mkconfig.py](verif/act/mkconfig.py), M/S/U
modes, Sv39, 8 PMP entries, reservation of 64 bytes. Runner: `verif/act/run.sh`.

| Group | Passed | | Group | Passed |
| :--- | :---: | :--- | :--- | :---: |
| I | 51 / 51 | | Exceptions | 10 / 10 |
| M | 13 / 13 | | Interrupts | 47 / 47 |
| Zmmul | 5 / 5 | | PMP | 74 / 74 |
| Zaamo | 18 / 18 | | Machine mode (Sm) | 30 / 30 |
| Zalrsc | 4 / 4 | | Supervisor mode (S) | 10 / 10 |
| F | 84 / 84 | | User mode (U) | 10 / 10 |
| D | 116 / 116 | | Sv39 (Sv) | 51 / 51 |
| Zca | 32 / 32 | | Svade | 2 / 2 |
| Zcd | 4 / 4 | | Svbare | 3 / 3 |
| Zicsr | 6 / 6 | | Sstvala | 3 / 3 |
| Zicntr | 2 / 2 | | Sstvecd | 1 / 1 |
| Zifencei | 1 / 1 | | Ssu64xl | 1 / 1 |
| | | | ZicsrF | 1 / 1 |

**Total: 579 / 579.**

## 5. Random programs

### Whole design against Spike

`verif/top/gen.cpp` writes random RV64GC programs, `verif/top/spike.sh` runs them on `af2_top` and on Spike. Every completed instruction is
compared: address, encoding, integer or floating-point result. Memory answers after 20 cycles plus a random delay of up to 9. In the
second half of the table interrupts arrive at random, on average every 200 cycles.

| Seeds | Content | Programs | Instructions | Exceptions | Interrupts | Differences |
| :--- | :--- | ---: | ---: | ---: | ---: | :---: |
| 1000 to 1039 | F, D, atomics, exceptions | 40 | 800,000 | 5,184 | 0 | 0 |
| 1000 to 1039 | + self-modifying code with `FENCE.I` | 40 | 800,000 | 4,748 | 0 | 0 |
| 1000 to 1039 | + U and S mode, `FENCE.I`, data over 26 pages | 40 | 800,000 | 12,478 | 0 | 0 |
| 1000 to 1039 | + Sv39 with random permissions, data over 26 pages | 40 | 800,000 | 12,983 | 0 | 0 |
| 1000 to 1039 | + Sv39, `FENCE.I`, reserved rounding modes | 40 | 800,000 | 14,380 | 0 | 0 |
| 2000 to 2039 | F, D, atomics | 40 | 800,000 | 0 | 1,153 | 0 |
| 2000 to 2039 | + exceptions | 40 | 800,000 | 5,170 | 1,761 | 0 |
| 2000 to 2039 | + U and S mode, data over 26 pages | 40 | 800,000 | 12,572 | 6,345 | 0 |
| 2000 to 2039 | + Sv39 | 40 | 800,000 | 12,424 | 5,606 | 0 |
| 2000 to 2039 | + Sv39, `FENCE.I` | 40 | 800,000 | 11,446 | 6,386 | 0 |
| **Total** | | **400** | **8,000,000** | | **21,251** | **0** |

### Integer core against an independent model

`verif/lockstep`: RV64IMAC in M, S and U mode with a model written from the ISA manuals. Random programs with trap delegation, interrupts, access faults,
misaligned accesses and wait states on both ports.

| Seeds | Instructions | below M-mode | Traps | Interrupts | Memory compares | Differences |
| :--- | ---: | ---: | ---: | ---: | ---: | :---: |
| 100000 to 100699 | 4,200,000 | 1,193,055 | 112,517 | 30,524 | 3686 | 0 |
| 200000 to 200199 | 1,200,000 | 301,295 | 32,899 | 6,884 | 1024 | 0 |
| 300000 to 300099 | 600,000 | 0 | 4,551 | 0 | 2037 | 0 |
| **Total** | **6,000,000** | | | **37,408** | | **0** |

## 6. Upstream riscv-tests

Physical-memory variant (`-p-`), run with `verif/top/isa.sh` on the whole design.

| Group | Passed |
| :--- | :---: |
| `rv64ui` | 54 / 55 |
| `rv64um` | 13 / 13 |
| `rv64ua` | 19 / 19 |
| `rv64uc` | 1 / 1 |
| `rv64uf` | 11 / 11 |
| `rv64ud` | 12 / 12 |
| `rv64mi` | 17 / 17 |
| `rv64si` | 7 / 7 |
| **Total** | **134 / 135** |

`rv64ui/ma_data` uses accesses that cross a 64-byte line; they trap and OpenSBI emulates them.

## 7. Memory system

`verif/v2/mem` tests caches, TLBs, page-table walker and PMP without the core, RTL `4e6a5d2` (the files of `b9d7e1f`). The reference model is written from
the privileged specification. Traffic: loads, stores, atomics, fetches, kills, redirects, page-table updates, `SFENCE.VMA`, `FENCE.I`, PMP and
`satp` writes, bus errors, random bus delays.

| Item | Amount |
| :--- | ---: |
| Runs passed (seeds 1 to 200, 200,000 cycles each) | 200 / 200 |
| Cycles | 40,091,380 |
| Loads / stores checked | 201,488 / 121,776 |
| Atomics / LR / SC | 31,282 / 18,843 / 15,731 |
| Fetches checked | 1,077,669 |
| Data faults / fetch faults | 297,717 / 378,105 |
| Cancelled accesses / redirects | 226,357 / 393,364 |
| Write-backs / data refills / instruction refills | 73,041 / 408,466 / 139,305 |

## 8. Floating-point unit

`verif/v2/fpu/run.sh`: Berkeley TestFloat, full level 1, five rounding modes, values and flags, RTL `ef2f562` (the FPU files of `b9d7e1f`). Before one operation in eight another one is started
and cancelled.

| Functions | Vectors | Failures |
| :--- | ---: | :---: |
| Fused multiply-add, double precision, 4 variants | 122,664,960 | 0 |
| Fused multiply-add, single precision, 4 variants | 122,664,960 | 0 |
| Add, subtract, multiply, divide, square root, compare, all conversions, both precisions | 2,200,944 | 0 |
| **Total, 186 runs** | **247,530,864** | **0** |

Cancelled operations: 30,958,256. A second bench checks boxing, class, minimum, maximum, sign operations and moves: 6,000,000 operations, 0 failures.

## 9. All instruction codes

Every 32-bit code and every 16-bit code goes through the decode logic; the illegal-instruction signal is compared with a reference made from `riscv-opcodes`
and checked against Spike.

| Configuration | Codes that wrongly execute | Codes that wrongly trap |
| :--- | :---: | :---: |
| M, S and U mode, TW, TVM and TSR 0 and 1 | 0 | 0 |
| Floating point off (`mstatus.FS` = 0) | 0 | 0 |
| Reserved rounding mode in `frm` | 0 | 0 |

## 10. Planted faults

One fault at a time in a copy of the RTL; the bench has to report a difference.

### Memory system, `verif/v2/mem/mutate.py`

| Area | Planted | Found | Examples |
| :--- | ---: | ---: | :--- |
| Data cache: stores, forwarding, cancelled accesses | 10 | 10 | no forwarding from the store buffer or from the last write, forwarding ignores the way, cancelled store or atomic is written |
| Data cache: write-back, refill, `FENCE.I` | 6 | 6 | dirty bit not set or kept, victim not written back, refill error ignored, one set not cleaned |
| Atomics and reservation | 6 | 6 | SC ignores the address or keeps the reservation, unsigned minimum compares signed |
| Address translation | 17 | 17 | ASID, MXR, A, D or reserved bits ignored, misaligned superpage accepted, no flush, overlapping entries stay |
| PMP | 4 | 4 | page-table read without check, lock ignored, lower bound ignored, last entry skipped |
| Instruction cache | 4 | 4 | not emptied by `FENCE.I`, result not dropped by a redirect, word from the wrong half |
| Virtual tags | 14 | 14 | flush ignored, privilege or permission not compared, tag stays when the line is replaced, used while clearing |
| **Total** | **61** | **61** | 58 by the random runs of the first round, 3 by directed checks added after it |

### Other benches

| Bench | Planted | Found |
| :--- | ---: | ---: |
| FPU (TestFloat) | 46 | 46 |
| Integer lockstep: store behind a late branch not withdrawn; branch never yields to an interrupt | 2 | 2 |

## 11. Board

Digilent Arty A7-100T, code and data in DDR3.

### CoreMark and Dhrystone

xPack GCC 14.2.0, CRCs correct, each program prints "Correct operation validated".

| Program | Clock | Run | Cycles | Time | Score |
| :--- | :--- | :--- | ---: | ---: | :--- |
| CoreMark, `rv64ima` | 70.18 MHz | 2,500 iterations | 846,473,661 | 12.06 s | **2.953 CoreMark/MHz** |
| CoreMark, `rv64imac` | 70.18 MHz | 2,500 iterations | 859,312,796 | 12.25 s | **2.909 CoreMark/MHz** |
| Dhrystone, `rv64ima` | 70.18 MHz | 3,000,000 runs | 942,001,066 | 13.42 s | **1.813 DMIPS/MHz** |
| Dhrystone, `rv64imac` | 70.18 MHz | 3,000,000 runs | 972,000,783 | 13.85 s | **1.757 DMIPS/MHz** |
| CoreMark, `rv64ima` | 74.77 MHz | 2,500 iterations | 846,193,285 | 11.32 s | 2.954 CoreMark/MHz |
| CoreMark, `rv64imac` | 74.77 MHz | 2,500 iterations | 859,293,923 | 11.49 s | 2.909 CoreMark/MHz |
| Dhrystone, `rv64ima` | 74.77 MHz | 3,000,000 runs | 942,001,111 | 12.60 s | 1.813 DMIPS/MHz |
| Dhrystone, `rv64imac` | 74.77 MHz | 3,000,000 runs | 972,000,821 | 13.00 s | 1.757 DMIPS/MHz |

The scores are computed from the cycle counts and rounded; the board programs cut off the last digit.
CoreMark: `-O3 -funroll-all-loops -finline-limit=10000 --param max-inline-insns-auto=200 -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`.
Dhrystone: `-O3 -fno-inline -mbranch-cost=1 -fno-code-hoisting -fno-if-conversion2`.

### Linux

OpenSBI 1.6, Linux 6.12.123, first process `sw/linux/init.c`. The self-test passes at boot and again when typed at the prompt; power-off works. The same steps pass at both clocks.

| Check | Result |
| :--- | :---: |
| Boot ROM: DDR3 address lines and 1 MB of data | ok |
| `fork` and `wait` | ok |
| Page fault gives SIGSEGV | ok |
| Copy on write | ok |
| Floating-point results in 3 processes at the same time | ok |
| Timer signals during floating-point work | ok |
| Misaligned load; load and store across a cache line | ok |
| 2 MB of memory | ok |
| Sleep and clock | ok |

### OP-TEE

The trusted execution environment of the [RISCV-TEE-PF](https://github.com/OR5-LABS/RISCV-TEE-PF) repository (branch `arty`, folder `arty/results`) on this core at 70.18 MHz.

| Test | Result |
| :--- | :--- |
| OP-TEE and Linux boot side by side; example applications `hello_world`, `aes`, `random` | pass |
| Linux reads or writes the memory of OP-TEE | access fault |
| Shared memory attack test, hostile kernel module | 0 failures |
| The same two tests with the protection removed | the reads succeed, 6 failures: both are detected |
| `xtest`, 118 test cases over four boots | 118 passed; `regression_2002` failed once in an earlier run and passed in the four runs after it |

### DDR3 interface alone

`fpga/arty_ddr`: 256 MB, four tests (address, complement, pseudo-random data in scattered order, byte strobes), sources `9578b66`, 50 MHz core clock: 0 errors.

## 12. FPGA implementation

AMD Vivado 2023.2, `xc7a100tcsg324-1`, after place and route.

| Clock | Setup slack | Hold slack |
| :--- | ---: | ---: |
| 70.18 MHz | +0.484 ns | +0.023 ns |
| 74.77 MHz | +0.013 ns | +0.032 ns |

| Part, 70.18 MHz | LUTs | Registers | DSP blocks | Block RAM (36 Kb / 18 Kb) |
| :--- | ---: | ---: | ---: | ---: |
| **Core** (`af2_top`) | **16,933** | **7,574** | **21** | **8 / 8** |
| Integer core with FPU | 13,107 | 4,985 | 21 | 0 |
| of it: FPU | 5,067 | 1,329 | 9 | 0 |
| of it: CSRs | 2,625 | 1,291 | 0 | 0 |
| of it: divider | 1,250 | 404 | 0 | 0 |
| of it: direction predictor | 612 | 0 | 0 | 0 |
| of it: multiplier | 422 | 2 | 12 | 0 |
| Memory system | 3,827 | 2,589 | 0 | 8 / 8 |
| of it: data cache with TLB | 2,391 | 1,254 | 0 | 4 / 4 |
| of it: instruction cache with TLB | 1,133 | 863 | 0 | 4 / 4 |
| of it: page-table walker with PMP check | 186 | 405 | 0 | 0 |
| DDR3 controller and clock crossing | 5,772 | 5,408 | 0 | 0 |
| **Linux system** | **23,047** | **13,491** | **21** | **12 / 8** |

## 13. Tool versions

| Tool | Version |
| :--- | :--- |
| Verilator | 5.036 |
| GCC, benchmarks | xPack 14.2.0 |
| GCC, Linux and boot ROM | Ubuntu 13.3.0 |
| `riscv-arch-test` | `ff048d2` |
| Vivado | 2023.2 |

## 14. Errors found and fixed

| Error | Found by | Fixed in |
| :--- | :--- | :--- |
| `menvcfg.FIOM` was not writable, required with Sv39 | configuration check of the architecture tests | `e01d000` |
| `scause` kept 4 of 5 bits of the exception code | architecture tests, first run 572 / 579 | `b9d7e1f` |
| `WFI` in U-mode ended at once; now an illegal instruction, as in the reference | architecture tests | `b9d7e1f` |

## 15. Reproducing the results

```bash
bash verif/ci.sh build/ci                                                          # section 2
bash verif/top/build.sh build/top                                                  # simulator of the whole design
RISCV_PREFIX=riscv-none-elf- bash verif/top/isa.sh <riscv-tests> build/top/vtop build/isa      # section 6
g++ -O1 -w verif/top/gen.cpp -o build/gen
bash verif/top/spike.sh <spike> build/top/vtop build/gen build/spike 1000 40 20000 0xa3f +lat=20 +jit=10   # one row of section 5
bash verif/v2/mem/build.sh rtl/v2 build/mem && bash verif/v2/mem/run.sh build/mem 1 200 200000   # section 7
TF=<testfloat directory> OBJ=$PWD/build/fpu bash verif/v2/fpu/run.sh 1             # section 8
python3 verif/act/mkconfig.py <riscv-arch-test> build/act <gcc prefix> <sail_riscv_sim>          # description for section 4
```

The board steps are in [README.md](README.md#getting-started).
