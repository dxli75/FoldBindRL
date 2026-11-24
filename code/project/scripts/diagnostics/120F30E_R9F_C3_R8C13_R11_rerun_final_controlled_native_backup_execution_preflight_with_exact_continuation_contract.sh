#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R11"
TMP_ROOT="/tmp/a_x"

R9_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R9_final_controlled_execution_preflight.json"
R10_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R10_continuation_cli_contract.json"

R10_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R10_audit_blocking_continuation_cli_contract.sh"
R10_SCRIPT_SHA="8654d760253cfe7c119ffc77fcaa0ecf19906d78b277250a39a4b1a1f533aa52"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

CONTROLLED_AUTH_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
CONTROLLED_AUTH="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${CONTROLLED_AUTH_SHA}.json"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/${CANDIDATE_SHA}.pt"

ACTIVE_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
ACTIVE="$PROJECT/checkpoints/mcts_policy_value/${ACTIVE_SHA}.pt"

REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"

SEARCH_RUNNER_SHA="c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"
SEARCH_RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"

BACKUP_RUNNER_SHA="cfd584284b0c74626507713f4cab34ce12f9bf74764e53885549ec98f4142aa8"
BACKUP_RUNNER="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

CONTINUATION_RUNNER_SHA="6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2"
CONTINUATION_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

ESMFOLD_BIN="/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold"
DSSP_BIN="/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp"
BOLTZ_PYTHON="/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python"
BOLTZ_BIN="/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/boltz"
BOLTZ_CACHE="/public/ldx/x_proj/FoldBindRL/cache/boltz2"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"

REPORT="${TMP_ROOT}/${STAGE}_final_preflight_exact_continuation.json"
DETAILS="${TMP_ROOT}/${STAGE}_final_preflight_exact_continuation.txt"
LOG="${TMP_ROOT}/${STAGE}_final_preflight_exact_continuation.log"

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
  "$R9_REPORT" \
  "$R10_REPORT" \
  "$R10_SCRIPT" \
  "$PREEXEC_AUTH" \
  "$CONTROLLED_AUTH" \
  "$PLAN" \
  "$CANDIDATE" \
  "$ACTIVE" \
  "$REGISTRY" \
  "$SEARCH_RUNNER" \
  "$BACKUP_RUNNER" \
  "$CONTINUATION_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "MAIN_PYTHON_NOT_EXECUTABLE"
[ -x "$ESMFOLD_BIN" ] || fail 120 "ESMFOLD_BIN_NOT_EXECUTABLE"
[ -x "$DSSP_BIN" ] || fail 120 "DSSP_BIN_NOT_EXECUTABLE"
[ -x "$BOLTZ_PYTHON" ] || fail 120 "BOLTZ_PYTHON_NOT_EXECUTABLE"
[ -x "$BOLTZ_BIN" ] || fail 120 "BOLTZ_BIN_NOT_EXECUTABLE"
[ -d "$BOLTZ_CACHE" ] || fail 120 "BOLTZ_CACHE_MISSING"
[ -d "$SCAFFOLD_ROOT" ] || fail 120 "SCAFFOLD_ROOT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R9_REPORT" "$R10_REPORT" "$R10_SCRIPT" "$R10_SCRIPT_SHA" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$CONTROLLED_AUTH" "$CONTROLLED_AUTH_SHA" \
  "$PLAN" "$PLAN_SHA" \
  "$CANDIDATE" "$CANDIDATE_SHA" \
  "$ACTIVE" "$ACTIVE_SHA" \
  "$REGISTRY" "$REGISTRY_SHA" \
  "$SEARCH_RUNNER" "$SEARCH_RUNNER_SHA" \
  "$BACKUP_RUNNER" "$BACKUP_RUNNER_SHA" \
  "$CONTINUATION_RUNNER" "$CONTINUATION_RUNNER_SHA" \
  "$ESMFOLD_BIN" "$DSSP_BIN" "$BOLTZ_PYTHON" "$BOLTZ_BIN" \
  "$BOLTZ_CACHE" "$SCAFFOLD_ROOT" \
  "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r9_report_s, r10_report_s, r10_script_s, r10_script_sha,
    preexec_s, preexec_sha,
    controlled_s, controlled_sha,
    plan_s, plan_sha,
    candidate_s, candidate_sha,
    active_s, active_sha,
    registry_s, registry_sha,
    search_runner_s, search_runner_sha,
    backup_runner_s, backup_runner_sha,
    continuation_runner_s, continuation_runner_sha,
    esmfold_s, dssp_s, boltz_python_s, boltz_s,
    boltz_cache_s, scaffold_root_s,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R9_REPORT = Path(r9_report_s).resolve()
R10_REPORT = Path(r10_report_s).resolve()
R10_SCRIPT = Path(r10_script_s).resolve()
PREEXEC = Path(preexec_s).resolve()
CONTROLLED = Path(controlled_s).resolve()
PLAN = Path(plan_s).resolve()
CANDIDATE = Path(candidate_s).resolve()
ACTIVE = Path(active_s).resolve()
REGISTRY = Path(registry_s).resolve()
SEARCH_RUNNER = Path(search_runner_s).resolve()
BACKUP_RUNNER = Path(backup_runner_s).resolve()
CONTINUATION_RUNNER = Path(continuation_runner_s).resolve()
ESMFOLD = Path(esmfold_s).resolve()
DSSP = Path(dssp_s).resolve()
BOLTZ_PYTHON = Path(boltz_python_s).resolve()
BOLTZ = Path(boltz_s).resolve()
BOLTZ_CACHE = Path(boltz_cache_s).resolve()
SCAFFOLD_ROOT = Path(scaffold_root_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()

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
# 1. Exact identity checks.
# ------------------------------------------------------------------
for path, expected, label in (
    (R10_SCRIPT, r10_script_sha, "R10_SCRIPT"),
    (PREEXEC, preexec_sha, "PREEXEC_AUTHORITY"),
    (CONTROLLED, controlled_sha, "CONTROLLED_AUTHORITY"),
    (PLAN, plan_sha, "CANARY_PLAN"),
    (CANDIDATE, candidate_sha, "CANDIDATE_CHECKPOINT"),
    (ACTIVE, active_sha, "ACTIVE_CHECKPOINT"),
    (REGISTRY, registry_sha, "ACTIVE_REGISTRY"),
    (SEARCH_RUNNER, search_runner_sha, "SEARCH_RUNNER"),
    (BACKUP_RUNNER, backup_runner_sha, "BACKUP_RUNNER"),
    (CONTINUATION_RUNNER, continuation_runner_sha, "CONTINUATION_RUNNER"),
):
    require_sha(path, expected, label)

r9 = load_json(R9_REPORT)
r10 = load_json(R10_REPORT)
preexec = load_json(PREEXEC)
controlled = load_json(CONTROLLED)
plan = load_json(PLAN)
registry = load_json(REGISTRY)

# ------------------------------------------------------------------
# 2. Reconcile R9 false negative with exact R10 continuation authority.
# ------------------------------------------------------------------
if r9.get("status") != "PASS":
    raise BoundaryError("R9_REPORT_NOT_PASS")
if r9.get("failed_checks") != ["continuation_cli_ready"]:
    raise BoundaryError(
        "R9_FAILED_CHECKS_DIFFER:"
        + json.dumps(r9.get("failed_checks"), sort_keys=True)
    )
if r9.get("execution_preflight_passed") is not False:
    raise BoundaryError("R9_PREFLIGHT_UNEXPECTEDLY_TRUE")

if r10.get("status") != "PASS":
    raise BoundaryError("R10_REPORT_NOT_PASS")
if r10.get("continuation_contract_ready") is not True:
    raise BoundaryError("R10_CONTINUATION_CONTRACT_NOT_READY")
for key in (
    "cli_continuation_surface",
    "core_continuation_surface",
    "snapshot_restore_surface",
    "resumable_search_surface",
    "checkpoint_binding_surface",
    "workplan_binding_surface",
    "mismatch_guard_present",
):
    # exact contract may rely on several surfaces; all were true in the
    # authoritative R10 result and must remain so for this preflight.
    if r10.get(key) is not True:
        raise BoundaryError(f"R10_REQUIRED_TRUE_DIFFERS:{key}")

# ------------------------------------------------------------------
# 3. Frozen authority contracts.
# ------------------------------------------------------------------
if preexec.get("contract") != "exact-terminal-subchain-preexecution-authority-v1":
    raise BoundaryError("PREEXEC_CONTRACT_DIFFERS")
for key in (
    "terminal_subchain_order_resolved",
    "terminal_artifact_handoff_resolved",
    "all_adjacent_dataflows_proven",
    "ready_for_final_controlled_execution_preflight",
):
    if preexec.get(key) is not True:
        raise BoundaryError(f"PREEXEC_REQUIRED_TRUE_DIFFERS:{key}")
if preexec.get("controlled_native_backup_execution_allowed_yet") is not False:
    raise BoundaryError("PREEXEC_EXECUTION_ALREADY_ALLOWED")
if preexec.get("candidate_checkpoint_sha256") != candidate_sha:
    raise BoundaryError("PREEXEC_CANDIDATE_DIFFERS")
if preexec.get("controlled_canary_authority_sha256") != controlled_sha:
    raise BoundaryError("PREEXEC_CONTROLLED_AUTHORITY_DIFFERS")
if preexec.get("stagewise_canary_plan_sha256") != plan_sha:
    raise BoundaryError("PREEXEC_PLAN_DIFFERS")

if controlled.get("authority_contract") != "controlled-multi-round-native-backup-canary-v1":
    raise BoundaryError("CONTROLLED_AUTHORITY_CONTRACT_DIFFERS")
runtime = controlled.get("runtime_constraints")
if not isinstance(runtime, dict):
    raise BoundaryError("CONTROLLED_RUNTIME_CONSTRAINTS_MISSING")
for key in (
    "same_tree_state_preservation",
    "exactly_once_native_backup_commit",
    "terminal_event_identity_binding",
    "checkpoint_frozen_continuation",
    "post_backup_continuation_to_next_round",
):
    if runtime.get(key) is not True:
        raise BoundaryError(f"CONTROLLED_RUNTIME_REQUIRED_TRUE_DIFFERS:{key}")
for key in (
    "training_enabled",
    "promotion_enabled",
    "production_mcts_eligible",
    "production_rl_training_eligible",
):
    if runtime.get(key) is not False:
        raise BoundaryError(f"CONTROLLED_RUNTIME_REQUIRED_FALSE_DIFFERS:{key}")

if plan.get("execution_allowed_yet") is not False:
    raise BoundaryError("PLAN_EXECUTION_ALREADY_ALLOWED")
if plan.get("fresh_tree_required") is not True:
    raise BoundaryError("PLAN_FRESH_TREE_REQUIRED_DIFFERS")
if plan.get("old_wave2_resume_allowed") is not False:
    raise BoundaryError("PLAN_OLD_WAVE2_RESUME_ALLOWED")

if contains_scalar(registry, candidate_sha):
    raise BoundaryError("CANDIDATE_ALREADY_ACTIVE_IN_REGISTRY")
if not contains_scalar(registry, active_sha):
    raise BoundaryError("ACTIVE_GEN3_REFERENCE_MISSING")

# ------------------------------------------------------------------
# 4. External dependencies remain ready.
# ------------------------------------------------------------------
dependency_status = {
    "esmfold": ESMFOLD.is_file(),
    "dssp": DSSP.is_file(),
    "boltz_python": BOLTZ_PYTHON.is_file(),
    "boltz": BOLTZ.is_file(),
    "boltz_cache": BOLTZ_CACHE.is_dir(),
    "scaffold_root": SCAFFOLD_ROOT.is_dir(),
}
if not all(dependency_status.values()):
    raise BoundaryError(
        "EXTERNAL_DEPENDENCY_NOT_READY:"
        + json.dumps(dependency_status, sort_keys=True)
    )

# ------------------------------------------------------------------
# 5. Merge R9 passed checks + R10 exact continuation contract.
# ------------------------------------------------------------------
r9_checks = r9.get("preflight_checks")
if not isinstance(r9_checks, dict):
    raise BoundaryError("R9_PREFLIGHT_CHECKS_MISSING")

merged_checks = dict(r9_checks)
merged_checks["continuation_cli_ready"] = True
merged_checks["continuation_contract_exact_r10"] = True

required = [
    "preexecution_authority_exact",
    "controlled_canary_authority_exact",
    "candidate_checkpoint_exact",
    "candidate_not_active",
    "active_checkpoint_unchanged",
    "terminal_order_frozen",
    "terminal_handoff_frozen",
    "all_adjacent_dataflows_proven",
    "external_dependencies_ready",
    "all_terminal_roles_represented",
    "terminal_cli_surface_available",
    "search_cli_ready",
    "backup_cli_ready",
    "continuation_cli_ready",
    "continuation_contract_exact_r10",
    "fresh_tree_required",
    "old_wave2_resume_forbidden",
    "same_tree_continuation_required",
    "exactly_once_backup_required",
    "checkpoint_frozen",
    "training_forbidden",
    "promotion_forbidden",
]

failed = [
    key for key in required
    if merged_checks.get(key) is not True
]

if failed:
    raise BoundaryError(
        "MERGED_PREFLIGHT_FAILED:"
        + json.dumps(failed, sort_keys=True)
    )

classification = (
    "FINAL_CONTROLLED_NATIVE_BACKUP_EXECUTION_PREFLIGHT_PASS_WITH_"
    "EXACT_R10_CONTINUATION_RUNTIME_CONTRACT_READY_TO_BUILD_FIRST_"
    "REAL_CONTROLLED_MULTI_ROUND_EXECUTION_SCRIPT"
)

next_stage = (
    "120F30E_R9F_C3_R8C13_R12_BUILD_FIRST_REAL_CONTROLLED_MULTI_ROUND_"
    "NATIVE_BACKUP_EXECUTION_SCRIPT"
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R11",
    "status": "PASS",
    "classification": classification,
    "r9_report_sha256": sha256_file(R9_REPORT),
    "r10_report_sha256": sha256_file(R10_REPORT),
    "r10_script_sha256": r10_script_sha,
    "preexecution_authority_sha256": preexec_sha,
    "controlled_canary_authority_sha256": controlled_sha,
    "canary_plan_sha256": plan_sha,
    "candidate_checkpoint_sha256": candidate_sha,
    "active_checkpoint_sha256": active_sha,
    "dependency_status": dependency_status,
    "merged_preflight_checks": merged_checks,
    "failed_checks": failed,
    "execution_preflight_passed": True,
    "controlled_native_backup_execution_allowed_yet": False,
    "source_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": next_stage,
}
REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"R9_REPORT_SHA256={sha256_file(R9_REPORT)}",
        f"R10_REPORT_SHA256={sha256_file(R10_REPORT)}",
        f"R10_SCRIPT_SHA256={r10_script_sha}",
        f"PREEXECUTION_AUTHORITY_SHA256={preexec_sha}",
        f"CONTROLLED_CANARY_AUTHORITY_SHA256={controlled_sha}",
        f"CANARY_PLAN_SHA256={plan_sha}",
        f"CANDIDATE_CHECKPOINT_SHA256={candidate_sha}",
        f"ACTIVE_CHECKPOINT_SHA256={active_sha}",
        "R9_ORIGINAL_FAILED_CHECKS=[\"continuation_cli_ready\"]",
        "R10_CONTINUATION_CONTRACT_READY=true",
        "R10_CLI_CONTINUATION_SURFACE=true",
        "R10_CORE_CONTINUATION_SURFACE=true",
        "R10_SNAPSHOT_RESTORE_SURFACE=true",
        "R10_RESUMABLE_SEARCH_SURFACE=true",
        "R10_CHECKPOINT_BINDING_SURFACE=true",
        "R10_WORKPLAN_BINDING_SURFACE=true",
        "R10_MISMATCH_GUARD_PRESENT=true",
        "EXTERNAL_DEPENDENCIES_READY=true",
        "FRESH_TREE_REQUIRED=true",
        "OLD_WAVE2_RESUME_FORBIDDEN=true",
        "SAME_TREE_CONTINUATION_REQUIRED=true",
        "EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED=true",
        "CHECKPOINT_FROZEN=true",
        "TRAINING_FORBIDDEN=true",
        "PROMOTION_FORBIDDEN=true",
        "FAILED_CHECKS=[]",
        "EXECUTION_PREFLIGHT_PASSED=true",
        "CONTROLLED_NATIVE_BACKUP_EXECUTION_ALLOWED_YET=false",
        "SOURCE_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "CACHE_MODIFIED=false",
        "GPU_USED=false",
        "MCTS_USED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R11 FAILURE ====="
  tail -180 "$LOG"
  fail "$rc" "FINAL_PREFLIGHT_WITH_EXACT_CONTINUATION_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R9_REPORT_SHA256|R10_REPORT_SHA256|R10_SCRIPT_SHA256|PREEXECUTION_AUTHORITY_SHA256|CONTROLLED_CANARY_AUTHORITY_SHA256|CANARY_PLAN_SHA256|CANDIDATE_CHECKPOINT_SHA256|ACTIVE_CHECKPOINT_SHA256|R9_ORIGINAL_FAILED_CHECKS|R10_CONTINUATION_CONTRACT_READY|R10_CLI_CONTINUATION_SURFACE|R10_CORE_CONTINUATION_SURFACE|R10_SNAPSHOT_RESTORE_SURFACE|R10_RESUMABLE_SEARCH_SURFACE|R10_CHECKPOINT_BINDING_SURFACE|R10_WORKPLAN_BINDING_SURFACE|R10_MISMATCH_GUARD_PRESENT|EXTERNAL_DEPENDENCIES_READY|FRESH_TREE_REQUIRED|OLD_WAVE2_RESUME_FORBIDDEN|SAME_TREE_CONTINUATION_REQUIRED|EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED|CHECKPOINT_FROZEN|TRAINING_FORBIDDEN|PROMOTION_FORBIDDEN|FAILED_CHECKS|EXECUTION_PREFLIGHT_PASSED|CONTROLLED_NATIVE_BACKUP_EXECUTION_ALLOWED_YET|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
