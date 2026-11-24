#!/usr/bin/env bash
# FoldBindRL_next Stage 10R: deterministic simultaneous packing of directional-ready side-chain rotamers.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/68_initialize_simultaneous_sidechain_packing.log"
    local payload="${log_root}/payload.68.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10R_STATUS=FAIL\nRC=681\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 681
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10R_STATUS=FAIL\nRC=682\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 682
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/directional_geometry.py" ]; then
        printf 'STAGE_10R_STATUS=FAIL\nRC=683\nREASON=STAGE_10Q_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 683
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import numpy, pytest; from foldbindrl.rotamer_library.directional_geometry import DIRECTIONAL_GEOMETRY_CONTRACT, INTERACTION_PASS_STATUS' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10R_STATUS=FAIL\nRC=684\nIMPORT_RC=%s\nREASON=SIDECHAIN_PACKING_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 684
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10R_STATUS=FAIL\nRC=685\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 685
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/data" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 685

    cat >"$payload/src/foldbindrl/rotamer_library/simultaneous_packing.py" <<'PY'
"""Deterministic top-K simultaneous packing of explicit directional-ready side chains."""

from __future__ import annotations

import hashlib
import os
import statistics
from collections import Counter, defaultdict
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

import numpy as np

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file

from .directional_geometry import (
    DIRECTIONAL_GEOMETRY_CONTRACT,
    INTERACTION_PASS_STATUS,
)


PACKING_CONTRACT = "simultaneous-sidechain-packing-v1"


class SimultaneousPackingError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class SimultaneousPackingConfig:
    hard_clash_distance_angstrom: float = 1.80
    minimum_packed_positions: int = 2
    maximum_candidates_per_position: int = 12
    solution_limit_per_context: int = 16
    search_node_limit_per_context: int = 500000

    def __post_init__(self) -> None:
        if not np.isfinite(self.hard_clash_distance_angstrom) \
                or self.hard_clash_distance_angstrom <= 0.0:
            raise SimultaneousPackingError("packing clash threshold must be positive")
        if min(
            self.minimum_packed_positions,
            self.maximum_candidates_per_position,
            self.solution_limit_per_context,
            self.search_node_limit_per_context,
        ) < 1:
            raise SimultaneousPackingError("packing limits must be positive")


def _node_id(candidate: Mapping[str, Any]) -> str:
    identity = {
        "context_id": candidate["context_id"],
        "residue_index_zero_based": int(candidate["residue_index_zero_based"]),
        "residue_label": str(candidate["residue_label"]),
        "amino_acid": str(candidate["amino_acid"]),
        "candidate_id": candidate["candidate"]["candidate_id"],
        "coordinate_fingerprint": candidate["expanded_rotamer"]["coordinate_fingerprint"],
    }
    return hashlib.sha256(canonical(identity)).hexdigest()


def _node_score(candidate: Mapping[str, Any]) -> float:
    return (
        float(candidate["directional_evaluation"]["interaction_geometry_score"])
        * float(candidate["candidate"]["probability"])
        * float(candidate["opportunity"])
    )


def _sidechain_coordinates(candidate: Mapping[str, Any]) -> np.ndarray:
    atoms = candidate.get("expanded_rotamer", {}).get("atoms")
    if not isinstance(atoms, list) or not atoms:
        raise SimultaneousPackingError("packing candidate lacks side-chain heavy atoms")
    coordinates = np.asarray([atom["xyz"] for atom in atoms], dtype=np.float64)
    if coordinates.ndim != 2 or coordinates.shape[1] != 3 \
            or not np.all(np.isfinite(coordinates)):
        raise SimultaneousPackingError("packing candidate coordinates are invalid")
    return coordinates


def _pair_geometry(left: Mapping[str, Any], right: Mapping[str, Any], threshold: float):
    first, second = _sidechain_coordinates(left), _sidechain_coordinates(right)
    distances = np.linalg.norm(first[:, None, :] - second[None, :, :], axis=2)
    return float(np.min(distances)), int(np.sum(distances < threshold))


class SimultaneousSidechainPacker:
    def __init__(self, config: SimultaneousPackingConfig | None = None) -> None:
        self.config = config or SimultaneousPackingConfig()

    def pack_context(self, candidates: Sequence[Mapping[str, Any]]) -> dict[str, Any]:
        if not candidates:
            raise SimultaneousPackingError("context contains no directional-ready candidates")
        context_ids = {str(value["context_id"]) for value in candidates}
        if len(context_ids) != 1:
            raise SimultaneousPackingError("packing input mixes multiple contexts")
        groups = defaultdict(list)
        nodes = {}
        for candidate in candidates:
            if candidate["directional_evaluation"]["status"] != INTERACTION_PASS_STATUS:
                raise SimultaneousPackingError("packing input contains a directional failure")
            node_id = _node_id(candidate)
            if node_id in nodes:
                raise SimultaneousPackingError("packing input contains duplicate candidate nodes")
            node = {
                "node_id": node_id,
                "source": candidate,
                "score": _node_score(candidate),
            }
            nodes[node_id] = node
            groups[int(candidate["residue_index_zero_based"])].append(node)
        retained_groups = []
        discarded_by_position_limit = 0
        for position in sorted(groups):
            ordered = sorted(groups[position], key=lambda value: (
                -float(value["score"]),
                str(value["source"]["amino_acid"]),
                value["node_id"],
            ))
            retained = ordered[:self.config.maximum_candidates_per_position]
            discarded_by_position_limit += len(ordered) - len(retained)
            retained_groups.append((position, retained))
        retained_nodes = {
            value["node_id"]: value
            for _, values in retained_groups
            for value in values
        }

        compatibility = {}
        compatible_pair_count = conflict_pair_count = 0
        for left_index, (left_position, left_values) in enumerate(retained_groups):
            for right_position, right_values in retained_groups[left_index + 1:]:
                if left_position == right_position:
                    continue
                for left in left_values:
                    for right in right_values:
                        minimum, clashes = _pair_geometry(
                            left["source"], right["source"],
                            self.config.hard_clash_distance_angstrom,
                        )
                        key = tuple(sorted((left["node_id"], right["node_id"])))
                        compatibility[key] = {
                            "compatible": clashes == 0,
                            "minimum_heavy_atom_distance_angstrom": minimum,
                            "hard_clash_pair_count": clashes,
                        }
                        if clashes:
                            conflict_pair_count += 1
                        else:
                            compatible_pair_count += 1

        solutions = []
        solution_ids = set()
        search_nodes = 0

        def compatible_with_chosen(node_id: str, chosen: Sequence[str]) -> bool:
            return all(
                compatibility[tuple(sorted((node_id, other)))]["compatible"]
                for other in chosen
            )

        def record_solution(chosen: Sequence[str], score: float) -> None:
            if len(chosen) < self.config.minimum_packed_positions:
                return
            ordered_ids = tuple(sorted(chosen))
            fingerprint = hashlib.sha256(canonical(ordered_ids)).hexdigest()
            if fingerprint in solution_ids:
                return
            pair_values = [
                compatibility[tuple(sorted((left, right)))][
                    "minimum_heavy_atom_distance_angstrom"
                ]
                for index, left in enumerate(ordered_ids)
                for right in ordered_ids[index + 1:]
            ]
            solution_ids.add(fingerprint)
            solutions.append({
                "packing_fingerprint": fingerprint,
                "packed_position_count": len(ordered_ids),
                "packing_score": score,
                "minimum_inter_sidechain_distance_angstrom": (
                    min(pair_values) if pair_values else None
                ),
                "candidate_node_ids": list(ordered_ids),
            })
            solutions.sort(key=lambda value: (
                -int(value["packed_position_count"]),
                -float(value["packing_score"]),
                -float(value["minimum_inter_sidechain_distance_angstrom"] or 0.0),
                value["packing_fingerprint"],
            ))
            if len(solutions) > self.config.solution_limit_per_context:
                removed = solutions.pop()
                solution_ids.remove(removed["packing_fingerprint"])

        maximum_remaining_scores = [0.0] * (len(retained_groups) + 1)
        for index in range(len(retained_groups) - 1, -1, -1):
            maximum_remaining_scores[index] = (
                maximum_remaining_scores[index + 1]
                + max((float(value["score"]) for value in retained_groups[index][1]), default=0.0)
            )

        def visit(index: int, chosen: list[str], score: float) -> None:
            nonlocal search_nodes
            search_nodes += 1
            if search_nodes > self.config.search_node_limit_per_context:
                raise SimultaneousPackingError("packing search-node limit exceeded")
            remaining = len(retained_groups) - index
            if len(solutions) >= self.config.solution_limit_per_context:
                worst = solutions[-1]
                maximum_count = len(chosen) + remaining
                if maximum_count < int(worst["packed_position_count"]):
                    return
                if maximum_count == int(worst["packed_position_count"]) \
                        and score + maximum_remaining_scores[index] <= float(worst["packing_score"]):
                    return
            if index == len(retained_groups):
                record_solution(chosen, score)
                return
            _, options = retained_groups[index]
            for node in options:
                if compatible_with_chosen(node["node_id"], chosen):
                    chosen.append(node["node_id"])
                    visit(index + 1, chosen, score + float(node["score"]))
                    chosen.pop()
            visit(index + 1, chosen, score)

        visit(0, [], 0.0)
        node_documents = []
        for node_id, node in sorted(retained_nodes.items()):
            source = node["source"]
            node_documents.append({
                "node_id": node_id,
                "residue_index_zero_based": int(source["residue_index_zero_based"]),
                "residue_label": str(source["residue_label"]),
                "amino_acid": str(source["amino_acid"]),
                "candidate_id": source["candidate"]["candidate_id"],
                "candidate_probability": float(source["candidate"]["probability"]),
                "opportunity": float(source["opportunity"]),
                "directional_geometry_score": float(
                    source["directional_evaluation"]["interaction_geometry_score"]
                ),
                "packing_node_score": float(node["score"]),
                "coordinate_fingerprint": source["expanded_rotamer"]["coordinate_fingerprint"],
                "expanded_rotamer": source["expanded_rotamer"],
                "passed_interactions": source["directional_evaluation"]["passed_interactions"],
            })
        return {
            "context_id": next(iter(context_ids)),
            "source_candidate_count": len(candidates),
            "retained_candidate_count": len(retained_nodes),
            "discarded_by_position_limit": discarded_by_position_limit,
            "position_count": len(retained_groups),
            "evaluated_cross_position_pair_count": len(compatibility),
            "compatible_pair_count": compatible_pair_count,
            "conflict_pair_count": conflict_pair_count,
            "search_node_count": search_nodes,
            "solution_count": len(solutions),
            "best_packing": solutions[0] if solutions else None,
            "solutions": solutions,
            "nodes": node_documents,
        }


class SimultaneousPackingCollectionBuilder:
    def __init__(self, config: SimultaneousPackingConfig | None = None) -> None:
        self.config = config or SimultaneousPackingConfig()

    def build(
        self,
        *,
        directional: Mapping[str, Any],
        directional_sha256: str,
        output_context_limit: int = 32,
    ) -> dict[str, Any]:
        if directional.get("contract") != DIRECTIONAL_GEOMETRY_CONTRACT:
            raise SimultaneousPackingError("unsupported directional geometry contract")
        if directional.get("directional_interaction_geometry_status") != "COMPLETE":
            raise SimultaneousPackingError("directional interaction geometry is incomplete")
        if output_context_limit < 1:
            raise SimultaneousPackingError("output context limit must be positive")
        source_candidates = directional.get("candidates")
        if not isinstance(source_candidates, list) or not source_candidates:
            raise SimultaneousPackingError("directional artifact contains no candidates")
        if len(source_candidates) != int(directional["interaction_ready_candidate_count"]):
            raise SimultaneousPackingError("directional candidate inventory is inconsistent")
        source_contexts = {str(value["context_id"]): value for value in directional["selected"]}
        grouped = defaultdict(list)
        for candidate in source_candidates:
            context_id = str(candidate["context_id"])
            if context_id not in source_contexts:
                raise SimultaneousPackingError("candidate context is outside directional selection")
            grouped[context_id].append(candidate)

        packer = SimultaneousSidechainPacker(self.config)
        results = []
        total_pairs = compatible_pairs = conflict_pairs = total_search_nodes = 0
        for context_id in sorted(source_contexts):
            candidates = grouped.get(context_id, [])
            if not candidates:
                continue
            packed = packer.pack_context(candidates)
            source = source_contexts[context_id]
            packed.update({
                "directional_geometry_rank": int(source["directional_geometry_rank"]),
                "deep_rotamer_rank": int(source["deep_rotamer_rank"]),
                "scaffold_id": source["scaffold_id"],
                "scaffold_static_id": source["scaffold_static_id"],
                "pose_id": source["pose_id"],
                "source_family": source["source_family"],
            })
            results.append(packed)
            total_pairs += int(packed["evaluated_cross_position_pair_count"])
            compatible_pairs += int(packed["compatible_pair_count"])
            conflict_pairs += int(packed["conflict_pair_count"])
            total_search_nodes += int(packed["search_node_count"])
        results.sort(key=lambda value: (
            -int(value["best_packing"]["packed_position_count"] if value["best_packing"] else 0),
            -float(value["best_packing"]["packing_score"] if value["best_packing"] else 0.0),
            int(value["directional_geometry_rank"]),
            value["context_id"],
        ))
        for rank, value in enumerate(results, 1):
            value["packing_rank"] = rank
        packable = [value for value in results if value["best_packing"] is not None]
        selected = packable[:output_context_limit]
        packed_counts = [
            int(value["best_packing"]["packed_position_count"]) for value in selected
        ]
        family_counts = Counter(value["source_family"] for value in selected)
        core = {
            "contract": PACKING_CONTRACT,
            "target_id": directional["target_id"],
            "directional_geometry_sha256": directional_sha256,
            "directional_collection_fingerprint": directional["collection_fingerprint"],
            "interaction_field_sha256": directional["interaction_field_sha256"],
            "receptor_sha256": directional["receptor_sha256"],
            "config": asdict(self.config),
            "source_context_count": len(source_contexts),
            "source_candidate_count": len(source_candidates),
            "evaluated_cross_position_pair_count": total_pairs,
            "compatible_pair_count": compatible_pairs,
            "conflict_pair_count": conflict_pairs,
            "total_search_node_count": total_search_nodes,
            "packable_context_count": len(packable),
            "packable_scaffold_count": len({value["scaffold_id"] for value in packable}),
            "selection": {
                "output_context_limit": output_context_limit,
                "selected_context_count": len(selected),
                "selected_scaffold_count": len({value["scaffold_id"] for value in selected}),
                "selected_source_family_counts": dict(sorted(family_counts.items())),
                "selected_context_ids": [value["context_id"] for value in selected],
                "purpose": "ROTAMER_VERIFIED_MCTS_CONTEXT_UPGRADE",
            },
            "best_packed_position_count_minimum": min(packed_counts) if packed_counts else 0,
            "best_packed_position_count_median": statistics.median(packed_counts) if packed_counts else 0,
            "best_packed_position_count_maximum": max(packed_counts) if packed_counts else 0,
            "contexts": results,
            "selected": selected,
            "score_semantics": "SIMULTANEOUS_STERIC_AND_DIRECTIONAL_GEOMETRY_NOT_AFFINITY",
            "directional_interaction_geometry_status": "COMPLETE",
            "simultaneous_sidechain_packing_status": "COMPLETE",
            "selected_contexts_rotamer_feasibility_ready": bool(selected),
            "production_rotamer_feasibility_ready": bool(selected),
            "mcts_context_upgrade_status": "PENDING",
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        return {
            **core,
            "collection_fingerprint": hashlib.sha256(canonical(core)).hexdigest(),
        }


class SimultaneousPackingStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "simultaneous_sidechain_packings"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != PACKING_CONTRACT:
            raise SimultaneousPackingError("unsupported packing contract")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = self.root / f"{artifact_sha}.json"
        self.root.mkdir(parents=True, exist_ok=True)
        if destination.exists() and destination.read_bytes() != payload:
            raise SimultaneousPackingError("content-addressed packing collision")
        if not destination.exists():
            temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, destination)
        if sha256_file(destination) != artifact_sha:
            raise SimultaneousPackingError("stored packing artifact failed SHA256 roundtrip")
        return destination, artifact_sha
PY

    cat >"$payload/scripts/data/pack_simultaneous_sidechains.py" <<'PY'
#!/usr/bin/env python3
"""Build deterministic simultaneous side-chain packings from directional-ready rotamers."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.rotamer_library.directional_geometry import DIRECTIONAL_GEOMETRY_CONTRACT
from foldbindrl.rotamer_library.simultaneous_packing import (
    SimultaneousPackingCollectionBuilder,
    SimultaneousPackingConfig,
    SimultaneousPackingError,
    SimultaneousPackingStore,
)


def _load(source: Path):
    path = source.resolve()
    if not path.is_file() or sha256_file(path) != path.stem:
        raise SimultaneousPackingError("directional artifact is absent or not content addressed")
    try:
        document = json.loads(path.read_bytes())
    except json.JSONDecodeError as error:
        raise SimultaneousPackingError("directional artifact is not valid JSON") from error
    if document.get("contract") != DIRECTIONAL_GEOMETRY_CONTRACT:
        raise SimultaneousPackingError("unsupported directional artifact contract")
    return path, document


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--directional-artifact", required=True, type=Path)
    parser.add_argument("--hard-clash-distance", default=1.80, type=float)
    parser.add_argument("--minimum-packed-positions", default=2, type=int)
    parser.add_argument("--maximum-candidates-per-position", default=12, type=int)
    parser.add_argument("--solution-limit-per-context", default=16, type=int)
    parser.add_argument("--search-node-limit-per-context", default=500000, type=int)
    parser.add_argument("--output-context-limit", default=32, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        source_path, source = _load(args.directional_artifact)
        config = SimultaneousPackingConfig(
            hard_clash_distance_angstrom=args.hard_clash_distance,
            minimum_packed_positions=args.minimum_packed_positions,
            maximum_candidates_per_position=args.maximum_candidates_per_position,
            solution_limit_per_context=args.solution_limit_per_context,
            search_node_limit_per_context=args.search_node_limit_per_context,
        )
        document = SimultaneousPackingCollectionBuilder(config).build(
            directional=source,
            directional_sha256=source_path.stem,
            output_context_limit=args.output_context_limit,
        )
        stored_path = artifact_sha = None
        roundtrip = False
        if args.write:
            stored_path, artifact_sha = SimultaneousPackingStore(args.project_root).write(document)
            roundtrip = stored_path.read_bytes() == canonical(document)
            if not roundtrip:
                raise SimultaneousPackingError("packing artifact failed semantic roundtrip")
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": document["target_id"],
            "source_context_count": document["source_context_count"],
            "source_candidate_count": document["source_candidate_count"],
            "evaluated_cross_position_pair_count": document[
                "evaluated_cross_position_pair_count"
            ],
            "compatible_pair_count": document["compatible_pair_count"],
            "conflict_pair_count": document["conflict_pair_count"],
            "total_search_node_count": document["total_search_node_count"],
            "packable_context_count": document["packable_context_count"],
            "packable_scaffold_count": document["packable_scaffold_count"],
            "selected_context_count": document["selection"]["selected_context_count"],
            "selected_scaffold_count": document["selection"]["selected_scaffold_count"],
            "selected_source_family_counts": document["selection"][
                "selected_source_family_counts"
            ],
            "best_packed_position_count_minimum": document[
                "best_packed_position_count_minimum"
            ],
            "best_packed_position_count_median": document[
                "best_packed_position_count_median"
            ],
            "best_packed_position_count_maximum": document[
                "best_packed_position_count_maximum"
            ],
            "top_context": document["selected"][0] if document["selected"] else None,
            "score_semantics": document["score_semantics"],
            "simultaneous_sidechain_packing_status": document[
                "simultaneous_sidechain_packing_status"
            ],
            "production_rotamer_feasibility_ready": document[
                "production_rotamer_feasibility_ready"
            ],
            "mcts_context_upgrade_status": document["mcts_context_upgrade_status"],
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
            "written": args.write,
        }, sort_keys=True))
        return 0
    except (SimultaneousPackingError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_simultaneous_packing.py" <<'PY'
from foldbindrl.rotamer_library.simultaneous_packing import (
    SimultaneousPackingConfig,
    SimultaneousSidechainPacker,
)


def _candidate(position, candidate_id, xyz, score=1.0):
    return {
        "context_id": "c" * 64,
        "scaffold_id": "S",
        "pose_id": "p" * 64,
        "residue_index_zero_based": position,
        "residue_label": str(position + 1),
        "amino_acid": "K",
        "opportunity": score,
        "candidate": {"candidate_id": candidate_id * 64, "probability": 1.0},
        "expanded_rotamer": {
            "coordinate_fingerprint": (candidate_id.upper()) * 64,
            "atoms": [{"name": "NZ", "element": "N", "xyz": xyz}],
        },
        "directional_evaluation": {
            "status": "PASS_INTERACTION_GEOMETRY",
            "interaction_geometry_score": 1.0,
            "passed_interactions": [],
        },
    }


def test_packer_selects_nonclashing_candidate_across_two_positions():
    packer = SimultaneousSidechainPacker(
        SimultaneousPackingConfig(minimum_packed_positions=2)
    )
    result = packer.pack_context([
        _candidate(1, "a", [0.0, 0.0, 0.0]),
        _candidate(2, "b", [0.5, 0.0, 0.0], score=2.0),
        _candidate(2, "c", [3.0, 0.0, 0.0], score=1.0),
    ])
    assert result["conflict_pair_count"] == 1
    assert result["compatible_pair_count"] == 1
    assert result["best_packing"]["packed_position_count"] == 2
    selected = set(result["best_packing"]["candidate_node_ids"])
    good = next(value["node_id"] for value in result["nodes"] if value["candidate_id"] == "c" * 64)
    assert good in selected
PY

    cat >"$payload/docs/architecture/simultaneous_sidechain_packing.md" <<'MD'
# Simultaneous Side-chain Packing

Stage 10R converts independently directional-ready rotamers into a context-local compatibility graph. Nodes are explicit
rotamer coordinates at one scaffold position. Edges connect candidates from different positions only when every
side-chain-heavy-atom pair remains at or above the unchanged 1.80 Å hard-clash threshold. Candidates at the same position
are mutually exclusive by construction.

A deterministic bounded branch-and-bound search maximizes the number of simultaneously occupied interface positions,
then the probability/opportunity/directional-geometry score, and retains Top-K packing alternatives. The artifact includes
the selected node coordinates and passed target interactions so later context and seed stages can consume verified
multi-position choices.

Successful packing completes the explicit rotamer-feasibility gate for the selected scaffold-pose contexts. It is still a
steric and directional geometry result rather than affinity. Production MCTS remains disabled until the generalized
contexts, legal masks and seed roots are rebuilt against this packing artifact and the production terminal evaluator is
connected.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10R_STATUS=FAIL\nRC=686\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 686
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10R_STATUS=FAIL\nRC=687\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 687
    fi
    chmod 750 "$project/scripts/data/pack_simultaneous_sidechains.py" \
        >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" \
        "$project/tests/unit/input" "$project/tests/unit/scaffold_library" \
        "$project/tests/unit/topology" "$project/tests/unit/interaction_field" \
        "$project/tests/unit/pose" "$project/tests/unit/prior" \
        "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" \
        "$project/tests/unit/terminal" "$project/tests/unit/workers" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10R_STATUS=FAIL\nRC=688\nTEST_RC=%s\nREASON=SIDECHAIN_PACKING_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 688
    fi
    printf 'STAGE_10R_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nPAIRWISE_SIDECHAIN_COMPATIBILITY_READY=true\nDETERMINISTIC_TOPK_PACKING_READY=true\nMULTI_POSITION_ROTAMER_GATE_READY=true\nUNCHANGED_HARD_CLASH_THRESHOLD_A1_80=true\nPACKING_EXECUTION_PENDING=true\nMCTS_CONTEXT_UPGRADE_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
