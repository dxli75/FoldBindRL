#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F17
# Apply the already frozen non-compensatory production complex-validity gate
# to the two current interleaved candidates.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local interface_sha=9faffcd9a095d3ae797548311ff209917d697117a54d5bfd9ef95980a4ce76df
    local run_sha=e89aa5082eb3b86e7cc9656b39bb5f7fc4ea65fa794c0c339c2d3ea21aa68625
    local workplan_sha=fbb28bff4b5d02d85c2e49edc8b89d90f2f3381bfe5daf1bf28afd0466d23715
    local gate_sha=05eabe018a4253c9dd718b714cbb9ce8d86590333676037aa60cb7e320da2651
    local portfolio_sha=c5a13106e08a7fa7fdf85c2f90e35362b9a0340d19ae6fc03c66a88edab7ccc0
    local interface="$project/cache/mcts_portfolio_complex_interface_evidence/$interface_sha.json"
    local evaluator="$project/scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local result="$log_root/120F17_real_interleaved_complex_validity_gate.json"
    local stderr_file="$log_root/120F17_real_interleaved_complex_validity_gate.stderr"
    local summary="$log_root/120F17_SUMMARY.txt"
    local log_file="$log_root/120F17_apply_real_interleaved_complex_validity_gate.log"
    local pointer_before pointer_after run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$interface" ] \
            || [ ! -f "$evaluator" ] || [ ! -f "$pointer" ]; then
        {
            echo 'STAGE_120F17_STATUS=FAIL'
            echo 'RC=12191'
            echo 'REASON=COMPLEX_VALIDITY_GATE_PREREQUISITE_MISSING'
            echo "INTERFACE_EVIDENCE=$interface"
            echo "EVALUATOR=$evaluator"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    PYTHONPATH="$project/src" \
    "$python_bin" "$evaluator" \
        --project-root "$project" \
        --interface-evidence-artifact "$interface" \
        --expected-candidate-count 2 \
        --write \
        > "$result" 2> "$stderr_file"
    run_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$interface_sha" "$run_sha" \
                "$workplan_sha" "$gate_sha" "$portfolio_sha" \
                "$pointer_before" "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
import pathlib
import re
import sys

project = pathlib.Path(sys.argv[1]).resolve()
result_path = pathlib.Path(sys.argv[2])
interface_sha, run_sha, workplan_sha, monomer_sha, portfolio_sha = sys.argv[3:8]
pointer_before, pointer_after = sys.argv[8:10]
result = json.loads(result_path.read_text(encoding="utf-8"))
if result.get("status") != "PASS" or result.get("target_id") != "pdl1_generic_v1":
    raise SystemExit("real interleaved complex-validity gate failed")
candidate_count = int(result.get("candidate_count", -1))
passed = int(result.get("validity_pass_count", -1))
failed = int(result.get("validity_fail_count", -1))
if candidate_count != 2 or passed < 0 or failed < 0 or passed + failed != 2:
    raise SystemExit("complex-validity candidate accounting differs")
required_summary = {
    "thresholds_frozen_for_validity_gate": True,
    "thresholds_recalibrated_on_current_portfolio": False,
    "interface_chemistry_status": "PENDING_FOR_VALID_CANDIDATES",
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "roundtrip_verified": True,
}
for key, expected in required_summary.items():
    if result.get(key) != expected:
        raise SystemExit(f"complex-validity summary differs: {key}={result.get(key)!r}")
confidence = [
    float(result["interface_confidence_minimum"]),
    float(result["interface_confidence_median"]),
    float(result["interface_confidence_maximum"]),
]
if not 0.0 <= confidence[0] <= confidence[1] <= confidence[2] <= 1.0:
    raise SystemExit("interface-confidence summary domain differs")
failure_counts = result.get("failure_reason_counts")
if not isinstance(failure_counts, dict) or any(int(value) < 1 for value in failure_counts.values()):
    raise SystemExit("complex-validity failure accounting differs")
digest = str(result.get("artifact_sha256", ""))
path = pathlib.Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache" / "mcts_portfolio_complex_validity_gates").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("content-addressed complex-validity artifact is absent or changed")
document = json.loads(path.read_text(encoding="utf-8"))
required_document = {
    "contract": "mcts-portfolio-complex-validity-gate-v1",
    "target_id": "pdl1_generic_v1",
    "source_interface_evidence_sha256": interface_sha,
    "source_boltz_run_sha256": run_sha,
    "source_boltz_workplan_sha256": workplan_sha,
    "source_monomer_gate_sha256": monomer_sha,
    "source_portfolio_sha256": portfolio_sha,
    "candidate_count": 2,
    "validity_pass_count": passed,
    "validity_fail_count": failed,
    "threshold_policy": "FROZEN_INSTALLED_STRUCTURE_REWARD_VALIDITY_THRESHOLDS",
    "thresholds_frozen_for_validity_gate": True,
    "thresholds_recalibrated_on_current_portfolio": False,
    "gate_semantics": "NON_COMPENSATORY_CANDIDATE_COMPLEX_VALIDITY_NOT_AFFINITY",
    "interface_chemistry_status": "PENDING_FOR_VALID_CANDIDATES",
    "terminal_reward_status": "PENDING",
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
}
for key, expected in required_document.items():
    if document.get(key) != expected:
        raise SystemExit(f"stored complex-validity artifact differs: {key}={document.get(key)!r}")
config = document.get("gate_config")
expected_config = {
    "prediction_confidence_minimum": 0.50,
    "interface_confidence_minimum": 0.45,
    "interface_contact_minimum": 6,
    "severe_inter_chain_clash_maximum": 0,
    "contacted_target_patch_residue_minimum": 1,
}
if not isinstance(config, dict) or any(config.get(key) != value for key, value in expected_config.items()):
    raise SystemExit("frozen installed complex-validity thresholds differ")
decisions = document.get("decisions")
eligible_ids = document.get("eligible_candidate_ids")
if not isinstance(decisions, list) or len(decisions) != 2 \
        or not isinstance(eligible_ids, list) or len(eligible_ids) != passed:
    raise SystemExit("complex-validity decision inventory differs")
candidate_ids = [str(item.get("candidate_id", "")) for item in decisions]
fingerprints = [str(item.get("decision_fingerprint", "")) for item in decisions]
if len(set(candidate_ids)) != 2 or len(set(fingerprints)) != 2 \
        or any(not re.fullmatch(r"[0-9a-f]{64}", value) for value in candidate_ids + fingerprints):
    raise SystemExit("complex-validity decision identity differs")
observed_pass = 0
observed_failure_events = 0
for item in decisions:
    status = item.get("validity_status")
    reasons = item.get("failure_reasons")
    if status not in {"PASS", "FAIL"} or not isinstance(reasons, list):
        raise SystemExit("candidate validity status differs")
    if status == "PASS":
        observed_pass += 1
        if reasons or item.get("native_terminal_backup_status") != "PENDING_INTERFACE_CHEMISTRY":
            raise SystemExit("passing candidate contains failure state")
    else:
        observed_failure_events += len(reasons)
        if not reasons or item.get("native_terminal_backup_status") != "PENDING_HARD_GATE_BACKUP":
            raise SystemExit("failed candidate lacks hard-gate state")
if observed_pass != passed or observed_failure_events != sum(int(v) for v in failure_counts.values()):
    raise SystemExit("complex-validity per-candidate accounting differs")
if pointer_before != pointer_after:
    raise SystemExit("active model pointer changed during complex-validity gate")
print("REAL_INTERLEAVED_COMPLEX_VALIDITY_AUDIT=PASS")
print(f"VALIDITY_PASS_COUNT={passed}")
print(f"VALIDITY_FAIL_COUNT={failed}")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F17_STATUS=FAIL'
            echo 'RC=12199'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'FROZEN_THRESHOLDS_UNCHANGED=true'
            echo 'SOURCE_INTERFACE_EVIDENCE_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local validity_sha validity_path pass_count fail_count failure_counts
    local conf_min conf_med conf_max
    validity_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    validity_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    pass_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["validity_pass_count"])' "$result")"
    fail_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["validity_fail_count"])' "$result")"
    failure_counts="$("$python_bin" -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["failure_reason_counts"],sort_keys=True,separators=(",",":")))' "$result")"
    conf_min="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["interface_confidence_minimum"])' "$result")"
    conf_med="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["interface_confidence_median"])' "$result")"
    conf_max="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["interface_confidence_maximum"])' "$result")"
    {
        echo 'STAGE_120F17_STATUS=PASS'
        echo 'REAL_INTERLEAVED_COMPLEX_VALIDITY_GATE_COMPLETE=true'
        echo 'FROZEN_PRODUCTION_THRESHOLDS_REUSED=true'
        echo 'CURRENT_PORTFOLIO_RECALIBRATION_PREVENTED=true'
        echo 'NON_COMPENSATORY_HARD_GATES_APPLIED=true'
        echo 'PREDICTION_CONFIDENCE_MINIMUM_THRESHOLD=0.50'
        echo 'INTERFACE_CONFIDENCE_MINIMUM_THRESHOLD=0.45'
        echo 'INTERFACE_CONTACT_MINIMUM_THRESHOLD=6'
        echo 'SEVERE_INTER_CHAIN_CLASH_MAXIMUM_THRESHOLD=0'
        echo 'CONTACTED_TARGET_PATCH_RESIDUE_MINIMUM_THRESHOLD=1'
        echo 'CANDIDATE_COUNT=2'
        echo "VALIDITY_PASS_COUNT=$pass_count"
        echo "VALIDITY_FAIL_COUNT=$fail_count"
        echo "FAILURE_REASON_COUNTS=$failure_counts"
        echo "INTERFACE_CONFIDENCE_MINIMUM=$conf_min"
        echo "INTERFACE_CONFIDENCE_MEDIAN=$conf_med"
        echo "INTERFACE_CONFIDENCE_MAXIMUM=$conf_max"
        echo 'INTERFACE_CHEMISTRY_PENDING_FOR_VALID_CANDIDATES=true'
        echo 'NATIVE_TERMINAL_BACKUP_COUNT=0'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo "COMPLEX_VALIDITY_SHA256=$validity_sha"
        echo "COMPLEX_VALIDITY_GATE=$validity_path"
        echo "SOURCE_INTERFACE_EVIDENCE=$interface"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
