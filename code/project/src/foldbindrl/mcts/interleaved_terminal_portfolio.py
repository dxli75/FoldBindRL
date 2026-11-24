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
