#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F1
# Contract foundation for search/evaluate/backup/resume waves within one MCTS run.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local install_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage120f1_${stamp}"
    backup="$report/backup"
    summary="$log_root/120F1_SUMMARY.txt"
    log_file="$log_root/120F1_initialize_interleaved_mcts_wave_contracts.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local module="$project/src/foldbindrl/mcts/interleaved_wave_contract.py"
    local test_file="$project/tests/unit/mcts/test_interleaved_wave_contract.py"
    local doc_file="$project/docs/architecture/interleaved_mcts_wave_contract_v1.md"

    for required in "$project/pyproject.toml" \
            "$project/src/foldbindrl/context/generalized_multi_scaffold.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_120F1_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
            } | tee "$summary" "$log_file"
            return 1201
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_120F1_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
        } | tee "$summary" "$log_file"
        return 1202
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
"""Immutable contracts for interleaved MCTS search/evaluation/backup waves."""

from __future__ import annotations

import hashlib
import math
import re
from dataclasses import dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical


INTERLEAVED_WAVE_REQUEST_CONTRACT = "interleaved-mcts-wave-request-v1"
TERMINAL_BACKUP_EVENT_CONTRACT = "interleaved-terminal-backup-event-v1"
INTERLEAVED_WAVE_COMMIT_CONTRACT = "interleaved-mcts-wave-commit-v1"
INTERLEAVED_RUN_LEDGER_CONTRACT = "interleaved-mcts-run-ledger-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class InterleavedWaveError(ValueError):
    """Raised when a wave or backup identity chain is not reproducible."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hash(value: object, label: str, *, optional: bool = False) -> str | None:
    if value is None and optional:
        return None
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise InterleavedWaveError(f"{label} must be 64 lowercase hexadecimal characters")
    return result


def _text(value: object, label: str) -> str:
    result = str(value).strip()
    if not result:
        raise InterleavedWaveError(f"{label} must be non-empty")
    return result


@dataclass(frozen=True)
class InterleavedWaveRequest:
    target_id: str
    cycle_id: str
    run_id: str
    wave_index: int
    search_workplan_sha256: str
    checkpoint_sha256: str
    parent_tree_snapshot_sha256: str | None
    simulation_budget: int
    terminal_candidate_budget: int
    request_fingerprint: str

    @classmethod
    def create(
        cls, *, target_id: str, cycle_id: str, run_id: str, wave_index: int,
        search_workplan_sha256: str, checkpoint_sha256: str,
        parent_tree_snapshot_sha256: str | None,
        simulation_budget: int, terminal_candidate_budget: int,
    ) -> "InterleavedWaveRequest":
        if isinstance(wave_index, bool) or wave_index < 0:
            raise InterleavedWaveError("wave_index must be a non-negative integer")
        if isinstance(simulation_budget, bool) or simulation_budget < 1:
            raise InterleavedWaveError("simulation_budget must be positive")
        if isinstance(terminal_candidate_budget, bool) or terminal_candidate_budget < 1:
            raise InterleavedWaveError("terminal_candidate_budget must be positive")
        parent = _hash(parent_tree_snapshot_sha256, "parent tree snapshot", optional=True)
        if wave_index == 0 and parent is not None:
            raise InterleavedWaveError("wave zero cannot have a parent tree snapshot")
        if wave_index > 0 and parent is None:
            raise InterleavedWaveError("a later wave requires a parent tree snapshot")
        identity = {
            "contract": INTERLEAVED_WAVE_REQUEST_CONTRACT,
            "target_id": _text(target_id, "target_id"),
            "cycle_id": _text(cycle_id, "cycle_id"),
            "run_id": _text(run_id, "run_id"),
            "wave_index": int(wave_index),
            "search_workplan_sha256": _hash(search_workplan_sha256, "search workplan"),
            "checkpoint_sha256": _hash(checkpoint_sha256, "checkpoint"),
            "parent_tree_snapshot_sha256": parent,
            "simulation_budget": int(simulation_budget),
            "terminal_candidate_budget": int(terminal_candidate_budget),
        }
        return cls(**{key: value for key, value in identity.items() if key != "contract"},
                   request_fingerprint=_sha(identity))

    def to_dict(self) -> dict[str, Any]:
        return {
            "contract": INTERLEAVED_WAVE_REQUEST_CONTRACT,
            "target_id": self.target_id, "cycle_id": self.cycle_id,
            "run_id": self.run_id, "wave_index": self.wave_index,
            "search_workplan_sha256": self.search_workplan_sha256,
            "checkpoint_sha256": self.checkpoint_sha256,
            "parent_tree_snapshot_sha256": self.parent_tree_snapshot_sha256,
            "simulation_budget": self.simulation_budget,
            "terminal_candidate_budget": self.terminal_candidate_budget,
            "request_fingerprint": self.request_fingerprint,
        }


@dataclass(frozen=True)
class TerminalBackupEvent:
    candidate_id: str
    root_id: str
    search_path_fingerprint: str
    terminal_evaluation_sha256: str
    terminal_status: str
    reward: float
    event_id: str

    @classmethod
    def create(
        cls, *, candidate_id: str, root_id: str, search_path_fingerprint: str,
        terminal_evaluation_sha256: str, terminal_status: str, reward: float,
    ) -> "TerminalBackupEvent":
        reward_value = float(reward)
        if not math.isfinite(reward_value) or not -1.0 <= reward_value <= 1.0:
            raise InterleavedWaveError("terminal reward must be finite inside [-1, 1]")
        core = {
            "contract": TERMINAL_BACKUP_EVENT_CONTRACT,
            "candidate_id": _text(candidate_id, "candidate_id"),
            "root_id": _text(root_id, "root_id"),
            "search_path_fingerprint": _hash(search_path_fingerprint, "search path"),
            "terminal_evaluation_sha256": _hash(
                terminal_evaluation_sha256, "terminal evaluation"
            ),
            "terminal_status": _text(terminal_status, "terminal_status"),
            "reward": reward_value,
        }
        return cls(**{key: value for key, value in core.items() if key != "contract"},
                   event_id=_sha(core))

    def to_dict(self) -> dict[str, Any]:
        return {
            "contract": TERMINAL_BACKUP_EVENT_CONTRACT,
            "candidate_id": self.candidate_id, "root_id": self.root_id,
            "search_path_fingerprint": self.search_path_fingerprint,
            "terminal_evaluation_sha256": self.terminal_evaluation_sha256,
            "terminal_status": self.terminal_status, "reward": self.reward,
            "event_id": self.event_id,
        }


@dataclass(frozen=True)
class InterleavedWaveCommit:
    request_fingerprint: str
    wave_index: int
    input_tree_snapshot_sha256: str | None
    output_tree_snapshot_sha256: str
    backup_events: tuple[TerminalBackupEvent, ...]
    commit_fingerprint: str

    @classmethod
    def create(
        cls, *, request: InterleavedWaveRequest,
        output_tree_snapshot_sha256: str,
        backup_events: Sequence[TerminalBackupEvent],
    ) -> "InterleavedWaveCommit":
        events = tuple(backup_events)
        if not events:
            raise InterleavedWaveError("a committed wave requires terminal backup events")
        event_ids = [event.event_id for event in events]
        if len(event_ids) != len(set(event_ids)):
            raise InterleavedWaveError("a terminal event cannot be backed up twice in one wave")
        core = {
            "contract": INTERLEAVED_WAVE_COMMIT_CONTRACT,
            "request_fingerprint": request.request_fingerprint,
            "wave_index": request.wave_index,
            "input_tree_snapshot_sha256": request.parent_tree_snapshot_sha256,
            "output_tree_snapshot_sha256": _hash(
                output_tree_snapshot_sha256, "output tree snapshot"
            ),
            "backup_event_ids": sorted(event_ids),
        }
        return cls(
            request_fingerprint=request.request_fingerprint,
            wave_index=request.wave_index,
            input_tree_snapshot_sha256=request.parent_tree_snapshot_sha256,
            output_tree_snapshot_sha256=str(core["output_tree_snapshot_sha256"]),
            backup_events=events,
            commit_fingerprint=_sha(core),
        )

    def to_dict(self) -> dict[str, Any]:
        return {
            "contract": INTERLEAVED_WAVE_COMMIT_CONTRACT,
            "request_fingerprint": self.request_fingerprint,
            "wave_index": self.wave_index,
            "input_tree_snapshot_sha256": self.input_tree_snapshot_sha256,
            "output_tree_snapshot_sha256": self.output_tree_snapshot_sha256,
            "backup_events": [event.to_dict() for event in self.backup_events],
            "native_terminal_backup_count": len(self.backup_events),
            "commit_fingerprint": self.commit_fingerprint,
        }


def validate_commit_chain(
    requests: Sequence[InterleavedWaveRequest],
    commits: Sequence[InterleavedWaveCommit],
) -> Mapping[str, Any]:
    request_values = tuple(requests)
    commit_values = tuple(commits)
    if not request_values or len(request_values) != len(commit_values):
        raise InterleavedWaveError("request/commit wave counts must be equal and non-zero")
    event_ids: set[str] = set()
    checkpoint = request_values[0].checkpoint_sha256
    run_id = request_values[0].run_id
    previous_output = None
    total_events = 0
    for index, (request, commit) in enumerate(zip(request_values, commit_values, strict=True)):
        if request.wave_index != index or commit.wave_index != index:
            raise InterleavedWaveError("wave indices must be contiguous from zero")
        if request.run_id != run_id or request.checkpoint_sha256 != checkpoint:
            raise InterleavedWaveError("run identity and checkpoint must stay frozen across waves")
        if request.parent_tree_snapshot_sha256 != previous_output \
                or commit.input_tree_snapshot_sha256 != previous_output:
            raise InterleavedWaveError("interleaved tree snapshot chain differs")
        if commit.request_fingerprint != request.request_fingerprint:
            raise InterleavedWaveError("wave request/commit identity differs")
        for event in commit.backup_events:
            if event.event_id in event_ids:
                raise InterleavedWaveError("terminal event was already backed up in an earlier wave")
            event_ids.add(event.event_id)
            total_events += 1
        previous_output = commit.output_tree_snapshot_sha256
    core = {
        "contract": INTERLEAVED_RUN_LEDGER_CONTRACT,
        "run_id": run_id,
        "checkpoint_sha256": checkpoint,
        "wave_count": len(request_values),
        "native_terminal_backup_count": total_events,
        "final_tree_snapshot_sha256": previous_output,
        "commit_fingerprints": [value.commit_fingerprint for value in commit_values],
    }
    return {**core, "ledger_fingerprint": _sha(core)}


__all__ = [
    "INTERLEAVED_RUN_LEDGER_CONTRACT", "INTERLEAVED_WAVE_COMMIT_CONTRACT",
    "INTERLEAVED_WAVE_REQUEST_CONTRACT", "TERMINAL_BACKUP_EVENT_CONTRACT",
    "InterleavedWaveCommit", "InterleavedWaveError", "InterleavedWaveRequest",
    "TerminalBackupEvent", "validate_commit_chain",
]
PY

    cat > "$test_file" <<'PY'
import pytest

from foldbindrl.mcts.interleaved_wave_contract import (
    InterleavedWaveCommit,
    InterleavedWaveError,
    InterleavedWaveRequest,
    TerminalBackupEvent,
    validate_commit_chain,
)


def _request(index, parent=None, checkpoint="c" * 64):
    return InterleavedWaveRequest.create(
        target_id="target", cycle_id="cycle", run_id="run", wave_index=index,
        search_workplan_sha256="a" * 64, checkpoint_sha256=checkpoint,
        parent_tree_snapshot_sha256=parent, simulation_budget=64,
        terminal_candidate_budget=8,
    )


def _event(candidate="candidate", path="b" * 64):
    return TerminalBackupEvent.create(
        candidate_id=candidate, root_id="root", search_path_fingerprint=path,
        terminal_evaluation_sha256="e" * 64,
        terminal_status="PASS_REWARD_READY", reward=0.5,
    )


def test_two_wave_chain_reuses_backed_up_tree_and_freezes_checkpoint():
    first_request = _request(0)
    first_commit = InterleavedWaveCommit.create(
        request=first_request, output_tree_snapshot_sha256="1" * 64,
        backup_events=(_event(),),
    )
    second_request = _request(1, "1" * 64)
    second_commit = InterleavedWaveCommit.create(
        request=second_request, output_tree_snapshot_sha256="2" * 64,
        backup_events=(_event("candidate-2", "f" * 64),),
    )
    ledger = validate_commit_chain(
        (first_request, second_request), (first_commit, second_commit),
    )
    assert ledger["wave_count"] == 2
    assert ledger["native_terminal_backup_count"] == 2
    assert ledger["final_tree_snapshot_sha256"] == "2" * 64


def test_duplicate_terminal_event_across_waves_is_rejected():
    event = _event()
    first_request = _request(0)
    first_commit = InterleavedWaveCommit.create(
        request=first_request, output_tree_snapshot_sha256="1" * 64,
        backup_events=(event,),
    )
    second_request = _request(1, "1" * 64)
    second_commit = InterleavedWaveCommit.create(
        request=second_request, output_tree_snapshot_sha256="2" * 64,
        backup_events=(event,),
    )
    with pytest.raises(InterleavedWaveError, match="already backed up"):
        validate_commit_chain(
            (first_request, second_request), (first_commit, second_commit),
        )


def test_checkpoint_cannot_change_inside_one_interleaved_run():
    first_request = _request(0)
    first_commit = InterleavedWaveCommit.create(
        request=first_request, output_tree_snapshot_sha256="1" * 64,
        backup_events=(_event(),),
    )
    second_request = _request(1, "1" * 64, checkpoint="d" * 64)
    second_commit = InterleavedWaveCommit.create(
        request=second_request, output_tree_snapshot_sha256="2" * 64,
        backup_events=(_event("candidate-2", "f" * 64),),
    )
    with pytest.raises(InterleavedWaveError, match="checkpoint must stay frozen"):
        validate_commit_chain(
            (first_request, second_request), (first_commit, second_commit),
        )
PY

    cat > "$doc_file" <<'MD'
# Interleaved MCTS Wave Contract v1

Stage 120F1 defines a content-addressed boundary for repeatedly executing:

`Search Wave -> Terminal Micro-batch -> Exactly-once Backup -> Tree Snapshot -> Next Wave`

Each run keeps one Policy-Value checkpoint fixed. The next wave consumes the tree
snapshot produced after native terminal rewards were backed up, so its PUCT selection
can use updated visit counts and Q-values without waiting for neural-network training.

Every terminal event is identified by candidate, root, full search path and terminal
evaluation artifact. Duplicate events inside or across waves are rejected. Wave indices
must be contiguous, and output snapshot N must be input snapshot N+1.

This foundation does not yet serialize the concrete production tree or invoke
ESMFold/Boltz2. It does not change rewards, checkpoints, replay data, action masks or
promotion thresholds. The executor and orchestration wiring are later stages.
MD

    "$python_bin" -m py_compile "$module" "$test_file" \
        >> "$log_file" 2>&1 || syntax_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -c \
        'from foldbindrl.mcts.interleaved_wave_contract import InterleavedWaveRequest, validate_commit_chain; print("INTERLEAVED_WAVE_IMPORT=PASS")' \
        >> "$log_file" 2>&1 || import_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$test_file" \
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
            echo 'STAGE_120F1_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 1209
    fi

    {
        echo 'STAGE_120F1_STATUS=PASS'
        echo 'INTERLEAVED_MCTS_WAVE_CONTRACT_READY=true'
        echo 'TERMINAL_MICROBATCH_IDENTITY_READY=true'
        echo 'CROSS_WAVE_EXACTLY_ONCE_GUARD_READY=true'
        echo 'TREE_SNAPSHOT_CHAIN_CONTRACT_READY=true'
        echo 'SAME_RUN_CHECKPOINT_FREEZE_READY=true'
        echo 'SAME_RUN_Q_VISIT_REUSE_CONTRACT_READY=true'
        echo 'CONCRETE_TREE_SERIALIZATION_PENDING=true'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'NEW_LEARNING_CYCLE_LAUNCHED=false'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'ACTION_MASK_UNCHANGED=true'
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
