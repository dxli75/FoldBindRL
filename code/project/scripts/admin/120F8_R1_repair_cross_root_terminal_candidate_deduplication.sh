#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F8 R1
# Repair deterministic cross-root Context-Sequence deduplication in a search wave.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local module test_file doc_file patch_rc=0 syntax_rc=0 import_rc=0 test_rc=0
    local rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage120f8_r1_${stamp}"
    backup="$report/backup"
    summary="$log_root/120F8_R1_SUMMARY.txt"
    log_file="$log_root/120F8_R1_repair_cross_root_terminal_candidate_deduplication.log"
    module="$project/src/foldbindrl/mcts/resumable_search_wave.py"
    test_file="$project/tests/unit/mcts/test_resumable_search_wave.py"
    doc_file="$project/docs/architecture/cross_root_terminal_candidate_deduplication_v1.md"

    mkdir -p "$backup" "$log_root" "$(dirname "$doc_file")"
    : > "$log_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$module" ] || [ ! -f "$test_file" ]; then
        {
            echo 'STAGE_120F8_R1_STATUS=FAIL'
            echo 'REASON=REQUIRED_RUNTIME_SOURCE_MISSING'
            echo "MODULE=$module"
            echo "TEST_FILE=$test_file"
        } | tee "$summary" "$log_file"
        return 12091
    fi

    cp -p "$module" "$backup/resumable_search_wave.py"
    cp -p "$test_file" "$backup/test_resumable_search_wave.py"
    if [ -f "$doc_file" ]; then
        cp -p "$doc_file" "$backup/cross_root_terminal_candidate_deduplication_v1.md"
    else
        : > "$backup/DOC_WAS_CREATED"
    fi

    "$python_bin" - "$module" "$test_file" <<'PY' \
        >> "$log_file" 2>&1 || patch_rc=$?
from pathlib import Path
import sys

module = Path(sys.argv[1])
test_file = Path(sys.argv[2])

old = '''    queues = {
        str(tree.task["root_id"]): _candidate_requests(tree, ledger)[:per_root_limit]
        for tree in trees
    }
    selected = []
    while len(selected) < global_limit:
        progressed = False
        for root_id in sorted(queues):
            if queues[root_id] and len(selected) < global_limit:
                selected.append(queues[root_id].pop(0)); progressed = True
        if not progressed:
            break
    if len({value["request_id"] for value in selected}) != len(selected) \\
            or len({value["context_sequence_key"] for value in selected}) != len(selected):
        raise ResumableSearchWaveError("fresh terminal candidate identity collision")
    return selected
'''

new = '''    queues = {
        str(tree.task["root_id"]): _candidate_requests(tree, ledger)[:per_root_limit]
        for tree in trees
    }
    selected = []
    selected_request_ids = set(ledger.issued_request_ids)
    selected_context_sequence_keys = set(ledger.issued_context_sequence_keys)
    while len(selected) < global_limit:
        progressed = False
        for root_id in sorted(queues):
            while queues[root_id] and len(selected) < global_limit:
                candidate = queues[root_id].pop(0)
                request_id = str(candidate["request_id"])
                context_sequence_key = str(candidate["context_sequence_key"])
                if request_id in selected_request_ids \\
                        or context_sequence_key in selected_context_sequence_keys:
                    continue
                selected.append(candidate)
                selected_request_ids.add(request_id)
                selected_context_sequence_keys.add(context_sequence_key)
                progressed = True
                break
        if not progressed:
            break
    if len({value["request_id"] for value in selected}) != len(selected) \\
            or len({value["context_sequence_key"] for value in selected}) != len(selected):
        raise ResumableSearchWaveError("fresh terminal candidate identity collision")
    return selected
'''

source = module.read_text(encoding="utf-8")
if new in source:
    pass
elif source.count(old) == 1:
    source = source.replace(old, new, 1)
else:
    raise RuntimeError(
        "installed resumable search-wave candidate selector differs from Stage 120F5"
    )
module.write_text(source, encoding="utf-8")

test_source = test_file.read_text(encoding="utf-8")
old_signature = '''def _tree(root_id, amino_acid):
    task = {
        "task_id": "task-" + root_id, "root_id": root_id, "context_id": "ctx-" + root_id,
'''
new_signature = '''def _tree(root_id, amino_acid, context_id=None):
    context_id = context_id or "ctx-" + root_id
    task = {
        "task_id": "task-" + root_id, "root_id": root_id, "context_id": context_id,
'''
if new_signature not in test_source:
    if test_source.count(old_signature) != 1:
        raise RuntimeError("installed resumable search-wave test helper differs")
    test_source = test_source.replace(old_signature, new_signature, 1)

old_context = '''            "context_id": "ctx-" + root_id, "sequence": "AAA", "mutation_history": [],
'''
new_context = '''            "context_id": context_id, "sequence": "AAA", "mutation_history": [],
'''
if old_context in test_source:
    if test_source.count(old_context) != 1:
        raise RuntimeError("test initial-state context anchor is ambiguous")
    test_source = test_source.replace(old_context, new_context, 1)

test_name = "test_wave_deduplicates_same_context_sequence_across_roots"
if test_name not in test_source:
    test_source += '''

def test_wave_deduplicates_same_context_sequence_across_roots():
    first = _tree("root-1", "K", context_id="shared-context")
    second = _tree("root-2", "K", context_id="shared-context")
    result = _run((first, second), TerminalCandidateLedger.create(run_id="run"), 0)
    assert result["fresh_terminal_request_count"] == 1
    assert result["terminal_requests"][0]["root_id"] == "root-1"
    ledger = result["terminal_candidate_ledger"]
    assert ledger["issued_candidate_count"] == 1
    assert len(ledger["issued_context_sequence_keys"]) == 1
'''
test_file.write_text(test_source, encoding="utf-8")
print("CROSS_ROOT_CONTEXT_SEQUENCE_DEDUP_PATCH=PASS")
PY

    cat > "$doc_file" <<'MD'
# Cross-root Terminal Candidate Deduplication v1

Different MCTS roots can converge to the same sequence in the same structural context.
Such leaves represent one expensive terminal structure request, not two independent
ESMFold/Boltz2 jobs.

The wave selector now maintains Wave-local request and Context-Sequence identity sets.
Root round-robin order, per-root caps and the global terminal budget remain unchanged.
The first deterministic representative is emitted; later duplicates are skipped while
the selector continues looking for the next distinct candidate from that root.

This is candidate-request deduplication only. It does not merge MCTS trees, alter Q or
visit statistics, relax Exactly-once Backup, or change Policy-Value inference, packing,
terminal rewards, training loss or checkpoint promotion.
MD

    "$python_bin" -m py_compile "$module" "$test_file" \
        >> "$log_file" 2>&1 || syntax_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -c \
        'from foldbindrl.mcts.resumable_search_wave import execute_resumable_search_wave; print("SEARCH_WAVE_DEDUP_IMPORT=PASS")' \
        >> "$log_file" 2>&1 || import_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$test_file" \
        "$project/tests/unit/mcts/test_gpu3_wave_runtime.py" \
        "$project/tests/unit/mcts/test_interleaved_canary_workplan.py" \
        "$project/tests/unit/mcts/test_multi_root_native_terminal.py" \
        "$project/tests/unit/mcts/test_native_terminal_microbatch.py" \
        "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
        "$project/tests/unit/mcts/test_interleaved_wave_contract.py" \
        -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        cp -p "$backup/resumable_search_wave.py" "$module"
        cp -p "$backup/test_resumable_search_wave.py" "$test_file"
        if [ -f "$backup/DOC_WAS_CREATED" ]; then
            rm -f "$doc_file"
        elif [ -f "$backup/cross_root_terminal_candidate_deduplication_v1.md" ]; then
            cp -p "$backup/cross_root_terminal_candidate_deduplication_v1.md" "$doc_file"
        fi
        {
            echo 'STAGE_120F8_R1_STATUS=FAIL'
            echo 'RC=12099'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    {
        echo 'STAGE_120F8_R1_STATUS=PASS'
        echo 'CROSS_ROOT_CONTEXT_SEQUENCE_DEDUPLICATION_READY=true'
        echo 'DETERMINISTIC_FIRST_REPRESENTATIVE_READY=true'
        echo 'ROOT_ROUND_ROBIN_PRESERVED=true'
        echo 'PER_ROOT_AND_GLOBAL_CAPS_PRESERVED=true'
        echo 'DUPLICATE_ESMFOLD_BOLTZ_REQUEST_PREVENTED=true'
        echo 'TREE_Q_AND_VISIT_STATISTICS_UNCHANGED=true'
        echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
        echo 'POLICY_VALUE_NETWORK_UNCHANGED=true'
        echo 'PACKING_AND_TERMINAL_REWARD_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'REAL_GPU3_CANARY_REEXECUTION_REQUIRED=true'
        echo "PATCH_RC=$patch_rc"
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "MODULE=$module"
        echo "TEST_FILE=$test_file"
        echo "DOC=$doc_file"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
