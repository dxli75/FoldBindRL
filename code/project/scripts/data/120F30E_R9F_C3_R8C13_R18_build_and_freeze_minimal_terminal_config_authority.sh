#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R18"
TMP_ROOT="/tmp/a_x"

R17_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R17_discriminating_terminal_config_authority.json"

R17_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R17_audit_discriminating_terminal_config_fields_and_select_authority.sh"
R17_SCRIPT_SHA="8181eba002d7b527724b9d03a8fe3018a2dd0f3d61a860a0e7af061ac8515edc"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

CONTROLLED_AUTH_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
CONTROLLED_AUTH="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${CONTROLLED_AUTH_SHA}.json"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

WORKPLAN_SHA="11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
WORKPLAN="$PROJECT/cache/search_only_candidate_mcts_workplans/${WORKPLAN_SHA}.json"

CANDIDATE_AUTH_SHA="a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
CANDIDATE_AUTH="$PROJECT/cache/search_only_candidate_authorities/${CANDIDATE_AUTH_SHA}.json"

REPORT="${TMP_ROOT}/${STAGE}_minimal_terminal_config_authority_build.json"
DETAILS="${TMP_ROOT}/${STAGE}_minimal_terminal_config_authority_build.txt"
LOG="${TMP_ROOT}/${STAGE}_minimal_terminal_config_authority_build.log"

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
  "$R17_REPORT" "$R17_SCRIPT" \
  "$PREEXEC_AUTH" "$CONTROLLED_AUTH" "$PLAN" "$WORKPLAN" "$CANDIDATE_AUTH"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R17_REPORT" \
  "$R17_SCRIPT" "$R17_SCRIPT_SHA" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$CONTROLLED_AUTH" "$CONTROLLED_AUTH_SHA" \
  "$PLAN" "$PLAN_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$CANDIDATE_AUTH" "$CANDIDATE_AUTH_SHA" \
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
    r17_report_s,
    r17_script_s, r17_script_sha,
    preexec_s, preexec_sha,
    controlled_s, controlled_sha,
    plan_s, plan_sha,
    workplan_s, workplan_sha,
    candidate_auth_s, candidate_auth_sha,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R17_REPORT = Path(r17_report_s).resolve()
R17_SCRIPT = Path(r17_script_s).resolve()
PREEXEC = Path(preexec_s).resolve()
CONTROLLED = Path(controlled_s).resolve()
PLAN = Path(plan_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
CANDIDATE_AUTH = Path(candidate_auth_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()

CONTRACT = "minimal-terminal-config-authority-v1"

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
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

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
# 1. Exact prerequisite identities.
# ------------------------------------------------------------------
for path, expected, label in (
    (R17_SCRIPT, r17_script_sha, "R17_SCRIPT"),
    (PREEXEC, preexec_sha, "PREEXEC_AUTHORITY"),
    (CONTROLLED, controlled_sha, "CONTROLLED_AUTHORITY"),
    (PLAN, plan_sha, "CANARY_PLAN"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (CANDIDATE_AUTH, candidate_auth_sha, "CANDIDATE_AUTHORITY"),
):
    require_sha(path, expected, label)

r17 = load_json(R17_REPORT)
preexec = load_json(PREEXEC)
controlled = load_json(CONTROLLED)
plan = load_json(PLAN)
workplan = load_json(WORKPLAN)
candidate_auth = load_json(CANDIDATE_AUTH)

r17_report_sha = sha256_file(R17_REPORT)

# ------------------------------------------------------------------
# 2. R17 contract validation.
# ------------------------------------------------------------------
if r17.get("status") != "PASS":
    raise BoundaryError("R17_NOT_PASS")

if r17.get("whole_config_authority_resolved") is not False:
    raise BoundaryError("R17_WHOLE_CONFIG_UNEXPECTEDLY_RESOLVED")

if r17.get("minimal_terminal_config_authority_ready") is not True:
    raise BoundaryError("R17_MINIMAL_TERMINAL_CONFIG_AUTHORITY_NOT_READY")

if r17.get("terminal_unresolved_field_count") != 0:
    raise BoundaryError(
        "R17_TERMINAL_UNRESOLVED_FIELDS_PRESENT:"
        + json.dumps(r17.get("terminal_unresolved_fields"), sort_keys=True)
    )

if r17.get("authority_unresolved_field_count") != 0:
    raise BoundaryError(
        "R17_AUTHORITY_UNRESOLVED_FIELDS_PRESENT:"
        + json.dumps(r17.get("authority_unresolved_fields"), sort_keys=True)
    )

exact_source_keys = r17.get("exact_source_config_keys")
if exact_source_keys != []:
    raise BoundaryError(
        "R17_EXACT_SOURCE_CONFIG_KEYS_NOT_EMPTY:"
        + json.dumps(exact_source_keys, sort_keys=True)
    )

minimal_values = r17.get("minimal_terminal_config_values")
if minimal_values != {}:
    raise BoundaryError(
        "R17_MINIMAL_TERMINAL_CONFIG_VALUES_NOT_EMPTY:"
        + json.dumps(minimal_values, sort_keys=True)
    )

if r17.get("exact_source_config_key_count") != 0:
    raise BoundaryError(
        f"R17_EXACT_SOURCE_CONFIG_KEY_COUNT_DIFFERS:"
        f"{r17.get('exact_source_config_key_count')}"
    )

if r17.get("minimal_terminal_config_field_count", 0) not in (0, None):
    raise BoundaryError(
        f"R17_MINIMAL_FIELD_COUNT_DIFFERS:"
        f"{r17.get('minimal_terminal_config_field_count')}"
    )

# ------------------------------------------------------------------
# 3. Frozen authority prerequisites remain coherent.
# ------------------------------------------------------------------
if preexec.get("contract") != "exact-terminal-subchain-preexecution-authority-v1":
    raise BoundaryError("PREEXEC_CONTRACT_DIFFERS")

for key in (
    "terminal_subchain_order_resolved",
    "terminal_artifact_handoff_resolved",
    "all_adjacent_dataflows_proven",
):
    if preexec.get(key) is not True:
        raise BoundaryError(f"PREEXEC_REQUIRED_TRUE_DIFFERS:{key}")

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

if plan.get("fresh_tree_required") is not True:
    raise BoundaryError("PLAN_FRESH_TREE_REQUIRED_DIFFERS")
if plan.get("old_wave2_resume_allowed") is not False:
    raise BoundaryError("PLAN_OLD_WAVE2_RESUME_ALLOWED")
if plan.get("execution_allowed_yet") is not False:
    raise BoundaryError("PLAN_EXECUTION_ALREADY_ALLOWED")

if candidate_auth.get("search_only") is not True:
    raise BoundaryError("CANDIDATE_AUTHORITY_NOT_SEARCH_ONLY")

# ------------------------------------------------------------------
# 4. Semantics of an empty minimal terminal config.
#
# R17 proves the exact terminal primitive symbols do not read a learning-cycle
# config object directly. This does NOT mean terminal runtime has no parameters.
# It means the future dedicated terminal-only runner must bind all required
# primitive inputs explicitly from frozen authorities/artifacts and MUST NOT
# inherit or parse any whole learning-cycle config implicitly.
# ------------------------------------------------------------------
core = {
    "contract": CONTRACT,
    "r17_report_sha256": r17_report_sha,
    "r17_script_sha256": r17_script_sha,
    "preexecution_authority_sha256": preexec_sha,
    "controlled_canary_authority_sha256": controlled_sha,
    "stagewise_canary_plan_sha256": plan_sha,
    "search_workplan_sha256": workplan_sha,
    "candidate_search_only_authority_sha256": candidate_auth_sha,

    "exact_terminal_primitive_source_count":
        r17.get("exact_primitive_source_count"),
    "exact_terminal_primitive_symbol_count":
        r17.get("exact_primitive_symbol_count"),

    "learning_cycle_config_allowed": False,
    "whole_learning_cycle_config_required": False,
    "implicit_config_inheritance_allowed": False,

    "exact_source_config_key_count": 0,
    "minimal_terminal_config_field_count": 0,
    "minimal_terminal_config_values": {},

    "terminal_runtime_parameter_contract": {
        "all_required_primitive_inputs_must_be_explicit": True,
        "all_static_artifacts_must_be_authority_bound": True,
        "all_dynamic_artifacts_must_be_runtime_producer_bound": True,
        "terminal_thresholds_must_come_from_frozen_terminal_authority_or_explicit_runtime_contract": True,
        "search_config_must_not_be_reused_as_terminal_config": True,
        "training_config_must_not_be_reused_as_terminal_config": True,
        "promotion_config_must_not_be_reused_as_terminal_config": True,
    },

    "dedicated_terminal_only_entrypoint_contract": {
        "required": True,
        "expected_path":
            "scripts/run/run_controlled_terminal_only_evaluation.py",
        "must_not_import_whole_learning_cycle_execution": True,
        "must_not_start_mcts": True,
        "must_not_commit_native_backup": True,
        "must_not_start_replay": True,
        "must_not_start_training": True,
        "must_not_start_promotion": True,
        "must_not_update_registry": True,
        "must_output_terminal_evaluations_artifact": True,
        "must_preserve_frozen_terminal_subchain_order": True,
    },

    "execution_allowed_yet": False,

    "next": (
        "120F30E_R9F_C3_R8C13_R19_AUDIT_EXACT_TERMINAL_PRIMITIVE_"
        "CALL_SIGNATURES_OUTPUT_CONTRACTS_AND_TEST_BOUNDARY_BEFORE_SOURCE_CHANGE"
    ),
}

authority_fingerprint = hashlib.sha256(canonical_bytes(core)).hexdigest()
document = {
    **core,
    "authority_fingerprint": authority_fingerprint,
}

artifact_bytes = canonical_bytes(document)
artifact_sha = hashlib.sha256(artifact_bytes).hexdigest()

outdir = PROJECT / "cache/minimal_terminal_config_authorities"
outdir.mkdir(parents=True, exist_ok=True)
out = outdir / f"{artifact_sha}.json"

if out.exists():
    if out.read_bytes() != artifact_bytes:
        raise BoundaryError(f"AUTHORITY_CONTENT_ADDRESS_COLLISION:{out}")
    created = False
else:
    tmp = outdir / f".{artifact_sha}.tmp.{os.getpid()}"
    tmp.write_bytes(artifact_bytes)

    if sha256_file(tmp) != artifact_sha:
        tmp.unlink(missing_ok=True)
        raise BoundaryError("TEMP_AUTHORITY_SHA_DIFFERS")

    os.replace(tmp, out)
    created = True

if sha256_file(out) != artifact_sha:
    raise BoundaryError("FINAL_AUTHORITY_SHA_DIFFERS")

if load_json(out) != document:
    raise BoundaryError("AUTHORITY_ROUNDTRIP_DIFFERS")

classification = (
    "MINIMAL_TERMINAL_CONFIG_AUTHORITY_FROZEN_EMPTY_BY_EXACT_PRIMITIVE_"
    "SOURCE_SEMANTICS_WHOLE_LEARNING_CYCLE_CONFIG_FORBIDDEN_READY_FOR_"
    "PRE_SOURCE_CHANGE_PRIMITIVE_SIGNATURE_AND_TEST_AUDIT"
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R18",
    "status": "PASS",
    "classification": classification,
    "authority_contract": CONTRACT,
    "authority_fingerprint": authority_fingerprint,
    "authority_artifact_sha256": artifact_sha,
    "authority_path": str(out),
    "authority_created": created,
    "r17_report_sha256": r17_report_sha,
    "learning_cycle_config_allowed": False,
    "whole_learning_cycle_config_required": False,
    "implicit_config_inheritance_allowed": False,
    "exact_source_config_key_count": 0,
    "minimal_terminal_config_field_count": 0,
    "minimal_terminal_config_values": {},
    "dedicated_terminal_only_entrypoint_required": True,
    "execution_allowed_yet": False,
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
        f"R17_REPORT_SHA256={r17_report_sha}",
        "LEARNING_CYCLE_CONFIG_ALLOWED=false",
        "WHOLE_LEARNING_CYCLE_CONFIG_REQUIRED=false",
        "IMPLICIT_CONFIG_INHERITANCE_ALLOWED=false",
        "EXACT_SOURCE_CONFIG_KEY_COUNT=0",
        "MINIMAL_TERMINAL_CONFIG_FIELD_COUNT=0",
        "MINIMAL_TERMINAL_CONFIG_VALUES={}",
        "DEDICATED_TERMINAL_ONLY_ENTRYPOINT_REQUIRED=true",
        "EXPLICIT_PRIMITIVE_INPUT_BINDING_REQUIRED=true",
        "STATIC_ARTIFACT_AUTHORITY_BINDING_REQUIRED=true",
        "DYNAMIC_ARTIFACT_PRODUCER_BINDING_REQUIRED=true",
        "EXECUTION_ALLOWED_YET=false",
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
  echo "===== R8C13_R18 FAILURE ====="
  tail -220 "$LOG"
  fail "$rc" "MINIMAL_TERMINAL_CONFIG_AUTHORITY_FREEZE_FAILED"
fi

grep -E \
'^(CLASSIFICATION|AUTHORITY_CONTRACT|AUTHORITY_FINGERPRINT|AUTHORITY_ARTIFACT_SHA256|AUTHORITY|AUTHORITY_CREATED|R17_REPORT_SHA256|LEARNING_CYCLE_CONFIG_ALLOWED|WHOLE_LEARNING_CYCLE_CONFIG_REQUIRED|IMPLICIT_CONFIG_INHERITANCE_ALLOWED|EXACT_SOURCE_CONFIG_KEY_COUNT|MINIMAL_TERMINAL_CONFIG_FIELD_COUNT|MINIMAL_TERMINAL_CONFIG_VALUES|DEDICATED_TERMINAL_ONLY_ENTRYPOINT_REQUIRED|EXPLICIT_PRIMITIVE_INPUT_BINDING_REQUIRED|STATIC_ARTIFACT_AUTHORITY_BINDING_REQUIRED|DYNAMIC_ARTIFACT_PRODUCER_BINDING_REQUIRED|EXECUTION_ALLOWED_YET|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
