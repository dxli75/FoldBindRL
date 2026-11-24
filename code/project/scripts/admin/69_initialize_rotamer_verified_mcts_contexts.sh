#!/usr/bin/env bash
# FoldBindRL_next Stage 10S: immutable rotamer-verified MCTS contexts with dynamic packing constraints.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/69_initialize_rotamer_verified_mcts_contexts.log"
    local payload="${log_root}/payload.69.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10S_STATUS=FAIL\nRC=691\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 691
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10S_STATUS=FAIL\nRC=692\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 692
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/simultaneous_packing.py" ] || \
       [ ! -f "$project/src/foldbindrl/context/generalized_multi_scaffold.py" ]; then
        printf 'STAGE_10S_STATUS=FAIL\nRC=693\nREASON=STAGE_10R_OR_GENERALIZED_CONTEXT_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 693
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.context.generalized_multi_scaffold import load_content_addressed; from foldbindrl.rotamer_library.simultaneous_packing import PACKING_CONTRACT' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10S_STATUS=FAIL\nRC=694\nIMPORT_RC=%s\nREASON=ROTAMER_VERIFIED_CONTEXT_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 694
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10S_STATUS=FAIL\nRC=695\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 695
    fi
    mkdir -p "$payload/src/foldbindrl/context" "$payload/scripts/data" \
        "$payload/tests/unit/context" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 695

    cat >"$payload/src/foldbindrl/context/rotamer_verified.py" <<'PY'
"""Immutable rotamer-verified contexts and dynamic viable-packing state transitions."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from .generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.rotamer_library.simultaneous_packing import PACKING_CONTRACT


SOURCE_CONTEXT_CONTRACT = "generalized-multi-scaffold-pose-context-collection-v1"
VERIFIED_CONTEXT_CONTRACT = "rotamer-verified-mcts-context-collection-v1"


class RotamerVerifiedContextError(ValueError):
    pass


def _fingerprint(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def load_packing_artifact(source: str | Path) -> tuple[Path, Mapping[str, Any]]:
    path = Path(source).resolve()
    if not path.is_file() or sha256_file(path) != path.stem:
        raise RotamerVerifiedContextError("packing artifact is absent or not content addressed")
    try:
        document = json.loads(path.read_bytes())
    except json.JSONDecodeError as error:
        raise RotamerVerifiedContextError("packing artifact is not valid JSON") from error
    if document.get("contract") != PACKING_CONTRACT:
        raise RotamerVerifiedContextError("unsupported packing artifact contract")
    if document.get("simultaneous_sidechain_packing_status") != "COMPLETE" \
            or document.get("production_rotamer_feasibility_ready") is not True:
        raise RotamerVerifiedContextError("packing artifact has not passed the rotamer gate")
    return path, document


@dataclass(frozen=True, slots=True)
class ViablePackingState:
    context_id: str
    viable_packing_fingerprints: tuple[str, ...]
    rotamer_assignments: tuple[tuple[int, str], ...]


class PackingConstraintTransition:
    """Filter packing alternatives after every MCTS substitution.

    The static Lx20 union mask is only a broad upper bound. A substitution is dynamically legal only when at least one
    currently viable simultaneous packing contains the requested position/amino-acid assignment.
    """

    @staticmethod
    def _alternatives(context: Mapping[str, Any]) -> dict[str, Mapping[str, Any]]:
        alternatives = context.get("packing_alternatives")
        if not isinstance(alternatives, list) or not alternatives:
            raise RotamerVerifiedContextError("verified context contains no packing alternatives")
        result = {str(value["packing_fingerprint"]): value for value in alternatives}
        if len(result) != len(alternatives):
            raise RotamerVerifiedContextError("packing alternatives contain duplicate fingerprints")
        return result

    def initial_state(
        self, context: Mapping[str, Any], sequence: str | None = None,
    ) -> ViablePackingState:
        alternatives = self._alternatives(context)
        viable = []
        if sequence is not None and len(sequence) != int(context["sequence_length"]):
            raise RotamerVerifiedContextError("initial sequence length differs from verified context")
        for fingerprint, alternative in alternatives.items():
            assignments = alternative["assignments"]
            if sequence is None or all(
                sequence[int(value["residue_index_zero_based"])] == str(value["amino_acid"])
                for value in assignments
            ):
                viable.append(fingerprint)
        if not viable:
            raise RotamerVerifiedContextError("initial sequence is unsupported by every packing alternative")
        return ViablePackingState(
            str(context["context_id"]), tuple(sorted(viable)), tuple(),
        )

    def legal_amino_acids(
        self, context: Mapping[str, Any], state: ViablePackingState, position: int,
    ) -> tuple[str, ...]:
        if state.context_id != str(context["context_id"]):
            raise RotamerVerifiedContextError("packing state/context identity mismatch")
        alternatives = self._alternatives(context)
        amino_acids = set()
        for fingerprint in state.viable_packing_fingerprints:
            alternative = alternatives.get(fingerprint)
            if alternative is None:
                raise RotamerVerifiedContextError("packing state refers to an unknown alternative")
            for assignment in alternative["assignments"]:
                if int(assignment["residue_index_zero_based"]) == position:
                    amino_acids.add(str(assignment["amino_acid"]))
        return tuple(sorted(amino_acids))

    def transition(
        self, context: Mapping[str, Any], state: ViablePackingState,
        position: int, amino_acid: str,
    ) -> ViablePackingState:
        if amino_acid not in self.legal_amino_acids(context, state, position):
            raise RotamerVerifiedContextError("substitution is unsupported by viable packings")
        alternatives = self._alternatives(context)
        viable = []
        for fingerprint in state.viable_packing_fingerprints:
            assignments = alternatives[fingerprint]["assignments"]
            if any(
                int(value["residue_index_zero_based"]) == position
                and str(value["amino_acid"]) == amino_acid
                for value in assignments
            ):
                viable.append(fingerprint)
        assignment_map = dict(state.rotamer_assignments)
        assignment_map[position] = amino_acid
        return ViablePackingState(
            state.context_id,
            tuple(sorted(viable)),
            tuple(sorted(assignment_map.items())),
        )


class RotamerVerifiedContextBuilder:
    def build(
        self,
        *,
        source_contexts: Mapping[str, Any],
        source_context_sha256: str,
        packing: Mapping[str, Any],
        packing_sha256: str,
    ) -> dict[str, Any]:
        if source_contexts.get("contract") != SOURCE_CONTEXT_CONTRACT:
            raise RotamerVerifiedContextError("unsupported generalized context contract")
        if packing.get("contract") != PACKING_CONTRACT:
            raise RotamerVerifiedContextError("unsupported packing contract")
        if source_contexts.get("target_id") != packing.get("target_id"):
            raise RotamerVerifiedContextError("target differs between contexts and packing")
        if source_contexts.get("receptor_sha256") != packing.get("receptor_sha256"):
            raise RotamerVerifiedContextError("receptor differs between contexts and packing")
        context_by_id = {
            str(value["context_id"]): value for value in source_contexts.get("contexts", [])
        }
        static_by_id = {
            str(value["scaffold_static_id"]): value
            for value in source_contexts.get("scaffolds", [])
        }
        selected = packing.get("selected")
        if not isinstance(selected, list) or not selected:
            raise RotamerVerifiedContextError("packing selected no contexts")
        verified = []
        total_actions = total_alternatives = 0
        for packed_context in selected:
            source_id = str(packed_context["context_id"])
            source = context_by_id.get(source_id)
            if source is None:
                raise RotamerVerifiedContextError("packing context is absent from generalized contexts")
            static = static_by_id.get(str(source["scaffold_static_id"]))
            if static is None:
                raise RotamerVerifiedContextError("packing context static scaffold is absent")
            if str(packed_context["scaffold_static_id"]) != str(static["scaffold_static_id"]):
                raise RotamerVerifiedContextError("packing/static scaffold identity mismatch")
            length = int(static["length"])
            order = str(static["amino_acid_order"])
            if order != "ACDEFGHIKLMNPQRSTVWY":
                raise RotamerVerifiedContextError("amino-acid order differs from frozen L20")
            topology_mask = static["legal_action_mask"]
            opportunity = source["interaction_opportunity"]
            labels = source["residue_labels"]
            if len(topology_mask) != length or len(opportunity) != length or len(labels) != length:
                raise RotamerVerifiedContextError("source Lx20 dimensions are inconsistent")
            if any(len(row) != 20 for row in topology_mask) \
                    or any(len(row) != 20 for row in opportunity):
                raise RotamerVerifiedContextError("source action/opportunity rows are not width 20")
            nodes = {str(value["node_id"]): value for value in packed_context["nodes"]}
            if len(nodes) != len(packed_context["nodes"]):
                raise RotamerVerifiedContextError("packing node identity is duplicated")
            mask = [[False] * 20 for _ in range(length)]
            alternatives = []
            assignment_signatures = set()
            for solution in packed_context["solutions"]:
                assignments = []
                observed_positions = set()
                for node_id in solution["candidate_node_ids"]:
                    node = nodes.get(str(node_id))
                    if node is None:
                        raise RotamerVerifiedContextError("packing solution refers to an unknown node")
                    position = int(node["residue_index_zero_based"])
                    amino_acid = str(node["amino_acid"])
                    if position < 0 or position >= length:
                        raise RotamerVerifiedContextError("packing assignment position is out of range")
                    if position in observed_positions:
                        raise RotamerVerifiedContextError("packing solution assigns one position twice")
                    observed_positions.add(position)
                    aa_index = order.index(amino_acid)
                    if not bool(topology_mask[position][aa_index]):
                        raise RotamerVerifiedContextError("packing assignment violates topology mask")
                    if float(opportunity[position][aa_index]) <= 0.0:
                        raise RotamerVerifiedContextError("packing assignment lacks target opportunity")
                    mask[position][aa_index] = True
                    assignments.append({
                        "residue_index_zero_based": position,
                        "residue_label": str(labels[position]),
                        "amino_acid": amino_acid,
                        "node_id": str(node_id),
                        "candidate_id": node["candidate_id"],
                        "coordinate_fingerprint": node["coordinate_fingerprint"],
                    })
                assignments.sort(key=lambda value: (
                    int(value["residue_index_zero_based"]), value["node_id"]
                ))
                if len(assignments) != int(solution["packed_position_count"]):
                    raise RotamerVerifiedContextError("packing solution position count is inconsistent")
                signature = tuple(
                    (int(value["residue_index_zero_based"]), str(value["amino_acid"]))
                    for value in assignments
                )
                assignment_signatures.add(signature)
                alternatives.append({
                    "packing_fingerprint": solution["packing_fingerprint"],
                    "packed_position_count": solution["packed_position_count"],
                    "packing_score": solution["packing_score"],
                    "minimum_inter_sidechain_distance_angstrom": solution[
                        "minimum_inter_sidechain_distance_angstrom"
                    ],
                    "assignment_signature": [list(value) for value in signature],
                    "assignments": assignments,
                })
            alternatives.sort(key=lambda value: (
                -int(value["packed_position_count"]),
                -float(value["packing_score"]),
                value["packing_fingerprint"],
            ))
            action_count = sum(sum(bool(value) for value in row) for row in mask)
            if action_count < 2 or not alternatives:
                raise RotamerVerifiedContextError("verified context lacks multi-position actions")
            identity = {
                "contract": "rotamer-verified-mcts-context-v1",
                "source_context_id": source_id,
                "packing_artifact_sha256": packing_sha256,
                "packing_fingerprints": [
                    value["packing_fingerprint"] for value in alternatives
                ],
            }
            verified_id = _fingerprint(identity)
            verified.append({
                "context_id": verified_id,
                "source_context_id": source_id,
                "scaffold_static_id": source["scaffold_static_id"],
                "scaffold_id": source["scaffold_id"],
                "pose_id": source["pose_id"],
                "packing_rank": int(packed_context["packing_rank"]),
                "global_refine_rank": int(source["global_refine_rank"]),
                "source_family": packed_context["source_family"],
                "sequence_length": length,
                "amino_acid_order": order,
                "parent_sequence": static["sequence"],
                "rotamer_verified_action_mask": mask,
                "rotamer_verified_action_mask_fingerprint": _fingerprint(mask),
                "rotamer_verified_action_count": action_count,
                "rotamer_verified_position_count": sum(any(row) for row in mask),
                "packing_alternative_count": len(alternatives),
                "unique_amino_acid_assignment_count": len(assignment_signatures),
                "packing_alternatives": alternatives,
                "rotamer_feasibility_status": "VERIFIED_SIMULTANEOUS_PACKING",
                "production_rotamer_feasibility_ready": True,
            })
            total_actions += action_count
            total_alternatives += len(alternatives)
        verified.sort(key=lambda value: (int(value["packing_rank"]), value["context_id"]))
        if len({value["context_id"] for value in verified}) != len(verified):
            raise RotamerVerifiedContextError("verified context identity collision")
        core = {
            "contract": VERIFIED_CONTEXT_CONTRACT,
            "target_id": source_contexts["target_id"],
            "receptor_sha256": source_contexts["receptor_sha256"],
            "source_context_artifact_sha256": source_context_sha256,
            "source_context_collection_fingerprint": source_contexts["collection_fingerprint"],
            "packing_artifact_sha256": packing_sha256,
            "packing_collection_fingerprint": packing["collection_fingerprint"],
            "context_count": len(verified),
            "scaffold_count": len({value["scaffold_id"] for value in verified}),
            "total_rotamer_verified_action_count": total_actions,
            "total_packing_alternative_count": total_alternatives,
            "storage_contract": {
                "source_static_context_referenced_not_duplicated": True,
                "source_pose_context_referenced_not_duplicated": True,
                "mcts_state_reference_field": "context_id",
                "static_union_mask_is_not_sufficient_for_dynamic_legality": True,
            },
            "packing_state_transition_contract": {
                "dynamic_fields": [
                    "viable_packing_fingerprints", "rotamer_assignments",
                ],
                "initial_viable_set": "SEQUENCE_COMPATIBLE_PACKING_ALTERNATIVES",
                "transition": "FILTER_BY_POSITION_AMINO_ACID_ASSIGNMENT",
                "empty_viable_set_is_illegal": True,
            },
            "contexts": verified,
            "eligibility": {
                "rotamer_provider_readiness": "READY_BBDEP2010_EXPLICIT_COORDINATES",
                "rotamer_feasibility_status": "VERIFIED_SIMULTANEOUS_PACKING",
                "production_rotamer_feasibility_ready": True,
                "mcts_static_context_ready": True,
                "mcts_seed_root_upgrade_status": "PENDING",
                "policy_value_packing_feature_status": "PENDING",
                "production_terminal_evaluator_status": "PENDING",
                "production_mcts_eligible": False,
                "production_rl_training_eligible": False,
            },
            "mcts_context_upgrade_status": "COMPLETE",
        }
        return {
            **core,
            "collection_fingerprint": _fingerprint(core),
        }


class RotamerVerifiedContextStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "rotamer_verified_contexts"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != VERIFIED_CONTEXT_CONTRACT:
            raise RotamerVerifiedContextError("unsupported verified context contract")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = self.root / f"{artifact_sha}.json"
        self.root.mkdir(parents=True, exist_ok=True)
        if destination.exists() and destination.read_bytes() != payload:
            raise RotamerVerifiedContextError("content-addressed verified-context collision")
        if not destination.exists():
            temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, destination)
        if sha256_file(destination) != artifact_sha:
            raise RotamerVerifiedContextError("stored verified contexts failed SHA256 roundtrip")
        return destination, artifact_sha
PY

    cat >"$payload/scripts/data/cache_rotamer_verified_mcts_contexts.py" <<'PY'
#!/usr/bin/env python3
"""Create immutable rotamer-verified MCTS contexts from simultaneous packings."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed
from foldbindrl.context.rotamer_verified import (
    RotamerVerifiedContextBuilder,
    RotamerVerifiedContextError,
    RotamerVerifiedContextStore,
    SOURCE_CONTEXT_CONTRACT,
    load_packing_artifact,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--packing-artifact", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        context_path, contexts = load_content_addressed(
            args.context_artifact, SOURCE_CONTEXT_CONTRACT
        )
        packing_path, packing = load_packing_artifact(args.packing_artifact)
        document = RotamerVerifiedContextBuilder().build(
            source_contexts=contexts,
            source_context_sha256=context_path.stem,
            packing=packing,
            packing_sha256=packing_path.stem,
        )
        stored_path = artifact_sha = None
        roundtrip = False
        if args.write:
            stored_path, artifact_sha = RotamerVerifiedContextStore(args.project_root).write(
                document
            )
            roundtrip = stored_path.read_bytes() == canonical(document)
            if not roundtrip:
                raise RotamerVerifiedContextError("verified context failed semantic roundtrip")
        action_counts = [value["rotamer_verified_action_count"] for value in document["contexts"]]
        position_counts = [value["rotamer_verified_position_count"] for value in document["contexts"]]
        alternative_counts = [value["packing_alternative_count"] for value in document["contexts"]]
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": document["target_id"],
            "context_count": document["context_count"],
            "scaffold_count": document["scaffold_count"],
            "total_rotamer_verified_action_count": document[
                "total_rotamer_verified_action_count"
            ],
            "rotamer_verified_action_count_minimum": min(action_counts),
            "rotamer_verified_action_count_median": statistics.median(action_counts),
            "rotamer_verified_action_count_maximum": max(action_counts),
            "rotamer_verified_position_count_minimum": min(position_counts),
            "rotamer_verified_position_count_median": statistics.median(position_counts),
            "rotamer_verified_position_count_maximum": max(position_counts),
            "total_packing_alternative_count": document["total_packing_alternative_count"],
            "packing_alternative_count_minimum": min(alternative_counts),
            "packing_alternative_count_median": statistics.median(alternative_counts),
            "packing_alternative_count_maximum": max(alternative_counts),
            "rotamer_provider_readiness": document["eligibility"][
                "rotamer_provider_readiness"
            ],
            "rotamer_feasibility_status": document["eligibility"][
                "rotamer_feasibility_status"
            ],
            "mcts_static_context_ready": document["eligibility"][
                "mcts_static_context_ready"
            ],
            "mcts_seed_root_upgrade_status": document["eligibility"][
                "mcts_seed_root_upgrade_status"
            ],
            "mcts_context_upgrade_status": document["mcts_context_upgrade_status"],
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
            "written": args.write,
        }, sort_keys=True))
        return 0
    except (RotamerVerifiedContextError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/context/test_rotamer_verified_context.py" <<'PY'
from foldbindrl.context.rotamer_verified import PackingConstraintTransition


def _context():
    return {
        "context_id": "verified",
        "sequence_length": 3,
        "packing_alternatives": [
            {
                "packing_fingerprint": "one",
                "assignments": [
                    {"residue_index_zero_based": 0, "amino_acid": "A"},
                    {"residue_index_zero_based": 1, "amino_acid": "R"},
                ],
            },
            {
                "packing_fingerprint": "two",
                "assignments": [
                    {"residue_index_zero_based": 0, "amino_acid": "K"},
                    {"residue_index_zero_based": 1, "amino_acid": "E"},
                ],
            },
        ],
    }


def test_dynamic_packing_state_prevents_cross_solution_amino_acid_mix():
    transition = PackingConstraintTransition()
    initial = transition.initial_state(_context())
    assert transition.legal_amino_acids(_context(), initial, 0) == ("A", "K")
    after_a = transition.transition(_context(), initial, 0, "A")
    assert after_a.viable_packing_fingerprints == ("one",)
    assert transition.legal_amino_acids(_context(), after_a, 1) == ("R",)


def test_sequence_bound_initial_state_keeps_only_compatible_packing():
    transition = PackingConstraintTransition()
    state = transition.initial_state(_context(), "ARA")
    assert state.viable_packing_fingerprints == ("one",)
PY

    cat >"$payload/docs/architecture/rotamer_verified_mcts_contexts.md" <<'MD'
# Rotamer-verified MCTS Contexts

Stage 10S creates an immutable derived context collection rather than mutating the original 512 generalized contexts.
Each verified context references its original static scaffold and pose context, and adds the simultaneous packing
alternatives, explicit rotamer assignments, a conservative Lx20 union mask, and a new content-addressed context identity.

The union mask alone cannot encode pairwise and higher-order rotamer compatibility. MCTS therefore carries
`viable_packing_fingerprints` and `rotamer_assignments` as dynamic fields. An action is legal only when at least one
currently viable packing contains that position/amino-acid assignment; applying the action filters the viable set. An
empty viable set is forbidden. This prevents amino acids from unrelated packing alternatives from being mixed into an
unverified sequence.

The static context upgrade completes real BBDep rotamer feasibility for eleven scaffold-pose contexts. Production MCTS
remains gated until packing-bound seed roots and policy/value packing features are regenerated and the native terminal
evaluation route is ready.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10S_STATUS=FAIL\nRC=696\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 696
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10S_STATUS=FAIL\nRC=697\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 697
    fi
    chmod 750 "$project/scripts/data/cache_rotamer_verified_mcts_contexts.py" \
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
        printf 'STAGE_10S_STATUS=FAIL\nRC=698\nTEST_RC=%s\nREASON=VERIFIED_CONTEXT_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 698
    fi
    printf 'STAGE_10S_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nROTAMER_VERIFIED_CONTEXT_CONTRACT_READY=true\nDYNAMIC_VIABLE_PACKING_STATE_READY=true\nPACKING_CONDITIONAL_ACTION_MASK_READY=true\nIMMUTABLE_SOURCE_CONTEXT_PRESERVED=true\nVERIFIED_CONTEXT_EXECUTION_PENDING=true\nMCTS_SEED_ROOT_UPGRADE_PENDING=true\nPOLICY_VALUE_PACKING_FEATURES_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
