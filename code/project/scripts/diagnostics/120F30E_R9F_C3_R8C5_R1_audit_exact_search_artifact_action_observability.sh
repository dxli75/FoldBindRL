#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C5_R1"
TMP_ROOT="/tmp/a_x"

ARTIFACT_SHA="b83818d7b82c37398fb25e22dce5e8c45637c58905e30531da709de42ff8c7d7"
ARTIFACT="$PROJECT/cache/production_mcts_search_runs/${ARTIFACT_SHA}.json"

REPORT="${TMP_ROOT}/${STAGE}_exact_search_artifact_action_observability.json"
DETAILS="${TMP_ROOT}/${STAGE}_exact_search_artifact_action_observability.txt"
LOG="${TMP_ROOT}/${STAGE}_exact_search_artifact_action_observability.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  exit "$rc"
}

[ -d "$PROJECT" ] || fail 120 "PROJECT_ROOT_MISSING"
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"
[ -f "$ARTIFACT" ] || fail 120 "SEARCH_ARTIFACT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$ARTIFACT" "$ARTIFACT_SHA" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

PROJECT = Path(sys.argv[1]).resolve()
ARTIFACT = Path(sys.argv[2]).resolve()
EXPECTED_SHA = sys.argv[3]
REPORT = Path(sys.argv[4]).resolve()
DETAILS = Path(sys.argv[5]).resolve()

ROOT1 = "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b"
FRESH8 = {
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
    "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
    "7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
    "ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
    "ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
    "f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
}

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

observed_sha = sha256_file(ARTIFACT)
if observed_sha != EXPECTED_SHA:
    raise BoundaryError(f"SEARCH_ARTIFACT_SHA_DIFFERS:{observed_sha}")

run = json.loads(ARTIFACT.read_text(encoding="utf-8"))
if not isinstance(run, dict):
    raise BoundaryError("SEARCH_ARTIFACT_ROOT_NOT_OBJECT")

# Basic completed-run facts. This is deliberately read-only and does not decide
# behavioral closure yet.
if run.get("search_execution_status") != "COMPLETE":
    raise BoundaryError(f"SEARCH_NOT_COMPLETE:{run.get('search_execution_status')}")
if int(run.get("search_count", -1)) != 8:
    raise BoundaryError(f"SEARCH_COUNT_DIFFERS:{run.get('search_count')}")
if int(run.get("total_simulation_count", -1)) != 256:
    raise BoundaryError(f"TOTAL_SIMULATION_COUNT_DIFFERS:{run.get('total_simulation_count')}")
if int(run.get("native_terminal_tree_backup_count", -1)) != 0:
    raise BoundaryError("NATIVE_BACKUP_NONZERO")
if int(run.get("policy_supervision_record_count", -1)) != 0:
    raise BoundaryError("POLICY_SUPERVISION_NONZERO")
if int(run.get("rl_replay_record_count", -1)) != 0:
    raise BoundaryError("RL_REPLAY_NONZERO")

# Inventory every path/key/type with special focus on proposal/provider/rank/
# packing/feasible/reject/child/action traces.
KEYWORDS = (
    "action", "proposal", "provider", "packing", "rotamer", "feasible",
    "reject", "reason", "decision", "rank", "child", "expand", "candidate",
    "mutation", "position", "amino", "residue", "visit", "policy", "terminal",
    "request", "trace", "event",
)

path_records: list[dict[str, Any]] = []
key_counter = Counter()
interesting_key_counter = Counter()
string_counter = Counter()
root_context_hits = defaultdict(list)

def scalar_preview(v: Any, limit: int = 240) -> str:
    if isinstance(v, (dict, list)):
        return ""
    text = repr(v)
    return text if len(text) <= limit else text[:limit] + "..."

def walk(x: Any, path: str = "$", inherited_root: str | None = None) -> None:
    root = inherited_root
    if isinstance(x, dict):
        # Resolve root context from explicit fields in this object.
        for k, v in x.items():
            if isinstance(v, str) and v in FRESH8 and "root" in str(k).lower():
                root = v
                break

        for k, v in x.items():
            lk = str(k).lower()
            key_counter[str(k)] += 1
            if any(t in lk for t in KEYWORDS):
                interesting_key_counter[str(k)] += 1
                rec = {
                    "path": f"{path}.{k}",
                    "key": str(k),
                    "type": type(v).__name__,
                    "root_context": root,
                    "preview": scalar_preview(v),
                }
                path_records.append(rec)
                if root:
                    root_context_hits[root].append(rec)
            if isinstance(v, str):
                lv = v.lower()
                if any(t in lv for t in ("reject_", "pass_real_", "geometry", "feasible", "packing")):
                    string_counter[v] += 1
            walk(v, f"{path}.{k}", root)
    elif isinstance(x, list):
        for i, v in enumerate(x):
            walk(v, f"{path}[{i}]", root)

walk(run)

# Extract any compact action-like records. Do not assume one schema.
action_records: list[dict[str, Any]] = []

def get_action(d: dict[str, Any]) -> tuple[int | None, str | None]:
    pos = None
    aa = None
    for k in ("position", "mutation_position", "residue_position", "site"):
        v = d.get(k)
        if isinstance(v, int) and not isinstance(v, bool):
            pos = int(v)
            break
    for k in ("amino_acid", "target_amino_acid", "target_aa", "aa", "residue"):
        v = d.get(k)
        if isinstance(v, str) and len(v.strip()) == 1:
            aa = v.strip().upper()
            break
    # Also parse encoded action strings like "2:Q".
    if pos is None or aa is None:
        for v in d.values():
            if isinstance(v, str):
                m = re.search(r"(?<![0-9A-Za-z])([0-9]{1,3})\s*:\s*([A-Z])(?![A-Za-z])", v.upper())
                if m:
                    pos = int(m.group(1))
                    aa = m.group(2)
                    break
    return pos, aa

def walk_actions(x: Any, path: str = "$", inherited_root: str | None = None) -> None:
    root = inherited_root
    if isinstance(x, dict):
        for k, v in x.items():
            if isinstance(v, str) and v in FRESH8 and "root" in str(k).lower():
                root = v
                break
        pos, aa = get_action(x)
        if pos is not None and aa is not None:
            interesting = {}
            for k, v in x.items():
                lk = str(k).lower()
                if any(t in lk for t in KEYWORDS):
                    if isinstance(v, (str, int, float, bool)) or v is None:
                        interesting[k] = v
                    elif isinstance(v, list) and len(v) <= 12:
                        interesting[k] = v
            action_records.append({
                "path": path,
                "root_context": root,
                "position": pos,
                "amino_acid": aa,
                "fields": interesting,
            })
        for k, v in x.items():
            walk_actions(v, f"{path}.{k}", root)
    elif isinstance(x, list):
        for i, v in enumerate(x):
            walk_actions(v, f"{path}[{i}]", root)

walk_actions(run)

root1_2q_records = [
    r for r in action_records
    if r["root_context"] == ROOT1 and r["position"] == 2 and r["amino_acid"] == "Q"
]
root1_6r_records = [
    r for r in action_records
    if r["root_context"] == ROOT1 and r["position"] == 6 and r["amino_acid"] == "R"
]

# Look for semantic status strings anywhere under root1. This can tell us whether
# the artifact does contain provider decisions but under a schema not handled by
# the R8C5 checker.
root1_paths = root_context_hits.get(ROOT1, [])
root1_semantic_paths = [
    r for r in root1_paths
    if any(
        token in (r.get("preview") or "").upper()
        for token in (
            "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING",
            "REJECT_PROPOSED_ROTAMER_GEOMETRY",
            "FEASIBLE",
            "REJECT",
            "CHILD",
            "RANK",
        )
    )
]

# Inspect top-level and per-result key inventories.
top_level_keys = sorted(run.keys())
results = run.get("results")
result_key_inventory = []
if isinstance(results, list):
    for i, row in enumerate(results):
        if isinstance(row, dict):
            root_id = None
            for k, v in row.items():
                if isinstance(v, str) and v in FRESH8 and "root" in str(k).lower():
                    root_id = v
                    break
            result_key_inventory.append({
                "index": i,
                "root_id": root_id,
                "keys": sorted(row.keys()),
            })

# Determine next audit path.
has_provider_semantic_fields = any(
    any(t in r["key"].lower() for t in ("provider", "feasible", "reject", "reason", "decision", "child", "rank"))
    for r in path_records
)
has_root1_provider_semantics = bool(root1_semantic_paths)
has_root1_2q = bool(root1_2q_records)

if has_root1_2q and has_root1_provider_semantics:
    classification = (
        "SEARCH_ARTIFACT_CONTAINS_ROOT1_2Q_AND_PROVIDER_SEMANTICS_BUT_R8C5_"
        "COLOCATION_ASSUMPTION_WAS_FALSE_REQUIRES_EXACT_PATH_CORRELATION_AUDIT"
    )
    next_stage = "120F30E_R9F_C3_R8C5_R2_AUDIT_EXACT_ROOT_ACTION_PROVIDER_CHILD_PATH_CORRELATION"
elif has_provider_semantic_fields:
    classification = (
        "SEARCH_ARTIFACT_CONTAINS_PROVIDER_DECISION_OBSERVABILITY_BUT_ROOT1_2Q_"
        "CORRELATION_NOT_DIRECTLY_PROVEN_REQUIRES_EXACT_TRACE_SCHEMA_AUDIT"
    )
    next_stage = "120F30E_R9F_C3_R8C5_R2_AUDIT_EXACT_ROOT_ACTION_PROVIDER_TRACE_SCHEMA"
else:
    classification = (
        "SEARCH_ARTIFACT_DOES_NOT_EXPORT_SUFFICIENT_ACTION_PROVIDER_CHILD_TRACE_"
        "FOR_ROOT1_2Q_BEHAVIORAL_PROOF_REQUIRES_RUNNER_OBSERVABILITY_SOURCE_AUDIT_"
        "WITHOUT_RERUNNING_MCTS"
    )
    next_stage = "120F30E_R9F_C3_R8C5_R2_AUDIT_RUNNER_EXACT_BEHAVIORAL_TRACE_OBSERVABILITY_SOURCE"

report = {
    "stage": "120F30E_R9F_C3_R8C5_R1",
    "status": "PASS",
    "classification": classification,
    "search_artifact_sha256": observed_sha,
    "search_artifact_path": str(ARTIFACT),
    "completed_search_summary": {
        "search_count": run.get("search_count"),
        "total_simulation_count": run.get("total_simulation_count"),
        "on_demand_packing_request_count": run.get("on_demand_packing_request_count"),
        "on_demand_packing_feasible_count": run.get("on_demand_packing_feasible_count"),
        "on_demand_packing_rejection_count": run.get("on_demand_packing_rejection_count"),
        "native_terminal_tree_backup_count": run.get("native_terminal_tree_backup_count"),
        "novel_terminal_request_count": run.get("novel_terminal_request_count"),
        "terminal_structure_evaluation_status": run.get("terminal_structure_evaluation_status"),
        "policy_supervision_record_count": run.get("policy_supervision_record_count"),
        "rl_replay_record_count": run.get("rl_replay_record_count"),
    },
    "top_level_keys": top_level_keys,
    "per_result_key_inventory": result_key_inventory,
    "interesting_key_counts": dict(sorted(interesting_key_counter.items())),
    "semantic_status_strings": dict(string_counter.most_common()),
    "interesting_path_record_count": len(path_records),
    "interesting_path_records": path_records,
    "action_record_count": len(action_records),
    "action_records": action_records,
    "root1_2q_record_count": len(root1_2q_records),
    "root1_2q_records": root1_2q_records,
    "root1_6r_record_count": len(root1_6r_records),
    "root1_6r_records": root1_6r_records,
    "root1_semantic_path_count": len(root1_semantic_paths),
    "root1_semantic_paths": root1_semantic_paths,
    "has_provider_semantic_fields": has_provider_semantic_fields,
    "has_root1_provider_semantics": has_root1_provider_semantics,
    "next": next_stage,
    "source_modified": False,
    "runner_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "provider_inference_called": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
}
REPORT.write_text(json.dumps(report, indent=2, sort_keys=True, default=str) + "\n", encoding="utf-8")

details = [
    f"CLASSIFICATION={classification}",
    f"SEARCH_ARTIFACT_SHA256={observed_sha}",
    "SEARCH_EXECUTION_STATUS=COMPLETE",
    f"SEARCH_COUNT={run.get('search_count')}",
    f"TOTAL_SIMULATION_COUNT={run.get('total_simulation_count')}",
    f"ON_DEMAND_PACKING_REQUEST_COUNT={run.get('on_demand_packing_request_count')}",
    f"ON_DEMAND_PACKING_FEASIBLE_COUNT={run.get('on_demand_packing_feasible_count')}",
    f"ON_DEMAND_PACKING_REJECTION_COUNT={run.get('on_demand_packing_rejection_count')}",
    f"NATIVE_TERMINAL_TREE_BACKUP_COUNT={run.get('native_terminal_tree_backup_count')}",
    f"NOVEL_TERMINAL_REQUEST_COUNT={run.get('novel_terminal_request_count')}",
    f"TERMINAL_STRUCTURE_EVALUATION_STATUS={run.get('terminal_structure_evaluation_status')}",
    f"POLICY_SUPERVISION_RECORD_COUNT={run.get('policy_supervision_record_count')}",
    f"RL_REPLAY_RECORD_COUNT={run.get('rl_replay_record_count')}",
    f"INTERESTING_PATH_RECORD_COUNT={len(path_records)}",
    f"ACTION_RECORD_COUNT={len(action_records)}",
    f"ROOT1_2Q_RECORD_COUNT={len(root1_2q_records)}",
    f"ROOT1_6R_RECORD_COUNT={len(root1_6r_records)}",
    f"ROOT1_SEMANTIC_PATH_COUNT={len(root1_semantic_paths)}",
    f"HAS_PROVIDER_SEMANTIC_FIELDS={'true' if has_provider_semantic_fields else 'false'}",
    f"HAS_ROOT1_PROVIDER_SEMANTICS={'true' if has_root1_provider_semantics else 'false'}",
    "TOP_LEVEL_KEYS=" + json.dumps(top_level_keys, separators=(",", ":")),
    "PER_RESULT_KEY_INVENTORY=" + json.dumps(result_key_inventory, separators=(",", ":")),
    "INTERESTING_KEY_COUNTS=" + json.dumps(dict(sorted(interesting_key_counter.items())), separators=(",", ":")),
    "SEMANTIC_STATUS_STRINGS=" + json.dumps(dict(string_counter.most_common()), separators=(",", ":")),
    f"NEXT={next_stage}",
    "SOURCE_MODIFIED=false",
    "RUNNER_MODIFIED=false",
    "CHECKPOINT_MODIFIED=false",
    "REGISTRY_MODIFIED=false",
    "REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false",
    "WAVE2_MODIFIED=false",
    "CACHE_MODIFIED=false",
    "GPU_USED=false",
    "PROVIDER_INFERENCE_CALLED=false",
    "MCTS_USED=false",
    "TERMINAL_EVALUATION_STARTED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    "PROMOTION_STARTED=false",
]
DETAILS.write_text("\n".join(details) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C5_R1 PYTHON FAILURE ====="
  tail -80 "$LOG"
  fail "$rc" "C3_R8C5_R1_EXACT_SEARCH_ARTIFACT_OBSERVABILITY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|SEARCH_ARTIFACT_SHA256|SEARCH_EXECUTION_STATUS|SEARCH_COUNT|TOTAL_SIMULATION_COUNT|ON_DEMAND_PACKING_REQUEST_COUNT|ON_DEMAND_PACKING_FEASIBLE_COUNT|ON_DEMAND_PACKING_REJECTION_COUNT|NATIVE_TERMINAL_TREE_BACKUP_COUNT|NOVEL_TERMINAL_REQUEST_COUNT|TERMINAL_STRUCTURE_EVALUATION_STATUS|POLICY_SUPERVISION_RECORD_COUNT|RL_REPLAY_RECORD_COUNT|INTERESTING_PATH_RECORD_COUNT|ACTION_RECORD_COUNT|ROOT1_2Q_RECORD_COUNT|ROOT1_6R_RECORD_COUNT|ROOT1_SEMANTIC_PATH_COUNT|HAS_PROVIDER_SEMANTIC_FIELDS|HAS_ROOT1_PROVIDER_SEMANTICS|NEXT|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
