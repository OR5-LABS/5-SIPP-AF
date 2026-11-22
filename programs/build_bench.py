"""Build a long-running benchmark image for 5-SIPP-AF sim-speed measurement.

A tight software loop iterates N times (a 64-bit down-counter), doing a few
ALU ops per iteration, then writes 1 to tohost.  N is chosen so the run takes
hundreds of thousands to millions of cycles — long enough that per-process
startup and image-load are negligible, so the reported cycles/sec reflects the
STEADY-STATE simulation rate (Verilator vs iverilog).

Emits programs/build/bench_<N>.hex.  Reuses the encoders from build_suite.
"""
import sys
from pathlib import Path
import build_suite as bs

def build_bench(iters: int, out: Path):
    t = bs.TestBuilder()
    # x5 = iteration counter = iters
    t.emit(*bs.li64(5, iters))
    # x6 = accumulator (some real ALU work so it can't be optimized away)
    t.emit(bs.addi(6, 0, 0))
    loop_pc = t.pc
    # body: x6 = (x6 + x5) ^ x5 ; a few dependent ops
    t.emit(bs.add(6, 6, 5))
    t.emit(bs.xor_(6, 6, 5))
    t.emit(bs.slli(7, 6, 1))
    t.emit(bs.srli(7, 7, 1))
    t.emit(bs.addi(5, 5, -1))            # counter--
    # bne x5, x0, loop_pc
    t.emit(bs.bne(5, 0, loop_pc - t.pc))
    # done -> write 1 to tohost
    t.emit(*bs.li64(7, bs.TOHOST))
    t.emit(bs.addi(8, 0, 1))
    t.emit(bs.sd(8, 7, 0))
    t.emit(bs.jal(0, 0))

    # Serialize (same 64-bit-word-per-line format as TestBuilder.build()).
    max_addr = max(t.prog.keys())
    n_words64 = (max_addr // 8) + 1
    lines = []
    for word_addr in range(n_words64):
        ba = word_addr * 8
        lo = t.prog.get(ba,     0x00000013)
        hi = t.prog.get(ba + 4, 0x00000013)
        lines.append(f"{((hi << 32) | lo):016x}")
    out.write_text("\n".join(lines) + "\n")
    print(f"OK  bench iters={iters} -> {out} ( ~{iters*6} loop-instrs )")

if __name__ == "__main__":
    iters = int(sys.argv[1]) if len(sys.argv) > 1 else 100000
    build_dir = Path(__file__).parent / "build"
    build_dir.mkdir(exist_ok=True)
    build_bench(iters, build_dir / f"bench_{iters}.hex")
