#!/usr/bin/env bash
# FoldBindRL_next Stage 10T: packing-bound seed roots and terminal packing-consistency gate.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/70_initialize_packing_bound_seed_roots.log"
    local payload="${log_root}/payload.70.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10T_STATUS=FAIL\nRC=701\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 701
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10T_STATUS=FAIL\nRC=702\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 702
    fi
    if [ ! -f "$project/src/foldbindrl/context/rotamer_verified.py" ]; then
        printf 'STAGE_10T_STATUS=FAIL\nRC=703\nREASON=STAGE_10S_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 703
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.context.rotamer_verified import PackingConstraintTransition, VERIFIED_CONTEXT_CONTRACT' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10T_STATUS=FAIL\nRC=704\nIMPORT_RC=%s\nREASON=PACKING_SEED_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 704
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10T_STATUS=FAIL\nRC=705\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 705
    fi
    mkdir -p "$payload/src/foldbindrl/seed" "$payload/scripts/data" \
        "$payload/tests/unit/seed" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 705

    cat >"$payload/src/foldbindrl/seed/packing_bound.py" <<'PY'
"""Packing-bound MCTS seed roots and terminal sequence/packing consistency."""

from __future__ import annotations

import hashlib
import os
from collections import Counter, defaultdict
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.context.rotamer_verified import (
    PackingConstraintTransition,
    VERIFIED_CONTEXT_CONTRACT,
)


PACKING_SEED_CONTRACT = "packing-bound-mcts-seed-root-collection-v1"


class PackingBoundSeedError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class PackingBoundSeedConfig:
    initial_mcts_mutation_budget: int = 12
    maximum_roots_per_context: int = 32

    def __post_init__(self) -> None:
        if self.initial_mcts_mutation_budget < 1 or self.maximum_roots_per_context < 1:
            raise PackingBoundSeedError("packing-bound seed limits must be positive")


def _identity(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def compatible_packing_fingerprints(
    context: Mapping[str, Any], sequence: str,
) -> tuple[str, ...]:
    if len(sequence) != int(context["sequence_length"]):
        raise PackingBoundSeedError("sequence length differs from verified context")
    result = []
    for alternative in context["packing_alternatives"]:
        if all(
            sequence[int(value["residue_index_zero_based"])] == str(value["amino_acid"])
            for value in alternative["assignments"]
        ):
            result.append(str(alternative["packing_fingerprint"]))
    return tuple(sorted(result))


class PackingTerminalConsistencyGate:
    gate_id = "packing-terminal-sequence-consistency-v1"

    def evaluate(self, context: Mapping[str, Any], sequence: str) -> dict[str, Any]:
        compatible = compatible_packing_fingerprints(context, sequence)
        core = {
            "gate_id": self.gate_id,
            "context_id": context["context_id"],
            "sequence": sequence,
            "compatible_packing_fingerprints": list(compatible),
            "compatible_packing_count": len(compatible),
            "status": "PASS" if compatible else "FAIL_NO_SEQUENCE_COMPATIBLE_PACKING",
            "terminal_packing_consistency_ready": bool(compatible),
        }
        return {**core, "gate_fingerprint": _identity(core)}


class PackingBoundSeedRootBuilder:
    def __init__(self, config: PackingBoundSeedConfig | None = None) -> None:
        self.config = config or PackingBoundSeedConfig()

    def build(
        self,
        *,
        verified_contexts: Mapping[str, Any],
        verified_context_sha256: str,
    ) -> dict[str, Any]:
        if verified_contexts.get("contract") != VERIFIED_CONTEXT_CONTRACT:
            raise PackingBoundSeedError("unsupported verified-context contract")
        eligibility = verified_contexts.get("eligibility", {})
        if eligibility.get("production_rotamer_feasibility_ready") is not True \
                or eligibility.get("mcts_static_context_ready") is not True:
            raise PackingBoundSeedError("verified contexts have not passed the rotamer/static gate")
        contexts = verified_contexts.get("contexts")
        if not isinstance(contexts, list) or not contexts:
            raise PackingBoundSeedError("verified context collection is empty")
        transition = PackingConstraintTransition()
        terminal_gate = PackingTerminalConsistencyGate()
        roots = []
        roots_per_context = Counter()
        assignment_counts = []
        for context in contexts:
            parent = str(context["parent_sequence"])
            alternatives = context["packing_alternatives"]
            grouped = defaultdict(list)
            for alternative in alternatives:
                sequence_values = list(parent)
                assignments = []
                observed_positions = set()
                for value in alternative["assignments"]:
                    position = int(value["residue_index_zero_based"])
                    amino_acid = str(value["amino_acid"])
                    if position in observed_positions:
                        raise PackingBoundSeedError("packing alternative assigns one position twice")
                    observed_positions.add(position)
                    sequence_values[position] = amino_acid
                    assignments.append((position, amino_acid))
                sequence = "".join(sequence_values)
                grouped[sequence].append(alternative)
            ranked_sequences = sorted(grouped, key=lambda sequence: (
                -max(float(value["packing_score"]) for value in grouped[sequence]),
                -max(int(value["packed_position_count"]) for value in grouped[sequence]),
                sequence,
            ))[:self.config.maximum_roots_per_context]
            if not ranked_sequences:
                raise PackingBoundSeedError("verified context produced no packing-bound sequence")
            for sequence in ranked_sequences:
                supporting = grouped[sequence]
                compatible = compatible_packing_fingerprints(context, sequence)
                expected = tuple(sorted(
                    str(value["packing_fingerprint"]) for value in supporting
                ))
                if compatible != expected:
                    raise PackingBoundSeedError(
                        "sequence-compatible packing inventory differs from assignment grouping"
                    )
                bound_state = transition.initial_state(context, sequence)
                if bound_state.viable_packing_fingerprints != compatible:
                    raise PackingBoundSeedError("sequence-bound initial packing state mismatch")
                uncommitted_state = transition.initial_state(context, None)
                gate = terminal_gate.evaluate(context, sequence)
                if gate["status"] != "PASS":
                    raise PackingBoundSeedError("packing-derived seed failed terminal packing gate")
                primary = sorted(supporting, key=lambda value: (
                    -int(value["packed_position_count"]),
                    -float(value["packing_score"]),
                    str(value["packing_fingerprint"]),
                ))[0]
                assignments = tuple(sorted(
                    (
                        int(value["residue_index_zero_based"]),
                        str(value["amino_acid"]),
                    )
                    for value in primary["assignments"]
                ))
                mutations = tuple(
                    position for position, amino_acid in enumerate(sequence)
                    if parent[position] != amino_acid
                )
                root_identity = {
                    "contract": "packing-bound-mcts-root-v1",
                    "verified_context_artifact_sha256": verified_context_sha256,
                    "context_id": context["context_id"],
                    "sequence": sequence,
                    "compatible_packing_fingerprints": list(compatible),
                }
                root_id = _identity(root_identity)
                roots.append({
                    "root_id": root_id,
                    "seed_id": root_id,
                    "context_id": context["context_id"],
                    "source_context_id": context["source_context_id"],
                    "scaffold_static_id": context["scaffold_static_id"],
                    "scaffold_id": context["scaffold_id"],
                    "pose_id": context["pose_id"],
                    "packing_rank": context["packing_rank"],
                    "parent_sequence": parent,
                    "sequence": sequence,
                    "seed_mutation_positions_zero_based": list(mutations),
                    "seed_mutation_count": len(mutations),
                    "packing_assignment_count": len(assignments),
                    "packing_assignments": [list(value) for value in assignments],
                    "compatible_packing_fingerprints": list(compatible),
                    "compatible_packing_count": len(compatible),
                    "best_supporting_packing_score": max(
                        float(value["packing_score"]) for value in supporting
                    ),
                    "maximum_supported_packed_position_count": max(
                        int(value["packed_position_count"]) for value in supporting
                    ),
                    "terminal_packing_gate": gate,
                    "initial_mcts_state": {
                        "context_id": context["context_id"],
                        "sequence": sequence,
                        "mutation_history": [],
                        "remaining_budget": self.config.initial_mcts_mutation_budget,
                        "viable_packing_fingerprints": list(
                            uncommitted_state.viable_packing_fingerprints
                        ),
                        "rotamer_assignments": [],
                    },
                    "initial_state_semantics": (
                        "PACKING_SEED_SEQUENCE_WITH_UNCOMMITTED_SEARCH_ALTERNATIVES"
                    ),
                    "terminal_sequence_must_match_packing": True,
                    "rotamer_feasibility_status": "VERIFIED_SIMULTANEOUS_PACKING",
                    "production_rotamer_feasibility_ready": True,
                    "production_mcts_eligible": False,
                    "rl_experience_eligible": False,
                })
                assignment_counts.append(len(assignments))
                roots_per_context[str(context["context_id"])] += 1
        roots.sort(key=lambda value: (
            int(value["packing_rank"]), -int(value["packing_assignment_count"]),
            -float(value["best_supporting_packing_score"]), value["root_id"],
        ))
        if len({value["root_id"] for value in roots}) != len(roots):
            raise PackingBoundSeedError("packing-bound root identity collision")
        expected_contexts = {str(value["context_id"]) for value in contexts}
        if set(roots_per_context) != expected_contexts:
            raise PackingBoundSeedError("one or more verified contexts received no seed root")
        core = {
            "contract": PACKING_SEED_CONTRACT,
            "target_id": verified_contexts["target_id"],
            "verified_context_artifact_sha256": verified_context_sha256,
            "verified_context_collection_fingerprint": verified_contexts[
                "collection_fingerprint"
            ],
            "config": asdict(self.config),
            "context_count": len(contexts),
            "scaffold_count": len({value["scaffold_id"] for value in contexts}),
            "root_count": len(roots),
            "unique_sequence_count": len({value["sequence"] for value in roots}),
            "roots_per_context": dict(sorted(roots_per_context.items())),
            "packing_assignment_count_minimum": min(assignment_counts),
            "packing_assignment_count_maximum": max(assignment_counts),
            "mcts_root_contract": {
                "dynamic_fields": [
                    "context_id", "sequence", "mutation_history", "remaining_budget",
                    "viable_packing_fingerprints", "rotamer_assignments",
                ],
                "static_context_embedded": False,
                "fixed_backbone": True,
                "fixed_length": True,
                "fixed_topology": True,
                "substitution_only": True,
                "terminal_sequence_must_match_packing": True,
            },
            "roots": roots,
            "rotamer_feasibility_status": "VERIFIED_SIMULTANEOUS_PACKING",
            "mcts_seed_root_upgrade_status": "COMPLETE",
            "packing_terminal_consistency_gate_ready": True,
            "policy_value_packing_feature_status": "PENDING",
            "production_terminal_evaluator_status": "PENDING",
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "rl_experience_eligible": False,
        }
        return {**core, "collection_fingerprint": _identity(core)}


class PackingBoundSeedRootStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "packing_bound_seed_roots"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != PACKING_SEED_CONTRACT:
            raise PackingBoundSeedError("unsupported packing-bound seed contract")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = self.root / f"{artifact_sha}.json"
        self.root.mkdir(parents=True, exist_ok=True)
        if destination.exists() and destination.read_bytes() != payload:
            raise PackingBoundSeedError("content-addressed packing-seed collision")
        if not destination.exists():
            temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, destination)
        if sha256_file(destination) != artifact_sha:
            raise PackingBoundSeedError("stored packing seeds failed SHA256 roundtrip")
        return destination, artifact_sha
PY

    cat >"$payload/scripts/data/cache_packing_bound_seed_roots.py" <<'PY'
#!/usr/bin/env python3
"""Generate packing-bound seed roots for rotamer-verified MCTS contexts."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed
from foldbindrl.context.rotamer_verified import VERIFIED_CONTEXT_CONTRACT
from foldbindrl.seed.packing_bound import (
    PackingBoundSeedConfig,
    PackingBoundSeedError,
    PackingBoundSeedRootBuilder,
    PackingBoundSeedRootStore,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--mcts-mutation-budget", default=12, type=int)
    parser.add_argument("--maximum-roots-per-context", default=32, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        context_path, contexts = load_content_addressed(
            args.verified_context_artifact, VERIFIED_CONTEXT_CONTRACT
        )
        config = PackingBoundSeedConfig(
            initial_mcts_mutation_budget=args.mcts_mutation_budget,
            maximum_roots_per_context=args.maximum_roots_per_context,
        )
        document = PackingBoundSeedRootBuilder(config).build(
            verified_contexts=contexts,
            verified_context_sha256=context_path.stem,
        )
        stored_path = artifact_sha = None
        roundtrip = False
        if args.write:
            stored_path, artifact_sha = PackingBoundSeedRootStore(args.project_root).write(
                document
            )
            roundtrip = stored_path.read_bytes() == canonical(document)
            if not roundtrip:
                raise PackingBoundSeedError("packing-bound seeds failed semantic roundtrip")
        roots = document["roots"]
        mutations = [int(value["seed_mutation_count"]) for value in roots]
        support_counts = [int(value["compatible_packing_count"]) for value in roots]
        per_context = list(document["roots_per_context"].values())
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": document["target_id"],
            "context_count": document["context_count"],
            "scaffold_count": document["scaffold_count"],
            "root_count": document["root_count"],
            "unique_root_id_count": len({value["root_id"] for value in roots}),
            "unique_sequence_count": document["unique_sequence_count"],
            "roots_per_context_minimum": min(per_context),
            "roots_per_context_median": statistics.median(per_context),
            "roots_per_context_maximum": max(per_context),
            "seed_mutation_count_minimum": min(mutations),
            "seed_mutation_count_median": statistics.median(mutations),
            "seed_mutation_count_maximum": max(mutations),
            "compatible_packing_count_minimum": min(support_counts),
            "compatible_packing_count_median": statistics.median(support_counts),
            "compatible_packing_count_maximum": max(support_counts),
            "initial_mcts_mutation_budget": config.initial_mcts_mutation_budget,
            "mcts_root_dynamic_fields": document["mcts_root_contract"]["dynamic_fields"],
            "rotamer_feasibility_status": document["rotamer_feasibility_status"],
            "mcts_seed_root_upgrade_status": document["mcts_seed_root_upgrade_status"],
            "packing_terminal_consistency_gate_ready": document[
                "packing_terminal_consistency_gate_ready"
            ],
            "policy_value_packing_feature_status": document[
                "policy_value_packing_feature_status"
            ],
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "rl_experience_eligible": False,
            "roundtrip_verified": roundtrip,
            "written": args.write,
        }, sort_keys=True))
        return 0
    except (PackingBoundSeedError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/seed/test_packing_bound_seed.py" <<'PY'
from foldbindrl.seed.packing_bound import (
    PackingBoundSeedRootBuilder,
    PackingTerminalConsistencyGate,
)


def _verified():
    return {
        "contract": "rotamer-verified-mcts-context-collection-v1",
        "target_id": "T",
        "collection_fingerprint": "f" * 64,
        "eligibility": {
            "production_rotamer_feasibility_ready": True,
            "mcts_static_context_ready": True,
        },
        "contexts": [{
            "context_id": "v", "source_context_id": "s",
            "scaffold_static_id": "static", "scaffold_id": "scaffold",
            "pose_id": "pose", "packing_rank": 1,
            "sequence_length": 3, "parent_sequence": "AAA",
            "packing_alternatives": [
                {
                    "packing_fingerprint": "one", "packing_score": 2.0,
                    "packed_position_count": 2,
                    "assignments": [
                        {"residue_index_zero_based": 0, "amino_acid": "K"},
                        {"residue_index_zero_based": 1, "amino_acid": "E"},
                    ],
                },
                {
                    "packing_fingerprint": "two", "packing_score": 1.0,
                    "packed_position_count": 2,
                    "assignments": [
                        {"residue_index_zero_based": 0, "amino_acid": "K"},
                        {"residue_index_zero_based": 1, "amino_acid": "E"},
                    ],
                },
                {
                    "packing_fingerprint": "three", "packing_score": 0.5,
                    "packed_position_count": 2,
                    "assignments": [
                        {"residue_index_zero_based": 0, "amino_acid": "R"},
                        {"residue_index_zero_based": 1, "amino_acid": "D"},
                    ],
                },
            ],
        }],
    }


def test_identical_sequences_from_different_rotamers_are_deduplicated():
    result = PackingBoundSeedRootBuilder().build(
        verified_contexts=_verified(), verified_context_sha256="a" * 64,
    )
    assert result["root_count"] == 2
    first = next(value for value in result["roots"] if value["sequence"] == "KEA")
    assert first["compatible_packing_count"] == 2
    assert first["initial_mcts_state"]["rotamer_assignments"] == []


def test_terminal_gate_rejects_sequence_without_complete_packing_assignment():
    context = _verified()["contexts"][0]
    assert PackingTerminalConsistencyGate().evaluate(context, "KEA")["status"] == "PASS"
    assert PackingTerminalConsistencyGate().evaluate(context, "KDA")["status"].startswith("FAIL")
PY

    cat >"$payload/docs/architecture/packing_bound_seed_roots.md" <<'MD'
# Packing-bound Seed Roots

Stage 10T materializes one MCTS root for each unique amino-acid assignment supported by a verified simultaneous packing.
Different rotamer-coordinate alternatives that yield the same sequence are deduplicated into one root while all supporting
packing fingerprints are retained. The seed sequence is therefore physically grounded before search begins.

Search starts with the complete packing-alternative set uncommitted. The first substitution selects a branch and filters
the viable alternatives through the Stage 10S transition contract; later actions can only refine that compatible branch.
Every terminal sequence is independently checked against all complete packing assignments. Intermediate search states may
be partially committed, but a terminal result with no sequence-compatible packing is rejected and cannot generate RL
experience.

The roots now carry `viable_packing_fingerprints` and `rotamer_assignments` in addition to sequence, mutation history and
remaining budget. Production MCTS remains gated until these fields are tensorized for the policy/value network and the
native structure terminal evaluator is connected.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10T_STATUS=FAIL\nRC=706\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 706
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10T_STATUS=FAIL\nRC=707\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 707
    fi
    chmod 750 "$project/scripts/data/cache_packing_bound_seed_roots.py" \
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
        printf 'STAGE_10T_STATUS=FAIL\nRC=708\nTEST_RC=%s\nREASON=PACKING_SEED_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 708
    fi
    printf 'STAGE_10T_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nPACKING_BOUND_SEED_ROOT_CONTRACT_READY=true\nSEQUENCE_DEDUPLICATED_ROTAMER_SUPPORT_READY=true\nUNCOMMITTED_PACKING_SEARCH_STATE_READY=true\nTERMINAL_PACKING_CONSISTENCY_GATE_READY=true\nPACKING_SEED_EXECUTION_PENDING=true\nPOLICY_VALUE_PACKING_FEATURES_PENDING=true\nPRODUCTION_TERMINAL_EVALUATOR_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
