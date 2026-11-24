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
