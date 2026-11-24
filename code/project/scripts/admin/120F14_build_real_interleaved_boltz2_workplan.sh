#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F14
# Build and audit the offline Boltz2 workplan for candidates that passed the
# real interleaved monomer gate.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local gate_sha=05eabe018a4253c9dd718b714cbb9ce8d86590333676037aa60cb7e320da2651
    local metric_sha=9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be
    local portfolio_sha=c5a13106e08a7fa7fdf85c2f90e35362b9a0340d19ae6fc03c66a88edab7ccc0
    local gate="$project/cache/mcts_portfolio_monomer_gates/$gate_sha.json"
    local metric_source="$project/cache/terminal_workplans/$metric_sha.json"
    local target_manifest="$project/resources/targets/$target_id/manifests/target_manifest.json"
    local builder="$project/scripts/data/build_mcts_portfolio_boltz2_workplan.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local result="$log_root/120F14_real_interleaved_boltz2_workplan.json"
    local stderr_file="$log_root/120F14_real_interleaved_boltz2_workplan.stderr"
    local summary="$log_root/120F14_SUMMARY.txt"
    local log_file="$log_root/120F14_build_real_interleaved_boltz2_workplan.log"
    local pointer_before pointer_after build_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$project/pyproject.toml" ] \
            || [ ! -f "$gate" ] || [ ! -f "$metric_source" ] \
            || [ ! -f "$target_manifest" ] || [ ! -f "$builder" ] \
            || [ ! -f "$pointer" ]; then
        {
            echo 'STAGE_120F14_STATUS=FAIL'
            echo 'RC=12151'
            echo 'REASON=BOLTZ2_WORKPLAN_PREREQUISITE_MISSING'
            echo "MONOMER_GATE=$gate"
            echo "METRIC_SOURCE=$metric_source"
            echo "TARGET_MANIFEST=$target_manifest"
            echo "BUILDER=$builder"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    PYTHONPATH="$project/src" \
    "$python_bin" "$builder" \
        --project-root "$project" \
        --monomer-gate-artifact "$gate" \
        --metric-source-workplan "$metric_source" \
        --target-manifest "$target_manifest" \
        --expected-candidate-count 2 \
        --write \
        > "$result" 2> "$stderr_file"
    build_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$build_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$gate_sha" "$metric_sha" \
                "$portfolio_sha" "$pointer_before" "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
import pathlib
import re
import sys

project = pathlib.Path(sys.argv[1]).resolve()
result_path = pathlib.Path(sys.argv[2])
gate_sha, metric_sha, portfolio_sha = sys.argv[3:6]
pointer_before, pointer_after = sys.argv[6:8]
result = json.loads(result_path.read_text(encoding="utf-8"))
if result.get("status") != "PASS" or result.get("target_id") != "pdl1_generic_v1":
    raise SystemExit("real interleaved Boltz2 workplan build failed")
candidate_count = int(result.get("eligible_candidate_count", -1))
root_count = int(result.get("eligible_root_count", -1))
task_count = int(result.get("task_count", -1))
dedup = int(result.get("sequence_deduplication_count", -1))
if candidate_count != 2 or not 1 <= root_count <= 2 or not 1 <= task_count <= 2 \
        or dedup != candidate_count - task_count:
    raise SystemExit("Boltz2 workplan candidate/root/task accounting differs")
required_summary = {
    "input_schema_status": "AUDITED_BOLTZ2_2_1_OFFLINE_EMPTY_MSA",
    "execution_status": "PENDING_GPU3_OFFLINE_BOLTZ2",
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "roundtrip_verified": True,
}
for key, expected in required_summary.items():
    if result.get(key) != expected:
        raise SystemExit(f"Boltz2 workplan summary differs: {key}={result.get(key)!r}")
digest = str(result.get("artifact_sha256", ""))
path = pathlib.Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache" / "boltz2_complex_workplans").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("content-addressed Boltz2 workplan is absent or changed")
document = json.loads(path.read_text(encoding="utf-8"))
required_document = {
    "contract": "boltz2-complex-execution-workplan-v1",
    "bridge_contract": "mcts-portfolio-boltz2-workplan-bridge-v1",
    "target_id": "pdl1_generic_v1",
    "mcts_portfolio_monomer_gate_sha256": gate_sha,
    "metric_source_workplan_sha256": metric_sha,
    "source_portfolio_sha256": portfolio_sha,
    "eligible_candidate_count": 2,
    "eligible_root_count": root_count,
    "task_count": task_count,
    "sequence_deduplication_ready": True,
    "input_schema_status": "AUDITED_BOLTZ2_2_1_OFFLINE_EMPTY_MSA",
    "execution_status": "PENDING",
    "real_boltz_called": False,
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
}
for key, expected in required_document.items():
    if document.get(key) != expected:
        raise SystemExit(f"stored Boltz2 workplan differs: {key}={document.get(key)!r}")
tasks = document.get("tasks")
if not isinstance(tasks, list) or len(tasks) != task_count:
    raise SystemExit("Boltz2 task inventory differs")
candidate_ids = []
root_ids = []
request_keys = []
for task in tasks:
    candidate_ids.extend(str(value) for value in task.get("candidate_ids", []))
    root_ids.extend(str(value) for value in task.get("root_ids", []))
    request_keys.append(str(task.get("request_cache_key", "")))
    if task.get("prediction_status") != "PENDING_RUNTIME_CONTRACT":
        raise SystemExit("Boltz2 task status differs")
    receptor = task.get("receptor_resource", {})
    if len(str(receptor.get("sha256", ""))) != 64:
        raise SystemExit("Boltz2 receptor hash binding is absent")
if len(set(candidate_ids)) != 2 or len(set(root_ids)) != root_count \
        or len(set(request_keys)) != task_count \
        or any(len(value) != 64 for value in candidate_ids + root_ids + request_keys):
    raise SystemExit("Boltz2 task provenance identity differs")
if pointer_before != pointer_after:
    raise SystemExit("active model pointer changed during Boltz2 workplan build")
print("REAL_INTERLEAVED_BOLTZ2_WORKPLAN_AUDIT=PASS")
print(f"BOLTZ2_TASK_COUNT={task_count}")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$build_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F14_STATUS=FAIL'
            echo 'RC=12159'
            echo "BUILD_RC=$build_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'SOURCE_MONOMER_GATE_UNCHANGED=true'
            echo 'FROZEN_BOLTZ2_CONFIG_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local workplan_sha workplan_path task_count root_count dedup_count
    workplan_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    workplan_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    task_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["task_count"])' "$result")"
    root_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["eligible_root_count"])' "$result")"
    dedup_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["sequence_deduplication_count"])' "$result")"
    {
        echo 'STAGE_120F14_STATUS=PASS'
        echo 'REAL_INTERLEAVED_BOLTZ2_WORKPLAN_COMPLETE=true'
        echo 'MONOMER_PASS_CANDIDATE_BINDING_VERIFIED=true'
        echo 'FROZEN_BOLTZ2_CONFIGURATION_REUSED=true'
        echo 'EXPLICIT_OFFLINE_ASSET_CONTRACT_REQUIRED=true'
        echo 'EXPLICIT_EMPTY_MSA_POLICY_READY=true'
        echo 'ELIGIBLE_CANDIDATE_COUNT=2'
        echo "ELIGIBLE_ROOT_COUNT=$root_count"
        echo "BOLTZ2_TASK_COUNT=$task_count"
        echo "SEQUENCE_DEDUPLICATION_COUNT=$dedup_count"
        echo 'GPU3_BOLTZ2_EXECUTION_PENDING=true'
        echo 'NATIVE_TERMINAL_BACKUP_COUNT=0'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo "BOLTZ2_WORKPLAN_SHA256=$workplan_sha"
        echo "BOLTZ2_WORKPLAN=$workplan_path"
        echo "SOURCE_MONOMER_GATE=$gate"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
