#!/usr/bin/env bash
# FoldBindRL_next Stage 10O: workplan-namespaced resumable launcher for sentinel and deep rotamer shards.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/65_initialize_workplan_namespaced_rotamer_launcher.log"
    local payload="${log_root}/payload.65.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 self_test_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10O_STATUS=FAIL\nRC=651\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 651
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10O_STATUS=FAIL\nRC=652\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 652
    fi
    if [ ! -f "$project/scripts/data/execute_rotamer_screen_shard.py" ] || \
       [ ! -f "$project/scripts/run/run_rotamer_sentinel_shards.sh" ]; then
        printf 'STAGE_10O_STATUS=FAIL\nRC=653\nREASON=STAGE_10L_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 653
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.rotamer_library.screen_workplan import RotamerScreenWorkplanReader' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10O_STATUS=FAIL\nRC=654\nIMPORT_RC=%s\nREASON=NAMESPACED_LAUNCHER_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 654
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10O_STATUS=FAIL\nRC=655\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 655
    fi
    mkdir -p "$payload/scripts/run" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 655

    cat >"$payload/scripts/run/run_rotamer_workplan_shards.sh" <<'SH'
#!/usr/bin/env bash
set -uo pipefail

namespace_for_workplan() {
    local source="$1" name stem
    name="${source##*/}"
    stem="${name%.json}"
    if ! [[ "$stem" =~ ^[0-9a-f]{64}$ ]]; then
        return 1
    fi
    printf 'rotamer_%s\n' "$stem"
}

if [ "${1:-}" = "--self-test" ]; then
    first=$(namespace_for_workplan "/x/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.json") || exit 1
    second=$(namespace_for_workplan "/x/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.json") || exit 1
    [ "$first" != "$second" ] || exit 1
    [ "$first" = "rotamer_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" ] || exit 1
    namespace_for_workplan "/x/not-a-hash.json" >/dev/null 2>&1 && exit 1
    printf 'WORKPLAN_NAMESPACE_SELF_TEST=PASS\n'
    exit 0
fi

project=""
python_bin=""
workplan=""
context=""
field=""
index_artifact=""
geometry_audit=""
scaffold_root=""
receptor=""
start_shard=0
end_shard=31
workers=8
output_root="/tmp/a_x"

while [ "$#" -gt 0 ]; do
    case "$1" in
        --project-root) project="$2"; shift 2 ;;
        --python) python_bin="$2"; shift 2 ;;
        --workplan) workplan="$2"; shift 2 ;;
        --context-artifact) context="$2"; shift 2 ;;
        --field-artifact) field="$2"; shift 2 ;;
        --index-artifact) index_artifact="$2"; shift 2 ;;
        --geometry-audit) geometry_audit="$2"; shift 2 ;;
        --scaffold-root) scaffold_root="$2"; shift 2 ;;
        --receptor) receptor="$2"; shift 2 ;;
        --start-shard) start_shard="$2"; shift 2 ;;
        --end-shard) end_shard="$2"; shift 2 ;;
        --workers) workers="$2"; shift 2 ;;
        --output-root) output_root="$2"; shift 2 ;;
        *) printf 'unknown argument: %s\n' "$1" >&2; exit 2 ;;
    esac
done

if [ ! -d "$project" ] || [ ! -x "$python_bin" ] || [ ! -f "$workplan" ] \
        || [ ! -f "$context" ] || [ ! -f "$field" ] || [ ! -f "$index_artifact" ] \
        || [ ! -f "$geometry_audit" ] || [ ! -d "$scaffold_root" ] || [ ! -f "$receptor" ]; then
    printf 'rotamer workplan launcher input path is absent\n' >&2
    exit 2
fi
if ! [[ "$start_shard" =~ ^[0-9]+$ && "$end_shard" =~ ^[0-9]+$ \
        && "$workers" =~ ^[0-9]+$ ]] || [ "$start_shard" -gt "$end_shard" ] \
        || [ "$workers" -lt 1 ]; then
    printf 'invalid shard range or worker count\n' >&2
    exit 2
fi
if [ "$output_root" != "/tmp/a_x" ]; then
    printf 'output root must be /tmp/a_x for this deployment\n' >&2
    exit 2
fi
namespace=$(namespace_for_workplan "$workplan") || {
    printf 'workplan filename must be a lowercase SHA256 JSON name\n' >&2
    exit 2
}
mkdir -p "$output_root"

export project python_bin workplan context field index_artifact geometry_audit \
    scaffold_root receptor output_root namespace
run_rotamer_workplan_shard() {
    local shard="$1" label prefix output error rc_file rc
    label=$(printf '%03d' "$shard")
    prefix="$output_root/${namespace}_shard_${label}"
    output="${prefix}.json"
    error="${prefix}.stderr"
    rc_file="${prefix}.rc"
    if [ -f "$rc_file" ] && [ "$(tr -d '[:space:]' <"$rc_file")" = "0" ] \
            && [ -s "$output" ] && grep -q '"status": "PASS"' "$output"; then
        printf '[SKIP] workplan=%s shard=%s already complete\n' "$namespace" "$label"
        return 0
    fi
    PYTHONPATH="$project/src" \
    "$python_bin" "$project/scripts/data/execute_rotamer_screen_shard.py" \
      --project-root "$project" \
      --workplan "$workplan" \
      --context-artifact "$context" \
      --field-artifact "$field" \
      --index-artifact "$index_artifact" \
      --geometry-audit "$geometry_audit" \
      --scaffold-root "$scaffold_root" \
      --receptor "$receptor" \
      --shard-id "$shard" \
      --write \
      >"$output" 2>"$error"
    rc=$?
    printf '%s\n' "$rc" >"$rc_file"
    printf '[DONE] workplan=%s shard=%s rc=%s\n' "$namespace" "$label" "$rc"
    return "$rc"
}
export -f run_rotamer_workplan_shard

set -o pipefail
seq "$start_shard" "$end_shard" \
  | xargs -P "$workers" -n 1 bash -c 'run_rotamer_workplan_shard "$1"' _
batch_rc=$?
printf '%s\n' "$batch_rc" >"$output_root/${namespace}_batch.rc"
printf 'ROTAMER_WORKPLAN_BATCH_RC=%s\n' "$batch_rc"
printf 'ROTAMER_WORKPLAN_NAMESPACE=%s\n' "$namespace"
exit "$batch_rc"
SH

    cat >"$payload/docs/architecture/workplan_namespaced_rotamer_launcher.md" <<'MD'
# Workplan-namespaced Rotamer Launcher

Stage 10O prevents resumability metadata from one rotamer workplan from suppressing another. The original Stage 10L
launcher used fixed `/tmp/a_x/rotamer_sentinel_shard_NNN.*` names, so a later deep workplan could incorrectly see the
sentinel RC=0 files and skip execution. The new launcher derives every JSON, stderr, RC, and batch-RC prefix from the full
64-character workplan SHA256.

Sentinel and deep workplans therefore have disjoint local execution namespaces while their immutable artifacts remain in
separate cache directories keyed by the same workplan SHA256. Re-running one workplan remains resumable; switching to a
different workplan cannot produce a false skip. This is an orchestration repair and changes no scientific thresholds.
MD

    bash "$payload/scripts/run/run_rotamer_workplan_shards.sh" --self-test \
        >>"$log_file" 2>&1 || self_test_rc=$?
    if [ "$self_test_rc" -ne 0 ]; then
        printf 'STAGE_10O_STATUS=FAIL\nRC=656\nSELF_TEST_RC=%s\nREASON=WORKPLAN_NAMESPACE_SELF_TEST_FAILED\nLOG=%s\n' \
            "$self_test_rc" "$log_file"
        return 656
    fi
    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10O_STATUS=FAIL\nRC=657\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 657
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10O_STATUS=FAIL\nRC=658\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 658
    fi
    chmod 750 "$project/scripts/run/run_rotamer_workplan_shards.sh" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" "$project/tests/unit/terminal" \
        "$project/tests/unit/workers" "$project/tests/unit/orchestration" \
        "$project/tests/unit/ranking" "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10O_STATUS=FAIL\nRC=659\nTEST_RC=%s\nREASON=NAMESPACED_LAUNCHER_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 659
    fi
    printf 'STAGE_10O_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nWORKPLAN_NAMESPACED_OUTPUT_READY=true\nSENTINEL_DEEP_SKIP_COLLISION_PREVENTED=true\nRESUMABILITY_PRESERVED_PER_WORKPLAN=true\nDEEP_32_SHARD_EXECUTION_READY=true\nSCIENTIFIC_THRESHOLDS_UNCHANGED=true\nDEEP_SHARD_EXECUTION_PENDING=true\nDIRECTIONAL_INTERACTION_GEOMETRY_PENDING=true\nSIMULTANEOUS_SIDECHAIN_PACKING_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nSELF_TEST_RC=0\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
