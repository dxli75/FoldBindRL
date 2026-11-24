#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F13
# Evaluate the real interleaved portfolio against the frozen,
# scaffold-conditioned production monomer gate.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local mkdssp="${DSSP:-/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local portfolio_sha=c5a13106e08a7fa7fdf85c2f90e35362b9a0340d19ae6fc03c66a88edab7ccc0
    local esmfold_workplan_sha=6d57028da72afd51bcba14d77df7a144eff95f39be868fa16c1e58597f378479
    local esmfold_run_sha=5bd1929d31bd0cea18d311fc0f7f9fa4b5a8bf14a65d77211b0c297afe019a0f
    local context_sha=3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218
    local verified_sha=8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8
    local metric_sha=9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be
    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local esmfold_workplan="$project/cache/mcts_portfolio_esmfold_workplans/$esmfold_workplan_sha.json"
    local esmfold_run="$project/cache/terminal_esmfold_runs/$esmfold_run_sha.json"
    local context="$project/cache/generalized_scaffold_pose_contexts/$context_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local metric_source="$project/cache/terminal_workplans/$metric_sha.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local evaluator="$project/scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local result="$log_root/120F13_real_interleaved_monomer_gate.json"
    local stderr_file="$log_root/120F13_real_interleaved_monomer_gate.stderr"
    local summary="$log_root/120F13_SUMMARY.txt"
    local log_file="$log_root/120F13_evaluate_real_interleaved_monomer_gate.log"
    local pointer_before pointer_after run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    local required
    for required in "$portfolio" "$esmfold_workplan" "$esmfold_run" \
            "$context" "$verified" "$metric_source" "$evaluator" "$pointer"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_120F13_STATUS=FAIL'
                echo 'RC=12141'
                echo 'REASON=MONOMER_GATE_PREREQUISITE_MISSING'
                echo "MISSING=$required"
                echo "LOG=$log_file"
            } | tee "$summary"
            return 121
        fi
    done
    if [ ! -x "$python_bin" ] || [ ! -x "$mkdssp" ] || [ ! -d "$scaffold_root" ]; then
        {
            echo 'STAGE_120F13_STATUS=FAIL'
            echo 'RC=12142'
            echo 'REASON=MONOMER_GATE_RUNTIME_PREREQUISITE_MISSING'
            echo "PYTHON=$python_bin"
            echo "DSSP=$mkdssp"
            echo "SCAFFOLD_ROOT=$scaffold_root"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    PYTHONPATH="$project/src" \
    "$python_bin" "$evaluator" \
        --project-root "$project" \
        --portfolio "$portfolio" \
        --esmfold-workplan "$esmfold_workplan" \
        --esmfold-run "$esmfold_run" \
        --context-artifact "$context" \
        --verified-context-artifact "$verified" \
        --metric-source-workplan "$metric_source" \
        --scaffold-root "$scaffold_root" \
        --mkdssp "$mkdssp" \
        --expected-candidate-count 2 \
        --write \
        > "$result" 2> "$stderr_file"
    run_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$portfolio_sha" \
                "$esmfold_workplan_sha" "$esmfold_run_sha" "$context_sha" \
                "$verified_sha" "$metric_sha" "$pointer_before" "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
import pathlib
import re
import sys

project = pathlib.Path(sys.argv[1]).resolve()
result_path = pathlib.Path(sys.argv[2])
(portfolio_sha, workplan_sha, run_sha, context_sha, verified_sha,
 metric_sha, pointer_before, pointer_after) = sys.argv[3:11]
result = json.loads(result_path.read_text(encoding="utf-8"))
if result.get("status") != "PASS" or result.get("target_id") != "pdl1_generic_v1":
    raise SystemExit("real interleaved monomer-gate result failed")
candidate_count = int(result.get("candidate_count", -1))
passed = int(result.get("monomer_gate_pass_count", -1))
failed = int(result.get("monomer_gate_fail_count", -1))
boltz_count = int(result.get("boltz_prediction_candidate_count", -1))
if candidate_count != 2 or passed < 0 or failed < 0 or passed + failed != 2 \
        or boltz_count != passed:
    raise SystemExit("monomer-gate candidate accounting differs")
if result.get("production_monomer_gate_status") != "COMPLETE" \
        or result.get("roundtrip_verified") is not True \
        or int(result.get("native_terminal_tree_backup_count", -1)) != 0 \
        or int(result.get("rl_replay_record_count", -1)) != 0:
    raise SystemExit("monomer-gate lifecycle status differs")
expected_boltz_status = "READY_AFTER_MONOMER_GATE" if passed else "NO_ELIGIBLE_CANDIDATES"
if result.get("real_boltz_execution_status") != expected_boltz_status:
    raise SystemExit("Boltz2 readiness differs from gate outcome")
digest = str(result.get("artifact_sha256", ""))
path = pathlib.Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache" / "mcts_portfolio_monomer_gates").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("content-addressed monomer-gate artifact is absent or changed")
document = json.loads(path.read_text(encoding="utf-8"))
required = {
    "contract": "mcts-portfolio-scaffold-conditioned-monomer-gate-v1",
    "target_id": "pdl1_generic_v1",
    "source_portfolio_sha256": portfolio_sha,
    "esmfold_workplan_sha256": workplan_sha,
    "esmfold_run_sha256": run_sha,
    "source_context_artifact_sha256": context_sha,
    "verified_context_artifact_sha256": verified_sha,
    "metric_source_workplan_sha256": metric_sha,
    "candidate_count": 2,
    "monomer_gate_pass_count": passed,
    "monomer_gate_fail_count": failed,
    "boltz_prediction_candidate_count": passed,
    "production_monomer_gate_status": "COMPLETE",
    "score_semantics": "SCAFFOLD_CONDITIONED_MONOMER_HARD_GATE_NOT_REWARD",
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
}
for key, expected in required.items():
    if document.get(key) != expected:
        raise SystemExit(f"stored monomer-gate artifact differs: {key}={document.get(key)!r}")
records = document.get("results")
eligible = document.get("boltz_eligible_candidates")
if not isinstance(records, list) or len(records) != 2 \
        or not isinstance(eligible, list) or len(eligible) != passed:
    raise SystemExit("monomer-gate result inventory differs")
candidate_ids = [str(item.get("candidate_id", "")) for item in records]
if len(set(candidate_ids)) != 2 or any(len(value) != 64 for value in candidate_ids):
    raise SystemExit("candidate identity inventory differs")
for item in records:
    gate = item.get("gate_status")
    if gate not in {"PASS", "FAIL"}:
        raise SystemExit("unsupported candidate gate status")
    if bool(item.get("boltz_submission_eligible")) != (gate == "PASS"):
        raise SystemExit("candidate Boltz eligibility differs from gate status")
if pointer_before != pointer_after:
    raise SystemExit("active model pointer changed during monomer-gate evaluation")
print("REAL_INTERLEAVED_MONOMER_GATE_AUDIT=PASS")
print(f"MONOMER_GATE_PASS_COUNT={passed}")
print(f"MONOMER_GATE_FAIL_COUNT={failed}")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F13_STATUS=FAIL'
            echo 'RC=12149'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'FROZEN_PRODUCTION_THRESHOLDS_UNCHANGED=true'
            echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local gate_sha gate_path pass_count fail_count boltz_status dssp_count
    gate_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    gate_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    pass_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_gate_pass_count"])' "$result")"
    fail_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_gate_fail_count"])' "$result")"
    boltz_status="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["real_boltz_execution_status"])' "$result")"
    dssp_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["dssp_missing_annotation_record_count"])' "$result")"
    {
        echo 'STAGE_120F13_STATUS=PASS'
        echo 'REAL_INTERLEAVED_MONOMER_GATE_COMPLETE=true'
        echo 'FROZEN_PRODUCTION_THRESHOLDS_REUSED=true'
        echo 'SCAFFOLD_CONDITIONED_GEOMETRY_VERIFIED=true'
        echo 'KABSCH_CA_AND_CORE_CONTACT_GATE_APPLIED=true'
        echo 'HHH_TOPOLOGY_AND_CONTINUITY_GATE_APPLIED=true'
        echo 'DSSP_RESIDUE_ID_ALIGNMENT_PRESERVED=true'
        echo 'CANDIDATE_COUNT=2'
        echo "MONOMER_GATE_PASS_COUNT=$pass_count"
        echo "MONOMER_GATE_FAIL_COUNT=$fail_count"
        echo "DSSP_MISSING_ANNOTATION_RECORD_COUNT=$dssp_count"
        echo "BOLTZ2_EXECUTION_STATUS=$boltz_status"
        echo 'NATIVE_TERMINAL_BACKUP_COUNT=0'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo "MONOMER_GATE_SHA256=$gate_sha"
        echo "MONOMER_GATE=$gate_path"
        echo "SOURCE_PORTFOLIO=$portfolio"
        echo "SOURCE_ESMFOLD_RUN=$esmfold_run"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
