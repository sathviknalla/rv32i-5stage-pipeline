#!/usr/bin/env python3
"""Compile and execute all 38 non-fence official ACT4 tests/rv32i/I/*.S tests
verbatim on rv32i_core (Verilator, 4 MB unified mem) and verify every
RVTEST_SIGUPD signature word against Spike.

I-fence-00.S is explicitly skipped because FENCE is not implemented.
Uses Spike as reference model (Sail not installed in this environment).
"""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
EVID = REPO / "evidence" / "step1"
ACT_I_DIR = Path.home() / "tools" / "riscv-arch-test" / "tests" / "rv32i" / "I"
SPIKE = Path.home() / "tools" / "spike_install" / "bin" / "spike"
LOCKSTEP_CPP = REPO / "verif" / "lockstep" / "sim_main.cpp"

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
    tests = sorted(ACT_I_DIR.glob("I-*.S"))
    skipped = []
    rows = []
    passed = 0
    failed = 0
    total_sig_words = 0

    with tempfile.TemporaryDirectory(prefix="rv32i_act4_") as td:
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
                str(LOCKSTEP_CPP),
            ],
            check=True,
        )
        sim_bin = obj_dir / "Vrv32i_core"

        for src in tests:
            name = src.stem
            if name == "I-fence-00":
                skipped.append((name, "FENCE instruction not implemented in rv32i_core"))
                rows.append(f"{name:16s}  SKIP   cycles=     -  sig_words=   -  FENCE not implemented")
                continue

            elf = tmp / f"{name}.elf"
            binf = tmp / f"{name}.bin"
            sp_log = tmp / f"{name}_spike.log"
            rt_log = tmp / f"{name}_rtl.log"

            # Preprocess Ubuntu binutils 2.35 quirk: ".insn 0x..." -> ".word 0x..."
            src_text = src.read_text(encoding="utf-8", errors="replace")
            if ".insn 0x" in src_text:
                src_fixed = tmp / f"{name}.S"
                src_fixed.write_text(re.sub(r"\.insn\s+(0x[0-9a-fA-F]+)", r".word \1", src_text), encoding="utf-8")
                compile_src = src_fixed
            else:
                compile_src = src

            res_cc = subprocess.run(
                [
                    "riscv64-unknown-elf-gcc",
                    "-march=rv32i", "-mabi=ilp32",
                    "-nostdlib", "-nostartfiles", "-static",
                    "-I", str(HERE),
                    "-T", str(HERE / "link.ld"),
                    "-o", str(elf),
                    str(compile_src),
                ],
                capture_output=True, text=True,
            )
            if res_cc.returncode != 0:
                failed += 1
                rows.append(f"{name:16s}  FAIL   compile error: {res_cc.stderr.strip().splitlines()[-1][:80]}")
                print(rows[-1], flush=True)
                continue
            syms = get_symbols(elf)
            tohost = syms["tohost"]
            sig_start = syms["signature_base"]
            sig_end = syms["signature_end"]

            subprocess.run(["riscv64-unknown-elf-objcopy", "-O", "binary", str(elf), str(binf)], check=True)

            # Run Spike reference
            res_sp = subprocess.run(
                [
                    str(SPIKE), "--isa=rv32i", "-m0x80000000:0x400000",
                    "--instructions=150000",
                    "-l", "--log-commits", f"--log={sp_log}", str(elf),
                ],
                capture_output=True, text=True,
            )
            if res_sp.returncode != 0:
                print(f"[SPIKE WARN] {name}: rc={res_sp.returncode} stderr={res_sp.stderr.strip()[:200]}", flush=True)

            # Run Verilator RTL
            res_rtl = subprocess.run(
                [str(sim_bin), str(binf), str(rt_log), f"{tohost:08x}", "150000"],
                capture_output=True, text=True,
            )
            m_cyc = re.search(r"cycles=(\d+)", res_rtl.stdout)
            cyc = int(m_cyc.group(1)) if m_cyc else -1

            sp_sig = extract_spike_sig(sp_log, sig_start, sig_end, tohost)
            rt_sig = extract_rtl_sig(rt_log, sig_start, sig_end, tohost)

            ok_nop = (name == "I-nop-00" and res_rtl.returncode == 0 and len(sp_sig) == 0 and len(rt_sig) == 0)
            if (res_rtl.returncode != 0 or len(sp_sig) == 0 or sp_sig != rt_sig) and not ok_nop:
                failed += 1
                detail = f"rc={res_rtl.returncode} sp_len={len(sp_sig)} rt_len={len(rt_sig)}"
                if sp_sig != rt_sig:
                    for idx in range(min(len(sp_sig), len(rt_sig))):
                        if sp_sig[idx] != rt_sig[idx]:
                            detail += f" first_diff@{idx}: sp={sp_sig[idx]} rt={rt_sig[idx]}"
                            break
                rows.append(f"{name:16s}  FAIL   cycles={cyc:6d}  sig_words={len(rt_sig):4d}  {detail}")
                print(rows[-1], flush=True)
            else:
                passed += 1
                total_sig_words += len(rt_sig)
                rows.append(f"{name:16s}  PASS   cycles={cyc:6d}  sig_words={len(rt_sig):4d}")
                print(rows[-1], flush=True)

    summary = [
        f"ACT4 RV32I/I SUITE SUMMARY: {passed} PASS, {failed} FAIL, {len(skipped)} SKIP ({total_sig_words} total signature words matched vs Spike)",
        "Reference model: Spike 1.1.1-dev (Sail not installed in this environment)",
        "Skipped tests:",
        *[f"  - {n}: {r}" for n, r in skipped],
        "---",
        *rows,
    ]
    out_file = EVID / "act4_summary.txt"
    out_file.write_text("\n".join(summary) + "\n", encoding="ascii")
    print(summary[0], flush=True)
    if failed:
        sys.exit(1)

if __name__ == "__main__":
    main()
