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

## Verification gates (each part, before integration)
| Part | Gate |
| :--- | :--- |
| Core | random lockstep against an RV64 model, riscv-tests, official certification tests |
| FPU | Berkeley TestFloat vectors, every operation, format and rounding mode, flags included |
| MMU, caches | random traffic against a reference memory and page-table model, with random stalls |
| Whole | CoreMark, Dhrystone and Whetstone on the board, then OpenSBI, then Linux |
