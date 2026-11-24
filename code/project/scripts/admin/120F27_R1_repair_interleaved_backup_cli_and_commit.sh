#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F27_R1
# Repair audited production interleaved native-terminal backup CLI, then commit
# the current F22 mixed terminal microbatch exactly once.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F27_R1_repair_interleaved_backup_cli_and_commit.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local audited_cli_sha="7887def0655abe78add9fcbbb348082bff902057def4855224d03900c649bf76"

    local wave_sha="f8ce3c7e23ddcd28b6d4a021929f829464238174fd4329a259c47fa63b15e7ef"
    local workplan_sha="6a0679f3eadd3959903006a8698bdfd1a27c3ec59354326fb20cf44b6f897d1a"
    local terminal_sha="d463ae38a39a6d04b4068d16e1a9294f0100da41a20916b102ab3192875c99eb"
    local packing_roots_sha="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
    local context_sha="3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218"
    local verified_sha="8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
    local field_sha="de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d"
    local rotamer_sha="090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9"
    local geometry_sha="2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9"
    local old_commit_sha="f693aa29c0b8e23796b9b3721472ed4b2d6e9635f55d1cf9aa6aebb53df39e79"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local wave="$project/cache/interleaved_mcts_wave_runs/$wave_sha.json"
    local workplan="$project/cache/interleaved_mcts_expanded_root_workplans/$workplan_sha.json"
    local terminal="$project/cache/mcts_portfolio_terminal_evaluations/$terminal_sha.json"
    local old_commit="$project/cache/interleaved_native_terminal_backup_commits/$old_commit_sha.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"
    local registry="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"

    local production_cli="$project/scripts/data/commit_interleaved_native_terminal_backups.py"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"

    local log="$tmp/120F27_R1.log"
    local preflight="$tmp/120F27_R1_preflight.json"
    local dry_result="$tmp/120F27_R1_dry_result.json"
    local dry_stderr="$tmp/120F27_R1_dry.stderr"
    local write_result="$tmp/120F27_R1_write_result.json"
    local write_stderr="$tmp/120F27_R1_write.stderr"
    local report="$tmp/120F27_R1_report.json"
    local summary="$tmp/120F27_R1_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$log"
    : > "$dry_stderr"
    : > "$write_stderr"
    : > "$summary"

    resolve_unique_sha() {
        local sha="$1"
        local label="$2"
        local -a hits=()
        mapfile -t hits < <(
            find "$project/cache" -type f -name "${sha}.json" -print 2>/dev/null
        )
        if [ "${#hits[@]}" -ne 1 ]; then
            echo "AUTHORITY_${label}_HIT_COUNT=${#hits[@]}" >> "$log"
            printf '%s\n' "${hits[@]}" >> "$log"
            return 1
        fi
        printf '%s\n' "${hits[0]}"
    }

    local packing_roots context verified field rotamer geometry
    packing_roots="$(resolve_unique_sha "$packing_roots_sha" "PACKING_ROOTS")" || {
        echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=PACKING_ROOT_AUTHORITY_NOT_UNIQUE"
        echo "MCTS_BACKUP_STARTED=false"; echo "LOG=$log"; return 126; }
    context="$(resolve_unique_sha "$context_sha" "CONTEXT")" || {
        echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=CONTEXT_AUTHORITY_NOT_UNIQUE"
        echo "MCTS_BACKUP_STARTED=false"; echo "LOG=$log"; return 126; }
    verified="$(resolve_unique_sha "$verified_sha" "VERIFIED_CONTEXT")" || {
        echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=VERIFIED_CONTEXT_AUTHORITY_NOT_UNIQUE"
        echo "MCTS_BACKUP_STARTED=false"; echo "LOG=$log"; return 126; }
    field="$(resolve_unique_sha "$field_sha" "FIELD")" || {
        echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=FIELD_AUTHORITY_NOT_UNIQUE"
        echo "MCTS_BACKUP_STARTED=false"; echo "LOG=$log"; return 126; }
    rotamer="$(resolve_unique_sha "$rotamer_sha" "ROTAMER")" || {
        echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=ROTAMER_AUTHORITY_NOT_UNIQUE"
        echo "MCTS_BACKUP_STARTED=false"; echo "LOG=$log"; return 126; }
    geometry="$(resolve_unique_sha "$geometry_sha" "GEOMETRY")" || {
        echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=GEOMETRY_AUTHORITY_NOT_UNIQUE"
        echo "MCTS_BACKUP_STARTED=false"; echo "LOG=$log"; return 126; }

    local rc=0
    for p in "$python_bin" "$wave" "$workplan" "$terminal" "$packing_roots" \
        "$context" "$verified" "$field" "$rotamer" "$geometry" "$old_commit" \
        "$checkpoint" "$registry" "$production_cli" "$scaffold_root" "$receptor"
    do
        if [ ! -e "$p" ]; then echo "MISSING=$p" >> "$log"; rc=1; fi
    done
    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=PREREQUISITE_MISSING"
            echo "MCTS_BACKUP_STARTED=false"; echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"; echo "GPU_REQUIRED=false"; echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local cli_sha
    cli_sha="$(sha256sum "$production_cli" | awk '{print $1}')"
    if [ "$cli_sha" != "$audited_cli_sha" ]; then
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"
            echo "REASON=PRODUCTION_CLI_SOURCE_SHA_DIFFERS_FROM_AUDITED_BASELINE"
            echo "EXPECTED_SHA256=$audited_cli_sha"; echo "OBSERVED_SHA256=$cli_sha"
            echo "MCTS_BACKUP_STARTED=false"; echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    PYTHONPATH="$project/src" "$python_bin" - \
      "$wave" "$workplan" "$terminal" "$old_commit" "$checkpoint_sha" "$preflight" \
      >> "$log" 2>&1 <<'PY' || rc=$?
import json
import sys
from collections import Counter
from pathlib import Path

wave_p, workplan_p, terminal_p, old_p = map(Path, sys.argv[1:5])
expected_checkpoint = sys.argv[5]
out_p = Path(sys.argv[6])

def load(p):
    return json.loads(p.read_text(encoding="utf-8"))

wave = load(wave_p); workplan = load(workplan_p); terminal = load(terminal_p); old = load(old_p)

if wave.get("contract") != "content-addressed-interleaved-wave-artifact-v1":
    raise SystemExit("F27_R1_WAVE_CONTRACT_DIFFERS")
if workplan.get("contract") != "expanded-interleaved-root-workplan-v1":
    raise SystemExit("F27_R1_WORKPLAN_CONTRACT_DIFFERS")
if terminal.get("contract") != "mcts-portfolio-terminal-evaluation-v1":
    raise SystemExit("F27_R1_TERMINAL_CONTRACT_DIFFERS")
if old.get("contract") != "interleaved-native-terminal-backup-commit-v1":
    raise SystemExit("F27_R1_OLD_COMMIT_CONTRACT_DIFFERS")
if wave.get("search_workplan_sha256") != workplan_p.stem:
    raise SystemExit("F27_R1_WAVE_WORKPLAN_PROVENANCE_DIFFERS")
if terminal.get("source_search_run_sha256") != wave_p.stem:
    raise SystemExit("F27_R1_TERMINAL_WAVE_PROVENANCE_DIFFERS")
if str(wave.get("checkpoint_sha256")) != expected_checkpoint \
        or str(workplan.get("checkpoint_sha256")) != expected_checkpoint \
        or str(old.get("checkpoint_sha256")) != expected_checkpoint:
    raise SystemExit("F27_R1_CHECKPOINT_AUTHORITY_DIFFERS")
if int(wave.get("wave_index", -1)) != 1:
    raise SystemExit("F27_R1_EXPECTED_WAVE_INDEX_1")

records = wave.get("tree_snapshot_artifacts")
if not isinstance(records, list) or len(records) != 10 or int(wave.get("root_count", -1)) != 10:
    raise SystemExit("F27_R1_TREE_INVENTORY_DIFFERS")

decisions = terminal.get("decisions")
if not isinstance(decisions, list) or len(decisions) != 5 \
        or int(terminal.get("candidate_count", -1)) != 5 \
        or int(terminal.get("backup_ready_count", -1)) != 5:
    raise SystemExit("F27_R1_TERMINAL_INVENTORY_DIFFERS")
statuses = Counter(str(x.get("terminal_status")) for x in decisions)
if statuses != Counter({"FAIL_MONOMER_GATE": 3, "PASS_REWARD_READY": 2}):
    raise SystemExit("F27_R1_TERMINAL_STATUS_COUNTS_DIFFER")
if any(x.get("backup_ready") is not True or x.get("backup_applied") is not False for x in decisions):
    raise SystemExit("F27_R1_TERMINAL_BACKUP_STATE_DIFFERS")

event_roots = {str(x["root_id"]) for x in decisions}
if len(event_roots) != 4:
    raise SystemExit("F27_R1_EVENT_ROOT_COUNT_DIFFERS")

old_outputs = old.get("output_tree_snapshots")
if not isinstance(old_outputs, list) or len(old_outputs) != 2 \
        or int(old.get("terminal_event_count", -1)) != 2 \
        or old.get("exactly_once_backup_status") != "COMPLETE":
    raise SystemExit("F27_R1_HISTORICAL_COMMIT_DIFFERS")
historical_roots = {str(x["root_id"]) for x in old_outputs}
if event_roots & historical_roots:
    raise SystemExit("F27_R1_NEW_EVENTS_OVERLAP_HISTORICAL_BACKED_ROOTS")

snapshot_by_root = {str(x["root_id"]): x for x in records}
if len(snapshot_by_root) != 10 or not event_roots <= set(snapshot_by_root) \
        or not historical_roots <= set(snapshot_by_root):
    raise SystemExit("F27_R1_REQUIRED_ROOT_SNAPSHOT_MISSING")

native_total = 0
for rid, rec in snapshot_by_root.items():
    p = Path(str(rec["cache_path"])).resolve()
    if not p.is_file():
        raise SystemExit("F27_R1_SNAPSHOT_MISSING:" + rid)
    doc = load(p)
    native = int(doc["counters"]["native_terminal_backup_count"])
    if len(doc.get("applied_terminal_event_ids", [])) != native:
        raise SystemExit("F27_R1_INPUT_APPLIED_EVENT_COUNT_DIFFERS:" + rid)
    native_total += native
    if rid in historical_roots:
        if native != 1:
            raise SystemExit("F27_R1_HISTORICAL_NATIVE_BACKUP_NOT_PRESERVED:" + rid)
    elif native != 0:
        raise SystemExit("F27_R1_UNEXPECTED_PREEXISTING_NATIVE_BACKUP:" + rid)

if native_total != 2:
    raise SystemExit("F27_R1_PREEXISTING_NATIVE_BACKUP_TOTAL_DIFFERS")

payload = {
    "status": "PASS", "contract": "stage-120f27-r1-preflight-v1",
    "wave_index": 1, "tree_count": 10, "new_terminal_event_count": 5,
    "updated_root_count": 4, "continuous_reward_event_count": 2,
    "negative_hard_gate_event_count": 3, "historical_native_terminal_event_count": 2,
    "preexisting_native_terminal_backup_total": 2,
    "expected_native_terminal_backup_total_after": 7,
    "new_event_root_ids": sorted(event_roots),
    "historical_backed_root_ids": sorted(historical_roots),
}
out_p.write_text(json.dumps(payload, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
                 encoding="utf-8")
print("F27_R1_PREFLIGHT=PASS")
PY
    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=INTERLEAVED_BACKUP_PREFLIGHT_FAILED"
            echo "MCTS_BACKUP_STARTED=false"; echo "PRODUCTION_CODE_MODIFIED=false"
            echo "PREFLIGHT=$preflight"; echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local wave_before workplan_before terminal_before roots_before context_before
    local verified_before field_before rotamer_before geometry_before old_before
    local checkpoint_before registry_before
    wave_before="$(sha256sum "$wave" | awk '{print $1}')"
    workplan_before="$(sha256sum "$workplan" | awk '{print $1}')"
    terminal_before="$(sha256sum "$terminal" | awk '{print $1}')"
    roots_before="$(sha256sum "$packing_roots" | awk '{print $1}')"
    context_before="$(sha256sum "$context" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    field_before="$(sha256sum "$field" | awk '{print $1}')"
    rotamer_before="$(sha256sum "$rotamer" | awk '{print $1}')"
    geometry_before="$(sha256sum "$geometry" | awk '{print $1}')"
    old_before="$(sha256sum "$old_commit" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"
    registry_before="$(sha256sum "$registry" | awk '{print $1}')"

    local stamp backup_root backup_cli backup_manifest
    stamp="$(date -u +%Y%m%dT%H%M%SZ)"
    backup_root="$project/backups/stage120F27_R1/$stamp"
    backup_cli="$backup_root/scripts/data/commit_interleaved_native_terminal_backups.py"
    backup_manifest="$backup_root/BACKUP_MANIFEST.txt"
    mkdir -p "$(dirname "$backup_cli")"
    cp -a "$production_cli" "$backup_cli"
    {
        echo "STAGE=120F27_R1"; echo "SOURCE=$production_cli"
        echo "SOURCE_SHA256_BEFORE=$cli_sha"; echo "BACKUP=$backup_cli"
        echo "BACKUP_SHA256=$(sha256sum "$backup_cli" | awk '{print $1}')"
        echo "CREATED_UTC=$stamp"
    } > "$backup_manifest"
    if [ "$(sha256sum "$backup_cli" | awk '{print $1}')" != "$cli_sha" ]; then
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=SOURCE_BACKUP_VERIFICATION_FAILED"
            echo "MCTS_BACKUP_STARTED=false"; echo "PRODUCTION_CODE_MODIFIED=false"
            echo "SOURCE_BACKUP=$backup_cli"; echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    "$python_bin" - "$production_cli" >> "$log" 2>&1 <<'PY' || rc=$?
import ast
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
lines = text.splitlines(keepends=True)

def strip(i):
    return lines[i].strip()

def find_unique(predicate, label):
    hits = [i for i in range(len(lines)) if predicate(i)]
    if len(hits) != 1:
        raise SystemExit(f"F27_R1_PATCH_{label}_HIT_COUNT={len(hits)}")
    return hits[0]

def replace_span(start, end_inclusive, new_text):
    global lines
    lines[start:end_inclusive + 1] = new_text.splitlines(keepends=True)

idx = find_unique(lambda i: strip(i) == "def _load_snapshot(record, project: Path):",
                  "LOAD_SNAPSHOT_DEF")
helper = """def _load_supported_workplan(path: Path):
    source = path.resolve()
    if not source.is_file() or len(source.stem) != 64 or sha256_file(source) != source.stem:
        raise InterleavedNativeBackupCommitError(
            "search workplan is absent or not content addressed"
        )
    try:
        value = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise InterleavedNativeBackupCommitError(
            f"search workplan is not valid JSON: {error}"
        ) from error
    contract = str(value.get("contract", ""))
    if contract not in {
        INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        "expanded-interleaved-root-workplan-v1",
    }:
        raise InterleavedNativeBackupCommitError(
            "search workplan contract is unsupported"
        )
    return load_content_addressed(source, contract)


"""
lines[idx:idx] = helper.splitlines(keepends=True)

start = find_unique(lambda i: strip(i) == "workplan_path, workplan = load_content_addressed(",
                    "WORKPLAN_LOAD_START")
if strip(start + 1) != "args.search_workplan, INTERLEAVED_CANARY_WORKPLAN_CONTRACT," \
        or strip(start + 2) != ")":
    raise SystemExit("F27_R1_PATCH_WORKPLAN_LOAD_SHAPE_DIFFERS")
replace_span(start, start + 2,
             '        workplan_path, workplan = _load_supported_workplan(args.search_workplan)\n')

idx = find_unique(lambda i: 'or int(wave.get("wave_index", -1)) != 0:' in lines[i],
                  "WAVE_INDEX_ZERO_GATE")
previous = idx - 1
if not lines[previous].rstrip("\n").rstrip().endswith("\\"):
    raise SystemExit("F27_R1_PATCH_PROVENANCE_PREVIOUS_LINE_NOT_CONTINUED")
prev_text = lines[previous].rstrip("\n").rstrip()
prev_text = prev_text[:-1].rstrip()
lines[previous] = prev_text + ":\n"
del lines[idx]

records_idx = find_unique(lambda i: strip(i) == 'records = wave.get("tree_snapshot_artifacts")',
                          "RECORDS_ASSIGNMENT")
if "len(records) != args.expected_event_count" not in lines[records_idx + 1] \
        or strip(records_idx + 2) != \
        'raise InterleavedNativeBackupCommitError("wave snapshot inventory differs")':
    raise SystemExit("F27_R1_PATCH_RECORD_GATE_SHAPE_DIFFERS")
record_replacement = """        wave_index = wave.get("wave_index")
        if isinstance(wave_index, bool) or not isinstance(wave_index, int) or wave_index < 0:
            raise InterleavedNativeBackupCommitError("wave index is invalid")
        records = wave.get("tree_snapshot_artifacts")
        if not isinstance(records, list) or not records \\
                or len(records) != int(wave.get("root_count", -1)):
            raise InterleavedNativeBackupCommitError("wave snapshot inventory differs")
"""
replace_span(records_idx, records_idx + 2, record_replacement)

start = find_unique(lambda i: strip(i) == "if len(commands) != args.expected_event_count \\",
                    "RECEIPT_IF_START")
raise_hits = [
    i for i in range(start, min(start + 12, len(lines)))
    if strip(i) == 'raise InterleavedNativeBackupCommitError("native backup receipt differs")'
]
if len(raise_hits) != 1:
    raise SystemExit(f"F27_R1_PATCH_RECEIPT_RAISE_HIT_COUNT={len(raise_hits)}")
receipt_replacement = """        event_root_count = len({value.event.root_id for value in commands})
        continuous_reward_event_count = sum(
            value.event.terminal_status == "PASS_REWARD_READY" for value in commands
        )
        negative_hard_gate_event_count = len(commands) - continuous_reward_event_count
        if len(commands) != args.expected_event_count \\
                or int(native_receipt.get("root_count", -1)) != event_root_count \\
                or int(native_receipt.get("terminal_event_count", -1)) != len(commands) \\
                or int(native_receipt.get("continuous_reward_event_count", -1)) \\
                    != continuous_reward_event_count \\
                or int(native_receipt.get("negative_hard_gate_event_count", -1)) \\
                    != negative_hard_gate_event_count:
            raise InterleavedNativeBackupCommitError("native backup receipt differs")
"""
replace_span(start, raise_hits[0], receipt_replacement)

idx = find_unique(lambda i: '"root_count": len(trees), "terminal_event_count": len(commands),' in lines[i],
                  "CORE_ROOT_COUNT")
lines[idx] = lines[idx].replace(
    '"root_count": len(trees), "terminal_event_count": len(commands),',
    '"root_count": len(trees), "updated_root_count": event_root_count,\n'
    '            "terminal_event_count": len(commands),'
)
idx = find_unique(lambda i: strip(i) == '"continuous_reward_event_count": 0,',
                  "CORE_CONTINUOUS_ZERO")
lines[idx] = '            "continuous_reward_event_count": continuous_reward_event_count,\n'
idx = find_unique(lambda i: strip(i) == '"negative_hard_gate_event_count": len(commands),',
                  "CORE_NEGATIVE_ALL")
lines[idx] = '            "negative_hard_gate_event_count": negative_hard_gate_event_count,\n'

idx = find_unique(lambda i: strip(i) == '"root_count": core["root_count"],',
                  "RESULT_ROOT_COUNT")
lines[idx + 1:idx + 1] = ['            "updated_root_count": core["updated_root_count"],\n']
idx = find_unique(lambda i: strip(i) == '"terminal_event_count": core["terminal_event_count"],',
                  "RESULT_TERMINAL_EVENT_COUNT")
lines[idx + 1:idx + 1] = [
    '            "continuous_reward_event_count": core["continuous_reward_event_count"],\n'
]

new_text = "".join(lines)
ast.parse(new_text, filename=str(path))
path.write_text(new_text, encoding="utf-8")
print("F27_R1_PRODUCTION_CLI_PATCH=PASS")
PY
    if [ "$rc" -ne 0 ]; then
        cp -a "$backup_cli" "$production_cli"
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=PRODUCTION_CLI_PATCH_FAILED"
            echo "SOURCE_RESTORED_FROM_BACKUP=true"; echo "MCTS_BACKUP_STARTED=false"
            echo "SOURCE_BACKUP=$backup_cli"; echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local cli_after_sha
    cli_after_sha="$(sha256sum "$production_cli" | awk '{print $1}')"
    if [ "$cli_after_sha" = "$audited_cli_sha" ]; then
        cp -a "$backup_cli" "$production_cli"
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=PRODUCTION_CLI_PATCH_DID_NOT_CHANGE_SOURCE"
            echo "SOURCE_RESTORED_FROM_BACKUP=true"; echo "MCTS_BACKUP_STARTED=false"; echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    "$python_bin" - "$production_cli" >> "$log" 2>&1 <<'PY' || rc=$?
import ast, sys
from pathlib import Path
p = Path(sys.argv[1]); text = p.read_text(encoding="utf-8")
ast.parse(text, filename=str(p))
required = (
    "def _load_supported_workplan(",
    '"expanded-interleaved-root-workplan-v1"',
    'event_root_count = len({value.event.root_id for value in commands})',
    'continuous_reward_event_count = sum(',
    '"updated_root_count": event_root_count',
    '"continuous_reward_event_count": continuous_reward_event_count',
)
missing = [v for v in required if v not in text]
if missing:
    raise SystemExit("F27_R1_PATCHED_SOURCE_REQUIRED_TEXT_MISSING:" + repr(missing))
for forbidden in (
    'or int(wave.get("wave_index", -1)) != 0:',
    'len(records) != args.expected_event_count',
    '"continuous_reward_event_count": 0,',
    '"negative_hard_gate_event_count": len(commands),',
):
    if forbidden in text:
        raise SystemExit("F27_R1_PATCHED_SOURCE_CANARY_ASSUMPTION_REMAINS:" + forbidden)
print("F27_R1_PATCHED_SOURCE_VALIDATION=PASS")
PY
    if [ "$rc" -ne 0 ]; then
        cp -a "$backup_cli" "$production_cli"
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=PATCHED_SOURCE_VALIDATION_FAILED"
            echo "SOURCE_RESTORED_FROM_BACKUP=true"; echo "MCTS_BACKUP_STARTED=false"
            echo "SOURCE_BACKUP=$backup_cli"; echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    PYTHONPATH="$project/src" "$python_bin" "$production_cli" \
      --project-root "$project" --wave-manifest "$wave" --search-workplan "$workplan" \
      --terminal-evaluations "$terminal" --packing-root-artifact "$packing_roots" \
      --context-artifact "$context" --verified-context-artifact "$verified" \
      --field-artifact "$field" --rotamer-index-artifact "$rotamer" \
      --geometry-audit "$geometry" --scaffold-root "$scaffold_root" --receptor "$receptor" \
      --on-demand-candidate-limit 8 --on-demand-cumulative-probability 0.95 \
      --expected-event-count 5 > "$dry_result" 2> "$dry_stderr" || rc=$?

    if [ "$rc" -ne 0 ]; then
        cp -a "$backup_cli" "$production_cli"
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=INTERLEAVED_BACKUP_DRY_RUN_FAILED"
            echo "SOURCE_RESTORED_FROM_BACKUP=true"; echo "MCTS_BACKUP_STARTED=false"
            echo "DRY_RESULT=$dry_result"; echo "DRY_STDERR=$dry_stderr"
            echo "SOURCE_BACKUP=$backup_cli"; echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    "$python_bin" - "$dry_result" >> "$log" 2>&1 <<'PY' || rc=$?
import json, sys
from pathlib import Path
d = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
if d.get("status") != "PASS":
    raise SystemExit("F27_R1_DRY_RESULT_NOT_PASS")
expected = {
    "root_count": 10, "updated_root_count": 4, "terminal_event_count": 5,
    "continuous_reward_event_count": 2, "negative_hard_gate_event_count": 3,
    "native_terminal_backup_count": 7, "updated_tree_snapshot_count": 10,
    "root_visit_delta_total": 5,
}
for k, v in expected.items():
    if int(d.get(k, -1)) != v:
        raise SystemExit(f"F27_R1_DRY_{k}_DIFFERS:{d.get(k)}:expected={v}")
if d.get("exactly_once_backup_status") != "COMPLETE" \
        or d.get("duplicate_retry_rejected") is not True \
        or d.get("same_run_q_visit_update_status") != "COMPLETE" \
        or d.get("next_wave_status") != "READY" \
        or d.get("model_and_checkpoint_unchanged") is not True:
    raise SystemExit("F27_R1_DRY_STATUS_CONTRACT_DIFFERS")
if d.get("artifact_sha256") is not None or d.get("cache_path") is not None \
        or d.get("roundtrip_verified") is not False:
    raise SystemExit("F27_R1_DRY_RUN_WRITE_STATE_DIFFERS")
rows = d.get("output_tree_snapshots")
if not isinstance(rows, list) or len(rows) != 10 \
        or sum(int(x["native_terminal_backup_count"]) for x in rows) != 7:
    raise SystemExit("F27_R1_DRY_OUTPUT_TREE_STATE_DIFFERS")
print("F27_R1_DRY_POST_AUDIT=PASS")
PY
    if [ "$rc" -ne 0 ]; then
        cp -a "$backup_cli" "$production_cli"
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=INTERLEAVED_BACKUP_DRY_POST_AUDIT_FAILED"
            echo "SOURCE_RESTORED_FROM_BACKUP=true"; echo "MCTS_BACKUP_STARTED=false"
            echo "DRY_RESULT=$dry_result"; echo "SOURCE_BACKUP=$backup_cli"; echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    PYTHONPATH="$project/src" "$python_bin" "$production_cli" \
      --project-root "$project" --wave-manifest "$wave" --search-workplan "$workplan" \
      --terminal-evaluations "$terminal" --packing-root-artifact "$packing_roots" \
      --context-artifact "$context" --verified-context-artifact "$verified" \
      --field-artifact "$field" --rotamer-index-artifact "$rotamer" \
      --geometry-audit "$geometry" --scaffold-root "$scaffold_root" --receptor "$receptor" \
      --on-demand-candidate-limit 8 --on-demand-cumulative-probability 0.95 \
      --expected-event-count 5 --write > "$write_result" 2> "$write_stderr" || rc=$?

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=INTERLEAVED_NATIVE_BACKUP_WRITE_FAILED"
            echo "PRODUCTION_CLI_REPAIR_VALIDATED=true"; echo "MCTS_BACKUP_STARTED=true"
            echo "MCTS_BACKUP_COMPLETE=false"; echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"; echo "GPU_REQUIRED=false"
            echo "RESULT=$write_result"; echo "STDERR=$write_stderr"
            echo "SOURCE_BACKUP=$backup_cli"; echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    PYTHONPATH="$project/src" "$python_bin" - \
      "$write_result" "$report" "$wave_sha" "$workplan_sha" "$terminal_sha" \
      "$packing_roots_sha" "$old_commit" >> "$log" 2>&1 <<'PY' || rc=$?
import hashlib, json, sys
from pathlib import Path

result_p = Path(sys.argv[1]); report_p = Path(sys.argv[2])
wave_sha, workplan_sha, terminal_sha, roots_sha = sys.argv[3:7]
old_p = Path(sys.argv[7])

def sha(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

result = json.loads(result_p.read_text(encoding="utf-8"))
if result.get("status") != "PASS":
    raise SystemExit("F27_R1_WRITE_RESULT_NOT_PASS")
expected = {
    "root_count": 10, "updated_root_count": 4, "terminal_event_count": 5,
    "continuous_reward_event_count": 2, "negative_hard_gate_event_count": 3,
    "native_terminal_backup_count": 7, "updated_tree_snapshot_count": 10,
    "root_visit_delta_total": 5,
}
for k, v in expected.items():
    if int(result.get(k, -1)) != v:
        raise SystemExit(f"F27_R1_WRITE_{k}_DIFFERS:{result.get(k)}:expected={v}")
if result.get("exactly_once_backup_status") != "COMPLETE" \
        or result.get("duplicate_retry_rejected") is not True \
        or result.get("same_run_q_visit_update_status") != "COMPLETE" \
        or result.get("next_wave_status") != "READY" \
        or result.get("model_and_checkpoint_unchanged") is not True \
        or result.get("roundtrip_verified") is not True:
    raise SystemExit("F27_R1_WRITE_STATUS_CONTRACT_DIFFERS")

commit_sha = str(result.get("artifact_sha256", ""))
commit_p = Path(str(result.get("cache_path", ""))).resolve()
if len(commit_sha) != 64 or not commit_p.is_file() or commit_p.stem != commit_sha or sha(commit_p) != commit_sha:
    raise SystemExit("F27_R1_COMMIT_CONTENT_ADDRESS_DIFFERS")
commit = json.loads(commit_p.read_text(encoding="utf-8"))
if commit.get("contract") != "interleaved-native-terminal-backup-commit-v1":
    raise SystemExit("F27_R1_COMMIT_CONTRACT_DIFFERS")
for k, v in {
    "source_wave_manifest_sha256": wave_sha,
    "source_search_workplan_sha256": workplan_sha,
    "source_terminal_evaluation_sha256": terminal_sha,
    "source_packing_roots_sha256": roots_sha,
}.items():
    if commit.get(k) != v:
        raise SystemExit("F27_R1_COMMIT_PROVENANCE_DIFFERS:" + k)

inputs = {str(x["root_id"]): x for x in commit["input_tree_snapshots"]}
outputs = {str(x["root_id"]): x for x in commit["output_tree_snapshots"]}
if len(inputs) != 10 or len(outputs) != 10 or set(inputs) != set(outputs):
    raise SystemExit("F27_R1_COMMIT_TREE_INVENTORY_DIFFERS")

old = json.loads(old_p.read_text(encoding="utf-8"))
historical_roots = {str(x["root_id"]) for x in old["output_tree_snapshots"]}
new_event_counts = {
    "10ff9f56d45d369dfda24f20f0278ae11501d93d5f31fd34f90f0756bb24d02c": 1,
    "1215f6acaf08318e06317c109512d768f12bcd7a523eaa21fbb6c2b0dd22b220": 1,
    "55bd46e6cf0fa7aa4cc5c43d3ff54672bbc5b459ad97b06008479cc05b1246a0": 2,
    "8d8fa3730e223c6d4ddbf4762b5b6520771897cf0c24f8ca34eb2a7928e661ae": 1,
}
native_total = 0; visit_delta_total = 0
for rid in sorted(inputs):
    before = inputs[rid]; after = outputs[rid]; inc = new_event_counts.get(rid, 0)
    before_native = int(before["native_terminal_backup_count"])
    after_native = int(after["native_terminal_backup_count"])
    if after_native != before_native + inc:
        raise SystemExit(f"F27_R1_ROOT_NATIVE_DELTA_DIFFERS:{rid}")
    visit_delta = int(after["root_visits"]) - int(before["root_visits"])
    if visit_delta != inc:
        raise SystemExit(f"F27_R1_ROOT_VISIT_DELTA_DIFFERS:{rid}")
    if len(after.get("applied_terminal_event_ids", [])) != after_native:
        raise SystemExit("F27_R1_ROOT_APPLIED_EVENT_COUNT_DIFFERS:" + rid)
    if rid in historical_roots and (before_native != 1 or after_native != 1):
        raise SystemExit("F27_R1_HISTORICAL_BACKUP_NOT_PRESERVED:" + rid)
    p = Path(str(after.get("cache_path", ""))).resolve()
    artifact = str(after.get("artifact_sha256", ""))
    if len(artifact) != 64 or not p.is_file() or p.stem != artifact or sha(p) != artifact:
        raise SystemExit("F27_R1_OUTPUT_SNAPSHOT_CONTENT_ADDRESS_DIFFERS:" + rid)
    doc = json.loads(p.read_text(encoding="utf-8"))
    if doc.get("contract") != "packing-puct-tree-snapshot-v1" \
            or doc.get("root_id") != rid \
            or int(doc["counters"]["native_terminal_backup_count"]) != after_native \
            or sorted(doc.get("applied_terminal_event_ids", [])) != \
               sorted(after.get("applied_terminal_event_ids", [])):
        raise SystemExit("F27_R1_OUTPUT_SNAPSHOT_ROUNDTRIP_DIFFERS:" + rid)
    native_total += after_native; visit_delta_total += visit_delta

if native_total != 7 or visit_delta_total != 5:
    raise SystemExit("F27_R1_GLOBAL_TREE_DELTA_DIFFERS")

receipt = commit.get("native_receipt", {})
if int(receipt.get("root_count", -1)) != 4 \
        or int(receipt.get("terminal_event_count", -1)) != 5 \
        or int(receipt.get("continuous_reward_event_count", -1)) != 2 \
        or int(receipt.get("negative_hard_gate_event_count", -1)) != 3:
    raise SystemExit("F27_R1_NATIVE_RECEIPT_COUNTS_DIFFER")

report = {
    "status": "PASS", "contract": "stage-120f27-r1-interleaved-native-backup-audit-v1",
    "commit_sha256": commit_sha, "commit_path": str(commit_p),
    "input_tree_count": 10, "output_tree_count": 10, "updated_root_count": 4,
    "new_terminal_event_count": 5, "continuous_reward_event_count": 2,
    "negative_hard_gate_event_count": 3,
    "historical_native_terminal_event_count_preserved": 2,
    "total_native_terminal_backup_count_after": 7, "root_visit_delta_total": 5,
    "root_value_sum_delta_total": float(result["root_value_sum_delta_total"]),
    "exactly_once_backup_status": "COMPLETE", "duplicate_retry_rejected": True,
    "same_run_q_visit_update_status": "COMPLETE", "next_wave_status": "READY",
}
report_p.write_text(json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
                    encoding="utf-8")
print("F27_R1_POST_AUDIT=PASS")
print("COMMIT_SHA256=" + commit_sha)
print("COMMIT=" + str(commit_p))
PY
    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=INTERLEAVED_NATIVE_BACKUP_POST_AUDIT_FAILED"
            echo "PRODUCTION_CLI_REPAIR_VALIDATED=true"; echo "MCTS_BACKUP_STARTED=true"
            echo "MCTS_BACKUP_COMPLETE=UNKNOWN_REQUIRES_RESULT_AUDIT"
            echo "RL_REPLAY_STARTED=false"; echo "TRAINING_STARTED=false"; echo "GPU_REQUIRED=false"
            echo "RESULT=$write_result"; echo "REPORT=$report"; echo "SOURCE_BACKUP=$backup_cli"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local immutable_fail=0
    check_same() {
        local label="$1" path="$2" before="$3" after
        after="$(sha256sum "$path" | awk '{print $1}')" || {
            immutable_fail=1; echo "RECHECK_FAILED=$label:$path" >> "$log"; return; }
        if [ "$before" != "$after" ]; then
            immutable_fail=1; echo "IMMUTABLE_CHANGED=$label:$before:$after:$path" >> "$log"; fi
    }
    check_same wave "$wave" "$wave_before"
    check_same workplan "$workplan" "$workplan_before"
    check_same terminal "$terminal" "$terminal_before"
    check_same packing_roots "$packing_roots" "$roots_before"
    check_same context "$context" "$context_before"
    check_same verified "$verified" "$verified_before"
    check_same field "$field" "$field_before"
    check_same rotamer "$rotamer" "$rotamer_before"
    check_same geometry "$geometry" "$geometry_before"
    check_same old_commit "$old_commit" "$old_before"
    check_same checkpoint "$checkpoint" "$checkpoint_before"
    check_same registry "$registry" "$registry_before"

    if [ "$immutable_fail" -ne 0 ]; then
        {
            echo "STAGE_120F27_R1_STATUS=FAIL"; echo "REASON=IMMUTABLE_AUTHORITY_CHANGED"
            echo "MCTS_BACKUP_STARTED=true"; echo "MCTS_BACKUP_COMPLETE=true"
            echo "RL_REPLAY_STARTED=false"; echo "TRAINING_STARTED=false"; echo "GPU_REQUIRED=false"
            echo "REPORT=$report"; echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local commit_sha commit_path value_delta
    commit_sha="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["commit_sha256"])' "$report")"
    commit_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["commit_path"])' "$report")"
    value_delta="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["root_value_sum_delta_total"])' "$report")"

    {
        echo "STAGE_120F27_R1_STATUS=PASS"
        echo "PRODUCTION_CLI_REPAIRED=true"
        echo "PRODUCTION_CLI=$production_cli"
        echo "PRODUCTION_CLI_SHA256_BEFORE=$audited_cli_sha"
        echo "PRODUCTION_CLI_SHA256_AFTER=$cli_after_sha"
        echo "SOURCE_BACKUP=$backup_cli"
        echo "SOURCE_BACKUP_MANIFEST=$backup_manifest"
        echo "MCTS_BACKUP_STARTED=true"
        echo "MCTS_BACKUP_COMPLETE=true"
        echo "COMMIT_SHA256=$commit_sha"
        echo "COMMIT=$commit_path"
        echo "INPUT_TREE_COUNT=10"
        echo "OUTPUT_TREE_COUNT=10"
        echo "UPDATED_ROOT_COUNT=4"
        echo "NEW_TERMINAL_EVENT_COUNT=5"
        echo "CONTINUOUS_REWARD_EVENT_COUNT=2"
        echo "NEGATIVE_HARD_GATE_EVENT_COUNT=3"
        echo "HISTORICAL_NATIVE_TERMINAL_EVENT_COUNT_PRESERVED=2"
        echo "TOTAL_NATIVE_TERMINAL_BACKUP_COUNT_AFTER=7"
        echo "ROOT_VISIT_DELTA_TOTAL=5"
        echo "ROOT_VALUE_SUM_DELTA_TOTAL=$value_delta"
        echo "EXACTLY_ONCE_BACKUP_STATUS=COMPLETE"
        echo "DUPLICATE_RETRY_REJECTED=true"
        echo "CROSS_ROOT_PARTIAL_COMMIT_PREVENTED=true"
        echo "SAME_RUN_Q_VISIT_UPDATE_STATUS=COMPLETE"
        echo "NEXT_WAVE_STATUS=READY"
        echo "RL_REPLAY_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_EVALUATION_UNCHANGED=true"
        echo "HISTORICAL_BACKUP_COMMIT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "REPORT=$report"
        echo "LOG=$log"
        echo "NEXT=120F28_SAME_TREE_CONTINUATION"
    } | tee "$summary"
    return 0
}

main "$@"
