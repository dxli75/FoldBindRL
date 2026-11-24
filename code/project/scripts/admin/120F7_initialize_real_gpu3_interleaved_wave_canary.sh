#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F7
# Install a real-data GPU3 interleaved search-wave canary runner.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local install_rc=0 syntax_rc=0 import_rc=0 help_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage120f7_${stamp}"
    backup="$report/backup"
    summary="$log_root/120F7_SUMMARY.txt"
    log_file="$log_root/120F7_initialize_real_gpu3_interleaved_wave_canary.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local module="$project/src/foldbindrl/mcts/interleaved_canary_workplan.py"
    local runner="$project/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py"
    local test_file="$project/tests/unit/mcts/test_interleaved_canary_workplan.py"
    local doc_file="$project/docs/architecture/real_gpu3_interleaved_wave_canary_v1.md"

    for required in "$project/pyproject.toml" \
            "$project/src/foldbindrl/mcts/resumable_search_wave.py" \
            "$project/src/foldbindrl/mcts/gpu3_wave_runtime.py" \
            "$project/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py" \
            "$project/src/foldbindrl/model/active_policy_value_provider.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_120F7_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
            } | tee "$summary" "$log_file"
            return 12071
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_120F7_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
        } | tee "$summary" "$log_file"
        return 12072
    fi

    for target in "$module" "$runner" "$test_file" "$doc_file"; do
        if [ -f "$target" ]; then
            relative="${target#"$project/"}"
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || install_rc=1
        else
            echo "${target#"$project/"}" >> "$backup/CREATED_FILES.txt"
        fi
    done
    mkdir -p "$(dirname "$module")" "$(dirname "$runner")" \
        "$(dirname "$test_file")" "$(dirname "$doc_file")"

    cat > "$module" <<'PY'
"""Build a checkpoint-rebound canary workplan without reusing stale task IDs."""

from __future__ import annotations

import hashlib
import re
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical


INTERLEAVED_CANARY_WORKPLAN_CONTRACT = "interleaved-mcts-canary-workplan-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class InterleavedCanaryWorkplanError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hash(value: object, label: str) -> str:
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise InterleavedCanaryWorkplanError(f"{label} is not a SHA256")
    return result


def build_interleaved_canary_workplan(
    *, target_id: str, cycle_id: str, run_id: str, checkpoint_sha256: str,
    packing_roots: Mapping[str, Any], packing_roots_sha256: str,
    terminal_ledger: Mapping[str, Any], terminal_ledger_sha256: str,
    task_limit: int, simulations_per_root: int, maximum_branching: int,
    c_puct: float, inference_batch_size: int, terminal_candidate_budget: int,
    maximum_candidates_per_root: int, physical_gpu_id: int,
) -> Mapping[str, Any]:
    if packing_roots.get("contract") != "packing-bound-mcts-seed-root-collection-v1" \
            or terminal_ledger.get("contract") != "terminal-truth-value-label-ledger-v1":
        raise InterleavedCanaryWorkplanError("canary source artifact contract differs")
    if str(packing_roots.get("target_id")) != target_id \
            or str(terminal_ledger.get("target_id")) != target_id:
        raise InterleavedCanaryWorkplanError("canary source targets differ")
    for label, number in (
        ("task_limit", task_limit), ("simulations_per_root", simulations_per_root),
        ("maximum_branching", maximum_branching),
        ("inference_batch_size", inference_batch_size),
        ("terminal_candidate_budget", terminal_candidate_budget),
        ("maximum_candidates_per_root", maximum_candidates_per_root),
    ):
        if isinstance(number, bool) or int(number) < 1:
            raise InterleavedCanaryWorkplanError(f"{label} must be positive")
    if float(c_puct) <= 0.0 or physical_gpu_id < 0:
        raise InterleavedCanaryWorkplanError("canary PUCT scalar or GPU ID is invalid")
    roots = packing_roots.get("roots")
    labels = terminal_ledger.get("labels")
    if not isinstance(roots, Sequence) or isinstance(roots, (str, bytes)) \
            or not isinstance(labels, Sequence) or isinstance(labels, (str, bytes)):
        raise InterleavedCanaryWorkplanError("canary root/label inventory is absent")
    label_by_root = {str(value["root_id"]): value for value in labels}
    if len(label_by_root) != len(labels):
        raise InterleavedCanaryWorkplanError("terminal ledger root identities are duplicated")
    selected = sorted(roots, key=lambda value: str(value["root_id"]))[:int(task_limit)]
    if len(selected) != int(task_limit):
        raise InterleavedCanaryWorkplanError("requested canary root count is unavailable")
    tasks = []
    for root in selected:
        root_id = str(root["root_id"])
        label = label_by_root.get(root_id)
        state = root.get("initial_mcts_state")
        if label is None or not isinstance(state, Mapping) \
                or str(label.get("sequence")) != str(root.get("sequence")) \
                or str(label.get("context_id")) != str(root.get("context_id")):
            raise InterleavedCanaryWorkplanError("canary root and terminal label differ")
        identity = {
            "contract": "interleaved-canary-search-task-identity-v1",
            "target_id": target_id, "cycle_id": cycle_id, "run_id": run_id,
            "root_id": root_id, "context_id": str(root["context_id"]),
            "checkpoint_sha256": _hash(checkpoint_sha256, "checkpoint"),
        }
        tasks.append({
            "contract": "interleaved-canary-search-task-v1",
            "task_id": _sha(identity), "root_id": root_id,
            "context_id": str(root["context_id"]),
            "scaffold_id": str(root["scaffold_id"]), "pose_id": str(root["pose_id"]),
            "initial_state": dict(state),
            "known_root_value_target": float(label["value_target"]),
            "source_terminal_label_id": str(label["label_id"]),
        })
    core = {
        "contract": INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        "target_id": target_id, "cycle_id": cycle_id, "run_id": run_id,
        "checkpoint_sha256": _hash(checkpoint_sha256, "checkpoint"),
        "source_packing_root_artifact_sha256": _hash(
            packing_roots_sha256, "packing roots"
        ),
        "source_terminal_truth_ledger_sha256": _hash(
            terminal_ledger_sha256, "terminal ledger"
        ),
        "physical_gpu_id": int(physical_gpu_id), "task_count": len(tasks),
        "simulations_per_root": int(simulations_per_root),
        "maximum_branching": int(maximum_branching), "c_puct": float(c_puct),
        "inference_batch_size": int(inference_batch_size),
        "terminal_candidate_budget": int(terminal_candidate_budget),
        "maximum_candidates_per_root": int(maximum_candidates_per_root),
        "root_dirichlet_noise_applied": False,
        "canary_not_production_search": True, "tasks": tasks,
    }
    return {**core, "workplan_fingerprint": _sha(core)}


__all__ = [
    "INTERLEAVED_CANARY_WORKPLAN_CONTRACT", "InterleavedCanaryWorkplanError",
    "build_interleaved_canary_workplan",
]
PY

    cat > "$runner" <<'PY'
#!/usr/bin/env python3
"""Run a bounded real-data interleaved MCTS search wave on physical GPU3."""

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
from foldbindrl.mcts.gpu3_wave_runtime import (
    ActiveGPU3WaveInferenceAdapter, audit_physical_gpu_binding,
    write_interleaved_wave_artifacts,
)
from foldbindrl.mcts.interleaved_canary_workplan import (
    InterleavedCanaryWorkplanError, build_interleaved_canary_workplan,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_executor import (
    DynamicPackingSampleEncoder, PackingPUCTTree,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.mcts.resumable_search_wave import (
    TerminalCandidateLedger, execute_resumable_search_wave,
)
from foldbindrl.model.active_policy_value_provider import ActivePolicyValueProvider
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def _write(root: Path, document: dict) -> tuple[Path, str]:
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedCanaryWorkplanError("content-addressed canary collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise InterleavedCanaryWorkplanError("written canary artifact hash differs")
    return output, digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--cycle-id", required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--terminal-truth-ledger", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--rotamer-index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", default=3, type=int)
    parser.add_argument("--task-limit", default=2, type=int)
    parser.add_argument("--simulations-per-root", default=4, type=int)
    parser.add_argument("--maximum-branching", default=4, type=int)
    parser.add_argument("--c-puct", default=1.5, type=float)
    parser.add_argument("--inference-batch-size", default=8, type=int)
    parser.add_argument("--terminal-candidate-budget", default=8, type=int)
    parser.add_argument("--maximum-candidates-per-root", default=4, type=int)
    parser.add_argument("--on-demand-candidate-limit", default=8, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.95, type=float)
    parser.add_argument("--on-demand-proposal-multiplier", default=2, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        gpu = audit_physical_gpu_binding(args.physical_gpu_id)
        active = ActivePolicyValueProvider.load_active(
            project, args.target_id, device="cuda:0",
        )
        adapter = ActiveGPU3WaveInferenceAdapter(active)
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        ledger_path, terminal = load_content_addressed(
            args.terminal_truth_ledger, "terminal-truth-value-label-ledger-v1",
        )
        workplan = build_interleaved_canary_workplan(
            target_id=args.target_id, cycle_id=args.cycle_id, run_id=args.run_id,
            checkpoint_sha256=adapter.checkpoint_sha256, packing_roots=roots,
            packing_roots_sha256=roots_path.stem, terminal_ledger=terminal,
            terminal_ledger_sha256=ledger_path.stem, task_limit=args.task_limit,
            simulations_per_root=args.simulations_per_root,
            maximum_branching=args.maximum_branching, c_puct=args.c_puct,
            inference_batch_size=args.inference_batch_size,
            terminal_candidate_budget=args.terminal_candidate_budget,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
            physical_gpu_id=args.physical_gpu_id,
        )
        workplan_path, workplan_sha = _write(
            project / "cache" / "interleaved_mcts_canary_workplans", dict(workplan),
        )
        _, verified = load_content_addressed(
            args.verified_context_artifact,
            "rotamer-verified-mcts-context-collection-v1",
        )
        context_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
        )
        sample_by_root = {str(value.base.root_id): value for value in samples}
        resolver = StaticGeometryResolver(
            project_root=project, context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        raw = BBDepOnDemandPackingProvider(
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
        packing_provider = PersistentOnDemandPackingProvider(
            raw, cache_root=project / "cache" / "on_demand_packing_decisions",
        )
        trees = []
        for task in workplan["tasks"]:
            root_id = str(task["root_id"]); context_id = str(task["context_id"])
            if root_id not in root_by_id or root_id not in sample_by_root \
                    or context_id not in context_by_id:
                raise InterleavedCanaryWorkplanError("canary runtime identity is absent")
            trees.append(PackingPUCTTree(
                task=task, root_record=root_by_id[root_id],
                verified_context=context_by_id[context_id],
                maximum_branching=args.maximum_branching, c_puct=args.c_puct,
                packing_provider=packing_provider,
                static_geometry=resolver.resolve(context_id),
                maximum_on_demand_proposals=(
                    args.maximum_branching * args.on_demand_proposal_multiplier
                ),
            ))
        encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
        initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])
        def encode_leaf(tree, leaf):
            root_id = str(tree.task["root_id"])
            return encoder.encode(
                initial_sample=sample_by_root[root_id],
                parent_sequence=str(tree.root_record["parent_sequence"]),
                context=tree.context, node=leaf, initial_budget=initial_budget,
            )
        result = execute_resumable_search_wave(
            trees=tuple(trees), encode_leaf=encode_leaf,
            infer_batch=adapter.infer_batch,
            ledger=TerminalCandidateLedger.create(run_id=args.run_id),
            target_id=args.target_id, cycle_id=args.cycle_id, run_id=args.run_id,
            wave_index=0, search_workplan_sha256=workplan_sha,
            checkpoint_sha256=adapter.checkpoint_sha256,
            simulations_per_root=args.simulations_per_root,
            inference_batch_size=args.inference_batch_size,
            terminal_candidate_budget=args.terminal_candidate_budget,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
        )
        artifact = write_interleaved_wave_artifacts(project, result) if args.write else None
        output = {
            "status": "PASS", "target_id": args.target_id,
            "cycle_id": args.cycle_id, "run_id": args.run_id,
            "physical_gpu_id": args.physical_gpu_id,
            "gpu_binding_verified": gpu["gpu_binding_verified"],
            "checkpoint_sha256": adapter.checkpoint_sha256,
            "canary_workplan_sha256": workplan_sha,
            "canary_workplan_path": str(workplan_path),
            "root_count": len(trees), "simulations_per_root": args.simulations_per_root,
            "total_simulation_count": result["total_simulation_count"],
            "fresh_terminal_request_count": result["fresh_terminal_request_count"],
            "tree_snapshot_count": len(result["tree_snapshots"]),
            **adapter.statistics(), **packing_provider.statistics(),
            "wave_artifact": artifact, "production_mcts_wired": False,
            "model_and_checkpoint_unchanged": True,
        }
        print(json.dumps(output, sort_keys=True, separators=(",", ":")))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat > "$test_file" <<'PY'
import pytest

from foldbindrl.mcts.interleaved_canary_workplan import (
    InterleavedCanaryWorkplanError, build_interleaved_canary_workplan,
)


def _sources():
    root = {
        "root_id": "root", "context_id": "ctx", "scaffold_id": "HHH",
        "pose_id": "pose", "sequence": "AAA",
        "initial_mcts_state": {"context_id": "ctx", "sequence": "AAA",
            "mutation_history": [], "remaining_budget": 2,
            "viable_packing_fingerprints": ["a" * 64], "rotamer_assignments": []},
    }
    roots = {"contract": "packing-bound-mcts-seed-root-collection-v1",
             "target_id": "target", "roots": [root]}
    label = {"root_id": "root", "context_id": "ctx", "sequence": "AAA",
             "value_target": -1.0, "label_id": "label"}
    ledger = {"contract": "terminal-truth-value-label-ledger-v1",
              "target_id": "target", "labels": [label]}
    return roots, ledger


def _build(checkpoint="c" * 64):
    roots, ledger = _sources()
    return build_interleaved_canary_workplan(
        target_id="target", cycle_id="cycle", run_id="run",
        checkpoint_sha256=checkpoint, packing_roots=roots,
        packing_roots_sha256="a" * 64, terminal_ledger=ledger,
        terminal_ledger_sha256="b" * 64, task_limit=1,
        simulations_per_root=4, maximum_branching=4, c_puct=1.5,
        inference_batch_size=8, terminal_candidate_budget=8,
        maximum_candidates_per_root=4, physical_gpu_id=3,
    )


def test_canary_tasks_are_bound_to_current_checkpoint():
    first = _build("c" * 64); second = _build("d" * 64)
    assert first["checkpoint_sha256"] == "c" * 64
    assert first["tasks"][0]["task_id"] != second["tasks"][0]["task_id"]
    assert first["root_dirichlet_noise_applied"] is False
    assert first["canary_not_production_search"] is True


def test_canary_rejects_missing_requested_roots():
    roots, ledger = _sources()
    with pytest.raises(InterleavedCanaryWorkplanError, match="unavailable"):
        build_interleaved_canary_workplan(
            target_id="target", cycle_id="cycle", run_id="run",
            checkpoint_sha256="c" * 64, packing_roots=roots,
            packing_roots_sha256="a" * 64, terminal_ledger=ledger,
            terminal_ledger_sha256="b" * 64, task_limit=2,
            simulations_per_root=4, maximum_branching=4, c_puct=1.5,
            inference_batch_size=8, terminal_candidate_budget=8,
            maximum_candidates_per_root=4, physical_gpu_id=3,
        )
PY

    cat > "$doc_file" <<'MD'
# Real GPU3 Interleaved Wave Canary v1

Stage 120F7 installs a bounded real-data runner. It loads the current active model from
the target registry, creates new task identities bound to that checkpoint, resolves real
static geometry, uses persistent BBDep2010 on-demand packing, performs GPU3 Policy-Value
forward passes and writes Wave/Tree/Ledger artifacts.

The canary defaults to two roots and four simulations per root. It deliberately excludes
Root Dirichlet Noise and is marked non-production; its purpose is runtime integrity, not
candidate generation or training. It never mutates the active registry or checkpoint.

Runner:

`scripts/diagnostics/run_gpu3_interleaved_wave_canary.py`
MD

    chmod 750 "$runner" || install_rc=1
    "$python_bin" -m py_compile "$module" "$runner" "$test_file" \
        >> "$log_file" 2>&1 || syntax_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -c \
        'from foldbindrl.mcts.interleaved_canary_workplan import build_interleaved_canary_workplan; print("CANARY_WORKPLAN_IMPORT=PASS")' \
        >> "$log_file" 2>&1 || import_rc=$?
    PYTHONPATH="$project/src" "$python_bin" "$runner" --help \
        >> "$log_file" 2>&1 || help_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$test_file" "$project/tests/unit/mcts/test_gpu3_wave_runtime.py" \
        "$project/tests/unit/mcts/test_resumable_search_wave.py" \
        "$project/tests/unit/mcts/test_multi_root_native_terminal.py" \
        "$project/tests/unit/mcts/test_native_terminal_microbatch.py" \
        "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
        "$project/tests/unit/mcts/test_interleaved_wave_contract.py" \
        -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?

    if [ "$install_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$help_rc" -ne 0 ] \
            || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        for target in "$module" "$runner" "$test_file" "$doc_file"; do
            relative="${target#"$project/"}"
            [ -f "$backup/$relative" ] && cp -p "$backup/$relative" "$target"
        done
        {
            echo 'STAGE_120F7_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "HELP_RC=$help_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 12079
    fi

    {
        echo 'STAGE_120F7_STATUS=PASS'
        echo 'REAL_GPU3_INTERLEAVED_WAVE_CANARY_RUNNER_READY=true'
        echo 'CURRENT_ACTIVE_CHECKPOINT_REBINDING_READY=true'
        echo 'STALE_WORKPLAN_TASK_REUSE_REJECTED=true'
        echo 'REAL_STATIC_GEOMETRY_AND_BBDEP_READY=true'
        echo 'PERSISTENT_PACKING_CACHE_WIRED=true'
        echo 'REAL_GPU3_FORWARD_PENDING=true'
        echo 'REAL_CANARY_WAVE_PENDING=true'
        echo 'CANARY_ROOT_COUNT_DEFAULT=2'
        echo 'CANARY_SIMULATIONS_PER_ROOT_DEFAULT=4'
        echo 'ROOT_DIRICHLET_NOISE_APPLIED=false'
        echo 'CANARY_NOT_PRODUCTION_SEARCH=true'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'NEW_LEARNING_CYCLE_LAUNCHED=false'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "HELP_RC=$help_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
