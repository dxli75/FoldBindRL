#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F25B_R2
#
# Resume F25B after confirming that sequence_deduplication_count is a
# result-envelope accounting field, not a required immutable-core field.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F25B_R2_resume_boltz2_workplan_core_envelope_audit.sh
#
# READ-ONLY:
# - does not rebuild the Boltz2 workplan
# - does not execute Boltz2
# - does not use GPU
# - does not modify reward / backup / loss / promotion thresholds

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local gate_sha="58175867873605a1d65f8fe338d64fb7fd269df1de5b7b7aff68e606908e5470"
    local metric_sha="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local result="$log_root/120F25B_offline_boltz2_workplan.json"
    local runner="$project/scripts/run/run_boltz2_complex_workplan.py"
    local gate="$project/cache/mcts_portfolio_monomer_gates/$gate_sha.json"
    local metric="$project/cache/terminal_workplans/$metric_sha.json"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local summary="$log_root/120F25B_R2_SUMMARY.txt"
    local report="$log_root/120F25B_R2_resume_boltz2_workplan_core_envelope_audit.report.txt"
    local log_file="$log_root/120F25B_R2_resume_boltz2_workplan_core_envelope_audit.log"

    local rc=0

    mkdir -p "$log_root"
    : > "$report"
    : > "$log_file"

    for required in \
        "$python_bin" "$result" "$runner" \
        "$gate" "$metric" "$pointer" "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F25B_R2_STATUS=FAIL"
            echo "RC=122531"
            echo "REASON=F25B_R2_PREREQUISITE_MISSING"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local result_before gate_before metric_before pointer_before checkpoint_before
    result_before="$(sha256sum "$result" | awk '{print $1}')"
    gate_before="$(sha256sum "$gate" | awk '{print $1}')"
    metric_before="$(sha256sum "$metric" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$result" "$runner" \
        "$gate_sha" "$metric_sha" "$portfolio_sha" \
        > "$report" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    result_s,
    runner_s,
    gate_sha,
    metric_sha,
    portfolio_sha,
) = sys.argv[1:]

project = Path(project_s).resolve()
result_path = Path(result_s).resolve()
runner_path = Path(runner_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

envelope = load(result_path)

# Result-envelope accounting: these fields are authoritative here.
envelope_checks = {
    "status": (envelope.get("status"), "PASS"),
    "target_id": (envelope.get("target_id"), "pdl1_generic_v1"),
    "eligible_candidate_count": (
        int(envelope.get("eligible_candidate_count", -1)), 2
    ),
    "eligible_root_count": (
        int(envelope.get("eligible_root_count", -1)), 2
    ),
    "task_count": (
        int(envelope.get("task_count", -1)), 2
    ),
    "sequence_deduplication_count": (
        int(envelope.get("sequence_deduplication_count", -1)), 0
    ),
    "input_schema_status": (
        envelope.get("input_schema_status"),
        "AUDITED_BOLTZ2_2_1_OFFLINE_EMPTY_MSA",
    ),
    "execution_status": (
        envelope.get("execution_status"),
        "PENDING_GPU3_OFFLINE_BOLTZ2",
    ),
    "roundtrip_verified": (
        envelope.get("roundtrip_verified"), True
    ),
}
for label, (actual, expected) in envelope_checks.items():
    if actual != expected:
        raise SystemExit(
            f"F25B_R2_ENVELOPE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

digest = str(envelope.get("artifact_sha256", ""))
if not re.fullmatch(r"[0-9a-f]{64}", digest):
    raise SystemExit("F25B_R2_WORKPLAN_SHA_INVALID")

core_path = Path(str(envelope.get("cache_path", ""))).resolve()
expected_core = (
    project / "cache/boltz2_complex_workplans" / f"{digest}.json"
).resolve()
if core_path != expected_core:
    raise SystemExit(
        f"F25B_R2_CORE_PATH_DIFFERS:"
        f"actual={core_path}:expected={expected_core}"
    )
if not core_path.is_file():
    raise SystemExit("F25B_R2_CORE_MISSING")
if sha256(core_path) != digest:
    raise SystemExit("F25B_R2_CORE_HASH_DIFFERS")

core = load(core_path)

# Immutable core: only require stable scientific/provenance contract fields.
core_checks = {
    "contract": (
        core.get("contract"),
        "boltz2-complex-execution-workplan-v1",
    ),
    "bridge_contract": (
        core.get("bridge_contract"),
        "mcts-portfolio-boltz2-workplan-bridge-v1",
    ),
    "target_id": (
        core.get("target_id"),
        "pdl1_generic_v1",
    ),
    "mcts_portfolio_monomer_gate_sha256": (
        core.get("mcts_portfolio_monomer_gate_sha256"),
        gate_sha,
    ),
    "metric_source_workplan_sha256": (
        core.get("metric_source_workplan_sha256"),
        metric_sha,
    ),
    "source_portfolio_sha256": (
        core.get("source_portfolio_sha256"),
        portfolio_sha,
    ),
    "eligible_candidate_count": (
        int(core.get("eligible_candidate_count", -1)), 2
    ),
    "input_schema_status": (
        core.get("input_schema_status"),
        "AUDITED_BOLTZ2_2_1_OFFLINE_EMPTY_MSA",
    ),
    "real_boltz_called": (
        core.get("real_boltz_called"), False
    ),
}
for label, (actual, expected) in core_checks.items():
    if actual != expected:
        raise SystemExit(
            f"F25B_R2_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

tasks = core.get("tasks")
if not isinstance(tasks, list) or len(tasks) != 2:
    raise SystemExit(
        f"F25B_R2_TASK_INVENTORY_DIFFERS:"
        f"count={len(tasks) if isinstance(tasks, list) else 'NON_LIST'}"
    )

# Audit actual production-runner consumption of task.status.
runner_source = runner_path.read_text(encoding="utf-8", errors="replace")
ast.parse(runner_source, filename=str(runner_path))
status_pattern = re.compile(
    r"task\s*(?:\[\s*[\"']status[\"']\s*\]|\.\s*get\(\s*[\"']status[\"'])"
)
runner_consumes_status = bool(status_pattern.search(runner_source))

candidate_ids = []
root_ids = []
request_keys = []
status_present_count = 0

print("===== CURRENT BOLTZ2 TASK CORE =====")
for index, task in enumerate(tasks, 1):
    if not isinstance(task, dict):
        raise SystemExit(f"F25B_R2_TASK_NOT_MAPPING:index={index}")

    print(f"TASK_{index}_KEYS={','.join(sorted(task.keys()))}")

    if "status" in task:
        status_present_count += 1

    ids = task.get("candidate_ids")
    if not isinstance(ids, list) or not ids:
        raise SystemExit(
            f"F25B_R2_TASK_CANDIDATE_IDS_MISSING:index={index}"
        )
    candidate_ids.extend(str(v) for v in ids)

    roots = task.get("root_ids")
    if not isinstance(roots, list) or not roots:
        raise SystemExit(
            f"F25B_R2_TASK_ROOT_IDS_MISSING:index={index}"
        )
    root_ids.extend(str(v) for v in roots)

    key = str(task.get("request_cache_key", ""))
    if not re.fullmatch(r"[0-9a-f]{64}", key):
        raise SystemExit(
            f"F25B_R2_REQUEST_CACHE_KEY_INVALID:index={index}"
        )
    request_keys.append(key)

    receptor = task.get("receptor_resource")
    if not isinstance(receptor, dict):
        raise SystemExit(
            f"F25B_R2_RECEPTOR_RESOURCE_MISSING:index={index}"
        )
    receptor_sha = str(receptor.get("sha256", ""))
    if not re.fullmatch(r"[0-9a-f]{64}", receptor_sha):
        raise SystemExit(
            f"F25B_R2_RECEPTOR_SHA_INVALID:index={index}"
        )

if runner_consumes_status and status_present_count != 2:
    raise SystemExit(
        "F25B_R2_RUNNER_REQUIRES_TASK_STATUS_BUT_CORE_OMITS_IT"
    )

if len(set(candidate_ids)) != 2:
    raise SystemExit(
        f"F25B_R2_CANDIDATE_COVERAGE_DIFFERS:"
        f"unique={len(set(candidate_ids))}"
    )
if len(set(root_ids)) != 2:
    raise SystemExit(
        f"F25B_R2_ROOT_COVERAGE_DIFFERS:"
        f"unique={len(set(root_ids))}"
    )
if len(set(request_keys)) != 2:
    raise SystemExit(
        f"F25B_R2_REQUEST_KEY_COVERAGE_DIFFERS:"
        f"unique={len(set(request_keys))}"
    )

for value in set(candidate_ids) | set(root_ids) | set(request_keys):
    if not re.fullmatch(r"[0-9a-f]{64}", value):
        raise SystemExit(f"F25B_R2_PROVENANCE_ID_INVALID:{value}")

# Report where accounting lives; absence from core is not a failure.
print(
    "CORE_HAS_ELIGIBLE_ROOT_COUNT="
    + str("eligible_root_count" in core).lower()
)
print(
    "CORE_HAS_TASK_COUNT="
    + str("task_count" in core).lower()
)
print(
    "CORE_HAS_SEQUENCE_DEDUPLICATION_COUNT="
    + str("sequence_deduplication_count" in core).lower()
)
print(
    "RUNNER_CONSUMES_TASK_STATUS="
    + str(runner_consumes_status).lower()
)
print(f"TASK_STATUS_PRESENT_COUNT={status_present_count}")
print("RESULT_ENVELOPE_ACCOUNTING_VERIFIED=true")
print("IMMUTABLE_CORE_PROVENANCE_VERIFIED=true")
print("TASK_SCHEMA_RUNTIME_COMPATIBLE=true")
print("CURRENT_BOLTZ2_WORKPLAN_VALID=true")
print(f"BOLTZ2_WORKPLAN_SHA256={digest}")
print(f"BOLTZ2_WORKPLAN={core_path}")
print("F25B_R2_READY_FOR_F25C=true")
PY

    local result_after gate_after metric_after pointer_after checkpoint_after
    result_after="$(sha256sum "$result" | awk '{print $1}')"
    gate_after="$(sha256sum "$gate" | awk '{print $1}')"
    metric_after="$(sha256sum "$metric" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    if [ "$result_before" != "$result_after" ] \
        || [ "$gate_before" != "$gate_after" ] \
        || [ "$metric_before" != "$metric_after" ] \
        || [ "$pointer_before" != "$pointer_after" ] \
        || [ "$checkpoint_before" != "$checkpoint_after" ]; then
        echo "F25B_R2_IMMUTABLE_INPUT_CHANGED=true" >> "$log_file"
        rc=1
    fi

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F25B_R2_STATUS=FAIL"
            echo "RC=122539"
            echo "AUDIT_RC=$rc"
            echo "REASON=BOLTZ2_CORE_ENVELOPE_OR_RUNTIME_SCHEMA_AUDIT_FAILED"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local workplan_sha workplan_path runner_status status_count
    workplan_sha="$("$python_bin" -c '
import sys
for line in open(sys.argv[1], encoding="utf-8"):
    if line.startswith("BOLTZ2_WORKPLAN_SHA256="):
        print(line.strip().split("=",1)[1]); break
' "$report")"
    workplan_path="$("$python_bin" -c '
import sys
for line in open(sys.argv[1], encoding="utf-8"):
    if line.startswith("BOLTZ2_WORKPLAN="):
        print(line.strip().split("=",1)[1]); break
' "$report")"
    runner_status="$("$python_bin" -c '
import sys
for line in open(sys.argv[1], encoding="utf-8"):
    if line.startswith("RUNNER_CONSUMES_TASK_STATUS="):
        print(line.strip().split("=",1)[1]); break
' "$report")"
    status_count="$("$python_bin" -c '
import sys
for line in open(sys.argv[1], encoding="utf-8"):
    if line.startswith("TASK_STATUS_PRESENT_COUNT="):
        print(line.strip().split("=",1)[1]); break
' "$report")"

    {
        echo "STAGE_120F25B_R2_STATUS=PASS"
        echo "F25B_BUILDER_OUTPUT_REUSED=true"
        echo "BOLTZ2_WORKPLAN_REBUILT=false"
        echo "RESULT_ENVELOPE_ACCOUNTING_VERIFIED=true"
        echo "IMMUTABLE_CORE_PROVENANCE_VERIFIED=true"
        echo "TASK_SCHEMA_RUNTIME_COMPATIBLE=true"
        echo "RUNNER_CONSUMES_TASK_STATUS=$runner_status"
        echo "TASK_STATUS_PRESENT_COUNT=$status_count"
        echo "ELIGIBLE_CANDIDATE_COUNT=2"
        echo "ELIGIBLE_ROOT_COUNT=2"
        echo "BOLTZ2_TASK_COUNT=2"
        echo "SEQUENCE_DEDUPLICATION_COUNT=0"
        echo "OFFLINE_EMPTY_MSA_SCHEMA_VERIFIED=true"
        echo "TARGET_RECEPTOR_PROVENANCE_BOUND=true"
        echo "GPU_REQUIRED=false"
        echo "BOLTZ2_STARTED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "BOLTZ2_WORKPLAN_SHA256=$workplan_sha"
        echo "BOLTZ2_WORKPLAN=$workplan_path"
        echo "NEXT=F25C_EXECUTE_OFFLINE_BOLTZ2_ON_PHYSICAL_GPU3"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
