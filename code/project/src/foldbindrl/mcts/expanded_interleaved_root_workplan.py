"""Deterministic diverse root expansion for an interleaved MCTS run."""

from __future__ import annotations

import hashlib
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical


EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT = (
    "expanded-interleaved-root-workplan-v1"
)


class ExpandedInterleavedRootWorkplanError(ValueError):
    """Raised when expanded-root provenance or diversity differs."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hex64(value: Any, label: str) -> str:
    text = str(value)
    if len(text) != 64 or any(char not in "0123456789abcdef" for char in text):
        raise ExpandedInterleavedRootWorkplanError(f"{label} is not a SHA256")
    return text


def _select_diverse(
    roots: Sequence[Mapping[str, Any]], *, excluded_root_ids: set[str],
    excluded_context_ids: set[str], task_limit: int,
) -> list[Mapping[str, Any]]:
    available = [value for value in roots if str(value["root_id"]) not in excluded_root_ids]
    available.sort(key=lambda value: (
        str(value["context_id"]), str(value["scaffold_id"]), str(value["root_id"]),
    ))
    selected: list[Mapping[str, Any]] = []
    selected_ids: set[str] = set()
    seen_contexts = set(excluded_context_ids)
    seen_scaffolds: set[str] = set()
    # First maximize contexts not represented by the saturated roots, then
    # scaffold diversity, then deterministically fill any remaining capacity.
    for mode in ("new_context", "new_scaffold", "fill"):
        for root in available:
            root_id = str(root["root_id"])
            context_id = str(root["context_id"])
            scaffold_id = str(root["scaffold_id"])
            if root_id in selected_ids:
                continue
            if mode == "new_context" and context_id in seen_contexts:
                continue
            if mode == "new_scaffold" and scaffold_id in seen_scaffolds:
                continue
            selected.append(root); selected_ids.add(root_id)
            seen_contexts.add(context_id); seen_scaffolds.add(scaffold_id)
            if len(selected) == task_limit:
                return selected
    if len(selected) != task_limit:
        raise ExpandedInterleavedRootWorkplanError(
            "requested expanded root inventory is unavailable"
        )
    return selected


def build_expanded_interleaved_root_workplan(
    *, target_id: str, checkpoint_sha256: str,
    packing_roots: Mapping[str, Any], packing_roots_sha256: str,
    terminal_truth: Mapping[str, Any], terminal_truth_sha256: str,
    backup_commit: Mapping[str, Any], backup_commit_sha256: str,
    wave0: Mapping[str, Any], wave0_sha256: str,
    source_workplan: Mapping[str, Any], source_workplan_sha256: str,
    candidate_ledger_sha256: str, task_limit: int,
) -> Mapping[str, Any]:
    if packing_roots.get("contract") != "packing-bound-mcts-seed-root-collection-v1" \
            or terminal_truth.get("contract") != "terminal-truth-value-label-ledger-v1" \
            or backup_commit.get("contract") \
                != "interleaved-native-terminal-backup-commit-v1" \
            or wave0.get("contract") != "content-addressed-interleaved-wave-artifact-v1" \
            or source_workplan.get("contract") \
                != "interleaved-mcts-canary-workplan-v1":
        raise ExpandedInterleavedRootWorkplanError("source artifact contract differs")
    sources = (packing_roots, terminal_truth, backup_commit, wave0, source_workplan)
    if any(str(value.get("target_id")) != target_id for value in sources):
        raise ExpandedInterleavedRootWorkplanError("source artifact target differs")
    if int(task_limit) < 1:
        raise ExpandedInterleavedRootWorkplanError("task_limit must be positive")
    checkpoint = _hex64(checkpoint_sha256, "checkpoint")
    for value in (backup_commit, wave0, source_workplan):
        if str(value.get("checkpoint_sha256")) != checkpoint:
            raise ExpandedInterleavedRootWorkplanError("checkpoint lineage differs")
    if str(backup_commit.get("source_wave_manifest_sha256")) != wave0_sha256 \
            or str(backup_commit.get("source_search_workplan_sha256")) \
                != source_workplan_sha256 \
            or str(wave0.get("search_workplan_sha256")) != source_workplan_sha256 \
            or str(wave0.get("terminal_candidate_ledger_artifact_sha256")) \
                != candidate_ledger_sha256:
        raise ExpandedInterleavedRootWorkplanError("same-run source lineage differs")
    saturated_records = backup_commit.get("output_tree_snapshots")
    source_tasks = source_workplan.get("tasks")
    roots = packing_roots.get("roots")
    labels = terminal_truth.get("labels")
    if not isinstance(saturated_records, Sequence) or len(saturated_records) != 2 \
            or not isinstance(source_tasks, Sequence) or len(source_tasks) != 2 \
            or not isinstance(roots, Sequence) or not isinstance(labels, Sequence):
        raise ExpandedInterleavedRootWorkplanError("root inventory is absent")
    saturated_root_ids = {str(value["root_id"]) for value in saturated_records}
    source_task_by_root = {str(value["root_id"]): value for value in source_tasks}
    if set(source_task_by_root) != saturated_root_ids:
        raise ExpandedInterleavedRootWorkplanError("saturated root binding differs")
    saturated_context_ids = {
        str(source_task_by_root[root_id]["context_id"])
        for root_id in saturated_root_ids
    }
    selected = _select_diverse(
        roots, excluded_root_ids=saturated_root_ids,
        excluded_context_ids=saturated_context_ids, task_limit=int(task_limit),
    )
    label_by_root = {str(value["root_id"]): value for value in labels}
    tasks = []
    for root in selected:
        root_id = str(root["root_id"])
        context_id = str(root["context_id"])
        label = label_by_root.get(root_id)
        state = root.get("initial_mcts_state")
        if label is None or not isinstance(state, Mapping) \
                or str(label.get("context_id")) != context_id \
                or str(label.get("sequence")) != str(root.get("sequence")):
            raise ExpandedInterleavedRootWorkplanError(
                "expanded root terminal-truth binding differs"
            )
        identity = {
            "contract": "expanded-interleaved-search-task-identity-v1",
            "target_id": target_id, "cycle_id": str(wave0["cycle_id"]),
            "run_id": str(wave0["run_id"]), "root_id": root_id,
            "context_id": context_id, "checkpoint_sha256": checkpoint,
        }
        tasks.append({
            "contract": "expanded-interleaved-search-task-v1",
            "task_id": _sha(identity), "root_id": root_id,
            "context_id": context_id, "scaffold_id": str(root["scaffold_id"]),
            "pose_id": str(root["pose_id"]), "initial_state": dict(state),
            "known_root_value_target": float(label["value_target"]),
            "source_terminal_label_id": str(label["label_id"]),
            "initial_tree_state": "FRESH_UNBACKED_ROOT",
        })
    core = {
        "contract": EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT,
        "target_id": target_id, "cycle_id": str(wave0["cycle_id"]),
        "run_id": str(wave0["run_id"]), "checkpoint_sha256": checkpoint,
        "source_packing_roots_sha256": _hex64(
            packing_roots_sha256, "packing roots"
        ),
        "source_terminal_truth_sha256": _hex64(
            terminal_truth_sha256, "terminal truth"
        ),
        "source_native_backup_commit_sha256": _hex64(
            backup_commit_sha256, "backup commit"
        ),
        "source_wave0_manifest_sha256": _hex64(wave0_sha256, "wave0"),
        "source_search_workplan_sha256": _hex64(
            source_workplan_sha256, "source workplan"
        ),
        "source_candidate_ledger_sha256": _hex64(
            candidate_ledger_sha256, "candidate ledger"
        ),
        "saturated_root_ids": sorted(saturated_root_ids),
        "saturated_context_ids": sorted(saturated_context_ids),
        "preserved_native_terminal_backup_count": sum(
            int(value["native_terminal_backup_count"])
            for value in saturated_records
        ),
        "expanded_root_count": len(tasks),
        "expanded_context_count": len({value["context_id"] for value in tasks}),
        "expanded_scaffold_count": len({value["scaffold_id"] for value in tasks}),
        "selection_policy": "UNSEEN_CONTEXT_THEN_SCAFFOLD_DIVERSITY",
        "reward_transfer_to_new_roots": False,
        "candidate_ledger_reset": False,
        "tasks": tasks,
    }
    return {**core, "workplan_fingerprint": _sha(core)}


__all__ = [
    "EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT",
    "ExpandedInterleavedRootWorkplanError",
    "build_expanded_interleaved_root_workplan",
]
