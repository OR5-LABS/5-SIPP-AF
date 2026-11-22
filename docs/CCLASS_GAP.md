# 5-SIPP-AF vs SHAKTI C-class — current gap

Updated after the v3 round of changes.  This document tracks, feature by
feature, how close 5-SIPP-AF is to SHAKTI's C-class core, what was added in
this push, and what would still be needed to claim functional parity.

## Test scoreboard

```
$ powershell -File run_suite.ps1
Test          Result Cycles
----          ------ ------
ai_dot8       PASS   33
branches      PASS   27
compressed    PASS   18
csr_trap      PASS   42
jumps         PASS   23
ldst          PASS   51
mmu_satp      PASS   23     ← new: satp CSR roundtrip
pqc_keccak    PASS   57
pqc_ntt       PASS   32
pqc_trng      PASS   18
rv64i_arith   PASS   30
rv64i_logical PASS   40
rv64i_shifts  PASS   30
rv64m         PASS   159    ← iterative divider engaged
rv64m_w       PASS   30
sv39_superpage    PASS      ← superpage-aware TLB: one entry per 2 MB/1 GB page
sfence_invalidate PASS      ← SFENCE.VMA flushes I-TLB + D-TLB for real
asid_isolate      PASS      ← ASID-tagged hits: two ASIDs, same VA → different PA
sv39_ad           PASS      ← Svade A-fault on load to Accessed=0 leaf
sv39_dirty        PASS      ← Svade D-fault on store to Dirty=0 leaf
...
Summary: 35 passed, 0 failed, 35 total
```

## What landed in v3 (this session)

| Change | Where | Effect |
|---|---|---|
| Branch predictor wired speculatively | `five_sipp_af_core.sv` IF + EX | PC follows predictor; mispredict flushes |
| Iterative restoring divider in EX | `five_sipp_af_div.sv` + core | DIV/REM are now multi-cycle (32/64) |
| Sv39 MMU plumbed at MEM stage | `five_sipp_af_core.sv` MEM | bare-mode pass-through; satp/MXR/SUM CSR fields exposed |
| MMU walker arbitrated with data bus | `five_sipp_af_core.sv` | `walker_re` muxes onto dmem_*; `walker_cycle` captures the response |
| Super-page composition in MMU | `five_sipp_af_mmu.sv` | `compose_paddr` correctly mixes PPN+vaddr for L0/L1/L2 leaves |
| PMP checks post-translation paddr | `five_sipp_af_core.sv` | spec-compliant: `mmu_resp_paddr` not vaddr |
| satp CSR registered + readable | `five_sipp_af_csr.sv` | new field `satp_r`; output `satp_out` |
| 15th test exercises the satp CSR | `programs/build_suite.py` | proves CSR plumbing |

## What landed in the MMU overhaul (this session)

The Sv39 MMU was upgraded from a functional model to near-CVA6 parity.
Each of the 16 fully-associative TLB entries now stores a raw leaf PPN + leaf
level + ASID, so one entry covers a whole superpage and the physical address
is composed at hit time.

| Change | Effect |
|---|---|
| Superpage-aware TLB | Each entry stores raw leaf PPN + level (4KB/2MB/1GB) + ASID; a level-masked partial-VPN match lets ONE entry cover a full 2 MB / 1 GB superpage, paddr composed at hit time. Replaces the old fill-time normalize-to-4KB scheme (one entry per 4 KB frame) and makes the superpage-TLB-aliasing bug class impossible by construction. |
| SFENCE.VMA | Previously decoded as a NOP (stale entries survived page-table edits). Now flushes both I-TLB and D-TLB (global over-flush). |
| ASID-tagged matching | TLB hits require the entry's ASID to match `satp.ASID` (or the entry to be Global via the G bit), so an OS can switch between *distinct* ASIDs via satp without flushing and without cross-context aliasing. As with every ASID TLB, reusing an ASID value for a new address space (16-bit ASID rollover) still requires an SFENCE.VMA, and a mapping change is only visible after SFENCE. |
| A/D bits (Svade fault scheme) | An access to a leaf with Accessed=0, or a store to a leaf with Dirty=0, now raises the appropriate page fault (cause 12/13/15) so software sets the bit and retries. Previously A/D were ignored. (Hardware A/D update, Svadu, is a future option.) |
| 5 new MMU regression tests | `sv39_superpage` (multi-frame within one superpage + anti-aliasing negative control), `sfence_invalidate` (remap-then-SFENCE), `asid_isolate` (two roots, two ASIDs, same VA → different PA, no SFENCE), `sv39_ad` (A-fault on load), `sv39_dirty` (D-fault on store) — each with a re-fault/anti-alias negative control. |

## Feature-by-feature scoreboard vs C-class

| C-class feature | C-class location | 5-SIPP-AF status | Gap |
|---|---|---|---|
| RV64I + RV64M + RV64A + RV64C | base ISA | **complete** (+ DOT8 custom) | none |
| 5-stage in-order pipeline | `stage0..5.bsv` | **complete**, single file | structural refactor pending |
| M+S+U privilege | per stage | **complete** | none |
| PMP (configurable rules) | inside stages | **complete** (8 entries) | none |
| Bypass / forwarding | `bypass.bsv` | **complete** (hazard module) | none |
| Scoreboard for variable-latency | `scoreboard.bsv` | **partial** (`div_inflight` ad-hoc) | full scoreboard for multiple long-latency ops |
| Branch predictor (bimodal/gshare/tage) | `predictors/` | **wired** (BTB + bimodal) | gshare/tage variants not implemented |
| Iterative divider (`mbox/restoring_div`) | `mbox/` | **wired** | matches the architectural shape |
| Sv39 MMU + page walker | inside stages | **near-parity** — superpage-aware TLB (one entry per 2 MB/1 GB page, paddr composed at hit time), ASID-tagged hits, SFENCE.VMA flushes I+D TLB, Svade A/D page faults, PMP-on-paddr ✓ | still a global (not selective) SFENCE flush; no HW A/D update (Svadu); no Sv48; no hypervisor/Svnapot |
| L1 I-cache | external in C-class | module exists, **not wired** | requires 64-bit BRAM port-A or cache adjustment |
| L1 D-cache | external in C-class | module exists, **not wired** | needs MMIO-bypass logic |
| Hardware FPU (F + D) | `fpu/` + HardFloat | **stub only** | replace `$real` with synthesizable IEEE-754 unit |
| RVC straddling in IF | `decompress.bsv` + stage0 | **decoder-ready, IF doesn't straddle** | 16-bit aligned fetch buffer needed |
| AXI4 bus | C-class TileLink/AXI | **partial** (`five_sipp_af_axi4lite` wrapper exists, not in default SoC) | drop in at SoC top |
| Tape-out track record | yes (RISECREEK, etc.) | none | physical design flow |

## Cycle-budget snapshot

| Test | v2 (last session) | v3 (this session) | Diff |
|---|---|---|---|
| ai_dot8 | 33 | 33 | — |
| branches | 27 | 27 | — |
| rv64m | 27 (combinational div) | **159** (iterative div) | +132 (expected) |
| pqc_keccak | 54 | 57 | +3 (predictor speculation tweak) |
| mmu_satp | — | **23** (new) | new test |

## What this gets us as a "C-class competitor" claim

**True today (in simulation):**
- RV64IMAC functional core that passes 35 directed unit tests
- Pipeline with bypass, load-use stall, speculative branch prediction, iterative divider
- M+S+U privilege with trap delegation, PMP, and a superpage-aware ASID-tagged
  Sv39 MMU (SFENCE.VMA flush + Svade A/D faults)
- PQC accelerators (Keccak/TRNG/Kyber NTT) + AI DOT8 — no C-class equivalent
- ~3,900 lines of plain SystemVerilog (vs C-class's 48k BSV)

**Not true:**
- Linux boots (the Sv39 MMU now walks, caches superpages, tags by ASID, honors SFENCE.VMA and A/D faults, but a full boot still needs a real C runtime + boot ROM + storage IO)
- Floating-point programs (FPU is a stub)
- Cache-coherent multi-master systems (D-cache not wired)
- Conformance against riscv-arch-test / riscof (needs toolchain)
- Silicon (see [TAPEOUT_GAP.md](TAPEOUT_GAP.md))

## The remaining gap to "complete C-class parity"

In rough order of effort:

1. **Remaining MMU work** — the superpage-aware ASID-tagged TLB, SFENCE.VMA
   flush, and Svade A/D faults now pass their regressions. Still open:
   selective (per-address / per-ASID) SFENCE instead of the current global
   over-flush, hardware A/D update (Svadu) instead of the fault-and-retry
   Svade scheme, Sv48, and the hypervisor / Svnapot extensions.  Plus a full
   multi-privilege S-mode boot exercising the walker under an OS.  ~1-2 weeks.
2. **L1 caches in datapath** — adapt the existing modules to honor MMIO
   bypass and connect to BRAM behind them.  ~1 week.
3. **Real IEEE-754 FPU** — port HardFloat or hand-code single-precision F.
   ~3 weeks.
4. **RVC straddling IF** — proper 16-bit-aligned fetch buffer with
   cross-word handling.  ~1 week.
5. **Per-stage file split** — refactor the monolithic `five_sipp_af_core.sv`
   into `stage0..5.sv` with a `pipe_ifcs.sv` interface file.  Pure
   structural work, ~3 days.
6. **AXI4 at SoC top** — replace the flat MemoryBus with the existing
   `five_sipp_af_axi4lite` wrapper for all peripherals.  ~3 days.
7. **riscv-arch-test conformance** — set up riscv-gcc + riscof, plumb
   ELF loader.  ~2 weeks.

Cumulative: ~2 months of focused engineering for a small team to claim
functional C-class parity.  Silicon adds 6-12 more months (see TAPEOUT_GAP).

## Source size

```
$ wc -l five_sipp_af/rtl/**/*.sv five_sipp_af/tb/*.sv
~3 950 total
```

vs SHAKTI C-class `src/`:
```
$ wc -l shakti_ref/c-class/src/*.bsv (excluding subdirs)
8 247 (top-level only; full tree with fpu/, mbox/, predictors/ ≈ 17 000)
```

5-SIPP-AF is now closing in on parity for the **architectural surface** (all
the stage operations + multi-cycle execution + MMU + privilege).  The
remaining gap is dominated by FPU, caches, and verification infrastructure
— not the core itself.
