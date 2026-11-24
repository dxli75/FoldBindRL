#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R4"
TMP_ROOT="/tmp/a_x"

R3_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R3_real_controlled_native_backup_execution_entrypoint.json"

AUTHORITY_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
AUTHORITY="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${AUTHORITY_SHA}.json"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/${CANDIDATE_SHA}.pt"

CANDIDATE_AUTH_SHA="a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
CANDIDATE_AUTH="$PROJECT/cache/search_only_candidate_authorities/${CANDIDATE_AUTH_SHA}.json"

WORKPLAN_SHA="11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
WORKPLAN="$PROJECT/cache/search_only_candidate_mcts_workplans/${WORKPLAN_SHA}.json"

BEHAVIORAL_CLOSURE_SHA="82ae2493c3bf6c710c05829480ee17677ca6876121a1ce0f950c221b1b9ebd7f"
BEHAVIORAL_CLOSURE="$PROJECT/cache/validated_search_only_behavioral_closure_authorities/${BEHAVIORAL_CLOSURE_SHA}.json"

SEARCH_RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
SEARCH_RUNNER_SHA="c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"

BACKUP_RUNNER="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
BACKUP_RUNNER_SHA="cfd584284b0c74626507713f4cab34ce12f9bf74764e53885549ec98f4142aa8"

CONTINUATION_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
CONTINUATION_RUNNER_SHA="6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2"

REPORT="${TMP_ROOT}/${STAGE}_exact_stagewise_canary_plan_build.json"
DETAILS="${TMP_ROOT}/${STAGE}_exact_stagewise_canary_plan_build.txt"
LOG="${TMP_ROOT}/${STAGE}_exact_stagewise_canary_plan_build.log"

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

for p in \
  "$R3_REPORT" \
  "$AUTHORITY" \
  "$CANDIDATE" \
  "$CANDIDATE_AUTH" \
  "$WORKPLAN" \
  "$BEHAVIORAL_CLOSURE" \
  "$SEARCH_RUNNER" \
  "$BACKUP_RUNNER" \
  "$CONTINUATION_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
"$PYTHON" - \
  "$PROJECT" \
  "$R3_REPORT" \
  "$AUTHORITY" "$AUTHORITY_SHA" \
  "$CANDIDATE" "$CANDIDATE_SHA" \
  "$CANDIDATE_AUTH" "$CANDIDATE_AUTH_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$BEHAVIORAL_CLOSURE" "$BEHAVIORAL_CLOSURE_SHA" \
  "$SEARCH_RUNNER" "$SEARCH_RUNNER_SHA" \
  "$BACKUP_RUNNER" "$BACKUP_RUNNER_SHA" \
  "$CONTINUATION_RUNNER" "$CONTINUATION_RUNNER_SHA" \
  "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import os
import sys
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r3_report_s,
    authority_s, authority_sha,
    candidate_s, candidate_sha,
    candidate_auth_s, candidate_auth_sha,
    workplan_s, workplan_sha,
    behavioral_closure_s, behavioral_closure_sha,
    search_runner_s, search_runner_sha,
    backup_runner_s, backup_runner_sha,
    continuation_runner_s, continuation_runner_sha,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R3_REPORT = Path(r3_report_s).resolve()
AUTHORITY = Path(authority_s).resolve()
CANDIDATE = Path(candidate_s).resolve()
CANDIDATE_AUTH = Path(candidate_auth_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
BEHAVIORAL_CLOSURE = Path(behavioral_closure_s).resolve()
SEARCH_RUNNER = Path(search_runner_s).resolve()
BACKUP_RUNNER = Path(backup_runner_s).resolve()
CONTINUATION_RUNNER = Path(continuation_runner_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()

PLAN_CONTRACT = "stagewise-controlled-multi-round-native-backup-canary-plan-v1"

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_sha(path: Path, expected: str, label: str) -> None:
    observed = sha256_file(path)
    if observed != expected:
        raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected}")

def load_json(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return data

def canonical_bytes(value: dict[str, Any]) -> bytes:
    return (
        json.dumps(
            value,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        )
        + "\n"
    ).encode("utf-8")

# ------------------------------------------------------------------
# 1. Exact immutable identity checks.
# ------------------------------------------------------------------
for path, expected, label in (
    (AUTHORITY, authority_sha, "CONTROLLED_CANARY_AUTHORITY"),
    (CANDIDATE, candidate_sha, "CANDIDATE_CHECKPOINT"),
    (CANDIDATE_AUTH, candidate_auth_sha, "CANDIDATE_AUTHORITY"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (BEHAVIORAL_CLOSURE, behavioral_closure_sha, "BEHAVIORAL_CLOSURE"),
    (SEARCH_RUNNER, search_runner_sha, "SEARCH_RUNNER"),
    (BACKUP_RUNNER, backup_runner_sha, "BACKUP_RUNNER"),
    (CONTINUATION_RUNNER, continuation_runner_sha, "CONTINUATION_RUNNER"),
):
    require_sha(path, expected, label)

r3 = load_json(R3_REPORT)
authority = load_json(AUTHORITY)
candidate_authority = load_json(CANDIDATE_AUTH)
workplan = load_json(WORKPLAN)
behavioral_closure = load_json(BEHAVIORAL_CLOSURE)

if r3.get("status") != "PASS":
    raise BoundaryError("R8C13_R3_NOT_PASS")
if r3.get("architecture_classification") != "STAGEWISE_COMPONENT_CHAIN":
    raise BoundaryError(
        f"ARCHITECTURE_DIFFERS:{r3.get('architecture_classification')}"
    )
for key in (
    "candidate_checkpoint_cli",
    "candidate_authority_cli",
    "workplan_cli",
    "backup_cli_contract_ready",
    "continuation_cli_contract_ready",
    "terminal_evaluation_entrypoint_resolved",
):
    if r3.get(key) is not True:
        raise BoundaryError(f"R8C13_R3_REQUIRED_TRUE_DIFFERS:{key}")

if authority.get("authority_contract") != "controlled-multi-round-native-backup-canary-v1":
    raise BoundaryError("CONTROLLED_AUTHORITY_CONTRACT_DIFFERS")

runtime = authority.get("runtime_constraints")
if not isinstance(runtime, dict):
    raise BoundaryError("CONTROLLED_AUTHORITY_RUNTIME_CONSTRAINTS_MISSING")

for key in (
    "same_tree_state_preservation",
    "exactly_once_native_backup_commit",
    "terminal_event_identity_binding",
    "checkpoint_frozen_continuation",
    "post_backup_continuation_to_next_round",
):
    if runtime.get(key) is not True:
        raise BoundaryError(f"RUNTIME_CONSTRAINT_REQUIRED_TRUE_DIFFERS:{key}")

for key in (
    "training_enabled",
    "promotion_enabled",
    "production_mcts_eligible",
    "production_rl_training_eligible",
):
    if runtime.get(key) is not False:
        raise BoundaryError(f"RUNTIME_CONSTRAINT_REQUIRED_FALSE_DIFFERS:{key}")

if candidate_authority.get("candidate_checkpoint_sha256") != candidate_sha:
    raise BoundaryError("CANDIDATE_AUTHORITY_CHECKPOINT_DIFFERS")
if candidate_authority.get("search_only") is not True:
    raise BoundaryError("CANDIDATE_AUTHORITY_NOT_SEARCH_ONLY")
for key in (
    "production_mcts_eligible",
    "production_rl_training_eligible",
    "promotion_eligible",
):
    if candidate_authority.get(key) is not False:
        raise BoundaryError(f"CANDIDATE_AUTHORITY_REQUIRED_FALSE_DIFFERS:{key}")

if behavioral_closure.get("behavioral_closure_confirmed") is not True:
    raise BoundaryError("BEHAVIORAL_CLOSURE_NOT_CONFIRMED")
if behavioral_closure.get("packing_policy_search_behavior_model_problem_closed") is not True:
    raise BoundaryError("MODEL_PROBLEM_NOT_CLOSED")

# ------------------------------------------------------------------
# 2. Exact frozen search configuration.
# ------------------------------------------------------------------
search_config = workplan.get("search_config")
if not isinstance(search_config, dict):
    raise BoundaryError("WORKPLAN_SEARCH_CONFIG_MISSING")

expected_search_config = {
    "c_puct": 2.5,
    "inference_batch_size": 8,
    "maximum_branching": 4,
    "maximum_pending_terminal_requests_per_root": 2,
    "physical_gpu_id": 3,
    "root_dirichlet_alpha": 0.3,
    "root_dirichlet_enabled": True,
    "root_dirichlet_epsilon": 0.25,
    "root_dirichlet_seed": 20260812,
    "simulations_per_root": 32,
}
if search_config != expected_search_config:
    raise BoundaryError(
        "WORKPLAN_SEARCH_CONFIG_DIFFERS:"
        + json.dumps(search_config, sort_keys=True)
    )

closure_constraints = workplan.get("closure_runtime_constraints")
if not isinstance(closure_constraints, dict):
    raise BoundaryError("WORKPLAN_CLOSURE_RUNTIME_CONSTRAINTS_MISSING")

expected_closure = {
    "maximum_on_demand_proposals": 8,
    "native_terminal_backup_allowed": False,
    "old_wave2_resume_allowed": False,
    "on_demand_candidate_limit": 8,
    "on_demand_cumulative_probability": 0.95,
    "on_demand_proposal_multiplier": 2,
    "promotion_allowed": False,
    "terminal_evaluation_allowed": False,
    "training_allowed": False,
}
if closure_constraints != expected_closure:
    raise BoundaryError(
        "WORKPLAN_CLOSURE_CONSTRAINTS_DIFFER:"
        + json.dumps(closure_constraints, sort_keys=True)
    )

# The R8C5 search-only workplan intentionally disabled terminal evaluation and
# native backup. R8C13 canary must therefore NOT reuse it as permission to
# execute terminal/backup. The controlled canary authority is the new boundary.
# The plan records this distinction explicitly.

# ------------------------------------------------------------------
# 3. Preserve the exact terminal-evaluation entrypoint set from R3.
# ------------------------------------------------------------------
terminal_entrypoints = r3.get("terminal_evaluation_entrypoints")
if not isinstance(terminal_entrypoints, list) or not terminal_entrypoints:
    raise BoundaryError("TERMINAL_EVALUATION_ENTRYPOINT_SET_MISSING")

# Do not invent a single terminal evaluator. The project currently exposes
# multiple terminal-related entrypoints. R8C13_R4 records the exact set and
# defers their internal ordering to a dedicated pre-execution audit.
terminal_entrypoint_inventory = []
for rec in terminal_entrypoints:
    if not isinstance(rec, dict):
        continue
    path = rec.get("path")
    sha = rec.get("sha256")
    if not isinstance(path, str) or not isinstance(sha, str):
        continue
    p = PROJECT / path
    if not p.is_file():
        raise BoundaryError(f"TERMINAL_ENTRYPOINT_MISSING:{path}")
    observed = sha256_file(p)
    if observed != sha:
        raise BoundaryError(
            f"TERMINAL_ENTRYPOINT_SHA_DIFFERS:{path}:{observed}:{sha}"
        )
    terminal_entrypoint_inventory.append(
        {
            "path": path,
            "sha256": sha,
            "capabilities": rec.get("capabilities"),
            "argparse_options": rec.get("argparse_options"),
        }
    )

if not terminal_entrypoint_inventory:
    raise BoundaryError("NO_VERIFIED_TERMINAL_ENTRYPOINTS")

# ------------------------------------------------------------------
# 4. Build NON-EXECUTING exact stagewise canary plan.
# ------------------------------------------------------------------
round_contract = authority.get("round_contract")
if not isinstance(round_contract, dict):
    raise BoundaryError("CONTROLLED_AUTHORITY_ROUND_CONTRACT_MISSING")

max_rounds = round_contract.get("max_rounds")
if max_rounds != 2:
    raise BoundaryError(f"CONTROLLED_CANARY_MAX_ROUNDS_DIFFERS:{max_rounds}")

plan_core = {
    "contract": PLAN_CONTRACT,
    "controlled_canary_authority_sha256": authority_sha,
    "behavioral_closure_authority_sha256": behavioral_closure_sha,
    "candidate_search_only_authority_sha256": candidate_auth_sha,
    "candidate_checkpoint_sha256": candidate_sha,
    "candidate_workplan_sha256": workplan_sha,
    "architecture": "STAGEWISE_COMPONENT_CHAIN",
    "execution_mode": "CONTROLLED_CANARY_ONLY",
    "execution_allowed_yet": False,
    "max_rounds": 2,
    "fresh_tree_required": True,
    "old_wave2_resume_allowed": False,
    "search_stage": {
        "runner": str(SEARCH_RUNNER.relative_to(PROJECT)),
        "runner_sha256": search_runner_sha,
        "checkpoint_sha256": candidate_sha,
        "candidate_authority_sha256": candidate_auth_sha,
        "workplan_sha256": workplan_sha,
        "frozen_search_config": expected_search_config,
        "on_demand_candidate_limit": 8,
        "on_demand_cumulative_probability": 0.95,
        "on_demand_proposal_multiplier": 2,
        "maximum_on_demand_proposals": 8,
    },
    "terminal_stage": {
        "entrypoint_inventory": terminal_entrypoint_inventory,
        "exact_internal_order_resolved": False,
        "requires_pre_execution_order_audit": True,
        "required_order_semantics": [
            "terminal_candidate_materialization",
            "ESMFold_monomer_evaluation",
            "DSSP_monomer_hard_gate",
            "Boltz_complex_evaluation",
            "target_patch_and_physics_evaluation",
            "frozen_terminal_value",
        ],
    },
    "native_backup_stage": {
        "runner": str(BACKUP_RUNNER.relative_to(PROJECT)),
        "runner_sha256": backup_runner_sha,
        "exactly_once_required": True,
        "terminal_event_identity_binding_required": True,
        "persistent_candidate_ledger_clear_allowed": False,
        "duplicate_terminal_event_backup_allowed": False,
    },
    "continuation_stage": {
        "runner": str(CONTINUATION_RUNNER.relative_to(PROJECT)),
        "runner_sha256": continuation_runner_sha,
        "same_tree_state_preservation_required": True,
        "checkpoint_frozen_required": True,
        "post_backup_state_required": True,
    },
    "round_sequence": [
        "FRESH_SEARCH",
        "TERMINAL_EVALUATION",
        "EXACTLY_ONCE_NATIVE_BACKUP",
        "POST_BACKUP_SAME_TREE_CONTINUATION",
        "SECOND_ROUND_SEARCH",
    ],
    "frozen_invariants": {
        "training_inside_same_tree_allowed": False,
        "promotion_inside_canary_allowed": False,
        "registry_update_allowed": False,
        "checkpoint_change_inside_tree_allowed": False,
        "old_root_reward_transfer_allowed": False,
        "terminal_threshold_change_allowed": False,
        "position_in_committed_guard_relaxation_allowed": False,
        "packing_fingerprint_mismatch_gate_relaxation_allowed": False,
        "maximum_branching": 4,
        "maximum_on_demand_proposals": 8,
        "on_demand_candidate_limit": 8,
        "on_demand_cumulative_probability": 0.95,
    },
    "next": (
        "120F30E_R9F_C3_R8C13_R5_AUDIT_EXACT_TERMINAL_EVALUATION_"
        "SUBCHAIN_ORDER_AND_ARTIFACT_HANDOFF"
    ),
}

plan_fingerprint = hashlib.sha256(canonical_bytes(plan_core)).hexdigest()
document = {
    **plan_core,
    "plan_fingerprint": plan_fingerprint,
}

artifact_bytes = canonical_bytes(document)
artifact_sha = hashlib.sha256(artifact_bytes).hexdigest()

outdir = PROJECT / "cache/stagewise_controlled_native_backup_canary_plans"
outdir.mkdir(parents=True, exist_ok=True)
out = outdir / f"{artifact_sha}.json"

if out.exists():
    if out.read_bytes() != artifact_bytes:
        raise BoundaryError(f"PLAN_CONTENT_ADDRESS_COLLISION:{out}")
    plan_created = False
else:
    tmp = outdir / f".{artifact_sha}.tmp.{os.getpid()}"
    tmp.write_bytes(artifact_bytes)
    if sha256_file(tmp) != artifact_sha:
        tmp.unlink(missing_ok=True)
        raise BoundaryError("TEMP_PLAN_SHA_DIFFERS")
    os.replace(tmp, out)
    plan_created = True

if sha256_file(out) != artifact_sha:
    raise BoundaryError("FINAL_PLAN_SHA_DIFFERS")

roundtrip = load_json(out)
if roundtrip != document:
    raise BoundaryError("PLAN_ROUNDTRIP_DIFFERS")

classification = (
    "EXACT_STAGEWISE_CONTROLLED_NATIVE_BACKUP_CANARY_PLAN_BUILT_WITH_"
    "SEARCH_BACKUP_CONTINUATION_BOUND_AND_TERMINAL_ENTRYPOINT_SET_VERIFIED_"
    "TERMINAL_SUBCHAIN_ORDER_REQUIRES_FINAL_PRE_EXECUTION_AUDIT"
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R4",
    "status": "PASS",
    "classification": classification,
    "plan_contract": PLAN_CONTRACT,
    "plan_fingerprint": plan_fingerprint,
    "plan_artifact_sha256": artifact_sha,
    "plan_path": str(out),
    "plan_created": plan_created,
    "terminal_entrypoint_count": len(terminal_entrypoint_inventory),
    "terminal_subchain_order_resolved": False,
    "execution_allowed_yet": False,
    "source_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": plan_created,
    "gpu_used": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": plan_core["next"],
}
REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

details = [
    f"CLASSIFICATION={classification}",
    f"PLAN_CONTRACT={PLAN_CONTRACT}",
    f"PLAN_FINGERPRINT={plan_fingerprint}",
    f"PLAN_ARTIFACT_SHA256={artifact_sha}",
    f"PLAN={out}",
    f"PLAN_CREATED={'true' if plan_created else 'false'}",
    f"TERMINAL_ENTRYPOINT_COUNT={len(terminal_entrypoint_inventory)}",
    "TERMINAL_SUBCHAIN_ORDER_RESOLVED=false",
    "EXECUTION_ALLOWED_YET=false",
    f"SEARCH_RUNNER={SEARCH_RUNNER.relative_to(PROJECT)}",
    f"SEARCH_RUNNER_SHA256={search_runner_sha}",
    f"NATIVE_BACKUP_RUNNER={BACKUP_RUNNER.relative_to(PROJECT)}",
    f"NATIVE_BACKUP_RUNNER_SHA256={backup_runner_sha}",
    f"CONTINUATION_RUNNER={CONTINUATION_RUNNER.relative_to(PROJECT)}",
    f"CONTINUATION_RUNNER_SHA256={continuation_runner_sha}",
    f"CANDIDATE_CHECKPOINT_SHA256={candidate_sha}",
    f"CONTROLLED_CANARY_AUTHORITY_SHA256={authority_sha}",
    f"CANDIDATE_SEARCH_ONLY_AUTHORITY_SHA256={candidate_auth_sha}",
    f"WORKPLAN_SHA256={workplan_sha}",
    "MAX_ROUNDS=2",
    "FRESH_TREE_REQUIRED=true",
    "EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED=true",
    "SAME_TREE_CONTINUATION_REQUIRED=true",
    "CHECKPOINT_FROZEN=true",
    "TRAINING_ALLOWED=false",
    "PROMOTION_ALLOWED=false",
    "SOURCE_MODIFIED=false",
    "CHECKPOINT_MODIFIED=false",
    "REGISTRY_MODIFIED=false",
    "REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false",
    "WAVE2_MODIFIED=false",
    f"CACHE_MODIFIED={'true' if plan_created else 'false'}",
    "GPU_USED=false",
    "MCTS_USED=false",
    "TERMINAL_EVALUATION_STARTED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    "PROMOTION_STARTED=false",
    f"NEXT={plan_core['next']}",
]
DETAILS.write_text("\n".join(details) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R4 FAILURE ====="
  tail -160 "$LOG"
  fail "$rc" "EXACT_STAGEWISE_CANARY_PLAN_BUILD_FAILED"
fi

grep -E \
'^(CLASSIFICATION|PLAN_CONTRACT|PLAN_FINGERPRINT|PLAN_ARTIFACT_SHA256|PLAN|PLAN_CREATED|TERMINAL_ENTRYPOINT_COUNT|TERMINAL_SUBCHAIN_ORDER_RESOLVED|EXECUTION_ALLOWED_YET|SEARCH_RUNNER|SEARCH_RUNNER_SHA256|NATIVE_BACKUP_RUNNER|NATIVE_BACKUP_RUNNER_SHA256|CONTINUATION_RUNNER|CONTINUATION_RUNNER_SHA256|CANDIDATE_CHECKPOINT_SHA256|CONTROLLED_CANARY_AUTHORITY_SHA256|CANDIDATE_SEARCH_ONLY_AUTHORITY_SHA256|WORKPLAN_SHA256|MAX_ROUNDS|FRESH_TREE_REQUIRED|EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED|SAME_TREE_CONTINUATION_REQUIRED|CHECKPOINT_FROZEN|TRAINING_ALLOWED|PROMOTION_ALLOWED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
