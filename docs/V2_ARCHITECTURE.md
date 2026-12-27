# 5-SIPP-AF v2: architecture and interfaces

Status: design in progress. Nothing here is a result; measured numbers go into README.md.

## Goal
A 64-bit application-class core that is measurably better than SHAKTI C-class on the same terms:
RV64IMAFDC, M/S/U, Sv39, L1 caches, runs Linux. Published C-class figures: 2.84 (rv64imac) to 2.90
(rv64ima) CoreMark/MHz, 1.68 to 1.72 DMIPS/MHz, under 20K LUTs on 7-series, Linux booted on silicon.

| Budget on Artix-7 (-1) | LUTs |
| :--- | ---: |
| Integer core, CSRs, PMP | 9,000 |
| FPU (F and D) | 5,500 |
| MMU, L1 I$ and D$ | 3,500 |
| Total core | under 18,000 |
Clock: 80 MHz or more. Crypto blocks (Keccak, NTT) are optional peripherals outside the core.

## Pipeline (rtl/v2/af2_core.sv)
IF, ID, EX, MEM, WB as in 5-SIPP-ESR: next-fetch address from registers, BTB with type field, late
prediction in ID, redirect applied from a register, forwarding selects decided in ID, multiplier
registered at the end of EX, traps recorded one cycle after EX.

## Instruction port (core <-> I-cache)
- `if_req`, `if_va[38:0]` + sign, `if_flush` (redirect): address phase, one cycle before data.
- `if_valid`, `if_rdata[31:0]`, `if_fault[1:0]` (0 none, 1 page fault, 2 access fault): data phase.
  With `if_valid`=0 the core holds the request; the address must not depend on `if_valid` through
  long logic. A hit costs no extra cycle.

## Data port (core <-> D-cache)
- Address phase from EX: `dm_req`, `dm_va`, `dm_op` (load, store, LR, SC, AMO + funct5), `dm_size`,
  `dm_wdata` (aligned to the 64-bit lane), `dm_be[7:0]`.
- Data phase in MEM: `dm_valid`, `dm_rdata[63:0]`, `dm_fault[1:0]` and `dm_sc_fail`.
  Faults are precise: a faulting access has no side effect and the instruction in EX is squashed.
- `dm_kill`: cancels the access whose address phase was in the previous cycle.
- Atomics are done by the cache. Misaligned accesses inside a cache line are handled by the cache;
  crossing a line or page raises a misaligned exception (firmware emulates it).

## MMU
Separate small I and D TLBs (fully associative, 8 entries each, superpages, ASID and global bit),
one shared Sv39 page-table walker that reads through the D-cache. Svade: A=0 or D=0 raises a page
fault. PMP checks physical addresses, walker accesses included.

## Caches
16 KB, 4-way, 64-byte lines, virtually indexed and physically tagged (4 KB per way), synchronous
block RAM on the rising edge. D-cache write-back, write-allocate. FENCE.I writes back D and
invalidates I. Uncached region below 0x8000_0000. Refill bus: AXI4, 64 bits, 8-beat bursts.

## FPU (rtl/v2/af2_fpu.sv)
- `start`, `op` (add, sub, mul, fma variants, div, sqrt, min, max, cmp, class, sgnj, all cvt, moves),
  `fmt` (0 S, 1 D), `rm`, `a`, `b`, `c` (64-bit, NaN-boxed S) -> `busy`, `done`, `result`, `flags[4:0]`.
- One shared multi-cycle datapath for add, mul and fma in both formats; iterative div and sqrt.
  Full subnormal support, all five rounding modes. `kill` aborts an operation in progress.

## Interface details (binding, agreed 2026-12-26)
1. `if_req`/`dm_req` is a one-cycle address phase and is always accepted. The next request is issued only
   in a cycle where the previous access has `valid`=1 or nothing is outstanding; exception: a redirect may
   issue a new `if_req` while `if_valid`=0, and the new fetch replaces the old one. The cache holds the
   outstanding address. `if_valid`/`if_rdata`/`if_fault` hold until the next `if_req`.
2. `dm_op[2:0]`: 0 load, 1 store, 2 LR, 3 SC, 4 AMO; `dm_amo[4:0]` = funct5.
3. Misaligned data: `dm_wdata`, `dm_be`, `dm_rdata` are rotated within the 64-bit lane by `va[2:0]`. When an
   access crosses a doubleword, lanes >= `va[2:0]` belong to the first doubleword, the lower lanes to the
   next one. The core traps line crossings (64 bytes) and misaligned atomics; the cache never sees them.
4. `dm_kill` refers to the access in its data phase: no side effect, no `valid` needed, nothing outstanding
   afterwards. A store or atomic must therefore not change the cache before the end of its data phase, and
   an uncached access must not reach the bus before it can no longer be killed.
5. `if_sign`/`dm_sign` = address bit 39. The core faults when bits 63:39 are not all equal. When translating,
   the MMU checks bit 38 against sign; without translation sign=1 is an access fault.
6. Core outputs: `satp[63:0]`, `if_priv[1:0]`, `dm_priv[1:0]` (MPRV applied), `sum`, `mxr`.
7. `cm_req` (one pulse, issued when MEM is empty) with `cm_fencei`, `cm_sfence`, `cm_va`, `cm_asid`,
   `cm_use_va`, `cm_use_asid`; the core waits for `cm_done` and then refetches.
8. The core holds the `pmpcfg`/`pmpaddr` CSRs and exports them; the MMU checks physical addresses,
   including page-table reads. 8 entries. The check logic counts against the MMU budget.

9. `pmp_upd`: one-cycle pulse from the core after any write to a pmpcfg/pmpaddr CSR, no later than the
   address phase of the first access that must see the new value. It flushes both TLBs, which store the
   PMP result.
10. PMP grain is 4 KB (G=10), visible in the CSRs: NA4 cannot be selected; `pmpaddr[8:0]` reads as ones in
    NAPOT mode and `pmpaddr[9:0]` as zeros in OFF/TOR mode; the stored value keeps the written bits.
11. `dm_kill` may come in any cycle of the data phase of a cached access, the `dm_valid` cycle included. For
    an uncached access it may come only in the first cycle of the data phase; the bus request leaves after it.
12. `dm_valid` is one pulse per access (unlike `if_valid`, which holds). `if_priv`, `dm_priv`, `sum` and `mxr`
    are sampled in the address phase.
13. Fetch ignores `if_va[1:0]` and returns the aligned 32-bit word; the core joins instructions that cross
    a word. Main memory is 0x8000_0000 to 0xFFFF_FFFF: page tables, LR/SC/AMO and misaligned accesses work
    only there and give an access fault in the uncached region; so do physical addresses above 32 bits.
14. Timing budget of the core-side outputs of the memory system: `dm_valid`, `dm_rdata`, `if_valid`, `if_rdata`
    within 7.0 ns of the clock edge at 80 MHz; `dm_fault` and `if_fault` come from registers. The rest of the
    cycle belongs to the core, which records traps from registers one cycle later.
15. Data cycles of a hit: load, store and fetch 1. They take 2 when the line is used for the first time after a
    refill, a fence, a satp, PMP, SUM or MXR change, or through another virtual address or mode. LR 2, SC and
    AMO 3. The core must not depend on these numbers, only on `dm_valid` and `if_valid`.
16. Limitation: a bus error on the write-back of a cache line is ignored. The store has retired long before, so a
    precise exception is not possible. Loads, fetches, page-table reads, refills and uncached stores do report bus
    errors. On the Arty a line is written back only after it was read without an error.
    Future work: an error pulse from the D-cache (`b_v && b_err && !wunc` in af2_mem_dcache.sv), a sticky bit in
    the SoC that software reads and clears, and an interrupt from it. This gives an imprecise report. Not built.

## Verification gates (each part, before integration)
| Part | Gate |
| :--- | :--- |
| Core | random lockstep against an RV64 model, riscv-tests, official certification tests |
| FPU | Berkeley TestFloat vectors, every operation, format and rounding mode, flags included |
| MMU, caches | random traffic against a reference memory and page-table model, with random stalls |
| Whole | CoreMark, Dhrystone and Whetstone on the board, then OpenSBI, then Linux |
