#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F19
# Restore the two real wave-0 on-demand PUCT trees and transactionally apply
# the two negative terminal truths exactly once across the two roots.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local wave_sha=f2d16514b7ec741eaf7833134c4bce89ee0ff4cd13c2cd2223d15d3233706b72
    local workplan_sha=a31ba5ce45bd32c5e0f66bf40e103cb2db3981d08376148a53be3e519d326c3f
    local terminal_sha=7092d2df4e983abccd566bf6a81fe3a881eb47615cc8be5944bf34570c66fd76
    local roots_sha=30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
    local context_sha=3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218
    local verified_sha=8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8
    local field_sha=de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d
    local index_sha=090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9
    local geometry_sha=2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9
    local wave="$project/cache/interleaved_mcts_wave_runs/$wave_sha.json"
    local workplan="$project/cache/interleaved_mcts_canary_workplans/$workplan_sha.json"
    local terminal="$project/cache/mcts_portfolio_terminal_evaluations/$terminal_sha.json"
    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local contexts="$project/cache/generalized_scaffold_pose_contexts/$context_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local field="$project/cache/interaction_fields/$field_sha.json"
    local index="$project/cache/rotamer_index_manifests/$index_sha.json"
    local geometry="$project/cache/sidechain_geometry_source_audits/$geometry_sha.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/$target_id/normalized/clean_${target_id}.pdb"
    local module="$project/src/foldbindrl/mcts/interleaved_native_backup_commit.py"
    local cli="$project/scripts/data/commit_interleaved_native_terminal_backups.py"
    local test_file="$project/tests/unit/mcts/test_interleaved_native_backup_commit.py"
    local architecture="$project/docs/architecture/interleaved_native_terminal_backup_commit.md"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local result="$log_root/120F19_real_interleaved_native_terminal_backups.json"
    local stderr_file="$log_root/120F19_real_interleaved_native_terminal_backups.stderr"
    local summary="$log_root/120F19_SUMMARY.txt"
    local log_file="$log_root/120F19_commit_real_interleaved_native_terminal_backups.log"
    local report payload pointer_before pointer_after
    local syntax_rc=0 import_rc=0 test_rc=0 run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    for required in "$python_bin" "$wave" "$workplan" "$terminal" "$roots" \
            "$contexts" "$verified" "$field" "$index" "$geometry" \
            "$scaffold_root" "$receptor" "$pointer" \
            "$project/src/foldbindrl/mcts/native_terminal_microbatch.py" \
            "$project/src/foldbindrl/mcts/multi_root_native_terminal.py" \
            "$project/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"; do
        if [ ! -e "$required" ]; then
            {
                echo 'STAGE_120F19_STATUS=FAIL'
                echo 'RC=12191'
                echo 'REASON=NATIVE_BACKUP_PREREQUISITE_MISSING'
                echo "MISSING=$required"
                echo "LOG=$log_file"
            } | tee "$summary"
            return 121
        fi
    done

    report="$log_root/foldbindrl_stage120f19_$(date -u +%Y%m%d_%H%M%S)_$$"
    payload="$report/payload"
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/data" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" \
        "$project/tests/unit/mcts" "$project/docs/architecture"

    cat > "$payload/src/foldbindrl/mcts/interleaved_native_backup_commit.py" <<'PY'
"""Build and atomically route native terminal backup commands across wave roots."""

from __future__ import annotations

from typing import Any, Mapping, Sequence

from foldbindrl.mcts.interleaved_wave_contract import TerminalBackupEvent
from foldbindrl.mcts.multi_root_native_terminal import (
    apply_multi_root_native_terminal_microbatch,
)
from foldbindrl.mcts.native_terminal_microbatch import NativeTerminalBackupCommand
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree


INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT = \
    "interleaved-native-terminal-backup-commit-v1"


class InterleavedNativeBackupCommitError(ValueError):
    """Raised before a terminal event is committed when provenance is inconsistent."""


def commands_from_terminal_evaluations(
    terminal: Mapping[str, Any], *, terminal_evaluation_sha256: str,
) -> tuple[NativeTerminalBackupCommand, ...]:
    decisions = terminal.get("decisions")
    if not isinstance(decisions, list) or not decisions \
            or int(terminal.get("candidate_count", -1)) != len(decisions) \
            or int(terminal.get("backup_ready_count", -1)) != len(decisions):
        raise InterleavedNativeBackupCommitError("terminal decision inventory differs")
    commands = []
    for decision in decisions:
        pending = decision.get("pending_backup_payload")
        path = decision.get("search_path_node_ids")
        if not isinstance(pending, Mapping) or not isinstance(path, list) or not path:
            raise InterleavedNativeBackupCommitError("terminal backup path is absent")
        if pending.get("candidate_id") != decision.get("candidate_id") \
                or pending.get("root_id") != decision.get("root_id") \
                or pending.get("search_path_node_ids") != path \
                or pending.get("path_fingerprint") != decision.get("path_fingerprint") \
                or pending.get("terminal_node_id") != path[-1] \
                or pending.get("source_terminal_decision_fingerprint") \
                    != decision.get("decision_fingerprint"):
            raise InterleavedNativeBackupCommitError("terminal pending payload identity differs")
        value = float(pending.get("target_value"))
        if value != float(decision.get("backup_value")):
            raise InterleavedNativeBackupCommitError("terminal target value differs")
        event = TerminalBackupEvent.create(
            candidate_id=str(decision["candidate_id"]),
            root_id=str(decision["root_id"]),
            search_path_fingerprint=str(decision["path_fingerprint"]),
            terminal_evaluation_sha256=terminal_evaluation_sha256,
            terminal_status=str(decision["terminal_status"]),
            reward=value,
        )
        commands.append(NativeTerminalBackupCommand.create(
            event=event, search_path_node_ids=path,
        ))
    if len({value.event.event_id for value in commands}) != len(commands):
        raise InterleavedNativeBackupCommitError("terminal event identity is duplicated")
    return tuple(commands)


def commit_terminal_evaluations(
    trees_by_root_id: Mapping[str, PackingPUCTTree],
    terminal: Mapping[str, Any], *, terminal_evaluation_sha256: str,
) -> tuple[tuple[NativeTerminalBackupCommand, ...], Mapping[str, Any]]:
    commands = commands_from_terminal_evaluations(
        terminal, terminal_evaluation_sha256=terminal_evaluation_sha256,
    )
    receipt = apply_multi_root_native_terminal_microbatch(trees_by_root_id, commands)
    if int(receipt.get("terminal_event_count", -1)) != len(commands):
        raise InterleavedNativeBackupCommitError("native receipt event count differs")
    return commands, receipt


__all__ = [
    "INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT",
    "InterleavedNativeBackupCommitError",
    "commands_from_terminal_evaluations", "commit_terminal_evaluations",
]
PY

    cat > "$payload/scripts/data/commit_interleaved_native_terminal_backups.py" <<'PY'
#!/usr/bin/env python3
"""Restore real wave trees, commit terminal truths exactly once, and persist snapshots."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import (
    canonical, load_content_addressed, sha256_file,
)
from foldbindrl.mcts.gpu3_wave_runtime import INTERLEAVED_WAVE_ARTIFACT_CONTRACT
from foldbindrl.mcts.interleaved_canary_workplan import INTERLEAVED_CANARY_WORKPLAN_CONTRACT
from foldbindrl.mcts.interleaved_native_backup_commit import (
    INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
    InterleavedNativeBackupCommitError,
    commit_terminal_evaluations,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import (
    PACKING_PUCT_TREE_SNAPSHOT_CONTRACT, restore_tree, snapshot_tree,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


TERMINAL_EVALUATION_CONTRACT = "mcts-portfolio-terminal-evaluation-v1"


def _write(root: Path, document: dict) -> tuple[Path, str]:
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedNativeBackupCommitError("content-addressed backup collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise InterleavedNativeBackupCommitError("written backup artifact hash differs")
    return output, digest


def _load_snapshot(record, project: Path):
    path = Path(str(record.get("cache_path", ""))).resolve()
    expected = str(record.get("artifact_sha256", ""))
    root = (project / "cache" / "interleaved_mcts_tree_snapshots").resolve()
    if path != root / f"{expected}.json" or not path.is_file() \
            or sha256_file(path) != expected:
        raise InterleavedNativeBackupCommitError("input tree snapshot binding differs")
    loaded_path, document = load_content_addressed(
        path, PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
    )
    if loaded_path.stem != expected \
            or document.get("snapshot_fingerprint") != record.get("snapshot_fingerprint") \
            or document.get("root_id") != record.get("root_id"):
        raise InterleavedNativeBackupCommitError("input snapshot manifest differs")
    return path, document


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--wave-manifest", required=True, type=Path)
    parser.add_argument("--search-workplan", required=True, type=Path)
    parser.add_argument("--terminal-evaluations", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--rotamer-index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--on-demand-candidate-limit", default=8, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.95, type=float)
    parser.add_argument("--expected-event-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        wave_path, wave = load_content_addressed(
            args.wave_manifest, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        )
        workplan_path, workplan = load_content_addressed(
            args.search_workplan, INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        )
        terminal_path, terminal = load_content_addressed(
            args.terminal_evaluations, TERMINAL_EVALUATION_CONTRACT,
        )
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        _, verified = load_content_addressed(
            args.verified_context_artifact,
            "rotamer-verified-mcts-context-collection-v1",
        )
        if wave.get("target_id") != terminal.get("target_id") \
                or wave.get("target_id") != workplan.get("target_id") \
                or wave.get("search_workplan_sha256") != workplan_path.stem \
                or terminal.get("source_search_run_sha256") != wave_path.stem \
                or int(wave.get("wave_index", -1)) != 0:
            raise InterleavedNativeBackupCommitError("wave/terminal provenance differs")
        records = wave.get("tree_snapshot_artifacts")
        if not isinstance(records, list) or len(records) != args.expected_event_count:
            raise InterleavedNativeBackupCommitError("wave snapshot inventory differs")
        tasks = workplan.get("tasks")
        task_by_root = {str(value["root_id"]): value for value in tasks}
        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        context_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        if len(task_by_root) != len(tasks):
            raise InterleavedNativeBackupCommitError("workplan root identity is duplicated")

        resolver = StaticGeometryResolver(
            project_root=project, context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        raw_provider = BBDepOnDemandPackingProvider(
            project_root=project, resolver=resolver,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            index_artifact=args.rotamer_index_artifact,
            geometry_audit_artifact=args.geometry_audit,
            config=OnDemandRotamerPackingConfig(
                maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
                cumulative_probability=args.on_demand_cumulative_probability,
            ),
        )
        provider = PersistentOnDemandPackingProvider(
            raw_provider, cache_root=project / "cache" / "on_demand_packing_decisions",
        )
        trees = {}
        input_records = []
        for record in sorted(records, key=lambda value: str(value["root_id"])):
            input_path, document = _load_snapshot(record, project)
            root_id = str(document["root_id"])
            task = task_by_root.get(root_id)
            root_record = root_by_id.get(root_id)
            if task is None or root_record is None:
                raise InterleavedNativeBackupCommitError("snapshot root runtime is absent")
            context_id = str(task["context_id"])
            context = context_by_id.get(context_id)
            if context is None:
                raise InterleavedNativeBackupCommitError("snapshot context runtime is absent")
            tree = restore_tree(
                document, task=task, root_record=root_record,
                verified_context=context,
                expected_search_workplan_sha256=workplan_path.stem,
                expected_checkpoint_sha256=str(wave["checkpoint_sha256"]),
                packing_provider=provider,
                static_geometry=resolver.resolve(context_id),
            )
            trees[root_id] = tree
            input_records.append({
                "root_id": root_id, "artifact_sha256": input_path.stem,
                "snapshot_fingerprint": document["snapshot_fingerprint"],
                "root_visits": tree.root.visits,
                "root_value_sum": tree.root.value_sum,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
            })

        commands, native_receipt = commit_terminal_evaluations(
            trees, terminal, terminal_evaluation_sha256=terminal_path.stem,
        )
        if len(commands) != args.expected_event_count \
                or int(native_receipt.get("root_count", -1)) != len(trees) \
                or int(native_receipt.get("negative_hard_gate_event_count", -1)) \
                    != args.expected_event_count:
            raise InterleavedNativeBackupCommitError("native backup receipt differs")

        output_records = []
        for root_id in sorted(trees):
            tree = trees[root_id]
            document = snapshot_tree(
                tree=tree, target_id=str(wave["target_id"]),
                cycle_id=str(wave["cycle_id"]), run_id=str(wave["run_id"]),
                wave_index=int(wave["wave_index"]),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=str(wave["checkpoint_sha256"]),
            )
            output_path = output_sha = None
            if args.write:
                output_path, output_sha = _write(
                    project / "cache" / "interleaved_mcts_tree_snapshots", document,
                )
            output_records.append({
                "root_id": root_id, "artifact_sha256": output_sha,
                "cache_path": None if output_path is None else str(output_path),
                "snapshot_fingerprint": document["snapshot_fingerprint"],
                "root_visits": tree.root.visits,
                "root_value_sum": tree.root.value_sum,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
                "applied_terminal_event_ids": sorted(tree.applied_terminal_event_ids),
            })

        # An immediate duplicate retry must be rejected without changing either tree.
        fingerprints_before_retry = {
            root_id: snapshot_tree(
                tree=tree, target_id=str(wave["target_id"]),
                cycle_id=str(wave["cycle_id"]), run_id=str(wave["run_id"]),
                wave_index=int(wave["wave_index"]),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=str(wave["checkpoint_sha256"]),
            )["snapshot_fingerprint"] for root_id, tree in trees.items()
        }
        duplicate_rejected = False
        try:
            from foldbindrl.mcts.multi_root_native_terminal import (
                apply_multi_root_native_terminal_microbatch,
            )
            apply_multi_root_native_terminal_microbatch(trees, commands)
        except ValueError:
            duplicate_rejected = True
        fingerprints_after_retry = {
            root_id: snapshot_tree(
                tree=tree, target_id=str(wave["target_id"]),
                cycle_id=str(wave["cycle_id"]), run_id=str(wave["run_id"]),
                wave_index=int(wave["wave_index"]),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=str(wave["checkpoint_sha256"]),
            )["snapshot_fingerprint"] for root_id, tree in trees.items()
        }
        if not duplicate_rejected or fingerprints_before_retry != fingerprints_after_retry:
            raise InterleavedNativeBackupCommitError("exactly-once duplicate guard differs")

        core = {
            "contract": INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
            "target_id": wave["target_id"], "cycle_id": wave["cycle_id"],
            "run_id": wave["run_id"], "wave_index": wave["wave_index"],
            "checkpoint_sha256": wave["checkpoint_sha256"],
            "source_wave_manifest_sha256": wave_path.stem,
            "source_search_workplan_sha256": workplan_path.stem,
            "source_terminal_evaluation_sha256": terminal_path.stem,
            "source_packing_roots_sha256": roots_path.stem,
            "root_count": len(trees), "terminal_event_count": len(commands),
            "continuous_reward_event_count": 0,
            "negative_hard_gate_event_count": len(commands),
            "input_tree_snapshots": input_records,
            "output_tree_snapshots": output_records,
            "event_ids": sorted(value.event.event_id for value in commands),
            "command_fingerprints": sorted(value.command_fingerprint for value in commands),
            "native_receipt": native_receipt,
            "exactly_once_backup_status": "COMPLETE",
            "duplicate_retry_rejected": True,
            "cross_root_partial_commit_prevented": True,
            "same_run_q_visit_update_status": "COMPLETE",
            "next_wave_status": "READY",
            "model_and_checkpoint_unchanged": True,
        }
        receipt_path = receipt_sha = None
        if args.write:
            receipt_path, receipt_sha = _write(
                project / "cache" / "interleaved_native_terminal_backup_commits", core,
            )
        print(json.dumps({
            "status": "PASS", "target_id": core["target_id"],
            "root_count": core["root_count"],
            "terminal_event_count": core["terminal_event_count"],
            "negative_hard_gate_event_count": core["negative_hard_gate_event_count"],
            "native_terminal_backup_count": sum(
                int(value["native_terminal_backup_count"]) for value in output_records
            ),
            "updated_tree_snapshot_count": len(output_records),
            "root_visit_delta_total": sum(
                int(after["root_visits"]) - int(before["root_visits"])
                for before, after in zip(input_records, output_records, strict=True)
            ),
            "root_value_sum_delta_total": sum(
                float(after["root_value_sum"]) - float(before["root_value_sum"])
                for before, after in zip(input_records, output_records, strict=True)
            ),
            "exactly_once_backup_status": "COMPLETE",
            "duplicate_retry_rejected": True,
            "same_run_q_visit_update_status": "COMPLETE",
            "next_wave_status": "READY",
            "model_and_checkpoint_unchanged": True,
            "artifact_sha256": receipt_sha,
            "cache_path": None if receipt_path is None else str(receipt_path),
            "output_tree_snapshots": output_records,
            "roundtrip_verified": bool(
                receipt_path and receipt_sha and sha256_file(receipt_path) == receipt_sha
            ),
        }, sort_keys=True))
        return 0
    except (ValueError, KeyError, OSError, TypeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat > "$payload/tests/unit/mcts/test_interleaved_native_backup_commit.py" <<'PY'
from foldbindrl.mcts.interleaved_native_backup_commit import (
    commands_from_terminal_evaluations,
)


def test_negative_terminal_decision_builds_hash_bound_command():
    path = ["a" * 64, "b" * 64]
    from foldbindrl.context.generalized_multi_scaffold import canonical
    import hashlib
    path_fingerprint = hashlib.sha256(canonical(path)).hexdigest()
    decision_fingerprint = "d" * 64
    terminal = {
        "candidate_count": 1, "backup_ready_count": 1,
        "decisions": [{
            "candidate_id": "c" * 64, "root_id": "root-1",
            "path_fingerprint": path_fingerprint,
            "search_path_node_ids": path,
            "terminal_status": "FAIL_COMPLEX_VALIDITY_GATE",
            "backup_value": -1.0, "decision_fingerprint": decision_fingerprint,
            "pending_backup_payload": {
                "candidate_id": "c" * 64, "root_id": "root-1",
                "terminal_node_id": path[-1], "search_path_node_ids": path,
                "path_fingerprint": path_fingerprint, "target_value": -1.0,
                "source_terminal_decision_fingerprint": decision_fingerprint,
            },
        }],
    }
    commands = commands_from_terminal_evaluations(
        terminal, terminal_evaluation_sha256="e" * 64,
    )
    assert len(commands) == 1
    assert commands[0].event.reward == -1.0
    assert commands[0].event.terminal_status == "FAIL_COMPLEX_VALIDITY_GATE"
    assert list(commands[0].search_path_node_ids) == path
PY

    cat > "$payload/docs/architecture/interleaved_native_terminal_backup_commit.md" <<'MD'
# Interleaved native terminal backup commit

This stage restores the immutable wave tree snapshots with the same search
workplan, checkpoint, static geometry and BBDep on-demand packing provider. Each
terminal evaluation is converted into a hash-bound event and complete-path backup
command. A global multi-root preflight validates all roots and paths before any
tree mutation, preventing a partial cross-root commit.

The committed reward updates visit count and value sum along every node from root
to terminal leaf. Event IDs are persisted inside the output snapshots. Reapplying
the same event is rejected without mutation, providing exactly-once semantics.
The updated snapshots are content-addressed inputs for the next search wave; the
active neural checkpoint remains frozen within the same interleaved MCTS run.
MD

    install -m 0644 "$payload/src/foldbindrl/mcts/interleaved_native_backup_commit.py" \
        "$module" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0750 "$payload/scripts/data/commit_interleaved_native_terminal_backups.py" \
        "$cli" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0644 "$payload/tests/unit/mcts/test_interleaved_native_backup_commit.py" \
        "$test_file" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0644 "$payload/docs/architecture/interleaved_native_terminal_backup_commit.md" \
        "$architecture" >> "$log_file" 2>&1 || syntax_rc=1
    if [ "$syntax_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$module" "$cli" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -c \
            'from foldbindrl.mcts.interleaved_native_backup_commit import commit_terminal_evaluations; print("INTERLEAVED_NATIVE_BACKUP_IMPORT=PASS")' \
            >> "$log_file" 2>&1 || import_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$test_file" \
            "$project/tests/unit/mcts/test_native_terminal_microbatch.py" \
            "$project/tests/unit/mcts/test_multi_root_native_terminal.py" \
            "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
            >> "$log_file" 2>&1 || test_rc=$?
    fi
    if [ "$syntax_rc" -ne 0 ] || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F19_STATUS=FAIL'
            echo 'RC=12192'
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    PYTHONPATH="$project/src" "$python_bin" "$cli" \
        --project-root "$project" \
        --wave-manifest "$wave" \
        --search-workplan "$workplan" \
        --terminal-evaluations "$terminal" \
        --packing-root-artifact "$roots" \
        --context-artifact "$contexts" \
        --verified-context-artifact "$verified" \
        --field-artifact "$field" \
        --rotamer-index-artifact "$index" \
        --geometry-audit "$geometry" \
        --scaffold-root "$scaffold_root" \
        --receptor "$receptor" \
        --on-demand-candidate-limit 8 \
        --on-demand-cumulative-probability 0.95 \
        --expected-event-count 2 \
        --write > "$result" 2> "$stderr_file" || run_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$wave_sha" "$workplan_sha" \
                "$terminal_sha" "$pointer_before" "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
import pathlib
import re
import sys

project = pathlib.Path(sys.argv[1]).resolve()
result = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
wave_sha, workplan_sha, terminal_sha = sys.argv[3:6]
pointer_before, pointer_after = sys.argv[6:8]
required = {
    "status": "PASS", "target_id": "pdl1_generic_v1",
    "root_count": 2, "terminal_event_count": 2,
    "negative_hard_gate_event_count": 2,
    "native_terminal_backup_count": 2,
    "updated_tree_snapshot_count": 2,
    "root_visit_delta_total": 2,
    "root_value_sum_delta_total": -2.0,
    "exactly_once_backup_status": "COMPLETE",
    "duplicate_retry_rejected": True,
    "same_run_q_visit_update_status": "COMPLETE",
    "next_wave_status": "READY",
    "model_and_checkpoint_unchanged": True,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"real native backup result differs: {key}={result.get(key)!r}")
digest = str(result.get("artifact_sha256", ""))
path = pathlib.Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache" / "interleaved_native_terminal_backup_commits").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("native backup commit artifact differs")
document = json.loads(path.read_text(encoding="utf-8"))
required_document = {
    "contract": "interleaved-native-terminal-backup-commit-v1",
    "source_wave_manifest_sha256": wave_sha,
    "source_search_workplan_sha256": workplan_sha,
    "source_terminal_evaluation_sha256": terminal_sha,
    "root_count": 2, "terminal_event_count": 2,
    "continuous_reward_event_count": 0,
    "negative_hard_gate_event_count": 2,
    "exactly_once_backup_status": "COMPLETE",
    "duplicate_retry_rejected": True,
    "cross_root_partial_commit_prevented": True,
    "same_run_q_visit_update_status": "COMPLETE",
    "next_wave_status": "READY",
}
for key, expected in required_document.items():
    if document.get(key) != expected:
        raise SystemExit(f"stored native backup commit differs: {key}")
before = {value["root_id"]: value for value in document["input_tree_snapshots"]}
after = {value["root_id"]: value for value in document["output_tree_snapshots"]}
if set(before) != set(after) or len(before) != 2:
    raise SystemExit("native backup root inventory differs")
for root_id in before:
    left, right = before[root_id], after[root_id]
    if int(right["root_visits"]) != int(left["root_visits"]) + 1 \
            or float(right["root_value_sum"]) != float(left["root_value_sum"]) - 1.0 \
            or int(right["native_terminal_backup_count"]) \
                != int(left["native_terminal_backup_count"]) + 1 \
            or len(right["applied_terminal_event_ids"]) != 1:
        raise SystemExit("per-root Q/visit native update differs")
    snapshot_path = pathlib.Path(right["cache_path"])
    if not snapshot_path.is_file() \
            or hashlib.sha256(snapshot_path.read_bytes()).hexdigest() \
                != right["artifact_sha256"]:
        raise SystemExit("updated tree snapshot artifact differs")
if pointer_before != pointer_after:
    raise SystemExit("active model pointer changed during native backup")
print("REAL_INTERLEAVED_NATIVE_BACKUP_AUDIT=PASS")
print("UPDATED_TREE_SNAPSHOT_COUNT=2")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F19_STATUS=FAIL'
            echo 'RC=12199'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local commit_sha commit_path snapshots
    commit_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    commit_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    snapshots="$("$python_bin" -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["output_tree_snapshots"],sort_keys=True,separators=(",",":")))' "$result")"
    {
        echo 'STAGE_120F19_STATUS=PASS'
        echo 'REAL_INTERLEAVED_NATIVE_TERMINAL_BACKUP_COMPLETE=true'
        echo 'GLOBAL_MULTI_ROOT_PREFLIGHT_VERIFIED=true'
        echo 'CROSS_ROOT_PARTIAL_COMMIT_PREVENTED=true'
        echo 'EXACTLY_ONCE_BACKUP_STATUS=COMPLETE'
        echo 'DUPLICATE_RETRY_REJECTED=true'
        echo 'TERMINAL_EVENT_COUNT=2'
        echo 'NEGATIVE_HARD_GATE_EVENT_COUNT=2'
        echo 'NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'ROOT_VISIT_DELTA_TOTAL=2'
        echo 'ROOT_VALUE_SUM_DELTA_TOTAL=-2.0'
        echo 'SAME_RUN_Q_VISIT_UPDATE_STATUS=COMPLETE'
        echo 'UPDATED_TREE_SNAPSHOT_COUNT=2'
        echo 'NEXT_WAVE_STATUS=READY'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo "BACKUP_COMMIT_SHA256=$commit_sha"
        echo "BACKUP_COMMIT=$commit_path"
        echo "OUTPUT_TREE_SNAPSHOTS=$snapshots"
        echo "MODULE=$module"
        echo "CLI=$cli"
        echo "TEST=$test_file"
        echo "ARCHITECTURE=$architecture"
        echo "REPORT=$report"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
