#!/usr/bin/env bash
set -uo pipefail

# Stage 121R2X: adapt the Generation-4 wave-0 terminal portfolio to the
# audited ESMFold bridge, build its content-addressed workplan, and launch the
# cache-aware ESMFold+DSSP runner in the background.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local esm_fold="${ESM_FOLD:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"
    local mkdssp="${DSSP:-/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp}"
    local physical_gpu_id="${PHYSICAL_GPU_ID:-3}"
    local log_root=/tmp/a_x
    local source_sha=34c859c733b25ebae8f0dc10d0e789f6caa31d1476ce327a1045b0cb8c010640
    local source="$project/cache/generation4_terminal_candidate_portfolios/$source_sha.json"
    local builder="$project/scripts/data/build_mcts_portfolio_esmfold_workplan.py"
    local runner="$project/scripts/run/run_terminal_workplan_esmfold.py"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local build_result="$log_root/121R2X_wave0_esmfold_workplan.json"
    local build_stderr="$log_root/121R2X_wave0_esmfold_workplan.stderr"
    local launch_summary="$log_root/121R2X_LAUNCH_SUMMARY.txt"
    local run_summary="$log_root/121R2X_SUMMARY.txt"
    local nohup_log="$log_root/121R2X_wave0_esmfold.nohup"
    local pid_file="$log_root/121R2X_wave0_esmfold.pid"
    local log_file="$log_root/121R2X_build_and_launch_wave0_esmfold_workplan.log"
    local compat_result="$log_root/121R2X_compatibility_portfolio.json"
    local pointer_before pointer_after compat_path compat_sha workplan workplan_sha request_count
    local adapt_rc=0 build_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$build_stderr"

    for path in "$source" "$builder" "$runner" "$pointer"; do
        if [ ! -f "$path" ]; then
            printf 'STAGE_121R2X_LAUNCH_STATUS=FAIL\nRC=143\nREASON=MISSING:%s\n' "$path" | tee "$launch_summary"
            return 143
        fi
    done
    for path in "$python_bin" "$esm_fold" "$mkdssp"; do
        if [ ! -x "$path" ]; then
            printf 'STAGE_121R2X_LAUNCH_STATUS=FAIL\nRC=143\nREASON=NOT_EXECUTABLE:%s\n' "$path" | tee "$launch_summary"
            return 143
        fi
    done

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    "$python_bin" - "$project" "$source" "$source_sha" "$compat_result" <<'PY' \
        >> "$log_file" 2>&1 || adapt_rc=$?
import hashlib, json, pathlib, re, sys

project = pathlib.Path(sys.argv[1]).resolve()
source_path = pathlib.Path(sys.argv[2]).resolve()
source_sha = sys.argv[3]
result_path = pathlib.Path(sys.argv[4])
source = json.loads(source_path.read_text(encoding="utf-8"))
# Stage 121R2W uses a semantic/content identity embedded in the document and
# filename.  The document also records its own path, so its raw byte digest is
# intentionally not required to equal that identity.
if source.get("contract") != "stage121r2w-generation4-wave0-terminal-candidate-portfolio-v1":
    raise SystemExit("unsupported Generation4 terminal portfolio contract")
if source.get("portfolio_fingerprint") != source_sha:
    raise SystemExit("Generation4 embedded portfolio identity differs")
recorded_portfolio_path = source.get("portfolio_path")
if recorded_portfolio_path is not None and \
        pathlib.Path(str(recorded_portfolio_path)).resolve() != source_path:
    raise SystemExit("Generation4 portfolio path binding differs")
candidates = source.get("candidates")
if source.get("status") != "PASS" or not isinstance(candidates, list) or len(candidates) != 8:
    raise SystemExit("Generation4 selected candidate inventory differs")
if source.get("terminal_information_used_for_selection") is not False:
    raise SystemExit("terminal information leakage detected")

adapted_candidates = []
sequence_to_ids = {}
for item in candidates:
    sequence = str(item.get("sequence", ""))
    candidate_id = str(item.get("request_id", ""))
    if not re.fullmatch(r"[ACDEFGHIKLMNPQRSTVWY]+", sequence):
        raise SystemExit("invalid candidate sequence")
    if not re.fullmatch(r"[0-9a-f]{64}", candidate_id):
        raise SystemExit("invalid candidate identity")
    record = dict(item)
    record["candidate_id"] = candidate_id
    record["native_terminal_backup_status"] = "PENDING_STRUCTURE_TRUTH"
    adapted_candidates.append(record)
    sequence_to_ids.setdefault(sequence, []).append(candidate_id)

monomer_requests = []
for sequence, candidate_ids in sorted(sequence_to_ids.items()):
    request_id = hashlib.sha256(("generation4-wave0-esmfold\0" + sequence).encode()).hexdigest()
    monomer_requests.append({
        "request_id": request_id,
        "sequence": sequence,
        "candidate_ids": sorted(candidate_ids),
        "execution_status": "PENDING",
    })

portfolio = {
    "contract": "mcts-terminal-candidate-portfolio-v1",
    "bridge_contract": "generation4-wave0-terminal-portfolio-compatibility-v1",
    "target_id": source.get("target_id", "pdl1_generic_v1"),
    "portfolio_fingerprint": source_sha,
    "source_generation4_portfolio_sha256": source_sha,
    "source_wave_index": 0,
    "config": {
        "esmfold_num_recycles": 4,
        "esmfold_chunk_size": 128,
        "esmfold_max_tokens_per_batch": 1024,
    },
    "selected_candidate_count": len(adapted_candidates),
    "unique_monomer_sequence_count": len(monomer_requests),
    "candidates": adapted_candidates,
    "monomer_requests": monomer_requests,
    "monomer_evaluation_status": "PENDING_ESMFOLD",
    "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
}
payload = json.dumps(portfolio, sort_keys=True, separators=(",", ":")).encode()
digest = hashlib.sha256(payload).hexdigest()
root = project / "cache" / "mcts_terminal_candidate_portfolios"
root.mkdir(parents=True, exist_ok=True)
path = root / f"{digest}.json"
if path.exists() and path.read_bytes() != payload:
    raise SystemExit("compatibility portfolio content-address collision")
path.write_bytes(payload)
result = {"status":"PASS", "artifact_sha256":digest, "cache_path":str(path),
          "selected_candidate_count":len(adapted_candidates),
          "unique_monomer_sequence_count":len(monomer_requests)}
result_path.write_text(json.dumps(result, sort_keys=True)+"\n", encoding="utf-8")
print("GENERATION4_ESMFOLD_PORTFOLIO_ADAPTER=PASS")
PY

    if [ "$adapt_rc" -eq 0 ]; then
        compat_path="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$compat_result")"
        compat_sha="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$compat_result")"
        PYTHONPATH="$project/src" "$python_bin" "$builder" \
            --project-root "$project" --portfolio "$compat_path" --write \
            > "$build_result" 2> "$build_stderr" || build_rc=$?
    else
        build_rc=1
    fi

    if [ "$build_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$build_result" "$compat_sha" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib, json, pathlib, re, sys
project = pathlib.Path(sys.argv[1]).resolve()
result = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
portfolio_sha = sys.argv[3]
if result.get("status") != "PASS" or result.get("selected_candidate_count") != 8:
    raise SystemExit("ESMFold workplan result differs")
count = int(result.get("monomer_prediction_request_count", -1))
if count < 1 or count > 8:
    raise SystemExit("ESMFold request count differs")
digest = str(result.get("artifact_sha256", ""))
path = pathlib.Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache" / "mcts_portfolio_esmfold_workplans").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("ESMFold workplan content address differs")
doc = json.loads(path.read_text(encoding="utf-8"))
if doc.get("contract") != "packing-bound-structure-terminal-workplan-v1" \
        or doc.get("source_mcts_terminal_portfolio_sha256") != portfolio_sha:
    raise SystemExit("ESMFold workplan source binding differs")
print("GENERATION4_WAVE0_ESMFOLD_WORKPLAN_AUDIT=PASS")
PY
    fi

    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    cat "$build_stderr" >> "$log_file" 2>/dev/null || true
    if [ "$adapt_rc" -ne 0 ] || [ "$build_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ] \
            || [ "$pointer_before" != "$pointer_after" ]; then
        {
            echo 'STAGE_121R2X_LAUNCH_STATUS=FAIL'
            echo 'RC=143'
            echo "ADAPT_RC=$adapt_rc"
            echo "BUILD_RC=$build_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'MODEL_AND_CHECKPOINT_CHANGED=false'
            echo 'TRAINING_RESUMED=false'
            echo "LOG=$log_file"
        } | tee "$launch_summary"
        return 143
    fi

    workplan="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$build_result")"
    workplan_sha="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$build_result")"
    request_count="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["monomer_prediction_request_count"])' "$build_result")"

    nohup bash -c '
set -uo pipefail
project="$1"; python_bin="$2"; runner="$3"; workplan="$4"; esm_fold="$5"; mkdssp="$6"; gpu="$7"; run_summary="$8"; log_root="$9"
result="$log_root/121R2X_wave0_esmfold_run.json"
stderr_file="$log_root/121R2X_wave0_esmfold_run.stderr"
rc=0
CUDA_VISIBLE_DEVICES="$gpu" PYTHONPATH="$project/src" "$python_bin" "$runner" \
  --project-root "$project" --terminal-workplan "$workplan" \
  --esm-fold "$esm_fold" --mkdssp "$mkdssp" --work-root "$log_root" \
  --physical-gpu-id "$gpu" --request-limit 0 --timeout 7200 --write \
  > "$result" 2> "$stderr_file" || rc=$?
if [ "$rc" -eq 0 ]; then
  cat > "$run_summary" <<EOF
STAGE_121R2X_STATUS=PASS
WAVE0_ESMFOLD_AND_DSSP_COMPLETE=true
TERMINAL_WORKPLAN=$workplan
RESULT=$result
ESMFOLD_EXECUTED=true
DSSP_EXECUTED=true
BOLTZ_EXECUTED=false
NATIVE_BACKUP_EXECUTED=false
REPLAY_BUILT=false
TRAINING_RESUMED=false
NEXT_STAGE=121R2Y_EVALUATE_WAVE0_MONOMER_GATE_AND_BUILD_BOLTZ_WORKPLAN
EOF
else
  cat > "$run_summary" <<EOF
STAGE_121R2X_STATUS=FAIL
RC=$rc
REASON=ESMFOLD_RUN_FAILED
RESULT=$result
STDERR=$stderr_file
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
fi
exit "$rc"
' _ "$project" "$python_bin" "$runner" "$workplan" "$esm_fold" "$mkdssp" \
        "$physical_gpu_id" "$run_summary" "$log_root" > "$nohup_log" 2>&1 &
    local pid=$!
    echo "$pid" > "$pid_file"
    {
        echo 'STAGE_121R2X_LAUNCH_STATUS=PASS'
        echo 'GENERATION4_WAVE0_ESMFOLD_WORKPLAN_READY=true'
        echo 'BACKGROUND_ESMFOLD_AND_DSSP_LAUNCHED=true'
        echo "PID=$pid"
        echo "PID_FILE=$pid_file"
        echo "NOHUP_LOG=$nohup_log"
        echo "RUN_SUMMARY=$run_summary"
        echo 'SELECTED_CANDIDATE_COUNT=8'
        echo "MONOMER_REQUEST_COUNT=$request_count"
        echo "ESMFOLD_WORKPLAN=$workplan"
        echo "ESMFOLD_WORKPLAN_SHA256=$workplan_sha"
        echo "PHYSICAL_GPU_ID=$physical_gpu_id"
        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
        echo 'MODEL_AND_CHECKPOINT_CHANGED=false'
        echo 'TRAINING_RESUMED=false'
        echo 'NEXT_STAGE_AFTER_PASS=121R2Y_EVALUATE_WAVE0_MONOMER_GATE_AND_BUILD_BOLTZ_WORKPLAN'
    } | tee "$launch_summary"
}

main "$@"
