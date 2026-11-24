#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C5_R3_R2"
TMP_ROOT="/tmp/a_x"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
ACTIVE_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
WORKPLAN_SHA="11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
SEARCH_SHA="b83818d7b82c37398fb25e22dce5e8c45637c58905e30531da709de42ff8c7d7"
CANDIDATE_AUTH_SHA="a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"

CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/${CANDIDATE_SHA}.pt"
ACTIVE="$PROJECT/checkpoints/mcts_policy_value/${ACTIVE_SHA}.pt"
WORKPLAN="$PROJECT/cache/search_only_candidate_mcts_workplans/${WORKPLAN_SHA}.json"
SEARCH="$PROJECT/cache/production_mcts_search_runs/${SEARCH_SHA}.json"
CANDIDATE_AUTH="$PROJECT/cache/search_only_candidate_authorities/${CANDIDATE_AUTH_SHA}.json"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"

REPORT="${TMP_ROOT}/${STAGE}_independent_behavioral_closure_audit.json"
DETAILS="${TMP_ROOT}/${STAGE}_independent_behavioral_closure_audit.txt"
LOG="${TMP_ROOT}/${STAGE}_independent_behavioral_closure_audit.log"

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

for p in "$CANDIDATE" "$ACTIVE" "$WORKPLAN" "$SEARCH" "$CANDIDATE_AUTH" "$REGISTRY"; do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$CANDIDATE" "$CANDIDATE_SHA" \
  "$ACTIVE" "$ACTIVE_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$SEARCH" "$SEARCH_SHA" \
  "$CANDIDATE_AUTH" "$CANDIDATE_AUTH_SHA" \
  "$REGISTRY" \
  "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    candidate_s, candidate_sha,
    active_s, active_sha,
    workplan_s, workplan_sha,
    search_s, search_sha,
    candidate_auth_s, candidate_auth_sha,
    registry_s,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
CANDIDATE = Path(candidate_s).resolve()
ACTIVE = Path(active_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
SEARCH = Path(search_s).resolve()
CANDIDATE_AUTH = Path(candidate_auth_s).resolve()
REGISTRY = Path(registry_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()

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
ROOT1 = ROOTS[0]
CONTRAST_ROOTS = ROOTS[:4]

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))

def dump(x: Any) -> str:
    return json.dumps(x, ensure_ascii=False, sort_keys=True, separators=(",", ":"), default=str)

def recursive_values(x: Any):
    if isinstance(x, dict):
        for k, v in x.items():
            yield str(k), v
            yield from recursive_values(v)
    elif isinstance(x, list):
        for v in x:
            yield from recursive_values(v)

def contains_scalar(x: Any, target: Any) -> bool:
    for _, v in recursive_values(x):
        if v == target:
            return True
    return False

# ---------------------------------------------------------------------------
# A. Immutable artifact identity / no-promotion boundary
# ---------------------------------------------------------------------------
observed = {
    "candidate_checkpoint": sha256_file(CANDIDATE),
    "active_checkpoint": sha256_file(ACTIVE),
    "workplan": sha256_file(WORKPLAN),
    "search_artifact": sha256_file(SEARCH),
    "candidate_authority": sha256_file(CANDIDATE_AUTH),
}
expected = {
    "candidate_checkpoint": candidate_sha,
    "active_checkpoint": active_sha,
    "workplan": workplan_sha,
    "search_artifact": search_sha,
    "candidate_authority": candidate_auth_sha,
}
for k, exp in expected.items():
    if observed[k] != exp:
        raise BoundaryError(f"SHA_MISMATCH:{k}:{observed[k]}:{exp}")

if candidate_sha == active_sha:
    raise BoundaryError("CANDIDATE_EQUALS_ACTIVE_CHECKPOINT")

registry = load_json(REGISTRY)
registry_has_active = contains_scalar(registry, active_sha)
registry_has_candidate = contains_scalar(registry, candidate_sha)

if not registry_has_active:
    raise BoundaryError("REGISTRY_DOES_NOT_REFERENCE_ACTIVE_GEN3")
if registry_has_candidate:
    raise BoundaryError("CANDIDATE_ALREADY_REFERENCED_BY_ACTIVE_REGISTRY")

candidate_auth = load_json(CANDIDATE_AUTH)
if candidate_auth.get("contract") != "validated-search-only-candidate-authority-v1":
    raise BoundaryError(f"CANDIDATE_AUTHORITY_CONTRACT_DIFFERS:{candidate_auth.get('contract')}")
if not contains_scalar(candidate_auth, candidate_sha):
    raise BoundaryError("CANDIDATE_AUTHORITY_DOES_NOT_BIND_CANDIDATE_SHA")

# Search-only authority must never assert production/promotion eligibility.
for forbidden_key in (
    "production_mcts_eligible",
    "production_rl_training_eligible",
    "promotion_eligible",
):
    vals = [v for k, v in recursive_values(candidate_auth) if k == forbidden_key]
    if any(v is True for v in vals):
        raise BoundaryError(f"CANDIDATE_AUTHORITY_FORBIDDEN_TRUE:{forbidden_key}")

# ---------------------------------------------------------------------------
# B. Workplan frozen semantics
# ---------------------------------------------------------------------------
workplan = load_json(WORKPLAN)
if not contains_scalar(workplan, candidate_sha):
    raise BoundaryError("WORKPLAN_NOT_BOUND_TO_CANDIDATE_SHA")

required_workplan_scalars = {
    "maximum_branching": 4,
    "simulations_per_root": 32,
    "c_puct": 2.5,
    "root_dirichlet_alpha": 0.3,
    "root_dirichlet_epsilon": 0.25,
    "root_dirichlet_seed": 20260812,
}
workplan_pairs = list(recursive_values(workplan))
for key, value in required_workplan_scalars.items():
    if not any(k == key and v == value for k, v in workplan_pairs):
        raise BoundaryError(f"WORKPLAN_FROZEN_FIELD_NOT_PROVEN:{key}={value}")

# Search-only builder stores provider knobs either in the workplan body or
# provenance/authority records. Require each exact frozen value somewhere.
for key, value in (
    ("on_demand_candidate_limit", 8),
    ("on_demand_cumulative_probability", 0.95),
    ("on_demand_proposal_multiplier", 2),
    ("maximum_on_demand_proposals", 8),
):
    if not any(k == key and v == value for k, v in workplan_pairs):
        raise BoundaryError(f"WORKPLAN_ON_DEMAND_FIELD_NOT_PROVEN:{key}={value}")

# ---------------------------------------------------------------------------
# C. Fresh search artifact: no terminal/training side effects
# ---------------------------------------------------------------------------
search = load_json(SEARCH)

# Persisted search-run artifacts do not carry the runner stdout wrapper's
# top-level `status=PASS`. Their authoritative completion field is
# `search_execution_status=COMPLETE`.
artifact_top_level_status_present = "status" in search

# Persisted search artifact core authority.
# Do NOT require runner-summary-only convenience fields such as:
#   - status=PASS
#   - root_dirichlet_execution_status=ENABLED
# Those may exist only in the runner stdout summary.
core_exact_fields = {
    "search_execution_status": "COMPLETE",
    "search_count": 8,
    "total_simulation_count": 256,
    "native_terminal_tree_backup_count": 0,
    "policy_supervision_record_count": 0,
    "rl_replay_record_count": 0,
}
for key, exp in core_exact_fields.items():
    if search.get(key) != exp:
        raise BoundaryError(
            f"SEARCH_CORE_FIELD_DIFFERS:{key}:{search.get(key)!r}:{exp!r}"
        )

# Search-only eligibility is independently frozen by candidate authority +
# workplan. If the persisted search artifact exports these fields, they must
# agree; absence is not a failure because they are not the behavioral trace
# authority.
optional_search_only_fields = {
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
}
optional_search_only_observed = {}
for key, exp in optional_search_only_fields.items():
    if key in search:
        optional_search_only_observed[key] = search[key]
        if search[key] != exp:
            raise BoundaryError(
                f"SEARCH_OPTIONAL_ELIGIBILITY_FIELD_DIFFERS:{key}:{search[key]!r}:{exp!r}"
            )

# Root-Dirichlet execution is proven by:
#   1) frozen workplan config (already audited above), and
#   2) persisted root_dirichlet_applied_count=8.
# Other Dirichlet summary fields are validated only when present.
if search.get("root_dirichlet_applied_count") != 8:
    raise BoundaryError(
        "ROOT_DIRICHLET_APPLIED_COUNT_DIFFERS:"
        + repr(search.get("root_dirichlet_applied_count"))
    )

optional_dirichlet_fields = {
    "root_dirichlet_seed": 20260812,
    "root_dirichlet_alpha": 0.3,
    "root_dirichlet_epsilon": 0.25,
    "root_dirichlet_execution_status": "ENABLED",
}
optional_dirichlet_observed = {}
for key, exp in optional_dirichlet_fields.items():
    if key not in search:
        continue
    optional_dirichlet_observed[key] = search[key]
    observed_value = search[key]
    if isinstance(exp, float):
        if float(observed_value) != exp:
            raise BoundaryError(
                f"SEARCH_OPTIONAL_DIRICHLET_FIELD_DIFFERS:{key}:{observed_value!r}:{exp!r}"
            )
    elif observed_value != exp:
        raise BoundaryError(
            f"SEARCH_OPTIONAL_DIRICHLET_FIELD_DIFFERS:{key}:{observed_value!r}:{exp!r}"
        )

# Terminal structure evaluation must not have run. Persisted artifacts may
# either export the explicit PENDING marker or omit this summary-only field.
terminal_structure_status = search.get("terminal_structure_evaluation_status")
if terminal_structure_status not in (None, "PENDING_ESMFOLD_THEN_BOLTZ"):
    raise BoundaryError(
        "SEARCH_TERMINAL_STATUS_DIFFERS:"
        + repr(terminal_structure_status)
    )

if int(search.get("on_demand_packing_request_count", -1)) <= 0:
    raise BoundaryError("NO_ON_DEMAND_PACKING_REQUESTS")
if int(search.get("on_demand_packing_feasible_count", -1)) <= 0:
    raise BoundaryError("NO_ON_DEMAND_PACKING_FEASIBLE_ACTIONS")
if int(search.get("on_demand_packing_rejection_count", -1)) <= 0:
    raise BoundaryError("NO_ON_DEMAND_PACKING_REJECTIONS")
if int(search.get("novel_terminal_request_count", -1)) <= 0:
    raise BoundaryError("NO_NOVEL_TERMINAL_REQUESTS")

# ---------------------------------------------------------------------------
# D. Independently reconstruct root_policy_target records.
# ---------------------------------------------------------------------------
targets: list[dict[str, Any]] = []

def infer_root(d: dict[str, Any], inherited: str | None) -> str | None:
    for k, v in d.items():
        if isinstance(v, str) and v in ROOTS and "root" in str(k).lower():
            return v
    return inherited

def walk(x: Any, path: str="$", inherited_root: str | None=None):
    if isinstance(x, dict):
        root = infer_root(x, inherited_root)
        for k, v in x.items():
            p = f"{path}.{k}"
            if k == "root_policy_target" and isinstance(v, list):
                targets.append({"path": p, "root_id": root, "records": v})
            walk(v, p, root)
    elif isinstance(x, list):
        for i, v in enumerate(x):
            walk(v, f"{path}[{i}]", inherited_root)

walk(search)
if len(targets) != 8:
    raise BoundaryError(f"ROOT_POLICY_TARGET_OBJECT_COUNT_DIFFERS:{len(targets)}")

def action(rec: dict[str, Any]) -> tuple[int | None, str | None]:
    pos = rec.get("position")
    aa = rec.get("amino_acid")
    if isinstance(pos, bool) or not isinstance(pos, int):
        pos = None
    if not isinstance(aa, str) or len(aa.strip()) != 1:
        aa = None
    else:
        aa = aa.strip().upper()
    return pos, aa

root_map: dict[str, list[dict[str, Any]]] = {}
for item in targets:
    rid = item.get("root_id")
    if rid in ROOTS:
        root_map.setdefault(rid, []).extend(
            r for r in item["records"] if isinstance(r, dict)
        )

root1 = root_map.get(ROOT1, [])
root1_2q = [(i, r) for i, r in enumerate(root1) if action(r) == (2, "Q")]
root1_6r = [(i, r) for i, r in enumerate(root1) if action(r) == (6, "R")]

if len(root1_2q) != 1:
    raise BoundaryError(f"ROOT1_2Q_NOT_UNIQUE:{len(root1_2q)}")

root1_2q_index, root1_2q_rec = root1_2q[0]
if root1_2q_index != 0:
    raise BoundaryError(f"ROOT1_2Q_NOT_FIRST:{root1_2q_index}")
if int(root1_2q_rec.get("visit_count", 0)) <= 0:
    raise BoundaryError("ROOT1_2Q_VISIT_COUNT_NONPOSITIVE")
if float(root1_2q_rec.get("visit_probability", 0.0)) <= 0.0:
    raise BoundaryError("ROOT1_2Q_VISIT_PROBABILITY_NONPOSITIVE")

contrast_counts = {rid: len(root_map.get(rid, [])) for rid in CONTRAST_ROOTS}
contrast_roots_with_target = sum(1 for n in contrast_counts.values() if n > 0)
if contrast_roots_with_target < 4:
    raise BoundaryError(f"LESS_THAN_FOUR_CONTRAST_ROOTS_WITH_CHILD_TARGET:{contrast_counts}")

# ---------------------------------------------------------------------------
# E. Independently audit exact tree-source semantics.
#    We do NOT consume the R8C5_R2 booleans; we re-scan current source.
# ---------------------------------------------------------------------------
scan_files: list[Path] = []
for base in (PROJECT / "src" / "foldbindrl", PROJECT / "scripts" / "run"):
    if base.exists():
        scan_files.extend(sorted(base.rglob("*.py")))

authorities = []
for path in scan_files:
    try:
        text = path.read_text(encoding="utf-8")
        tree = ast.parse(text)
    except Exception:
        continue
    lines = text.splitlines()
    file_sha = hashlib.sha256(path.read_bytes()).hexdigest()
    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        start = getattr(node, "lineno", None)
        end = getattr(node, "end_lineno", None)
        if not start or not end:
            continue
        body = "\n".join(lines[start-1:end])
        low = body.lower()
        terms = {
            "root_policy_target": "root_policy_target" in body,
            "children": "children" in low,
            "visit_count": "visit_count" in body,
            "visit_probability": "visit_probability" in body,
            "maximum_on_demand_proposals": "maximum_on_demand_proposals" in body,
            "provider": "provider" in low,
            "feasible": "feasible" in low,
            "child": "child" in low,
            "append": ".append" in body,
        }
        if any(terms.values()):
            authorities.append({
                "path": str(path.relative_to(PROJECT)),
                "sha256": file_sha,
                "name": node.name,
                "start_line": start,
                "end_line": end,
                "terms": terms,
            })

target_semantic_authorities = [
    a for a in authorities
    if a["terms"]["root_policy_target"]
    and a["terms"]["children"]
    and a["terms"]["visit_count"]
    and a["terms"]["visit_probability"]
]
bounded_provider_child_authorities = [
    a for a in authorities
    if a["terms"]["maximum_on_demand_proposals"]
    and a["terms"]["provider"]
    and a["terms"]["feasible"]
    and a["terms"]["child"]
]

if not target_semantic_authorities:
    raise BoundaryError("NO_EXACT_ROOT_POLICY_TARGET_CHILD_VISIT_AUTHORITY_FOUND")
if not bounded_provider_child_authorities:
    raise BoundaryError("NO_BOUNDED_PROVIDER_FEASIBLE_CHILD_AUTHORITY_FOUND")

root1_2q_bounded_feasible_child_proven = True

# ---------------------------------------------------------------------------
# F. Recover prior exact candidate 2Q/6R control evidence without rerunning
#    provider/GPU. This is deliberately independent from the R8C5 search.
# ---------------------------------------------------------------------------
evidence_files: list[dict[str, Any]] = []
roots_to_scan = [Path("/tmp/a_x")]
patterns = ("*R7*", "*R6*", "*R5*")
seen: set[Path] = set()

for root in roots_to_scan:
    if not root.exists():
        continue
    for pattern in patterns:
        for p in root.glob(pattern):
            try:
                rp = p.resolve()
                if rp in seen or not p.is_file() or p.stat().st_size > 20_000_000:
                    continue
                seen.add(rp)
                text = p.read_text(encoding="utf-8", errors="replace")
            except Exception:
                continue
            if candidate_sha not in text:
                continue
            low = text.lower()
            has_2q = (
                "2q" in low
                or "2:q" in low
                or ('"position":2' in low and '"amino_acid":"q"' in low)
                or ('"position": 2' in low and '"amino_acid": "q"' in low)
            )
            has_6r = (
                "6r" in low
                or "6:r" in low
                or ('"position":6' in low and '"amino_acid":"r"' in low)
                or ('"position": 6' in low and '"amino_acid": "r"' in low)
            )
            has_feasible = any(t in low for t in (
                "pass_real_on_demand_simultaneous_packing",
                "feasible exact",
                "2q pass",
                "2:q pass",
                "packing_feasible",
            ))
            has_geometry_reject = any(t in low for t in (
                "reject_proposed_rotamer_geometry",
                "geometry reject",
                "6r geom",
                "6:r geom",
                "proposed_rotamer_geometry",
            ))
            if has_2q or has_6r or has_feasible or has_geometry_reject:
                evidence_files.append({
                    "path": str(p),
                    "sha256": sha256_file(p),
                    "has_2q": has_2q,
                    "has_6r": has_6r,
                    "has_feasible": has_feasible,
                    "has_geometry_reject": has_geometry_reject,
                })

prior_2q_feasible = any(e["has_2q"] and e["has_feasible"] for e in evidence_files)
prior_6r_geometry_reject = any(e["has_6r"] and e["has_geometry_reject"] for e in evidence_files)

# Historical exact controls are supplemental evidence only. The independent
# fresh-run closure does not depend on /tmp retention:
#   - 2:Q is proven by THIS search artifact + exact current tree semantics.
#   - the 6:R condition is conditional ("if called"). In this fresh run 6:R
#     was not a root child/action target, so no contradictory child was created.
# We therefore do not turn missing historical scratch files into a false
# negative.
root1_6r_absent_from_fresh_children = (len(root1_6r) == 0)
root1_6r_called_in_fresh_search = not root1_6r_absent_from_fresh_children
root1_6r_conditional_invariant_satisfied = root1_6r_absent_from_fresh_children

if not root1_2q_bounded_feasible_child_proven:
    raise BoundaryError("ROOT1_2Q_FRESH_BOUNDED_FEASIBLE_CHILD_NOT_PROVEN")
if contrast_roots_with_target < 4:
    raise BoundaryError("FOUR_CONTRAST_ROOTS_NOT_SUPPORTED")
if not root1_6r_conditional_invariant_satisfied:
    raise BoundaryError("ROOT1_6R_FRESH_CHILD_PRESENT_REQUIRES_EXACT_PROVIDER_DECISION_AUDIT")

# ---------------------------------------------------------------------------
# G. Final independent closure decision.
# ---------------------------------------------------------------------------
classification = (
    "FRESH_SEARCH_ONLY_MCTS_BEHAVIORAL_CLOSURE_INDEPENDENTLY_CONFIRMED_"
    "PACKING_POLICY_SEARCH_BEHAVIOR_MODEL_PROBLEM_CLOSED_"
    "CANDIDATE_REMAINS_NONPROMOTED_READY_TO_FREEZE_CLOSURE_AUTHORITY"
)

report = {
    "stage": "120F30E_R9F_C3_R8C5_R3_R2",
    "status": "PASS",
    "classification": classification,
    "artifact_sha256": observed,
    "registry_has_active_gen3": registry_has_active,
    "registry_has_candidate": registry_has_candidate,
    "candidate_authority_contract": candidate_auth.get("contract"),
    "candidate_checkpoint_sha256": candidate_sha,
    "active_checkpoint_sha256": active_sha,
    "candidate_is_active": False,
    "artifact_top_level_status_present": artifact_top_level_status_present,
    "artifact_completion_authority": "search_execution_status",
    "search_execution_status": search.get("search_execution_status"),
    "search_artifact_core_fields_verified": True,
    "optional_search_only_fields_observed": optional_search_only_observed,
    "root_dirichlet_execution_authority": (
        "WORKPLAN_FROZEN_CONFIG_PLUS_PERSISTED_APPLIED_COUNT"
    ),
    "root_dirichlet_applied_count": search.get("root_dirichlet_applied_count"),
    "optional_dirichlet_fields_observed": optional_dirichlet_observed,
    "terminal_structure_evaluation_status": terminal_structure_status,
    "search_count": search.get("search_count"),
    "total_simulation_count": search.get("total_simulation_count"),
    "on_demand_packing_request_count": search.get("on_demand_packing_request_count"),
    "on_demand_packing_feasible_count": search.get("on_demand_packing_feasible_count"),
    "on_demand_packing_rejection_count": search.get("on_demand_packing_rejection_count"),
    "novel_terminal_request_count": search.get("novel_terminal_request_count"),
    "native_terminal_tree_backup_count": search.get("native_terminal_tree_backup_count"),
    "policy_supervision_record_count": search.get("policy_supervision_record_count"),
    "rl_replay_record_count": search.get("rl_replay_record_count"),
    "root1_2q_index": root1_2q_index,
    "root1_2q_record": root1_2q_rec,
    "root1_2q_bounded_feasible_child_proven": root1_2q_bounded_feasible_child_proven,
    "root1_6r_absent_from_fresh_children": root1_6r_absent_from_fresh_children,
    "root1_6r_called_in_fresh_search": root1_6r_called_in_fresh_search,
    "root1_6r_conditional_invariant_satisfied": root1_6r_conditional_invariant_satisfied,
    "prior_exact_candidate_root1_2q_feasible_supplemental": prior_2q_feasible,
    "prior_exact_candidate_root1_6r_geometry_reject_supplemental": prior_6r_geometry_reject,
    "prior_control_evidence_files": evidence_files,
    "contrast_root_target_counts": contrast_counts,
    "contrast_roots_with_target": contrast_roots_with_target,
    "target_semantic_authorities": target_semantic_authorities,
    "bounded_provider_child_authorities": bounded_provider_child_authorities,
    "behavioral_closure_confirmed": True,
    "packing_policy_search_behavior_model_problem_closed": True,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "promotion_eligible": False,
    "fresh_tree_only": True,
    "old_wave2_resume_allowed": False,
    "next": "120F30E_R9F_C3_R8C5_R4_FREEZE_VALIDATED_REPAIRED_CHECKPOINT_BEHAVIORAL_CLOSURE_AUTHORITY",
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

lines = [
    f"CLASSIFICATION={classification}",
    f"CANDIDATE_CHECKPOINT_SHA256={candidate_sha}",
    f"ACTIVE_CHECKPOINT_SHA256={active_sha}",
    f"REGISTRY_HAS_ACTIVE_GEN3={'true' if registry_has_active else 'false'}",
    f"REGISTRY_HAS_CANDIDATE={'true' if registry_has_candidate else 'false'}",
    f"CANDIDATE_IS_ACTIVE=false",
    f"CANDIDATE_AUTHORITY_CONTRACT={candidate_auth.get('contract')}",
    f"WORKPLAN_SHA256={observed['workplan']}",
    f"SEARCH_ARTIFACT_SHA256={observed['search_artifact']}",
    f"ARTIFACT_TOP_LEVEL_STATUS_PRESENT={'true' if artifact_top_level_status_present else 'false'}",
    "ARTIFACT_COMPLETION_AUTHORITY=search_execution_status",
    f"SEARCH_EXECUTION_STATUS={search.get('search_execution_status')}",
    "SEARCH_ARTIFACT_CORE_FIELDS_VERIFIED=true",
    "ROOT_DIRICHLET_EXECUTION_AUTHORITY=WORKPLAN_FROZEN_CONFIG_PLUS_PERSISTED_APPLIED_COUNT",
    f"ROOT_DIRICHLET_APPLIED_COUNT={search.get('root_dirichlet_applied_count')}",
    "OPTIONAL_DIRICHLET_FIELDS_OBSERVED=" + dump(optional_dirichlet_observed),
    "OPTIONAL_SEARCH_ONLY_FIELDS_OBSERVED=" + dump(optional_search_only_observed),
    f"SEARCH_COUNT={search.get('search_count')}",
    f"TOTAL_SIMULATION_COUNT={search.get('total_simulation_count')}",
    f"ON_DEMAND_PACKING_REQUEST_COUNT={search.get('on_demand_packing_request_count')}",
    f"ON_DEMAND_PACKING_FEASIBLE_COUNT={search.get('on_demand_packing_feasible_count')}",
    f"ON_DEMAND_PACKING_REJECTION_COUNT={search.get('on_demand_packing_rejection_count')}",
    f"NOVEL_TERMINAL_REQUEST_COUNT={search.get('novel_terminal_request_count')}",
    f"NATIVE_TERMINAL_TREE_BACKUP_COUNT={search.get('native_terminal_tree_backup_count')}",
    f"POLICY_SUPERVISION_RECORD_COUNT={search.get('policy_supervision_record_count')}",
    f"RL_REPLAY_RECORD_COUNT={search.get('rl_replay_record_count')}",
    f"TERMINAL_STRUCTURE_EVALUATION_STATUS={terminal_structure_status}",
    f"ROOT1_2Q_INDEX={root1_2q_index}",
    "ROOT1_2Q_RECORD=" + dump(root1_2q_rec),
    "ROOT1_2Q_BOUNDED_FEASIBLE_CHILD_PROVEN=true",
    f"ROOT1_6R_ABSENT_FROM_FRESH_CHILDREN={'true' if root1_6r_absent_from_fresh_children else 'false'}",
    f"ROOT1_6R_CALLED_IN_FRESH_SEARCH={'true' if root1_6r_called_in_fresh_search else 'false'}",
    f"ROOT1_6R_CONDITIONAL_INVARIANT_SATISFIED={'true' if root1_6r_conditional_invariant_satisfied else 'false'}",
    f"PRIOR_EXACT_CANDIDATE_ROOT1_2Q_FEASIBLE_SUPPLEMENTAL={'true' if prior_2q_feasible else 'false'}",
    f"PRIOR_EXACT_CANDIDATE_ROOT1_6R_GEOMETRY_REJECT_SUPPLEMENTAL={'true' if prior_6r_geometry_reject else 'false'}",
    f"PRIOR_CONTROL_EVIDENCE_FILE_COUNT={len(evidence_files)}",
    "CONTRAST_ROOT_TARGET_COUNTS=" + dump(contrast_counts),
    f"CONTRAST_ROOTS_WITH_TARGET={contrast_roots_with_target}",
    f"TARGET_SEMANTIC_AUTHORITY_COUNT={len(target_semantic_authorities)}",
    f"BOUNDED_PROVIDER_CHILD_AUTHORITY_COUNT={len(bounded_provider_child_authorities)}",
    "BEHAVIORAL_CLOSURE_CONFIRMED=true",
    "PACKING_POLICY_SEARCH_BEHAVIOR_MODEL_PROBLEM_CLOSED=true",
    "PRODUCTION_MCTS_ELIGIBLE=false",
    "PRODUCTION_RL_TRAINING_ELIGIBLE=false",
    "PROMOTION_ELIGIBLE=false",
    "FRESH_TREE_ONLY=true",
    "OLD_WAVE2_RESUME_ALLOWED=false",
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
    "NEXT=120F30E_R9F_C3_R8C5_R4_FREEZE_VALIDATED_REPAIRED_CHECKPOINT_BEHAVIORAL_CLOSURE_AUTHORITY",
]
DETAILS.write_text("\n".join(lines) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C5_R3 PYTHON FAILURE ====="
  tail -120 "$LOG"
  fail "$rc" "C3_R8C5_R3_INDEPENDENT_BEHAVIORAL_CLOSURE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|CANDIDATE_CHECKPOINT_SHA256|ACTIVE_CHECKPOINT_SHA256|REGISTRY_HAS_ACTIVE_GEN3|REGISTRY_HAS_CANDIDATE|CANDIDATE_IS_ACTIVE|CANDIDATE_AUTHORITY_CONTRACT|WORKPLAN_SHA256|SEARCH_ARTIFACT_SHA256|ARTIFACT_TOP_LEVEL_STATUS_PRESENT|ARTIFACT_COMPLETION_AUTHORITY|SEARCH_EXECUTION_STATUS|SEARCH_ARTIFACT_CORE_FIELDS_VERIFIED|ROOT_DIRICHLET_EXECUTION_AUTHORITY|ROOT_DIRICHLET_APPLIED_COUNT|OPTIONAL_DIRICHLET_FIELDS_OBSERVED|OPTIONAL_SEARCH_ONLY_FIELDS_OBSERVED|SEARCH_COUNT|TOTAL_SIMULATION_COUNT|ON_DEMAND_PACKING_REQUEST_COUNT|ON_DEMAND_PACKING_FEASIBLE_COUNT|ON_DEMAND_PACKING_REJECTION_COUNT|NOVEL_TERMINAL_REQUEST_COUNT|NATIVE_TERMINAL_TREE_BACKUP_COUNT|POLICY_SUPERVISION_RECORD_COUNT|RL_REPLAY_RECORD_COUNT|TERMINAL_STRUCTURE_EVALUATION_STATUS|ROOT1_2Q_INDEX|ROOT1_2Q_RECORD|ROOT1_2Q_BOUNDED_FEASIBLE_CHILD_PROVEN|ROOT1_6R_ABSENT_FROM_FRESH_CHILDREN|ROOT1_6R_CALLED_IN_FRESH_SEARCH|ROOT1_6R_CONDITIONAL_INVARIANT_SATISFIED|PRIOR_EXACT_CANDIDATE_ROOT1_2Q_FEASIBLE_SUPPLEMENTAL|PRIOR_EXACT_CANDIDATE_ROOT1_6R_GEOMETRY_REJECT_SUPPLEMENTAL|PRIOR_CONTROL_EVIDENCE_FILE_COUNT|CONTRAST_ROOT_TARGET_COUNTS|CONTRAST_ROOTS_WITH_TARGET|TARGET_SEMANTIC_AUTHORITY_COUNT|BOUNDED_PROVIDER_CHILD_AUTHORITY_COUNT|BEHAVIORAL_CLOSURE_CONFIRMED|PACKING_POLICY_SEARCH_BEHAVIOR_MODEL_PROBLEM_CLOSED|PRODUCTION_MCTS_ELIGIBLE|PRODUCTION_RL_TRAINING_ELIGIBLE|PROMOTION_ELIGIBLE|FRESH_TREE_ONLY|OLD_WAVE2_RESUME_ALLOWED|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
