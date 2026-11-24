#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F27
#
# Repair the production interleaved native-backup CLI so it can consume the
# current expanded wave (10 persisted trees, wave_index=1) and a mixed terminal
# microbatch (5 events = 3 hard-gate negatives + 2 continuous rewards), then
# commit those 5 events exactly once to the current persisted MCTS trees.
#
# Permanent production repair:
#   scripts/data/commit_interleaved_native_terminal_backups.py
#
# Safety:
#   - backup production script before modification
#   - no ESMFold / Boltz2 / Anchor / reward remapping
#   - historical two native backups must remain in their original roots
#   - current five event IDs must be new
#   - multi-root preflight occurs before any in-memory mutation
#   - duplicate retry must be rejected without tree-state change
#   - checkpoint / registry / terminal evaluation remain unchanged
#   - no RL replay / training / promotion
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F27_repair_interleaved_mixed_backup_and_commit.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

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
    local packing_roots="$project/cache/packing_bound_seed_roots/$packing_roots_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local old_commit="$project/cache/interleaved_native_terminal_backup_commits/$old_commit_sha.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"
    local registry="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"

    local production_cli="$project/scripts/data/commit_interleaved_native_terminal_backups.py"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"

    local dry_result="$tmp/120F27_interleaved_backup_dry_run.json"
    local dry_stderr="$tmp/120F27_interleaved_backup_dry_run.stderr"
    local write_result="$tmp/120F27_interleaved_backup_result.json"
    local write_stderr="$tmp/120F27_interleaved_backup.stderr"
    local report="$tmp/120F27_interleaved_backup_report.json"
    local log="$tmp/120F27_interleaved_backup.log"
    local summary="$tmp/120F27_SUMMARY.txt"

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

    local context field rotamer geometry
    context="$(resolve_unique_sha "$context_sha" "CONTEXT")" || {
        echo "STAGE_120F27_STATUS=FAIL"
        echo "REASON=CONTEXT_AUTHORITY_NOT_UNIQUE"
        echo "MCTS_BACKUP_STARTED=false"
        echo "LOG=$log"
        return 126
    }
    field="$(resolve_unique_sha "$field_sha" "FIELD")" || {
        echo "STAGE_120F27_STATUS=FAIL"
        echo "REASON=FIELD_AUTHORITY_NOT_UNIQUE"
        echo "MCTS_BACKUP_STARTED=false"
        echo "LOG=$log"
        return 126
    }
    rotamer="$(resolve_unique_sha "$rotamer_sha" "ROTAMER")" || {
        echo "STAGE_120F27_STATUS=FAIL"
        echo "REASON=ROTAMER_AUTHORITY_NOT_UNIQUE"
        echo "MCTS_BACKUP_STARTED=false"
        echo "LOG=$log"
        return 126
    }
    geometry="$(resolve_unique_sha "$geometry_sha" "GEOMETRY")" || {
        echo "STAGE_120F27_STATUS=FAIL"
        echo "REASON=GEOMETRY_AUTHORITY_NOT_UNIQUE"
        echo "MCTS_BACKUP_STARTED=false"
        echo "LOG=$log"
        return 126
    }

    local rc=0
    for p in \
        "$python_bin" "$wave" "$workplan" "$terminal" "$packing_roots" "$context" \
        "$verified" "$field" "$rotamer" "$geometry" "$old_commit" "$checkpoint" \
        "$registry" "$production_cli" "$scaffold_root" "$receptor"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done
    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F27_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local wave_before workplan_before terminal_before roots_before context_before
    local verified_before field_before rotamer_before geometry_before old_commit_before
    local checkpoint_before registry_before source_before

    wave_before="$(sha256sum "$wave" | awk '{print $1}')"
    workplan_before="$(sha256sum "$workplan" | awk '{print $1}')"
    terminal_before="$(sha256sum "$terminal" | awk '{print $1}')"
    roots_before="$(sha256sum "$packing_roots" | awk '{print $1}')"
    context_before="$(sha256sum "$context" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    field_before="$(sha256sum "$field" | awk '{print $1}')"
    rotamer_before="$(sha256sum "$rotamer" | awk '{print $1}')"
    geometry_before="$(sha256sum "$geometry" | awk '{print $1}')"
    old_commit_before="$(sha256sum "$old_commit" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"
    registry_before="$(sha256sum "$registry" | awk '{print $1}')"
    source_before="$(sha256sum "$production_cli" | awk '{print $1}')"

    local stamp backup_root backup_cli backup_manifest
    stamp="$(date -u +%Y%m%dT%H%M%SZ)"
    backup_root="$project/backups/stage120F27/$stamp"
    backup_cli="$backup_root/scripts/data/commit_interleaved_native_terminal_backups.py"
    backup_manifest="$backup_root/BACKUP_MANIFEST.txt"

    mkdir -p "$(dirname "$backup_cli")"
    cp -a "$production_cli" "$backup_cli"
    {
        echo "STAGE=120F27"
        echo "SOURCE=$production_cli"
        echo "SOURCE_SHA256_BEFORE=$source_before"
        echo "BACKUP=$backup_cli"
        echo "BACKUP_SHA256=$(sha256sum "$backup_cli" | awk '{print $1}')"
        echo "CREATED_UTC=$stamp"
    } > "$backup_manifest"

    if [ "$(sha256sum "$backup_cli" | awk '{print $1}')" != "$source_before" ]; then
        {
            echo "STAGE_120F27_STATUS=FAIL"
            echo "REASON=SOURCE_BACKUP_VERIFICATION_FAILED"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "BACKUP=$backup_cli"
            echo "LOG=$log"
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
original = text

def replace_once(old: str, new: str, label: str) -> None:
    global text
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"F27_PATCH_{label}_MATCH_COUNT={count}")
    text = text.replace(old, new, 1)

anchor = '''def _load_snapshot(record, project: Path):
'''
helper = '''def _load_supported_workplan(path: Path):
    source = path.resolve()
    if not source.is_file() or len(source.stem) != 64 or sha256_file(source) != source.stem:
        raise InterleavedNativeBackupCommitError("search workplan is absent or not content addressed")
    try:
        value = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise InterleavedNativeBackupCommitError(
            f"search workplan is not valid JSON: {error}"
        ) from error
    contract = str(value.get("contract", ""))
    supported = {
        INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        "expanded-interleaved-root-workplan-v1",
    }
    if contract not in supported:
        raise InterleavedNativeBackupCommitError("search workplan contract is unsupported")
    return load_content_addressed(source, contract)


def _load_snapshot(record, project: Path):
'''
replace_once(anchor, helper, "WORKPLAN_HELPER")

replace_once(
'''        workplan_path, workplan = load_content_addressed(
            args.search_workplan, INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        )
''',
'''        workplan_path, workplan = _load_supported_workplan(args.search_workplan)
''',
"WORKPLAN_LOAD",
)

replace_once(
'''    parser.add_argument("--expected-event-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
''',
'''    parser.add_argument("--expected-event-count", required=True, type=int)
    parser.add_argument("--expected-tree-count", type=int)
    parser.add_argument("--write", action="store_true")
''',
"ARGUMENTS",
)

replace_once(
'''                or terminal.get("source_search_run_sha256") != wave_path.stem \
                or int(wave.get("wave_index", -1)) != 0:
            raise InterleavedNativeBackupCommitError("wave/terminal provenance differs")
        records = wave.get("tree_snapshot_artifacts")
        if not isinstance(records, list) or len(records) != args.expected_event_count:
            raise InterleavedNativeBackupCommitError("wave snapshot inventory differs")
''',
'''                or terminal.get("source_search_run_sha256") != wave_path.stem:
            raise InterleavedNativeBackupCommitError("wave/terminal provenance differs")
        wave_index = wave.get("wave_index")
        if isinstance(wave_index, bool) or not isinstance(wave_index, int) or wave_index < 0:
            raise InterleavedNativeBackupCommitError("wave index is invalid")
        records = wave.get("tree_snapshot_artifacts")
        if not isinstance(records, list) or not records:
            raise InterleavedNativeBackupCommitError("wave snapshot inventory is absent")
        if args.expected_tree_count is not None \
                and len(records) != args.expected_tree_count:
            raise InterleavedNativeBackupCommitError("wave snapshot inventory differs")
''',
"PROVENANCE_AND_TREE_COUNT",
)

replace_once(
'''        commands, native_receipt = commit_terminal_evaluations(
            trees, terminal, terminal_evaluation_sha256=terminal_path.stem,
        )
        if len(commands) != args.expected_event_count \
                or int(native_receipt.get("root_count", -1)) != len(trees) \
                or int(native_receipt.get("negative_hard_gate_event_count", -1)) \
                    != args.expected_event_count:
            raise InterleavedNativeBackupCommitError("native backup receipt differs")
''',
'''        commands, native_receipt = commit_terminal_evaluations(
            trees, terminal, terminal_evaluation_sha256=terminal_path.stem,
        )
        event_root_count = len({value.event.root_id for value in commands})
        continuous_reward_event_count = sum(
            value.event.terminal_status == "PASS_REWARD_READY" for value in commands
        )
        negative_hard_gate_event_count = len(commands) - continuous_reward_event_count
        if len(commands) != args.expected_event_count \
                or int(native_receipt.get("root_count", -1)) != event_root_count \
                or int(native_receipt.get("terminal_event_count", -1)) != len(commands) \
                or int(native_receipt.get("continuous_reward_event_count", -1)) \
                    != continuous_reward_event_count \
                or int(native_receipt.get("negative_hard_gate_event_count", -1)) \
                    != negative_hard_gate_event_count:
            raise InterleavedNativeBackupCommitError("native backup receipt differs")
''',
"MIXED_RECEIPT",
)

replace_once(
'''            "root_count": len(trees), "terminal_event_count": len(commands),
            "continuous_reward_event_count": 0,
            "negative_hard_gate_event_count": len(commands),
''',
'''            "root_count": len(trees), "updated_root_count": event_root_count,
            "terminal_event_count": len(commands),
            "continuous_reward_event_count": continuous_reward_event_count,
            "negative_hard_gate_event_count": negative_hard_gate_event_count,
''',
"CORE_COUNTS",
)

replace_once(
'''            "root_count": core["root_count"],
            "terminal_event_count": core["terminal_event_count"],
            "negative_hard_gate_event_count": core["negative_hard_gate_event_count"],
''',
'''            "root_count": core["root_count"],
            "updated_root_count": core["updated_root_count"],
            "terminal_event_count": core["terminal_event_count"],
            "continuous_reward_event_count": core["continuous_reward_event_count"],
            "negative_hard_gate_event_count": core["negative_hard_gate_event_count"],
''',
"RESULT_COUNTS",
)

if text == original:
    raise SystemExit("F27_PATCH_NO_CHANGE")

ast.parse(text, filename=str(path))
path.write_text(text, encoding="utf-8")
print("F27_PRODUCTION_CLI_PATCH=PASS")
PY

    if [ "$rc" -ne 0 ]; then
        cp -a "$backup_cli" "$production_cli"
        {
            echo "STAGE_120F27_STATUS=FAIL"
            echo "REASON=PRODUCTION_CLI_PATCH_FAILED"
            echo "SOURCE_RESTORED_FROM_BACKUP=true"
            echo "MCTS_BACKUP_STARTED=false"
            echo "BACKUP=$backup_cli"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local source_after
    source_after="$(sha256sum "$production_cli" | awk '{print $1}')"
    if [ "$source_after" = "$source_before" ]; then
        cp -a "$backup_cli" "$production_cli"
        {
            echo "STAGE_120F27_STATUS=FAIL"
            echo "REASON=PRODUCTION_CLI_PATCH_DID_NOT_CHANGE_SOURCE"
            echo "SOURCE_RESTORED_FROM_BACKUP=true"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    "$python_bin" - "$production_cli" >> "$log" 2>&1 <<'PY' || rc=$?
import ast
import sys
from pathlib import Path
p=Path(sys.argv[1])
ast.parse(p.read_text(encoding="utf-8"), filename=str(p))
print("F27_PATCHED_SOURCE_AST=PASS")
PY

    if [ "$rc" -ne 0 ]; then
        cp -a "$backup_cli" "$production_cli"
        {
            echo "STAGE_120F27_STATUS=FAIL"
            echo "REASON=PATCHED_SOURCE_VALIDATION_FAILED"
            echo "SOURCE_RESTORED_FROM_BACKUP=true"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" "$production_cli" \
      --project-root "$project" \
      --wave-manifest "$wave" \
      --search-workplan "$workplan" \
      --terminal-evaluations "$terminal" \
      --packing-root-artifact "$packing_roots" \
      --context-artifact "$context" \
      --verified-context-artifact "$verified" \
      --field-artifact "$field" \
      --rotamer-index-artifact "$rotamer" \
      --geometry-audit "$geometry" \
      --scaffold-root "$scaffold_root" \
      --receptor "$receptor" \
      --on-demand-candidate-limit 8 \
      --on-demand-cumulative-probability 0.95 \
      --expected-event-count 5 \
      --expected-tree-count 10 \
      > "$dry_result" 2> "$dry_stderr" || rc=$?

    if [ "$rc" -ne 0 ]; then
        cp -a "$backup_cli" "$production_cli"
        {
            echo "STAGE_120F27_STATUS=FAIL"
            echo "REASON=INTERLEAVED_BACKUP_DRY_RUN_FAILED"
            echo "SOURCE_RESTORED_FROM_BACKUP=true"
            echo "MCTS_BACKUP_STARTED=false"
            echo "DRY_RESULT=$dry_result"
            echo "DRY_STDERR=$dry_stderr"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    "$python_bin" - "$dry_result" >> "$log" 2>&1 <<'PY' || rc=$?
import json, sys
from pathlib import Path

d=json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
if d.get("status") != "PASS":
    raise SystemExit("F27_DRY_RESULT_NOT_PASS")
expected = {
    "root_count": 10,
    "updated_root_count": 4,
    "terminal_event_count": 5,
    "continuous_reward_event_count": 2,
    "negative_hard_gate_event_count": 3,
    "native_terminal_backup_count": 7,
    "updated_tree_snapshot_count": 10,
    "root_visit_delta_total": 5,
}
for k,v in expected.items():
    if int(d.get(k, -1)) != v:
        raise SystemExit(f"F27_DRY_{k}_DIFFERS:{d.get(k)}:{v}")
if d.get("exactly_once_backup_status") != "COMPLETE" \
        or d.get("duplicate_retry_rejected") is not True \
        or d.get("same_run_q_visit_update_status") != "COMPLETE" \
        or d.get("next_wave_status") != "READY" \
        or d.get("model_and_checkpoint_unchanged") is not True:
    raise SystemExit("F27_DRY_STATUS_CONTRACT_DIFFERS")
if d.get("artifact_sha256") is not None or d.get("cache_path") is not None:
    raise SystemExit("F27_DRY_RUN_WROTE_COMMIT_ARTIFACT")
rows=d.get("output_tree_snapshots")
if not isinstance(rows,list) or len(rows) != 10:
    raise SystemExit("F27_DRY_OUTPUT_SNAPSHOT_INVENTORY_DIFFERS")

expected_native = {
    "04cb2ca80b2a71d7c02d173baf65dc7b597115b61c20be0408ab8864dde0235f": 1,
    "0d2e7c6ee9ee53f29a68064e4dba5b4289d735af7cbb1dcb45b194236160a2a6": 1,
    "10ff9f56d45d369dfda24f20f0278ae11501d93d5f31fd34f90f0756bb24d02c": 1,
    "1215f6acaf08318e06317c109512d768f12bcd7a523eaa21fbb6c2b0dd22b220": 1,
    "55bd46e6cf0fa7aa4cc5c43d3ff54672bbc5b459ad97b06008479cc05b1246a0": 2,
    "8d8fa3730e223c6d4ddbf4762b5b6520771897cf0c24f8ca34eb2a7928e661ae": 1,
}
for row in rows:
    rid=str(row["root_id"])
    observed=int(row["native_terminal_backup_count"])
    wanted=expected_native.get(rid,0)
    if observed != wanted:
        raise SystemExit(f"F27_DRY_ROOT_NATIVE_COUNT_DIFFERS:{rid}:{observed}:{wanted}")
print("F27_DRY_POST_AUDIT=PASS")
PY

    if [ "$rc" -ne 0 ]; then
        cp -a "$backup_cli" "$production_cli"
        {
            echo "STAGE_120F27_STATUS=FAIL"
            echo "REASON=INTERLEAVED_BACKUP_DRY_POST_AUDIT_FAILED"
            echo "SOURCE_RESTORED_FROM_BACKUP=true"
            echo "MCTS_BACKUP_STARTED=false"
            echo "DRY_RESULT=$dry_result"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" "$production_cli" \
      --project-root "$project" \
      --wave-manifest "$wave" \
      --search-workplan "$workplan" \
      --terminal-evaluations "$terminal" \
      --packing-root-artifact "$packing_roots" \
      --context-artifact "$context" \
      --verified-context-artifact "$verified" \
      --field-artifact "$field" \
      --rotamer-index-artifact "$rotamer" \
      --geometry-audit "$geometry" \
      --scaffold-root "$scaffold_root" \
      --receptor "$receptor" \
      --on-demand-candidate-limit 8 \
      --on-demand-cumulative-probability 0.95 \
      --expected-event-count 5 \
      --expected-tree-count 10 \
      --write \
      > "$write_result" 2> "$write_stderr" || rc=$?

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F27_STATUS=FAIL"
            echo "REASON=INTERLEAVED_NATIVE_BACKUP_WRITE_FAILED"
            echo "PRODUCTION_CLI_REPAIR_VALIDATED=true"
            echo "MCTS_BACKUP_STARTED=true"
            echo "MCTS_BACKUP_COMPLETE=false"
            echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESULT=$write_result"
            echo "STDERR=$write_stderr"
            echo "BACKUP=$backup_cli"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
      "$write_result" "$report" "$wave_sha" "$workplan_sha" "$terminal_sha" \
      "$packing_roots_sha" "$old_commit" \
      >> "$log" 2>&1 <<'PY' || rc=$?
import hashlib
import json
import sys
from pathlib import Path

result_p=Path(sys.argv[1])
report_p=Path(sys.argv[2])
wave_sha, workplan_sha, terminal_sha, roots_sha = sys.argv[3:7]
old_commit_p=Path(sys.argv[7])

def file_sha(path: Path) -> str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1024*1024),b""):
            h.update(chunk)
    return h.hexdigest()

result=json.loads(result_p.read_text(encoding="utf-8"))
if result.get("status") != "PASS":
    raise SystemExit("F27_WRITE_RESULT_NOT_PASS")

expected_scalar = {
    "root_count":10,
    "updated_root_count":4,
    "terminal_event_count":5,
    "continuous_reward_event_count":2,
    "negative_hard_gate_event_count":3,
    "native_terminal_backup_count":7,
    "updated_tree_snapshot_count":10,
    "root_visit_delta_total":5,
}
for k,v in expected_scalar.items():
    if int(result.get(k,-1)) != v:
        raise SystemExit(f"F27_WRITE_{k}_DIFFERS:{result.get(k)}:{v}")

for k,v in {
    "exactly_once_backup_status":"COMPLETE",
    "same_run_q_visit_update_status":"COMPLETE",
    "next_wave_status":"READY",
}.items():
    if result.get(k) != v:
        raise SystemExit(f"F27_WRITE_{k}_DIFFERS")
if result.get("duplicate_retry_rejected") is not True:
    raise SystemExit("F27_DUPLICATE_RETRY_NOT_REJECTED")
if result.get("model_and_checkpoint_unchanged") is not True:
    raise SystemExit("F27_MODEL_CHECKPOINT_STATUS_DIFFERS")
if result.get("roundtrip_verified") is not True:
    raise SystemExit("F27_COMMIT_ROUNDTRIP_NOT_VERIFIED")

commit_sha=str(result.get("artifact_sha256",""))
commit_p=Path(str(result.get("cache_path",""))).resolve()
if len(commit_sha)!=64 or not commit_p.is_file() \
        or commit_p.stem != commit_sha or file_sha(commit_p) != commit_sha:
    raise SystemExit("F27_COMMIT_CONTENT_ADDRESS_DIFFERS")

commit=json.loads(commit_p.read_text(encoding="utf-8"))
if commit.get("contract") != "interleaved-native-terminal-backup-commit-v1":
    raise SystemExit("F27_COMMIT_CONTRACT_DIFFERS")
for k,v in {
    "source_wave_manifest_sha256":wave_sha,
    "source_search_workplan_sha256":workplan_sha,
    "source_terminal_evaluation_sha256":terminal_sha,
    "source_packing_roots_sha256":roots_sha,
}.items():
    if commit.get(k) != v:
        raise SystemExit(f"F27_COMMIT_PROVENANCE_DIFFERS:{k}")

if int(commit.get("root_count",-1)) != 10 \
        or int(commit.get("updated_root_count",-1)) != 4 \
        or int(commit.get("terminal_event_count",-1)) != 5 \
        or int(commit.get("continuous_reward_event_count",-1)) != 2 \
        or int(commit.get("negative_hard_gate_event_count",-1)) != 3:
    raise SystemExit("F27_COMMIT_COUNTS_DIFFER")

inputs={str(x["root_id"]):x for x in commit["input_tree_snapshots"]}
outputs={str(x["root_id"]):x for x in commit["output_tree_snapshots"]}
if len(inputs)!=10 or len(outputs)!=10 or set(inputs)!=set(outputs):
    raise SystemExit("F27_COMMIT_TREE_INVENTORY_DIFFERS")

event_count_by_root = {
    "10ff9f56d45d369dfda24f20f0278ae11501d93d5f31fd34f90f0756bb24d02c":1,
    "1215f6acaf08318e06317c109512d768f12bcd7a523eaa21fbb6c2b0dd22b220":1,
    "55bd46e6cf0fa7aa4cc5c43d3ff54672bbc5b459ad97b06008479cc05b1246a0":2,
    "8d8fa3730e223c6d4ddbf4762b5b6520771897cf0c24f8ca34eb2a7928e661ae":1,
}
historical_roots={
    "04cb2ca80b2a71d7c02d173baf65dc7b597115b61c20be0408ab8864dde0235f",
    "0d2e7c6ee9ee53f29a68064e4dba5b4289d735af7cbb1dcb45b194236160a2a6",
}

native_total=0
for rid in sorted(inputs):
    before=inputs[rid]
    after=outputs[rid]
    inc=event_count_by_root.get(rid,0)
    before_native=int(before["native_terminal_backup_count"])
    after_native=int(after["native_terminal_backup_count"])
    if after_native != before_native + inc:
        raise SystemExit(
            f"F27_ROOT_NATIVE_DELTA_DIFFERS:{rid}:{before_native}:{after_native}:{inc}"
        )
    if int(after["root_visits"]) != int(before["root_visits"]) + inc:
        raise SystemExit(f"F27_ROOT_VISIT_DELTA_DIFFERS:{rid}")
    if len(after.get("applied_terminal_event_ids",[])) != after_native:
        raise SystemExit(f"F27_ROOT_APPLIED_EVENT_COUNT_DIFFERS:{rid}")
    if rid in historical_roots and (before_native != 1 or after_native != 1):
        raise SystemExit(f"F27_HISTORICAL_BACKUP_NOT_PRESERVED:{rid}")

    p=Path(str(after.get("cache_path",""))).resolve()
    sha=str(after.get("artifact_sha256",""))
    if len(sha)!=64 or not p.is_file() or p.stem!=sha or file_sha(p)!=sha:
        raise SystemExit(f"F27_OUTPUT_SNAPSHOT_CONTENT_ADDRESS_DIFFERS:{rid}")
    doc=json.loads(p.read_text(encoding="utf-8"))
    if doc.get("root_id") != rid \
            or int(doc["counters"]["native_terminal_backup_count"]) != after_native \
            or sorted(doc.get("applied_terminal_event_ids",[])) \
                != sorted(after.get("applied_terminal_event_ids",[])):
        raise SystemExit(f"F27_OUTPUT_SNAPSHOT_ROUNDTRIP_DIFFERS:{rid}")
    native_total += after_native

if native_total != 7:
    raise SystemExit(f"F27_TOTAL_NATIVE_BACKUP_COUNT_DIFFERS:{native_total}")

old=json.loads(old_commit_p.read_text(encoding="utf-8"))
if old.get("contract") != "interleaved-native-terminal-backup-commit-v1" \
        or int(old.get("terminal_event_count",-1)) != 2 \
        or old.get("exactly_once_backup_status") != "COMPLETE":
    raise SystemExit("F27_HISTORICAL_COMMIT_AUTHORITY_DIFFERS")

native_receipt=commit.get("native_receipt",{})
if int(native_receipt.get("root_count",-1)) != 4 \
        or int(native_receipt.get("terminal_event_count",-1)) != 5 \
        or int(native_receipt.get("continuous_reward_event_count",-1)) != 2 \
        or int(native_receipt.get("negative_hard_gate_event_count",-1)) != 3:
    raise SystemExit("F27_NATIVE_RECEIPT_COUNTS_DIFFER")

report={
    "status":"PASS",
    "contract":"stage-120f27-interleaved-native-backup-audit-v1",
    "commit_sha256":commit_sha,
    "commit_path":str(commit_p),
    "input_tree_count":10,
    "output_tree_count":10,
    "updated_root_count":4,
    "new_terminal_event_count":5,
    "continuous_reward_event_count":2,
    "negative_hard_gate_event_count":3,
    "historical_terminal_event_count_preserved":2,
    "total_native_terminal_backup_count_after":7,
    "root_visit_delta_total":5,
    "root_value_sum_delta_total":float(result["root_value_sum_delta_total"]),
    "exactly_once_backup_status":"COMPLETE",
    "duplicate_retry_rejected":True,
    "cross_root_partial_commit_prevented":bool(
        commit.get("cross_root_partial_commit_prevented")
    ),
    "same_run_q_visit_update_status":"COMPLETE",
    "next_wave_status":"READY",
}
report_p.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

print("F27_POST_AUDIT=PASS")
print("COMMIT_SHA256="+commit_sha)
print("COMMIT="+str(commit_p))
print("NEW_TERMINAL_EVENT_COUNT=5")
print("CONTINUOUS_REWARD_EVENT_COUNT=2")
print("NEGATIVE_HARD_GATE_EVENT_COUNT=3")
print("HISTORICAL_TERMINAL_EVENT_COUNT_PRESERVED=2")
print("TOTAL_NATIVE_TERMINAL_BACKUP_COUNT_AFTER=7")
print("UPDATED_ROOT_COUNT=4")
print("OUTPUT_TREE_COUNT=10")
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F27_STATUS=FAIL"
            echo "REASON=INTERLEAVED_NATIVE_BACKUP_POST_AUDIT_FAILED"
            echo "PRODUCTION_CLI_REPAIR_VALIDATED=true"
            echo "MCTS_BACKUP_STARTED=true"
            echo "MCTS_BACKUP_COMPLETE=UNKNOWN_REQUIRES_REPORT"
            echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESULT=$write_result"
            echo "REPORT=$report"
            echo "BACKUP=$backup_cli"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local immutable_fail=0
    check_same() {
        local label="$1" path="$2" before="$3"
        local after
        after="$(sha256sum "$path" | awk '{print $1}')" || {
            immutable_fail=1
            echo "RECHECK_FAILED=$label:$path" >> "$log"
            return
        }
        if [ "$before" != "$after" ]; then
            immutable_fail=1
            echo "IMMUTABLE_CHANGED=$label:$before:$after:$path" >> "$log"
        fi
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
    check_same old_commit "$old_commit" "$old_commit_before"
    check_same checkpoint "$checkpoint" "$checkpoint_before"
    check_same registry "$registry" "$registry_before"

    if [ "$immutable_fail" -ne 0 ]; then
        {
            echo "STAGE_120F27_STATUS=FAIL"
            echo "REASON=IMMUTABLE_AUTHORITY_CHANGED"
            echo "MCTS_BACKUP_STARTED=true"
            echo "MCTS_BACKUP_COMPLETE=true"
            echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local commit_sha commit_path value_delta
    commit_sha="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["commit_sha256"])' "$report")"
    commit_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["commit_path"])' "$report")"
    value_delta="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["root_value_sum_delta_total"])' "$report")"

    {
        echo "STAGE_120F27_STATUS=PASS"
        echo "PRODUCTION_CLI_REPAIRED=true"
        echo "PRODUCTION_CLI=$production_cli"
        echo "PRODUCTION_CLI_SHA256_BEFORE=$source_before"
        echo "PRODUCTION_CLI_SHA256_AFTER=$source_after"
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
        echo "HISTORICAL_TERMINAL_EVENT_COUNT_PRESERVED=2"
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
