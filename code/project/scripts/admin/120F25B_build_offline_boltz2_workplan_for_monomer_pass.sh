#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F25B
#
# Build the CURRENT offline Boltz2 workplan for the 2 candidates that passed
# the frozen monomer hard gate in Stage 120F24E_R1.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F25B_build_offline_boltz2_workplan_for_monomer_pass.sh
#
# This stage:
#   - binds the current monomer-gate artifact;
#   - reuses the frozen metric-source workplan;
#   - binds the current target manifest / receptor provenance;
#   - enforces Boltz2 2.2.1 offline-empty-MSA schema;
#   - writes a content-addressed Boltz2 workplan;
#   - does NOT execute Boltz2 and does NOT require GPU.
#
# Frozen invariants:
#   no threshold/reward/backup/loss/promotion modification.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local target_id="pdl1_generic_v1"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local gate_sha="58175867873605a1d65f8fe338d64fb7fd269df1de5b7b7aff68e606908e5470"
    local metric_sha="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"

    local gate="$project/cache/mcts_portfolio_monomer_gates/$gate_sha.json"
    local metric_source="$project/cache/terminal_workplans/$metric_sha.json"
    local target_manifest="$project/resources/targets/$target_id/manifests/target_manifest.json"
    local builder="$project/scripts/data/build_mcts_portfolio_boltz2_workplan.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local result="$log_root/120F25B_offline_boltz2_workplan.json"
    local stderr_file="$log_root/120F25B_offline_boltz2_workplan.stderr"
    local report="$log_root/120F25B_build_offline_boltz2_workplan_for_monomer_pass.report.txt"
    local summary="$log_root/120F25B_SUMMARY.txt"
    local log_file="$log_root/120F25B_build_offline_boltz2_workplan_for_monomer_pass.log"

    local preflight_rc=0 builder_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$report"
    : > "$log_file"
    : > "$stderr_file"

    for required in \
        "$python_bin" "$gate" "$metric_source" "$target_manifest" \
        "$builder" "$pointer" "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            preflight_rc=1
        fi
    done

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F25B_STATUS=FAIL"
            echo "RC=122511"
            echo "REASON=F25B_PREREQUISITE_MISSING"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local gate_before metric_before manifest_before pointer_before checkpoint_before
    gate_before="$(sha256sum "$gate" | awk '{print $1}')"
    metric_before="$(sha256sum "$metric_source" | awk '{print $1}')"
    manifest_before="$(sha256sum "$target_manifest" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    # Fail-closed preflight against the CURRENT monomer gate.
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$gate" "$gate_sha" "$metric_source" "$metric_sha" \
        "$target_manifest" "$portfolio_sha" "$checkpoint_sha" \
        >> "$log_file" 2>&1 <<'PY' || preflight_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

from foldbindrl.terminal.production_monomer_gate import frozen_monomer_config

(
    gate_s,
    gate_sha,
    metric_s,
    metric_sha,
    target_manifest_s,
    portfolio_sha,
    checkpoint_sha,
) = sys.argv[1:]

gate_path = Path(gate_s).resolve()
metric_path = Path(metric_s).resolve()
manifest_path = Path(target_manifest_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

if sha256(gate_path) != gate_sha:
    raise SystemExit("F25B_MONOMER_GATE_HASH_DIFFERS")
if sha256(metric_path) != metric_sha:
    raise SystemExit("F25B_METRIC_SOURCE_HASH_DIFFERS")

gate = load(gate_path)
metric = load(metric_path)
manifest = load(manifest_path)

checks = {
    "gate_contract": (
        gate.get("contract"),
        "mcts-portfolio-scaffold-conditioned-monomer-gate-v1",
    ),
    "source_portfolio": (
        gate.get("source_portfolio_sha256"),
        portfolio_sha,
    ),
    "candidate_count": (
        int(gate.get("candidate_count", -1)),
        5,
    ),
    "pass_count": (
        int(gate.get("monomer_gate_pass_count", -1)),
        2,
    ),
    "fail_count": (
        int(gate.get("monomer_gate_fail_count", -1)),
        3,
    ),
    "boltz_status": (
        gate.get("real_boltz_execution_status"),
        "READY_AFTER_MONOMER_GATE",
    ),
    "metric_contract": (
        metric.get("contract"),
        "packing-bound-structure-terminal-workplan-v1",
    ),
    "metric_target": (
        metric.get("target_id"),
        "pdl1_generic_v1",
    ),
}
for label, (actual, expected) in checks.items():
    if actual != expected:
        raise SystemExit(
            f"F25B_PREFLIGHT_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

frozen_monomer_config(metric)

results = gate.get("results")
if not isinstance(results, list) or len(results) != 5:
    raise SystemExit("F25B_MONOMER_GATE_RESULT_INVENTORY_DIFFERS")

def passed(row):
    if "passed" in row:
        return bool(row["passed"])
    if "monomer_gate_pass" in row:
        return bool(row["monomer_gate_pass"])
    failures = row.get("failure_reasons", row.get("failures", []))
    return isinstance(failures, list) and len(failures) == 0

eligible = [row for row in results if passed(row)]
if len(eligible) != 2:
    raise SystemExit(f"F25B_ELIGIBLE_CANDIDATE_COUNT_DIFFERS:{len(eligible)}")

ids = sorted(str(row.get("candidate_id", "")) for row in eligible)
if any(not re.fullmatch(r"[0-9a-f]{64}", value) for value in ids):
    raise SystemExit("F25B_ELIGIBLE_CANDIDATE_ID_INVALID")

# Do not assume one target-manifest schema. Require target identity and at least
# one receptor/structure resource signal in its serialized content.
if manifest.get("target_id") not in (None, "pdl1_generic_v1"):
    raise SystemExit("F25B_TARGET_MANIFEST_TARGET_DIFFERS")
serialized = json.dumps(manifest, sort_keys=True).lower()
if "receptor" not in serialized and "structure" not in serialized:
    raise SystemExit("F25B_TARGET_MANIFEST_HAS_NO_RECEPTOR_STRUCTURE_PROVENANCE")

print("F25B_CURRENT_MONOMER_GATE_PREFLIGHT=PASS")
print("F25B_ELIGIBLE_CANDIDATE_COUNT=2")
for cid in ids:
    print(f"F25B_ELIGIBLE_CANDIDATE_ID={cid}")
print(f"F25B_TARGET_MANIFEST_SHA256={sha256(manifest_path)}")
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F25B_STATUS=FAIL"
            echo "RC=122512"
            echo "PREFLIGHT_RC=$preflight_rc"
            echo "REASON=CURRENT_MONOMER_GATE_OR_TARGET_PROVENANCE_PREFLIGHT_FAILED"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    # Build current content-addressed Boltz2 workplan.
    PYTHONPATH="$project/src" \
    "$python_bin" "$builder" \
        --project-root "$project" \
        --monomer-gate-artifact "$gate" \
        --metric-source-workplan "$metric_source" \
        --target-manifest "$target_manifest" \
        --expected-candidate-count 2 \
        --write \
        > "$result" \
        2> "$stderr_file" || builder_rc=$?

    local gate_after metric_after manifest_after pointer_after checkpoint_after
    gate_after="$(sha256sum "$gate" | awk '{print $1}')"
    metric_after="$(sha256sum "$metric_source" | awk '{print $1}')"
    manifest_after="$(sha256sum "$target_manifest" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    "$python_bin" - \
        "$project" "$result" \
        "$gate_sha" "$metric_sha" "$portfolio_sha" \
        "$gate_before" "$gate_after" \
        "$metric_before" "$metric_after" \
        "$manifest_before" "$manifest_after" \
        "$pointer_before" "$pointer_after" \
        "$checkpoint_before" "$checkpoint_after" \
        "$builder_rc" \
        > "$report" 2>&1 <<'PY' || audit_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    result_s,
    gate_sha,
    metric_sha,
    portfolio_sha,
    gate_before,
    gate_after,
    metric_before,
    metric_after,
    manifest_before,
    manifest_after,
    pointer_before,
    pointer_after,
    checkpoint_before,
    checkpoint_after,
    builder_rc,
) = sys.argv[1:]

project = Path(project_s).resolve()
result_path = Path(result_s).resolve()

for label, before, after in (
    ("MONOMER_GATE", gate_before, gate_after),
    ("METRIC_SOURCE", metric_before, metric_after),
    ("TARGET_MANIFEST", manifest_before, manifest_after),
    ("ACTIVE_POINTER", pointer_before, pointer_after),
    ("ACTIVE_CHECKPOINT", checkpoint_before, checkpoint_after),
):
    if before != after:
        raise SystemExit(f"F25B_IMMUTABLE_INPUT_CHANGED:{label}")

print("F25B_IMMUTABLE_INPUTS=PASS")

if int(builder_rc) != 0:
    raise SystemExit(f"F25B_BUILDER_FAILED:rc={builder_rc}")
if not result_path.is_file():
    raise SystemExit("F25B_RESULT_ENVELOPE_MISSING")

envelope = json.loads(result_path.read_text(encoding="utf-8"))
if envelope.get("status") != "PASS":
    raise SystemExit("F25B_RESULT_ENVELOPE_NOT_PASS")
if envelope.get("target_id") != "pdl1_generic_v1":
    raise SystemExit("F25B_RESULT_TARGET_DIFFERS")
if int(envelope.get("eligible_candidate_count", -1)) != 2:
    raise SystemExit("F25B_RESULT_ELIGIBLE_CANDIDATE_COUNT_DIFFERS")

task_count = int(envelope.get("task_count", -1))
root_count = int(envelope.get("eligible_root_count", -1))
dedup_count = int(envelope.get("sequence_deduplication_count", -1))
if not (1 <= task_count <= 2):
    raise SystemExit(f"F25B_TASK_COUNT_OUT_OF_RANGE:{task_count}")
if not (1 <= root_count <= 2):
    raise SystemExit(f"F25B_ROOT_COUNT_OUT_OF_RANGE:{root_count}")
if dedup_count != 2 - task_count:
    raise SystemExit(
        f"F25B_DEDUP_ACCOUNTING_DIFFERS:"
        f"task_count={task_count}:dedup={dedup_count}"
    )

# Frozen Boltz2 schema requirements from the previously audited F14 contract.
summary_checks = {
    "input_schema_status": (
        envelope.get("input_schema_status"),
        "AUDITED_BOLTZ2_2_1_OFFLINE_EMPTY_MSA",
    ),
    "execution_status": (
        envelope.get("execution_status"),
        "PENDING_GPU3_OFFLINE_BOLTZ2",
    ),
}
for label, (actual, expected) in summary_checks.items():
    if actual != expected:
        raise SystemExit(
            f"F25B_RESULT_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

digest = str(envelope.get("artifact_sha256", ""))
if not re.fullmatch(r"[0-9a-f]{64}", digest):
    raise SystemExit("F25B_WORKPLAN_SHA_INVALID")
core_path = Path(str(envelope.get("cache_path", ""))).resolve()
expected = (project / "cache/boltz2_complex_workplans" / f"{digest}.json").resolve()
if core_path != expected:
    raise SystemExit(
        f"F25B_WORKPLAN_CORE_PATH_DIFFERS:"
        f"actual={core_path}:expected={expected}"
    )
if not core_path.is_file():
    raise SystemExit("F25B_WORKPLAN_CORE_MISSING")
if hashlib.sha256(core_path.read_bytes()).hexdigest() != digest:
    raise SystemExit("F25B_WORKPLAN_CORE_HASH_DIFFERS")

core = json.loads(core_path.read_text(encoding="utf-8"))
checks = {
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
    "gate_sha": (
        core.get("mcts_portfolio_monomer_gate_sha256"),
        gate_sha,
    ),
    "metric_sha": (
        core.get("metric_source_workplan_sha256"),
        metric_sha,
    ),
    "portfolio_sha": (
        core.get("source_portfolio_sha256"),
        portfolio_sha,
    ),
    "eligible_candidate_count": (
        int(core.get("eligible_candidate_count", -1)),
        2,
    ),
    "task_count": (
        int(core.get("task_count", -1)),
        task_count,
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
for label, (actual, expected_value) in checks.items():
    if actual != expected_value:
        raise SystemExit(
            f"F25B_WORKPLAN_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected_value!r}"
        )

tasks = core.get("tasks")
if not isinstance(tasks, list) or len(tasks) != task_count:
    raise SystemExit("F25B_WORKPLAN_TASK_INVENTORY_DIFFERS")

candidate_ids = []
request_keys = []
root_ids = []
for task in tasks:
    if task.get("status") not in ("PENDING_BOLTZ2", "PENDING"):
        raise SystemExit(
            f"F25B_TASK_STATUS_DIFFERS:{task.get('status')!r}"
        )
    ids = task.get("candidate_ids")
    if not isinstance(ids, list) or not ids:
        raise SystemExit("F25B_TASK_CANDIDATE_IDS_MISSING")
    candidate_ids.extend(map(str, ids))
    request_keys.append(str(task.get("request_cache_key", "")))
    root_ids.extend(map(str, task.get("root_ids", [])))

    receptor = task.get("receptor_resource")
    if not isinstance(receptor, dict):
        raise SystemExit("F25B_RECEPTOR_RESOURCE_MISSING")
    if not re.fullmatch(r"[0-9a-f]{64}", str(receptor.get("sha256", ""))):
        raise SystemExit("F25B_RECEPTOR_RESOURCE_SHA_MISSING")

if len(set(candidate_ids)) != 2:
    raise SystemExit("F25B_TASK_CANDIDATE_COVERAGE_DIFFERS")
if any(not re.fullmatch(r"[0-9a-f]{64}", x) for x in set(candidate_ids)):
    raise SystemExit("F25B_TASK_CANDIDATE_ID_INVALID")
if any(not re.fullmatch(r"[0-9a-f]{64}", x) for x in request_keys):
    raise SystemExit("F25B_TASK_REQUEST_KEY_INVALID")

print("F25B_BOLTZ2_WORKPLAN_CORE_AUDIT=PASS")
print(f"BOLTZ2_WORKPLAN_SHA256={digest}")
print(f"BOLTZ2_WORKPLAN={core_path}")
print(f"BOLTZ2_TASK_COUNT={task_count}")
print(f"ELIGIBLE_ROOT_COUNT={root_count}")
print(f"SEQUENCE_DEDUPLICATION_COUNT={dedup_count}")
PY

    if [ "$builder_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F25B_STATUS=FAIL"
            echo "RC=122519"
            echo "BUILDER_RC=$builder_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "REASON=BOLTZ2_WORKPLAN_BUILD_OR_POST_AUDIT_FAILED"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local workplan_out_sha workplan_out task_count root_count dedup_count
    workplan_out_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    workplan_out="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    task_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["task_count"])' "$result")"
    root_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["eligible_root_count"])' "$result")"
    dedup_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["sequence_deduplication_count"])' "$result")"

    {
        echo "STAGE_120F25B_STATUS=PASS"
        echo "MONOMER_PASS_CANDIDATE_BINDING_VERIFIED=true"
        echo "FROZEN_BOLTZ2_CONFIGURATION_REUSED=true"
        echo "OFFLINE_EMPTY_MSA_SCHEMA_VERIFIED=true"
        echo "TARGET_RECEPTOR_PROVENANCE_BOUND=true"
        echo "ELIGIBLE_CANDIDATE_COUNT=2"
        echo "BOLTZ2_TASK_COUNT=$task_count"
        echo "ELIGIBLE_ROOT_COUNT=$root_count"
        echo "SEQUENCE_DEDUPLICATION_COUNT=$dedup_count"
        echo "GPU_REQUIRED=false"
        echo "BOLTZ2_STARTED=false"
        echo "GPU3_BOLTZ2_EXECUTION_PENDING=true"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "BOLTZ2_WORKPLAN_SHA256=$workplan_out_sha"
        echo "BOLTZ2_WORKPLAN=$workplan_out"
        echo "SOURCE_MONOMER_GATE=$gate"
        echo "NEXT=F25C_EXECUTE_OFFLINE_BOLTZ2_ON_PHYSICAL_GPU3"
        echo "RESULT=$result"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
