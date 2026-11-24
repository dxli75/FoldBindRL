"""Lineage and state-reuse checks for a post-native-backup search wave."""

from __future__ import annotations

from typing import Any, Mapping, Sequence


INTERLEAVED_WAVE_CONTINUATION_CONTRACT = "interleaved-wave-continuation-v1"


class InterleavedWaveContinuationError(ValueError):
    pass


def validate_continuation_sources(
    *, commit: Mapping[str, Any], wave: Mapping[str, Any],
    workplan_sha256: str, checkpoint_sha256: str,
) -> tuple[Mapping[str, Any], ...]:
    if commit.get("exactly_once_backup_status") != "COMPLETE" \
            or commit.get("same_run_q_visit_update_status") != "COMPLETE" \
            or commit.get("next_wave_status") != "READY":
        raise InterleavedWaveContinuationError("native backup is not continuation-ready")
    if commit.get("source_wave_manifest_sha256") != wave.get("artifact_sha256"):
        raise InterleavedWaveContinuationError("commit/wave lineage differs")
    if commit.get("source_search_workplan_sha256") != workplan_sha256 \
            or wave.get("search_workplan_sha256") != workplan_sha256:
        raise InterleavedWaveContinuationError("continuation workplan binding differs")
    if commit.get("checkpoint_sha256") != checkpoint_sha256 \
            or wave.get("checkpoint_sha256") != checkpoint_sha256:
        raise InterleavedWaveContinuationError("continuation checkpoint binding differs")
    for key in ("target_id", "cycle_id", "run_id", "wave_index"):
        if commit.get(key) != wave.get(key):
            raise InterleavedWaveContinuationError(
                f"continuation {key} identity differs"
            )
    rows = commit.get("output_tree_snapshots")
    if not isinstance(rows, list) or not rows \
            or len(rows) != int(commit.get("root_count", -1)) \
            or len(rows) != int(wave.get("root_count", -1)):
        raise InterleavedWaveContinuationError("post-backup snapshot inventory differs")
    root_ids = [str(row.get("root_id", "")) for row in rows]
    if not all(root_ids) or len(root_ids) != len(set(root_ids)):
        raise InterleavedWaveContinuationError("post-backup root identity is duplicated")
    total_native = 0
    total_events = 0
    for row in rows:
        visits = int(row.get("root_visits", -1))
        native = int(row.get("native_terminal_backup_count", -1))
        events = row.get("applied_terminal_event_ids")
        if visits < 1 or native < 0 or not isinstance(events, list):
            raise InterleavedWaveContinuationError("post-backup tree state is invalid")
        if len(events) != native or len(events) != len(set(events)):
            raise InterleavedWaveContinuationError(
                "post-backup exactly-once event state differs"
            )
        total_native += native
        total_events += len(events)
    if total_native != total_events:
        raise InterleavedWaveContinuationError(
            "post-backup native/event totals differ"
        )
    return tuple(rows)


def audit_wave_reuse(
    *, committed_snapshots: Sequence[Mapping[str, Any]],
    per_root_results: Sequence[Mapping[str, Any]],
    output_snapshots: Sequence[Mapping[str, Any]], simulations_per_root: int,
) -> None:
    before = {str(value["root_id"]): value for value in committed_snapshots}
    wave_rows = {str(value["root_id"]): value for value in per_root_results}
    after = {str(value["root_id"]): value for value in output_snapshots}
    if len(before) != len(committed_snapshots) \
            or len(wave_rows) != len(per_root_results) \
            or len(after) != len(output_snapshots) \
            or set(before) != set(wave_rows) or set(before) != set(after):
        raise InterleavedWaveContinuationError("continuation root inventory differs")
    for root_id, left in before.items():
        middle, right = wave_rows[root_id], after[root_id]
        if int(middle["root_visit_count_before"]) != int(left["root_visits"]):
            raise InterleavedWaveContinuationError(
                "wave did not start from post-backup visits"
            )
        if int(middle["root_visit_count_after"]) \
                != int(left["root_visits"]) + int(simulations_per_root):
            raise InterleavedWaveContinuationError(
                "wave simulation visit delta differs"
            )
        native_before = int(left["native_terminal_backup_count"])
        events_before = sorted(left.get("applied_terminal_event_ids", ()))
        native_after = int(right["counters"]["native_terminal_backup_count"])
        events_after = sorted(right["applied_terminal_event_ids"])
        if native_after != native_before:
            raise InterleavedWaveContinuationError("native backup counter was lost")
        if events_after != events_before:
            raise InterleavedWaveContinuationError(
                "applied terminal event state was lost"
            )
        if len(events_after) != native_after:
            raise InterleavedWaveContinuationError(
                "continued tree exactly-once state differs"
            )


__all__ = [
    "INTERLEAVED_WAVE_CONTINUATION_CONTRACT",
    "InterleavedWaveContinuationError", "validate_continuation_sources",
    "audit_wave_reuse",
]
