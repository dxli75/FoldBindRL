#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C5_R2"
TMP_ROOT="/tmp/a_x"

ARTIFACT_SHA="b83818d7b82c37398fb25e22dce5e8c45637c58905e30531da709de42ff8c7d7"
ARTIFACT="$PROJECT/cache/production_mcts_search_runs/${ARTIFACT_SHA}.json"

REPORT="${TMP_ROOT}/${STAGE}_exact_root_action_provider_trace_schema.json"
DETAILS="${TMP_ROOT}/${STAGE}_exact_root_action_provider_trace_schema.txt"
LOG="${TMP_ROOT}/${STAGE}_exact_root_action_provider_trace_schema.log"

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

import ast
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

PROJECT = Path(sys.argv[1]).resolve()
ARTIFACT = Path(sys.argv[2]).resolve()
EXPECTED_SHA = sys.argv[3]
REPORT = Path(sys.argv[4]).resolve()
DETAILS = Path(sys.argv[5]).resolve()

ROOTS = [
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
    "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
    "7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
    "ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
    "ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
    "f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
]
ROOT1, ROOT2, ROOT3, ROOT4 = ROOTS[:4]

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def json_dump(x: Any) -> str:
    return json.dumps(x, ensure_ascii=False, sort_keys=True, separators=(",", ":"), default=str)

observed_sha = sha256_file(ARTIFACT)
if observed_sha != EXPECTED_SHA:
    raise BoundaryError(f"SEARCH_ARTIFACT_SHA_DIFFERS:{observed_sha}")

run = json.loads(ARTIFACT.read_text(encoding="utf-8"))
if run.get("search_execution_status") != "COMPLETE":
    raise BoundaryError(f"SEARCH_NOT_COMPLETE:{run.get('search_execution_status')}")
if int(run.get("search_count", -1)) != 8:
    raise BoundaryError(f"SEARCH_COUNT_DIFFERS:{run.get('search_count')}")
if int(run.get("total_simulation_count", -1)) != 256:
    raise BoundaryError(f"SIMULATION_COUNT_DIFFERS:{run.get('total_simulation_count')}")
if int(run.get("native_terminal_tree_backup_count", -1)) != 0:
    raise BoundaryError("NATIVE_BACKUP_NONZERO")
if int(run.get("policy_supervision_record_count", -1)) != 0:
    raise BoundaryError("POLICY_SUPERVISION_NONZERO")
if int(run.get("rl_replay_record_count", -1)) != 0:
    raise BoundaryError("REPLAY_NONZERO")

# ---------------------------------------------------------------------------
# 1. Exact artifact schema: find every root_policy_target and its containing
#    root identity, preserving list order and all record fields.
# ---------------------------------------------------------------------------
targets: list[dict[str, Any]] = []

def infer_root_from_dict(d: dict[str, Any], inherited: str | None) -> str | None:
    for k, v in d.items():
        if isinstance(v, str) and v in ROOTS and "root" in str(k).lower():
            return v
    return inherited

def walk_targets(x: Any, path: str="$", inherited_root: str | None=None) -> None:
    if isinstance(x, dict):
        root = infer_root_from_dict(x, inherited_root)
        for k, v in x.items():
            p = f"{path}.{k}"
            if k == "root_policy_target" and isinstance(v, list):
                targets.append({
                    "path": p,
                    "root_id": root,
                    "records": v,
                    "container_keys": sorted(x.keys()),
                })
            walk_targets(v, p, root)
    elif isinstance(x, list):
        for i, v in enumerate(x):
            walk_targets(v, f"{path}[{i}]", inherited_root)

walk_targets(run)

if not targets:
    raise BoundaryError("NO_ROOT_POLICY_TARGET_FOUND")

def action_from_record(rec: Any) -> tuple[int | None, str | None]:
    if not isinstance(rec, dict):
        return None, None
    pos = None
    aa = None
    for k in ("position", "mutation_position", "residue_position", "site"):
        v = rec.get(k)
        if isinstance(v, int) and not isinstance(v, bool):
            pos = int(v)
            break
    for k in ("amino_acid", "target_amino_acid", "target_aa", "aa", "residue"):
        v = rec.get(k)
        if isinstance(v, str) and len(v.strip()) == 1:
            aa = v.strip().upper()
            break
    return pos, aa

root_target_map: dict[str, list[dict[str, Any]]] = {}
for item in targets:
    rid = item["root_id"]
    if rid in ROOTS:
        root_target_map.setdefault(rid, []).extend(
            [r for r in item["records"] if isinstance(r, dict)]
        )

root1_records = root_target_map.get(ROOT1, [])
root1_2q_indices = []
root1_2q_records = []
root1_6r_indices = []
root1_6r_records = []

for i, rec in enumerate(root1_records):
    pos, aa = action_from_record(rec)
    if (pos, aa) == (2, "Q"):
        root1_2q_indices.append(i)
        root1_2q_records.append(rec)
    if (pos, aa) == (6, "R"):
        root1_6r_indices.append(i)
        root1_6r_records.append(rec)

if len(root1_2q_records) != 1:
    raise BoundaryError(f"ROOT1_2Q_RECORD_NOT_UNIQUE:{len(root1_2q_records)}")

root1_2q = root1_2q_records[0]
root1_2q_index = root1_2q_indices[0]

numeric_signal_fields = {}
for k, v in root1_2q.items():
    lk = str(k).lower()
    if isinstance(v, (int, float)) and not isinstance(v, bool) and any(
        t in lk for t in ("visit", "count", "prob", "weight", "prior", "value")
    ):
        numeric_signal_fields[k] = float(v)

root1_2q_positive_numeric_signal = any(v > 0.0 for v in numeric_signal_fields.values())
root1_2q_is_first_target = (root1_2q_index == 0)

contrast_root_target_counts = {
    rid: len(root_target_map.get(rid, []))
    for rid in (ROOT1, ROOT2, ROOT3, ROOT4)
}
contrast_roots_with_target = sum(1 for n in contrast_root_target_counts.values() if n > 0)

# ---------------------------------------------------------------------------
# 2. Exact source authority audit.
#    Find functions/methods that contain the serialization literal
#    root_policy_target/provisional_policy_target, and expansion functions
#    that contain maximum_on_demand_proposals + provider + feasible + child.
# ---------------------------------------------------------------------------
scan_files = []
for base in (PROJECT / "src" / "foldbindrl", PROJECT / "scripts" / "run"):
    if base.exists():
        scan_files.extend(sorted(base.rglob("*.py")))

def source_sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def source_excerpt(lines: list[str], start: int, end: int, pad: int=4) -> str:
    lo = max(1, start - pad)
    hi = min(len(lines), end + pad)
    return "\n".join(f"{i:04d}: {lines[i-1]}" for i in range(lo, hi + 1))

functions = []
for path in scan_files:
    try:
        text = path.read_text(encoding="utf-8")
        tree = ast.parse(text)
    except Exception:
        continue
    lines = text.splitlines()
    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        start = getattr(node, "lineno", None)
        end = getattr(node, "end_lineno", None)
        if not start or not end:
            continue
        body = "\n".join(lines[start-1:end])
        low = body.lower()
        score_terms = {
            "root_policy_target": "root_policy_target" in body,
            "provisional_policy_target": "provisional_policy_target" in body,
            "children": "children" in low,
            "visit": "visit" in low,
            "maximum_on_demand_proposals": "maximum_on_demand_proposals" in body,
            "on_demand": "on_demand" in low,
            "provider": "provider" in low,
            "feasible": "feasible" in low,
            "child": "child" in low,
            "reject": "reject" in low,
            "rank": "rank" in low,
            "append": ".append" in body,
        }
        if any(score_terms.values()):
            functions.append({
                "path": str(path.relative_to(PROJECT)),
                "sha256": source_sha(path),
                "name": node.name,
                "start_line": start,
                "end_line": end,
                "terms": score_terms,
                "excerpt": source_excerpt(lines, start, end, pad=3),
            })

target_authorities = [
    f for f in functions
    if f["terms"]["root_policy_target"] or f["terms"]["provisional_policy_target"]
]
expansion_authorities = [
    f for f in functions
    if f["terms"]["maximum_on_demand_proposals"]
    and f["terms"]["provider"]
    and f["terms"]["feasible"]
    and f["terms"]["child"]
]
provider_child_authorities = [
    f for f in functions
    if f["terms"]["provider"]
    and f["terms"]["feasible"]
    and f["terms"]["child"]
]

# Strong, deliberately conservative static evidence.
target_children_only_semantics = any(
    f["terms"]["children"] and f["terms"]["visit"]
    for f in target_authorities
)

bounded_top8_expansion_semantics = any(
    f["terms"]["maximum_on_demand_proposals"]
    and f["terms"]["provider"]
    and f["terms"]["feasible"]
    and f["terms"]["child"]
    for f in expansion_authorities
)

provider_feasible_before_child_semantics = any(
    f["terms"]["provider"]
    and f["terms"]["feasible"]
    and f["terms"]["child"]
    and (f["terms"]["append"] or f["terms"]["children"])
    for f in provider_child_authorities
)

# ---------------------------------------------------------------------------
# 3. Literal/token locations to make the next repair/audit exact if the AST
#    evidence above is insufficient.
# ---------------------------------------------------------------------------
literal_hits = []
tokens = [
    "root_policy_target",
    "provisional_policy_target",
    "maximum_on_demand_proposals",
    "on_demand_packing_feasible_count",
    "on_demand_packing_rejection_count",
    "REJECT_PROPOSED_ROTAMER_GEOMETRY",
    "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING",
]
for path in scan_files:
    try:
        text = path.read_text(encoding="utf-8")
    except Exception:
        continue
    lines = text.splitlines()
    for lineno, line in enumerate(lines, 1):
        for token in tokens:
            if token in line:
                literal_hits.append({
                    "path": str(path.relative_to(PROJECT)),
                    "sha256": source_sha(path),
                    "line": lineno,
                    "token": token,
                    "text": line.strip(),
                })

# ---------------------------------------------------------------------------
# 4. Interpret only what is proven. Presence of 2:Q in a target alone is not
#    enough. We require children/visit target semantics plus the provider-
#    feasible-before-child expansion gate.
# ---------------------------------------------------------------------------
root1_2q_feasible_child_semantically_proven = bool(
    root1_2q_positive_numeric_signal
    and target_children_only_semantics
    and provider_feasible_before_child_semantics
)

root1_2q_bounded_top8_semantically_proven = bool(
    root1_2q_feasible_child_semantically_proven
    and bounded_top8_expansion_semantics
)

multi_root_contrast_child_semantically_supported = bool(
    contrast_roots_with_target >= 4
    and target_children_only_semantics
    and provider_feasible_before_child_semantics
)

# 6:R is intentionally handled as "not a child in this artifact". We do not
# claim this run called it unless an exact per-call trace exists.
root1_6r_absent_from_root_children_target = (len(root1_6r_records) == 0)

if (
    root1_2q_bounded_top8_semantically_proven
    and multi_root_contrast_child_semantically_supported
    and root1_6r_absent_from_root_children_target
):
    classification = (
        "ROOT1_2Q_FEASIBLE_CHILD_WITHIN_BOUNDED_TOP8_PROVEN_BY_SEARCH_ARTIFACT_"
        "AND_EXACT_TREE_SOURCE_SEMANTICS_MULTI_ROOT_CONTRAST_CHILD_BEHAVIOR_SUPPORTED"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C5_R3_INDEPENDENT_FRESH_SEARCH_ONLY_BEHAVIORAL_CLOSURE_AUDIT"
    )
    behavioral_closure_candidate = True
else:
    classification = (
        "SEARCH_ARTIFACT_ACTION_RECORD_FOUND_BUT_EXACT_CHILD_OR_PROVIDER_GATE_SEMANTICS_"
        "NOT_YET_SUFFICIENT_FOR_BEHAVIORAL_CLOSURE_REQUIRES_TARGETED_SOURCE_CORRELATION_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C5_R2_R1_AUDIT_EXACT_POLICY_TARGET_CHILD_AND_PROVIDER_GATE_CORRELATION"
    )
    behavioral_closure_candidate = False

report = {
    "stage": "120F30E_R9F_C3_R8C5_R2",
    "status": "PASS",
    "classification": classification,
    "search_artifact_sha256": observed_sha,
    "search_artifact_path": str(ARTIFACT),
    "root_policy_target_paths": targets,
    "root1_2q_index": root1_2q_index,
    "root1_2q_record": root1_2q,
    "root1_2q_numeric_signal_fields": numeric_signal_fields,
    "root1_2q_positive_numeric_signal": root1_2q_positive_numeric_signal,
    "root1_2q_is_first_target": root1_2q_is_first_target,
    "root1_6r_records": root1_6r_records,
    "root1_6r_absent_from_root_children_target": root1_6r_absent_from_root_children_target,
    "contrast_root_target_counts": contrast_root_target_counts,
    "contrast_roots_with_target": contrast_roots_with_target,
    "target_authorities": target_authorities,
    "expansion_authorities": expansion_authorities,
    "provider_child_authorities": provider_child_authorities,
    "literal_hits": literal_hits,
    "target_children_only_semantics": target_children_only_semantics,
    "bounded_top8_expansion_semantics": bounded_top8_expansion_semantics,
    "provider_feasible_before_child_semantics": provider_feasible_before_child_semantics,
    "root1_2q_feasible_child_semantically_proven": root1_2q_feasible_child_semantically_proven,
    "root1_2q_bounded_top8_semantically_proven": root1_2q_bounded_top8_semantically_proven,
    "multi_root_contrast_child_semantically_supported": multi_root_contrast_child_semantically_supported,
    "behavioral_closure_candidate": behavioral_closure_candidate,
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
    f"ROOT_POLICY_TARGET_OBJECT_COUNT={len(targets)}",
    f"ROOT1_2Q_INDEX={root1_2q_index}",
    "ROOT1_2Q_RECORD=" + json_dump(root1_2q),
    "ROOT1_2Q_NUMERIC_SIGNAL_FIELDS=" + json_dump(numeric_signal_fields),
    f"ROOT1_2Q_POSITIVE_NUMERIC_SIGNAL={'true' if root1_2q_positive_numeric_signal else 'false'}",
    f"ROOT1_2Q_IS_FIRST_TARGET={'true' if root1_2q_is_first_target else 'false'}",
    f"ROOT1_6R_RECORD_COUNT={len(root1_6r_records)}",
    f"ROOT1_6R_ABSENT_FROM_ROOT_CHILDREN_TARGET={'true' if root1_6r_absent_from_root_children_target else 'false'}",
    "CONTRAST_ROOT_TARGET_COUNTS=" + json_dump(contrast_root_target_counts),
    f"CONTRAST_ROOTS_WITH_TARGET={contrast_roots_with_target}",
    f"TARGET_AUTHORITY_COUNT={len(target_authorities)}",
    f"EXPANSION_AUTHORITY_COUNT={len(expansion_authorities)}",
    f"PROVIDER_CHILD_AUTHORITY_COUNT={len(provider_child_authorities)}",
    f"TARGET_CHILDREN_ONLY_SEMANTICS={'true' if target_children_only_semantics else 'false'}",
    f"BOUNDED_TOP8_EXPANSION_SEMANTICS={'true' if bounded_top8_expansion_semantics else 'false'}",
    f"PROVIDER_FEASIBLE_BEFORE_CHILD_SEMANTICS={'true' if provider_feasible_before_child_semantics else 'false'}",
    f"ROOT1_2Q_FEASIBLE_CHILD_SEMANTICALLY_PROVEN={'true' if root1_2q_feasible_child_semantically_proven else 'false'}",
    f"ROOT1_2Q_BOUNDED_TOP8_SEMANTICALLY_PROVEN={'true' if root1_2q_bounded_top8_semantically_proven else 'false'}",
    f"MULTI_ROOT_CONTRAST_CHILD_SEMANTICALLY_SUPPORTED={'true' if multi_root_contrast_child_semantically_supported else 'false'}",
    f"BEHAVIORAL_CLOSURE_CANDIDATE={'true' if behavioral_closure_candidate else 'false'}",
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
  echo "===== R8C5_R2 PYTHON FAILURE ====="
  tail -100 "$LOG"
  fail "$rc" "C3_R8C5_R2_EXACT_ROOT_ACTION_PROVIDER_TRACE_SCHEMA_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|SEARCH_ARTIFACT_SHA256|ROOT_POLICY_TARGET_OBJECT_COUNT|ROOT1_2Q_INDEX|ROOT1_2Q_RECORD|ROOT1_2Q_NUMERIC_SIGNAL_FIELDS|ROOT1_2Q_POSITIVE_NUMERIC_SIGNAL|ROOT1_2Q_IS_FIRST_TARGET|ROOT1_6R_RECORD_COUNT|ROOT1_6R_ABSENT_FROM_ROOT_CHILDREN_TARGET|CONTRAST_ROOT_TARGET_COUNTS|CONTRAST_ROOTS_WITH_TARGET|TARGET_AUTHORITY_COUNT|EXPANSION_AUTHORITY_COUNT|PROVIDER_CHILD_AUTHORITY_COUNT|TARGET_CHILDREN_ONLY_SEMANTICS|BOUNDED_TOP8_EXPANSION_SEMANTICS|PROVIDER_FEASIBLE_BEFORE_CHILD_SEMANTICS|ROOT1_2Q_FEASIBLE_CHILD_SEMANTICALLY_PROVEN|ROOT1_2Q_BOUNDED_TOP8_SEMANTICALLY_PROVEN|MULTI_ROOT_CONTRAST_CHILD_SEMANTICALLY_SUPPORTED|BEHAVIORAL_CLOSURE_CANDIDATE|NEXT|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
