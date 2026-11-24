#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R11_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_exact_reward_formula_and_native_commit_api_${STAMP}"
REPORT="$OUT/r46_r11_r1.json"
DETAILS="$OUT/r46_r11_r1_details.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R11="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R11_native_backup_owner_and_reward_scale_audit_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R11" ] || fail 2 "R46_R11_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R9" ] || fail 2 "R46_R9_SUMMARY_NOT_FOUND"
grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R11_STATUS=PASS$' "$LATEST_R11" \
  || fail 2 "R46_R11_NOT_PASS"

TERMINAL="$(
  grep '^TERMINAL_EVALUATION_ARTIFACT=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
[ -s "$TERMINAL" ] || fail 2 "TERMINAL_ARTIFACT_NOT_FOUND"

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$TERMINAL" >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import dataclasses
import hashlib
import importlib
import inspect
import json
import math
import pathlib
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
T = pathlib.Path(sys.argv[2]).resolve()

sys.path.insert(0, str(P / "src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

def sha(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load_dynamic(path: pathlib.Path):
    raw = json.loads(path.read_text(encoding="utf-8"))
    return load_content_addressed(path, raw["contract"])

T, terminal = load_dynamic(T)
decisions = terminal.get("decisions", [])
if not isinstance(decisions, list) or not decisions:
    raise RuntimeError("terminal decisions missing")

reward_path = P / "src/foldbindrl/terminal/production_terminal_evaluator.py"
commit_path = P / "src/foldbindrl/mcts/interleaved_native_backup_commit.py"
tree_path = P / "src/foldbindrl/mcts/packing_puct_executor.py"
snapshot_path = P / "src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
ledger_path = P / "src/foldbindrl/mcts/native_terminal_backup.py"
truth_path = P / "src/foldbindrl/terminal/terminal_truth_ledger.py"

for path in (reward_path, commit_path, tree_path, snapshot_path, ledger_path, truth_path):
    if not path.is_file():
        raise RuntimeError(f"required source missing: {path}")

# ---------------- exact reward source/formula ----------------
reward_source = reward_path.read_text(encoding="utf-8")
reward_tree = ast.parse(reward_source)

assignments = []
returns = []
relevant_functions = []
for node in ast.walk(reward_tree):
    if isinstance(node, (ast.Assign, ast.AnnAssign, ast.AugAssign)):
        try:
            src = ast.get_source_segment(reward_source, node) or ast.unparse(node)
        except Exception:
            src = ""
        low = src.lower()
        if any(k in low for k in (
            "terminal_reward", "backup_value", "geometric", "fusion",
            "sequence_interface", "complex_interaction", "anchor_realization",
            "patch_specificity", "contact_quality", "local_confidence",
        )):
            assignments.append({
                "line": getattr(node, "lineno", None),
                "source": src.strip(),
            })
    elif isinstance(node, ast.Return):
        try:
            src = ast.get_source_segment(reward_source, node) or ast.unparse(node)
        except Exception:
            src = ""
        low = src.lower()
        if any(k in low for k in ("terminal_reward", "backup_value", "reward")):
            returns.append({
                "line": getattr(node, "lineno", None),
                "source": src.strip(),
            })

for node in reward_tree.body:
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        seg = ast.get_source_segment(reward_source, node) or ""
        low = seg.lower()
        if any(k in low for k in (
            "terminal_reward", "backup_value", "weighted_geometric",
            "pass_reward_ready", "metric_config",
        )):
            relevant_functions.append({
                "name": node.name,
                "line": node.lineno,
                "source": seg,
            })

reward_mod = importlib.import_module(
    "foldbindrl.terminal.production_terminal_evaluator"
)
configs = {}
for name, obj in vars(reward_mod).items():
    if inspect.isclass(obj) and dataclasses.is_dataclass(obj) and "config" in name.lower():
        try:
            configs[name] = dataclasses.asdict(obj())
        except Exception:
            pass

# Exact empirical transform from current decisions.
pass_rows = []
transform_errors = []
for d in decisions:
    if d.get("terminal_status") != "PASS_REWARD_READY":
        continue
    r = float(d["terminal_reward"])
    b = float(d["backup_value"])
    residual = b - (2.0 * r - 1.0)
    pass_rows.append({
        "candidate_id": d.get("candidate_id"),
        "terminal_reward": r,
        "backup_value": b,
        "two_r_minus_one": 2.0 * r - 1.0,
        "transform_residual": residual,
        "terminal_metrics": d.get("terminal_metrics"),
    })
    if abs(residual) > 1e-12:
        transform_errors.append(residual)

empirical_transform_exact = bool(pass_rows) and not transform_errors

# Flatten numeric terminal metrics so the weakest components are obvious.
def flatten(prefix: str, obj: Any, out: list[tuple[str, float]]):
    if isinstance(obj, dict):
        for k, v in obj.items():
            flatten(f"{prefix}.{k}" if prefix else str(k), v, out)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            flatten(f"{prefix}[{i}]", v, out)
    elif isinstance(obj, (int, float)) and not isinstance(obj, bool):
        value = float(obj)
        if math.isfinite(value):
            out.append((prefix, value))

for row in pass_rows:
    nums = []
    flatten("", row.get("terminal_metrics"), nums)
    row["numeric_terminal_metrics"] = [
        {"key": k, "value": v}
        for k, v in sorted(nums, key=lambda kv: (kv[1], kv[0]))
    ]

# ---------------- exact native commit API ----------------
commit_mod = importlib.import_module(
    "foldbindrl.mcts.interleaved_native_backup_commit"
)
tree_mod = importlib.import_module("foldbindrl.mcts.packing_puct_executor")
snap_mod = importlib.import_module(
    "foldbindrl.mcts.packing_puct_tree_snapshot"
)
ledger_mod = importlib.import_module("foldbindrl.mcts.native_terminal_backup")
truth_mod = importlib.import_module("foldbindrl.terminal.terminal_truth_ledger")

targets = {
    "commit_terminal_evaluations":
        getattr(commit_mod, "commit_terminal_evaluations", None),
    "PackingPUCTTree.backup":
        getattr(getattr(tree_mod, "PackingPUCTTree"), "backup", None),
    "restore_tree":
        getattr(snap_mod, "restore_tree", None),
    "build_native_terminal_backup_ledger":
        getattr(ledger_mod, "build_native_terminal_backup_ledger", None),
    "native_backup_receipt":
        getattr(truth_mod, "native_backup_receipt", None),
}

api = {}
for name, obj in targets.items():
    if obj is None:
        api[name] = {"exists": False}
        continue
    try:
        source = inspect.getsource(obj)
    except Exception as exc:
        source = f"<source unavailable: {type(exc).__name__}:{exc}>"
    try:
        sig = str(inspect.signature(obj))
    except Exception:
        sig = None
    api[name] = {
        "exists": True,
        "signature": sig,
        "source": source,
    }

commit_fn = targets["commit_terminal_evaluations"]
selected_commit_api_ready = (
    commit_fn is not None
    and str(inspect.signature(commit_fn))
       == "(trees_by_root_id: 'Mapping[str, PackingPUCTTree]', terminal: 'Mapping[str, Any]', *, terminal_evaluation_sha256: 'str') -> 'dict[str, Any]'"
)

# Snapshot inventory discovery for the exact candidate/root ids.
root_ids = sorted({
    str(d.get("root_id"))
    for d in decisions
    if d.get("root_id")
})
node_ids = sorted({
    str(d.get("search_path_node_ids", [])[-1])
    for d in decisions
    if isinstance(d.get("search_path_node_ids"), list)
    and d.get("search_path_node_ids")
})

snapshot_candidates = []
for root in (P/"cache", P/"outputs", P/"runs"):
    if not root.exists():
        continue
    for path in root.rglob("*.json"):
        try:
            if path.stat().st_size > 64*1024*1024:
                continue
            text = path.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        root_hits = [rid for rid in root_ids if rid in text]
        node_hits = [nid for nid in node_ids if nid in text]
        if root_hits and node_hits:
            rel = str(path.relative_to(P))
            low = rel.lower()
            if any(k in low for k in ("snapshot", "tree", "mcts", "search", "wave")):
                snapshot_candidates.append({
                    "path": str(path.resolve()),
                    "relative_path": rel,
                    "sha256": sha(path),
                    "root_hits": root_hits,
                    "terminal_node_hits": node_hits,
                })

result = {
    "contract":
        "r46-r11-r1-exact-reward-formula-and-native-commit-api-audit-v1",
    "audit_mode": "READ_ONLY",
    "terminal_artifact": str(T),
    "terminal_sha256": T.stem,
    "terminal_status_counts": terminal.get("terminal_status_counts"),
    "metric_config_fingerprint": terminal.get("metric_config_fingerprint"),
    "reward_source_path": str(reward_path.relative_to(P)),
    "reward_source_sha256": sha(reward_path),
    "reward_configs": configs,
    "reward_assignments": assignments,
    "reward_returns": returns,
    "reward_relevant_functions": relevant_functions,
    "pass_rows": pass_rows,
    "empirical_backup_transform_2r_minus_1_exact":
        empirical_transform_exact,
    "neutral_terminal_reward_for_zero_backup":
        0.5 if empirical_transform_exact else None,
    "reward_for_backup_minus_one":
        0.0 if empirical_transform_exact else None,
    "reward_for_backup_plus_one":
        1.0 if empirical_transform_exact else None,
    "native_commit_api": api,
    "selected_commit_api_ready": selected_commit_api_ready,
    "root_ids": root_ids,
    "snapshot_candidates": snapshot_candidates,
    "snapshot_candidate_count": len(snapshot_candidates),
    "single_commit_execution_allowed": False,
    "source_modified": False,
    "cache_modified": False,
    "tree_modified": False,
    "ledger_modified": False,
    "native_backup_executed": False,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json, sys
d=json.load(open(sys.argv[1]))

print("EMPIRICAL_BACKUP_TRANSFORM_2R_MINUS_1_EXACT="+
      str(bool(d["empirical_backup_transform_2r_minus_1_exact"])).lower())
print("NEUTRAL_TERMINAL_REWARD_FOR_ZERO_BACKUP="+
      str(d["neutral_terminal_reward_for_zero_backup"]))
print("REWARD_FOR_BACKUP_MINUS_ONE="+str(d["reward_for_backup_minus_one"]))
print("REWARD_FOR_BACKUP_PLUS_ONE="+str(d["reward_for_backup_plus_one"]))
print("SELECTED_COMMIT_API_READY="+
      str(bool(d["selected_commit_api_ready"])).lower())
print("SNAPSHOT_CANDIDATE_COUNT="+str(d["snapshot_candidate_count"]))

for name, cfg in sorted(d["reward_configs"].items()):
    print("REWARD_CONFIG class=%s values=%s"%
          (name,json.dumps(cfg,sort_keys=True,separators=(",",":"))))

for row in d["pass_rows"]:
    print("PASS_REWARD candidate_id=%s reward=%.17g backup=%.17g residual=%.3g"%
          (row["candidate_id"],row["terminal_reward"],row["backup_value"],
           row["transform_residual"]))
    for metric in row["numeric_terminal_metrics"]:
        print("PASS_METRIC candidate_id=%s key=%s value=%.17g"%
              (row["candidate_id"],metric["key"],metric["value"]))

for row in d["reward_assignments"]:
    print("REWARD_ASSIGN line=%s source=%s"%
          (row["line"],row["source"].replace("\n"," ")))
for row in d["reward_returns"]:
    print("REWARD_RETURN line=%s source=%s"%
          (row["line"],row["source"].replace("\n"," ")))

for name,row in d["native_commit_api"].items():
    print("NATIVE_API name=%s exists=%s signature=%s"%
          (name,str(bool(row.get("exists"))).lower(),row.get("signature")))
    src=row.get("source")
    if src:
        for line in src.splitlines():
            if any(k in line for k in (
                "backup(", "backup_once", "ledger", "decision_fingerprint",
                "terminal_evaluation_sha256", "trees_by_root_id",
                "search_path_node_ids", "path_fingerprint", "restore_tree"
            )):
                print("NATIVE_API_SOURCE name=%s text=%s"%(name,line.strip()))

for row in d["snapshot_candidates"][:30]:
    print("TREE_SNAPSHOT_CANDIDATE path=%s roots=%s terminal_nodes=%s sha256=%s"%
          (row["relative_path"],",".join(row["root_hits"]),
           ",".join(row["terminal_node_hits"]),row["sha256"]))
PY

TRANSFORM="$(
 grep '^EMPIRICAL_BACKUP_TRANSFORM_2R_MINUS_1_EXACT=' "$DETAILS" |
 tail -1 | cut -d= -f2-
)"
COMMIT_READY="$(
 grep '^SELECTED_COMMIT_API_READY=' "$DETAILS" |
 tail -1 | cut -d= -f2-
)"
SNAP_COUNT="$(
 grep '^SNAPSHOT_CANDIDATE_COUNT=' "$DETAILS" |
 tail -1 | cut -d= -f2-
)"

{
 echo "CLASSIFICATION=R46_R11_R1_EXACT_REWARD_FORMULA_AND_NATIVE_COMMIT_API_AUDITED_READ_ONLY"
 echo "AUDIT_MODE=READ_ONLY"
 echo "SOURCE_MODIFIED=false"
 echo "CACHE_MODIFIED=false"
 echo "TREE_MODIFIED=false"
 echo "LEDGER_MODIFIED=false"
 echo "NATIVE_BACKUP_EXECUTED=false"
 echo "MCTS_CONTINUATION_STARTED=false"
 echo "REPLAY_MODIFIED=false"
 echo "TRAINING_STARTED=false"

 grep -E \
'^(EMPIRICAL_BACKUP_TRANSFORM_2R_MINUS_1_EXACT|NEUTRAL_TERMINAL_REWARD_FOR_ZERO_BACKUP|REWARD_FOR_BACKUP_MINUS_ONE|REWARD_FOR_BACKUP_PLUS_ONE|SELECTED_COMMIT_API_READY|SNAPSHOT_CANDIDATE_COUNT|REWARD_CONFIG|PASS_REWARD|PASS_METRIC|REWARD_ASSIGN|REWARD_RETURN|NATIVE_API|NATIVE_API_SOURCE|TREE_SNAPSHOT_CANDIDATE)' \
 "$DETAILS" || true

 echo "REWARD_SCALE_REVIEW_REQUIRED=true"
 echo "SAFE_TO_EXECUTE_NATIVE_BACKUP_NOW=false"

 if [ "$TRANSFORM" = true ] && [ "$COMMIT_READY" = true ]; then
   echo "R46_R12_SINGLE_COMMIT_ENGINEERING_INPUT_READY=true"
 else
   echo "R46_R12_SINGLE_COMMIT_ENGINEERING_INPUT_READY=false"
 fi

 if [ "${SNAP_COUNT:-0}" -gt 0 ] 2>/dev/null; then
   echo "R46_R12_TREE_RESTORE_CANDIDATE_READY=true"
 else
   echo "R46_R12_TREE_RESTORE_CANDIDATE_READY=false"
 fi

 echo "NEXT=R46_R11_R2_DECIDE_REWARD_MAPPING_CORRECTNESS_BEFORE_ANY_NATIVE_COMMIT_THEN_BUILD_SINGLE_COMMIT_SMOKE"
 echo "STAGE_120F30E_R9F_C3_R8C13_R46_R11_R1_STATUS=PASS"
 echo "REPORT=$REPORT"
 echo "DETAILS=$DETAILS"
 echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
