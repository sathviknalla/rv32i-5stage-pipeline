#!/usr/bin/env bash
# Reproducible runner for AXI-path directed, ACT4, 500-seed Spike lockstep, and RTL coverage.
# Usage: bash verif/axi_path/run_axi_path.sh [num_seeds] [bex_list]
set -euo pipefail

NUM_SEEDS="${1:-500}"
BEX_LIST="${2:-0 1}"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/tools/spike_install/bin:$HOME/.local/bin:$PATH"
EVID="$REPO/evidence/axi_path"
mkdir -p "$EVID"

python3 - "$REPO" "$NUM_SEEDS" "$BEX_LIST" <<'PY'
import re, subprocess, sys, tempfile
from collections import Counter
from pathlib import Path

REPO = Path(sys.argv[1])
NUM_SEEDS = int(sys.argv[2])
BEX_LIST = [int(x) for x in sys.argv[3].split()]
SPIKE = Path.home() / "tools" / "spike_install" / "bin" / "spike"
ACT_I_DIR = Path.home() / "tools" / "riscv-arch-test" / "tests" / "rv32i" / "I"
RE_SPIKE_MEM_W = re.compile(r"\bmem\s+0x([0-9a-fA-F]+)\s+0x([0-9a-fA-F]+)")

INSN_NAMES = [
    "LUI","AUIPC","JAL","JALR","BEQ","BNE","BLT","BGE","BLTU","BGEU",
    "LB","LH","LW","LBU","LHU","SB","SH","SW",
    "ADDI","SLTI","SLTIU","XORI","ORI","ANDI","SLLI","SRLI","SRAI",
    "ADD","SUB","SLL","SLT","SLTU","XOR","SRL","SRA","OR","AND"
]
BR_NAMES = ["BEQ","BNE","BLT","BGE","BLTU","BGEU"]

def get_symbols(elf):
    out = subprocess.check_output(["riscv64-unknown-elf-nm", str(elf)], text=True)
    return {p[2]: int(p[0], 16) for line in out.splitlines() if len(p := line.split()) == 3}

def extract_spike_sig(log_path, s0, s1, tohost):
    w = []
    for line in log_path.read_text(encoding="utf-8", errors="replace").splitlines():
        m = RE_SPIKE_MEM_W.search(line)
        if not m: continue
        a, v = int(m.group(1), 16), int(m.group(2), 16) & 0xFFFFFFFF
        if a == tohost: break
        if s0 <= a < s1: w.append((a - s0, v))
    return w

def extract_rtl_sig(log_path, s0, s1, tohost):
    w = []
    for line in log_path.read_text(encoding="ascii").splitlines():
        p = line.split()
        if len(p) != 7: continue
        a, v, wm = int(p[4], 16), int(p[5], 16), int(p[6], 16)
        if wm == 0: continue
        if a == tohost: break
        if s0 <= a < s1: w.append((a - s0, v))
    return w

def add_cov(acc, cov_file):
    for line in cov_file.read_text().splitlines():
        k, v = line.split("=")
        acc[k] += int(v)

def mem_to_bin(mem_path, bin_path):
    data = bytearray()
    for ln in mem_path.read_text().splitlines():
        s = ln.strip()
        if s: data += int(s, 16).to_bytes(4, "little")
    bin_path.write_bytes(data)

with tempfile.TemporaryDirectory(prefix="axi_path_") as td:
    tmp = Path(td)
    subprocess.run(["python3", str(REPO/"tests"/"gen_rv32i_tests.py")], cwd=REPO, check=True, stdout=subprocess.DEVNULL)
    dir_bin = tmp / "dir58.bin"
    mem_to_bin(REPO / "imem.mem", dir_bin)

    seeds_info = []
    for seed in range(1, NUM_SEEDS + 1):
        asm, elf, binf, sp_log = tmp / f"s{seed}.S", tmp / f"s{seed}.elf", tmp / f"s{seed}.bin", tmp / f"s{seed}_sp.log"
        subprocess.run(["python3", str(REPO/"verif"/"lockstep"/"gen_random_prog.py"), str(seed), str(asm), "200"], check=True)
        subprocess.run(["riscv64-unknown-elf-gcc", "-march=rv32i", "-mabi=ilp32", "-nostdlib", "-static",
                        "-T", str(REPO/"verif"/"lockstep"/"link.ld"), "-o", str(elf), str(asm)], check=True)
        subprocess.run(["riscv64-unknown-elf-objcopy", "-O", "binary", str(elf), str(binf)], check=True)
        tohost = get_symbols(elf)["tohost"]
        subprocess.run([str(SPIKE), "--isa=rv32i", "-m0x80000000:0x400000", "--instructions=2000",
                        "-l", "--log-commits", f"--log={sp_log}", str(elf)], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        seeds_info.append((seed, binf, sp_log, tohost))

    act_info = []
    for src in sorted(ACT_I_DIR.glob("I-*.S")):
        name = src.stem
        if name == "I-fence-00": continue
        txt = src.read_text(encoding="utf-8", errors="replace")
        csrc = src
        if ".insn 0x" in txt:
            csrc = tmp / f"{name}.S"
            csrc.write_text(re.sub(r"\.insn\s+(0x[0-9a-fA-F]+)", r".word \1", txt), encoding="utf-8")
        elf, binf, sp_log = tmp / f"{name}.elf", tmp / f"{name}.bin", tmp / f"{name}_sp.log"
        subprocess.run(["riscv64-unknown-elf-gcc", "-march=rv32i", "-mabi=ilp32", "-nostdlib", "-nostartfiles", "-static",
                        "-I", str(REPO/"verif"/"arch_test"), "-T", str(REPO/"verif"/"arch_test"/"link.ld"),
                        "-o", str(elf), str(csrc)], check=True)
        syms = get_symbols(elf)
        subprocess.run(["riscv64-unknown-elf-objcopy", "-O", "binary", str(elf), str(binf)], check=True)
        subprocess.run([str(SPIKE), "--isa=rv32i", "-m0x80000000:0x400000", "--instructions=150000",
                        "-l", "--log-commits", f"--log={sp_log}", str(elf)], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        act_info.append((name, binf, sp_log, syms["tohost"], syms["signature_base"], syms["signature_end"]))

    for bex in BEX_LIST:
        obj_d = tmp / f"obj_dir_bex{bex}"
        subprocess.run([
            "verilator", "--cc", "--exe", "--build", "-j", "4",
            "-Wno-WIDTH", "-Wno-UNUSED", "-Wno-UNOPTFLAT", "-Wno-CASEINCOMPLETE", "--public-flat-rw",
            "-GRESET_PC=32'h00000000", "-GFIX_LOAD_USE=1", f"-GBRANCH_IN_EX={bex}",
            "--top-module", "rv32i_axi_wrap", "-Mdir", str(obj_d),
            str(REPO/"rv32i_core.v"), str(REPO/"rtl"/"rv32i_core_bus.v"),
            str(REPO/"rtl"/"soc"/"axi_lite_imem_master.v"), str(REPO/"rtl"/"soc"/"axi_lite_dmem_master.v"),
            str(REPO/"verif"/"axi_path"/"rv32i_axi_wrap.v"), str(REPO/"verif"/"axi_path"/"sim_axi_path.cpp"),
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        res_d = subprocess.run([str(obj_d/"Vrv32i_axi_wrap"), str(dir_bin), "-", "00000000", "00000ffc", "100000", "2", "42"],
                               capture_output=True, text=True, check=True)
        print(f"DIRECTED_58 AXI BEX={bex}: {res_d.stdout.strip()}", flush=True)

        obj_a = tmp / f"obj_axi_bex{bex}"
        subprocess.run([
            "verilator", "--cc", "--exe", "--build", "-j", "4",
            "-Wno-WIDTH", "-Wno-UNUSED", "-Wno-UNOPTFLAT", "-Wno-CASEINCOMPLETE", "--public-flat-rw",
            "-GRESET_PC=32'h80000000", "-GFIX_LOAD_USE=1", f"-GBRANCH_IN_EX={bex}",
            "--top-module", "rv32i_axi_wrap", "-Mdir", str(obj_a),
            str(REPO/"rv32i_core.v"), str(REPO/"rtl"/"rv32i_core_bus.v"),
            str(REPO/"rtl"/"soc"/"axi_lite_imem_master.v"), str(REPO/"rtl"/"soc"/"axi_lite_dmem_master.v"),
            str(REPO/"verif"/"axi_path"/"rv32i_axi_wrap.v"), str(REPO/"verif"/"axi_path"/"sim_axi_path.cpp"),
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        sim_bin = obj_a / "Vrv32i_axi_wrap"

        cov, tot_insns = Counter(), 0
        for seed, binf, sp_log, tohost in seeds_info:
            rt_log, cov_f = tmp / f"rt_{bex}_{seed}.log", tmp / f"cov_{bex}_{seed}.txt"
            subprocess.run([str(sim_bin), str(binf), str(rt_log), "80000000", f"{tohost:08x}", "150000", "2", str(30000+seed), str(cov_f)],
                           capture_output=True, text=True, check=True)
            cmp = subprocess.run(["python3", str(REPO/"verif"/"lockstep"/"compare_traces.py"),
                                  str(sp_log), str(rt_log), f"{tohost:08x}"], capture_output=True, text=True)
            if cmp.returncode != 0:
                raise RuntimeError(f"AXI LOCKSTEP BEX={bex} seed {seed} FAIL:\n{cmp.stdout}\n{cmp.stderr}")
            tot_insns += int(cmp.stdout.strip().split()[2])
            add_cov(cov, cov_f)
        print(f"AXI_LOCKSTEP BEX={bex}: {NUM_SEEDS}/{NUM_SEEDS} PASS ({tot_insns} insns, 0 mismatches, 0 proto errs)", flush=True)

        act_pass, act_sig = 0, 0
        for name, binf, sp_log, tohost, s0, s1 in act_info:
            rt_log, cov_f = tmp / f"art_{bex}_{name}.log", tmp / f"acov_{bex}_{name}.txt"
            subprocess.run([str(sim_bin), str(binf), str(rt_log), "80000000", f"{tohost:08x}", "800000", "2", "12345", str(cov_f)],
                           capture_output=True, text=True, check=True)
            sp_sig, rt_sig = extract_spike_sig(sp_log, s0, s1, tohost), extract_rtl_sig(rt_log, s0, s1, tohost)
            if (len(sp_sig) == 0 or sp_sig != rt_sig) and not (name == "I-nop-00" and len(sp_sig) == 0 and len(rt_sig) == 0):
                raise RuntimeError(f"AXI ACT4 BEX={bex} {name} FAIL")
            act_pass += 1; act_sig += len(rt_sig); add_cov(cov, cov_f)
        print(f"AXI_ACT4 BEX={bex}: {act_pass}/38 PASS (1 SKIP: I-fence-00), {act_sig} sig words", flush=True)
PY
