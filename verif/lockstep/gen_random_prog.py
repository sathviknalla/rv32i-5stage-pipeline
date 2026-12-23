#!/usr/bin/env python3
"""Generate hazard-heavy random RV32I assembly programs for Spike lockstep."""
import random
import sys
from pathlib import Path

EDGE_VALS = [0, 1, -1, 0x7FFFFFFF, -0x80000000, 0x12345678, -0x55AA55AA, 0x000000FF, 0x0000FFFF]

def generate_program(seed: int, num_insns: int = 200) -> str:
    rng = random.Random(seed)
    lines = [
        ".section .text.start",
        ".globl _start",
        "_start:",
        "  la x10, scratch_base",
    ]
    # Initialize scratch memory words deterministically
    for w in range(0, 64, 4):
        val = rng.choice(EDGE_VALS) if rng.random() < 0.5 else rng.randint(-0x80000000, 0x7FFFFFFF)
        lines.append(f"  li x5, {val}")
        lines.append(f"  sw x5, {w}(x10)")

    # Initialize working registers (x1..x9, x11..x28) — keep x10 = scratch_base!
    work_regs = [r for r in range(1, 29) if r != 10]
    for r in work_regs:
        val = rng.choice(EDGE_VALS) if rng.random() < 0.4 else rng.randint(-0x80000000, 0x7FFFFFFF)
        lines.append(f"  li x{r}, {val}")

    prev_rd = 1
    for i in range(num_insns):
        lbl = f"L_{i}"
        lines.append(f"{lbl}:")
        kind = rng.choices(
            ["r", "i", "u", "load", "store", "branch", "jal"],
            weights=[30, 22, 6, 16, 12, 10, 4],
        )[0]

        # Bias operands toward prev_rd for heavy RAW / load-use dependencies
        def pick_src():
            if rng.random() < 0.45 and prev_rd != 10:
                return prev_rd
            return rng.choice(work_regs + [0])

        def pick_dst():
            # Occasionally write x0 to test immutability
            return 0 if rng.random() < 0.05 else rng.choice(work_regs)

        if kind == "r":
            op = rng.choice(["add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and"])
            rd, rs1, rs2 = pick_dst(), pick_src(), pick_src()
            lines.append(f"  {op} x{rd}, x{rs1}, x{rs2}")
            prev_rd = rd
        elif kind == "i":
            op = rng.choice(["addi", "slti", "sltiu", "xori", "ori", "andi", "slli", "srli", "srai"])
            rd, rs1 = pick_dst(), pick_src()
            if op in ("slli", "srli", "srai"):
                imm = rng.randint(0, 31)
            else:
                imm = rng.randint(-2048, 2047)
            lines.append(f"  {op} x{rd}, x{rs1}, {imm}")
            prev_rd = rd
        elif kind == "u":
            op = rng.choice(["lui", "auipc"])
            rd = pick_dst()
            imm = rng.randint(0, 0xFFFFF)
            lines.append(f"  {op} x{rd}, 0x{imm:x}")
            prev_rd = rd
        elif kind == "load":
            op = rng.choice(["lb", "lbu", "lh", "lhu", "lw"])
            rd = pick_dst()
            if op == "lw":
                off = rng.randrange(0, 64, 4)
            elif op in ("lh", "lhu"):
                off = rng.randrange(0, 64, 2)
            else:
                off = rng.randrange(0, 64, 1)
            lines.append(f"  {op} x{rd}, {off}(x10)")
            prev_rd = rd
        elif kind == "store":
            op = rng.choice(["sb", "sh", "sw"])
            rs2 = pick_src()
            if op == "sw":
                off = rng.randrange(0, 64, 4)
            elif op == "sh":
                off = rng.randrange(0, 64, 2)
            else:
                off = rng.randrange(0, 64, 1)
            lines.append(f"  {op} x{rs2}, {off}(x10)")
        elif kind == "branch" and i + 4 < num_insns:
            op = rng.choice(["beq", "bne", "blt", "bge", "bltu", "bgeu"])
            rs1, rs2 = pick_src(), pick_src()
            skip_to = f"L_{i + rng.randint(1, 3)}"
            lines.append(f"  {op} x{rs1}, x{rs2}, {skip_to}")
        elif kind == "jal" and i + 4 < num_insns:
            rd = pick_dst()
            skip_to = f"L_{i + rng.randint(1, 3)}"
            lines.append(f"  jal x{rd}, {skip_to}")
            prev_rd = rd

    # Finalize: write 1 to tohost and loop
    lines += [
        f"L_{num_insns}:",
        "  la x30, tohost",
        "  li x31, 1",
        "  sw x31, 0(x30)",
        "halt_loop:",
        "  j halt_loop",
        "",
    ]
    return "\n".join(lines)

if __name__ == "__main__":
    seed = int(sys.argv[1])
    out = Path(sys.argv[2])
    n = int(sys.argv[3]) if len(sys.argv) > 3 else 200
    out.write_text(generate_program(seed, n), encoding="ascii")
