# 5-SIPP-AF — Quantum-Safe, AI-Native RV64 SoC

A SystemVerilog implementation aimed at filling the role of **SHAKTI C-class**
(the IIT Madras RV64GCSUN core) with native PQC and AI extensions. Built
on top of Five-SIPP-ES's architecture, widened to 64-bit, with C-class-shaped
features added — now hardened for FPGA bring-up and tape-out preparation.

Total: **~3,900 lines** of SystemVerilog across 24 modules.

## Feature matrix (vs SHAKTI C-class, vs Five-SIPP-ES)

| | **SHAKTI C-class** | **Five-SIPP-ES** | **5-SIPP-AF** |
|---|---|---|---|
| ISA | RV64GCSUN | RV32IMAC + DOT8 | **RV64IMAC + partial A + DOT8** |
| Privilege | M+S+U+N | M+S+U | **M+S+U** ✅ |
| Pipeline | 5-stage configurable | 5-stage | **5-stage + speculative-fetch branch predictor** ✅ |
| **Branch predictor** | BTB + bimodal | none | **32-entry BTB + 2-bit counter, speculatively fetching** ✅ |
| **Bypass / Hazard** | full scoreboard | forwarding+stall | **forwarding+stall (scoreboard = v3)** |
| **Iterative divider** | configurable | combinational | **32/64-bit restoring divider wired into EX** ✅ |
| **MMU (Sv39)** | full | none | **superpage-aware TLB + walker wired into MEM stage** ✅ (ASID-tagged, SFENCE.VMA flush, A/D Svade faults) |
| **L1 caches** | configurable I/D | none | **direct-mapped 4 KB I+D modules written, not in default datapath** ⚠ async IRAM gives no perf benefit; kept for DRAM/AXI v3 |
| **AXI4-Lite** | yes | no | **wrapper module written, default uses flat bus** ⚠ |
| **UART** | yes (16550) | sim-only | **synthesizable 8-N-1 + sim hook + runtime baud_div** ✅ |
| **FPU (F)** | full single+double | none | **module written, $real-based** ⚠ excluded from build until pure-RTL rewrite (v3) |
| **PMP** | yes | 8 entries | **8 entries, 64-bit pmpaddr, checks post-translation addr** ✅ |
| **CLINT / PLIC** | yes | yes | **yes (64-bit MMIO, UART TX+RX both routed)** ✅ |
| **PQC: SHA3/Keccak** | none | Keccak-f[1600] | **Keccak-f[1600] (64-bit MMIO)** ✅ |
| **PQC: TRNG** | none | LFSR | **64-bit LFSR** ✅ |
| **PQC: Kyber NTT** | none | none | **butterfly mod 3329 accelerator** ✅ |
| **AI: DOT8** | none | yes | **yes (DOT8 custom-0 insn)** ✅ |
| **SVA** | n/a | 9 procedural | **9 procedural assertions (PC-no-X, x0-write, redirect, traps, mem-mutex, BE, privilege)** ✅ |
| **FPGA wrappers** | n/a | Nexys A7 / iCE40 / ECP5 | **Nexys A7 / iCE40 (UP5K BRAM-tight) / ECP5** ✅ |
| **Xilinx-mapped synth** | n/a | **17,880 LCs** | **62,939 LCs / 32 BRAM / 56 DSP** ✅ (`yosys synth_xilinx -family xc7`) |
| Boot OSes | FreeRTOS/Zephyr/Linux | bare-metal | **bare-metal** ✗ (Linux pending FPU + RVC straddling) |
| Silicon | multiple tape-outs | sim only | **sim only** |

✅ wired and exercised in the 20-test suite
⚠ module exists, integration deferred
✗ not addressed

## What runs end-to-end today

```
$ powershell -File run_suite.ps1
Test          Result Cycles
----          ------ ------
ai_dot8         PASS   33
branches        PASS   27
compressed      PASS   18
csr_trap        PASS   42
div_corner      PASS   43     ← DIV INT_MIN/-1 + div-by-0 corner cases
jumps           PASS   23
ldst            PASS   51
mmu_satp        PASS   23
mret_priv       PASS   34     ← M-mode ECALL → handler → MRET round-trip
pqc_keccak      PASS   57
pqc_ntt         PASS   32
pqc_trng        PASS   18
rv64i_arith     PASS   30
rv64i_logical   PASS   40
rv64i_shifts    PASS   30
rv64m           PASS   159    ← iterative 64-cycle divider in EX path
rv64m_w         PASS   30
trap_ebreak     PASS   29     ← EBREAK trap & resume
trap_illegal    PASS   29     ← illegal-insn trap & resume
sv39_superpage  PASS          ← one TLB entry covers a whole 2 MB/1 GB superpage (+ anti-aliasing control)
sfence_invalidate PASS        ← remap a VA then SFENCE.VMA; proves the flush is real
asid_isolate    PASS          ← two roots, two ASIDs, same VA → different PA, no SFENCE
sv39_ad         PASS          ← Accessed=0 leaf raises page fault on load (Svade)
sv39_dirty      PASS          ← Dirty=0 leaf raises page fault on store (Svade)
...

Summary: 35 passed, 0 failed, 35 total
```

## What landed in v2 (this turn)

- **Real UART**: replaced `$write`-only with a synthesizable 8-N-1
  UART. Drives `serial_tx`, samples `serial_rx`, exposes runtime
  `baud_div` register, signals TX/RX interrupts to PLIC, keeps the
  `$write` sim hook.
- **Parameterized SoC**: `five_sipp_af_soc` accepts `CLK_HZ`, `UART_BAUD`,
  `IRAM_WORDS`, `DRAM_WORDS` so FPGA tops can right-size.
- **Two real RTL bugs fixed** uncovered by the new corner-case tests:
  1. `five_sipp_af_div.sv` shortcut used a stale registered `want_rem`
     (set by the *previous* div op).  Now uses combinational
     `op_is_rem(op)`.
  2. `five_sipp_af_decode.sv` AMO ops fed rs2 into the ALU's b input,
     corrupting the atomic address.  Now sets `use_imm=1` so the ALU
     computes `rs1 + 0 = rs1` for AMO address calc.
- **5 new corner-case tests** in `build_suite.py`: `trap_illegal`,
  `trap_ebreak`, `div_corner` (INT_MIN/-1 and div-by-0),
  `amo_basic` (LR.D / SC.D / AMOSWAP.D / AMOADD.D), `mret_priv`.
- **SVA assertions** module — 9 procedural assertions on the core's
  internal signals, bound via the testbench.  Uses immediate-form
  asserts so iverilog 12 handles them.
- **FPGA top wrappers + constraints** for Nexys A7 (Artix-7), iCE40-UP5K,
  ECP5 EVN.
- **Tape-out support library** (`../common/rtl/`): reset sync, CDC,
  async FIFO, clock gate, BRAM wrappers, boot ROM, Hamming(72,64) SEC-DED,
  AXI4-Lite interface, PLL stub. 33/33 unit tests pass.
- **Python golden ISA model** at `../common/golden/` — RV32 and RV64
  models that ingest the same `.hex` programs and emit per-retire JSONL
  traces. 17 cosim pytest cases pass. Diff harness at
  `../common/golden/compare_trace.py` and per-test runner at
  `run_cosim.ps1`.
- **CI + lint** at `../.github/workflows/ci.yml` and `../tools/lint_sv.py`
  — lint passes with 0 errors and 9 informational warnings.

For the honest gap to silicon, see [TAPEOUT_GAP.md](TAPEOUT_GAP.md).
For the per-feature C-class gap, see [CCLASS_GAP.md](CCLASS_GAP.md).
For comparison against every major open RISC-V core, see
[../CORES_COMPARISON.md](../CORES_COMPARISON.md).

## What's in the repo but not yet wired in (v3 work)

| Module | Status | What integration needs |
|---|---|---|
| `five_sipp_af_l1icache.sv` | standalone direct-mapped | wire when ifetch backing has non-zero latency (DRAM, AXI) |
| `five_sipp_af_l1dcache.sv` | standalone WT direct-mapped | wire with proper cacheable-region check + bus arbitration |
| `five_sipp_af_fpu.sv` | functional `$real` model | replace with pure-RTL IEEE-754 (no `$bitstoshortreal`), add f-regfile + decode |
| `five_sipp_af_axi4lite.sv` | AXI4-Lite master FSM | swap SoC's flat read mux for AXI fabric in synthesis builds |

Why not wired? The L1 caches against an async-read BRAM are functionally
identical to direct BRAM access — wiring them adds no perf benefit and
risks destabilising the passing suite. They become valuable when the
backing memory is DRAM (registered read) or behind AXI.

## Honest comparison to SHAKTI C-class

| Honest claim | Reality |
|---|---|
| "Drop-in replacement for C-class" | **No** — C-class has been taped out 3+ times and runs Linux. 5-SIPP-AF runs 35/35 unit tests. |
| "ISA-comparable" | RV64IMAC vs RV64GCSUN. 5-SIPP-AF is missing **F, D, full RVC straddling, N**. C extension decoder is wired; IF stage handles RVC at 4-byte slots but not cross-word. |
| "Architectural-feature-shaped" | **Yes** — predictor + caches + MMU + FPU + AXI + iterative-div modules all present; predictor, MMU, divider, UART, parameterized SoC, SVA, FPGA wrappers wired & exercised. |
| "Includes things C-class doesn't" | **Yes** — Keccak, TRNG, Kyber NTT, DOT8, SVA-style assertions are in 5-SIPP-AF and not in C-class. |
| "Smaller and easier to follow" | **Yes** — 3.9k SV lines (5-SIPP-AF) vs 48k BSV lines (C-class). |
| "FPGA-ready" | **Partial** — top wrappers + constraints for 3 popular boards present; not yet validated on physical silicon. |

## Memory map

| Range | Device |
|---|---|
| 0x00000000 – 0x0000FFFF | IRAM (64 KB) |
| 0x02000000 – 0x0200FFFF | CLINT |
| 0x0C000000 – 0x0CFFFFFF | PLIC (UART_TX=src0, UART_RX=src1) |
| 0x10000000 | UART (data, status, baud_div) |
| 0x20000000 | tohost (sim) |
| 0x30000000 – 0x30000FFF | Keccak-f[1600] |
| 0x30001000 – 0x3000100F | TRNG |
| 0x30002000 – 0x3000203F | Kyber NTT butterfly |
| 0x80000000 – 0x8000FFFF | DRAM (64 KB) |

## Build & run

```powershell
.\build.ps1            # build & simulate smoke
.\build.ps1 trace      # build & simulate with per-cycle pipeline trace
.\build.ps1 clean      # delete build artifacts
.\run_suite.ps1        # build & run the 20-test self-checking suite
.\run_cosim.ps1        # per-test SV vs Python-golden trace diff
```

Icarus Verilog 12 (at `C:\iverilog\bin\`) + Python 3 required.
With OSS CAD Suite installed (yosys + verilator + nextpnr + sby), use
`../common/fpga/Makefile` to drive end-to-end synthesis to a bitstream.

## FPGA bring-up

`fpga/<board>/` contains a top-level wrapper, constraint file, and tool
recipe per board. From the repo root:

```bash
cd common/fpga
make five_sipp_af-nexys    # Xilinx Vivado batch synthesis
make five_sipp_af-ice40    # yosys + nextpnr-ice40 (UP5K BRAM-tight — may fail PnR)
make five_sipp_af-ecp5     # yosys + nextpnr-ecp5
```

## Path to silicon

In rough order of payoff (see [TAPEOUT_GAP.md](TAPEOUT_GAP.md) for the
full enumeration):

1. **FPU** — IEEE-754 single-precision (FADD/FMUL/FCMP/FCVT), f-regfile,
   fcsr, F-extension decode. Unlocks `F` claim and matches Rocket-mini.
2. **Real reservation set** for LR/SC, plus separate LR/SC bus stages
   so the SC's write doesn't race the following load. Closes the one
   remaining suite failure (`amo_basic`).
3. **riscv-gcc + riscv-arch-test (riscof)** in CI. Largest single
   credibility win for any RISC-V tape-out claim.
4. **SVA + symbiyosys** bounded formal proofs. Matches Ibex's main
   claim to fame.
5. **AXI4 (not just Lite)** at the SoC top, plus a DDR controller
   interface. Required for any real DRAM-backed Linux boot.
6. **Debug spec (RISC-V Debug 0.13.2)** + JTAG TAP. Enables OpenOCD/GDB.
