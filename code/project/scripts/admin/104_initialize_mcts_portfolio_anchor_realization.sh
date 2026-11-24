#!/usr/bin/env bash
# FoldBindRL_next Stage 10AS: reconcile dynamic MCTS candidates with design-time packing anchors.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/104_initialize_mcts_portfolio_anchor_realization.log"
    local payload="${log_root}/foldbindrl_stage10as_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AS_STATUS=FAIL\nRC=1041\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1041
    fi
    if [ ! -f "$project/src/foldbindrl/evaluators/anchor_realization.py" ] \
            || [ ! -f "$project/src/foldbindrl/mcts/portfolio_interface_chemistry.py" ]; then
        printf 'STAGE_10AS_STATUS=FAIL\nRC=1042\nREASON=STAGE_86_OR_103_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 1042
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AS_STATUS=FAIL\nRC=1043\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 1043
    fi
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/data" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 1043

    cat >"$payload/src/foldbindrl/mcts/portfolio_anchor_realization.py" <<'PY'
"""Construct an audited packing-root view for a dynamic MCTS terminal candidate."""

from __future__ import annotations

from typing import Any, Mapping


MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT = "mcts-portfolio-anchor-realization-v1"


class MCTSPortfolioAnchorRealizationError(ValueError):
    pass


def candidate_packing_root_view(
    candidate: Mapping[str, Any],
    *,
    seed_root: Mapping[str, Any],
    verified_context: Mapping[str, Any],
    packing_context: Mapping[str, Any],
) -> dict[str, Any]:
    if str(candidate.get("root_id", "")) != str(seed_root.get("root_id", "")) \
            or str(candidate.get("context_id", "")) != str(seed_root.get("context_id", "")) \
            or str(verified_context.get("context_id", "")) != str(seed_root.get("context_id", "")) \
            or str(verified_context.get("source_context_id", "")) != str(seed_root.get("source_context_id", "")) \
            or str(packing_context.get("context_id", "")) != str(seed_root.get("source_context_id", "")):
        raise MCTSPortfolioAnchorRealizationError("candidate packing-root context identity differs")
    sequence = str(candidate.get("sequence", ""))
    fingerprints = tuple(sorted({
        str(value) for value in candidate.get("terminal_compatible_packing_fingerprints", [])
    }))
    alternatives = {
        str(value.get("packing_fingerprint", "")): value
        for value in verified_context.get("packing_alternatives", [])
    }
    if not sequence or not fingerprints or any(value not in alternatives for value in fingerprints):
        raise MCTSPortfolioAnchorRealizationError("candidate terminal packing inventory differs")
    nodes = {str(value.get("node_id", "")): value for value in packing_context.get("nodes", [])}
    for fingerprint in fingerprints:
        alternative = alternatives[fingerprint]
        for assignment in alternative.get("assignments", []):
            node = nodes.get(str(assignment.get("node_id", "")))
            label = str(assignment.get("residue_label", ""))
            amino_acid = str(assignment.get("amino_acid", ""))
            if node is None or not label.isdigit() \
                    or str(node.get("residue_label", "")) != label \
                    or str(node.get("amino_acid", "")) != amino_acid:
                raise MCTSPortfolioAnchorRealizationError("packing assignment identity differs")
            position = int(label)
            if position < 1 or position > len(sequence) or sequence[position - 1] != amino_acid:
                raise MCTSPortfolioAnchorRealizationError(
                    "dynamic candidate sequence is incompatible with terminal packing"
                )
    return {
        "root_id": str(seed_root["root_id"]),
        "context_id": str(seed_root["context_id"]),
        "source_context_id": str(seed_root["source_context_id"]),
        "sequence": sequence,
        "compatible_packing_fingerprints": list(fingerprints),
    }
PY

    cat >"$payload/scripts/data/cache_mcts_portfolio_anchor_realization.py" <<'PY'
#!/usr/bin/env python3
"""Reconcile MCTS terminal packing intent with observed Boltz2 interface chemistry."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.evaluators.anchor_realization import AnchorRealizationError, evaluate_root_anchor_realization
from foldbindrl.mcts.portfolio_anchor_realization import (
    MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT,
    MCTSPortfolioAnchorRealizationError,
    candidate_packing_root_view,
)
from foldbindrl.mcts.portfolio_complex_validity import MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT
from foldbindrl.mcts.portfolio_interface_chemistry import MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_portfolio_anchor_realization"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSPortfolioAnchorRealizationError("content-addressed portfolio anchor collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--chemistry-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--simultaneous-packing-artifact", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        chemistry_path, chemistry = load_content_addressed(
            args.chemistry_artifact, MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT,
        )
        gate_path, gate = load_content_addressed(
            args.validity_gate_artifact, MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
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
            raise MCTSPortfolioAnchorRealizationError("portfolio anchor source provenance differs")
        targets = {value.get("target_id") for value in (chemistry, gate, roots, verified, packing)}
        if len(targets) != 1:
            raise MCTSPortfolioAnchorRealizationError("portfolio anchor source targets differ")
        if int(chemistry.get("native_terminal_tree_backup_count", -1)) != 0 \
                or int(chemistry.get("rl_replay_record_count", -1)) != 0:
            raise MCTSPortfolioAnchorRealizationError("chemistry artifact contains learning state")
        rows = chemistry.get("results")
        if not isinstance(rows, list) or len(rows) != int(chemistry.get("candidate_count", -1)) \
                or len(rows) != args.expected_candidate_count:
            raise MCTSPortfolioAnchorRealizationError("chemistry candidate inventory differs")
        passing_ids = {
            str(value["candidate_id"]) for value in gate["decisions"]
            if value["validity_status"] == "PASS"
        }
        if passing_ids != {str(value["candidate_id"]) for value in rows}:
            raise MCTSPortfolioAnchorRealizationError("chemistry candidates differ from validity gate")

        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        verified_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        packing_by_id = {str(value["context_id"]): value for value in packing["contexts"]}
        results = []
        for row in sorted(rows, key=lambda value: str(value["candidate_id"])):
            seed_root = root_by_id.get(str(row["root_id"]))
            verified_context = verified_by_id.get(str(row["context_id"]))
            if seed_root is None or verified_context is None:
                raise MCTSPortfolioAnchorRealizationError("candidate seed root or context is absent")
            packing_context = packing_by_id.get(str(seed_root["source_context_id"]))
            if packing_context is None:
                raise MCTSPortfolioAnchorRealizationError("candidate packing context is absent")
            root_view = candidate_packing_root_view(
                row, seed_root=seed_root, verified_context=verified_context,
                packing_context=packing_context,
            )
            realization = evaluate_root_anchor_realization(
                root=root_view, verified_context=verified_context,
                packing_context=packing_context,
                observed_interactions=row["chemistry"]["interaction_inventory"],
            )
            results.append({
                "candidate_id": row["candidate_id"], "root_id": row["root_id"],
                "task_id": row["task_id"], "context_id": row["context_id"],
                "scaffold_static_id": row["scaffold_static_id"],
                "scaffold_id": row["scaffold_id"], "pose_id": row["pose_id"],
                "sequence": row["sequence"], "mutation_history": row["mutation_history"],
                "search_path_node_ids": row["search_path_node_ids"],
                "path_fingerprint": row["path_fingerprint"],
                "runtime_request_key": row["runtime_request_key"],
                "structure_sha256": row["structure_sha256"],
                "validity_decision_fingerprint": row["validity_decision_fingerprint"],
                "chemistry_fingerprint": row["chemistry"]["chemistry_fingerprint"],
                "terminal_compatible_packing_fingerprints": row[
                    "terminal_compatible_packing_fingerprints"
                ],
                "anchor_realization": realization,
                "anchor_realization_fraction": realization["anchor_realization_fraction"],
                "weighted_anchor_realization": realization["weighted_anchor_realization"],
                "anchor_position_realization_fraction": realization[
                    "anchor_position_realization_fraction"
                ],
                "native_terminal_backup_status": "PENDING_TERMINAL_METRIC_MAPPING",
                "native_terminal_tree_backup_count": 0,
                "rl_replay_record_count": 0,
            })
        values = [float(value["weighted_anchor_realization"]) for value in results]
        document = {
            "contract": MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT,
            "target_id": chemistry["target_id"],
            "source_chemistry_artifact_sha256": chemistry_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "source_packing_root_artifact_sha256": roots_path.stem,
            "source_verified_context_artifact_sha256": verified_path.stem,
            "source_simultaneous_packing_artifact_sha256": packing_path.stem,
            "source_portfolio_sha256": chemistry["source_portfolio_sha256"],
            "candidate_count": len(results),
            "root_realization_count": len(results),
            "results": results,
            "weighted_anchor_realization_minimum": min(values),
            "weighted_anchor_realization_median": statistics.median(values),
            "weighted_anchor_realization_maximum": max(values),
            "zero_anchor_realization_candidate_count": sum(value == 0.0 for value in values),
            "full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),
            "dynamic_sequence_packing_compatibility_status": "VERIFIED",
            "anchor_realization_status": "COMPLETE",
            "terminal_reward_status": "PENDING_METRIC_MAPPING",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "root_realization_count": document["root_realization_count"],
            "weighted_anchor_realization_minimum": document["weighted_anchor_realization_minimum"],
            "weighted_anchor_realization_median": document["weighted_anchor_realization_median"],
            "weighted_anchor_realization_maximum": document["weighted_anchor_realization_maximum"],
            "zero_anchor_realization_candidate_count": document[
                "zero_anchor_realization_candidate_count"
            ],
            "full_anchor_realization_candidate_count": document[
                "full_anchor_realization_candidate_count"
            ],
            "dynamic_sequence_packing_compatibility_status": "VERIFIED",
            "anchor_realization_status": "COMPLETE",
            "terminal_reward_status": "PENDING_METRIC_MAPPING",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (AnchorRealizationError, MCTSPortfolioAnchorRealizationError, KeyError,
            OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/mcts/test_portfolio_anchor_realization.py" <<'PY'
import pytest

from foldbindrl.mcts.portfolio_anchor_realization import candidate_packing_root_view


def _records(sequence="AR"):
    candidate = {
        "root_id": "root", "context_id": "verified", "sequence": sequence,
        "terminal_compatible_packing_fingerprints": ["packing"],
    }
    root = {"root_id": "root", "context_id": "verified", "source_context_id": "source"}
    verified = {
        "context_id": "verified", "source_context_id": "source",
        "packing_alternatives": [{
            "packing_fingerprint": "packing",
            "assignments": [{"node_id": "node", "residue_label": "2", "amino_acid": "R"}],
        }],
    }
    packing = {
        "context_id": "source",
        "nodes": [{"node_id": "node", "residue_label": "2", "amino_acid": "R"}],
    }
    return candidate, root, verified, packing


def test_dynamic_candidate_packing_view_is_sequence_compatible():
    candidate, root, verified, packing = _records()
    result = candidate_packing_root_view(
        candidate, seed_root=root, verified_context=verified, packing_context=packing,
    )
    assert result["sequence"] == "AR"
    assert result["compatible_packing_fingerprints"] == ["packing"]


def test_dynamic_candidate_rejects_assignment_sequence_drift():
    candidate, root, verified, packing = _records(sequence="AA")
    with pytest.raises(ValueError, match="incompatible with terminal packing"):
        candidate_packing_root_view(
            candidate, seed_root=root, verified_context=verified, packing_context=packing,
        )


def test_dynamic_candidate_rejects_unknown_terminal_packing():
    candidate, root, verified, packing = _records()
    candidate["terminal_compatible_packing_fingerprints"] = ["unknown"]
    with pytest.raises(ValueError, match="inventory differs"):
        candidate_packing_root_view(
            candidate, seed_root=root, verified_context=verified, packing_context=packing,
        )
PY

    cat >"$payload/docs/architecture/mcts_portfolio_anchor_realization.md" <<'MD'
# MCTS portfolio anchor realization

This stage reconciles dynamic MCTS terminal sequences with the design-time
rotamer packing and directional-anchor intent. A candidate may carry only the
packing alternatives that survived every dynamic sequence transition. Each
packing assignment is rechecked against the final candidate residue identity
before observed Boltz2 chemistry is allowed to realize the design intent.

Expected and observed interactions must agree on binder residue, receptor
residue, interaction kind and hydrogen-bond donor role. The score measures
realization of planned anchors, not affinity. No MCTS backup or RL replay is
written until terminal metric mapping and an exactly-once tree-path ledger are
committed.
MD

    install -m 0644 "$payload/src/foldbindrl/mcts/portfolio_anchor_realization.py" \
        "$project/src/foldbindrl/mcts/portfolio_anchor_realization.py" >>"$log_file" 2>&1 || return 1044
    install -m 0750 "$payload/scripts/data/cache_mcts_portfolio_anchor_realization.py" \
        "$project/scripts/data/cache_mcts_portfolio_anchor_realization.py" >>"$log_file" 2>&1 || return 1044
    install -m 0644 "$payload/tests/unit/mcts/test_portfolio_anchor_realization.py" \
        "$project/tests/unit/mcts/test_portfolio_anchor_realization.py" >>"$log_file" 2>&1 || return 1044
    install -m 0644 "$payload/docs/architecture/mcts_portfolio_anchor_realization.md" \
        "$project/docs/architecture/mcts_portfolio_anchor_realization.md" >>"$log_file" 2>&1 || return 1044
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        tail -n 140 "$log_file"
        printf 'STAGE_10AS_STATUS=FAIL\nRC=1045\nTEST_RC=%s\nREASON=PORTFOLIO_ANCHOR_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1045
    fi
    printf '%s\n' \
        'STAGE_10AS_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'DYNAMIC_CANDIDATE_PACKING_ROOT_VIEW_READY=true' \
        'TERMINAL_PACKING_SEQUENCE_COMPATIBILITY_READY=true' \
        'DESIGN_ANCHOR_TO_OBSERVED_CHEMISTRY_READY=true' \
        'CANDIDATE_SEARCH_PATH_IDENTITY_PRESERVED=true' \
        'REAL_ANCHOR_REALIZATION_BUILD_PENDING=true' \
        'TERMINAL_METRIC_MAPPING_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
