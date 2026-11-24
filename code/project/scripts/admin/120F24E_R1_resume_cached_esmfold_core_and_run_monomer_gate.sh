#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F24E_R1
#
# Resume F24E after detecting a Result-Envelope / Content-Addressed-Core
# distinction in the cached ESMFold run.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F24E_R1_resume_cached_esmfold_core_and_run_monomer_gate.sh
#
# Important:
# - F24E already materialized the 5-request cache-only ESMFold run successfully.
# - This repair DOES NOT rerun ESMFold.
# - The /tmp result JSON is a result envelope. The scientific run contract and
#   request inventory are verified from its immutable cache_path core.
# - Then the current 5-candidate frozen monomer hard gate is executed.
# - No Boltz2, no MCTS backup, no RL update.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local mkdssp="${DSSP:-/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local target_id="pdl1_generic_v1"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local workplan_sha="cdcbf4c405a82d85c329f808d68bce44da614c37c0287b8a45128d6c7efe72f9"
    local verified_sha="8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
    local source_context_sha="3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218"
    local metric_sha="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local workplan="$project/cache/mcts_portfolio_esmfold_workplans/$workplan_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local source_context="$project/cache/generalized_scaffold_pose_contexts/$source_context_sha.json"
    local metric_source="$project/cache/terminal_workplans/$metric_sha.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local esmfold_envelope="$log_root/120F24E_cached_expanded_esmfold_run.json"
    local authority="$log_root/120F24E_resolved_current_context_authorities.json"
    local evaluator="$project/scripts/data/evaluate_mcts_portfolio_monomer_gate.py"

    local gate_result="$log_root/120F24E_R1_expanded_monomer_gate.json"
    local gate_stderr="$log_root/120F24E_R1_expanded_monomer_gate.stderr"
    local report="$log_root/120F24E_R1_resume_cached_esmfold_core_and_run_monomer_gate.report.txt"
    local summary="$log_root/120F24E_R1_SUMMARY.txt"
    local log_file="$log_root/120F24E_R1_resume_cached_esmfold_core_and_run_monomer_gate.log"

    local preflight_rc=0 gate_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$report"
    : > "$log_file"
    : > "$gate_stderr"

    for required in \
        "$python_bin" "$mkdssp" \
        "$portfolio" "$workplan" "$verified" "$source_context" "$metric_source" \
        "$scaffold_root" "$pointer" "$checkpoint" \
        "$esmfold_envelope" "$authority" "$evaluator"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            preflight_rc=1
        fi
    done

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24E_R1_STATUS=FAIL"
            echo "RC=122461"
            echo "REASON=F24E_R1_PREREQUISITE_MISSING"
            echo "ESMFOLD_REINFERENCE_STARTED=false"
            echo "MONOMER_GATE_STARTED=false"
            echo "BOLTZ2_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local portfolio_before workplan_before verified_before source_before metric_before pointer_before checkpoint_before
    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    workplan_before="$(sha256sum "$workplan" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    source_before="$(sha256sum "$source_context" | awk '{print $1}')"
    metric_before="$(sha256sum "$metric_source" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    # Verify the result envelope and then the immutable content-addressed core.
    local esmfold_core_info="$log_root/120F24E_R1_resolved_esmfold_core.json"

    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$esmfold_envelope" "$workplan" "$workplan_sha" \
        "$portfolio" "$portfolio_sha" \
        "$verified" "$verified_sha" \
        "$source_context" "$source_context_sha" \
        "$metric_source" "$metric_sha" \
        "$authority" "$checkpoint_sha" \
        > "$esmfold_core_info" 2>> "$log_file" <<'PY' || preflight_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

from foldbindrl.mcts.portfolio_monomer_gate import (
    candidate_request_bindings,
    resolve_verified_source_context,
)
from foldbindrl.terminal.production_monomer_gate import frozen_monomer_config

(
    project_s,
    envelope_s,
    workplan_s,
    workplan_sha,
    portfolio_s,
    portfolio_sha,
    verified_s,
    verified_sha,
    source_s,
    source_sha,
    metric_s,
    metric_sha,
    authority_s,
    checkpoint_sha,
) = sys.argv[1:]

project = Path(project_s).resolve()
envelope_path = Path(envelope_s).resolve()
workplan_path = Path(workplan_s).resolve()
portfolio_path = Path(portfolio_s).resolve()
verified_path = Path(verified_s).resolve()
source_path = Path(source_s).resolve()
metric_path = Path(metric_s).resolve()
authority_path = Path(authority_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

for path, expected in (
    (workplan_path, workplan_sha),
    (portfolio_path, portfolio_sha),
    (verified_path, verified_sha),
    (source_path, source_sha),
    (metric_path, metric_sha),
):
    actual = sha256(path)
    if actual != expected:
        raise SystemExit(
            f"F24E_R1_IMMUTABLE_HASH_DIFFERS:{path}:"
            f"actual={actual}:expected={expected}"
        )

envelope = load(envelope_path)
workplan = load(workplan_path)
portfolio = load(portfolio_path)
verified = load(verified_path)
source = load(source_path)
metric = load(metric_path)
authority = load(authority_path)

# The /tmp JSON is the execution result envelope.
envelope_checks = {
    "status": (envelope.get("status"), "PASS"),
    "artifact_sha256_present": (
        bool(re.fullmatch(r"[0-9a-f]{64}", str(envelope.get("artifact_sha256", "")))),
        True,
    ),
    "terminal_workplan_sha256": (
        envelope.get("terminal_workplan_sha256"),
        workplan_sha,
    ),
    "real_esmfold_called": (envelope.get("real_esmfold_called"), False),
    "cache_hit_count_before_execution": (
        int(envelope.get("cache_hit_count_before_execution", -1)),
        5,
    ),
    "prediction_request_count_executed": (
        int(envelope.get("prediction_request_count_executed", -1)),
        0,
    ),
    "selected_request_count": (
        int(envelope.get("selected_request_count", -1)),
        5,
    ),
    "verified_record_count": (
        int(envelope.get("verified_record_count", -1)),
        5,
    ),
    "monomer_prediction_stage_status": (
        envelope.get("monomer_prediction_stage_status"),
        "COMPLETE",
    ),
}
for label, (actual, expected) in envelope_checks.items():
    if actual != expected:
        raise SystemExit(
            f"F24E_R1_ESMFOLD_ENVELOPE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

digest = str(envelope["artifact_sha256"])
core_path = Path(str(envelope.get("cache_path", ""))).resolve()
expected_core = (
    project / "cache/terminal_esmfold_runs" / f"{digest}.json"
).resolve()
if core_path != expected_core:
    raise SystemExit(
        f"F24E_R1_ESMFOLD_CORE_PATH_DIFFERS:"
        f"actual={core_path}:expected={expected_core}"
    )
if not core_path.is_file():
    raise SystemExit("F24E_R1_ESMFOLD_CORE_MISSING")
if sha256(core_path) != digest:
    raise SystemExit("F24E_R1_ESMFOLD_CORE_HASH_DIFFERS")

core = load(core_path)
core_checks = {
    "contract": (
        core.get("contract"),
        "terminal-workplan-esmfold-batch-run-v1",
    ),
    "terminal_workplan_sha256": (
        core.get("terminal_workplan_sha256"),
        workplan_sha,
    ),
}
for label, (actual, expected) in core_checks.items():
    if actual != expected:
        raise SystemExit(
            f"F24E_R1_ESMFOLD_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

# Some lifecycle fields may be duplicated in the core; if present, they must
# agree with the envelope.
for key in (
    "real_esmfold_called",
    "cache_hit_count_before_execution",
    "prediction_request_count_executed",
    "monomer_prediction_stage_status",
):
    if key in core and core[key] != envelope.get(key):
        raise SystemExit(
            f"F24E_R1_ESMFOLD_CORE_ENVELOPE_DISAGREE:{key}:"
            f"core={core[key]!r}:envelope={envelope.get(key)!r}"
        )

requests = workplan.get("monomer_requests")
candidates = portfolio.get("candidates")
if not isinstance(requests, list) or len(requests) != 5:
    raise SystemExit("F24E_R1_WORKPLAN_REQUEST_COUNT_DIFFERS")
if not isinstance(candidates, list) or len(candidates) != 5:
    raise SystemExit("F24E_R1_PORTFOLIO_CANDIDATE_COUNT_DIFFERS")

expected_keys = {str(x["request_cache_key"]) for x in requests}
core_keys = core.get("request_cache_keys")
if not isinstance(core_keys, list) or set(map(str, core_keys)) != expected_keys:
    raise SystemExit("F24E_R1_ESMFOLD_CORE_REQUEST_INVENTORY_DIFFERS")

# Revalidate the current candidate -> verified -> source -> static chain.
if verified.get("source_context_artifact_sha256") != source_sha:
    raise SystemExit("F24E_R1_VERIFIED_SOURCE_SHA_DIFFERS")
if authority.get("status") != "PASS":
    raise SystemExit("F24E_R1_AUTHORITY_RESULT_NOT_PASS")
if authority.get("source_context_artifact_sha256") != source_sha:
    raise SystemExit("F24E_R1_AUTHORITY_SOURCE_CONTEXT_DIFFERS")
if authority.get("verified_context_artifact_sha256") != verified_sha:
    raise SystemExit("F24E_R1_AUTHORITY_VERIFIED_CONTEXT_DIFFERS")
if authority.get("metric_source_workplan_sha256") != metric_sha:
    raise SystemExit("F24E_R1_AUTHORITY_METRIC_SOURCE_DIFFERS")
if authority.get("resolved_candidate_count") != 5:
    raise SystemExit("F24E_R1_AUTHORITY_CANDIDATE_COUNT_DIFFERS")

if portfolio.get("source_checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F24E_R1_PORTFOLIO_CHECKPOINT_DIFFERS")
if workplan.get("source_mcts_terminal_portfolio_sha256") != portfolio_sha:
    raise SystemExit("F24E_R1_WORKPLAN_PORTFOLIO_BINDING_DIFFERS")

frozen_monomer_config(metric)
candidate_request_bindings(candidates, requests)

source_by_id = {
    str(v["context_id"]): v for v in source.get("contexts", [])
}
verified_by_id = {
    str(v["context_id"]): v for v in verified.get("contexts", [])
}
static_by_id = {
    str(v["scaffold_static_id"]): v for v in source.get("scaffolds", [])
}
for candidate in candidates:
    resolve_verified_source_context(
        candidate,
        verified_by_id=verified_by_id,
        source_by_id=source_by_id,
        static_by_id=static_by_id,
    )

print(
    json.dumps(
        {
            "status": "PASS",
            "esmfold_result_envelope_path": str(envelope_path),
            "esmfold_run_sha256": digest,
            "esmfold_run_core_path": str(core_path),
            "esmfold_run_contract": core["contract"],
            "terminal_workplan_sha256": workplan_sha,
            "request_count": 5,
            "cache_hit_count": 5,
            "real_esmfold_called": False,
            "current_context_resolution_verified": True,
        },
        sort_keys=True,
        separators=(",", ":"),
    )
)
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24E_R1_STATUS=FAIL"
            echo "RC=122462"
            echo "PREFLIGHT_RC=$preflight_rc"
            echo "REASON=ESMFOLD_ENVELOPE_CORE_OR_CURRENT_CONTEXT_PREFLIGHT_FAILED"
            echo "ESMFOLD_REINFERENCE_STARTED=false"
            echo "MONOMER_GATE_STARTED=false"
            echo "BOLTZ2_STARTED=false"
            echo "ESMFOLD_CORE_INFO=$esmfold_core_info"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local esmfold_core esmfold_run_sha
    esmfold_core="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["esmfold_run_core_path"])' "$esmfold_core_info")"
    esmfold_run_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["esmfold_run_sha256"])' "$esmfold_core_info")"

    # Execute only the frozen current expanded-portfolio monomer gate.
    PYTHONPATH="$project/src" \
    "$python_bin" "$evaluator" \
        --project-root "$project" \
        --portfolio "$portfolio" \
        --esmfold-workplan "$workplan" \
        --esmfold-run "$esmfold_core" \
        --context-artifact "$source_context" \
        --verified-context-artifact "$verified" \
        --metric-source-workplan "$metric_source" \
        --scaffold-root "$scaffold_root" \
        --mkdssp "$mkdssp" \
        --expected-candidate-count 5 \
        --write \
        > "$gate_result" \
        2> "$gate_stderr" || gate_rc=$?

    local portfolio_after workplan_after verified_after source_after metric_after pointer_after checkpoint_after
    portfolio_after="$(sha256sum "$portfolio" | awk '{print $1}')"
    workplan_after="$(sha256sum "$workplan" | awk '{print $1}')"
    verified_after="$(sha256sum "$verified" | awk '{print $1}')"
    source_after="$(sha256sum "$source_context" | awk '{print $1}')"
    metric_after="$(sha256sum "$metric_source" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    "$python_bin" - \
        "$project" "$gate_result" \
        "$portfolio_sha" "$workplan_sha" "$esmfold_run_sha" \
        "$source_context_sha" "$verified_sha" "$metric_sha" \
        "$portfolio_before" "$portfolio_after" \
        "$workplan_before" "$workplan_after" \
        "$verified_before" "$verified_after" \
        "$source_before" "$source_after" \
        "$metric_before" "$metric_after" \
        "$pointer_before" "$pointer_after" \
        "$checkpoint_before" "$checkpoint_after" \
        "$gate_rc" \
        > "$report" 2>&1 <<'PY' || audit_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    gate_result_s,
    portfolio_sha,
    workplan_sha,
    esmfold_run_sha,
    source_sha,
    verified_sha,
    metric_sha,
    portfolio_before,
    portfolio_after,
    workplan_before,
    workplan_after,
    verified_before,
    verified_after,
    source_before,
    source_after,
    metric_before,
    metric_after,
    pointer_before,
    pointer_after,
    checkpoint_before,
    checkpoint_after,
    gate_rc,
) = sys.argv[1:]

project = Path(project_s).resolve()
gate_result_path = Path(gate_result_s).resolve()

for label, before, after in (
    ("PORTFOLIO", portfolio_before, portfolio_after),
    ("WORKPLAN", workplan_before, workplan_after),
    ("VERIFIED_CONTEXT", verified_before, verified_after),
    ("SOURCE_CONTEXT", source_before, source_after),
    ("METRIC_SOURCE", metric_before, metric_after),
    ("ACTIVE_POINTER", pointer_before, pointer_after),
    ("ACTIVE_CHECKPOINT", checkpoint_before, checkpoint_after),
):
    if before != after:
        raise SystemExit(f"F24E_R1_IMMUTABLE_INPUT_CHANGED:{label}")

print("F24E_R1_IMMUTABLE_INPUTS=PASS")

if int(gate_rc) != 0:
    raise SystemExit(f"F24E_R1_MONOMER_GATE_EXECUTION_FAILED:rc={gate_rc}")
if not gate_result_path.is_file():
    raise SystemExit("F24E_R1_MONOMER_GATE_RESULT_MISSING")

# Gate result is also a result envelope. Verify summary fields here.
envelope = json.loads(gate_result_path.read_text(encoding="utf-8"))

if envelope.get("status") != "PASS":
    raise SystemExit("F24E_R1_MONOMER_GATE_ENVELOPE_NOT_PASS")

passed = int(envelope.get("monomer_gate_pass_count", -1))
failed = int(envelope.get("monomer_gate_fail_count", -1))
if passed < 0 or failed < 0 or passed + failed != 5:
    raise SystemExit(
        f"F24E_R1_MONOMER_GATE_ACCOUNTING_DIFFERS:"
        f"pass={passed}:fail={failed}"
    )
if envelope.get("production_monomer_gate_status") != "COMPLETE":
    raise SystemExit("F24E_R1_MONOMER_GATE_LIFECYCLE_DIFFERS")

expected_boltz = (
    "READY_AFTER_MONOMER_GATE" if passed
    else "NO_ELIGIBLE_CANDIDATES"
)
if envelope.get("real_boltz_execution_status") != expected_boltz:
    raise SystemExit(
        "F24E_R1_BOLTZ_READINESS_DIFFERS:"
        f"actual={envelope.get('real_boltz_execution_status')!r}:"
        f"expected={expected_boltz!r}"
    )

digest = str(envelope.get("artifact_sha256", ""))
if not re.fullmatch(r"[0-9a-f]{64}", digest):
    raise SystemExit("F24E_R1_MONOMER_GATE_SHA_INVALID")

core_path = Path(str(envelope.get("cache_path", ""))).resolve()
expected_path = (
    project / "cache/mcts_portfolio_monomer_gates" / f"{digest}.json"
).resolve()
if core_path != expected_path:
    raise SystemExit("F24E_R1_MONOMER_GATE_CORE_PATH_DIFFERS")
if not core_path.is_file():
    raise SystemExit("F24E_R1_MONOMER_GATE_CORE_MISSING")
if hashlib.sha256(core_path.read_bytes()).hexdigest() != digest:
    raise SystemExit("F24E_R1_MONOMER_GATE_CORE_HASH_DIFFERS")

core = json.loads(core_path.read_text(encoding="utf-8"))
checks = {
    "contract": (
        core.get("contract"),
        "mcts-portfolio-scaffold-conditioned-monomer-gate-v1",
    ),
    "source_portfolio_sha256": (
        core.get("source_portfolio_sha256"),
        portfolio_sha,
    ),
    "esmfold_workplan_sha256": (
        core.get("esmfold_workplan_sha256"),
        workplan_sha,
    ),
    "esmfold_run_sha256": (
        core.get("esmfold_run_sha256"),
        esmfold_run_sha,
    ),
    "source_context_artifact_sha256": (
        core.get("source_context_artifact_sha256"),
        source_sha,
    ),
    "verified_context_artifact_sha256": (
        core.get("verified_context_artifact_sha256"),
        verified_sha,
    ),
    "metric_source_workplan_sha256": (
        core.get("metric_source_workplan_sha256"),
        metric_sha,
    ),
    "candidate_count": (
        int(core.get("candidate_count", -1)),
        5,
    ),
}
for label, (actual, expected) in checks.items():
    if actual != expected:
        raise SystemExit(
            f"F24E_R1_MONOMER_GATE_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

core_passed = int(core.get("monomer_gate_pass_count", -1))
core_failed = int(core.get("monomer_gate_fail_count", -1))
if (core_passed, core_failed) != (passed, failed):
    raise SystemExit("F24E_R1_MONOMER_GATE_CORE_ENVELOPE_ACCOUNTING_DIFFERS")

print("F24E_R1_CURRENT_EXPANDED_MONOMER_GATE_AUDIT=PASS")
print(f"MONOMER_GATE_PASS_COUNT={passed}")
print(f"MONOMER_GATE_FAIL_COUNT={failed}")
print(f"BOLTZ2_STATUS={expected_boltz}")
print(f"MONOMER_GATE_SHA256={digest}")
print(f"MONOMER_GATE={core_path}")
PY

    if [ "$gate_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24E_R1_STATUS=FAIL"
            echo "RC=122469"
            echo "GATE_RC=$gate_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "REASON=MONOMER_GATE_OR_CORE_ENVELOPE_POST_AUDIT_FAILED"
            echo "ESMFOLD_REINFERENCE_STARTED=false"
            echo "BOLTZ2_STARTED=false"
            echo "MONOMER_GATE_RESULT=$gate_result"
            echo "MONOMER_GATE_STDERR=$gate_stderr"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local pass_count fail_count boltz_status gate_sha gate_path dssp_missing
    pass_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_gate_pass_count"])' "$gate_result")"
    fail_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_gate_fail_count"])' "$gate_result")"
    boltz_status="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["real_boltz_execution_status"])' "$gate_result")"
    gate_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$gate_result")"
    gate_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$gate_result")"
    dssp_missing="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1])).get("dssp_missing_annotation_record_count",0))' "$gate_result")"

    local next
    if [ "$pass_count" -gt 0 ]; then
        next="F25_BUILD_OFFLINE_BOLTZ2_WORKPLAN_FOR_MONOMER_PASS"
    else
        next="F26_MAP_MONOMER_HARD_GATE_NEGATIVES_WITHOUT_BOLTZ2"
    fi

    {
        echo "STAGE_120F24E_R1_STATUS=PASS"
        echo "ESMFOLD_RESULT_ENVELOPE_CORE_DISTINGUISHED=true"
        echo "ESMFOLD_RUN_CORE_CONTRACT_VERIFIED=true"
        echo "ESMFOLD_REINFERENCE_STARTED=false"
        echo "REAL_ESMFOLD_CALLED=false"
        echo "ESMFOLD_REQUEST_COUNT=5"
        echo "ESMFOLD_CACHE_HIT_COUNT=5"
        echo "CURRENT_EXPANDED_CONTEXT_BINDING_VERIFIED=true"
        echo "FROZEN_MONOMER_GATE_COMPLETE=true"
        echo "MONOMER_GATE_PASS_COUNT=$pass_count"
        echo "MONOMER_GATE_FAIL_COUNT=$fail_count"
        echo "DSSP_MISSING_ANNOTATION_RECORD_COUNT=$dssp_missing"
        echo "BOLTZ2_STATUS=$boltz_status"
        echo "BOLTZ2_STARTED=false"
        echo "NEW_NATIVE_TERMINAL_BACKUP_COUNT=0"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "ESMFOLD_RUN_SHA256=$esmfold_run_sha"
        echo "ESMFOLD_RUN=$esmfold_core"
        echo "MONOMER_GATE_SHA256=$gate_sha"
        echo "MONOMER_GATE=$gate_path"
        echo "NEXT=$next"
        echo "ESMFOLD_CORE_INFO=$esmfold_core_info"
        echo "MONOMER_GATE_RESULT=$gate_result"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
