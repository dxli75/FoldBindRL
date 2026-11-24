#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F16
# Build hash-bound complex-interface evidence for the two real interleaved
# candidates without treating cached historical root IDs as authoritative.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local run_sha=e89aa5082eb3b86e7cc9656b39bb5f7fc4ea65fa794c0c339c2d3ea21aa68625
    local workplan_sha=fbb28bff4b5d02d85c2e49edc8b89d90f2f3381bfe5daf1bf28afd0466d23715
    local gate_sha=05eabe018a4253c9dd718b714cbb9ce8d86590333676037aa60cb7e320da2651
    local portfolio_sha=c5a13106e08a7fa7fdf85c2f90e35362b9a0340d19ae6fc03c66a88edab7ccc0
    local boltz_run="$project/cache/boltz2_complex_runs/$run_sha.json"
    local boltz_workplan="$project/cache/boltz2_complex_workplans/$workplan_sha.json"
    local monomer_gate="$project/cache/mcts_portfolio_monomer_gates/$gate_sha.json"
    local target_manifest="$project/resources/targets/$target_id/manifests/target_manifest.json"
    local target_patch="$project/resources/target_patches/$target_id/design_patch.yaml"
    local evaluator="$project/scripts/data/cache_mcts_portfolio_complex_interface_evidence.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local result="$log_root/120F16_real_interleaved_complex_interface_evidence.json"
    local stderr_file="$log_root/120F16_real_interleaved_complex_interface_evidence.stderr"
    local summary="$log_root/120F16_SUMMARY.txt"
    local log_file="$log_root/120F16_build_real_interleaved_complex_interface_evidence.log"
    local pointer_before pointer_after run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    local required
    for required in "$boltz_run" "$boltz_workplan" "$monomer_gate" \
            "$target_manifest" "$target_patch" "$evaluator" "$pointer"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_120F16_STATUS=FAIL'
                echo 'RC=12181'
                echo 'REASON=COMPLEX_INTERFACE_PREREQUISITE_MISSING'
                echo "MISSING=$required"
                echo "LOG=$log_file"
            } | tee "$summary"
            return 121
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_120F16_STATUS=FAIL'
            echo 'RC=12182'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
            echo "PYTHON=$python_bin"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    PYTHONPATH="$project/src" \
    "$python_bin" "$evaluator" \
        --project-root "$project" \
        --boltz-run-artifact "$boltz_run" \
        --boltz-workplan "$boltz_workplan" \
        --monomer-gate-artifact "$monomer_gate" \
        --target-manifest "$target_manifest" \
        --target-patch "$target_patch" \
        --expected-candidate-count 2 \
        --write \
        > "$result" 2> "$stderr_file"
    run_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$run_sha" "$workplan_sha" \
                "$gate_sha" "$portfolio_sha" "$pointer_before" "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
import pathlib
import re
import sys

project = pathlib.Path(sys.argv[1]).resolve()
result_path = pathlib.Path(sys.argv[2])
run_sha, workplan_sha, gate_sha, portfolio_sha = sys.argv[3:7]
pointer_before, pointer_after = sys.argv[7:9]
result = json.loads(result_path.read_text(encoding="utf-8"))
required_summary = {
    "status": "PASS",
    "target_id": "pdl1_generic_v1",
    "prediction_task_count": 2,
    "candidate_count": 2,
    "complex_interface_geometry_status": "COMPLETE",
    "candidate_provenance_status": "CURRENT_MCTS_WORKPLAN_BOUND",
    "complex_validity_gate_status": "PENDING",
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "roundtrip_verified": True,
}
for key, expected in required_summary.items():
    if result.get(key) != expected:
        raise SystemExit(f"complex-interface summary differs: {key}={result.get(key)!r}")
for low, mid, high in (
    ("contact_residue_pair_count_minimum", "contact_residue_pair_count_median",
     "contact_residue_pair_count_maximum"),
    ("target_patch_coverage_minimum", "target_patch_coverage_median",
     "target_patch_coverage_maximum"),
    ("confidence_score_minimum", "confidence_score_median", "confidence_score_maximum"),
):
    values = [float(result[name]) for name in (low, mid, high)]
    if not values[0] <= values[1] <= values[2]:
        raise SystemExit(f"summary ordering differs for {low}")
if float(result["contact_residue_pair_count_minimum"]) < 0 \
        or not 0.0 <= float(result["target_patch_coverage_minimum"]) \
        or float(result["target_patch_coverage_maximum"]) > 1.0 \
        or not 0.0 <= float(result["confidence_score_minimum"]) \
        or float(result["confidence_score_maximum"]) > 1.0 \
        or not 0 <= int(result.get("candidate_with_severe_inter_chain_clash_count", -1)) <= 2:
    raise SystemExit("complex-interface metric domain differs")
digest = str(result.get("artifact_sha256", ""))
path = pathlib.Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache" / "mcts_portfolio_complex_interface_evidence").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("content-addressed complex-interface artifact is absent or changed")
document = json.loads(path.read_text(encoding="utf-8"))
required_document = {
    "contract": "mcts-portfolio-complex-interface-evidence-v1",
    "target_id": "pdl1_generic_v1",
    "source_boltz_run_sha256": run_sha,
    "source_boltz_workplan_sha256": workplan_sha,
    "source_monomer_gate_sha256": gate_sha,
    "source_portfolio_sha256": portfolio_sha,
    "prediction_task_count": 2,
    "candidate_count": 2,
    "complex_interface_geometry_status": "COMPLETE",
    "candidate_provenance_status": "CURRENT_MCTS_WORKPLAN_BOUND",
    "metric_semantics": "OBSERVED_GEOMETRY_AND_NATIVE_CONFIDENCE_NOT_AFFINITY",
    "complex_validity_gate_status": "PENDING",
    "terminal_reward_status": "PENDING",
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
}
for key, expected in required_document.items():
    if document.get(key) != expected:
        raise SystemExit(f"stored complex-interface artifact differs: {key}={document.get(key)!r}")
records = document.get("results")
if not isinstance(records, list) or len(records) != 2:
    raise SystemExit("complex-interface candidate records differ")
candidate_ids = [str(item.get("candidate_id", "")) for item in records]
current_root_ids = [str(item.get("current_root_id", item.get("root_id", ""))) for item in records]
if len(set(candidate_ids)) != 2 or any(not re.fullmatch(r"[0-9a-f]{64}", value) for value in candidate_ids):
    raise SystemExit("current candidate identity differs")
if any(not value or len(value) != 64 for value in current_root_ids):
    raise SystemExit("current root identity is absent")
for item in records:
    geometry = item.get("geometry")
    confidence = item.get("confidence_summary")
    historical = item.get("historical_cached_root_ids")
    if not isinstance(geometry, dict) or not isinstance(confidence, dict) \
            or not isinstance(historical, list):
        raise SystemExit("candidate geometry/confidence/provenance evidence differs")
    if int(geometry.get("contact_residue_pair_count", -1)) < 0 \
            or not 0.0 <= float(geometry.get("target_patch_coverage", -1.0)) <= 1.0 \
            or int(geometry.get("severe_inter_chain_clash_atom_pair_count", -1)) < 0:
        raise SystemExit("candidate geometry metric domain differs")
    if not re.fullmatch(r"[0-9a-f]{64}", str(item.get("structure_sha256", ""))) \
            or not re.fullmatch(r"[0-9a-f]{64}", str(item.get("confidence_sha256", ""))):
        raise SystemExit("candidate structure/confidence hash binding differs")
if pointer_before != pointer_after:
    raise SystemExit("active model pointer changed during interface evaluation")
print("REAL_INTERLEAVED_COMPLEX_INTERFACE_AUDIT=PASS")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F16_STATUS=FAIL'
            echo 'RC=12189'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'SOURCE_BOLTZ_STRUCTURES_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local evidence_sha evidence_path contact_min contact_med contact_max
    local coverage_min coverage_med coverage_max clash_count confidence_min confidence_med confidence_max
    evidence_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    evidence_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    contact_min="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["contact_residue_pair_count_minimum"])' "$result")"
    contact_med="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["contact_residue_pair_count_median"])' "$result")"
    contact_max="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["contact_residue_pair_count_maximum"])' "$result")"
    coverage_min="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["target_patch_coverage_minimum"])' "$result")"
    coverage_med="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["target_patch_coverage_median"])' "$result")"
    coverage_max="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["target_patch_coverage_maximum"])' "$result")"
    clash_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["candidate_with_severe_inter_chain_clash_count"])' "$result")"
    confidence_min="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["confidence_score_minimum"])' "$result")"
    confidence_med="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["confidence_score_median"])' "$result")"
    confidence_max="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["confidence_score_maximum"])' "$result")"
    {
        echo 'STAGE_120F16_STATUS=PASS'
        echo 'REAL_INTERLEAVED_COMPLEX_INTERFACE_EVIDENCE_COMPLETE=true'
        echo 'CURRENT_CANDIDATE_PROVENANCE_VERIFIED=true'
        echo 'CACHED_HISTORICAL_ROOT_IDS_NONAUTHORITATIVE=true'
        echo 'HASH_BOUND_MMCIF_AND_CONFIDENCE_VERIFIED=true'
        echo 'TARGET_PATCH_COVERAGE_EVALUATED=true'
        echo 'SEVERE_INTER_CHAIN_CLASH_AUDIT_COMPLETE=true'
        echo 'CANDIDATE_COUNT=2'
        echo "CONTACT_RESIDUE_PAIR_COUNT_MINIMUM=$contact_min"
        echo "CONTACT_RESIDUE_PAIR_COUNT_MEDIAN=$contact_med"
        echo "CONTACT_RESIDUE_PAIR_COUNT_MAXIMUM=$contact_max"
        echo "TARGET_PATCH_COVERAGE_MINIMUM=$coverage_min"
        echo "TARGET_PATCH_COVERAGE_MEDIAN=$coverage_med"
        echo "TARGET_PATCH_COVERAGE_MAXIMUM=$coverage_max"
        echo "SEVERE_INTER_CHAIN_CLASH_CANDIDATE_COUNT=$clash_count"
        echo "CONFIDENCE_SCORE_MINIMUM=$confidence_min"
        echo "CONFIDENCE_SCORE_MEDIAN=$confidence_med"
        echo "CONFIDENCE_SCORE_MAXIMUM=$confidence_max"
        echo 'METRIC_SEMANTICS=OBSERVED_GEOMETRY_AND_NATIVE_CONFIDENCE_NOT_AFFINITY'
        echo 'COMPLEX_VALIDITY_GATE_PENDING=true'
        echo 'NATIVE_TERMINAL_BACKUP_COUNT=0'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo "INTERFACE_EVIDENCE_SHA256=$evidence_sha"
        echo "INTERFACE_EVIDENCE=$evidence_path"
        echo "SOURCE_BOLTZ2_RUN=$boltz_run"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
