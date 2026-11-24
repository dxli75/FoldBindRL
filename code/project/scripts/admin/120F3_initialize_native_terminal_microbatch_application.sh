#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F3
# Transactional exactly-once native terminal micro-batch application to live PUCT trees.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local install_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage120f3_${stamp}"
    backup="$report/backup"
    summary="$log_root/120F3_SUMMARY.txt"
    log_file="$log_root/120F3_initialize_native_terminal_microbatch_application.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local module="$project/src/foldbindrl/mcts/native_terminal_microbatch.py"
    local test_file="$project/tests/unit/mcts/test_native_terminal_microbatch.py"
    local doc_file="$project/docs/architecture/native_terminal_microbatch_application_v1.md"

    for required in "$project/pyproject.toml" \
            "$project/src/foldbindrl/mcts/packing_puct_executor.py" \
            "$project/src/foldbindrl/mcts/interleaved_wave_contract.py" \
            "$project/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_120F3_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
            } | tee "$summary" "$log_file"
            return 12031
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_120F3_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
        } | tee "$summary" "$log_file"
        return 12032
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
"""Transactional exactly-once application of native terminal rewards to PUCT trees."""

from __future__ import annotations

import hashlib
import math
import re
from collections import defaultdict
from dataclasses import dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.interleaved_wave_contract import TerminalBackupEvent
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree, SearchNode


NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT = "native-terminal-backup-command-v1"
NATIVE_TERMINAL_MICROBATCH_RECEIPT_CONTRACT = "native-terminal-microbatch-receipt-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class NativeTerminalMicrobatchError(ValueError):
    """Raised before any tree mutation when a native backup batch is invalid."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hash(value: object, label: str) -> str:
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise NativeTerminalMicrobatchError(
            f"{label} must be 64 lowercase hexadecimal characters"
        )
    return result


@dataclass(frozen=True)
class NativeTerminalBackupCommand:
    event: TerminalBackupEvent
    search_path_node_ids: tuple[str, ...]
    command_fingerprint: str

    @classmethod
    def create(
        cls, *, event: TerminalBackupEvent,
        search_path_node_ids: Sequence[str],
    ) -> "NativeTerminalBackupCommand":
        path = tuple(_hash(value, "search path node id") for value in search_path_node_ids)
        if not path or len(path) != len(set(path)):
            raise NativeTerminalMicrobatchError(
                "search path must be non-empty, ordered and acyclic"
            )
        if _sha(list(path)) != event.search_path_fingerprint:
            raise NativeTerminalMicrobatchError(
                "search path node identities differ from terminal event fingerprint"
            )
        core = {
            "contract": NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT,
            "event_id": event.event_id,
            "search_path_node_ids": list(path),
        }
        return cls(event=event, search_path_node_ids=path,
                   command_fingerprint=_sha(core))

    def to_dict(self) -> dict[str, Any]:
        return {
            "contract": NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT,
            "event": self.event.to_dict(),
            "search_path_node_ids": list(self.search_path_node_ids),
            "command_fingerprint": self.command_fingerprint,
        }


def _validate_tree_path(
    tree: PackingPUCTTree, command: NativeTerminalBackupCommand,
) -> tuple[SearchNode, ...]:
    if command.event.root_id != str(tree.task.get("root_id")):
        raise NativeTerminalMicrobatchError("terminal event root identity differs")
    if command.search_path_node_ids[0] != tree.root.node_id:
        raise NativeTerminalMicrobatchError("terminal backup path does not start at tree root")
    try:
        path = tuple(tree.nodes[value] for value in command.search_path_node_ids)
    except KeyError as error:
        raise NativeTerminalMicrobatchError(
            "terminal backup path contains an unknown node"
        ) from error
    for parent, child in zip(path, path[1:], strict=False):
        if child.parent is not parent or child.action_from_parent is None \
                or parent.children.get(child.action_from_parent.key) is not child:
            raise NativeTerminalMicrobatchError(
                "terminal backup path is not a contiguous tree path"
            )
    return path


def apply_native_terminal_microbatch(
    tree: PackingPUCTTree,
    commands: Sequence[NativeTerminalBackupCommand],
) -> Mapping[str, Any]:
    """Validate the complete batch, then atomically add native rewards to paths."""
    values = tuple(commands)
    if not values:
        raise NativeTerminalMicrobatchError("native terminal micro-batch must be non-empty")
    event_ids = [command.event.event_id for command in values]
    command_ids = [command.command_fingerprint for command in values]
    if len(event_ids) != len(set(event_ids)) or len(command_ids) != len(set(command_ids)):
        raise NativeTerminalMicrobatchError("native terminal micro-batch contains duplicates")
    incumbent = set(getattr(tree, "applied_terminal_event_ids", set()))
    duplicate = incumbent.intersection(event_ids)
    if duplicate:
        raise NativeTerminalMicrobatchError(
            "native terminal event was already applied to this tree"
        )

    # Phase 1: validate everything and build a mutation plan. No tree state changes.
    validated: list[tuple[NativeTerminalBackupCommand, tuple[SearchNode, ...]]] = []
    visit_deltas: dict[str, int] = defaultdict(int)
    value_deltas: dict[str, float] = defaultdict(float)
    for command in values:
        reward = float(command.event.reward)
        if not math.isfinite(reward) or not -1.0 <= reward <= 1.0:
            raise NativeTerminalMicrobatchError("native terminal reward is invalid")
        path = _validate_tree_path(tree, command)
        validated.append((command, path))
        for node in path:
            visit_deltas[node.node_id] += 1
            value_deltas[node.node_id] += reward

    for node_id, delta in value_deltas.items():
        node = tree.nodes[node_id]
        if not math.isfinite(node.value_sum + delta):
            raise NativeTerminalMicrobatchError("native backup would create non-finite value")

    root_visits_before = int(tree.root.visits)
    root_value_sum_before = float(tree.root.value_sum)
    native_before = int(getattr(tree, "native_terminal_backup_count", 0))

    # Phase 2: commit the prevalidated mutation plan.
    for node_id in sorted(visit_deltas):
        node = tree.nodes[node_id]
        node.visits += visit_deltas[node_id]
        node.value_sum += value_deltas[node_id]
    tree.native_terminal_backup_count = native_before + len(values)
    tree.applied_terminal_event_ids = incumbent.union(event_ids)

    node_updates = [{
        "node_id": node_id,
        "visit_delta": visit_deltas[node_id],
        "value_sum_delta": value_deltas[node_id],
    } for node_id in sorted(visit_deltas)]
    core = {
        "contract": NATIVE_TERMINAL_MICROBATCH_RECEIPT_CONTRACT,
        "task_id": str(tree.task["task_id"]),
        "root_id": str(tree.task["root_id"]),
        "root_node_id": tree.root.node_id,
        "event_ids": sorted(event_ids),
        "command_fingerprints": sorted(command_ids),
        "native_terminal_backup_count_before": native_before,
        "native_terminal_backup_count_after": tree.native_terminal_backup_count,
        "root_visit_count_before": root_visits_before,
        "root_visit_count_after": tree.root.visits,
        "root_value_sum_before": root_value_sum_before,
        "root_value_sum_after": tree.root.value_sum,
        "updated_node_count": len(node_updates),
        "node_updates": node_updates,
    }
    return {**core, "receipt_fingerprint": _sha(core)}


__all__ = [
    "NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT",
    "NATIVE_TERMINAL_MICROBATCH_RECEIPT_CONTRACT",
    "NativeTerminalBackupCommand", "NativeTerminalMicrobatchError",
    "apply_native_terminal_microbatch",
]
PY

    cat > "$test_file" <<'PY'
import pytest

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.interleaved_wave_contract import TerminalBackupEvent
from foldbindrl.mcts.native_terminal_microbatch import (
    NativeTerminalBackupCommand,
    NativeTerminalMicrobatchError,
    apply_native_terminal_microbatch,
)
from foldbindrl.mcts.packing_puct_executor import (
    PackingPUCTTree,
    SearchAction,
    SearchNode,
    sha,
)


TASK = {
    "task_id": "task", "root_id": "seed", "context_id": "ctx",
    "scaffold_id": "HHH", "pose_id": "pose",
    "initial_state": {
        "context_id": "ctx", "sequence": "AAA", "mutation_history": [],
        "remaining_budget": 2, "viable_packing_fingerprints": ["a" * 64],
        "rotamer_assignments": [],
    },
}


def _tree():
    tree = PackingPUCTTree(
        task=TASK, root_record={}, verified_context={}, maximum_branching=2,
        c_puct=1.5,
    )
    child = SearchNode(
        context_id="ctx", sequence="AKA", mutation_history=((1, "A", "K"),),
        remaining_budget=1, viable_packing_fingerprints=("b" * 64,),
        rotamer_assignments=((1, "K"),), prior=0.7, parent=tree.root,
        action_from_parent=SearchAction(1, "K", 0.7), visits=2, value_sum=0.2,
    )
    tree.root.children[child.action_from_parent.key] = child
    tree.nodes[child.node_id] = child
    tree.root.visits = 4
    tree.root.value_sum = 0.4
    return tree, child


def _command(tree, child, candidate="candidate", reward=0.8):
    path = [tree.root.node_id, child.node_id]
    event = TerminalBackupEvent.create(
        candidate_id=candidate, root_id="seed",
        search_path_fingerprint=sha(path),
        terminal_evaluation_sha256="e" * 64,
        terminal_status="PASS_REWARD_READY", reward=reward,
    )
    return NativeTerminalBackupCommand.create(
        event=event, search_path_node_ids=path,
    )


def test_native_terminal_reward_updates_full_path_once():
    tree, child = _tree()
    command = _command(tree, child)
    receipt = apply_native_terminal_microbatch(tree, (command,))
    assert tree.root.visits == 5 and tree.root.value_sum == pytest.approx(1.2)
    assert child.visits == 3 and child.value_sum == pytest.approx(1.0)
    assert tree.native_terminal_backup_count == 1
    assert command.event.event_id in tree.applied_terminal_event_ids
    assert receipt["root_visit_count_after"] == 5
    with pytest.raises(NativeTerminalMicrobatchError, match="already applied"):
        apply_native_terminal_microbatch(tree, (command,))


def test_invalid_second_command_leaves_entire_batch_unmodified():
    tree, child = _tree()
    good = _command(tree, child)
    other_tree, other_child = _tree()
    bad_path = [other_tree.root.node_id, "f" * 64]
    bad_event = TerminalBackupEvent.create(
        candidate_id="bad", root_id="seed",
        search_path_fingerprint=sha(bad_path),
        terminal_evaluation_sha256="d" * 64,
        terminal_status="FAIL_COMPLEX_VALIDITY_GATE", reward=-1.0,
    )
    bad = NativeTerminalBackupCommand.create(
        event=bad_event, search_path_node_ids=bad_path,
    )
    before = (tree.root.visits, tree.root.value_sum, child.visits, child.value_sum)
    with pytest.raises(NativeTerminalMicrobatchError, match="unknown node"):
        apply_native_terminal_microbatch(tree, (good, bad))
    assert (tree.root.visits, tree.root.value_sum, child.visits, child.value_sum) == before
    assert not getattr(tree, "applied_terminal_event_ids", set())


def test_path_fingerprint_mismatch_is_rejected_before_command_creation():
    tree, child = _tree()
    event = TerminalBackupEvent.create(
        candidate_id="candidate", root_id="seed",
        search_path_fingerprint="f" * 64,
        terminal_evaluation_sha256="e" * 64,
        terminal_status="PASS_REWARD_READY", reward=0.2,
    )
    with pytest.raises(NativeTerminalMicrobatchError, match="fingerprint"):
        NativeTerminalBackupCommand.create(
            event=event, search_path_node_ids=(tree.root.node_id, child.node_id),
        )
PY

    cat > "$doc_file" <<'MD'
# Native Terminal Micro-batch Application v1

Stage 120F3 applies real terminal rewards to every node on the original root-to-leaf
search path. Each event is bound to candidate, root, path fingerprint and terminal
evaluation artifact. An event ID may be committed to a tree only once.

Application is transactional at micro-batch scope: all event identities, paths, rewards
and node relationships are validated first. Only after every command passes are visit
and value-sum deltas committed. A bad event therefore cannot leave a partially updated
tree.

Native backups are counted separately from bootstrap neural/fallback simulations. They
update tree Q/visit statistics immediately but do not change the Policy-Value checkpoint,
terminal reward definition, replay data or promotion state.

This stage does not yet run structure predictors or wire production wave orchestration.
MD

    "$python_bin" -m py_compile "$module" "$test_file" \
        >> "$log_file" 2>&1 || syntax_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -c \
        'from foldbindrl.mcts.native_terminal_microbatch import apply_native_terminal_microbatch; print("NATIVE_MICROBATCH_IMPORT=PASS")' \
        >> "$log_file" 2>&1 || import_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$test_file" \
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
            echo 'STAGE_120F3_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 12039
    fi

    {
        echo 'STAGE_120F3_STATUS=PASS'
        echo 'NATIVE_TERMINAL_MICROBATCH_APPLICATION_READY=true'
        echo 'FULL_ROOT_TO_LEAF_REWARD_BACKUP_READY=true'
        echo 'TRANSACTIONAL_BATCH_VALIDATION_READY=true'
        echo 'DUPLICATE_TERMINAL_EVENT_REJECTED=true'
        echo 'PATH_AND_TERMINAL_ARTIFACT_BINDING_READY=true'
        echo 'NATIVE_AND_BOOTSTRAP_COUNTERS_SEPARATED=true'
        echo 'SAME_RUN_Q_VISIT_UPDATE_READY=true'
        echo 'PRODUCTION_WAVE_ORCHESTRATION_PENDING=true'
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
