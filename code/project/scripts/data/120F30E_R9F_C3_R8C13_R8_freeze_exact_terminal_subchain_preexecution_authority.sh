#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R8"
TMP_ROOT="/tmp/a_x"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

CONTROLLED_AUTH_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
CONTROLLED_AUTH="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${CONTROLLED_AUTH_SHA}.json"

BEHAVIORAL_CLOSURE_SHA="82ae2493c3bf6c710c05829480ee17677ca6876121a1ce0f950c221b1b9ebd7f"
BEHAVIORAL_CLOSURE="$PROJECT/cache/validated_search_only_behavioral_closure_authorities/${BEHAVIORAL_CLOSURE_SHA}.json"

CANDIDATE_AUTH_SHA="a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
CANDIDATE_AUTH="$PROJECT/cache/search_only_candidate_authorities/${CANDIDATE_AUTH_SHA}.json"

WORKPLAN_SHA="11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
WORKPLAN="$PROJECT/cache/search_only_candidate_mcts_workplans/${WORKPLAN_SHA}.json"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/${CANDIDATE_SHA}.pt"

R7_SCRIPT_SHA="773d5c58a93b86981128ccff3ef9444bb385d9042e622dbb13cfd1657651e1d2"
R7_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R7_audit_terminal_subchain_adjacent_dataflow_gaps.sh"
R7_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R7_terminal_subchain_adjacent_dataflow_gaps.json"

SEARCH_RUNNER_SHA="c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"
SEARCH_RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"

BACKUP_RUNNER_SHA="cfd584284b0c74626507713f4cab34ce12f9bf74764e53885549ec98f4142aa8"
BACKUP_RUNNER="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

CONTINUATION_RUNNER_SHA="6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2"
CONTINUATION_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

REPORT="${TMP_ROOT}/${STAGE}_terminal_subchain_preexecution_authority_build.json"
DETAILS="${TMP_ROOT}/${STAGE}_terminal_subchain_preexecution_authority_build.txt"
LOG="${TMP_ROOT}/${STAGE}_terminal_subchain_preexecution_authority_build.log"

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
  "$PLAN" \
  "$CONTROLLED_AUTH" \
  "$BEHAVIORAL_CLOSURE" \
  "$CANDIDATE_AUTH" \
  "$WORKPLAN" \
  "$CANDIDATE" \
  "$R7_SCRIPT" \
  "$R7_REPORT" \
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
  "$PLAN" "$PLAN_SHA" \
  "$CONTROLLED_AUTH" "$CONTROLLED_AUTH_SHA" \
  "$BEHAVIORAL_CLOSURE" "$BEHAVIORAL_CLOSURE_SHA" \
  "$CANDIDATE_AUTH" "$CANDIDATE_AUTH_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$CANDIDATE" "$CANDIDATE_SHA" \
  "$R7_SCRIPT" "$R7_SCRIPT_SHA" \
  "$R7_REPORT" \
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
    plan_s, plan_sha,
    controlled_auth_s, controlled_auth_sha,
    behavioral_closure_s, behavioral_closure_sha,
    candidate_auth_s, candidate_auth_sha,
    workplan_s, workplan_sha,
    candidate_s, candidate_sha,
    r7_script_s, r7_script_sha,
    r7_report_s,
    search_runner_s, search_runner_sha,
    backup_runner_s, backup_runner_sha,
    continuation_runner_s, continuation_runner_sha,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
PLAN = Path(plan_s).resolve()
CONTROLLED_AUTH = Path(controlled_auth_s).resolve()
BEHAVIORAL_CLOSURE = Path(behavioral_closure_s).resolve()
CANDIDATE_AUTH = Path(candidate_auth_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
CANDIDATE = Path(candidate_s).resolve()
R7_SCRIPT = Path(r7_script_s).resolve()
R7_REPORT = Path(r7_report_s).resolve()
SEARCH_RUNNER = Path(search_runner_s).resolve()
BACKUP_RUNNER = Path(backup_runner_s).resolve()
CONTINUATION_RUNNER = Path(continuation_runner_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()

CONTRACT = "exact-terminal-subchain-preexecution-authority-v1"

STAGES = [
    "terminal_candidate_materialization",
    "ESMFold_monomer_evaluation",
    "DSSP_monomer_hard_gate",
    "Boltz_complex_evaluation",
    "target_patch_and_physics_evaluation",
    "frozen_terminal_value",
]

ADJACENT = [f"{a}->{b}" for a, b in zip(STAGES[:-1], STAGES[1:])]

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
# 1. Exact immutable identity verification.
# ------------------------------------------------------------------
for path, expected, label in (
    (PLAN, plan_sha, "CANARY_PLAN"),
    (CONTROLLED_AUTH, controlled_auth_sha, "CONTROLLED_CANARY_AUTHORITY"),
    (BEHAVIORAL_CLOSURE, behavioral_closure_sha, "BEHAVIORAL_CLOSURE"),
    (CANDIDATE_AUTH, candidate_auth_sha, "CANDIDATE_SEARCH_ONLY_AUTHORITY"),
    (WORKPLAN, workplan_sha, "CANDIDATE_WORKPLAN"),
    (CANDIDATE, candidate_sha, "CANDIDATE_CHECKPOINT"),
    (R7_SCRIPT, r7_script_sha, "R8C13_R7_SCRIPT"),
    (SEARCH_RUNNER, search_runner_sha, "SEARCH_RUNNER"),
    (BACKUP_RUNNER, backup_runner_sha, "BACKUP_RUNNER"),
    (CONTINUATION_RUNNER, continuation_runner_sha, "CONTINUATION_RUNNER"),
):
    require_sha(path, expected, label)

plan = load_json(PLAN)
controlled_auth = load_json(CONTROLLED_AUTH)
behavioral_closure = load_json(BEHAVIORAL_CLOSURE)
candidate_auth = load_json(CANDIDATE_AUTH)
workplan = load_json(WORKPLAN)
r7 = load_json(R7_REPORT)

r7_report_sha = sha256_file(R7_REPORT)

# ------------------------------------------------------------------
# 2. Validate all prerequisite contracts.
# ------------------------------------------------------------------
if plan.get("contract") != "stagewise-controlled-multi-round-native-backup-canary-plan-v1":
    raise BoundaryError(f"PLAN_CONTRACT_DIFFERS:{plan.get('contract')}")
if plan.get("execution_allowed_yet") is not False:
    raise BoundaryError("PLAN_EXECUTION_ALREADY_ALLOWED")
if plan.get("fresh_tree_required") is not True:
    raise BoundaryError("PLAN_FRESH_TREE_REQUIRED_DIFFERS")
if plan.get("old_wave2_resume_allowed") is not False:
    raise BoundaryError("PLAN_OLD_WAVE2_RESUME_ALLOWED")

if controlled_auth.get("authority_contract") != "controlled-multi-round-native-backup-canary-v1":
    raise BoundaryError(
        f"CONTROLLED_AUTHORITY_CONTRACT_DIFFERS:{controlled_auth.get('authority_contract')}"
    )
runtime = controlled_auth.get("runtime_constraints")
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
        raise BoundaryError(
            f"CONTROLLED_AUTHORITY_RUNTIME_TRUE_DIFFERS:{key}:{runtime.get(key)!r}"
        )
for key in (
    "training_enabled",
    "promotion_enabled",
    "production_mcts_eligible",
    "production_rl_training_eligible",
):
    if runtime.get(key) is not False:
        raise BoundaryError(
            f"CONTROLLED_AUTHORITY_RUNTIME_FALSE_DIFFERS:{key}:{runtime.get(key)!r}"
        )

if behavioral_closure.get("behavioral_closure_confirmed") is not True:
    raise BoundaryError("BEHAVIORAL_CLOSURE_NOT_CONFIRMED")
if behavioral_closure.get("packing_policy_search_behavior_model_problem_closed") is not True:
    raise BoundaryError("PACKING_POLICY_MODEL_PROBLEM_NOT_CLOSED")

if candidate_auth.get("candidate_checkpoint_sha256") != candidate_sha:
    raise BoundaryError("CANDIDATE_AUTHORITY_CHECKPOINT_DIFFERS")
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
# 3. R7 is the exact adjacent-dataflow authority.
# ------------------------------------------------------------------
if r7.get("status") != "PASS":
    raise BoundaryError("R8C13_R7_NOT_PASS")
if r7.get("plan_artifact_sha256") != plan_sha:
    raise BoundaryError("R8C13_R7_PLAN_SHA_DIFFERS")
if r7.get("all_adjacent_dataflows_proven") is not True:
    raise BoundaryError("R8C13_R7_ADJACENT_DATAFLOWS_NOT_ALL_PROVEN")
if r7.get("unresolved_pairs") != []:
    raise BoundaryError(
        "R8C13_R7_UNRESOLVED_PAIRS_PRESENT:"
        + json.dumps(r7.get("unresolved_pairs"), sort_keys=True)
    )

pair_results = r7.get("pair_results")
if not isinstance(pair_results, dict):
    raise BoundaryError("R8C13_R7_PAIR_RESULTS_MISSING")

for pair in ADJACENT:
    rec = pair_results.get(pair)
    if not isinstance(rec, dict):
        raise BoundaryError(f"R8C13_R7_PAIR_RESULT_MISSING:{pair}")
    if rec.get("proven") is not True:
        raise BoundaryError(f"R8C13_R7_PAIR_NOT_PROVEN:{pair}")
    status = rec.get("status")
    if status not in (
        "PROVEN_DIRECT_LOCAL_VARIABLE_FLOW",
        "PROVEN_ORDERED_CALL_PLUS_EXACT_SCHEMA_HANDOFF",
    ):
        raise BoundaryError(f"R8C13_R7_PAIR_STATUS_NOT_STRONG:{pair}:{status}")

# ------------------------------------------------------------------
# 4. Freeze exact terminal subchain + verified entrypoint inventory.
# ------------------------------------------------------------------
terminal_stage = plan.get("terminal_stage")
if not isinstance(terminal_stage, dict):
    raise BoundaryError("PLAN_TERMINAL_STAGE_MISSING")

entrypoint_inventory = terminal_stage.get("entrypoint_inventory")
if not isinstance(entrypoint_inventory, list) or not entrypoint_inventory:
    raise BoundaryError("PLAN_TERMINAL_ENTRYPOINT_INVENTORY_MISSING")

verified_entrypoints = []
for item in entrypoint_inventory:
    if not isinstance(item, dict):
        raise BoundaryError("TERMINAL_ENTRYPOINT_RECORD_INVALID")
    rel = item.get("path")
    expected = item.get("sha256")
    if not isinstance(rel, str) or not isinstance(expected, str):
        raise BoundaryError("TERMINAL_ENTRYPOINT_RECORD_FIELDS_INVALID")
    path = PROJECT / rel
    if not path.is_file():
        raise BoundaryError(f"TERMINAL_ENTRYPOINT_MISSING:{rel}")
    require_sha(path, expected, f"TERMINAL_ENTRYPOINT:{rel}")
    verified_entrypoints.append({
        "path": rel,
        "sha256": expected,
        "capabilities": item.get("capabilities"),
        "argparse_options": item.get("argparse_options"),
    })

# ------------------------------------------------------------------
# 5. Build content-addressed preexecution authority.
# ------------------------------------------------------------------
search_config = workplan.get("search_config")
if not isinstance(search_config, dict):
    raise BoundaryError("WORKPLAN_SEARCH_CONFIG_MISSING")

closure_constraints = workplan.get("closure_runtime_constraints")
if not isinstance(closure_constraints, dict):
    raise BoundaryError("WORKPLAN_CLOSURE_CONSTRAINTS_MISSING")

core = {
    "contract": CONTRACT,
    "controlled_canary_authority_sha256": controlled_auth_sha,
    "behavioral_closure_authority_sha256": behavioral_closure_sha,
    "candidate_search_only_authority_sha256": candidate_auth_sha,
    "candidate_checkpoint_sha256": candidate_sha,
    "candidate_workplan_sha256": workplan_sha,
    "stagewise_canary_plan_sha256": plan_sha,
    "r8c13_r7_script_sha256": r7_script_sha,
    "r8c13_r7_report_sha256": r7_report_sha,
    "terminal_stage_order": STAGES,
    "adjacent_pair_order": ADJACENT,
    "adjacent_dataflow_evidence": {
        pair: {
            "status": pair_results[pair]["status"],
            "proven": True,
            "direct_local_flow_count": pair_results[pair].get(
                "direct_local_flow_count", 0
            ),
            "exact_schema_handoff_count": pair_results[pair].get(
                "exact_schema_handoff_count", 0
            ),
            "ordered_call_count": pair_results[pair].get(
                "ordered_call_count", 0
            ),
        }
        for pair in ADJACENT
    },
    "terminal_entrypoint_inventory": verified_entrypoints,
    "search_runner": {
        "path": str(SEARCH_RUNNER.relative_to(PROJECT)),
        "sha256": search_runner_sha,
    },
    "native_backup_runner": {
        "path": str(BACKUP_RUNNER.relative_to(PROJECT)),
        "sha256": backup_runner_sha,
    },
    "same_tree_continuation_runner": {
        "path": str(CONTINUATION_RUNNER.relative_to(PROJECT)),
        "sha256": continuation_runner_sha,
    },
    "frozen_search_config": search_config,
    "workplan_closure_constraints": closure_constraints,
    "preexecution_contract": {
        "fresh_tree_required": True,
        "old_wave2_resume_allowed": False,
        "same_tree_state_preservation_required": True,
        "exactly_once_native_backup_required": True,
        "terminal_event_identity_binding_required": True,
        "checkpoint_frozen_within_tree_required": True,
        "post_backup_continuation_required": True,
        "terminal_threshold_change_allowed": False,
        "persistent_candidate_ledger_clear_allowed": False,
        "old_root_reward_transfer_allowed": False,
        "position_in_committed_guard_relaxation_allowed": False,
        "packing_fingerprint_mismatch_gate_relaxation_allowed": False,
        "training_inside_same_tree_allowed": False,
        "replay_commit_before_multi_round_search_complete_allowed": False,
        "promotion_inside_canary_allowed": False,
        "registry_update_allowed": False,
    },
    "terminal_subchain_order_resolved": True,
    "terminal_artifact_handoff_resolved": True,
    "all_adjacent_dataflows_proven": True,
    "ready_for_final_controlled_execution_preflight": True,
    "controlled_native_backup_execution_allowed_yet": False,
    "next": (
        "120F30E_R9F_C3_R8C13_R9_FINAL_CONTROLLED_NATIVE_BACKUP_"
        "EXECUTION_PREFLIGHT"
    ),
}

authority_fingerprint = hashlib.sha256(canonical_bytes(core)).hexdigest()
document = {
    **core,
    "authority_fingerprint": authority_fingerprint,
}

artifact_bytes = canonical_bytes(document)
artifact_sha = hashlib.sha256(artifact_bytes).hexdigest()

outdir = PROJECT / "cache/terminal_subchain_preexecution_authorities"
outdir.mkdir(parents=True, exist_ok=True)
out = outdir / f"{artifact_sha}.json"

if out.exists():
    if out.read_bytes() != artifact_bytes:
        raise BoundaryError(f"AUTHORITY_CONTENT_ADDRESS_COLLISION:{out}")
    created = False
else:
    temp = outdir / f".{artifact_sha}.tmp.{os.getpid()}"
    temp.write_bytes(artifact_bytes)
    if sha256_file(temp) != artifact_sha:
        temp.unlink(missing_ok=True)
        raise BoundaryError("TEMP_AUTHORITY_SHA_DIFFERS")
    os.replace(temp, out)
    created = True

if sha256_file(out) != artifact_sha:
    raise BoundaryError("FINAL_AUTHORITY_SHA_DIFFERS")
if load_json(out) != document:
    raise BoundaryError("AUTHORITY_ROUNDTRIP_DIFFERS")

classification = (
    "EXACT_TERMINAL_SUBCHAIN_PREEXECUTION_AUTHORITY_FROZEN_"
    "ALL_ADJACENT_DATAFLOWS_AND_HANDOFFS_BOUND_READY_FOR_"
    "FINAL_CONTROLLED_NATIVE_BACKUP_EXECUTION_PREFLIGHT"
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R8",
    "status": "PASS",
    "classification": classification,
    "authority_contract": CONTRACT,
    "authority_fingerprint": authority_fingerprint,
    "authority_artifact_sha256": artifact_sha,
    "authority_path": str(out),
    "authority_created": created,
    "r8c13_r7_report_sha256": r7_report_sha,
    "terminal_subchain_order_resolved": True,
    "terminal_artifact_handoff_resolved": True,
    "all_adjacent_dataflows_proven": True,
    "ready_for_final_controlled_execution_preflight": True,
    "controlled_native_backup_execution_allowed_yet": False,
    "source_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": created,
    "gpu_used": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": core["next"],
}
REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"AUTHORITY_CONTRACT={CONTRACT}",
        f"AUTHORITY_FINGERPRINT={authority_fingerprint}",
        f"AUTHORITY_ARTIFACT_SHA256={artifact_sha}",
        f"AUTHORITY={out}",
        f"AUTHORITY_CREATED={'true' if created else 'false'}",
        f"R8C13_R7_REPORT_SHA256={r7_report_sha}",
        "TERMINAL_SUBCHAIN_ORDER_RESOLVED=true",
        "TERMINAL_ARTIFACT_HANDOFF_RESOLVED=true",
        "ALL_ADJACENT_DATAFLOWS_PROVEN=true",
        "READY_FOR_FINAL_CONTROLLED_EXECUTION_PREFLIGHT=true",
        "CONTROLLED_NATIVE_BACKUP_EXECUTION_ALLOWED_YET=false",
        f"CANDIDATE_CHECKPOINT_SHA256={candidate_sha}",
        f"CONTROLLED_CANARY_AUTHORITY_SHA256={controlled_auth_sha}",
        f"BEHAVIORAL_CLOSURE_AUTHORITY_SHA256={behavioral_closure_sha}",
        f"CANDIDATE_SEARCH_ONLY_AUTHORITY_SHA256={candidate_auth_sha}",
        f"WORKPLAN_SHA256={workplan_sha}",
        f"CANARY_PLAN_SHA256={plan_sha}",
        "SOURCE_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        f"CACHE_MODIFIED={'true' if created else 'false'}",
        "GPU_USED=false",
        "MCTS_USED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        f"NEXT={core['next']}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R8 FAILURE ====="
  tail -180 "$LOG"
  fail "$rc" "TERMINAL_SUBCHAIN_PREEXECUTION_AUTHORITY_FREEZE_FAILED"
fi

grep -E \
'^(CLASSIFICATION|AUTHORITY_CONTRACT|AUTHORITY_FINGERPRINT|AUTHORITY_ARTIFACT_SHA256|AUTHORITY|AUTHORITY_CREATED|R8C13_R7_REPORT_SHA256|TERMINAL_SUBCHAIN_ORDER_RESOLVED|TERMINAL_ARTIFACT_HANDOFF_RESOLVED|ALL_ADJACENT_DATAFLOWS_PROVEN|READY_FOR_FINAL_CONTROLLED_EXECUTION_PREFLIGHT|CONTROLLED_NATIVE_BACKUP_EXECUTION_ALLOWED_YET|CANDIDATE_CHECKPOINT_SHA256|CONTROLLED_CANARY_AUTHORITY_SHA256|BEHAVIORAL_CLOSURE_AUTHORITY_SHA256|CANDIDATE_SEARCH_ONLY_AUTHORITY_SHA256|WORKPLAN_SHA256|CANARY_PLAN_SHA256|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
