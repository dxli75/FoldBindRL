"""Lineage and mixed-tree audits for an expanded interleaved MCTS wave."""

from __future__ import annotations

from typing import Any, Mapping, Sequence


EXPANDED_INTERLEAVED_WAVE_CONTRACT = "expanded-interleaved-mcts-wave-run-v1"


class ExpandedInterleavedWaveError(ValueError):
    """Raised when backed and fresh root inventories are mixed incorrectly."""


def validate_mixed_inventory(
    *, expanded_workplan: Mapping[str, Any], backup_commit: Mapping[str, Any],
    wave0: Mapping[str, Any], active_checkpoint_sha256: str,
) -> tuple[tuple[Mapping[str, Any], ...], tuple[Mapping[str, Any], ...]]:
    if expanded_workplan.get("contract") != "expanded-interleaved-root-workplan-v1" \
            or backup_commit.get("contract") \
                != "interleaved-native-terminal-backup-commit-v1" \
            or wave0.get("contract") != "content-addressed-interleaved-wave-artifact-v1":
        raise ExpandedInterleavedWaveError("expanded source contract differs")
    if str(expanded_workplan.get("checkpoint_sha256")) != active_checkpoint_sha256 \
            or str(backup_commit.get("checkpoint_sha256")) != active_checkpoint_sha256 \
            or str(wave0.get("checkpoint_sha256")) != active_checkpoint_sha256:
        raise ExpandedInterleavedWaveError("expanded source checkpoint differs")
    backed = backup_commit.get("output_tree_snapshots")
    fresh = expanded_workplan.get("tasks")
    if not isinstance(backed, Sequence) or len(backed) != 2 \
            or not isinstance(fresh, Sequence) or len(fresh) != 8:
        raise ExpandedInterleavedWaveError("mixed root inventory differs")
    backed_ids = {str(value["root_id"]) for value in backed}
    fresh_ids = {str(value["root_id"]) for value in fresh}
    if len(backed_ids) != 2 or len(fresh_ids) != 8 or backed_ids & fresh_ids:
        raise ExpandedInterleavedWaveError("mixed root identities overlap")
    if int(expanded_workplan.get("preserved_native_terminal_backup_count", -1)) != 2 \
            or expanded_workplan.get("candidate_ledger_reset") is not False \
            or expanded_workplan.get("reward_transfer_to_new_roots") is not False:
        raise ExpandedInterleavedWaveError("expanded safety policy differs")
    return tuple(backed), tuple(fresh)


def audit_expanded_wave(
    *, before: Mapping[str, Mapping[str, Any]],
    per_root_results: Sequence[Mapping[str, Any]],
    snapshots: Sequence[Mapping[str, Any]], simulations_per_root: int,
    backed_root_ids: set[str], fresh_root_ids: set[str],
) -> None:
    rows = {str(value["root_id"]): value for value in per_root_results}
    after = {str(value["root_id"]): value for value in snapshots}
    expected = backed_root_ids | fresh_root_ids
    if set(before) != expected or set(rows) != expected or set(after) != expected:
        raise ExpandedInterleavedWaveError("expanded output root inventory differs")
    for root_id in expected:
        initial = before[root_id]; row = rows[root_id]; snapshot = after[root_id]
        visits = int(initial["root_visits"])
        if int(row["root_visit_count_before"]) != visits \
                or int(row["root_visit_count_after"]) != visits + simulations_per_root:
            raise ExpandedInterleavedWaveError("expanded root visit delta differs")
        native = int(snapshot["counters"]["native_terminal_backup_count"])
        events = len(snapshot["applied_terminal_event_ids"])
        expected_native = 1 if root_id in backed_root_ids else 0
        if native != expected_native or events != expected_native:
            raise ExpandedInterleavedWaveError("native reward crossed root boundary")


__all__ = [
    "EXPANDED_INTERLEAVED_WAVE_CONTRACT", "ExpandedInterleavedWaveError",
    "audit_expanded_wave", "validate_mixed_inventory",
]
