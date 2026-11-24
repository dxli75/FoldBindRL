#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F25A
# Read-only audit after F24E_R1 PASS.
#
# Purpose:
#   - verify the current 5-candidate monomer-gate core;
#   - identify the exact 2 monomer-PASS candidate IDs;
#   - audit the existing F14/F15 Boltz2 workplan/executor contracts;
#   - verify offline-cache / MSA / receptor provenance requirements;
#   - do NOT build or execute Boltz2 yet.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F25A_audit_offline_boltz2_workplan_and_executor_contracts.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local workplan_sha="cdcbf4c405a82d85c329f808d68bce44da614c37c0287b8a45128d6c7efe72f9"
    local esmfold_run_sha="a21fc03e9a25b2c2ddf6f5bad2ebb91674fa1aa47357a285eb423660ddf7c806"
    local monomer_gate_sha="58175867873605a1d65f8fe338d64fb7fd269df1de5b7b7aff68e606908e5470"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local workplan="$project/cache/mcts_portfolio_esmfold_workplans/$workplan_sha.json"
    local esmfold_run="$project/cache/terminal_esmfold_runs/$esmfold_run_sha.json"
    local monomer_gate="$project/cache/mcts_portfolio_monomer_gates/$monomer_gate_sha.json"

    local f14="$project/scripts/admin/120F14_build_real_interleaved_boltz2_workplan.sh"
    local f15="$project/scripts/admin/120F15_execute_real_interleaved_boltz2.sh"
    local f15r1="$project/scripts/admin/120F15_R1_repair_boltz2_msa_policy_audit.sh"

    local summary="$log_root/120F25A_SUMMARY.txt"
    local report="$log_root/120F25A_offline_boltz2_workplan_and_executor_contracts.txt"
    local log="$log_root/120F25A_audit_offline_boltz2_workplan_and_executor_contracts.log"

    local rc=0
    mkdir -p "$log_root"
    : > "$report"
    : > "$log"

    for required in \
        "$python_bin" \
        "$portfolio" "$workplan" "$esmfold_run" "$monomer_gate" \
        "$f14" "$f15"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F25A_STATUS=FAIL"
            echo "RC=122501"
            echo "REASON=F25A_PREREQUISITE_MISSING"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 122
    fi

    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$portfolio" "$workplan" "$esmfold_run" "$monomer_gate" \
        "$portfolio_sha" "$workplan_sha" "$esmfold_run_sha" "$monomer_gate_sha" \
        "$f14" "$f15" "$f15r1" \
        > "$report" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import importlib
import inspect
import json
import re
import sys
from pathlib import Path

(
    project_s,
    portfolio_s,
    workplan_s,
    esmfold_run_s,
    monomer_gate_s,
    portfolio_sha,
    workplan_sha,
    esmfold_run_sha,
    monomer_gate_sha,
    f14_s,
    f15_s,
    f15r1_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
portfolio_path = Path(portfolio_s).resolve()
workplan_path = Path(workplan_s).resolve()
esmfold_run_path = Path(esmfold_run_s).resolve()
monomer_gate_path = Path(monomer_gate_s).resolve()
f14 = Path(f14_s).resolve()
f15 = Path(f15_s).resolve()
f15r1 = Path(f15r1_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

for path, expected in (
    (portfolio_path, portfolio_sha),
    (workplan_path, workplan_sha),
    (esmfold_run_path, esmfold_run_sha),
    (monomer_gate_path, monomer_gate_sha),
):
    actual = sha256(path)
    if actual != expected:
        raise SystemExit(
            f"F25A_CONTENT_ADDRESS_HASH_DIFFERS:{path}:"
            f"actual={actual}:expected={expected}"
        )

portfolio = load(portfolio_path)
workplan = load(workplan_path)
esmfold_run = load(esmfold_run_path)
gate = load(monomer_gate_path)

print("STAGE_120F25A_MODE=READ_ONLY")

# ------------------------------------------------------------------
# 1. Verify current monomer-gate truth and extract the 2 PASS candidates.
# ------------------------------------------------------------------
checks = {
    "gate_contract": (
        gate.get("contract"),
        "mcts-portfolio-scaffold-conditioned-monomer-gate-v1",
    ),
    "source_portfolio": (
        gate.get("source_portfolio_sha256"),
        portfolio_sha,
    ),
    "esmfold_workplan": (
        gate.get("esmfold_workplan_sha256"),
        workplan_sha,
    ),
    "esmfold_run": (
        gate.get("esmfold_run_sha256"),
        esmfold_run_sha,
    ),
    "candidate_count": (
        int(gate.get("candidate_count", -1)),
        5,
    ),
    "pass_count": (
        int(gate.get("monomer_gate_pass_count", -1)),
        2,
    ),
    "fail_count": (
        int(gate.get("monomer_gate_fail_count", -1)),
        3,
    ),
    "boltz_ready": (
        gate.get("real_boltz_execution_status"),
        "READY_AFTER_MONOMER_GATE",
    ),
}
for label, (actual, expected) in checks.items():
    if actual != expected:
        raise SystemExit(
            f"F25A_MONOMER_GATE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

results = gate.get("results")
if not isinstance(results, list) or len(results) != 5:
    raise SystemExit("F25A_MONOMER_GATE_RESULTS_INVENTORY_DIFFERS")

passed = []
failed = []
for row in results:
    # Support both explicit pass booleans and failure-list semantics.
    if "passed" in row:
        is_pass = bool(row["passed"])
    elif "monomer_gate_pass" in row:
        is_pass = bool(row["monomer_gate_pass"])
    else:
        failures = row.get("failure_reasons", row.get("failures", []))
        is_pass = isinstance(failures, list) and len(failures) == 0

    item = {
        "candidate_id": str(row.get("candidate_id", "")),
        "root_id": str(row.get("root_id", "")),
        "context_id": str(row.get("context_id", "")),
        "scaffold_id": str(row.get("scaffold_id", "")),
        "sequence": str(row.get("sequence", "")),
        "passed": is_pass,
        "failure_reasons": row.get(
            "failure_reasons",
            row.get("failures", []),
        ),
    }
    if not item["candidate_id"] or not item["sequence"]:
        raise SystemExit("F25A_GATE_RESULT_IDENTITY_MISSING")
    (passed if is_pass else failed).append(item)

if len(passed) != 2 or len(failed) != 3:
    raise SystemExit(
        f"F25A_GATE_PASS_FAIL_EXTRACTION_DIFFERS:"
        f"pass={len(passed)}:fail={len(failed)}"
    )

print()
print("===== MONOMER PASS CANDIDATES =====")
for row in sorted(passed, key=lambda x: x["candidate_id"]):
    print(
        f"CANDIDATE_ID={row['candidate_id']} "
        f"ROOT_ID={row['root_id']} "
        f"CONTEXT_ID={row['context_id']} "
        f"SCAFFOLD_ID={row['scaffold_id']} "
        f"SEQUENCE_LENGTH={len(row['sequence'])}"
    )

print()
print("===== MONOMER FAIL CANDIDATES =====")
for row in sorted(failed, key=lambda x: x["candidate_id"]):
    print(
        f"CANDIDATE_ID={row['candidate_id']} "
        f"FAILURE_REASONS={json.dumps(row['failure_reasons'], sort_keys=True)}"
    )

print("F25A_MONOMER_PASS_CANDIDATE_COUNT=2")
print("F25A_MONOMER_FAIL_CANDIDATE_COUNT=3")

# ------------------------------------------------------------------
# 2. Static parse exact F14/F15 shell contracts.
# ------------------------------------------------------------------
def shell_hints(path: Path, label: str):
    text = path.read_text(encoding="utf-8", errors="replace")
    print()
    print(f"===== {label} SOURCE CONTRACT =====")
    print(f"FILE={path}")
    tokens = (
        "boltz",
        "workplan",
        "monomer",
        "gate",
        "offline",
        "cache",
        "msa",
        "receptor",
        "target",
        "candidate",
        "CUDA",
        "physical_gpu",
        "python",
        "sha",
        "write",
    )
    for i, line in enumerate(text.splitlines(), 1):
        if any(tok.lower() in line.lower() for tok in tokens):
            print(f"{i}:{line}")

shell_hints(f14, "F14 BOLTZ2 WORKPLAN")
shell_hints(f15, "F15 BOLTZ2 EXECUTOR")
if f15r1.is_file():
    shell_hints(f15r1, "F15_R1 MSA/OFFLINE REPAIR")

# ------------------------------------------------------------------
# 3. Discover Python scripts/modules relevant to Boltz2.
# ------------------------------------------------------------------
print()
print("===== BOLTZ2 SCRIPT DISCOVERY =====")
script_roots = (
    project / "scripts/data",
    project / "scripts/run",
    project / "scripts/diagnostics",
    project / "scripts/admin",
)
script_paths = []
pattern = re.compile(r"(boltz|complex.*workplan|workplan.*complex)", re.I)
for root in script_roots:
    if not root.is_dir():
        continue
    for p in root.rglob("*"):
        if p.is_file() and pattern.search(p.name):
            script_paths.append(p.resolve())

for p in sorted(set(script_paths)):
    print(f"SCRIPT={p}")

def parse_python(path: Path):
    source = path.read_text(encoding="utf-8", errors="replace")
    try:
        tree = ast.parse(source, filename=str(path))
    except SyntaxError:
        return source, None
    return source, tree

def argparse_options(tree):
    if tree is None:
        return []
    out = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        if isinstance(node.func, ast.Attribute) and node.func.attr == "add_argument":
            vals = []
            for arg in node.args:
                if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                    vals.append(arg.value)
            if vals:
                out.append(tuple(vals))
    return out

print()
print("===== BOLTZ2 PYTHON CLI CONTRACTS =====")
for p in sorted(set(script_paths)):
    if p.suffix != ".py":
        continue
    source, tree = parse_python(p)
    opts = argparse_options(tree)
    if opts:
        print(f"--- FILE={p}")
        print("ARGPARSE_OPTIONS=" + json.dumps(opts))
        for i, line in enumerate(source.splitlines(), 1):
            if (
                "ArgumentParser" in line
                or "add_argument" in line
                or "def main" in line
                or "__name__" in line
            ):
                print(f"{i}:{line}")

print()
print("===== BOLTZ2 MODULE DISCOVERY =====")
candidate_modules = (
    "foldbindrl.workers.boltz2",
    "foldbindrl.workers.terminal_boltz2",
    "foldbindrl.terminal.boltz2",
    "foldbindrl.mcts.portfolio_boltz2",
    "foldbindrl.mcts.portfolio_boltz2_bridge",
)
for name in candidate_modules:
    try:
        module = importlib.import_module(name)
    except Exception as exc:
        print(
            f"IMPORT={name} STATUS=FAIL "
            f"ERROR={type(exc).__name__}:{exc}"
        )
        continue

    print(
        f"IMPORT={name} STATUS=PASS "
        f"PATH={getattr(module, '__file__', None)}"
    )
    for attr in sorted(dir(module)):
        if attr.startswith("_"):
            continue
        obj = getattr(module, attr)
        if inspect.isfunction(obj) and getattr(obj, "__module__", None) == name:
            try:
                sig = inspect.signature(obj)
            except Exception:
                continue
            print(f"  FUNCTION={attr}{sig}")
        elif inspect.isclass(obj) and getattr(obj, "__module__", None) == name:
            try:
                sig = inspect.signature(obj)
            except Exception:
                sig = "(signature unavailable)"
            print(f"  CLASS={attr}{sig}")

# ------------------------------------------------------------------
# 4. Audit known offline Boltz2 asset roots without executing Boltz2.
# ------------------------------------------------------------------
print()
print("===== OFFLINE BOLTZ2 ASSET INVENTORY =====")
roots = (
    Path("/public/ldx/x_proj/FoldBindRL/cache/boltz2"),
    project / "cache/boltz2",
    project / "resources/boltz2",
)
for root in roots:
    print(f"ROOT={root} EXISTS={str(root.exists()).lower()}")
    if root.is_dir():
        children = sorted(root.iterdir())
        print(f"  TOP_LEVEL_ENTRY_COUNT={len(children)}")
        for p in children[:40]:
            print(f"  ENTRY={p}")

# ------------------------------------------------------------------
# 5. Identify receptor/MSA references already frozen in current artifacts.
# ------------------------------------------------------------------
print()
print("===== CURRENT ARTIFACT RECEPTOR / MSA REFERENCES =====")
for label, doc in (
    ("PORTFOLIO", portfolio),
    ("WORKPLAN", workplan),
    ("MONOMER_GATE", gate),
):
    print(f"--- {label}")
    def walk(obj, path=""):
        if isinstance(obj, dict):
            for k, v in obj.items():
                child = f"{path}.{k}" if path else str(k)
                low = child.lower()
                if any(tok in low for tok in ("msa", "receptor", "target_structure", "target_path")):
                    rendered = json.dumps(v, ensure_ascii=False, sort_keys=True)
                    print(f"{child}={rendered[:3000]}")
                walk(v, child)
        elif isinstance(obj, list):
            for i, v in enumerate(obj):
                walk(v, f"{path}[{i}]")
    walk(doc)

print()
print("F25A_OFFLINE_BOLTZ2_EXECUTION_STARTED=false")
print("F25A_READY_TO_BUILD_EXACT_F25B=true")
print("GPU_REQUIRED=false")
print("BOLTZ2_STARTED=false")
print("PRODUCTION_CODE_MODIFIED=false")
print("SOURCE_ARTIFACTS_UNCHANGED=true")
print("ACTIVE_CHECKPOINT_UNCHANGED=true")
print("TERMINAL_REWARD_UNCHANGED=true")
print("EXACTLY_ONCE_BACKUP_UNCHANGED=true")
print("TRAINING_LOSS_UNCHANGED=true")
print("PROMOTION_THRESHOLDS_UNCHANGED=true")
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F25A_STATUS=FAIL"
            echo "RC=122509"
            echo "AUDIT_RC=$rc"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 122
    fi

    {
        echo "STAGE_120F25A_STATUS=PASS"
        echo "MONOMER_GATE_SHA256=$monomer_gate_sha"
        echo "MONOMER_PASS_CANDIDATE_COUNT=2"
        echo "MONOMER_FAIL_CANDIDATE_COUNT=3"
        echo "F14_F15_BOLTZ2_CONTRACT_AUDIT_COMPLETE=true"
        echo "OFFLINE_BOLTZ2_ASSET_AUDIT_COMPLETE=true"
        echo "BOLTZ2_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "NEXT=F25B_BUILD_OFFLINE_BOLTZ2_WORKPLAN_FOR_2_MONOMER_PASS_CANDIDATES"
        echo "REPORT=$report"
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
