#!/usr/bin/env python3
"""True RTL-vs-Python golden model verifier for NxN INT8 systolic array.

For each size in (4, 8, 16):
  1. Generates deterministic random signed INT8 matrices (including -128, 127, 0).
  2. Writes stimulus hex files (vec_a.hex, vec_b.hex, vec_shift.hex).
  3. Compiles and simulates the actual Verilog RTL via Icarus Verilog (tb_golden_compare.v).
  4. Compares EVERY output element, total_cycles, and zero-gated MAC count against Python.
  5. Exits non-zero immediately on ANY mismatch.
"""
import random
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
RTL_SRCS = [
    "systolic_array.v",
    "pe_cell.v",
    "cycle_ctrl.v",
    "shiftbuf.v",
    "requant_unit.v",
    "skip_counter.v",
    "tb_golden_compare.v",
]

def find_tool(name):
    found = shutil.which(name)
    if found:
        return found
    win_candidate = Path(r"C:\iverilog\bin") / f"{name}.exe"
    if win_candidate.exists():
        return str(win_candidate)
    raise FileNotFoundError(f"{name} not found in PATH or C:\\iverilog\\bin")

def int8_clamp(x):
    return max(-128, min(127, x))

def matmul_golden(A, B, shift_amt):
    N = len(A)
    K = len(A[0])
    C = [[0] * N for _ in range(N)]
    zero_gated = 0
    for i in range(N):
        for j in range(N):
            acc = 0
            for k in range(K):
                a, b = A[i][k], B[k][j]
                if a == 0 or b == 0:
                    zero_gated += 1
                acc += a * b
            C[i][j] = int8_clamp(acc >> shift_amt)
    return C, zero_gated

def run_rtl_check(N, num_cases=100, gate=1):
    iverilog = find_tool("iverilog")
    vvp = find_tool("vvp")
    rng = random.Random(202600 + N)

    cases = []
    with (ROOT / "vec_a.hex").open("w") as fa, \
         (ROOT / "vec_b.hex").open("w") as fb, \
         (ROOT / "vec_shift.hex").open("w") as fs:
        for t in range(num_cases):
            shift_amt = rng.randint(0, 14)
            if t == 0:
                # Forced -128 clamp case
                shift_amt = 2
                A = [[-128] * N for _ in range(N)]
                B = [[127] * N for _ in range(N)]
            elif t == 1:
                # Forced +127 clamp case
                shift_amt = 2
                A = [[127] * N for _ in range(N)]
                B = [[127] * N for _ in range(N)]
            else:
                sparsity = rng.choice([0.0, 0.25, 0.5, 0.75])
                A = [[0 if rng.random() < sparsity else rng.randint(-128, 127) for _ in range(N)] for _ in range(N)]
                B = [[0 if rng.random() < sparsity else rng.randint(-128, 127) for _ in range(N)] for _ in range(N)]
            cases.append((A, B, shift_amt))
            fs.write(f"{shift_amt:02x}\n")
            for i in range(N):
                for k in range(N):
                    fa.write(f"{A[i][k] & 0xFF:02x}\n")
            # RTL expects wgt_in ordered column-major (j outer, k inner)
            for j in range(N):
                for k in range(N):
                    fb.write(f"{B[k][j] & 0xFF:02x}\n")

    vvp_file = ROOT / f"sim_golden_{N}.vvp"
    compile_cmd = [
        iverilog,
        f"-Ptb_golden_compare.N={N}",
        f"-Ptb_golden_compare.K={N}",
        f"-Ptb_golden_compare.GATE={gate}",
        f"-Ptb_golden_compare.NUM_CASES={num_cases}",
        "-o", str(vvp_file),
        *RTL_SRCS,
    ]
    subprocess.run(compile_cmd, cwd=ROOT, check=True)
    subprocess.run([vvp, str(vvp_file)], cwd=ROOT, check=True)

    lines = (ROOT / "rtl_out.hex").read_text().strip().splitlines()
    assert len(lines) == num_cases, f"Expected {num_cases} output lines, got {len(lines)}"

    expected_latency = 2 * N + N
    mismatches = 0
    for idx, (line, (A, B, shift_amt)) in enumerate(zip(lines, cases)):
        parts = line.split()
        rtl_cycles = int(parts[0], 16)
        rtl_skips = int(parts[1], 16)
        rtl_c = [int(x, 16) for x in parts[2:]]
        rtl_c = [x - 256 if x >= 128 else x for x in rtl_c]

        gold_c_2d, gold_skips = matmul_golden(A, B, shift_amt)
        gold_c = [gold_c_2d[i][j] for i in range(N) for j in range(N)]

        if rtl_cycles != expected_latency:
            print(f"[FAIL] {N}x{N} case {idx}: cycles RTL={rtl_cycles} != exp={expected_latency}")
            mismatches += 1
        if rtl_skips != gold_skips:
            print(f"[FAIL] {N}x{N} case {idx}: skip_count RTL={rtl_skips} != exp={gold_skips}")
            mismatches += 1
        if rtl_c != gold_c:
            print(f"[FAIL] {N}x{N} case {idx}: output matrix mismatch")
            mismatches += 1

    # Cleanup temp vector files
    for tmp in ["vec_a.hex", "vec_b.hex", "vec_shift.hex", "rtl_out.hex", vvp_file.name]:
        p = ROOT / tmp
        if p.exists():
            p.unlink()

    if mismatches:
        raise SystemExit(f"FAIL: {N}x{N} had {mismatches} mismatches vs RTL!")
    return expected_latency

def main():
    print(f"{'Size':>6} | {'MACs':>6} | {'Latency (cyc)':>13} | {'RTL-vs-Python (100 cases)':>25}")
    print("-" * 62)
    for N, n_cases in [(4, 100), (8, 100), (16, 20)]:
        lat = run_rtl_check(N, num_cases=n_cases, gate=1)
        print(f"{N:>3}x{N:<2} | {N*N*N:>6} | {lat:>13} | {'PASS (' + str(n_cases) + ' RTL runs)':>25}")

if __name__ == "__main__":
    main()
