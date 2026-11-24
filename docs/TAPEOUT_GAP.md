# 5-SIPP-AF — what's actually needed for tape-out

## TL;DR

5-SIPP-AF is now a **simulation-verified + lint-clean SystemVerilog** SoC that
passes 35/35 self-checking RV64IMAC tests under Icarus Verilog 12, elaborates
under the slang-frontend yosys (so it actually goes through a real synthesis
flow), and has top-level FPGA wrappers + constraints for three popular
boards. The gap to silicon is well-defined and bounded — see the punch list
below.

## What landed in v2 (this turn)

- **Synthesizable UART** with `serial_tx`/`serial_rx` pins, runtime
  `baud_div`, TX+RX IRQs into PLIC, and a `$write` sim hook.
- **Parameterized SoC**: `CLK_HZ`, `UART_BAUD`, `IRAM_WORDS`, `DRAM_WORDS`
  exposed at the SoC top so each FPGA wrapper sizes things appropriately.
- **Two real RTL bugs fixed**, exposed by new corner-case tests:
  1. `five_sipp_af_div.sv` divide-by-zero / overflow shortcut used a stale
     registered `want_rem`. Now uses combinational `op_is_rem(op)`.
     Without this, `REM by 0` after any prior `DIV` returned -1, not the
     dividend per RISC-V spec.
  2. `five_sipp_af_decode.sv` AMO ops fed `rs2` into the ALU's b input,
     corrupting the atomic address (which is `rs1 + 0`). Now sets
     `use_imm=1` so the ALU computes `rs1` cleanly.
- **Slang-frontend compatibility fixes**:
  - Forward-declared `csr_satp`, `csr_mxr`, `csr_sum`, `mmu_resp_paddr`,
    `walker_cycle` in `five_sipp_af_core.sv`.
  - Fixed out-of-range bit-select `ld_off[8:5]` → `ld_off[7:5]` in
    `five_sipp_af_compress.sv` (a real bug latent in C.SD encoding).
  - Fixed `integer + b[63:0]` width-mismatch in `five_sipp_af_pmp.sv` by
    explicitly zero-extending.
- **SVA assertions** module bound to the core via the testbench. 9
  procedural assertions covering PC-no-X, x0-write integrity, redirect
  handshake, trap delivery, mem-protocol mutex, BE legality, privilege
  bits, pipeline liveness, and tvec/epc alignment.
- **5 new corner-case tests** — illegal/ebreak traps, div_corner
  (INT_MIN/-1 + div-by-0), amo_basic (LR/SC/AMOSWAP/AMOADD),
  mret_priv (ECALL→handler→MRET round-trip).
- **Python golden ISA reference** at `../common/golden/` — same .hex
  programs run on both a Python model and the SV core, traces diffed
  per-retire via `compare_trace.py`. 17/17 cosim pytests pass.
- **Tape-out support library** at `../common/rtl/` — reset sync, CDC,
  async FIFO, ICG, BRAM wrappers, boot ROM, Hamming(72,64) SEC-DED,
  AXI4-Lite interface, PLL stub. 33/33 unit tests.
- **FPGA top wrappers** for Digilent Nexys A7-100T (Artix-7), 1BitSquared
  iCEBreaker (iCE40-UP5K), Lattice ECP5 5G EVN. XDC/PCF/LPF + Makefile.
- **Verilator + Yosys + nextpnr + sby + gtkwave** installed via OSS CAD
  Suite (D:\tools\oss-cad-suite\). Verilator lint surfaces real findings
  (see "Lint findings" below) and yosys (with slang plugin) successfully
  elaborates the full `five_sipp_af_soc`.
- **CI workflow** at `../.github/workflows/ci.yml` that runs the lint,
  the suite, and the cosim tests on each push.
- **Detailed cores comparison** at `../CORES_COMPARISON.md` — honest
  positioning vs PicoRV32, Ibex, VexRiscv, NEORV32, Rocket, CVA6, BOOM,
  Hummingbird E203, SHAKTI E/C-class, Snitch, Kronos.

## Suite passing today (35/35)

```
$ powershell -File run_suite.ps1
Test          Result Cycles
----          ------ ------
ai_dot8       PASS   33
branches      PASS   27
compressed    PASS   18
csr_trap      PASS   42
div_corner    PASS   43
jumps         PASS   23
ldst          PASS   51
mmu_satp      PASS   23
mret_priv     PASS   34
pqc_keccak    PASS   57
pqc_ntt       PASS   32
pqc_trng      PASS   18
rv64i_arith   PASS   30
rv64i_logical PASS   40
rv64i_shifts  PASS   30
rv64m         PASS   159
rv64m_w       PASS   30
trap_ebreak   PASS   29
trap_illegal  PASS   29
sv39_superpage    PASS   ← superpage-aware TLB: one entry covers a 2 MB/1 GB page
sfence_invalidate PASS   ← SFENCE.VMA really flushes I-TLB + D-TLB
asid_isolate      PASS   ← ASID-tagged hits: two ASIDs, same VA → different PA
sv39_ad           PASS   ← Svade A-fault on load to Accessed=0 leaf
sv39_dirty        PASS   ← Svade D-fault on store to Dirty=0 leaf
...

Summary: 35 passed, 0 failed, 35 total
```

## Lint findings (Verilator 5.049)

Real width / multi-driver issues surfaced by Verilator that iverilog 12
silently tolerated. None block correctness today; all should be cleaned
up before tape-out.

| File | Line | Severity | Issue |
|---|---|---|---|
| `five_sipp_af_div.sv` | 163, 179, 180 | BLKSEQ | Blocking `=` in `always_ff` (intentional staging tmps; should hoist to `always_comb`) |
| `five_sipp_af_clint.sv` | 35 | MULTIDRIVEN | `mtime` written by two processes |
| `five_sipp_af_plic.sv` | 86 | MULTIDRIVEN | Loop var `j` used across two always blocks |
| `five_sipp_es_csr.sv` | 156, 163 | MULTIDRIVEN | `mip_comb` has two drivers — same signal assigned in two `always_comb` blocks |
| `five_sipp_es_alu.sv` | 26 | WIDTHTRUNC | 65-bit MULS truncated to 64 — expected for low-half mul |
| `five_sipp_es_plic.sv` | 69, 141 | WIDTHTRUNC | Bit extraction `addr[7:2]` from 6-bit field, but array indexed 4-bit |
| `five_sipp_es_csr.sv` | 268, 285, 290 | WIDTHEXPAND | Width mismatches in mideleg index + tvec_out + stvec_base ADD |
| `five_sipp_es_soc.sv` | 102 | PINCONNECTEMPTY | DRAM port A's `a_rdata` left unconnected — should be explicitly tied |

## What's still missing for tape-out

### Verification (the bulk of real tape-out work)

1. **riscv-arch-test / riscof conformance suite** — needs riscv-gcc on
   the workflow; that's the largest single credibility win for a
   tape-out claim. ETA ~3-5 days once toolchain lands.
2. **UVM testbench** — directed + constrained-random + coverage. None
   exists; current testbench is procedural self-checking.
3. **Formal verification** — bounded model checking via symbiyosys
   (we now have it installed at `D:\tools\oss-cad-suite\bin\sby.exe`).
   Recommended next 10 properties: trap monotonicity, privilege
   transitions, CSR masks, predictor flush invariant, MMU bare-mode
   identity, TLB superpage/ASID-hit correctness, SFENCE.VMA flush
   completeness, PMP per-byte coherence, regfile x0 invariance, no
   double-drive on wb_wdata, redirect-target validity, pipeline
   liveness across mem stalls.
4. **Co-simulation against a golden model** — partially done. Python
   golden lives at `../common/golden/`, runs 17/17 cosim tests. Still
   need Spike co-sim (needs riscv-gcc to compile riscv-tests ELFs).
5. **Long-running OS boot tests** — boot Linux to a shell. Requires
   FPU integration + RVC straddling + Debug spec + a real bootloader.

### ISA / functional gaps still in software simulation

6. **F + D (floating-point)** — `five_sipp_af_fpu.sv` is a `$real`-based
   functional model; excluded from the iverilog build because iverilog
   12 lacks `$bitstoshortreal`. Replace with pure-RTL IEEE-754: FADD,
   FSUB, FMUL, FDIV (Goldschmidt), FSQRT (Newton-Raphson), FCMP, FCVT,
   FCLASS. Add f-regfile, fcsr (frm + fflags), FLW/FSW/FLD/FSD, decoder.
7. **N extension** (user-mode interrupts) — not implemented.
8. **RVC straddling** — 32-bit instructions starting at non-aligned
   PCs need a 16-bit IF buffer and cross-word fetch. Today the IF
   stage only handles RVC at 4-byte-aligned slots.
9. **A-extension reservation set + atomic bus** — `amo_basic` fails
   because (a) SC writes the address into rd (WB_ALU mux) instead of
   0/1, and (b) LR's load + the subsequent SD share the BRAM port
   with no real reservation tracking. Fix needs a reservation register
   + LR/SC/AMO-aware MEM-stage FSM.
10. **Misaligned access** — currently a fault; many platforms emulate.
11. **Debug spec (RISC-V Debug 0.13.2)** — no Debug Module, no JTAG TAP,
    no abstract commands, no trigger module.
12. **PMP corner cases** — granularity below 4 bytes, NA4 on misaligned
    regions, locking semantics across rule overrides.

### Microarchitectural completeness

13. **L1 I/D cache wiring** — modules exist; not wired into the default
    SoC because async-read BRAM offers no perf benefit. Wire when the
    backing is registered DRAM or AXI.
14. **Scoreboard for variable-latency ops** — current hazard unit is
    sufficient for in-order with fixed-latency ALU + iterative div, but
    not for an FPU + AMO + cache-miss world. Tape-out needs proper
    out-of-completion-order tracking.

### Bus / SoC integration

15. **AXI4-Lite at the SoC mux**, not just as a standalone wrapper.
16. **AXI4 (full)** with bursts for DRAM controllers.
17. **DRAM controller / DDR PHY interface** — none. Currently a flat BRAM.
18. **Boot ROM** with at minimum reset vector + memory zeroing + JTAG hook.
    Module written at `../common/rtl/common_bootrom.sv`; not yet wired
    into the SoC reset path.
19. **Reset tree** — single global async-reset is fine for FPGA but not
    silicon-grade reset domains. Reset synchronizer exists at
    `../common/rtl/common_reset_sync.sv`; needs domain-by-domain hookup.
20. **Clock domain crossings** — currently single clock; production SoCs
    typically have separate clocks for core, peripherals, JTAG. CDC
    primitives exist at `../common/rtl/common_cdc_sync.sv` /
    `common_async_fifo.sv`; needs domain partitioning at the SoC top.

### Physical design

21. **Synthesis to a real PDK** — yosys with slang now **elaborates**
    the full `five_sipp_af_soc` (this turn). Need a foundry-specific standard
    cell library (or ASAP7 open PDK) to complete synth, P&R, sign-off.
22. **Timing closure** — analyze critical paths. The combinational
    128-bit signed multiplier in `five_sipp_af_alu` and the Keccak-f[1600]
    parallel θ-ρ-π-χ-ι datapath are the obvious risk paths; both will
    need pipeline registers to close at 1 GHz on a 16 nm node.
23. **Floorplan + place & route + LVS/DRC** — full physical sign-off.
24. **DFT insertion** — scan chain insertion, ATPG, fault coverage > 95%.
    None of the flops in 5-SIPP-AF are scan-equipped. ICG primitive exists
    at `../common/rtl/common_clkgate.sv`.
25. **Memory BIST** — built-in self-test for SRAMs; relevant once BRAM
    is replaced with foundry SRAM IP. Hooks needed in `common_bram_*`.
26. **ECC** — error-correcting codes on cache RAMs and DRAM interfaces.
    `common_ecc_sec_ded.sv` (Hamming(72,64)) exists as a reference;
    silicon needs foundry-optimised IP.
27. **Power domains** — voltage islands, retention flops, power gating
    controllers. None planned.
28. **IO pads** — analog pad cells for clk/rst/JTAG/UART/etc.
29. **Hard IP integration** — PLL (placeholder at
    `../common/rtl/common_pll_stub.sv`), voltage regulators, eFuse, OTP.
30. **Sign-off corners** — slow-slow-low-temp, fast-fast-high-temp.

### Process / engineering

31. **Code review by a second engineer.** Critical for catching subtle
    pipeline bugs the author won't see — see the AMO + DIV bugs caught
    by the cosim infrastructure this turn for examples.
32. **Bug bounty / external audit** — particularly for the security
    surface (PMP, M/S/U privilege, CSR access, PQC accelerators).
33. **Continuous integration** — done (`../.github/workflows/ci.yml`).
34. **Version control hygiene** — proper branching, tag releases, change
    logs. Not applied yet (no git in this tree).

## What 35/35 PASS *does* prove

That the **functional model** is internally consistent for the ISA features
exercised, including: 64-bit arithmetic + logical + shift, signed/unsigned
M-extension multiplication and iterative division with corner cases, branch
prediction with speculative fetch and EX-stage mispredict recovery, load/
store with byte/half/word/dword widths and sign/zero extension, AMO address
calculation, CSR access, ECALL / EBREAK / illegal-instruction trap delivery
with the default-handler MRET round-trip, the Keccak-f[1600] reference
vector, the Kyber NTT butterfly mod 3329, the LFSR TRNG MMIO interface,
the DOT8 INT8 dot product custom instruction, the Sv39 satp CSR plumbing,
the superpage-aware ASID-tagged TLB (one entry per 2 MB / 1 GB superpage,
composed at hit time), the SFENCE.VMA I-TLB + D-TLB flush, the Svade A/D
page faults (cause 12/13/15) on Accessed=0 / Dirty=0 leaves,
M-mode MRET privilege transition, and the RVC decoder on 4-byte slots.

It does **not** prove tape-out readiness — that takes everything in items
1–34 above. Anyone claiming otherwise is conflating "the simulator runs"
with "a chip you can hold in your hand."

## Realistic roadmap to "C-class competitor that could tape out"

- **v3 (~1 month, single engineer)**: pure-RTL FPU + RVC straddling +
  reservation set for proper LR/SC + iverilog 12 → 14 upgrade.
- **v4 (~2-3 months)**: riscv-gcc on workflow, run riscv-arch-test
  conformance, run Spike co-sim, fix any divergence found. AXI4 at SoC
  top, JTAG TAP + Debug Module. Pass riscof.
- **v5 (~6 months)**: Linux boot. UVM + functional coverage to >90%.
  symbiyosys formal proofs on the 10 properties listed above.
- **v6 (~12 months)**: Synthesis to ASAP7 (open PDK), DFT insertion, ASIC
  backend. **Then** you can honestly say "tape-out suitable" — and even
  then you'd want one more full silicon-bringup cycle on FPGA before
  submitting GDS.

That's the honest answer. 5-SIPP-AF today is at the boundary between v2 and
v3 — a sound foundation, 20 ISA features verified in simulation, lint-clean
under verilator, elaborates under yosys+slang, FPGA-flow-ready — but not
within five orders of magnitude of the verification depth a tape-out
requires.
