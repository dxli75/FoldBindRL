#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C5_R4"
TMP_ROOT="/tmp/a_x"

REPORT="${TMP_ROOT}/${STAGE}_behavioral_closure_authority_build.json"
DETAILS="${TMP_ROOT}/${STAGE}_behavioral_closure_authority_build.txt"
LOG="${TMP_ROOT}/${STAGE}_behavioral_closure_authority_build.log"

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

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import os
import re
import sys
from pathlib import Path
from typing import Any, Mapping

PROJECT = Path(sys.argv[1]).resolve()
REPORT = Path(sys.argv[2]).resolve()
DETAILS = Path(sys.argv[3]).resolve()

TARGET_ID = "pdl1_generic_v1"

CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE_STATE_FP = "683cec72070ff5d521ca4d23178d6f7e08c8f2796dd2df6a22a6fe3a4dce068b"
ACTIVE_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
REGISTRY_SHA = "564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"

CANDIDATE_AUTH_SHA = "a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
FRESH_AUTH_SHA = "bf5f0c9fee84f4b6a89994f660a005719c13fb82cb3eeb65e3e97ef20518c48e"
WORKPLAN_SHA = "11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
SEARCH_SHA = "b83818d7b82c37398fb25e22dce5e8c45637c58905e30531da709de42ff8c7d7"

R8C5_R2_SCRIPT_SHA = "ec82738717294328d35cdc9c6e3620ff059b7fdb5fbe3a2b37937eb88a389a60"
R8C5_R3_R2_SCRIPT_SHA = "5f41bf8e49b06d4232791ad027bfd7a8d9134d3e5197013e4a99d82f3830873a"

R8C5_R2_REPORT = Path(
    "/tmp/a_x/120F30E_R9F_C3_R8C5_R2_exact_root_action_provider_trace_schema.json"
)
R8C5_R3_R2_REPORT = Path(
    "/tmp/a_x/120F30E_R9F_C3_R8C5_R3_R2_independent_behavioral_closure_audit.json"
)

R8C5_R2_SCRIPT = (
    PROJECT
    / "scripts/diagnostics/120F30E_R9F_C3_R8C5_R2_audit_exact_root_action_provider_trace_schema.sh"
)
R8C5_R3_R2_SCRIPT = (
    PROJECT
    / "scripts/diagnostics/120F30E_R9F_C3_R8C5_R3_R2_independent_fresh_search_only_behavioral_closure_audit.sh"
)

CANDIDATE = (
    PROJECT
    / "checkpoints/packing_action_warmup_candidates"
    / f"{CANDIDATE_SHA}.pt"
)
ACTIVE = PROJECT / "checkpoints/mcts_policy_value" / f"{ACTIVE_SHA}.pt"
REGISTRY = PROJECT / "releases/model_registry" / TARGET_ID / "CURRENT.json"
CANDIDATE_AUTH = (
    PROJECT
    / "cache/search_only_candidate_authorities"
    / f"{CANDIDATE_AUTH_SHA}.json"
)
FRESH_AUTH = (
    PROJECT
    / "cache/fresh_corrected_canary_authorities"
    / f"{FRESH_AUTH_SHA}.json"
)
WORKPLAN = (
    PROJECT
    / "cache/search_only_candidate_mcts_workplans"
    / f"{WORKPLAN_SHA}.json"
)
SEARCH = (
    PROJECT
    / "cache/production_mcts_search_runs"
    / f"{SEARCH_SHA}.json"
)

CONTRACT = "validated-search-only-candidate-behavioral-closure-authority-v1"

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_file(path: Path, label: str, expected_sha: str | None = None) -> Path:
    if not path.is_file():
        raise BoundaryError(f"{label}_MISSING:{path}")
    path = path.resolve()
    if expected_sha is not None:
        observed = sha256_file(path)
        if observed != expected_sha:
            raise BoundaryError(
                f"{label}_SHA_DIFFERS:{observed}:{expected_sha}"
            )
    return path

def load_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise BoundaryError(f"JSON_READ_FAILED:{path}:{exc}") from exc
    if not isinstance(value, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def canonical_json_bytes(value: Mapping[str, Any]) -> bytes:
    return (
        json.dumps(
            dict(value),
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        )
        + "\n"
    ).encode("utf-8")

def contains_scalar(x: Any, target: Any) -> bool:
    if isinstance(x, dict):
        return any(
            contains_scalar(k, target) or contains_scalar(v, target)
            for k, v in x.items()
        )
    if isinstance(x, list):
        return any(contains_scalar(v, target) for v in x)
    return x == target

# ------------------------------------------------------------------
# 1. Exact immutable inputs and independent audit authorities.
# ------------------------------------------------------------------
require_file(CANDIDATE, "CANDIDATE_CHECKPOINT", CANDIDATE_SHA)
require_file(ACTIVE, "ACTIVE_CHECKPOINT", ACTIVE_SHA)
require_file(REGISTRY, "ACTIVE_REGISTRY", REGISTRY_SHA)
require_file(CANDIDATE_AUTH, "CANDIDATE_SEARCH_ONLY_AUTHORITY", CANDIDATE_AUTH_SHA)
require_file(FRESH_AUTH, "FRESH8_AUTHORITY", FRESH_AUTH_SHA)
require_file(WORKPLAN, "CANDIDATE_FRESH8_WORKPLAN", WORKPLAN_SHA)
require_file(SEARCH, "FRESH8_SEARCH_ARTIFACT", SEARCH_SHA)
require_file(R8C5_R2_SCRIPT, "R8C5_R2_SCRIPT", R8C5_R2_SCRIPT_SHA)
require_file(R8C5_R3_R2_SCRIPT, "R8C5_R3_R2_SCRIPT", R8C5_R3_R2_SCRIPT_SHA)
require_file(R8C5_R2_REPORT, "R8C5_R2_REPORT")
require_file(R8C5_R3_R2_REPORT, "R8C5_R3_R2_REPORT")

registry = load_json(REGISTRY)
candidate_auth = load_json(CANDIDATE_AUTH)
fresh_auth = load_json(FRESH_AUTH)
workplan = load_json(WORKPLAN)
search = load_json(SEARCH)
r8c5_r2 = load_json(R8C5_R2_REPORT)
r8c5_r3 = load_json(R8C5_R3_R2_REPORT)

# ------------------------------------------------------------------
# 2. Candidate remains non-promoted and active Gen3 is unchanged.
# ------------------------------------------------------------------
if not contains_scalar(registry, ACTIVE_SHA):
    raise BoundaryError("REGISTRY_DOES_NOT_REFERENCE_ACTIVE_GEN3")
if contains_scalar(registry, CANDIDATE_SHA):
    raise BoundaryError("REGISTRY_ALREADY_REFERENCES_CANDIDATE")
if CANDIDATE_SHA == ACTIVE_SHA:
    raise BoundaryError("CANDIDATE_EQUALS_ACTIVE_CHECKPOINT")

if candidate_auth.get("contract") != "validated-search-only-candidate-authority-v1":
    raise BoundaryError(
        f"CANDIDATE_AUTHORITY_CONTRACT_DIFFERS:{candidate_auth.get('contract')}"
    )
if candidate_auth.get("candidate_checkpoint_sha256") != CANDIDATE_SHA:
    raise BoundaryError("CANDIDATE_AUTHORITY_CHECKPOINT_DIFFERS")
if candidate_auth.get("candidate_model_state_fingerprint") != CANDIDATE_STATE_FP:
    raise BoundaryError("CANDIDATE_AUTHORITY_MODEL_STATE_FP_DIFFERS")
if candidate_auth.get("search_only") is not True:
    raise BoundaryError("CANDIDATE_AUTHORITY_NOT_SEARCH_ONLY")
for key in (
    "production_mcts_eligible",
    "production_rl_training_eligible",
    "promotion_eligible",
):
    if candidate_auth.get(key) is not False:
        raise BoundaryError(f"CANDIDATE_AUTHORITY_REQUIRED_FALSE_DIFFERS:{key}")

# ------------------------------------------------------------------
# 3. Frozen workplan/search identities and search-only side-effect boundary.
# ------------------------------------------------------------------
if workplan.get("checkpoint_sha256") != CANDIDATE_SHA:
    raise BoundaryError("WORKPLAN_CHECKPOINT_DIFFERS")
if workplan.get("source_fresh_corrected_authority_sha256") != FRESH_AUTH_SHA:
    raise BoundaryError("WORKPLAN_FRESH_AUTHORITY_DIFFERS")
if workplan.get("source_policy_value_provider_audit_sha256") != CANDIDATE_AUTH_SHA:
    raise BoundaryError("WORKPLAN_CANDIDATE_AUTHORITY_DIFFERS")
for key in (
    "search_only_candidate_workplan",
    "search_only_behavioral_closure_only",
    "checkpoint_frozen_for_run",
    "fresh_tree_only",
):
    if workplan.get(key) is not True:
        raise BoundaryError(f"WORKPLAN_REQUIRED_TRUE_DIFFERS:{key}")
for key in (
    "old_wave2_resume_allowed",
    "reward_transfer_from_prior_run",
    "production_mcts_eligible",
    "production_rl_training_eligible",
    "promotion_eligible",
    "candidate_checkpoint_is_promoted",
):
    if workplan.get(key) is not False:
        raise BoundaryError(f"WORKPLAN_REQUIRED_FALSE_DIFFERS:{key}")

if search.get("search_execution_status") != "COMPLETE":
    raise BoundaryError(
        f"SEARCH_EXECUTION_STATUS_DIFFERS:{search.get('search_execution_status')}"
    )
if int(search.get("search_count", -1)) != 8:
    raise BoundaryError("SEARCH_COUNT_DIFFERS")
if int(search.get("total_simulation_count", -1)) != 256:
    raise BoundaryError("TOTAL_SIMULATION_COUNT_DIFFERS")
if int(search.get("on_demand_packing_request_count", -1)) != 144:
    raise BoundaryError("ON_DEMAND_PACKING_REQUEST_COUNT_DIFFERS")
if int(search.get("on_demand_packing_feasible_count", -1)) != 16:
    raise BoundaryError("ON_DEMAND_PACKING_FEASIBLE_COUNT_DIFFERS")
if int(search.get("on_demand_packing_rejection_count", -1)) != 128:
    raise BoundaryError("ON_DEMAND_PACKING_REJECTION_COUNT_DIFFERS")
if int(search.get("novel_terminal_request_count", -1)) != 12:
    raise BoundaryError("NOVEL_TERMINAL_REQUEST_COUNT_DIFFERS")
if int(search.get("native_terminal_tree_backup_count", -1)) != 0:
    raise BoundaryError("NATIVE_TERMINAL_TREE_BACKUP_NONZERO")
if int(search.get("policy_supervision_record_count", -1)) != 0:
    raise BoundaryError("POLICY_SUPERVISION_RECORD_COUNT_NONZERO")
if int(search.get("rl_replay_record_count", -1)) != 0:
    raise BoundaryError("RL_REPLAY_RECORD_COUNT_NONZERO")
if search.get("terminal_structure_evaluation_status") not in (
    None,
    "PENDING_ESMFOLD_THEN_BOLTZ",
):
    raise BoundaryError(
        "TERMINAL_STRUCTURE_EVALUATION_STATUS_DIFFERS:"
        + repr(search.get("terminal_structure_evaluation_status"))
    )

# ------------------------------------------------------------------
# 4. Independent behavioral closure evidence must itself be PASS and exact.
# ------------------------------------------------------------------
expected_r8c5_r2_classification = (
    "ROOT1_2Q_FEASIBLE_CHILD_WITHIN_BOUNDED_TOP8_PROVEN_BY_SEARCH_ARTIFACT_"
    "AND_EXACT_TREE_SOURCE_SEMANTICS_MULTI_ROOT_CONTRAST_CHILD_BEHAVIOR_SUPPORTED"
)
if r8c5_r2.get("status") != "PASS":
    raise BoundaryError("R8C5_R2_REPORT_NOT_PASS")
if r8c5_r2.get("classification") != expected_r8c5_r2_classification:
    raise BoundaryError(
        f"R8C5_R2_CLASSIFICATION_DIFFERS:{r8c5_r2.get('classification')}"
    )
if r8c5_r2.get("search_artifact_sha256") != SEARCH_SHA:
    raise BoundaryError("R8C5_R2_SEARCH_ARTIFACT_DIFFERS")
for key in (
    "root1_2q_feasible_child_semantically_proven",
    "root1_2q_bounded_top8_semantically_proven",
    "multi_root_contrast_child_semantically_supported",
    "behavioral_closure_candidate",
):
    if r8c5_r2.get(key) is not True:
        raise BoundaryError(f"R8C5_R2_REQUIRED_TRUE_DIFFERS:{key}")

expected_r8c5_r3_classification = (
    "FRESH_SEARCH_ONLY_MCTS_BEHAVIORAL_CLOSURE_INDEPENDENTLY_CONFIRMED_"
    "PACKING_POLICY_SEARCH_BEHAVIOR_MODEL_PROBLEM_CLOSED_"
    "CANDIDATE_REMAINS_NONPROMOTED_READY_TO_FREEZE_CLOSURE_AUTHORITY"
)
if r8c5_r3.get("status") != "PASS":
    raise BoundaryError("R8C5_R3_R2_REPORT_NOT_PASS")
if r8c5_r3.get("classification") != expected_r8c5_r3_classification:
    raise BoundaryError(
        f"R8C5_R3_R2_CLASSIFICATION_DIFFERS:{r8c5_r3.get('classification')}"
    )
for key in (
    "behavioral_closure_confirmed",
    "packing_policy_search_behavior_model_problem_closed",
    "root1_2q_bounded_feasible_child_proven",
    "root1_6r_conditional_invariant_satisfied",
):
    if r8c5_r3.get(key) is not True:
        raise BoundaryError(f"R8C5_R3_R2_REQUIRED_TRUE_DIFFERS:{key}")

if int(r8c5_r3.get("contrast_roots_with_target", -1)) != 4:
    raise BoundaryError("R8C5_R3_R2_CONTRAST_ROOT_COUNT_DIFFERS")
if r8c5_r3.get("registry_has_active_gen3") is not True:
    raise BoundaryError("R8C5_R3_R2_ACTIVE_GEN3_NOT_CONFIRMED")
if r8c5_r3.get("registry_has_candidate") is not False:
    raise BoundaryError("R8C5_R3_R2_CANDIDATE_REGISTRY_STATE_DIFFERS")
if r8c5_r3.get("candidate_is_active") is not False:
    raise BoundaryError("R8C5_R3_R2_CANDIDATE_ACTIVE_STATE_DIFFERS")

for key in (
    "production_mcts_eligible",
    "production_rl_training_eligible",
    "promotion_eligible",
):
    if r8c5_r3.get(key) is not False:
        raise BoundaryError(f"R8C5_R3_R2_REQUIRED_FALSE_DIFFERS:{key}")

# ------------------------------------------------------------------
# 5. Build durable content-addressed closure authority.
# ------------------------------------------------------------------
search_config = dict(workplan.get("search_config", {}))
closure_constraints = dict(workplan.get("closure_runtime_constraints", {}))

required_search_config = {
    "simulations_per_root": 32,
    "maximum_branching": 4,
    "c_puct": 2.5,
    "root_dirichlet_enabled": True,
    "root_dirichlet_alpha": 0.3,
    "root_dirichlet_epsilon": 0.25,
    "root_dirichlet_seed": 20260812,
    "inference_batch_size": 8,
    "maximum_pending_terminal_requests_per_root": 2,
    "physical_gpu_id": 3,
}
if search_config != required_search_config:
    raise BoundaryError(
        "WORKPLAN_SEARCH_CONFIG_DIFFERS:"
        + json.dumps(search_config, sort_keys=True)
    )

required_closure_constraints = {
    "on_demand_candidate_limit": 8,
    "on_demand_cumulative_probability": 0.95,
    "on_demand_proposal_multiplier": 2,
    "maximum_on_demand_proposals": 8,
    "terminal_evaluation_allowed": False,
    "native_terminal_backup_allowed": False,
    "training_allowed": False,
    "promotion_allowed": False,
    "old_wave2_resume_allowed": False,
}
if closure_constraints != required_closure_constraints:
    raise BoundaryError(
        "WORKPLAN_CLOSURE_CONSTRAINTS_DIFFER:"
        + json.dumps(closure_constraints, sort_keys=True)
    )

r8c5_r2_report_sha = sha256_file(R8C5_R2_REPORT)
r8c5_r3_r2_report_sha = sha256_file(R8C5_R3_R2_REPORT)

root1_2q = r8c5_r3.get("root1_2q_record")
if not isinstance(root1_2q, dict):
    raise BoundaryError("ROOT1_2Q_RECORD_MISSING_FROM_INDEPENDENT_AUDIT")

core = {
    "contract": CONTRACT,
    "target_id": TARGET_ID,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "candidate_model_state_fingerprint": CANDIDATE_STATE_FP,
    "parent_active_checkpoint_sha256": ACTIVE_SHA,
    "candidate_search_only_authority_sha256": CANDIDATE_AUTH_SHA,
    "fresh8_authority_sha256": FRESH_AUTH_SHA,
    "candidate_workplan_sha256": WORKPLAN_SHA,
    "search_artifact_sha256": SEARCH_SHA,
    "search_run_fingerprint": search.get("search_run_fingerprint"),
    "r8c5_r2_script_sha256": R8C5_R2_SCRIPT_SHA,
    "r8c5_r2_report_sha256": r8c5_r2_report_sha,
    "r8c5_r3_r2_script_sha256": R8C5_R3_R2_SCRIPT_SHA,
    "r8c5_r3_r2_report_sha256": r8c5_r3_r2_report_sha,
    "independent_behavioral_closure_classification": (
        r8c5_r3["classification"]
    ),
    "frozen_search_config": search_config,
    "frozen_closure_runtime_constraints": closure_constraints,
    "fresh_search_evidence": {
        "search_count": 8,
        "total_simulation_count": 256,
        "on_demand_packing_request_count": 144,
        "on_demand_packing_feasible_count": 16,
        "on_demand_packing_rejection_count": 128,
        "novel_terminal_request_count": 12,
        "root_dirichlet_applied_count": int(
            search.get("root_dirichlet_applied_count", -1)
        ),
        "native_terminal_tree_backup_count": 0,
        "policy_supervision_record_count": 0,
        "rl_replay_record_count": 0,
        "terminal_structure_evaluation_status": (
            search.get("terminal_structure_evaluation_status")
        ),
    },
    "root1_exact_behavioral_control": {
        "action": "2:Q",
        "root_policy_target_index": int(r8c5_r3["root1_2q_index"]),
        "visit_count": int(root1_2q["visit_count"]),
        "visit_probability": float(root1_2q["visit_probability"]),
        "mean_value": float(root1_2q["mean_value"]),
        "bounded_top8_feasible_child_proven": True,
        "geometry_reject_control_action": "6:R",
        "geometry_reject_control_called_in_fresh_search": bool(
            r8c5_r3["root1_6r_called_in_fresh_search"]
        ),
        "geometry_reject_control_conditional_invariant_satisfied": True,
        "prior_exact_2q_feasible_supplemental": bool(
            r8c5_r3.get(
                "prior_exact_candidate_root1_2q_feasible_supplemental",
                False,
            )
        ),
        "prior_exact_6r_geometry_reject_supplemental": bool(
            r8c5_r3.get(
                "prior_exact_candidate_root1_6r_geometry_reject_supplemental",
                False,
            )
        ),
    },
    "contrast_root_behavior": {
        "contrast_roots_with_target": 4,
        "target_counts": dict(r8c5_r3["contrast_root_target_counts"]),
        "multi_root_contrast_child_behavior_supported": True,
    },
    "behavioral_closure_confirmed": True,
    "packing_policy_search_behavior_model_problem_closed": True,
    "validated_repaired_checkpoint": True,
    "candidate_checkpoint_is_active": False,
    "candidate_checkpoint_is_promoted": False,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "promotion_eligible": False,
    "search_only_behavioral_closure_authority": True,
    "eligible_for_multi_round_native_backup_engineering": True,
    "multi_round_native_backup_execution_allowed_yet": False,
    "fresh_tree_only": True,
    "old_wave2_resume_allowed": False,
    "old_root_reward_transfer_allowed": False,
    "terminal_thresholds_changed": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "active_checkpoint_unchanged": True,
    "active_registry_unchanged": True,
    "next": (
        "120F30E_R9F_C3_R8C6_AUDIT_EXISTING_SAME_TREE_MULTI_ROUND_"
        "NATIVE_BACKUP_INTEGRATION_BOUNDARY"
    ),
}

authority_fingerprint = hashlib.sha256(
    canonical_json_bytes(core)
).hexdigest()
document = {
    **core,
    "authority_fingerprint": authority_fingerprint,
}

artifact_bytes = canonical_json_bytes(document)
artifact_sha = hashlib.sha256(artifact_bytes).hexdigest()

cache_root = (
    PROJECT
    / "cache/validated_search_only_behavioral_closure_authorities"
)
cache_root.mkdir(parents=True, exist_ok=True)
authority_path = cache_root / f"{artifact_sha}.json"

preexisting_identical = False
if authority_path.exists():
    if authority_path.read_bytes() != artifact_bytes:
        raise BoundaryError(
            f"AUTHORITY_CONTENT_ADDRESS_COLLISION:{authority_path}"
        )
    preexisting_identical = True
else:
    temp_path = cache_root / f".{artifact_sha}.tmp.{os.getpid()}"
    temp_path.write_bytes(artifact_bytes)
    if sha256_file(temp_path) != artifact_sha:
        temp_path.unlink(missing_ok=True)
        raise BoundaryError("TEMP_AUTHORITY_SHA_DIFFERS")
    os.replace(temp_path, authority_path)

if sha256_file(authority_path) != artifact_sha:
    raise BoundaryError("WRITTEN_AUTHORITY_SHA_DIFFERS")
roundtrip = load_json(authority_path)
if roundtrip != document:
    raise BoundaryError("WRITTEN_AUTHORITY_ROUNDTRIP_DIFFERS")

# ------------------------------------------------------------------
# 6. Post-write immutable-state audit.
# ------------------------------------------------------------------
post_immutable = {
    "candidate_checkpoint": sha256_file(CANDIDATE),
    "active_checkpoint": sha256_file(ACTIVE),
    "registry": sha256_file(REGISTRY),
    "candidate_search_only_authority": sha256_file(CANDIDATE_AUTH),
    "fresh8_authority": sha256_file(FRESH_AUTH),
    "workplan": sha256_file(WORKPLAN),
    "search_artifact": sha256_file(SEARCH),
    "r8c5_r2_script": sha256_file(R8C5_R2_SCRIPT),
    "r8c5_r3_r2_script": sha256_file(R8C5_R3_R2_SCRIPT),
}
expected_post = {
    "candidate_checkpoint": CANDIDATE_SHA,
    "active_checkpoint": ACTIVE_SHA,
    "registry": REGISTRY_SHA,
    "candidate_search_only_authority": CANDIDATE_AUTH_SHA,
    "fresh8_authority": FRESH_AUTH_SHA,
    "workplan": WORKPLAN_SHA,
    "search_artifact": SEARCH_SHA,
    "r8c5_r2_script": R8C5_R2_SCRIPT_SHA,
    "r8c5_r3_r2_script": R8C5_R3_R2_SCRIPT_SHA,
}
if post_immutable != expected_post:
    raise BoundaryError(
        "IMMUTABLE_STATE_CHANGED:"
        + json.dumps(
            {"observed": post_immutable, "expected": expected_post},
            sort_keys=True,
        )
    )

classification = (
    "VALIDATED_REPAIRED_SEARCH_ONLY_CANDIDATE_BEHAVIORAL_CLOSURE_"
    "AUTHORITY_FROZEN_MODEL_PROBLEM_CLOSED_READY_FOR_MULTI_ROUND_NATIVE_"
    "BACKUP_INTEGRATION_BOUNDARY_AUDIT"
)

build_report = {
    "stage": "120F30E_R9F_C3_R8C5_R4",
    "status": "PASS",
    "classification": classification,
    "contract": CONTRACT,
    "authority_fingerprint": authority_fingerprint,
    "artifact_sha256": artifact_sha,
    "authority_path": str(authority_path),
    "roundtrip_verified": True,
    "preexisting_identical_artifact": preexisting_identical,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "candidate_model_state_fingerprint": CANDIDATE_STATE_FP,
    "active_checkpoint_sha256": ACTIVE_SHA,
    "candidate_search_only_authority_sha256": CANDIDATE_AUTH_SHA,
    "fresh8_authority_sha256": FRESH_AUTH_SHA,
    "workplan_sha256": WORKPLAN_SHA,
    "search_artifact_sha256": SEARCH_SHA,
    "r8c5_r2_report_sha256": r8c5_r2_report_sha,
    "r8c5_r3_r2_report_sha256": r8c5_r3_r2_report_sha,
    "behavioral_closure_confirmed": True,
    "packing_policy_search_behavior_model_problem_closed": True,
    "validated_repaired_checkpoint": True,
    "candidate_checkpoint_is_active": False,
    "candidate_checkpoint_is_promoted": False,
    "eligible_for_multi_round_native_backup_engineering": True,
    "multi_round_native_backup_execution_allowed_yet": False,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "promotion_eligible": False,
    "source_modified": False,
    "runner_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": not preexisting_identical,
    "gpu_used": False,
    "provider_inference_called": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": core["next"],
}
REPORT.write_text(
    json.dumps(build_report, ensure_ascii=False, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

detail_lines = [
    f"CLASSIFICATION={classification}",
    f"AUTHORITY_CONTRACT={CONTRACT}",
    f"AUTHORITY_FINGERPRINT={authority_fingerprint}",
    f"AUTHORITY_ARTIFACT_SHA256={artifact_sha}",
    f"AUTHORITY={authority_path}",
    "AUTHORITY_ROUNDTRIP_VERIFIED=true",
    f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
    f"CANDIDATE_MODEL_STATE_FINGERPRINT={CANDIDATE_STATE_FP}",
    f"ACTIVE_CHECKPOINT_SHA256={ACTIVE_SHA}",
    f"CANDIDATE_SEARCH_ONLY_AUTHORITY_SHA256={CANDIDATE_AUTH_SHA}",
    f"FRESH8_AUTHORITY_SHA256={FRESH_AUTH_SHA}",
    f"WORKPLAN_SHA256={WORKPLAN_SHA}",
    f"SEARCH_ARTIFACT_SHA256={SEARCH_SHA}",
    f"R8C5_R2_REPORT_SHA256={r8c5_r2_report_sha}",
    f"R8C5_R3_R2_REPORT_SHA256={r8c5_r3_r2_report_sha}",
    "BEHAVIORAL_CLOSURE_CONFIRMED=true",
    "PACKING_POLICY_SEARCH_BEHAVIOR_MODEL_PROBLEM_CLOSED=true",
    "VALIDATED_REPAIRED_CHECKPOINT=true",
    "CANDIDATE_CHECKPOINT_IS_ACTIVE=false",
    "CANDIDATE_CHECKPOINT_IS_PROMOTED=false",
    "ELIGIBLE_FOR_MULTI_ROUND_NATIVE_BACKUP_ENGINEERING=true",
    "MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET=false",
    "PRODUCTION_MCTS_ELIGIBLE=false",
    "PRODUCTION_RL_TRAINING_ELIGIBLE=false",
    "PROMOTION_ELIGIBLE=false",
    "SOURCE_MODIFIED=false",
    "RUNNER_MODIFIED=false",
    "CHECKPOINT_MODIFIED=false",
    "REGISTRY_MODIFIED=false",
    "REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false",
    "WAVE2_MODIFIED=false",
    f"CACHE_MODIFIED={'false' if preexisting_identical else 'true'}",
    "GPU_USED=false",
    "PROVIDER_INFERENCE_CALLED=false",
    "MCTS_USED=false",
    "TERMINAL_EVALUATION_STARTED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    "PROMOTION_STARTED=false",
    f"NEXT={core['next']}",
]
DETAILS.write_text("\n".join(detail_lines) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C5_R4 PYTHON FAILURE ====="
  tail -120 "$LOG"
  fail "$rc" "C3_R8C5_R4_BEHAVIORAL_CLOSURE_AUTHORITY_FREEZE_FAILED"
fi

grep -E \
'^(CLASSIFICATION|AUTHORITY_CONTRACT|AUTHORITY_FINGERPRINT|AUTHORITY_ARTIFACT_SHA256|AUTHORITY|AUTHORITY_ROUNDTRIP_VERIFIED|CANDIDATE_CHECKPOINT_SHA256|CANDIDATE_MODEL_STATE_FINGERPRINT|ACTIVE_CHECKPOINT_SHA256|CANDIDATE_SEARCH_ONLY_AUTHORITY_SHA256|FRESH8_AUTHORITY_SHA256|WORKPLAN_SHA256|SEARCH_ARTIFACT_SHA256|R8C5_R2_REPORT_SHA256|R8C5_R3_R2_REPORT_SHA256|BEHAVIORAL_CLOSURE_CONFIRMED|PACKING_POLICY_SEARCH_BEHAVIOR_MODEL_PROBLEM_CLOSED|VALIDATED_REPAIRED_CHECKPOINT|CANDIDATE_CHECKPOINT_IS_ACTIVE|CANDIDATE_CHECKPOINT_IS_PROMOTED|ELIGIBLE_FOR_MULTI_ROUND_NATIVE_BACKUP_ENGINEERING|MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET|PRODUCTION_MCTS_ELIGIBLE|PRODUCTION_RL_TRAINING_ELIGIBLE|PROMOTION_ELIGIBLE|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
