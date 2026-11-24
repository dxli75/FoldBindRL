#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F24B
# Exact contract audit before materializing cached ESMFold evidence and applying
# the frozen production monomer gate to the 5-candidate expanded portfolio.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F24B_audit_cached_esmfold_and_monomer_gate_contracts.sh
#
# READ-ONLY:
# - does not execute ESMFold
# - does not execute DSSP
# - does not execute Boltz2
# - does not write monomer-gate scientific artifacts
# - does not modify tree snapshots, candidate ledger, checkpoint, reward,
#   backup state, training loss, or promotion thresholds.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local workplan_sha="cdcbf4c405a82d85c329f808d68bce44da614c37c0287b8a45128d6c7efe72f9"
    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"

    local workplan="$project/cache/mcts_portfolio_esmfold_workplans/$workplan_sha.json"
    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"

    local f12="$project/scripts/admin/120F12_verify_cached_interleaved_esmfold_run.sh"
    local f13="$project/scripts/admin/120F13_evaluate_real_interleaved_monomer_gate.sh"
    local run_esmfold="$project/scripts/run/run_terminal_workplan_esmfold.py"
    local eval_portfolio_gate="$project/scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
    local eval_prod_gate="$project/scripts/data/evaluate_production_monomer_gate.py"
    local cache_audit="$project/scripts/diagnostics/audit_cached_esmfold_full_monomer_metrics.py"

    local summary="$log_root/120F24B_SUMMARY.txt"
    local report="$log_root/120F24B_cached_esmfold_and_monomer_gate_contracts.txt"
    local log="$log_root/120F24B_audit_cached_esmfold_and_monomer_gate_contracts.log"

    local rc=0
    mkdir -p "$log_root"
    : > "$report"
    : > "$log"

    for required in \
        "$python_bin" "$workplan" "$portfolio" \
        "$f12" "$f13" "$run_esmfold" \
        "$eval_portfolio_gate" "$eval_prod_gate" "$cache_audit"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F24B_STATUS=FAIL"
            echo "RC=122421"
            echo "REASON=F24B_PREREQUISITE_MISSING"
            echo "GPU_REQUIRED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 122
    fi

    "$python_bin" - \
        "$project" "$workplan" "$portfolio" \
        "$f12" "$f13" "$run_esmfold" \
        "$eval_portfolio_gate" "$eval_prod_gate" "$cache_audit" \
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
    workplan_s,
    portfolio_s,
    f12_s,
    f13_s,
    run_esmfold_s,
    eval_portfolio_gate_s,
    eval_prod_gate_s,
    cache_audit_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
workplan_path = Path(workplan_s).resolve()
portfolio_path = Path(portfolio_s).resolve()
f12 = Path(f12_s).resolve()
f13 = Path(f13_s).resolve()
run_esmfold = Path(run_esmfold_s).resolve()
eval_portfolio_gate = Path(eval_portfolio_gate_s).resolve()
eval_prod_gate = Path(eval_prod_gate_s).resolve()
cache_audit = Path(cache_audit_s).resolve()

print("STAGE_120F24B_MODE=READ_ONLY")

workplan = json.loads(workplan_path.read_text(encoding="utf-8"))
portfolio = json.loads(portfolio_path.read_text(encoding="utf-8"))

# ----------------------------------------------------------------------
# 1. Exact 5-request cache evidence.
# ----------------------------------------------------------------------
requests = workplan.get("monomer_requests")
if not isinstance(requests, list) or len(requests) != 5:
    raise SystemExit("F24B_WORKPLAN_MONOMER_REQUEST_COUNT_DIFFERS")

record_root = (
    project / "cache/monomer_predictions/fair-esm-esmfold-cli-batch-v1"
)
pdb_root = (
    project / "cache/monomer_structures/fair-esm-esmfold-cli-batch-v1"
)

print()
print("===== EXACT CACHED ESMFOLD EVIDENCE =====")
for i, req in enumerate(requests, 1):
    key = str(req.get("request_cache_key", ""))
    seq = str(req.get("sequence", ""))
    cids = req.get("candidate_ids", [])
    record = record_root / f"{key}.json"
    pdb = pdb_root / f"{key}.pdb"

    if not re.fullmatch(r"[0-9a-f]{64}", key):
        raise SystemExit(f"F24B_INVALID_REQUEST_KEY:index={i}")
    if not seq:
        raise SystemExit(f"F24B_EMPTY_SEQUENCE:index={i}")
    if not record.is_file() or not pdb.is_file():
        raise SystemExit(f"F24B_CACHE_PAIR_MISSING:key={key}")

    doc = json.loads(record.read_text(encoding="utf-8"))
    if doc.get("contract") != "esmfold-monomer-evidence-v1":
        raise SystemExit(f"F24B_CACHE_RECORD_CONTRACT_DIFFERS:key={key}")
    if doc.get("request_cache_key") != key:
        raise SystemExit(f"F24B_CACHE_RECORD_IDENTITY_DIFFERS:key={key}")

    print(
        f"REQUEST_{i} key={key} candidates={len(cids)} "
        f"seq_len={len(seq)} record={record} pdb={pdb}"
    )

print("F24B_EXACT_CACHE_PAIR_COUNT=5")
print("F24B_EXACT_CACHE_RECORD_CONTRACTS=PASS")

# ----------------------------------------------------------------------
# 2. Parse Python entrypoints and argparse contracts statically.
# ----------------------------------------------------------------------
def parse_python_file(path: Path):
    source = path.read_text(encoding="utf-8", errors="replace")
    tree = ast.parse(source, filename=str(path))
    return source, tree

def function_names(tree):
    return [
        node.name
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]

def argparse_options(tree):
    values = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        func = node.func
        if isinstance(func, ast.Attribute) and func.attr == "add_argument":
            args = []
            for arg in node.args:
                if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                    args.append(arg.value)
            if args:
                values.append(tuple(args))
    return values

print()
print("===== PYTHON CLI CONTRACTS =====")
for path in (run_esmfold, eval_portfolio_gate, eval_prod_gate, cache_audit):
    source, tree = parse_python_file(path)
    print(f"--- FILE={path}")
    print("FUNCTIONS=" + ",".join(function_names(tree)))
    opts = argparse_options(tree)
    print("ARGPARSE_OPTIONS=" + json.dumps(opts))
    for i, line in enumerate(source.splitlines(), 1):
        if (
            "ArgumentParser" in line
            or "add_argument" in line
            or "def main" in line
            or "__name__" in line
        ):
            print(f"{i}:{line}")

# ----------------------------------------------------------------------
# 3. Print exact prior F12/F13 shell invocations and fixed artifact bindings.
# ----------------------------------------------------------------------
def print_relevant_shell(path: Path, label: str):
    text = path.read_text(encoding="utf-8", errors="replace")
    print()
    print(f"===== {label} EXACT SOURCE =====")
    print(f"FILE={path}")
    tokens = (
        "WORKPLAN",
        "PORTFOLIO",
        "ESMFOLD",
        "MONOMER",
        "DSSP",
        "PYTHON",
        "cache",
        "evaluate_",
        "run_terminal",
        "sha",
        "CUDA",
    )
    for i, line in enumerate(text.splitlines(), 1):
        if any(tok.lower() in line.lower() for tok in tokens):
            print(f"{i}:{line}")

print_relevant_shell(f12, "F12 CACHED ESMFOLD")
print_relevant_shell(f13, "F13 MONOMER GATE")

# ----------------------------------------------------------------------
# 4. Inspect module public signatures to avoid inventing F24C calls.
# ----------------------------------------------------------------------
print()
print("===== MODULE PUBLIC CALL SIGNATURES =====")
modules = (
    "foldbindrl.workers.esmfold_batch",
    "foldbindrl.workers.terminal_esmfold",
    "foldbindrl.terminal.production_monomer_gate",
    "foldbindrl.mcts.portfolio_monomer_gate",
)
for name in modules:
    module = importlib.import_module(name)
    print(f"--- MODULE={name} PATH={getattr(module, '__file__', None)}")
    for attr_name in sorted(dir(module)):
        if attr_name.startswith("_"):
            continue
        obj = getattr(module, attr_name)
        if inspect.isfunction(obj) and getattr(obj, "__module__", None) == name:
            try:
                sig = inspect.signature(obj)
            except Exception:
                continue
            print(f"FUNCTION={attr_name}{sig}")
        elif inspect.isclass(obj) and getattr(obj, "__module__", None) == name:
            try:
                sig = inspect.signature(obj)
            except Exception:
                sig = "(signature unavailable)"
            print(f"CLASS={attr_name}{sig}")

# ----------------------------------------------------------------------
# 5. Inspect gate configuration authority in the immutable workplan.
# ----------------------------------------------------------------------
print()
print("===== WORKPLAN FROZEN CONFIG AUTHORITY =====")
for key in sorted(workplan):
    low = key.lower()
    if (
        "config" in low
        or "metric" in low
        or "dssp" in low
        or "monomer" in low
        or "esmfold" in low
    ):
        value = workplan[key]
        if key == "monomer_requests":
            print(f"{key}=<5 requests>")
        else:
            print(f"{key}={json.dumps(value, ensure_ascii=False, sort_keys=True)}")

# ----------------------------------------------------------------------
# 6. Inspect portfolio/core bindings needed by portfolio_monomer_gate.
# ----------------------------------------------------------------------
print()
print("===== PORTFOLIO CANDIDATE BINDING AUTHORITY =====")
for key in sorted(portfolio):
    low = key.lower()
    if (
        "candidate" in low
        or "context" in low
        or "scaffold" in low
        or "wave" in low
        or "checkpoint" in low
    ):
        value = portfolio[key]
        if isinstance(value, (dict, list)):
            print(
                f"{key}={json.dumps(value, ensure_ascii=False, sort_keys=True)[:4000]}"
            )
        else:
            print(f"{key}={value!r}")

print()
print("F24B_READY_TO_BUILD_EXACT_F24C=true")
print("F24B_GPU_EXECUTION_REQUIRED=false")
print("F24B_ESMFOLD_REINFERENCE_REQUIRED=false")
print("F24B_DSSP_EXECUTION_STARTED=false")
print("F24B_BOLTZ2_EXECUTION_STARTED=false")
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
            echo "STAGE_120F24B_STATUS=FAIL"
            echo "RC=122429"
            echo "AUDIT_RC=$rc"
            echo "GPU_REQUIRED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 122
    fi

    {
        echo "STAGE_120F24B_STATUS=PASS"
        echo "EXACT_CACHED_ESMFOLD_EVIDENCE_COUNT=5"
        echo "CACHED_ESMFOLD_RECORD_CONTRACTS_VERIFIED=true"
        echo "EXACT_F12_F13_ENTRYPOINTS_AUDITED=true"
        echo "PYTHON_CLI_CONTRACTS_AUDITED=true"
        echo "MODULE_PUBLIC_SIGNATURES_AUDITED=true"
        echo "ESMFOLD_REINFERENCE_REQUIRED=false"
        echo "GPU_REQUIRED=false"
        echo "DSSP_EXECUTION_STARTED=false"
        echo "BOLTZ2_EXECUTION_STARTED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "NEXT=F24C_MATERIALIZE_CACHED_ESMFOLD_AND_RUN_FROZEN_MONOMER_GATE"
        echo "REPORT=$report"
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
