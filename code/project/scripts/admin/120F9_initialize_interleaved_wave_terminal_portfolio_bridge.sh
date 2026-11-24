#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F9
# Install an identity-preserving Interleaved Wave -> Terminal Portfolio bridge.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local module cli test_file doc_file
    local install_rc=0 syntax_rc=0 import_rc=0 help_rc=0 test_rc=0
    local rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage120f9_${stamp}"
    backup="$report/backup"
    summary="$log_root/120F9_SUMMARY.txt"
    log_file="$log_root/120F9_initialize_interleaved_wave_terminal_portfolio_bridge.log"
    module="$project/src/foldbindrl/mcts/interleaved_terminal_portfolio.py"
    cli="$project/scripts/data/build_interleaved_wave_terminal_portfolio.py"
    test_file="$project/tests/unit/mcts/test_interleaved_terminal_portfolio.py"
    doc_file="$project/docs/architecture/interleaved_wave_terminal_portfolio_bridge_v1.md"

    mkdir -p "$backup" "$log_root"
    : > "$log_file"
    for required in \
            "$project/pyproject.toml" \
            "$project/src/foldbindrl/mcts/gpu3_wave_runtime.py" \
            "$project/src/foldbindrl/mcts/resumable_search_wave.py" \
            "$project/src/foldbindrl/mcts/packing_puct_tree_snapshot.py" \
            "$project/src/foldbindrl/mcts/terminal_candidate_portfolio.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_120F9_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
            } | tee "$summary" "$log_file"
            return 12101
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_120F9_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
        } | tee "$summary" "$log_file"
        return 12102
    fi

    for target in "$module" "$cli" "$test_file" "$doc_file"; do
        if [ -f "$target" ]; then
            relative="${target#"$project/"}"
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || install_rc=1
        else
            echo "${target#"$project/"}" >> "$backup/CREATED_FILES.txt"
        fi
    done
    mkdir -p "$(dirname "$module")" "$(dirname "$cli")" \
        "$(dirname "$test_file")" "$(dirname "$doc_file")"

    cat > "$module" <<'PY'
"""Bridge one persisted interleaved MCTS wave to the existing terminal portfolio."""

from __future__ import annotations

import hashlib
import re
from collections import defaultdict
from dataclasses import asdict
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.mcts.gpu3_wave_runtime import INTERLEAVED_WAVE_ARTIFACT_CONTRACT
from foldbindrl.mcts.packing_puct_executor import TERMINAL_REQUEST_CONTRACT
from foldbindrl.mcts.packing_puct_tree_snapshot import (
    PACKING_PUCT_TREE_NODE_CONTRACT,
    PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
)
from foldbindrl.mcts.resumable_search_wave import (
    TERMINAL_CANDIDATE_LEDGER_CONTRACT,
    TerminalCandidateLedger,
)
from foldbindrl.mcts.terminal_candidate_portfolio import (
    TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
    TerminalPortfolioConfig,
)


INTERLEAVED_TERMINAL_PORTFOLIO_BRIDGE_CONTRACT = \
    "interleaved-wave-terminal-portfolio-bridge-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class InterleavedTerminalPortfolioError(ValueError):
    """Raised when persisted wave/path provenance cannot be preserved."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hash(value: object, label: str) -> str:
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise InterleavedTerminalPortfolioError(f"{label} is not a SHA256")
    return result


def _fingerprinted(
    value: Mapping[str, Any], *, contract: str, fingerprint_key: str,
) -> None:
    if value.get("contract") != contract:
        raise InterleavedTerminalPortfolioError(f"{contract} contract differs")
    core = {key: item for key, item in value.items() if key != fingerprint_key}
    if _hash(value.get(fingerprint_key), fingerprint_key) != _sha(core):
        raise InterleavedTerminalPortfolioError(f"{contract} fingerprint differs")


def _snapshot_nodes(
    *, project_root: Path, wave: Mapping[str, Any], wave_sha256: str,
) -> tuple[dict[str, Mapping[str, Any]], tuple[str, ...]]:
    records = wave.get("tree_snapshot_artifacts")
    if not isinstance(records, Sequence) or isinstance(records, (str, bytes)) \
            or len(records) != int(wave.get("root_count", -1)):
        raise InterleavedTerminalPortfolioError("wave tree snapshot inventory differs")
    nodes_by_root: dict[str, Mapping[str, Any]] = {}
    snapshot_shas = []
    root = (project_root / "cache" / "interleaved_mcts_tree_snapshots").resolve()
    for record in records:
        digest = _hash(record.get("artifact_sha256"), "tree snapshot artifact")
        path = (root / f"{digest}.json").resolve()
        if not path.is_relative_to(root) or not path.is_file() \
                or sha256_file(path) != digest:
            raise InterleavedTerminalPortfolioError("tree snapshot artifact is absent or changed")
        import json
        snapshot = json.loads(path.read_text(encoding="utf-8"))
        _fingerprinted(
            snapshot, contract=PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
            fingerprint_key="snapshot_fingerprint",
        )
        root_id = str(snapshot.get("root_id", ""))
        if root_id != str(record.get("root_id", "")) \
                or snapshot.get("snapshot_fingerprint") != record.get("snapshot_fingerprint") \
                or snapshot.get("target_id") != wave.get("target_id") \
                or snapshot.get("cycle_id") != wave.get("cycle_id") \
                or snapshot.get("run_id") != wave.get("run_id") \
                or snapshot.get("wave_index") != wave.get("wave_index") \
                or snapshot.get("search_workplan_sha256") != wave.get("search_workplan_sha256") \
                or snapshot.get("checkpoint_sha256") != wave.get("checkpoint_sha256"):
            raise InterleavedTerminalPortfolioError("wave/tree snapshot provenance differs")
        rows = snapshot.get("nodes")
        if not isinstance(rows, list) or not rows \
                or len(rows) != int(snapshot.get("node_count", -1)):
            raise InterleavedTerminalPortfolioError("tree snapshot node inventory differs")
        by_id = {}
        for row in rows:
            if row.get("contract") != PACKING_PUCT_TREE_NODE_CONTRACT:
                raise InterleavedTerminalPortfolioError("tree snapshot node contract differs")
            core = {key: item for key, item in row.items() if key != "node_record_fingerprint"}
            node_id = _hash(row.get("node_id"), "snapshot node")
            if row.get("node_record_fingerprint") != _sha(core) or node_id in by_id:
                raise InterleavedTerminalPortfolioError("snapshot node fingerprint differs")
            by_id[node_id] = row
        if root_id in nodes_by_root:
            raise InterleavedTerminalPortfolioError("tree snapshot root is duplicated")
        nodes_by_root[root_id] = {
            "snapshot": snapshot, "nodes": by_id,
            "source_wave_manifest_sha256": wave_sha256,
        }
        snapshot_shas.append(digest)
    return nodes_by_root, tuple(sorted(snapshot_shas))


def _validate_path(
    request: Mapping[str, Any], snapshot_record: Mapping[str, Any],
) -> None:
    path = request.get("search_path_node_ids")
    nodes = snapshot_record["nodes"]
    snapshot = snapshot_record["snapshot"]
    if not isinstance(path, list) or not path \
            or any(str(value) not in nodes for value in path) \
            or len(set(str(value) for value in path)) != len(path) \
            or str(path[0]) != str(snapshot.get("root_node_id")) \
            or request.get("path_fingerprint") != _sha(path) \
            or str(path[-1]) != str(request.get("node_id")):
        raise InterleavedTerminalPortfolioError("terminal request path identity differs")
    for parent_id, child_id in zip(path, path[1:]):
        child = nodes[str(child_id)]
        if str(child.get("parent_node_id")) != str(parent_id):
            raise InterleavedTerminalPortfolioError("terminal request path is not contiguous")


def build_interleaved_terminal_portfolio(
    *, project_root: str | Path, wave: Mapping[str, Any], wave_sha256: str,
    terminal_ledger: Mapping[str, Any], terminal_ledger_sha256: str,
    config: TerminalPortfolioConfig,
) -> dict[str, Any]:
    project = Path(project_root).resolve()
    config.validate()
    _fingerprinted(
        wave, contract=INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        fingerprint_key="manifest_fingerprint",
    )
    wave_sha = _hash(wave_sha256, "wave manifest")
    ledger_sha = _hash(terminal_ledger_sha256, "terminal candidate ledger")
    if wave.get("terminal_candidate_ledger_artifact_sha256") != ledger_sha:
        raise InterleavedTerminalPortfolioError("wave/terminal ledger provenance differs")
    reconstructed = TerminalCandidateLedger.create(
        run_id=str(terminal_ledger.get("run_id", "")),
        issued_request_ids=terminal_ledger.get("issued_request_ids", ()),
        issued_node_ids=terminal_ledger.get("issued_node_ids", ()),
        issued_context_sequence_keys=terminal_ledger.get(
            "issued_context_sequence_keys", ()
        ),
    )
    if terminal_ledger.get("contract") != TERMINAL_CANDIDATE_LEDGER_CONTRACT \
            or reconstructed.to_dict() != dict(terminal_ledger) \
            or terminal_ledger.get("run_id") != wave.get("run_id"):
        raise InterleavedTerminalPortfolioError("terminal candidate ledger differs")

    nodes_by_root, snapshot_shas = _snapshot_nodes(
        project_root=project, wave=wave, wave_sha256=wave_sha,
    )
    requests = wave.get("terminal_requests")
    if not isinstance(requests, list) \
            or len(requests) != int(wave.get("fresh_terminal_request_count", -1)) \
            or not requests:
        raise InterleavedTerminalPortfolioError("wave terminal request inventory differs")
    candidates = []
    seen_requests = set()
    seen_context_sequences = set()
    for rank, request in enumerate(requests, start=1):
        request_id = _hash(request.get("request_id"), "terminal request")
        root_id = _hash(request.get("root_id"), "terminal request root")
        context_sequence_key = _hash(
            request.get("context_sequence_key"), "context-sequence key"
        )
        if request.get("contract") != TERMINAL_REQUEST_CONTRACT \
                or root_id not in nodes_by_root \
                or request_id in seen_requests \
                or context_sequence_key in seen_context_sequences \
                or request_id not in terminal_ledger["issued_request_ids"] \
                or str(request.get("node_id")) not in terminal_ledger["issued_node_ids"] \
                or context_sequence_key not in terminal_ledger[
                    "issued_context_sequence_keys"
                ] \
                or request.get("structure_evaluation_status") != \
                    "PENDING_ESMFOLD_THEN_BOLTZ" \
                or not request.get("terminal_compatible_packing_fingerprints"):
            raise InterleavedTerminalPortfolioError("wave terminal request identity differs")
        _validate_path(request, nodes_by_root[root_id])
        seen_requests.add(request_id)
        seen_context_sequences.add(context_sequence_key)
        identity = {
            "contract": "interleaved-terminal-candidate-identity-v1",
            "source_wave_manifest_sha256": wave_sha,
            "request_id": request_id,
        }
        sequence = str(request["sequence"])
        candidates.append({
            "candidate_id": _sha(identity), "portfolio_rank": rank,
            "source_request_id": request_id,
            "root_id": root_id, "task_id": request["task_id"],
            "context_id": request["context_id"],
            "scaffold_id": request["scaffold_id"], "pose_id": request["pose_id"],
            "sequence": sequence,
            "sequence_sha256": hashlib.sha256(sequence.encode()).hexdigest(),
            "mutation_history": request["mutation_history"],
            "terminal_compatible_packing_fingerprints": request[
                "terminal_compatible_packing_fingerprints"
            ],
            "search_path_node_ids": request["search_path_node_ids"],
            "path_fingerprint": request["path_fingerprint"],
            "bootstrap_value": float(request["node_mean_current_value"]),
            "visit_count": int(request["node_visit_count"]),
            "context_sequence_key": context_sequence_key,
            "source_wave_manifest_sha256": wave_sha,
            "source_tree_snapshot_sha256": next(
                digest for digest in snapshot_shas
                if digest == next(
                    str(item["artifact_sha256"])
                    for item in wave["tree_snapshot_artifacts"]
                    if str(item["root_id"]) == root_id
                )
            ),
            "selection_score_semantics": "INTERLEAVED_WAVE_CURRENT_Q_NOT_AFFINITY",
            "monomer_evaluation_status": "PENDING_ESMFOLD",
            "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
            "native_terminal_backup_status": "PENDING_STRUCTURE_TRUTH",
        })

    sequence_groups: dict[str, list[str]] = defaultdict(list)
    for candidate in candidates:
        sequence_groups[str(candidate["sequence"])].append(candidate["candidate_id"])
    esmfold_config = {
        "num_recycles": config.esmfold_num_recycles,
        "chunk_size": config.esmfold_chunk_size,
        "max_tokens_per_batch": config.esmfold_max_tokens_per_batch,
    }
    monomer_requests = []
    for sequence in sorted(sequence_groups):
        identity = {
            "contract": "mcts-portfolio-esmfold-request-identity-v1",
            "sequence": sequence, "esmfold_config": esmfold_config,
        }
        monomer_requests.append({
            "request_id": _sha(identity), "sequence": sequence,
            "candidate_ids": sorted(sequence_groups[sequence]),
            "execution_status": "PENDING",
        })

    core = {
        "contract": TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
        "bridge_contract": INTERLEAVED_TERMINAL_PORTFOLIO_BRIDGE_CONTRACT,
        "target_id": wave["target_id"],
        # Compatibility alias for existing Stage 94-105 readers. Authority is
        # explicitly the interleaved Wave Manifest, never a fabricated legacy run.
        "source_search_run_sha256": wave_sha,
        "source_search_artifact_kind": "INTERLEAVED_WAVE_MANIFEST",
        "source_wave_manifest_sha256": wave_sha,
        "source_wave_manifest_fingerprint": wave["manifest_fingerprint"],
        "source_terminal_candidate_ledger_sha256": ledger_sha,
        "source_tree_snapshot_sha256s": list(snapshot_shas),
        "source_cycle_id": wave["cycle_id"], "source_run_id": wave["run_id"],
        "source_wave_index": int(wave["wave_index"]),
        "source_search_workplan_sha256": wave["search_workplan_sha256"],
        "source_checkpoint_sha256": wave["checkpoint_sha256"],
        "config": asdict(config), "config_fingerprint": config.fingerprint,
        "source_terminal_request_count": len(requests),
        "deduplicated_context_sequence_count": len(candidates),
        "selected_candidate_count": len(candidates),
        "selected_context_count": len({value["context_id"] for value in candidates}),
        "selected_root_count": len({value["root_id"] for value in candidates}),
        "unique_monomer_sequence_count": len(monomer_requests),
        "inherited_terminal_fallback_fraction": None,
        "search_budget_diagnostic": "INTERLEAVED_WAVE_NOT_SINGLE_BATCH_DIAGNOSTIC",
        "candidates": candidates, "monomer_requests": monomer_requests,
        "monomer_evaluation_status": "PENDING_ESMFOLD",
        "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
        "native_terminal_tree_backup_count": 0,
        "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }
    return {**core, "portfolio_fingerprint": _sha(core)}


__all__ = [
    "INTERLEAVED_TERMINAL_PORTFOLIO_BRIDGE_CONTRACT",
    "InterleavedTerminalPortfolioError", "build_interleaved_terminal_portfolio",
]
PY

    cat > "$cli" <<'PY'
#!/usr/bin/env python3
"""Build an existing-contract terminal portfolio from one persisted MCTS wave."""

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
from foldbindrl.mcts.interleaved_terminal_portfolio import (
    InterleavedTerminalPortfolioError, build_interleaved_terminal_portfolio,
)
from foldbindrl.mcts.resumable_search_wave import TERMINAL_CANDIDATE_LEDGER_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import (
    TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT, TerminalPortfolioConfig,
)


def _write(project: Path, document: dict) -> tuple[Path, str]:
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project / "cache" / "mcts_terminal_candidate_portfolios"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedTerminalPortfolioError("content-addressed portfolio collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise InterleavedTerminalPortfolioError("written portfolio hash differs")
    return output, digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--wave-manifest", required=True, type=Path)
    parser.add_argument("--maximum-candidate-count", default=64, type=int)
    parser.add_argument("--maximum-candidates-per-context", default=6, type=int)
    parser.add_argument("--maximum-candidates-per-root", default=2, type=int)
    parser.add_argument("--esmfold-num-recycles", default=4, type=int)
    parser.add_argument("--esmfold-chunk-size", default=128, type=int)
    parser.add_argument("--esmfold-max-tokens-per-batch", default=1024, type=int)
    parser.add_argument("--expected-candidate-count", default=0, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        wave_path, wave = load_content_addressed(
            args.wave_manifest, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        )
        ledger_sha = str(wave["terminal_candidate_ledger_artifact_sha256"])
        ledger_path = (
            project / "cache" / "interleaved_terminal_candidate_ledgers"
            / f"{ledger_sha}.json"
        )
        _, ledger = load_content_addressed(
            ledger_path, TERMINAL_CANDIDATE_LEDGER_CONTRACT,
        )
        config = TerminalPortfolioConfig(
            maximum_candidate_count=args.maximum_candidate_count,
            maximum_candidates_per_context=args.maximum_candidates_per_context,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
            esmfold_num_recycles=args.esmfold_num_recycles,
            esmfold_chunk_size=args.esmfold_chunk_size,
            esmfold_max_tokens_per_batch=args.esmfold_max_tokens_per_batch,
        )
        document = build_interleaved_terminal_portfolio(
            project_root=project, wave=wave, wave_sha256=wave_path.stem,
            terminal_ledger=ledger, terminal_ledger_sha256=ledger_sha,
            config=config,
        )
        if args.expected_candidate_count \
                and int(document["selected_candidate_count"]) != \
                    args.expected_candidate_count:
            raise InterleavedTerminalPortfolioError(
                "interleaved terminal candidate count differs from expectation"
            )
        output = None; digest = None
        if args.write:
            output, digest = _write(project, document)
        summary = {
            "status": "PASS", "target_id": document["target_id"],
            "artifact_sha256": digest, "cache_path": str(output) if output else None,
            "contract": TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
            "bridge_contract": document["bridge_contract"],
            "source_wave_manifest_sha256": wave_path.stem,
            "source_wave_index": document["source_wave_index"],
            "source_checkpoint_sha256": document["source_checkpoint_sha256"],
            "selected_candidate_count": document["selected_candidate_count"],
            "selected_root_count": document["selected_root_count"],
            "unique_monomer_sequence_count": document[
                "unique_monomer_sequence_count"
            ],
            "full_search_path_binding_verified": True,
            "terminal_candidate_ledger_binding_verified": True,
            "tree_snapshot_binding_verified": True,
            "structure_execution_status": "PENDING_ESMFOLD",
            "native_terminal_backup_count": 0,
            "model_and_checkpoint_unchanged": True,
        }
        print(json.dumps(summary, sort_keys=True, separators=(",", ":")))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat > "$test_file" <<'PY'
import hashlib
import json

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.interleaved_terminal_portfolio import (
    build_interleaved_terminal_portfolio,
)
from foldbindrl.mcts.resumable_search_wave import TerminalCandidateLedger
from foldbindrl.mcts.terminal_candidate_portfolio import TerminalPortfolioConfig


def _sha(value): return hashlib.sha256(canonical(value)).hexdigest()


def test_interleaved_wave_builds_existing_terminal_portfolio_contract(tmp_path):
    project = tmp_path
    snapshot_root = project / "cache" / "interleaved_mcts_tree_snapshots"
    snapshot_root.mkdir(parents=True)
    root_node = "1" * 64; child_node = "2" * 64; root_id = "3" * 64
    root_core = {
        "contract": "packing-puct-tree-snapshot-node-v1", "node_id": root_node,
        "parent_node_id": None, "action_from_parent": None, "context_id": "ctx",
        "sequence": "AAA", "mutation_history": [], "remaining_budget": 2,
        "viable_packing_fingerprints": ["4" * 64], "rotamer_assignments": [],
        "prior": 0.0, "visits": 1, "value_sum": 0.1, "cached_value": 0.1,
        "expanded": True, "terminal_compatible_packing_fingerprints": [],
        "child_action_keys": ["1:K"],
    }
    child_core = {
        "contract": "packing-puct-tree-snapshot-node-v1", "node_id": child_node,
        "parent_node_id": root_node,
        "action_from_parent": {"position": 1, "amino_acid": "K",
                               "prior": 1.0, "key": "1:K"},
        "context_id": "ctx", "sequence": "AKA",
        "mutation_history": [[1, "A", "K"]], "remaining_budget": 1,
        "viable_packing_fingerprints": ["5" * 64],
        "rotamer_assignments": [[1, "K"]], "prior": 1.0, "visits": 1,
        "value_sum": 0.2, "cached_value": 0.2, "expanded": False,
        "terminal_compatible_packing_fingerprints": ["5" * 64],
        "child_action_keys": [],
    }
    rows = [
        {**root_core, "node_record_fingerprint": _sha(root_core)},
        {**child_core, "node_record_fingerprint": _sha(child_core)},
    ]
    snapshot_core = {
        "contract": "packing-puct-tree-snapshot-v1", "target_id": "target",
        "cycle_id": "cycle", "run_id": "run", "wave_index": 0,
        "search_workplan_sha256": "6" * 64, "checkpoint_sha256": "7" * 64,
        "task_id": "8" * 64, "root_id": root_id, "context_id": "ctx",
        "root_node_id": root_node, "maximum_branching": 4, "c_puct": 1.5,
        "packing_runtime_mode": "ON_DEMAND", "packing_provider_id": "provider",
        "maximum_on_demand_proposals": 8, "applied_terminal_event_ids": [],
        "counters": {"total_leaf_backup_count": 1,
                     "neural_forward_backup_count": 1,
                     "inherited_terminal_fallback_backup_count": 0,
                     "native_terminal_backup_count": 0,
                     "on_demand_request_count": 1,
                     "on_demand_feasible_count": 1,
                     "on_demand_rejection_count": 0},
        "node_count": 2, "nodes": rows,
    }
    snapshot = {**snapshot_core, "snapshot_fingerprint": _sha(snapshot_core)}
    payload = canonical(snapshot); snapshot_sha = hashlib.sha256(payload).hexdigest()
    (snapshot_root / f"{snapshot_sha}.json").write_bytes(payload)
    path = [root_node, child_node]
    context_sequence_key = _sha({
        "contract": "interleaved-context-sequence-key-v1",
        "context_id": "ctx", "sequence": "AKA",
    })
    request_identity = {
        "contract": "mcts-novel-terminal-request-identity-v1",
        "task_id": "8" * 64, "node_id": child_node,
        "sequence": "AKA", "path_fingerprint": _sha(path),
    }
    request_id = _sha(request_identity)
    request = {
        "contract": "mcts-novel-terminal-structure-request-v1",
        "request_id": request_id, "task_id": "8" * 64, "root_id": root_id,
        "context_id": "ctx", "scaffold_id": "HHH", "pose_id": "pose",
        "node_id": child_node, "context_sequence_key": context_sequence_key,
        "sequence": "AKA", "mutation_history": [[1, "A", "K"]],
        "remaining_budget": 1,
        "terminal_compatible_packing_fingerprints": ["5" * 64],
        "search_path_node_ids": path, "path_fingerprint": _sha(path),
        "node_visit_count": 1, "node_mean_current_value": 0.2,
        "structure_evaluation_status": "PENDING_ESMFOLD_THEN_BOLTZ",
        "native_terminal_backup_status": "BLOCKED_PENDING_TERMINAL_TRUTH",
    }
    ledger = TerminalCandidateLedger.create(
        run_id="run", issued_request_ids=[request_id],
        issued_node_ids=[child_node],
        issued_context_sequence_keys=[context_sequence_key],
    ).to_dict()
    wave_core = {
        "contract": "content-addressed-interleaved-wave-artifact-v1",
        "target_id": "target", "cycle_id": "cycle", "run_id": "run",
        "wave_index": 0, "search_workplan_sha256": "6" * 64,
        "checkpoint_sha256": "7" * 64,
        "source_wave_result_fingerprint": "9" * 64, "root_count": 1,
        "simulations_per_root": 1, "total_simulation_count": 1,
        "fresh_terminal_request_count": 1, "terminal_requests": [request],
        "per_root_results": [],
        "tree_snapshot_artifacts": [{"root_id": root_id,
            "snapshot_fingerprint": snapshot["snapshot_fingerprint"],
            "artifact_sha256": snapshot_sha,
            "cache_path": str(snapshot_root / f"{snapshot_sha}.json")}],
        "terminal_candidate_ledger_artifact_sha256": "a" * 64,
        "terminal_candidate_ledger_cache_path": "unused",
    }
    wave = {**wave_core, "manifest_fingerprint": _sha(wave_core)}
    result = build_interleaved_terminal_portfolio(
        project_root=project, wave=wave, wave_sha256="b" * 64,
        terminal_ledger=ledger, terminal_ledger_sha256="a" * 64,
        config=TerminalPortfolioConfig(),
    )
    assert result["contract"] == "mcts-terminal-candidate-portfolio-v1"
    assert result["bridge_contract"] == \
        "interleaved-wave-terminal-portfolio-bridge-v1"
    assert result["selected_candidate_count"] == 1
    assert result["candidates"][0]["search_path_node_ids"] == path
    assert result["source_search_artifact_kind"] == "INTERLEAVED_WAVE_MANIFEST"
PY

    cat > "$doc_file" <<'MD'
# Interleaved Wave Terminal Portfolio Bridge v1

Stage 120F9 converts the fresh terminal requests in one content-addressed interleaved
Wave Manifest into the existing `mcts-terminal-candidate-portfolio-v1` consumed by the
audited ESMFold/Boltz2 terminal pipeline.

The bridge validates the Wave Manifest fingerprint, Terminal Candidate Ledger,
checkpoint/workplan/run/wave identity, every Tree Snapshot hash, node fingerprints and
each complete root-to-terminal path. It does not fabricate a legacy single-batch search
run. `source_search_run_sha256` remains only a compatibility alias and is explicitly
qualified by `source_search_artifact_kind=INTERLEAVED_WAVE_MANIFEST`.

This stage creates no structure predictions, terminal rewards, backups, replay data or
model updates. Its output is an immutable terminal microbatch portfolio.
MD

    chmod 750 "$cli" || install_rc=1
    "$python_bin" -m py_compile "$module" "$cli" "$test_file" \
        >> "$log_file" 2>&1 || syntax_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -c \
        'from foldbindrl.mcts.interleaved_terminal_portfolio import build_interleaved_terminal_portfolio; print("INTERLEAVED_TERMINAL_PORTFOLIO_IMPORT=PASS")' \
        >> "$log_file" 2>&1 || import_rc=$?
    PYTHONPATH="$project/src" "$python_bin" "$cli" --help \
        >> "$log_file" 2>&1 || help_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$test_file" \
        "$project/tests/unit/mcts/test_terminal_candidate_portfolio.py" \
        "$project/tests/unit/mcts/test_gpu3_wave_runtime.py" \
        "$project/tests/unit/mcts/test_resumable_search_wave.py" \
        "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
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
        for target in "$module" "$cli" "$test_file" "$doc_file"; do
            relative="${target#"$project/"}"
            [ -f "$backup/$relative" ] && cp -p "$backup/$relative" "$target"
        done
        {
            echo 'STAGE_120F9_STATUS=FAIL'
            echo 'RC=12109'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "HELP_RC=$help_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    {
        echo 'STAGE_120F9_STATUS=PASS'
        echo 'INTERLEAVED_WAVE_TERMINAL_PORTFOLIO_BRIDGE_READY=true'
        echo 'WAVE_MANIFEST_FINGERPRINT_AUDIT_READY=true'
        echo 'TERMINAL_LEDGER_BINDING_READY=true'
        echo 'TREE_SNAPSHOT_AND_FULL_PATH_BINDING_READY=true'
        echo 'EXISTING_ESMFOLD_BOLTZ_PORTFOLIO_CONTRACT_REUSED=true'
        echo 'LEGACY_SEARCH_RUN_NOT_FABRICATED=true'
        echo 'REAL_WAVE_PORTFOLIO_BUILD_PENDING=true'
        echo 'REAL_ESMFOLD_EXECUTION_PENDING=true'
        echo 'NATIVE_TERMINAL_MICROBATCH_BACKUP_PENDING=true'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'NEW_LEARNING_CYCLE_LAUNCHED=false'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "HELP_RC=$help_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "MODULE=$module"
        echo "CLI=$cli"
        echo "TEST_FILE=$test_file"
        echo "DOC=$doc_file"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
