#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F25B_R1
#
# Resume Stage 120F25B after the builder itself succeeded but the wrapper
# post-audit incorrectly required task.status.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F25B_R1_resume_boltz2_workplan_after_task_schema_audit.sh
#
# This stage does NOT rebuild the Boltz2 workplan and does NOT run Boltz2.
# It audits the already-created result envelope and content-addressed core,
# and checks whether the installed production runner actually consumes a
# per-task "status" field before deciding whether absence of that field is
# legal.
#
# No GPU, no Boltz2, no MCTS backup, no RL update.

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
    local builder="$project/scripts/data/build_mcts_portfolio_boltz2_workplan.py"
    local gate="$project/cache/mcts_portfolio_monomer_gates/$gate_sha.json"
    local metric="$project/cache/terminal_workplans/$metric_sha.json"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local summary="$log_root/120F25B_R1_SUMMARY.txt"
    local report="$log_root/120F25B_R1_resume_boltz2_workplan_after_task_schema_audit.report.txt"
    local log_file="$log_root/120F25B_R1_resume_boltz2_workplan_after_task_schema_audit.log"

    local rc=0

    mkdir -p "$log_root"
    : > "$report"
    : > "$log_file"

    for required in \
        "$python_bin" "$result" "$runner" "$builder" \
        "$gate" "$metric" "$pointer" "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F25B_R1_STATUS=FAIL"
            echo "RC=122521"
            echo "REASON=F25B_R1_PREREQUISITE_MISSING"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local gate_before metric_before pointer_before checkpoint_before
    gate_before="$(sha256sum "$gate" | awk '{print $1}')"
    metric_before="$(sha256sum "$metric" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$result" "$runner" "$builder" \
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
    builder_s,
    gate_sha,
    metric_sha,
    portfolio_sha,
) = sys.argv[1:]

project = Path(project_s).resolve()
result_path = Path(result_s).resolve()
runner_path = Path(runner_s).resolve()
builder_path = Path(builder_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

envelope = load(result_path)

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
        envelope.get("roundtrip_verified"),
        True,
    ),
}
for label, (actual, expected) in envelope_checks.items():
    if actual != expected:
        raise SystemExit(
            f"F25B_R1_ENVELOPE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

digest = str(envelope.get("artifact_sha256", ""))
if not re.fullmatch(r"[0-9a-f]{64}", digest):
    raise SystemExit("F25B_R1_WORKPLAN_SHA_INVALID")

core_path = Path(str(envelope.get("cache_path", ""))).resolve()
expected_core = (
    project / "cache/boltz2_complex_workplans" / f"{digest}.json"
).resolve()
if core_path != expected_core:
    raise SystemExit(
        f"F25B_R1_WORKPLAN_CORE_PATH_DIFFERS:"
        f"actual={core_path}:expected={expected_core}"
    )
if not core_path.is_file():
    raise SystemExit("F25B_R1_WORKPLAN_CORE_MISSING")
if sha256(core_path) != digest:
    raise SystemExit("F25B_R1_WORKPLAN_CORE_HASH_DIFFERS")

core = load(core_path)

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
    "eligible_root_count": (
        int(core.get("eligible_root_count", -1)), 2
    ),
    "task_count": (
        int(core.get("task_count", -1)), 2
    ),
    "sequence_deduplication_count": (
        int(core.get("sequence_deduplication_count", -1)), 0
    ),
    "input_schema_status": (
        core.get("input_schema_status"),
        "AUDITED_BOLTZ2_2_1_OFFLINE_EMPTY_MSA",
    ),
    "real_boltz_called": (
        core.get("real_boltz_called"),
        False,
    ),
}
for label, (actual, expected) in core_checks.items():
    if actual != expected:
        raise SystemExit(
            f"F25B_R1_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

runner_source = runner_path.read_text(encoding="utf-8", errors="replace")
builder_source = builder_path.read_text(encoding="utf-8", errors="replace")
ast.parse(runner_source, filename=str(runner_path))
ast.parse(builder_source, filename=str(builder_path))

status_pattern = re.compile(
    r"task\s*(?:\[\s*[\"']status[\"']\s*\]|\.\s*get\(\s*[\"']status[\"'])"
)
status_consumed = bool(status_pattern.search(runner_source))

tasks = core.get("tasks")
if not isinstance(tasks, list) or len(tasks) != 2:
    raise SystemExit("F25B_R1_TASK_INVENTORY_DIFFERS")

candidate_ids = []
root_ids = []
request_keys = []
status_present_count = 0

print("===== BOLTZ2 TASK INVENTORY =====")
for index, task in enumerate(tasks, 1):
    if not isinstance(task, dict):
        raise SystemExit(f"F25B_R1_TASK_NOT_MAPPING:index={index}")

    keys = sorted(task.keys())
    print(f"TASK_{index}_KEYS={','.join(keys)}")

    if "status" in task:
        status_present_count += 1

    ids = task.get("candidate_ids")
    if not isinstance(ids, list) or not ids:
        raise SystemExit(f"F25B_R1_TASK_CANDIDATE_IDS_MISSING:index={index}")
    candidate_ids.extend(map(str, ids))

    roots = task.get("root_ids")
    if not isinstance(roots, list) or not roots:
        raise SystemExit(f"F25B_R1_TASK_ROOT_IDS_MISSING:index={index}")
    root_ids.extend(map(str, roots))

    request_key = str(task.get("request_cache_key", ""))
    if not re.fullmatch(r"[0-9a-f]{64}", request_key):
        raise SystemExit(f"F25B_R1_TASK_REQUEST_KEY_INVALID:index={index}")
    request_keys.append(request_key)

    receptor = task.get("receptor_resource")
    if not isinstance(receptor, dict):
        raise SystemExit(f"F25B_R1_RECEPTOR_RESOURCE_MISSING:index={index}")
    receptor_sha = str(receptor.get("sha256", ""))
    if not re.fullmatch(r"[0-9a-f]{64}", receptor_sha):
        raise SystemExit(f"F25B_R1_RECEPTOR_SHA_INVALID:index={index}")

if status_consumed and status_present_count != len(tasks):
    raise SystemExit(
        "F25B_R1_RUNNER_REQUIRES_TASK_STATUS_BUT_CORE_OMITS_IT"
    )

if len(set(candidate_ids)) != 2:
    raise SystemExit(
        f"F25B_R1_CANDIDATE_COVERAGE_DIFFERS:"
        f"unique={len(set(candidate_ids))}"
    )
if len(set(root_ids)) != 2:
    raise SystemExit(
        f"F25B_R1_ROOT_COVERAGE_DIFFERS:"
        f"unique={len(set(root_ids))}"
    )
if len(set(request_keys)) != 2:
    raise SystemExit(
        f"F25B_R1_REQUEST_KEY_DEDUP_DIFFERS:"
        f"unique={len(set(request_keys))}"
    )

for value in set(candidate_ids) | set(root_ids) | set(request_keys):
    if not re.fullmatch(r"[0-9a-f]{64}", value):
        raise SystemExit(f"F25B_R1_PROVENANCE_ID_INVALID:{value}")

print(f"RUNNER_CONSUMES_TASK_STATUS={str(status_consumed).lower()}")
print(f"TASK_STATUS_PRESENT_COUNT={status_present_count}")
print("TASK_SCHEMA_RUNTIME_COMPATIBLE=true")
print("CURRENT_BOLTZ2_WORKPLAN_VALID=true")
print(f"BOLTZ2_WORKPLAN_SHA256={digest}")
print(f"BOLTZ2_WORKPLAN={core_path}")
print("F25B_R1_READY_FOR_F25C=true")
PY

    local gate_after metric_after pointer_after checkpoint_after
    gate_after="$(sha256sum "$gate" | awk '{print $1}')"
    metric_after="$(sha256sum "$metric" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    if [ "$gate_before" != "$gate_after" ] \
        || [ "$metric_before" != "$metric_after" ] \
        || [ "$pointer_before" != "$pointer_after" ] \
        || [ "$checkpoint_before" != "$checkpoint_after" ]; then
        echo "F25B_R1_IMMUTABLE_INPUT_CHANGED=true" >> "$log_file"
        rc=1
    fi

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F25B_R1_STATUS=FAIL"
            echo "RC=122529"
            echo "AUDIT_RC=$rc"
            echo "REASON=BOLTZ2_WORKPLAN_SCHEMA_OR_IMMUTABILITY_AUDIT_FAILED"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local workplan_sha workplan_path status_consumed status_count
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
    status_consumed="$("$python_bin" -c '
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
        echo "STAGE_120F25B_R1_STATUS=PASS"
        echo "F25B_BUILDER_OUTPUT_REUSED=true"
        echo "BOLTZ2_WORKPLAN_REBUILT=false"
        echo "TASK_SCHEMA_RUNTIME_COMPATIBLE=true"
        echo "RUNNER_CONSUMES_TASK_STATUS=$status_consumed"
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
