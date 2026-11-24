#!/usr/bin/env bash
# FoldBindRL_next Stage 10AE: reconcile packing anchor intent with predicted chemistry.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/86_initialize_anchor_realization_reconciliation.log"
    local payload="${log_root}/foldbindrl_stage10ae_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10AE_STATUS=FAIL\nRC=861\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 861
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AE_STATUS=FAIL\nRC=862\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 862
    fi
    if [ ! -f "$project/src/foldbindrl/evaluators/complex_interface_chemistry.py" ] || \
       [ ! -f "$project/src/foldbindrl/context/rotamer_verified.py" ]; then
        printf 'STAGE_10AE_STATUS=FAIL\nRC=863\nREASON=STAGE_10AD_OR_ROTAMER_CONTEXT_MISSING\nLOG=%s\n' "$log_file"; return 863
    fi
    mkdir -p "$project/src/foldbindrl/evaluators" "$project/scripts/data" \
        "$project/tests/unit/evaluators" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 864
    if [ -e "$payload" ]; then
        printf 'STAGE_10AE_STATUS=FAIL\nRC=864\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"; return 864
    fi
    mkdir -p "$payload/src/foldbindrl/evaluators" "$payload/scripts/data" \
        "$payload/tests/unit/evaluators" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 864

    cat >"$payload/src/foldbindrl/evaluators/anchor_realization.py" <<'PY'
"""Reconcile design-time packing/anchor intent with observed complex chemistry."""

from __future__ import annotations

import hashlib
from collections.abc import Mapping, Sequence
from typing import Any

from foldbindrl.context.generalized_multi_scaffold import canonical


ANCHOR_REALIZATION_CONTRACT = "predicted-complex-anchor-realization-v1"


class AnchorRealizationError(ValueError):
    pass


def _receptor_label(receptor_residue_id: str) -> str:
    values = str(receptor_residue_id).split(":")
    if len(values) != 3 or values[0] != "A" or not values[1]:
        raise AnchorRealizationError("design anchor receptor identity is invalid")
    return values[1]


def _observed_matches(expected: Mapping[str, Any], observed: Mapping[str, Any]) -> bool:
    if str(observed.get("receptor_residue_label")) != _receptor_label(
        str(expected["receptor_residue_id"])
    ) or str(observed.get("binder_residue_label")) != str(expected["binder_residue_label"]):
        return False
    kind = str(expected["interaction_kind"])
    observed_kind = str(observed.get("kind"))
    if kind == "HYDROGEN_BOND_ACCEPTOR":
        return observed_kind == "HYDROGEN_BOND_HEAVY_ATOM_CANDIDATE" \
            and observed.get("donor_chain") == "BINDER"
    if kind == "HYDROGEN_BOND_DONOR":
        return observed_kind == "HYDROGEN_BOND_HEAVY_ATOM_CANDIDATE" \
            and observed.get("donor_chain") == "RECEPTOR"
    if kind in {"NEGATIVE_CHARGE", "POSITIVE_CHARGE"}:
        return observed_kind == "SALT_BRIDGE_CANDIDATE"
    if kind == "HYDROPHOBIC":
        return observed_kind == "HYDROPHOBIC_CONTACT"
    if kind == "AROMATIC":
        return observed_kind == "AROMATIC_CONTACT"
    raise AnchorRealizationError(f"unsupported design interaction kind: {kind}")


def _alternative_intents(
    alternative: Mapping[str, Any], nodes: Mapping[str, Mapping[str, Any]],
) -> list[dict[str, Any]]:
    intents = []
    for assignment in alternative.get("assignments", []):
        node = nodes.get(str(assignment["node_id"]))
        if node is None:
            raise AnchorRealizationError("packing alternative refers to an unknown node")
        if str(node["residue_label"]) != str(assignment["residue_label"]) \
                or str(node["amino_acid"]) != str(assignment["amino_acid"]):
            raise AnchorRealizationError("verified assignment and packing node differ")
        for interaction in node.get("passed_interactions", []):
            intents.append({
                "node_id": str(node["node_id"]),
                "binder_residue_label": str(node["residue_label"]),
                "binder_amino_acid": str(node["amino_acid"]),
                "anchor_id": str(interaction["anchor_id"]),
                "interaction_kind": str(interaction["interaction_kind"]),
                "receptor_residue_id": str(interaction["receptor_residue_id"]),
                "design_geometry_score": float(interaction["interaction_geometry_score"]),
            })
    unique = {
        (value["node_id"], value["anchor_id"], value["interaction_kind"]): value
        for value in intents
    }
    return [unique[key] for key in sorted(unique)]


def evaluate_root_anchor_realization(
    *,
    root: Mapping[str, Any],
    verified_context: Mapping[str, Any],
    packing_context: Mapping[str, Any],
    observed_interactions: Sequence[Mapping[str, Any]],
) -> dict[str, Any]:
    if str(root["context_id"]) != str(verified_context["context_id"]) \
            or str(root["source_context_id"]) != str(packing_context["context_id"]) \
            or str(verified_context["source_context_id"]) != str(packing_context["context_id"]):
        raise AnchorRealizationError("root, verified context, and packing context identities differ")
    alternatives = {
        str(value["packing_fingerprint"]): value
        for value in verified_context.get("packing_alternatives", [])
    }
    nodes = {str(value["node_id"]): value for value in packing_context.get("nodes", [])}
    compatible = tuple(sorted(str(value) for value in root.get("compatible_packing_fingerprints", [])))
    if not compatible or any(value not in alternatives for value in compatible):
        raise AnchorRealizationError("root compatible packing inventory differs")
    evaluations = []
    for fingerprint in compatible:
        alternative = alternatives[fingerprint]
        intents = _alternative_intents(alternative, nodes)
        if not intents:
            raise AnchorRealizationError("compatible packing has no directional anchor intent")
        weights = [max(1e-6, float(value["design_geometry_score"])) for value in intents]
        matched_observed_indices: list[int | None] = [None] * len(intents)
        unused_observed_indices = set(range(len(observed_interactions)))
        # One observed atom-level contact may realize at most one design intent.
        # Matching is grouped only by residue pair, interaction kind and donor role,
        # so descending design weight is an exact maximum-weight assignment per group.
        for intent_index in sorted(
            range(len(intents)), key=lambda index: (-weights[index], index),
        ):
            matches = [
                observed_index for observed_index in sorted(unused_observed_indices)
                if _observed_matches(intents[intent_index], observed_interactions[observed_index])
            ]
            if matches:
                matched_observed_indices[intent_index] = matches[0]
                unused_observed_indices.remove(matches[0])
        realized = [value is not None for value in matched_observed_indices]
        expected_positions = {value["binder_residue_label"] for value in intents}
        realized_positions = {
            value["binder_residue_label"] for value, passed in zip(intents, realized, strict=True)
            if passed
        }
        realized_details = [{
            **value,
            "realized": passed,
            "matched_observed_interaction_index": observed_index,
        } for value, passed, observed_index in zip(
            intents, realized, matched_observed_indices, strict=True,
        )]
        evaluations.append({
            "packing_fingerprint": fingerprint,
            "packing_score": float(alternative["packing_score"]),
            "packed_position_count": int(alternative["packed_position_count"]),
            "expected_anchor_intent_count": len(intents),
            "realized_anchor_intent_count": sum(realized),
            "anchor_realization_fraction": sum(realized) / len(intents),
            "weighted_anchor_realization": (
                sum(weight for weight, passed in zip(weights, realized, strict=True) if passed)
                / sum(weights)
            ),
            "expected_anchor_position_count": len(expected_positions),
            "realized_anchor_position_count": len(realized_positions),
            "anchor_position_realization_fraction": len(realized_positions) / len(expected_positions),
            "anchor_intents": realized_details,
        })
    evaluations.sort(key=lambda value: (
        -float(value["weighted_anchor_realization"]),
        -float(value["anchor_realization_fraction"]),
        -int(value["realized_anchor_position_count"]),
        -float(value["packing_score"]),
        value["packing_fingerprint"],
    ))
    best = evaluations[0]
    core = {
        "contract": ANCHOR_REALIZATION_CONTRACT,
        "root_id": str(root["root_id"]),
        "context_id": str(root["context_id"]),
        "source_context_id": str(root["source_context_id"]),
        "sequence": str(root["sequence"]),
        "compatible_packing_count": len(evaluations),
        "best_realized_packing_fingerprint": best["packing_fingerprint"],
        "anchor_realization_fraction": best["anchor_realization_fraction"],
        "weighted_anchor_realization": best["weighted_anchor_realization"],
        "anchor_position_realization_fraction": best["anchor_position_realization_fraction"],
        "packing_alternative_realizations": evaluations,
        "selection_semantics": "BEST_REALIZED_SEQUENCE_COMPATIBLE_PACKING_FROM_UNCOMMITTED_ROOT_STATE",
        "score_is_affinity": False,
    }
    return {**core, "realization_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
PY

    cat >"$payload/scripts/data/cache_anchor_realization_evidence.py" <<'PY'
#!/usr/bin/env python3
"""Join final chemistry to packing-bound roots and cache anchor realization."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.evaluators.anchor_realization import (
    AnchorRealizationError, evaluate_root_anchor_realization,
)


CONTRACT = "predicted-complex-anchor-realization-collection-v1"


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "anchor_realization_evidence"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise AnchorRealizationError("content-addressed anchor-realization collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--chemistry-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--simultaneous-packing-artifact", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        chemistry_path, chemistry = load_content_addressed(
            args.chemistry_artifact,
            "boltz2-validity-passing-interface-chemistry-collection-v1",
        )
        gate_path, gate = load_content_addressed(
            args.validity_gate_artifact, "boltz2-complex-validity-gate-collection-v1",
        )
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        verified_path, verified = load_content_addressed(
            args.verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
        )
        packing_path, packing = load_content_addressed(
            args.simultaneous_packing_artifact, "simultaneous-sidechain-packing-v1",
        )
        if chemistry.get("source_validity_gate_sha256") != gate_path.stem \
                or roots.get("verified_context_artifact_sha256") != verified_path.stem \
                or verified.get("packing_artifact_sha256") != packing_path.stem:
            raise AnchorRealizationError("anchor-realization source provenance differs")
        targets = {value.get("target_id") for value in (chemistry, gate, roots, verified, packing)}
        if len(targets) != 1:
            raise AnchorRealizationError("anchor-realization source targets differ")
        if int(chemistry.get("mcts_backup_count", -1)) != 0 \
                or int(chemistry.get("rl_replay_record_count", -1)) != 0:
            raise AnchorRealizationError("chemistry artifact unexpectedly contains learning state")
        chemistry_rows = chemistry.get("results")
        if not isinstance(chemistry_rows, list) \
                or len(chemistry_rows) != int(chemistry.get("candidate_count", -1)):
            raise AnchorRealizationError("chemistry candidate inventory differs")
        if args.expected_candidate_count > 0 and len(chemistry_rows) != args.expected_candidate_count:
            raise AnchorRealizationError("chemistry candidate count differs from expectation")
        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        verified_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        packing_by_id = {str(value["context_id"]): value for value in packing["contexts"]}
        candidate_results = []
        all_root_results = []
        for row in chemistry_rows:
            root_ids = tuple(sorted(str(value) for value in row.get("root_ids", [])))
            if not root_ids:
                raise AnchorRealizationError("chemistry candidate has no packing-bound root")
            root_results = []
            for root_id in root_ids:
                root = root_by_id.get(root_id)
                if root is None or str(root["sequence"]) != str(row["binder_sequence"]):
                    raise AnchorRealizationError("Boltz binder sequence and packing root differ")
                context = verified_by_id.get(str(root["context_id"]))
                packed = packing_by_id.get(str(root["source_context_id"]))
                if context is None or packed is None:
                    raise AnchorRealizationError("root context is absent from packing provenance")
                result = evaluate_root_anchor_realization(
                    root=root, verified_context=context, packing_context=packed,
                    observed_interactions=row["chemistry"]["interaction_inventory"],
                )
                root_results.append(result); all_root_results.append(result)
            root_results.sort(key=lambda value: (
                -float(value["weighted_anchor_realization"]),
                -float(value["anchor_realization_fraction"]), value["root_id"],
            ))
            best = root_results[0]
            candidate_results.append({
                "runtime_request_key": row["runtime_request_key"],
                "binder_sequence": row["binder_sequence"],
                "structure_sha256": row["structure_sha256"],
                "chemistry_fingerprint": row["chemistry"]["chemistry_fingerprint"],
                "root_count": len(root_results),
                "best_root_id": best["root_id"],
                "anchor_realization_fraction": best["anchor_realization_fraction"],
                "weighted_anchor_realization": best["weighted_anchor_realization"],
                "anchor_position_realization_fraction": best["anchor_position_realization_fraction"],
                "root_realizations": root_results,
            })
        values = [float(value["weighted_anchor_realization"]) for value in candidate_results]
        document = {
            "contract": CONTRACT,
            "target_id": chemistry["target_id"],
            "source_chemistry_artifact_sha256": chemistry_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "source_packing_root_artifact_sha256": roots_path.stem,
            "source_verified_context_artifact_sha256": verified_path.stem,
            "source_simultaneous_packing_artifact_sha256": packing_path.stem,
            "candidate_count": len(candidate_results),
            "root_realization_count": len(all_root_results),
            "results": candidate_results,
            "weighted_anchor_realization_minimum": min(values),
            "weighted_anchor_realization_median": statistics.median(values),
            "weighted_anchor_realization_maximum": max(values),
            "zero_anchor_realization_candidate_count": sum(value == 0.0 for value in values),
            "full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),
            "anchor_realization_status": "COMPLETE",
            "score_semantics": "DESIGN_INTENT_REALIZATION_NOT_AFFINITY",
            "terminal_reward_status": "PENDING_COMPLEX_METRIC_MAPPING_AND_TERMINAL_EVALUATOR",
            "mcts_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None; roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "root_realization_count": document["root_realization_count"],
            "weighted_anchor_realization_minimum": document["weighted_anchor_realization_minimum"],
            "weighted_anchor_realization_median": document["weighted_anchor_realization_median"],
            "weighted_anchor_realization_maximum": document["weighted_anchor_realization_maximum"],
            "zero_anchor_realization_candidate_count": document["zero_anchor_realization_candidate_count"],
            "full_anchor_realization_candidate_count": document["full_anchor_realization_candidate_count"],
            "anchor_realization_status": "COMPLETE",
            "terminal_reward_status": document["terminal_reward_status"],
            "mcts_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (AnchorRealizationError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/evaluators/test_anchor_realization.py" <<'PY'
from foldbindrl.evaluators.anchor_realization import evaluate_root_anchor_realization


def test_hydrogen_bond_and_hydrophobic_intents_are_reconciled():
    root = {
        "root_id": "r", "context_id": "verified", "source_context_id": "source",
        "sequence": "AR", "compatible_packing_fingerprints": ["packing"],
    }
    verified = {
        "context_id": "verified", "source_context_id": "source",
        "packing_alternatives": [{
            "packing_fingerprint": "packing", "packing_score": 2.0,
            "packed_position_count": 1,
            "assignments": [{"node_id": "node", "residue_label": "2", "amino_acid": "R"}],
        }],
    }
    packing = {
        "context_id": "source",
        "nodes": [{
            "node_id": "node", "residue_label": "2", "amino_acid": "R",
            "passed_interactions": [
                {"anchor_id": "a", "interaction_kind": "HYDROGEN_BOND_ACCEPTOR",
                 "receptor_residue_id": "A:7:ASP", "interaction_geometry_score": 1.0},
                {"anchor_id": "b", "interaction_kind": "HYDROPHOBIC",
                 "receptor_residue_id": "A:8:LEU", "interaction_geometry_score": 1.0},
            ],
        }],
    }
    observed = [
        {"kind": "HYDROGEN_BOND_HEAVY_ATOM_CANDIDATE", "donor_chain": "BINDER",
         "receptor_residue_label": "7", "binder_residue_label": "2"},
        {"kind": "HYDROPHOBIC_CONTACT", "receptor_residue_label": "8",
         "binder_residue_label": "2"},
    ]
    result = evaluate_root_anchor_realization(
        root=root, verified_context=verified, packing_context=packing,
        observed_interactions=observed,
    )
    assert result["anchor_realization_fraction"] == 1.0
    assert result["weighted_anchor_realization"] == 1.0
    assert result["score_is_affinity"] is False
PY

    cat >"$payload/docs/architecture/anchor_realization_reconciliation.md" <<'MD'
# Predicted-complex anchor realization

Stage 10AE joins each validity-passing Boltz runtime request back to its
packing-bound root, rotamer-verified context, simultaneous packing alternative
and directional anchor records. Expected and observed interactions must agree
on binder residue, receptor residue, chemistry kind and hydrogen-bond donor role.

Because seed roots preserve an uncommitted set of sequence-compatible packings,
the reported root value is the best realized compatible packing. Alternative
realizations remain stored for audit. This measures whether design intent
survived structure prediction; it is not binding affinity and writes no MCTS
backup or RL replay.
MD

    install -m 0644 "$payload/src/foldbindrl/evaluators/anchor_realization.py" \
        "$project/src/foldbindrl/evaluators/anchor_realization.py" >>"$log_file" 2>&1 || return 865
    install -m 0750 "$payload/scripts/data/cache_anchor_realization_evidence.py" \
        "$project/scripts/data/cache_anchor_realization_evidence.py" >>"$log_file" 2>&1 || return 865
    install -m 0644 "$payload/tests/unit/evaluators/test_anchor_realization.py" \
        "$project/tests/unit/evaluators/test_anchor_realization.py" >>"$log_file" 2>&1 || return 865
    install -m 0644 "$payload/docs/architecture/anchor_realization_reconciliation.md" \
        "$project/docs/architecture/anchor_realization_reconciliation.md" >>"$log_file" 2>&1 || return 865
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" >>"$log_file" 2>&1
    test_rc=$?; rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AE_STATUS=FAIL\nRC=866\nTEST_RC=%s\nREASON=ANCHOR_REALIZATION_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 866
    fi
    printf '%s\n' \
        'STAGE_10AE_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'PACKING_ROOT_TO_BOLTZ_TRACEABILITY_READY=true' \
        'DESIGN_ANCHOR_INTENT_RECONCILIATION_READY=true' \
        'SEQUENCE_COMPATIBLE_PACKING_ALTERNATIVES_PRESERVED=true' \
        'HYDROGEN_BOND_DONOR_ROLE_MATCHING_READY=true' \
        'ANCHOR_REALIZATION_EXECUTION_PENDING=true' \
        'TERMINAL_REWARD_PENDING=true' 'MCTS_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
exit $?
