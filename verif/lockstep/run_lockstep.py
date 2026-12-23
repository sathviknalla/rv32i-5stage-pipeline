#!/usr/bin/env python3
"""Run N random hazard-heavy RV32I seeds in lockstep against Spike using Verilator."""
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
EVID = REPO / "evidence" / "step1"
SPIKE = Path.home() / "tools" / "spike_install" / "bin" / "spike"
GCC = "riscv64-unknown-elf-gcc"
OBJCOPY = "riscv64-unknown-elf-objcopy"
NM = "riscv64-unknown-elf-nm"

def get_symbol(elf_path: Path, name: str) -> int:
    out = subprocess.check_output([NM, str(elf_path)], text=True)
    for line in out.splitlines():
        parts = line.split()
        if len(parts) == 3 and parts[2] == name:
            return int(parts[0], 16)
    raise RuntimeError(f"Symbol {name} not found in {elf_path}")

def main():
    num_seeds = int(sys.argv[1]) if len(sys.argv) > 1 else 100
    num_insns = int(sys.argv[2]) if len(sys.argv) > 2 else 200
    EVID.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="rv32i_lockstep_") as td:
        tmp = Path(td)
        obj_dir = tmp / "obj_dir"
        subprocess.run(
            [
                "verilator", "--cc", "--exe", "--build", "-j", "4",
                "-Wno-WIDTH", "-Wno-UNUSED", "-Wno-UNOPTFLAT", "-Wno-CASEINCOMPLETE",
                "-GRESET_PC=32'h80000000",
                "--top-module", "rv32i_core",
                "-Mdir", str(obj_dir),
                str(REPO / "rv32i_core.v"),
                str(HERE / "sim_main.cpp"),
            ],
            check=True,
        )
        sim_bin = obj_dir / "Vrv32i_core"

        passed = 0
        total_insns = 0
        rows = []
        for seed in range(1, num_seeds + 1):
            asm = tmp / f"s{seed}.S"
            elf = tmp / f"s{seed}.elf"
            binf = tmp / f"s{seed}.bin"
            sp_log = tmp / f"s{seed}_spike.log"
            rt_log = tmp / f"s{seed}_rtl.log"

            subprocess.run(
                ["python3", str(HERE / "gen_random_prog.py"), str(seed), str(asm), str(num_insns)],
                check=True,
            )
            subprocess.run(
                [GCC, "-march=rv32i", "-mabi=ilp32", "-nostdlib", "-static",
                 "-T", str(HERE / "link.ld"), "-o", str(elf), str(asm)],
                check=True,
            )
            tohost = get_symbol(elf, "tohost")
            subprocess.run([OBJCOPY, "-O", "binary", str(elf), str(binf)], check=True)

            # Run Spike (bounded so it stops immediately after tohost store)
            subprocess.run(
                [str(SPIKE), "--isa=rv32i", "-m0x80000000:0x400000",
                 "--instructions=2000",
                 "-l", "--log-commits", f"--log={sp_log}", str(elf)],
                check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )

            # Run Verilator RTL (4 MB unified memory)
            res_rtl = subprocess.run(
                [str(sim_bin), str(binf), str(rt_log), f"{tohost:08x}", "20000"],
                capture_output=True, text=True, check=True,
            )

            # Compare instruction-by-instruction
            res_cmp = subprocess.run(
                ["python3", str(HERE / "compare_traces.py"),
                 str(sp_log), str(rt_log), f"{tohost:08x}"],
                capture_output=True, text=True,
            )
            if res_cmp.returncode != 0:
                print(f"[FAIL] Seed {seed}:", flush=True)
                print(res_cmp.stdout, flush=True)
                print(res_cmp.stderr, flush=True)
                (EVID / f"fail_seed_{seed}.S").write_text(asm.read_text())
                (EVID / f"fail_seed_{seed}_cmp.txt").write_text(res_cmp.stdout + res_cmp.stderr)
                sys.exit(1)

            cmp_line = res_cmp.stdout.strip()
            cnt = int(cmp_line.split()[2])
            total_insns += cnt
            passed += 1
            rows.append(f"seed={seed:3d}  PASS  retired={cnt:4d}  {res_rtl.stdout.strip()}")
            if seed % 20 == 0 or seed == 1 or seed == num_seeds:
                print(rows[-1], flush=True)

        summary = [
            f"SPIKE LOCKSTEP SUMMARY: {passed}/{num_seeds} seeds PASSED, {total_insns} total instructions matched exactly (0 mismatches).",
            f"Simulator: Verilator (4 MB unified memory, RESET_PC=0x80000000)",
            f"Generator: gen_random_prog.py ({num_insns} random RV32I ops + init + hazard bias per seed)",
            f"Spike: {SPIKE} --isa=rv32i -m0x80000000:0x400000 --instructions=2000 -l --log-commits",
            "---",
            *rows,
        ]
        out_file = EVID / "lockstep_summary.txt"
        out_file.write_text("\n".join(summary) + "\n", encoding="ascii")
        print(summary[0], flush=True)

if __name__ == "__main__":
    main()
