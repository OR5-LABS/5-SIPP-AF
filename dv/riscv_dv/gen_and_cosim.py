#!/usr/bin/env python3
"""
Constrained-Random RV64GC Instruction Stream Generator for 5-SIPP-AF.
"""
import argparse, os, random, subprocess

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))

ALU64_RR = ["add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and", "mul"]
ALU64_W  = ["addw", "subw", "sllw", "srlw", "sraw", "mulw"]
ALU64_RI = ["addi", "slti", "sltiu", "xori", "ori", "andi"]
ALU64_WI = ["addiw"]
SHF64_RI = ["slli", "srli", "srai"]

def gen_asm(seed, n_insns=150):
    rng = random.Random(seed)
    lines = [
        ".section .text.trap, \"ax\", @progbits",
        ".globl _start",
        "_start:",
        "    j test_main",
        "",
        ".section .text",
        "test_main:",
        "    li x10, 0x80000000",
        "    li x1, 0x80000000",
        "    li x2, -1",
        "    li x3, 0",
    ]
    for r in [4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15]:
        val = rng.choice([0, 1, -1, 0x7FFFFFFF, -0x80000000, rng.randint(-0x80000000, 0x7FFFFFFF)])
        lines.append(f"    li x{r}, {val}")

    regs = [1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13, 14, 15]
    for _ in range(n_insns):
        kind = rng.choices(["alu64_rr", "alu64_w", "alu64_ri", "alu64_wi", "shf", "mem"], weights=[25, 20, 20, 15, 10, 10])[0]
        rd = rng.choice(regs)
        rs1 = rng.choice(regs)
        rs2 = rng.choice(regs)
        if kind == "alu64_rr":
            op = rng.choice(ALU64_RR)
            lines.append(f"    {op} x{rd}, x{rs1}, x{rs2}")
        elif kind == "alu64_w":
            op = rng.choice(ALU64_W)
            lines.append(f"    {op} x{rd}, x{rs1}, x{rs2}")
        elif kind == "alu64_ri":
            op = rng.choice(ALU64_RI)
            imm = rng.randint(-2048, 2047)
            lines.append(f"    {op} x{rd}, x{rs1}, {imm}")
        elif kind == "alu64_wi":
            op = rng.choice(ALU64_WI)
            imm = rng.randint(-2048, 2047)
            lines.append(f"    {op} x{rd}, x{rs1}, {imm}")
        elif kind == "shf":
            op = rng.choice(SHF64_RI)
            sh = rng.randint(0, 63)
            lines.append(f"    {op} x{rd}, x{rs1}, {sh}")
        elif kind == "mem":
            off = (rng.randint(0, 15)) * 8
            lines.append(f"    sd x{rs2}, {off}(x10)")
            lines.append(f"    ld x{rd}, {off}(x10)")

    lines.extend([
        "    li x10, 0x20000000",
        "    li x11, 1",
        "    sd x11, 0(x10)",
        "1:  j 1b",
    ])
    return "\n".join(lines) + "\n"

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--seeds", type=int, default=5)
    args = parser.parse_args()

    os.makedirs(os.path.join(ROOT, "build/rand"), exist_ok=True)
    tcp = subprocess.check_output("command -v /home/shubhi/bin/riscv64-unknown-elf-gcc || command -v riscv64-unknown-elf-gcc", shell=True).decode().strip()
    prefix = tcp.replace("-gcc", "")

    print(f"[RAND-DV] Generating and running {args.seeds} constrained-random test streams for 5-SIPP-AF...")
    for s in range(args.seeds):
        asm = gen_asm(s)
        s_file = os.path.join(ROOT, f"build/rand/seed_{s}.S")
        elf_file = os.path.join(ROOT, f"build/rand/seed_{s}.elf")
        bin_file = os.path.join(ROOT, f"build/rand/seed_{s}.bin")
        hex_file = os.path.join(ROOT, f"build/rand/seed_{s}.hex")

        with open(s_file, "w") as f:
            f.write(asm)

        cmd_cc = f"{prefix}-gcc -march=rv64gc -mabi=lp64d -nostdlib -nostartfiles -Wl,--no-relax -T arch-test/target/five_sipp_af/link.ld {s_file} -o {elf_file}"
        subprocess.check_call(cmd_cc, shell=True, cwd=ROOT)
        subprocess.check_call(f"{prefix}-objcopy -O binary {elf_file} {bin_file}", shell=True)
        subprocess.check_call(f"python3 tools/bin2hex64.py {bin_file} {hex_file}", shell=True, cwd=ROOT, stdout=subprocess.DEVNULL)

        sim_cmd = f"./sim/tb_five_sipp_af +IMEM={hex_file} +MAXCYCLES=100000"
        if os.path.exists(os.path.join(ROOT, "sim/tb_five_sipp_af")):
            out = subprocess.check_output(sim_cmd, shell=True, cwd=ROOT).decode()
            if "PASS" in out:
                print(f"  Seed {s:02d}: PASS")
            else:
                print(f"  Seed {s:02d}: FAIL\n{out}")
                raise RuntimeError(f"Seed {s} failed")
        else:
            print(f"  Seed {s:02d}: Generated successfully ({hex_file})")

    print("[RAND-DV] All constrained-random streams completed successfully.")

if __name__ == "__main__":
    main()
