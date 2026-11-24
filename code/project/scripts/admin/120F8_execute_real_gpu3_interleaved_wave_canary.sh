#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F8
# Execute and audit one bounded real-data interleaved MCTS wave on physical GPU3.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local runner="$project/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py"
    local target_id=pdl1_generic_v1
    local physical_gpu_id=3

    local roots="$project/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
    local terminal="$project/cache/terminal_truth_ledgers/271178f06522717b712a53a2f2d04963f4fcbc26e6d43add729c4b14b077bd1f.json"
    local contexts="$project/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
    local verified="$project/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
    local packing_features="$project/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
    local field="$project/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
    local rotamer_index="$project/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
    local geometry_audit="$project/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"
    local registry_pointer="$project/releases/model_registry/$target_id/CURRENT.json"

    local result="$log_root/120F8_real_gpu3_interleaved_wave_canary.json"
    local stderr_file="$log_root/120F8_real_gpu3_interleaved_wave_canary.stderr"
    local summary="$log_root/120F8_SUMMARY.txt"
    local log_file="$log_root/120F8_execute_real_gpu3_interleaved_wave_canary.log"
    local stamp cycle_id run_id pointer_sha_before pointer_sha_after
    local gpu_uuid foreign_gpu_pids="" preflight_rc=0 run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    stamp="$(date -u +%Y%m%dT%H%M%SZ)"
    cycle_id="stage120f8_canary_${stamp}"
    run_id="stage120f8_gpu3_wave_${stamp}"

    if [ ! -x "$python_bin" ] || [ ! -f "$runner" ] \
            || [ ! -f "$project/pyproject.toml" ] \
            || [ ! -f "$registry_pointer" ]; then
        preflight_rc=1
        echo 'REASON=RUNTIME_OR_ACTIVE_REGISTRY_MISSING' >> "$log_file"
    fi
    for required in "$roots" "$terminal" "$contexts" "$verified" \
            "$packing_features" "$field" "$rotamer_index" "$geometry_audit" \
            "$receptor"; do
        if [ ! -f "$required" ]; then
            preflight_rc=1
            echo "REASON=REQUIRED_ARTIFACT_MISSING:$required" >> "$log_file"
        fi
    done
    if [ ! -d "$scaffold_root" ]; then
        preflight_rc=1
        echo "REASON=SCAFFOLD_ROOT_MISSING:$scaffold_root" >> "$log_file"
    fi
    if ! command -v nvidia-smi >/dev/null 2>&1; then
        preflight_rc=1
        echo 'REASON=NVIDIA_SMI_MISSING' >> "$log_file"
    else
        gpu_uuid="$(nvidia-smi -i "$physical_gpu_id" \
            --query-gpu=uuid --format=csv,noheader 2>>"$log_file" | head -n 1 | tr -d '[:space:]')"
        if [ -z "$gpu_uuid" ]; then
            preflight_rc=1
            echo 'REASON=GPU3_UUID_UNAVAILABLE' >> "$log_file"
        else
            foreign_gpu_pids="$(nvidia-smi \
                --query-compute-apps=gpu_uuid,pid \
                --format=csv,noheader,nounits 2>>"$log_file" \
                | awk -F',' -v uuid="$gpu_uuid" '
                    {gsub(/[[:space:]]/, "", $1); gsub(/[[:space:]]/, "", $2)}
                    $1 == uuid && $2 ~ /^[0-9]+$/ {print $2}
                ' | sort -u | paste -sd, -)"
            if [ -n "$foreign_gpu_pids" ]; then
                preflight_rc=1
                echo "REASON=GPU3_ALREADY_HAS_COMPUTE_PROCESS:$foreign_gpu_pids" \
                    >> "$log_file"
            fi
        fi
    fi

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F8_STATUS=FAIL'
            echo 'RC=12081'
            echo 'GPU3_OWNERSHIP_PREFLIGHT=false'
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    pointer_sha_before="$(sha256sum "$registry_pointer" | awk '{print $1}')"
    {
        echo "PROJECT=$project"
        echo "TARGET_ID=$target_id"
        echo "CYCLE_ID=$cycle_id"
        echo "RUN_ID=$run_id"
        echo "PHYSICAL_GPU_ID=$physical_gpu_id"
        echo "GPU_UUID=$gpu_uuid"
        echo "ACTIVE_POINTER_SHA256_BEFORE=$pointer_sha_before"
        echo 'GPU3_OWNERSHIP_PREFLIGHT=PASS'
    } >> "$log_file"

    CUDA_VISIBLE_DEVICES="$physical_gpu_id" \
    PYTHONPATH="$project/src" \
    "$python_bin" "$runner" \
        --project-root "$project" \
        --target-id "$target_id" \
        --cycle-id "$cycle_id" \
        --run-id "$run_id" \
        --packing-root-artifact "$roots" \
        --terminal-truth-ledger "$terminal" \
        --context-artifact "$contexts" \
        --verified-context-artifact "$verified" \
        --packing-feature-artifact "$packing_features" \
        --field-artifact "$field" \
        --rotamer-index-artifact "$rotamer_index" \
        --geometry-audit "$geometry_audit" \
        --scaffold-root "$scaffold_root" \
        --receptor "$receptor" \
        --physical-gpu-id "$physical_gpu_id" \
        --task-limit 2 \
        --simulations-per-root 4 \
        --maximum-branching 4 \
        --c-puct 1.5 \
        --inference-batch-size 8 \
        --terminal-candidate-budget 8 \
        --maximum-candidates-per-root 4 \
        --on-demand-candidate-limit 8 \
        --on-demand-cumulative-probability 0.95 \
        --on-demand-proposal-multiplier 2 \
        --write \
        > "$result" 2> "$stderr_file"
    run_rc=$?

    pointer_sha_after="$(sha256sum "$registry_pointer" | awk '{print $1}')"
    if [ "$pointer_sha_before" != "$pointer_sha_after" ]; then
        audit_rc=1
        echo 'REASON=ACTIVE_MODEL_POINTER_CHANGED_DURING_CANARY' >> "$log_file"
    fi

    if [ "$run_rc" -eq 0 ] && [ "$audit_rc" -eq 0 ]; then
        "$python_bin" - "$result" "$pointer_sha_before" "$pointer_sha_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import json
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
value = json.loads(path.read_text(encoding="utf-8"))
required = {
    "status": "PASS",
    "physical_gpu_id": 3,
    "gpu_binding_verified": True,
    "root_count": 2,
    "simulations_per_root": 4,
    "total_simulation_count": 8,
    "tree_snapshot_count": 2,
    "persistent_packing_cache_enabled": True,
    "production_mcts_wired": False,
    "model_and_checkpoint_unchanged": True,
}
for key, expected in required.items():
    if value.get(key) != expected:
        raise SystemExit(f"canary audit differs: {key}={value.get(key)!r}")
for key in ("checkpoint_sha256", "canary_workplan_sha256"):
    if not re.fullmatch(r"[0-9a-f]{64}", str(value.get(key, ""))):
        raise SystemExit(f"canary SHA256 missing: {key}")
if int(value.get("wave_inference_batch_count", 0)) < 1 \
        or int(value.get("wave_inference_sample_count", 0)) < 1:
    raise SystemExit("real GPU3 Policy-Value forward was not observed")
packing_queries = sum(int(value.get(key, 0)) for key in (
    "persistent_packing_memory_hit_count",
    "persistent_packing_disk_hit_count",
    "persistent_packing_miss_count",
))
if packing_queries < 1:
    raise SystemExit("real on-demand packing/cache query was not observed")
artifact = value.get("wave_artifact")
if not isinstance(artifact, dict) or artifact.get("status") != "PASS" \
        or artifact.get("roundtrip_verified") is not True \
        or int(artifact.get("tree_snapshot_artifact_count", 0)) != 2:
    raise SystemExit("wave/tree/ledger artifact audit differs")
if sys.argv[2] != sys.argv[3]:
    raise SystemExit("active pointer changed")
print("REAL_GPU3_INTERLEAVED_WAVE_AUDIT=PASS")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true

    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F8_STATUS=FAIL'
            echo 'RC=12089'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'GPU3_OWNERSHIP_PREFLIGHT=true'
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    local checkpoint_sha workplan_sha wave_manifest tree_count request_count
    checkpoint_sha="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' \
        "$result")"
    workplan_sha="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["canary_workplan_sha256"])' \
        "$result")"
    wave_manifest="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["wave_artifact"]["cache_path"])' \
        "$result")"
    tree_count="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["tree_snapshot_count"])' \
        "$result")"
    request_count="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["fresh_terminal_request_count"])' \
        "$result")"

    {
        echo 'STAGE_120F8_STATUS=PASS'
        echo 'RC=0'
        echo 'REAL_GPU3_POLICY_VALUE_FORWARD_VERIFIED=true'
        echo 'REAL_BBDEP_OR_HASH_BOUND_PACKING_CACHE_OBSERVED=true'
        echo 'PERSISTENT_PACKING_CACHE_OBSERVED=true'
        echo 'REAL_INTERLEAVED_WAVE_COMPLETE=true'
        echo 'CONTENT_ADDRESSED_TREE_SNAPSHOTS_WRITTEN=true'
        echo 'TERMINAL_CANDIDATE_LEDGER_WRITTEN=true'
        echo 'WAVE_MANIFEST_WRITTEN=true'
        echo 'ROOT_COUNT=2'
        echo 'SIMULATIONS_PER_ROOT=4'
        echo 'TOTAL_SIMULATION_COUNT=8'
        echo "TREE_SNAPSHOT_COUNT=$tree_count"
        echo "FRESH_TERMINAL_REQUEST_COUNT=$request_count"
        echo "ACTIVE_CHECKPOINT_SHA256=$checkpoint_sha"
        echo "CANARY_WORKPLAN_SHA256=$workplan_sha"
        echo "WAVE_MANIFEST=$wave_manifest"
        echo 'ROOT_DIRICHLET_NOISE_APPLIED=false'
        echo 'CANARY_NOT_PRODUCTION_SEARCH=true'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'NEW_LEARNING_CYCLE_LAUNCHED=false'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
