# Benchmark Reports

Detailed results from running CoreMark and Dhrystone 2.1 on the **5-SIPP-AF** (formerly *5-SIPP-AF*) 64-bit application-class SoC core (`RV64IMAC` + FPU). Measurements are taken in Verilator simulation at a 50 MHz equivalent clock.

Cycle counts are extracted directly from the benchmark output printed over the memory-mapped UART console. Per-second and per-MHz figures are derived from those cycle counts.

---

## Reproducing the Results

Build the Verilator simulator first (only needed once):

```bash
make          # or: ./build.sh sim
```

Then run the benchmarks:

```bash
cd coremark  && ./run_coremark.sh
cd dhrystone && ./run_dhrystone.sh
```

Or run both benchmarks from the top level:

```bash
make bench
```

---

## CoreMark

CoreMark is an industry-standard benchmark designed to stress integer computation — it exercises list processing, matrix operations, state machine transitions, and CRC computation without touching floating point. The score is normalized to clock frequency so cores can be compared regardless of clock speed.

The port uses the bare-metal `barebones` configuration, compiled at `-O2` with `riscv64-unknown-elf-gcc` (`-march=rv64imac_zicsr -mabi=lp64 -mcmodel=medany`).

| Metric | Simulation (50 MHz eq.) |
| :--- | :---: |
| Iterations run | 10 |
| Total execution cycles | 4,945,561 |
| Cycles per iteration | 494,556 |
| Iterations / sec (at 50 MHz) | 101.1 |
| **CoreMark / MHz** | **2.02** |

### Compiler flags

```text
-O2 -march=rv64imac_zicsr -mabi=lp64 -nostartfiles -nostdlib -mcmodel=medany -DPERFORMANCE_RUN=1 -fno-builtin-memset -fno-builtin-memcpy -fno-pic -Wl,--no-relax
```

---

## Dhrystone 2.1

Dhrystone is a synthetic benchmark focusing on integer arithmetic, string operations, control structures, and pointer manipulation. The DMIPS score is derived by dividing Dhrystones/sec by 1757 (the VAX 11/780 reference figure), giving DMIPS, and then normalized to clock frequency (DMIPS/MHz).

The port runs 1,000 iterations to measure steady-state execution.

| Metric | Simulation (50 MHz eq.) |
| :--- | :---: |
| Iterations run | 1,000 |
| Total execution cycles | 516,501 |
| Cycles per iteration | 516 |
| Dhrystones / sec (at 50 MHz) | 96,805 |
| DMIPS (at 50 MHz) | 55.09 |
| **DMIPS / MHz** | **1.14** |

### Compiler flags

```text
-O2 -march=rv64imac_zicsr -mabi=lp64 -nostartfiles -nostdlib -mcmodel=medany -fno-builtin-memset -fno-builtin-memcpy -fno-pic -Wl,--no-relax
```
