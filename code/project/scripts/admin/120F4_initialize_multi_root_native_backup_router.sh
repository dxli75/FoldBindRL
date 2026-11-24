#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F4
# Globally preflight and route one native terminal micro-batch across PUCT roots.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local install_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage120f4_${stamp}"
    backup="$report/backup"
    summary="$log_root/120F4_SUMMARY.txt"
    log_file="$log_root/120F4_initialize_multi_root_native_backup_router.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local module="$project/src/foldbindrl/mcts/multi_root_native_terminal.py"
    local test_file="$project/tests/unit/mcts/test_multi_root_native_terminal.py"
    local doc_file="$project/docs/architecture/multi_root_native_terminal_router_v1.md"

    for required in "$project/pyproject.toml" \
            "$project/src/foldbindrl/mcts/native_terminal_microbatch.py" \
            "$project/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_120F4_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
            } | tee "$summary" "$log_file"
            return 12041
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_120F4_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
        } | tee "$summary" "$log_file"
        return 12042
    fi

    for target in "$module" "$test_file" "$doc_file"; do
        if [ -f "$target" ]; then
            relative="${target#"$project/"}"
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || install_rc=1
        else
            echo "${target#"$project/"}" >> "$backup/CREATED_FILES.txt"
        fi
    done
    mkdir -p "$(dirname "$module")" "$(dirname "$test_file")" "$(dirname "$doc_file")"

    cat > "$module" <<'PY'
"""Global preflight and root routing for native terminal micro-batches."""

from __future__ import annotations

import hashlib
import math
from collections import defaultdict
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.interleaved_wave_contract import (
    TERMINAL_BACKUP_EVENT_CONTRACT,
    TerminalBackupEvent,
)
from foldbindrl.mcts.native_terminal_microbatch import (
    NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT,
    NATIVE_TERMINAL_MICROBATCH_RECEIPT_CONTRACT,
    NativeTerminalBackupCommand,
    NativeTerminalMicrobatchError,
    apply_native_terminal_microbatch,
)
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree


MULTI_ROOT_NATIVE_TERMINAL_RECEIPT_CONTRACT = \
    "multi-root-native-terminal-microbatch-receipt-v1"


class MultiRootNativeTerminalError(ValueError):
    """Raised before any root is changed when global routing is invalid."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _validate_event(event: TerminalBackupEvent) -> None:
    core = {
        "contract": TERMINAL_BACKUP_EVENT_CONTRACT,
        "candidate_id": event.candidate_id,
        "root_id": event.root_id,
        "search_path_fingerprint": event.search_path_fingerprint,
        "terminal_evaluation_sha256": event.terminal_evaluation_sha256,
        "terminal_status": event.terminal_status,
        "reward": float(event.reward),
    }
    if event.event_id != _sha(core):
        raise MultiRootNativeTerminalError("terminal event fingerprint differs")


def _validate_command(command: NativeTerminalBackupCommand) -> None:
    _validate_event(command.event)
    core = {
        "contract": NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT,
        "event_id": command.event.event_id,
        "search_path_node_ids": list(command.search_path_node_ids),
    }
    if command.command_fingerprint != _sha(core):
        raise MultiRootNativeTerminalError("native backup command fingerprint differs")
    if _sha(list(command.search_path_node_ids)) \
            != command.event.search_path_fingerprint:
        raise MultiRootNativeTerminalError("command path/event fingerprint differs")


def _preflight_group(
    tree: PackingPUCTTree,
    commands: Sequence[NativeTerminalBackupCommand],
) -> None:
    root_id = str(tree.task.get("root_id"))
    incumbent = set(getattr(tree, "applied_terminal_event_ids", set()))
    event_ids = [command.event.event_id for command in commands]
    if len(event_ids) != len(set(event_ids)) or incumbent.intersection(event_ids):
        raise MultiRootNativeTerminalError(
            "terminal event is duplicated or already applied"
        )
    value_deltas: dict[str, float] = defaultdict(float)
    for command in commands:
        _validate_command(command)
        if command.event.root_id != root_id:
            raise MultiRootNativeTerminalError("terminal event was routed to the wrong root")
        if not command.search_path_node_ids \
                or command.search_path_node_ids[0] != tree.root.node_id:
            raise MultiRootNativeTerminalError("terminal path does not start at routed root")
        try:
            path = tuple(tree.nodes[value] for value in command.search_path_node_ids)
        except KeyError as error:
            raise MultiRootNativeTerminalError(
                "terminal path contains an unknown routed-tree node"
            ) from error
        for parent, child in zip(path, path[1:], strict=False):
            if child.parent is not parent or child.action_from_parent is None \
                    or parent.children.get(child.action_from_parent.key) is not child:
                raise MultiRootNativeTerminalError(
                    "terminal path is not contiguous in the routed tree"
                )
        reward = float(command.event.reward)
        if not math.isfinite(reward) or not -1.0 <= reward <= 1.0:
            raise MultiRootNativeTerminalError("terminal reward is invalid")
        for node in path:
            value_deltas[node.node_id] += reward
    for node_id, delta in value_deltas.items():
        if not math.isfinite(tree.nodes[node_id].value_sum + delta):
            raise MultiRootNativeTerminalError(
                "multi-root backup would produce non-finite tree value"
            )


def apply_multi_root_native_terminal_microbatch(
    trees_by_root_id: Mapping[str, PackingPUCTTree],
    commands: Sequence[NativeTerminalBackupCommand],
) -> Mapping[str, Any]:
    """Globally validate the batch, then commit deterministic per-root updates."""
    trees = dict(trees_by_root_id)
    values = tuple(commands)
    if not trees or not values:
        raise MultiRootNativeTerminalError("trees and commands must both be non-empty")
    for key, tree in trees.items():
        if str(key) != str(tree.task.get("root_id")):
            raise MultiRootNativeTerminalError("tree mapping key differs from root identity")
    event_ids = [command.event.event_id for command in values]
    command_ids = [command.command_fingerprint for command in values]
    if len(event_ids) != len(set(event_ids)) or len(command_ids) != len(set(command_ids)):
        raise MultiRootNativeTerminalError("global terminal micro-batch contains duplicates")

    grouped: dict[str, list[NativeTerminalBackupCommand]] = defaultdict(list)
    for command in values:
        root_id = command.event.root_id
        if root_id not in trees:
            raise MultiRootNativeTerminalError("terminal event has no matching root tree")
        grouped[root_id].append(command)

    # Global phase 1: every root and every path is validated before any mutation.
    for root_id in sorted(grouped):
        _preflight_group(trees[root_id], grouped[root_id])

    tree_before = {
        root_id: {
            "nodes": {
                node_id: (node.visits, node.value_sum)
                for node_id, node in tree.nodes.items()
            },
            "native": int(getattr(tree, "native_terminal_backup_count", 0)),
            "events": set(getattr(tree, "applied_terminal_event_ids", set())),
        }
        for root_id, tree in trees.items() if root_id in grouped
    }
    receipts = []
    try:
        # Phase 2 cannot fail for physical validation reasons after global preflight.
        for root_id in sorted(grouped):
            receipts.append(apply_native_terminal_microbatch(
                trees[root_id], tuple(grouped[root_id]),
            ))
    except Exception as error:
        # This indicates an implementation invariant, not bad scientific input.
        # Restore simple scalar/set mutations so no cross-root partial commit survives.
        for root_id, before in tree_before.items():
            tree = trees[root_id]
            for node_id, (visits, value_sum) in before["nodes"].items():
                tree.nodes[node_id].visits = visits
                tree.nodes[node_id].value_sum = value_sum
            tree.native_terminal_backup_count = before["native"]
            tree.applied_terminal_event_ids = before["events"]
        raise MultiRootNativeTerminalError(
            f"unexpected per-root commit failure after global preflight: {error}"
        ) from error

    for receipt in receipts:
        if receipt.get("contract") != NATIVE_TERMINAL_MICROBATCH_RECEIPT_CONTRACT:
            raise MultiRootNativeTerminalError("per-root native receipt contract differs")
    core = {
        "contract": MULTI_ROOT_NATIVE_TERMINAL_RECEIPT_CONTRACT,
        "root_count": len(grouped),
        "terminal_event_count": len(values),
        "continuous_reward_event_count": sum(
            command.event.terminal_status == "PASS_REWARD_READY" for command in values
        ),
        "negative_hard_gate_event_count": sum(
            command.event.terminal_status != "PASS_REWARD_READY" for command in values
        ),
        "root_ids": sorted(grouped),
        "event_ids": sorted(event_ids),
        "per_root_receipt_fingerprints": sorted(
            str(receipt["receipt_fingerprint"]) for receipt in receipts
        ),
        "per_root_receipts": receipts,
    }
    return {**core, "receipt_fingerprint": _sha(core)}


__all__ = [
    "MULTI_ROOT_NATIVE_TERMINAL_RECEIPT_CONTRACT",
    "MultiRootNativeTerminalError",
    "apply_multi_root_native_terminal_microbatch",
]
PY

    cat > "$test_file" <<'PY'
import pytest

from foldbindrl.mcts.interleaved_wave_contract import TerminalBackupEvent
from foldbindrl.mcts.multi_root_native_terminal import (
    MultiRootNativeTerminalError,
    apply_multi_root_native_terminal_microbatch,
)
from foldbindrl.mcts.native_terminal_microbatch import NativeTerminalBackupCommand
from foldbindrl.mcts.packing_puct_executor import (
    PackingPUCTTree,
    SearchAction,
    SearchNode,
    sha,
)


def _tree(root_id, amino_acid):
    task = {
        "task_id": "task-" + root_id, "root_id": root_id, "context_id": "ctx",
        "scaffold_id": "HHH", "pose_id": "pose",
        "initial_state": {
            "context_id": "ctx", "sequence": "AAA", "mutation_history": [],
            "remaining_budget": 2, "viable_packing_fingerprints": ["a" * 64],
            "rotamer_assignments": [],
        },
    }
    tree = PackingPUCTTree(
        task=task, root_record={}, verified_context={}, maximum_branching=2,
        c_puct=1.5,
    )
    child = SearchNode(
        context_id="ctx", sequence="A" + amino_acid + "A",
        mutation_history=((1, "A", amino_acid),), remaining_budget=1,
        viable_packing_fingerprints=("b" * 64,),
        rotamer_assignments=((1, amino_acid),), prior=0.5, parent=tree.root,
        action_from_parent=SearchAction(1, amino_acid, 0.5), visits=2,
        value_sum=0.2,
    )
    tree.root.children[child.action_from_parent.key] = child
    tree.nodes[child.node_id] = child
    tree.root.visits = 4
    tree.root.value_sum = 0.4
    return tree, child


def _command(tree, child, candidate, reward, status="PASS_REWARD_READY"):
    path = [tree.root.node_id, child.node_id]
    event = TerminalBackupEvent.create(
        candidate_id=candidate, root_id=str(tree.task["root_id"]),
        search_path_fingerprint=sha(path), terminal_evaluation_sha256="e" * 64,
        terminal_status=status, reward=reward,
    )
    return NativeTerminalBackupCommand.create(
        event=event, search_path_node_ids=path,
    )


def test_valid_microbatch_updates_two_roots_after_global_preflight():
    first, first_child = _tree("root-1", "K")
    second, second_child = _tree("root-2", "R")
    receipt = apply_multi_root_native_terminal_microbatch(
        {"root-1": first, "root-2": second},
        (_command(first, first_child, "c1", 0.7),
         _command(second, second_child, "c2", -1.0, "FAIL_MONOMER_GATE")),
    )
    assert receipt["root_count"] == 2 and receipt["terminal_event_count"] == 2
    assert first.root.visits == 5 and first.root.value_sum == pytest.approx(1.1)
    assert second.root.visits == 5 and second.root.value_sum == pytest.approx(-0.6)
    assert first.native_terminal_backup_count == second.native_terminal_backup_count == 1


def test_bad_second_root_path_leaves_first_root_unmodified():
    first, first_child = _tree("root-1", "K")
    second, second_child = _tree("root-2", "R")
    good = _command(first, first_child, "c1", 0.7)
    valid_bad = _command(second, second_child, "c2", 0.3)
    bad_path = (second.root.node_id, "f" * 64)
    bad_event = TerminalBackupEvent.create(
        candidate_id="c2", root_id="root-2",
        search_path_fingerprint=sha(list(bad_path)),
        terminal_evaluation_sha256="d" * 64,
        terminal_status="PASS_REWARD_READY", reward=0.3,
    )
    bad = NativeTerminalBackupCommand.create(
        event=bad_event, search_path_node_ids=bad_path,
    )
    before = (first.root.visits, first.root.value_sum, first_child.visits)
    with pytest.raises(MultiRootNativeTerminalError, match="unknown"):
        apply_multi_root_native_terminal_microbatch(
            {"root-1": first, "root-2": second}, (good, bad),
        )
    assert (first.root.visits, first.root.value_sum, first_child.visits) == before
    assert not getattr(first, "applied_terminal_event_ids", set())


def test_missing_root_is_rejected_before_any_update():
    first, child = _tree("root-1", "K")
    command = _command(first, child, "c1", 0.7)
    command = NativeTerminalBackupCommand.create(
        event=TerminalBackupEvent.create(
            candidate_id="other", root_id="root-absent",
            search_path_fingerprint=command.event.search_path_fingerprint,
            terminal_evaluation_sha256="e" * 64,
            terminal_status="PASS_REWARD_READY", reward=0.7,
        ),
        search_path_node_ids=command.search_path_node_ids,
    )
    with pytest.raises(MultiRootNativeTerminalError, match="no matching"):
        apply_multi_root_native_terminal_microbatch({"root-1": first}, (command,))
    assert first.root.visits == 4
PY

    cat > "$doc_file" <<'MD'
# Multi-root Native Terminal Router v1

Production search holds many independent PackingPUCTTree roots. Stage 120F4 validates a
complete native terminal micro-batch across every addressed root before updating any
tree. Events are routed by authoritative root ID, while event, command, path and terminal
artifact fingerprints are independently revalidated.

Only after all roots pass global preflight are deterministic per-root updates committed.
The resulting receipt records all event IDs and per-root receipt fingerprints. This
prevents a late invalid root from leaving earlier roots updated.

This stage does not yet execute a search wave, invoke structure prediction, persist real
wave artifacts or launch a learning cycle.
MD

    "$python_bin" -m py_compile "$module" "$test_file" \
        >> "$log_file" 2>&1 || syntax_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -c \
        'from foldbindrl.mcts.multi_root_native_terminal import apply_multi_root_native_terminal_microbatch; print("MULTI_ROOT_ROUTER_IMPORT=PASS")' \
        >> "$log_file" 2>&1 || import_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$test_file" \
        "$project/tests/unit/mcts/test_native_terminal_microbatch.py" \
        "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
        "$project/tests/unit/mcts/test_interleaved_wave_contract.py" \
        -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?

    if [ "$install_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        for target in "$module" "$test_file" "$doc_file"; do
            relative="${target#"$project/"}"
            [ -f "$backup/$relative" ] && cp -p "$backup/$relative" "$target"
        done
        {
            echo 'STAGE_120F4_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 12049
    fi

    {
        echo 'STAGE_120F4_STATUS=PASS'
        echo 'MULTI_ROOT_NATIVE_BACKUP_ROUTER_READY=true'
        echo 'GLOBAL_MICROBATCH_PREFLIGHT_READY=true'
        echo 'ROOT_ID_AUTHORITATIVE_ROUTING_READY=true'
        echo 'CROSS_ROOT_PARTIAL_COMMIT_PREVENTION_READY=true'
        echo 'EVENT_COMMAND_PATH_FINGERPRINT_REVALIDATION_READY=true'
        echo 'MULTI_ROOT_BACKUP_RECEIPT_READY=true'
        echo 'SEARCH_WAVE_EXECUTION_PENDING=true'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'NEW_LEARNING_CYCLE_LAUNCHED=false'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
