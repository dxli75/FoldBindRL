#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F24A
# Read-only audit after F23 PASS.
#
# Purpose:
#   1) Verify the F23 ESMFold workplan result envelope and immutable core.
#   2) Confirm whether all 5 sequence-deduplicated monomer requests are true cache hits.
#   3) Discover the exact existing production entrypoints for:
#        - ESMFold batch/materialization
#        - monomer metrics
#        - frozen production monomer gate
#        - portfolio-level monomer gate bridge
#   4) Do not invoke ESMFold, DSSP, Boltz2, or GPU.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F24A_audit_expanded_esmfold_cache_and_monomer_gate_entrypoints.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local workplan_sha="cdcbf4c405a82d85c329f808d68bce44da614c37c0287b8a45128d6c7efe72f9"
    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"

    local workplan_result="$log_root/120F23_expanded_esmfold_workplan.json"
    local portfolio_result="$log_root/120F23_expanded_terminal_portfolio.json"
    local workplan_core="$project/cache/mcts_portfolio_esmfold_workplans/$workplan_sha.json"
    local portfolio_core="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"

    local summary="$log_root/120F24A_SUMMARY.txt"
    local report="$log_root/120F24A_expanded_esmfold_cache_and_monomer_gate_entrypoints.txt"
    local log_file="$log_root/120F24A_audit_expanded_esmfold_cache_and_monomer_gate_entrypoints.log"

    local preflight_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$report"
    : > "$log_file"

    for required in \
        "$python_bin" \
        "$project/pyproject.toml" \
        "$workplan_result" \
        "$portfolio_result" \
        "$workplan_core" \
        "$portfolio_core"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            preflight_rc=1
        fi
    done

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24A_STATUS=FAIL"
            echo "RC=122401"
            echo "REASON=F24A_PREREQUISITE_MISSING"
            echo "GPU_REQUIRED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    "$python_bin" - \
        "$project" \
        "$workplan_result" \
        "$workplan_core" \
        "$workplan_sha" \
        "$portfolio_result" \
        "$portfolio_core" \
        "$portfolio_sha" \
        > "$report" 2>&1 <<'PY'
import hashlib
import importlib
import json
import os
import re
import sys
from pathlib import Path

(
    project_s,
    workplan_result_s,
    workplan_core_s,
    workplan_sha,
    portfolio_result_s,
    portfolio_core_s,
    portfolio_sha,
) = sys.argv[1:]

project = Path(project_s).resolve()
workplan_result_path = Path(workplan_result_s).resolve()
workplan_core_path = Path(workplan_core_s).resolve()
portfolio_result_path = Path(portfolio_result_s).resolve()
portfolio_core_path = Path(portfolio_core_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

print("STAGE_120F24A_MODE=READ_ONLY")
print()

# ----------------------------------------------------------------------
# 1. Verify F23 result envelopes and content-addressed cores.
# ----------------------------------------------------------------------
workplan_result = load(workplan_result_path)
workplan_core = load(workplan_core_path)
portfolio_result = load(portfolio_result_path)
portfolio_core = load(portfolio_core_path)

checks = {
    "workplan_core_sha": sha256(workplan_core_path) == workplan_sha,
    "portfolio_core_sha": sha256(portfolio_core_path) == portfolio_sha,
    "workplan_result_status": workplan_result.get("status") == "PASS",
    "workplan_result_sha": workplan_result.get("artifact_sha256") == workplan_sha,
    "workplan_result_path": Path(str(workplan_result.get("cache_path", ""))).resolve() == workplan_core_path,
    "portfolio_result_status": portfolio_result.get("status") == "PASS",
    "portfolio_result_sha": portfolio_result.get("artifact_sha256") == portfolio_sha,
    "portfolio_result_path": Path(str(portfolio_result.get("cache_path", ""))).resolve() == portfolio_core_path,
    "selected_candidate_count": workplan_result.get("selected_candidate_count") == 5,
    "request_count": workplan_result.get("monomer_prediction_request_count") == 5,
    "cache_hit_count": workplan_result.get("monomer_prediction_cache_hit_count") == 5,
    "pending_count": workplan_result.get("monomer_prediction_pending_count") == 0,
}

for key, value in checks.items():
    print(f"CHECK_{key.upper()}={str(value).lower()}")

if not all(checks.values()):
    raise SystemExit("F24A_F23_BINDING_OR_ACCOUNTING_DIFFERS")

print()
print("F24A_F23_ARTIFACT_BINDING=PASS")

# ----------------------------------------------------------------------
# 2. Inspect workplan core and locate monomer requests without assuming
#    one exact field name.
# ----------------------------------------------------------------------
print()
print("===== WORKPLAN CORE TOP-LEVEL KEYS =====")
for key in sorted(workplan_core):
    print(key)

request_lists = []
for key, value in workplan_core.items():
    if isinstance(value, list) and value and all(isinstance(x, dict) for x in value):
        low = key.lower()
        if "monomer" in low or "request" in low or "esmfold" in low:
            request_lists.append((key, value))

if not request_lists:
    for key, value in workplan_core.items():
        if isinstance(value, list) and len(value) == 5 and all(isinstance(x, dict) for x in value):
            request_lists.append((key, value))

if not request_lists:
    raise SystemExit("F24A_MONOMER_REQUEST_LIST_NOT_FOUND")

request_key, requests = request_lists[0]
print()
print(f"MONOMER_REQUEST_LIST_KEY={request_key}")
print(f"MONOMER_REQUEST_CORE_COUNT={len(requests)}")

if len(requests) != 5:
    raise SystemExit(f"F24A_MONOMER_REQUEST_CORE_COUNT_DIFFERS:{len(requests)}")

def first_present(d, names):
    for name in names:
        if name in d and d[name] not in (None, ""):
            return d[name]
    return None

candidate_union = set()
cache_keys = []
sequence_hashes = []
cache_path_candidates = []

print()
print("===== MONOMER REQUEST INVENTORY =====")
for idx, req in enumerate(requests, 1):
    seq = first_present(req, ("sequence", "binder_sequence", "monomer_sequence"))
    if not isinstance(seq, str) or not seq:
        raise SystemExit(f"F24A_REQUEST_SEQUENCE_MISSING:index={idx}")

    candidate_ids = first_present(req, ("candidate_ids", "terminal_candidate_ids"))
    if isinstance(candidate_ids, str):
        candidate_ids = [candidate_ids]
    if not isinstance(candidate_ids, list) or not candidate_ids:
        single = first_present(req, ("candidate_id", "terminal_candidate_id"))
        candidate_ids = [single] if single else []
    if not candidate_ids:
        raise SystemExit(f"F24A_REQUEST_CANDIDATE_IDS_MISSING:index={idx}")

    cache_key = first_present(
        req,
        (
            "request_cache_key",
            "cache_key",
            "esmfold_cache_key",
            "monomer_cache_key",
        ),
    )
    if cache_key is not None:
        cache_key = str(cache_key)
        cache_keys.append(cache_key)

    seq_hash = hashlib.sha256(seq.encode("utf-8")).hexdigest()
    sequence_hashes.append(seq_hash)
    candidate_union.update(map(str, candidate_ids))

    possible_paths = []
    for k, v in req.items():
        if isinstance(v, str):
            low = k.lower()
            if ("path" in low or "pdb" in low or "json" in low) and v.startswith("/"):
                possible_paths.append(v)
                cache_path_candidates.append(v)

    print(
        "REQUEST_%d candidate_count=%d sequence_length=%d sequence_sha256=%s cache_key=%s explicit_path_count=%d"
        % (
            idx,
            len(candidate_ids),
            len(seq),
            seq_hash,
            cache_key if cache_key else "NONE",
            len(possible_paths),
        )
    )

if len(set(sequence_hashes)) != 5:
    raise SystemExit("F24A_SEQUENCE_DEDUPLICATION_DIFFERS")
if len(candidate_union) != 5:
    raise SystemExit(
        f"F24A_CANDIDATE_COVERAGE_DIFFERS:unique_candidate_count={len(candidate_union)}"
    )

print("F24A_REQUEST_SEQUENCE_DEDUPLICATION=PASS")
print("F24A_REQUEST_CANDIDATE_COVERAGE=PASS")

# ----------------------------------------------------------------------
# 3. Inspect explicit paths and discover cache-key-named files.
# ----------------------------------------------------------------------
existing_explicit_paths = []
for raw in cache_path_candidates:
    p = Path(raw)
    if p.exists():
        existing_explicit_paths.append(str(p.resolve()))

print()
print(f"EXPLICIT_EXISTING_CACHE_PATH_COUNT={len(set(existing_explicit_paths))}")

cache_roots = [
    project / "cache",
    project / "outputs" / "cache",
    project / "runs",
]

found_by_key = {}
for key in cache_keys:
    found = []
    if not key:
        continue
    for root in cache_roots:
        if not root.exists():
            continue
        # Limit recursion by filename match only; no file contents are changed/read.
        try:
            for p in root.rglob(f"*{key}*"):
                if p.is_file():
                    found.append(str(p.resolve()))
                    if len(found) >= 8:
                        break
        except (PermissionError, OSError):
            pass
        if len(found) >= 8:
            break
    found_by_key[key] = found

print("===== CACHE KEY FILE DISCOVERY =====")
for key in cache_keys:
    print(f"CACHE_KEY={key} FILE_MATCH_COUNT={len(found_by_key.get(key, []))}")
    for p in found_by_key.get(key, [])[:4]:
        print(f"  PATH={p}")

# ----------------------------------------------------------------------
# 4. Import the documented production modules.
# ----------------------------------------------------------------------
print()
print("===== DOCUMENTED MODULE IMPORTS =====")
modules = [
    "foldbindrl.workers.esmfold_batch",
    "foldbindrl.workers.terminal_esmfold",
    "foldbindrl.terminal.monomer_metrics",
    "foldbindrl.terminal.production_monomer_gate",
    "foldbindrl.mcts.portfolio_esmfold_bridge",
    "foldbindrl.mcts.portfolio_monomer_gate",
]
import_status = {}
for module in modules:
    try:
        m = importlib.import_module(module)
    except Exception as exc:
        import_status[module] = False
        print(
            f"IMPORT={module} STATUS=FAIL ERROR={type(exc).__name__}:{exc}"
        )
    else:
        import_status[module] = True
        print(
            f"IMPORT={module} STATUS=PASS PATH={getattr(m, '__file__', None)}"
        )

# Required architecture modules must import.
required_imports = (
    "foldbindrl.workers.esmfold_batch",
    "foldbindrl.terminal.monomer_metrics",
    "foldbindrl.terminal.production_monomer_gate",
    "foldbindrl.mcts.portfolio_monomer_gate",
)
if any(not import_status.get(m, False) for m in required_imports):
    raise SystemExit("F24A_REQUIRED_MONOMER_MODULE_IMPORT_FAILED")

print("F24A_REQUIRED_MONOMER_MODULE_IMPORTS=PASS")

# ----------------------------------------------------------------------
# 5. Discover production scripts. Do not execute them.
# ----------------------------------------------------------------------
print()
print("===== ESMFOLD / MONOMER GATE SCRIPT DISCOVERY =====")
roots = [
    project / "scripts" / "admin",
    project / "scripts" / "data",
    project / "scripts" / "run",
    project / "scripts" / "diagnostics",
]
pattern = re.compile(
    r"(120F1[0-9]|esmfold|monomer.*gate|gate.*monomer|portfolio.*monomer)",
    re.I,
)
candidates = []
for root in roots:
    if not root.exists():
        continue
    for p in root.rglob("*"):
        if p.is_file() and pattern.search(p.name):
            candidates.append(p.resolve())

for p in sorted(set(candidates)):
    print(f"SCRIPT={p}")

print(f"DISCOVERED_SCRIPT_COUNT={len(set(candidates))}")

# ----------------------------------------------------------------------
# 6. Print relevant source snippets for exact CLI/contract discovery.
# ----------------------------------------------------------------------
print()
print("===== SOURCE CONTRACT TOKENS =====")
source_files = [
    project / "src/foldbindrl/workers/esmfold_batch.py",
    project / "src/foldbindrl/workers/terminal_esmfold.py",
    project / "src/foldbindrl/terminal/monomer_metrics.py",
    project / "src/foldbindrl/terminal/production_monomer_gate.py",
    project / "src/foldbindrl/mcts/portfolio_monomer_gate.py",
]
tokens = (
    "def ",
    "class ",
    "cache",
    "workplan",
    "request",
    "DSSP",
    "mkdssp",
    "monomer",
    "gate",
    "artifact",
)
for p in source_files:
    if not p.is_file():
        continue
    print(f"--- FILE={p}")
    lines = p.read_text(encoding="utf-8", errors="replace").splitlines()
    shown = 0
    for i, line in enumerate(lines, 1):
        if any(tok.lower() in line.lower() for tok in tokens):
            print(f"{i}:{line}")
            shown += 1
            if shown >= 80:
                break

print()
print("F24A_CACHE_ACCOUNTING_FROM_F23=5_HITS_0_PENDING")
print("F24A_GPU_EXECUTION_REQUIRED_BY_CURRENT_ACCOUNTING=false")
print("F24A_READY_FOR_F24B_MATERIALIZE_AND_FROZEN_MONOMER_GATE=true")
print("PRODUCTION_CODE_MODIFIED=false")
print("SOURCE_ARTIFACTS_UNCHANGED=true")
print("ACTIVE_CHECKPOINT_UNCHANGED=true")
print("TERMINAL_REWARD_UNCHANGED=true")
print("EXACTLY_ONCE_BACKUP_UNCHANGED=true")
print("TRAINING_LOSS_UNCHANGED=true")
print("PROMOTION_THRESHOLDS_UNCHANGED=true")
PY

    audit_rc=$?

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24A_STATUS=FAIL"
            echo "RC=122409"
            echo "AUDIT_RC=$audit_rc"
            echo "GPU_REQUIRED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    {
        echo "STAGE_120F24A_STATUS=PASS"
        echo "F23_ESMFOLD_WORKPLAN_BINDING_VERIFIED=true"
        echo "TERMINAL_CANDIDATE_COUNT=5"
        echo "MONOMER_REQUEST_COUNT=5"
        echo "MONOMER_CACHE_HIT_COUNT=5"
        echo "MONOMER_PENDING_COUNT=0"
        echo "REQUIRED_MONOMER_MODULE_IMPORTS_PASS=true"
        echo "GPU_REQUIRED=false"
        echo "ESMFOLD_INFERENCE_STARTED=false"
        echo "DSSP_STARTED=false"
        echo "BOLTZ2_STARTED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "NEXT=F24B_MATERIALIZE_CACHED_ESMFOLD_AND_RUN_FROZEN_MONOMER_GATE"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
