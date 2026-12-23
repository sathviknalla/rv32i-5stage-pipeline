#!/usr/bin/env python3
"""Verify rv32i_core_bus (valid/ready handshake + LSU + FIX_LOAD_USE) with
random memory ready delays (0..3 cycles) against Spike lockstep (50 seeds)
and all 38 non-fence official ACT4 tests/rv32i/I/*.S tests.
"""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
EVID = REPO / "evidence" / "step2"
SPIKE = Path.home() / "tools" / "spike_install" / "bin" / "spike"
ACT_I_DIR = Path.home() / "tools" / "riscv-arch-test" / "tests" / "rv32i" / "I"
RE_SPIKE_MEM_W = re.compile(r"\bmem\s+0x([0-9a-fA-F]+)\s+0x([0-9a-fA-F]+)")

def get_symbols(elf_path: Path):
    out = subprocess.check_output(["riscv64-unknown-elf-nm", str(elf_path)], text=True)
    syms = {}
    for line in out.splitlines():
        p = line.split()
        if len(p) == 3:
            syms[p[2]] = int(p[0], 16)
    return syms

def extract_spike_sig(log_path: Path, sig_start: int, sig_end: int, tohost: int):
    words = []
    for line in log_path.read_text(encoding="utf-8", errors="replace").splitlines():
        m = RE_SPIKE_MEM_W.search(line)
        if not m:
            continue
        addr = int(m.group(1), 16)
        val = int(m.group(2), 16) & 0xFFFFFFFF
        if addr == tohost:
            break
        if sig_start <= addr < sig_end:
            words.append((addr - sig_start, val))
    return words

def extract_rtl_sig(log_path: Path, sig_start: int, sig_end: int, tohost: int):
    words = []
    for line in log_path.read_text(encoding="ascii").splitlines():
        p = line.split()
        if len(p) != 7:
            continue
        addr = int(p[4], 16)
        val = int(p[5], 16)
        wmask = int(p[6], 16)
        if wmask == 0:
            continue
        if addr == tohost:
            break
        if sig_start <= addr < sig_end:
            words.append((addr - sig_start, val))
    return words

def main():
    EVID.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="rv32i_bus_") as td:
        tmp = Path(td)
        obj_dir = tmp / "obj_dir"
        subprocess.run(
            [
                "verilator", "--cc", "--exe", "--build", "-j", "4",
                "-Wno-WIDTH", "-Wno-UNUSED", "-Wno-UNOPTFLAT", "-Wno-CASEINCOMPLETE",
                "-GRESET_PC=32'h80000000", "-GFIX_LOAD_USE=1",
                "--top-module", "rv32i_core_bus",
                "-Mdir", str(obj_dir),
                str(REPO / "rtl" / "rv32i_core_bus.v"),
                str(REPO / "rv32i_core.v"),
                str(HERE / "sim_bus_main.cpp"),
            ],
            check=True,
        )
        sim_bin = obj_dir / "Vrv32i_core_bus"

        # 1. Spike lockstep with random 0..3 cycle imem/dmem ready delays (100 seeds)
        passed_ls = 0
        tot_insns = 0
        tot_imem_w = 0
        tot_dmem_w = 0
        for seed in range(1, 101):
            asm = tmp / f"s{seed}.S"
            elf = tmp / f"s{seed}.elf"
            binf = tmp / f"s{seed}.bin"
            sp_log = tmp / f"s{seed}_sp.log"
            rt_log = tmp / f"s{seed}_rt.log"
            subprocess.run(
                ["python3", str(REPO / "verif" / "lockstep" / "gen_random_prog.py"), str(seed), str(asm), "200"],
                check=True,
            )
            subprocess.run(
                ["riscv64-unknown-elf-gcc", "-march=rv32i", "-mabi=ilp32", "-nostdlib", "-static",
                 "-T", str(REPO / "verif" / "lockstep" / "link.ld"), "-o", str(elf), str(asm)],
                check=True,
            )
            tohost = get_symbols(elf)["tohost"]
            subprocess.run(["riscv64-unknown-elf-objcopy", "-O", "binary", str(elf), str(binf)], check=True)
            subprocess.run(
                [str(SPIKE), "--isa=rv32i", "-m0x80000000:0x400000", "--instructions=2000",
                 "-l", "--log-commits", f"--log={sp_log}", str(elf)],
                check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            res = subprocess.run(
                [str(sim_bin), str(binf), str(rt_log), f"{tohost:08x}", "40000", "3", str(9000 + seed)],
                capture_output=True, text=True, check=True,
            )
            cmp = subprocess.run(
                ["python3", str(REPO / "verif" / "lockstep" / "compare_traces.py"),
                 str(sp_log), str(rt_log), f"{tohost:08x}"],
                capture_output=True, text=True,
            )
            if cmp.returncode != 0:
                print(f"[FAIL] Bus lockstep seed {seed}:\n{cmp.stdout}\n{cmp.stderr}", flush=True)
                sys.exit(1)
            cnt = int(cmp.stdout.strip().split()[2])
            tot_insns += cnt
            mi = re.search(r"imem_waits=(\d+)", res.stdout)
            md = re.search(r"dmem_waits=(\d+)", res.stdout)
            if mi: tot_imem_w += int(mi.group(1))
            if md: tot_dmem_w += int(md.group(1))
            passed_ls += 1
            if seed in (1, 25, 50, 75, 100):
                print(f"bus lockstep seed={seed:3d} PASS retired={cnt} {res.stdout.strip()}", flush=True)

        # 2. All 38 non-fence official ACT4 tests/rv32i/I/*.S with random 0..2 cycle delays
        act_pass = 0
        act_sig_words = 0
        for src in sorted(ACT_I_DIR.glob("I-*.S")):
            name = src.stem
            if name == "I-fence-00":
                continue
            txt = src.read_text(encoding="utf-8", errors="replace")
            csrc = src
            if ".insn 0x" in txt:
                csrc = tmp / f"{name}.S"
                csrc.write_text(re.sub(r"\.insn\s+(0x[0-9a-fA-F]+)", r".word \1", txt), encoding="utf-8")
            elf = tmp / f"{name}.elf"
            binf = tmp / f"{name}.bin"
            sp_log = tmp / f"{name}_sp.log"
            rt_log = tmp / f"{name}_rt.log"
            subprocess.run(
                ["riscv64-unknown-elf-gcc", "-march=rv32i", "-mabi=ilp32", "-nostdlib", "-nostartfiles", "-static",
                 "-I", str(REPO / "verif" / "arch_test"),
                 "-T", str(REPO / "verif" / "arch_test" / "link.ld"),
                 "-o", str(elf), str(csrc)],
                check=True,
            )
            syms = get_symbols(elf)
            tohost, s0, s1 = syms["tohost"], syms["signature_base"], syms["signature_end"]
            subprocess.run(["riscv64-unknown-elf-objcopy", "-O", "binary", str(elf), str(binf)], check=True)
            subprocess.run(
                [str(SPIKE), "--isa=rv32i", "-m0x80000000:0x400000", "--instructions=150000",
                 "-l", "--log-commits", f"--log={sp_log}", str(elf)],
                check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            subprocess.run(
                [str(sim_bin), str(binf), str(rt_log), f"{tohost:08x}", "300000", "2", "12345"],
                capture_output=True, text=True, check=True,
            )
            sp_sig = extract_spike_sig(sp_log, s0, s1, tohost)
            rt_sig = extract_rtl_sig(rt_log, s0, s1, tohost)
            ok_nop = (name == "I-nop-00" and len(sp_sig) == 0 and len(rt_sig) == 0)
            if (len(sp_sig) == 0 or sp_sig != rt_sig) and not ok_nop:
                print(f"[FAIL] Bus ACT4 {name}", flush=True)
                sys.exit(1)
            act_pass += 1
            act_sig_words += len(rt_sig)
        print(f"BUS ACT4 PASS: {act_pass}/38 tests ({act_sig_words} sig words) with random 0..2 cycle delays", flush=True)

        report = [
            "STEP 2 BUS HANDSHAKE REGRESSION SUMMARY (random imem_ready & dmem_ready delays)",
            f"Lockstep (0..3 cycle random delays): {passed_ls}/100 seeds PASS, {tot_insns} instructions matched, imem_waits={tot_imem_w}, dmem_waits={tot_dmem_w}",
            f"ACT4 rv32i/I (0..2 cycle random delays): {act_pass}/38 PASS (1 SKIP: I-fence-00), {act_sig_words} signature words matched vs Spike",
        ]
        (EVID / "bus_regression.txt").write_text("\n".join(report) + "\n", encoding="ascii")
        print("\n".join(report), flush=True)

if __name__ == "__main__":
    main()
