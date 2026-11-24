#!/usr/bin/env bash
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local mkdssp="${DSSP:-/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp}"
    local tmp=/tmp/a_x
    local compat_result="$tmp/121R2X_compatibility_portfolio.json"
    local esm_workplan="$project/cache/mcts_portfolio_esmfold_workplans/625c919ce40a1e135a19be7cdd7fd8928930531a776e03fbaafbbb46a8256774.json"
    local esm_run="$project/cache/terminal_esmfold_runs/4fa2ddae119857bac5a615d921049c59b80fa57955ea93d10ffe616c29a6effe.json"
    local context="$project/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
    local verified="$project/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
    local metric="$project/cache/terminal_workplans/9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be.json"
    local scaffold="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local target_manifest="$project/resources/targets/pdl1_generic_v1/manifests/target_manifest.json"
    local evaluator="$project/scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
    local builder="$project/scripts/data/build_mcts_portfolio_boltz2_workplan.py"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local gate_result="$tmp/121R2Y_wave0_monomer_gate.json"
    local gate_stderr="$tmp/121R2Y_wave0_monomer_gate.stderr"
    local boltz_result="$tmp/121R2Y_wave0_boltz_workplan.json"
    local boltz_stderr="$tmp/121R2Y_wave0_boltz_workplan.stderr"
    local summary="$tmp/121R2Y_SUMMARY.txt"
    local log="$tmp/121R2Y_evaluate_wave0_monomer_gate_and_build_boltz_workplan.log"
    local portfolio pointer_before pointer_after gate_rc=0 build_rc=0 audit_rc=0
    local gate_path gate_sha passed failed boltz_path='' boltz_sha='' task_count=0

    : > "$log"; : > "$gate_stderr"; : > "$boltz_stderr"
    for path in "$compat_result" "$esm_workplan" "$esm_run" "$context" "$verified" \
            "$metric" "$target_manifest" "$evaluator" "$builder" "$pointer"; do
        if [ ! -f "$path" ]; then
            printf 'STAGE_121R2Y_STATUS=FAIL\nRC=144\nREASON=MISSING:%s\n' "$path" | tee "$summary"
            return 144
        fi
    done
    if [ ! -x "$python_bin" ] || [ ! -x "$mkdssp" ] || [ ! -d "$scaffold" ]; then
        printf 'STAGE_121R2Y_STATUS=FAIL\nRC=144\nREASON=RUNTIME_PREREQUISITE_MISSING\n' | tee "$summary"
        return 144
    fi
    portfolio="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$compat_result")"
    [ -f "$portfolio" ] || { printf 'STAGE_121R2Y_STATUS=FAIL\nRC=144\nREASON=COMPAT_PORTFOLIO_MISSING\n' | tee "$summary"; return 144; }

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    PYTHONPATH="$project/src" "$python_bin" "$evaluator" \
        --project-root "$project" --portfolio "$portfolio" \
        --esmfold-workplan "$esm_workplan" --esmfold-run "$esm_run" \
        --context-artifact "$context" --verified-context-artifact "$verified" \
        --metric-source-workplan "$metric" --scaffold-root "$scaffold" \
        --mkdssp "$mkdssp" --expected-candidate-count 8 --write \
        > "$gate_result" 2> "$gate_stderr" || gate_rc=$?

    if [ "$gate_rc" -eq 0 ]; then
        gate_path="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$gate_result")"
        gate_sha="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$gate_result")"
        passed="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["monomer_gate_pass_count"])' "$gate_result")"
        failed="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["monomer_gate_fail_count"])' "$gate_result")"
        if [ "$passed" -gt 0 ]; then
            PYTHONPATH="$project/src" "$python_bin" "$builder" \
                --project-root "$project" --monomer-gate-artifact "$gate_path" \
                --metric-source-workplan "$metric" --target-manifest "$target_manifest" \
                --expected-candidate-count "$passed" --write \
                > "$boltz_result" 2> "$boltz_stderr" || build_rc=$?
            if [ "$build_rc" -eq 0 ]; then
                boltz_path="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$boltz_result")"
                boltz_sha="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$boltz_result")"
                task_count="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["task_count"])' "$boltz_result")"
            fi
        fi
    fi
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$gate_rc" -eq 0 ] && [ "$build_rc" -eq 0 ]; then
        "$python_bin" - "$gate_result" "$boltz_result" "$passed" "$failed" <<'PY' >> "$log" 2>&1 || audit_rc=$?
import json, pathlib, sys
gate = json.loads(pathlib.Path(sys.argv[1]).read_text())
passed, failed = int(sys.argv[3]), int(sys.argv[4])
if gate.get("status") != "PASS" or passed + failed != 8 or gate.get("roundtrip_verified") is not True:
    raise SystemExit("Generation4 monomer gate accounting differs")
if passed:
    work = json.loads(pathlib.Path(sys.argv[2]).read_text())
    if work.get("status") != "PASS" or int(work.get("eligible_candidate_count", -1)) != passed:
        raise SystemExit("Generation4 Boltz workplan accounting differs")
print("GENERATION4_WAVE0_MONOMER_GATE_AND_BOLTZ_WORKPLAN_AUDIT=PASS")
PY
    fi
    cat "$gate_stderr" "$boltz_stderr" >> "$log" 2>/dev/null || true
    if [ "$gate_rc" -ne 0 ] || [ "$build_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ] \
            || [ "$pointer_before" != "$pointer_after" ]; then
        {
            echo 'STAGE_121R2Y_STATUS=FAIL'; echo 'RC=144'; echo "GATE_RC=$gate_rc"
            echo "BUILD_RC=$build_rc"; echo "AUDIT_RC=$audit_rc"
            echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'
            echo "GATE_STDERR=$gate_stderr"; echo "BOLTZ_STDERR=$boltz_stderr"; echo "LOG=$log"
        } | tee "$summary"
        return 144
    fi
    {
        echo 'STAGE_121R2Y_STATUS=PASS'
        echo 'WAVE0_MONOMER_GATE_COMPLETE=true'
        echo "CANDIDATE_COUNT=8"; echo "MONOMER_GATE_PASS_COUNT=$passed"; echo "MONOMER_GATE_FAIL_COUNT=$failed"
        echo "MONOMER_GATE=$gate_path"; echo "MONOMER_GATE_SHA256=$gate_sha"
        if [ "$passed" -gt 0 ]; then
            echo 'BOLTZ_WORKPLAN_READY=true'; echo "BOLTZ_TASK_COUNT=$task_count"
            echo "BOLTZ_WORKPLAN=$boltz_path"; echo "BOLTZ_WORKPLAN_SHA256=$boltz_sha"
            echo 'NEXT_STAGE=121R2Z_EXECUTE_WAVE0_BOLTZ_COMPLEX_EVALUATION'
        else
            echo 'BOLTZ_WORKPLAN_READY=false'; echo 'NEXT_STAGE=121R2Z_HANDLE_ZERO_MONOMER_GATE_PASS'
        fi
        echo 'BOLTZ_EXECUTED=false'; echo 'NATIVE_BACKUP_EXECUTED=false'; echo 'REPLAY_BUILT=false'
        echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'; echo "LOG=$log"
    } | tee "$summary"
}

main "$@"
