#!/usr/bin/env bash
set -euo pipefail

export PATH="/home/sathvik/tools/spike_install/bin:$HOME/.local/bin:$PATH"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
TMP=$(mktemp -d /tmp/rv32i_mut_XXXXXX)
trap 'rm -rf "$TMP"' EXIT

echo "=== Mutation Test Suite ($(date -Iseconds)) ==="
echo "Repo: $REPO"

# Prepare temp copy
cp -r "$REPO" "$TMP/repo"
python3 "$TMP/repo/tests/gen_rv32i_tests.py" >/dev/null

# Mutation 1: break stall && !pc_redirect -> stall in rv32i_core.v
echo ""
echo "=== MUTATION 1: .stall(stall && !pc_redirect) -> .stall(stall) ==="
sed -i 's/\.stall(stall && !pc_redirect)/.stall(stall)/' "$TMP/repo/rv32i_core.v"
if (cd "$TMP/repo" && iverilog -o sim_m1.vvp rv32i_core.v instr_mem.v data_mem.v tb_rv32i_core.v && vvp sim_m1.vvp); then
    echo "MUTATION 1 RESULT: NOT CAUGHT BY DIRECTED TEST"
else
    echo "MUTATION 1 RESULT: CAUGHT BY DIRECTED TEST"
fi
if python3 "$TMP/repo/verif/lockstep/run_lockstep.py" 5 200; then
    echo "ERROR: Lockstep FAILED to catch Mutation 1!"
    exit 1
else
    echo "MUTATION 1 RESULT: CAUGHT BY SPIKE LOCKSTEP"
fi

# Restore rv32i_core.v
cp "$REPO/rv32i_core.v" "$TMP/repo/rv32i_core.v"

# Mutation 2: break SRA (sa >>> b[4:0]) -> SRL (a >> b[4:0]) in rv32i_core.v
echo ""
echo "=== MUTATION 2: SRA (sa >>> b[4:0]) -> SRL (a >> b[4:0]) ==="
sed -i 's/sa >>> b\[4:0\]/a >> b[4:0]/' "$TMP/repo/rv32i_core.v"
if (cd "$TMP/repo" && iverilog -o sim_m2.vvp rv32i_core.v instr_mem.v data_mem.v tb_rv32i_core.v && vvp sim_m2.vvp); then
    echo "ERROR: Directed test FAILED to catch Mutation 2!"
    exit 1
else
    echo "MUTATION 2 RESULT: CAUGHT BY DIRECTED TEST"
fi
if python3 "$TMP/repo/verif/lockstep/run_lockstep.py" 3 200; then
    echo "ERROR: Lockstep FAILED to catch Mutation 2!"
    exit 1
else
    echo "MUTATION 2 RESULT: CAUGHT BY SPIKE LOCKSTEP"
fi

echo ""
echo "ALL MUTATIONS CAUGHT AS EXPECTED."
