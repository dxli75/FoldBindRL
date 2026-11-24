#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F21
# Build a CPU-only expanded-root workplan after the two-root continuation
# inventory has been proven terminal-candidate saturated.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local roots_sha=30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
    local truth_sha=271178f06522717b712a53a2f2d04963f4fcbc26e6d43add729c4b14b077bd1f
    local commit_sha=f693aa29c0b8e23796b9b3721472ed4b2d6e9635f55d1cf9aa6aebb53df39e79
    local wave0_sha=f2d16514b7ec741eaf7833134c4bce89ee0ff4cd13c2cd2223d15d3233706b72
    local source_workplan_sha=a31ba5ce45bd32c5e0f66bf40e103cb2db3981d08376148a53be3e519d326c3f
    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local truth="$project/cache/terminal_truth_ledgers/$truth_sha.json"
    local commit="$project/cache/interleaved_native_terminal_backup_commits/$commit_sha.json"
    local wave0="$project/cache/interleaved_mcts_wave_runs/$wave0_sha.json"
    local source_workplan="$project/cache/interleaved_mcts_canary_workplans/$source_workplan_sha.json"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local module="$project/src/foldbindrl/mcts/expanded_interleaved_root_workplan.py"
    local cli="$project/scripts/data/build_expanded_interleaved_root_workplan.py"
    local test_file="$project/tests/unit/mcts/test_expanded_interleaved_root_workplan.py"
    local architecture="$project/docs/architecture/expanded_interleaved_root_inventory.md"
    local result="$log_root/120F21_expanded_interleaved_root_workplan.json"
    local stderr_file="$log_root/120F21_expanded_interleaved_root_workplan.stderr"
    local summary="$log_root/120F21_SUMMARY.txt"
    local log_file="$log_root/120F21_initialize_expanded_interleaved_root_workplan.log"
    local report payload syntax_rc=0 import_rc=0 test_rc=0 run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    for required in "$python_bin" "$roots" "$truth" "$commit" "$wave0" \
            "$source_workplan" "$pointer"; do
        if [ ! -e "$required" ]; then
            {
                echo 'STAGE_120F21_STATUS=FAIL'
                echo 'RC=12211'
                echo "REASON=REQUIRED_ARTIFACT_MISSING:$required"
                echo "LOG=$log_file"
            } | tee "$summary"
            return 122
        fi
    done

    report="$log_root/foldbindrl_stage120f21_$(date -u +%Y%m%d_%H%M%S)_$$"
    payload="$report/payload"
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/data" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" \
        "$project/tests/unit/mcts" "$project/docs/architecture"

    cat > "$payload/src/foldbindrl/mcts/expanded_interleaved_root_workplan.py" <<'PY'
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
PY

    cat > "$payload/scripts/data/build_expanded_interleaved_root_workplan.py" <<'PY'
#!/usr/bin/env python3
"""Build the real Stage 120F21 expanded interleaved-root workplan."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile

from foldbindrl.mcts.expanded_interleaved_root_workplan import (
    build_expanded_interleaved_root_workplan,
)
from foldbindrl.context.generalized_multi_scaffold import load_content_addressed


def _write(root: Path, document: dict) -> tuple[Path, str]:
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode()
    digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True)
    path = root / f"{digest}.json"
    if path.exists():
        if path.read_bytes() != payload:
            raise ValueError("expanded workplan content-addressed collision")
    else:
        handle, temporary = tempfile.mkstemp(prefix=".tmp.", dir=root)
        try:
            with os.fdopen(handle, "wb") as stream:
                stream.write(payload); stream.flush(); os.fsync(stream.fileno())
            os.replace(temporary, path)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)
    return path, digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--packing-roots", required=True, type=Path)
    parser.add_argument("--terminal-truth", required=True, type=Path)
    parser.add_argument("--backup-commit", required=True, type=Path)
    parser.add_argument("--wave0-manifest", required=True, type=Path)
    parser.add_argument("--source-workplan", required=True, type=Path)
    parser.add_argument("--active-pointer", required=True, type=Path)
    parser.add_argument("--task-limit", default=8, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        roots_path, roots = load_content_addressed(
            args.packing_roots, "packing-bound-mcts-seed-root-collection-v1"
        )
        truth_path, truth = load_content_addressed(
            args.terminal_truth, "terminal-truth-value-label-ledger-v1"
        )
        commit_path, commit = load_content_addressed(
            args.backup_commit, "interleaved-native-terminal-backup-commit-v1"
        )
        wave_path, wave = load_content_addressed(
            args.wave0_manifest, "content-addressed-interleaved-wave-artifact-v1"
        )
        workplan_path, source_workplan = load_content_addressed(
            args.source_workplan, "interleaved-mcts-canary-workplan-v1"
        )
        ledger_path, _ = load_content_addressed(
            Path(str(wave["terminal_candidate_ledger_cache_path"])),
            "interleaved-terminal-candidate-ledger-v1",
        )
        active = json.loads(args.active_pointer.read_text(encoding="utf-8"))
        if active.get("status") != "ACTIVE" or active.get("target_id") != "pdl1_generic_v1":
            raise ValueError("active model pointer differs")
        document = dict(build_expanded_interleaved_root_workplan(
            target_id="pdl1_generic_v1",
            checkpoint_sha256=str(active["checkpoint_sha256"]),
            packing_roots=roots, packing_roots_sha256=roots_path.stem,
            terminal_truth=truth, terminal_truth_sha256=truth_path.stem,
            backup_commit=commit, backup_commit_sha256=commit_path.stem,
            wave0=wave, wave0_sha256=wave_path.stem,
            source_workplan=source_workplan,
            source_workplan_sha256=workplan_path.stem,
            candidate_ledger_sha256=ledger_path.stem,
            task_limit=args.task_limit,
        ))
        path = digest = None
        if args.write:
            path, digest = _write(
                project / "cache" / "interleaved_mcts_expanded_root_workplans",
                document,
            )
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "checkpoint_sha256": document["checkpoint_sha256"],
            "saturated_root_count": len(document["saturated_root_ids"]),
            "saturated_context_count": len(document["saturated_context_ids"]),
            "expanded_root_count": document["expanded_root_count"],
            "expanded_context_count": document["expanded_context_count"],
            "expanded_scaffold_count": document["expanded_scaffold_count"],
            "preserved_native_terminal_backup_count": (
                document["preserved_native_terminal_backup_count"]
            ),
            "candidate_ledger_reset": document["candidate_ledger_reset"],
            "reward_transfer_to_new_roots": document["reward_transfer_to_new_roots"],
            "selected_root_ids": [value["root_id"] for value in document["tasks"]],
            "selected_context_ids": sorted({
                value["context_id"] for value in document["tasks"]
            }),
            "artifact_sha256": digest,
            "cache_path": None if path is None else str(path),
            "roundtrip_verified": bool(
                path and digest and hashlib.sha256(path.read_bytes()).hexdigest() == digest
            ),
        }, sort_keys=True, separators=(",", ":")))
        return 0
    except (KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat > "$payload/tests/unit/mcts/test_expanded_interleaved_root_workplan.py" <<'PY'
import pytest

from foldbindrl.mcts.expanded_interleaved_root_workplan import (
    ExpandedInterleavedRootWorkplanError,
    build_expanded_interleaved_root_workplan,
)


def _sources():
    roots = []
    labels = []
    for index in range(6):
        root_id = f"root-{index}"
        context_id = f"ctx-{index // 2}"
        sequence = "AA" + chr(ord("A") + index)
        roots.append({
            "root_id": root_id, "context_id": context_id,
            "scaffold_id": f"scaf-{index // 2}", "pose_id": f"pose-{index}",
            "sequence": sequence,
            "initial_mcts_state": {"context_id": context_id, "sequence": sequence,
                "mutation_history": [], "remaining_budget": 2,
                "viable_packing_fingerprints": ["a" * 64],
                "rotamer_assignments": []},
        })
        labels.append({"root_id": root_id, "context_id": context_id,
                       "sequence": sequence, "value_target": -1.0,
                       "label_id": f"label-{index}"})
    packing = {"contract": "packing-bound-mcts-seed-root-collection-v1",
               "target_id": "target", "roots": roots}
    truth = {"contract": "terminal-truth-value-label-ledger-v1",
             "target_id": "target", "labels": labels}
    tasks = [{"root_id": f"root-{index}", "context_id": "ctx-0"}
             for index in range(2)]
    workplan = {"contract": "interleaved-mcts-canary-workplan-v1",
                "target_id": "target", "checkpoint_sha256": "c" * 64,
                "tasks": tasks}
    wave = {"contract": "content-addressed-interleaved-wave-artifact-v1",
            "target_id": "target", "checkpoint_sha256": "c" * 64,
            "cycle_id": "cycle", "run_id": "run",
            "search_workplan_sha256": "e" * 64,
            "terminal_candidate_ledger_artifact_sha256": "f" * 64}
    commit = {"contract": "interleaved-native-terminal-backup-commit-v1",
              "target_id": "target", "checkpoint_sha256": "c" * 64,
              "source_wave_manifest_sha256": "d" * 64,
              "source_search_workplan_sha256": "e" * 64,
              "output_tree_snapshots": [
                  {"root_id": f"root-{i}", "native_terminal_backup_count": 1}
                  for i in range(2)]}
    return packing, truth, commit, wave, workplan


def _build(limit=3):
    packing, truth, commit, wave, workplan = _sources()
    return build_expanded_interleaved_root_workplan(
        target_id="target", checkpoint_sha256="c" * 64,
        packing_roots=packing, packing_roots_sha256="a" * 64,
        terminal_truth=truth, terminal_truth_sha256="b" * 64,
        backup_commit=commit, backup_commit_sha256="1" * 64,
        wave0=wave, wave0_sha256="d" * 64,
        source_workplan=workplan, source_workplan_sha256="e" * 64,
        candidate_ledger_sha256="f" * 64, task_limit=limit,
    )


def test_expansion_excludes_saturated_roots_and_preserves_backup_count():
    value = _build()
    assert value["expanded_root_count"] == 3
    assert value["preserved_native_terminal_backup_count"] == 2
    assert not ({"root-0", "root-1"} & {v["root_id"] for v in value["tasks"]})
    assert value["candidate_ledger_reset"] is False
    assert value["reward_transfer_to_new_roots"] is False


def test_expansion_is_deterministic_and_context_diverse():
    assert _build() == _build()
    assert len({value["context_id"] for value in _build()["tasks"]}) >= 2


def test_checkpoint_lineage_change_is_rejected():
    packing, truth, commit, wave, workplan = _sources()
    workplan["checkpoint_sha256"] = "9" * 64
    with pytest.raises(ExpandedInterleavedRootWorkplanError, match="checkpoint"):
        build_expanded_interleaved_root_workplan(
            target_id="target", checkpoint_sha256="c" * 64,
            packing_roots=packing, packing_roots_sha256="a" * 64,
            terminal_truth=truth, terminal_truth_sha256="b" * 64,
            backup_commit=commit, backup_commit_sha256="1" * 64,
            wave0=wave, wave0_sha256="d" * 64,
            source_workplan=workplan, source_workplan_sha256="e" * 64,
            candidate_ledger_sha256="f" * 64, task_limit=3,
        )
PY

    cat > "$payload/docs/architecture/expanded_interleaved_root_inventory.md" <<'MD'
# Expanded Interleaved Root Inventory v1

When bounded continuation searches cannot produce a fresh terminal candidate even
after 128 simulations per root, the existing two-root canary inventory is classified
as candidate-space saturated. The persistent candidate ledger is not reset.

Stage 120F21 selects eight additional packing-bound roots, prioritizing contexts not
represented by the saturated roots and then scaffold diversity. The two existing
post-native-backup trees keep their own Q/visit statistics. New roots start from their
own initial states; native rewards are never transferred across roots.

The expanded workplan binds the active checkpoint, the source wave, the native backup
commit, the terminal-truth ledger and the persistent candidate ledger by SHA256. It is
CPU-only and does not execute MCTS or mutate the model.
MD

    install -m 0644 "$payload/src/foldbindrl/mcts/expanded_interleaved_root_workplan.py" \
        "$module" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0750 "$payload/scripts/data/build_expanded_interleaved_root_workplan.py" \
        "$cli" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0644 "$payload/tests/unit/mcts/test_expanded_interleaved_root_workplan.py" \
        "$test_file" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0644 "$payload/docs/architecture/expanded_interleaved_root_inventory.md" \
        "$architecture" >> "$log_file" 2>&1 || syntax_rc=1

    if [ "$syntax_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$module" "$cli" "$test_file" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -c \
            'from foldbindrl.mcts.expanded_interleaved_root_workplan import build_expanded_interleaved_root_workplan; print("EXPANDED_ROOT_WORKPLAN_IMPORT=PASS")' \
            >> "$log_file" 2>&1 || import_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$test_file" \
            -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?
    fi
    if [ "$syntax_rc" -ne 0 ] || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F21_STATUS=FAIL'
            echo 'RC=12212'
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    PYTHONPATH="$project/src" "$python_bin" "$cli" \
        --project-root "$project" --packing-roots "$roots" \
        --terminal-truth "$truth" --backup-commit "$commit" \
        --wave0-manifest "$wave0" --source-workplan "$source_workplan" \
        --active-pointer "$pointer" --task-limit 8 --write \
        > "$result" 2> "$stderr_file" || run_rc=$?

    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$result" "$commit_sha" "$wave0_sha" \
                "$source_workplan_sha" "$pointer" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
from pathlib import Path
import sys

result = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
commit_sha, wave_sha, source_workplan_sha = sys.argv[2:5]
active = json.loads(Path(sys.argv[5]).read_text(encoding="utf-8"))
required = {
    "status": "PASS", "target_id": "pdl1_generic_v1",
    "checkpoint_sha256": active["checkpoint_sha256"],
    "saturated_root_count": 2, "expanded_root_count": 8,
    "preserved_native_terminal_backup_count": 2,
    "candidate_ledger_reset": False, "reward_transfer_to_new_roots": False,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"expanded real workplan differs:{key}:{result.get(key)!r}")
if int(result.get("expanded_context_count", 0)) < 6 \
        or int(result.get("expanded_scaffold_count", 0)) < 6:
    raise SystemExit("expanded root diversity is insufficient")
selected = result.get("selected_root_ids")
if not isinstance(selected, list) or len(selected) != 8 or len(set(selected)) != 8:
    raise SystemExit("expanded selected root inventory differs")
path = Path(result["cache_path"]); digest = result["artifact_sha256"]
if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("expanded content-addressed workplan differs")
document = json.loads(path.read_text(encoding="utf-8"))
if document["source_native_backup_commit_sha256"] != commit_sha \
        or document["source_wave0_manifest_sha256"] != wave_sha \
        or document["source_search_workplan_sha256"] != source_workplan_sha:
    raise SystemExit("expanded workplan lineage differs")
print("REAL_EXPANDED_ROOT_WORKPLAN_AUDIT=PASS")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F21_STATUS=FAIL'
            echo 'RC=12219'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
            echo 'GPU_REQUIRED=false'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local artifact path contexts scaffolds checkpoint roots_csv
    artifact="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    path="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    contexts="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_context_count"])' "$result")"
    scaffolds="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_scaffold_count"])' "$result")"
    checkpoint="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' "$result")"
    roots_csv="$($python_bin -c 'import json,sys; print(",".join(json.load(open(sys.argv[1]))["selected_root_ids"]))' "$result")"
    {
        echo 'STAGE_120F21_STATUS=PASS'
        echo 'EXPANDED_INTERLEAVED_ROOT_WORKPLAN_READY=true'
        echo 'SATURATED_CANARY_ROOT_COUNT=2'
        echo 'EXPANDED_ROOT_COUNT=8'
        echo "EXPANDED_CONTEXT_COUNT=$contexts"
        echo "EXPANDED_SCAFFOLD_COUNT=$scaffolds"
        echo "SELECTED_ROOT_IDS=$roots_csv"
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'CANDIDATE_LEDGER_RESET=false'
        echo 'REWARD_TRANSFER_TO_NEW_ROOTS=false'
        echo 'EXPANDED_GPU3_WAVE_PENDING=true'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo "ACTIVE_CHECKPOINT_SHA256=$checkpoint"
        echo "WORKPLAN_SHA256=$artifact"
        echo "WORKPLAN=$path"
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
