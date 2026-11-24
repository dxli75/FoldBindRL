#!/usr/bin/env bash
# FoldBindRL_next Stage 117F8
# Materialize and replay real on-demand terminal packing evidence for Stage 13.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="$log_root/117F8_repair_on_demand_terminal_packing_evidence.log"
    local summary="$log_root/117F8_SUMMARY.txt"
    local report="$log_root/foldbindrl_stage117f8_$(date -u +%Y%m%d_%H%M%S)_$$"
    local backup="$report/backup"
    local patch_rc=0 syntax_rc=0 import_rc=0 test_rc=0 static_rc=0
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local provider="$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local cycle="$project/scripts/run/run_production_learning_cycle.py"
    local replay="$project/src/foldbindrl/mcts/on_demand_terminal_replay.py"
    local test_file="$project/tests/unit/mcts/test_on_demand_terminal_replay.py"
    local doc_file="$project/docs/architecture/on_demand_terminal_packing_evidence_r1.md"

    for required in "$provider" "$anchor_cli" "$cycle"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_117F8_STATUS=FAIL'
                echo 'RC=11781'
                echo "REASON=REQUIRED_FILE_MISSING:$required"
                echo "LOG=$log_file"
            } | tee "$summary"
            return 11781
        fi
    done

    for relative in \
        src/foldbindrl/mcts/on_demand_rotamer_packing.py \
        scripts/data/cache_mcts_portfolio_anchor_realization.py \
        scripts/run/run_production_learning_cycle.py; do
        mkdir -p "$backup/$(dirname "$relative")"
        cp -p "$project/$relative" "$backup/$relative" || patch_rc=1
    done
    for relative in \
        src/foldbindrl/mcts/on_demand_terminal_replay.py \
        tests/unit/mcts/test_on_demand_terminal_replay.py \
        docs/architecture/on_demand_terminal_packing_evidence_r1.md; do
        if [ -f "$project/$relative" ]; then
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$project/$relative" "$backup/$relative" || patch_rc=1
        else
            echo "$relative" >> "$backup/CREATED_FILES.txt"
        fi
    done
    if [ "$patch_rc" -ne 0 ]; then
        echo 'STAGE_117F8_STATUS=FAIL' | tee "$summary"
        echo 'RC=11782' | tee -a "$summary"
        echo 'REASON=BACKUP_FAILED' | tee -a "$summary"
        return 11782
    fi

    "$python_bin" - "$project" >> "$log_file" 2>&1 <<'PY'
from pathlib import Path
import sys

project = Path(sys.argv[1]).resolve()
provider = project / "src/foldbindrl/mcts/on_demand_rotamer_packing.py"
anchor_cli = project / "scripts/data/cache_mcts_portfolio_anchor_realization.py"
cycle = project / "scripts/run/run_production_learning_cycle.py"


def replace_once(path: Path, old: str, new: str, installed_marker: str) -> None:
    text = path.read_text(encoding="utf-8")
    if installed_marker in text:
        return
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"patch anchor differs in {path}: expected=1 observed={count}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8", newline="\n")


replace_once(
    provider,
    "        self._aromatic_normals = receptor_aromatic_normals(self.resolver.receptor_path)\n",
    "        self._aromatic_normals = receptor_aromatic_normals(self.resolver.receptor_path)\n"
    "        # Stage 117F8: run-local, immutable-by-fingerprint terminal evidence.\n"
    "        self._terminal_packing_evidence: dict[tuple[str, str], dict[str, Any]] = {}\n",
    "self._terminal_packing_evidence: dict[tuple[str, str], dict[str, Any]] = {}",
)

replace_once(
    provider,
    '''        if not fingerprints:
            return OnDemandPackingDecision.create(
                request=request, provider_id=self.provider_id, feasible=False,
                reason="REJECT_NO_PROPOSAL_CONTAINING_SIMULTANEOUS_PACKING",
                evaluated_candidate_count=evaluated_count,
            )
        return OnDemandPackingDecision.create(
''',
    '''        if not fingerprints:
            return OnDemandPackingDecision.create(
                request=request, provider_id=self.provider_id, feasible=False,
                reason="REJECT_NO_PROPOSAL_CONTAINING_SIMULTANEOUS_PACKING",
                evaluated_candidate_count=evaluated_count,
            )
        nodes = {str(value["node_id"]): value for value in packed.get("nodes", ())}
        solutions = {
            str(value["packing_fingerprint"]): value
            for value in packed.get("solutions", ())
        }
        for fingerprint in fingerprints:
            solution = solutions.get(fingerprint)
            if solution is None:
                raise OnDemandRotamerPackingError(
                    "accepted packing fingerprint lacks runtime solution evidence"
                )
            selected_nodes = []
            assignments = []
            for node_id in solution.get("candidate_node_ids", ()):
                node = nodes.get(str(node_id))
                if node is None:
                    raise OnDemandRotamerPackingError(
                        "runtime packing solution references an unknown node"
                    )
                selected_nodes.append(node)
                assignments.append({
                    "residue_index_zero_based": int(node["residue_index_zero_based"]),
                    "residue_label": str(node["residue_label"]),
                    "amino_acid": str(node["amino_acid"]),
                    "node_id": str(node["node_id"]),
                    "candidate_id": str(node["candidate_id"]),
                    "coordinate_fingerprint": str(node["coordinate_fingerprint"]),
                })
            assignments.sort(key=lambda value: (
                int(value["residue_index_zero_based"]), value["node_id"],
            ))
            evidence = {
                "contract": "on-demand-terminal-packing-evidence-v1",
                "context_id": request.context_id,
                "provider_id": self.provider_id,
                "sequence": proposed,
                "packing_fingerprint": fingerprint,
                "packed_position_count": int(solution["packed_position_count"]),
                "packing_score": float(solution["packing_score"]),
                "minimum_inter_sidechain_distance_angstrom": solution.get(
                    "minimum_inter_sidechain_distance_angstrom"
                ),
                "assignments": assignments,
                "nodes": selected_nodes,
            }
            evidence_key = (fingerprint, proposed)
            incumbent = self._terminal_packing_evidence.get(evidence_key)
            if incumbent is not None and canonical(incumbent) != canonical(evidence):
                raise OnDemandRotamerPackingError(
                    "one packing fingerprint maps to conflicting runtime evidence"
                )
            self._terminal_packing_evidence.setdefault(evidence_key, evidence)
        return OnDemandPackingDecision.create(
''',
    '"contract": "on-demand-terminal-packing-evidence-v1"',
)

replace_once(
    provider,
    '''

class CachedOnDemandPackingProvider:
''',
    '''

    def terminal_packing_evidence(
        self, fingerprint: str, sequence: str,
    ) -> Mapping[str, Any]:
        value = self._terminal_packing_evidence.get((str(fingerprint), str(sequence)))
        if value is None:
            raise OnDemandRotamerPackingError(
                "runtime terminal packing evidence is absent"
            )
        return value


class CachedOnDemandPackingProvider:
''',
    "def terminal_packing_evidence(self, fingerprint: str) -> Mapping[str, Any]:",
)

replace_once(
    anchor_cli,
    '''from foldbindrl.mcts.portfolio_interface_chemistry import MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT
''',
    '''from foldbindrl.mcts.portfolio_interface_chemistry import MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT
from foldbindrl.mcts.on_demand_terminal_replay import OnDemandTerminalPackingReplayer
''',
    "from foldbindrl.mcts.on_demand_terminal_replay import OnDemandTerminalPackingReplayer",
)

replace_once(
    anchor_cli,
    '''    parser.add_argument("--expected-candidate-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
''',
    '''    parser.add_argument("--expected-candidate-count", required=True, type=int)
    parser.add_argument("--on-demand-packing", action="store_true")
    parser.add_argument("--context-artifact", type=Path)
    parser.add_argument("--field-artifact", type=Path)
    parser.add_argument("--rotamer-index-artifact", type=Path)
    parser.add_argument("--geometry-audit", type=Path)
    parser.add_argument("--scaffold-root", type=Path)
    parser.add_argument("--receptor", type=Path)
    parser.add_argument("--on-demand-candidate-limit", type=int, default=16)
    parser.add_argument("--on-demand-cumulative-probability", type=float, default=0.99)
    parser.add_argument("--write", action="store_true")
''',
    'parser.add_argument("--on-demand-packing", action="store_true")',
)

replace_once(
    anchor_cli,
    '''        results = []
        for row in sorted(rows, key=lambda value: str(value["candidate_id"])):
''',
    '''        replayer = None
        if args.on_demand_packing:
            required_runtime = (
                args.context_artifact, args.field_artifact,
                args.rotamer_index_artifact, args.geometry_audit,
                args.scaffold_root, args.receptor,
            )
            if any(value is None for value in required_runtime):
                raise MCTSPortfolioAnchorRealizationError(
                    "on-demand terminal replay assets are incomplete"
                )
            replayer = OnDemandTerminalPackingReplayer(
                project_root=args.project_root,
                context_artifact=args.context_artifact,
                verified_context_artifact=args.verified_context_artifact,
                field_artifact=args.field_artifact,
                rotamer_index_artifact=args.rotamer_index_artifact,
                geometry_audit=args.geometry_audit,
                scaffold_root=args.scaffold_root,
                receptor=args.receptor,
                candidate_limit=args.on_demand_candidate_limit,
                cumulative_probability=args.on_demand_cumulative_probability,
            )
        results = []
        for row in sorted(rows, key=lambda value: str(value["candidate_id"])):
''',
    "replayer = OnDemandTerminalPackingReplayer(",
)

replace_once(
    anchor_cli,
    '''            root_view = candidate_packing_root_view(
                row, seed_root=seed_root, verified_context=verified_context,
                packing_context=packing_context,
            )
            realization = evaluate_root_anchor_realization(
                root=root_view, verified_context=verified_context,
                packing_context=packing_context,
                observed_interactions=row["chemistry"]["interaction_inventory"],
            )
''',
    '''            if replayer is None:
                root_view = candidate_packing_root_view(
                    row, seed_root=seed_root, verified_context=verified_context,
                    packing_context=packing_context,
                )
                evaluation_verified_context = verified_context
                evaluation_packing_context = packing_context
                replay_fingerprint = None
            else:
                replayed = replayer.replay(row, seed_root=seed_root)
                root_view = replayed["root"]
                evaluation_verified_context = replayed["verified_context"]
                evaluation_packing_context = replayed["packing_context"]
                replay_fingerprint = replayed["replay_fingerprint"]
            realization = evaluate_root_anchor_realization(
                root=root_view, verified_context=evaluation_verified_context,
                packing_context=evaluation_packing_context,
                observed_interactions=row["chemistry"]["interaction_inventory"],
            )
''',
    'replayed = replayer.replay(row, seed_root=seed_root)',
)

replace_once(
    anchor_cli,
    '''                "terminal_compatible_packing_fingerprints": row[
                    "terminal_compatible_packing_fingerprints"
                ],
                "anchor_realization": realization,
''',
    '''                "terminal_compatible_packing_fingerprints": row[
                    "terminal_compatible_packing_fingerprints"
                ],
                "terminal_packing_evidence_mode": (
                    "ON_DEMAND_DETERMINISTIC_REPLAY"
                    if replayer is not None else "PRECOMPUTED_INVENTORY"
                ),
                "terminal_packing_replay_fingerprint": replay_fingerprint,
                "anchor_realization": realization,
''',
    '"terminal_packing_evidence_mode": (',
)

replace_once(
    anchor_cli,
    '''            "full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),
            "dynamic_sequence_packing_compatibility_status": "VERIFIED",
            "anchor_realization_status": "COMPLETE",
''',
    '''            "full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),
            "dynamic_sequence_packing_compatibility_status": "VERIFIED",
            "terminal_packing_evidence_mode": (
                "ON_DEMAND_DETERMINISTIC_REPLAY"
                if replayer is not None else "PRECOMPUTED_INVENTORY"
            ),
            "anchor_realization_status": "COMPLETE",
''',
    '"full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),\n'
    '            "dynamic_sequence_packing_compatibility_status": "VERIFIED",\n'
    '            "terminal_packing_evidence_mode": (',
)

replace_once(
    cycle,
    '''            "--simultaneous-packing-artifact", paths["simultaneous_packing"],
            "--expected-candidate-count", validity_pass, "--write",
''',
    '''            "--simultaneous-packing-artifact", paths["simultaneous_packing"],
            *([
                "--on-demand-packing",
                "--context-artifact", paths["context"],
                "--field-artifact", paths["field"],
                "--rotamer-index-artifact", on_demand_packing_config[
                    "rotamer_index_artifact"
                ],
                "--geometry-audit", on_demand_packing_config["geometry_audit"],
                "--scaffold-root", paths["scaffold_root"],
                "--receptor", on_demand_packing_config["receptor"],
                "--on-demand-candidate-limit", on_demand_packing_config[
                    "candidate_limit"
                ],
                "--on-demand-cumulative-probability", on_demand_packing_config[
                    "cumulative_probability"
                ],
            ] if on_demand_packing_config.get("enabled", False) else []),
            "--expected-candidate-count", validity_pass, "--write",
''',
    '"--on-demand-cumulative-probability", on_demand_packing_config[',
)
PY
    patch_rc=$?

    if [ "$patch_rc" -eq 0 ]; then
        mkdir -p "$(dirname "$replay")" "$(dirname "$test_file")" "$(dirname "$doc_file")"
        cat > "$replay" <<'PY'
"""Deterministically replay MCTS mutations and materialize terminal packing evidence."""

from __future__ import annotations

import hashlib
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


class OnDemandTerminalReplayError(ValueError):
    pass


class OnDemandTerminalPackingReplayer:
    def __init__(
        self, *, project_root: str | Path, context_artifact: str | Path,
        verified_context_artifact: str | Path, field_artifact: str | Path,
        rotamer_index_artifact: str | Path, geometry_audit: str | Path,
        scaffold_root: str | Path, receptor: str | Path,
        candidate_limit: int = 16, cumulative_probability: float = 0.99,
    ) -> None:
        self.resolver = StaticGeometryResolver(
            project_root=project_root, context_artifact=context_artifact,
            verified_context_artifact=verified_context_artifact,
            field_artifact=field_artifact, scaffold_root=scaffold_root,
            receptor_path=receptor,
        )
        raw = BBDepOnDemandPackingProvider(
            project_root=project_root, resolver=self.resolver,
            context_artifact=context_artifact,
            verified_context_artifact=verified_context_artifact,
            index_artifact=rotamer_index_artifact,
            geometry_audit_artifact=geometry_audit,
            config=OnDemandRotamerPackingConfig(
                maximum_candidates_per_amino_acid=candidate_limit,
                cumulative_probability=cumulative_probability,
            ),
        )
        self.provider = CachedOnDemandPackingProvider(raw)

    def replay(
        self, candidate: Mapping[str, Any], *, seed_root: Mapping[str, Any],
    ) -> dict[str, Any]:
        if str(candidate.get("root_id", "")) != str(seed_root.get("root_id", "")) \
                or str(candidate.get("context_id", "")) != str(seed_root.get("context_id", "")):
            raise OnDemandTerminalReplayError("candidate/root replay identity differs")
        sequence = str(seed_root.get("sequence", ""))
        initial_state = seed_root.get("initial_mcts_state", {})
        remaining = int(initial_state.get("remaining_budget", -1))
        history = candidate.get("mutation_history")
        if not sequence or remaining < 1 or not isinstance(history, list) or not history:
            raise OnDemandTerminalReplayError("candidate replay state is incomplete")
        accumulated: list[tuple[int, str, str]] = []
        decision = None
        for raw_mutation in history:
            if not isinstance(raw_mutation, (list, tuple)) or len(raw_mutation) != 3:
                raise OnDemandTerminalReplayError("candidate mutation history is malformed")
            position, previous, amino_acid = (
                int(raw_mutation[0]), str(raw_mutation[1]), str(raw_mutation[2])
            )
            if remaining < 1 or not 0 <= position < len(sequence) \
                    or sequence[position] != previous:
                raise OnDemandTerminalReplayError(
                    "candidate mutation history cannot be replayed from its seed root"
                )
            request = OnDemandPackingRequest.create(
                context_id=str(candidate["context_id"]),
                scaffold_id=str(candidate["scaffold_id"]),
                pose_id=str(candidate["pose_id"]), current_sequence=sequence,
                position=position, target_amino_acid=amino_acid,
                remaining_budget=remaining, mutation_history=tuple(accumulated),
            )
            decision = self.provider.evaluate(
                request, self.resolver.resolve(str(candidate["context_id"])),
            )
            if not decision.feasible:
                raise OnDemandTerminalReplayError(
                    f"historically accepted mutation failed deterministic replay: {decision.reason}"
                )
            sequence = sequence[:position] + amino_acid + sequence[position + 1:]
            accumulated.append((position, previous, amino_acid))
            remaining -= 1
        if decision is None or sequence != str(candidate.get("sequence", "")):
            raise OnDemandTerminalReplayError("replayed terminal sequence differs")
        expected = tuple(sorted(str(value) for value in candidate.get(
            "terminal_compatible_packing_fingerprints", ()
        )))
        observed = tuple(sorted(decision.packing_fingerprints))
        if not expected or observed != expected:
            raise OnDemandTerminalReplayError(
                "replayed terminal packing fingerprints differ from the search record"
            )
        alternatives = []
        node_by_id: dict[str, Mapping[str, Any]] = {}
        for fingerprint in observed:
            evidence = self.provider.provider.terminal_packing_evidence(
                fingerprint, sequence,
            )
            if str(evidence.get("sequence")) != sequence \
                    or str(evidence.get("context_id")) != str(candidate["context_id"]):
                raise OnDemandTerminalReplayError("terminal packing evidence identity differs")
            alternatives.append({
                "packing_fingerprint": fingerprint,
                "packed_position_count": int(evidence["packed_position_count"]),
                "packing_score": float(evidence["packing_score"]),
                "minimum_inter_sidechain_distance_angstrom": evidence.get(
                    "minimum_inter_sidechain_distance_angstrom"
                ),
                "assignments": list(evidence["assignments"]),
            })
            for node in evidence["nodes"]:
                node_id = str(node["node_id"])
                incumbent = node_by_id.get(node_id)
                if incumbent is not None and canonical(incumbent) != canonical(node):
                    raise OnDemandTerminalReplayError(
                        "runtime packing node identity is conflicting"
                    )
                node_by_id.setdefault(node_id, node)
        for alternative in alternatives:
            for assignment in alternative["assignments"]:
                position = int(assignment["residue_index_zero_based"])
                if sequence[position] != str(assignment["amino_acid"]):
                    raise OnDemandTerminalReplayError(
                        "runtime packing assignment is incompatible with terminal sequence"
                    )
        source_context_id = str(seed_root["source_context_id"])
        root = {
            "root_id": str(seed_root["root_id"]),
            "context_id": str(seed_root["context_id"]),
            "source_context_id": source_context_id,
            "sequence": sequence,
            "compatible_packing_fingerprints": list(observed),
        }
        verified_context = {
            "context_id": str(seed_root["context_id"]),
            "source_context_id": source_context_id,
            "packing_alternatives": alternatives,
        }
        packing_context = {
            "context_id": source_context_id,
            "nodes": [node_by_id[key] for key in sorted(node_by_id)],
        }
        identity = {
            "contract": "on-demand-terminal-packing-replay-v1",
            "candidate_id": str(candidate.get("candidate_id", "")),
            "provider_id": self.provider.provider_id,
            "sequence": sequence,
            "mutation_history": [list(value) for value in accumulated],
            "packing_fingerprints": list(observed),
            "packing_alternatives": alternatives,
        }
        return {
            "root": root, "verified_context": verified_context,
            "packing_context": packing_context,
            "replay_fingerprint": hashlib.sha256(canonical(identity)).hexdigest(),
        }

    def close(self) -> None:
        self.provider.provider.close()
PY

        cat > "$test_file" <<'PY'
from types import SimpleNamespace

import pytest

from foldbindrl.mcts.on_demand_terminal_replay import (
    OnDemandTerminalPackingReplayer, OnDemandTerminalReplayError,
)


class FakeResolver:
    def resolve(self, context_id):
        return context_id


class FakeRaw:
    provider_id = "bbdep2010-on-demand-packing-provider-v1:" + "a" * 64

    def terminal_packing_evidence(self, fingerprint, sequence):
        return {
            "context_id": "ctx", "sequence": "AKA",
            "packed_position_count": 1, "packing_score": 1.0,
            "minimum_inter_sidechain_distance_angstrom": None,
            "assignments": [{
                "residue_index_zero_based": 1, "residue_label": "2",
                "amino_acid": "K", "node_id": "node",
                "candidate_id": "c", "coordinate_fingerprint": "d",
            }],
            "nodes": [{
                "node_id": "node", "residue_label": "2", "amino_acid": "K",
                "passed_interactions": [],
            }],
        }

    def close(self):
        pass


class FakeProvider:
    provider = FakeRaw()
    provider_id = provider.provider_id

    def evaluate(self, request, geometry):
        return SimpleNamespace(feasible=True, packing_fingerprints=("f" * 64,), reason="PASS")


def make_replayer():
    value = object.__new__(OnDemandTerminalPackingReplayer)
    value.resolver = FakeResolver()
    value.provider = FakeProvider()
    return value


def candidate(fingerprint="f" * 64):
    return {
        "candidate_id": "candidate", "root_id": "root", "context_id": "ctx",
        "scaffold_id": "HHH", "pose_id": "pose", "sequence": "AKA",
        "mutation_history": [[1, "A", "K"]],
        "terminal_compatible_packing_fingerprints": [fingerprint],
    }


def root():
    return {
        "root_id": "root", "context_id": "ctx", "source_context_id": "source",
        "sequence": "AAA", "initial_mcts_state": {"remaining_budget": 2},
    }


def test_replay_binds_runtime_evidence_to_terminal_sequence():
    result = make_replayer().replay(candidate(), seed_root=root())
    assert result["root"]["sequence"] == "AKA"
    assert result["root"]["compatible_packing_fingerprints"] == ["f" * 64]
    assert result["verified_context"]["packing_alternatives"][0]["assignments"][0][
        "amino_acid"
    ] == "K"
    assert len(result["replay_fingerprint"]) == 64


def test_replay_rejects_search_runtime_fingerprint_mismatch():
    with pytest.raises(OnDemandTerminalReplayError, match="fingerprints differ"):
        make_replayer().replay(candidate("e" * 64), seed_root=root())
PY

        cat > "$doc_file" <<'MD'
# On-demand Terminal Packing Evidence R1

Stage 117F8 repairs the boundary between Stage 03 on-demand physical-feasibility
search and Stage 13 anchor realization. Historical Stage 104 assumed that every
terminal packing fingerprint belonged to the Stage 69 precomputed inventory. That
assumption is invalid after Stage 117F4 because a real BBDep2010 on-demand packing
decision creates new, sequence-conditioned simultaneous packing fingerprints.

The repair does not weaken validation. Stage 13 deterministically replays every
mutation from the immutable seed root with the same provider configuration. The
replayed final sequence and complete packing-fingerprint inventory must exactly match
the Stage 03 search record. Only then are runtime rotamer assignments, directional
interaction intents and packing scores passed to anchor realization. Any mismatch is
a hard failure.

The failed cycle can resume at Stage 13. Stage 03, ESMFold and Boltz2 artifacts remain
immutable and are not recomputed. Terminal reward, Exactly-once Backup, training loss,
promotion thresholds, Root Dirichlet Noise and Cross-generation Portfolio Exclusion
are unchanged.
MD
    fi

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$provider" "$replay" "$anchor_cli" "$cycle" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - >> "$log_file" 2>&1 <<'PY'
from foldbindrl.mcts.on_demand_terminal_replay import OnDemandTerminalPackingReplayer
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider
print("ON_DEMAND_TERMINAL_REPLAY_IMPORT=PASS")
PY
        import_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$test_file" \
            "$project/tests/unit/mcts/test_portfolio_anchor_realization.py" \
            "$project/tests/unit/mcts/test_on_demand_puct_wiring.py" \
            "$project/tests/unit/orchestration/test_on_demand_learning_cycle_wiring.py" \
            >> "$log_file" 2>&1 || test_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - "$project" >> "$log_file" 2>&1 <<'PY'
import inspect
from pathlib import Path
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider
from foldbindrl.mcts.on_demand_terminal_replay import OnDemandTerminalPackingReplayer

project = Path(__import__('sys').argv[1])
provider = inspect.getsource(BBDepOnDemandPackingProvider)
replay = inspect.getsource(OnDemandTerminalPackingReplayer.replay)
cli = (project / "scripts/data/cache_mcts_portfolio_anchor_realization.py").read_text()
cycle = (project / "scripts/run/run_production_learning_cycle.py").read_text()
checks = {
    "evidence_materialized": "on-demand-terminal-packing-evidence-v1" in provider,
    "fingerprints_exact": "observed != expected" in replay,
    "sequence_exact": "sequence != str(candidate.get" in replay,
    "stage13_flag": '--on-demand-packing' in cli,
    "cycle_stage13_wired": '--on-demand-cumulative-probability' in cycle,
}
if not all(checks.values()):
    raise SystemExit(f"Stage 117F8 static audit failed: {checks}")
print({"status": "PASS", "checks": checks})
PY
        static_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ] \
            || [ "$static_rc" -ne 0 ]; then
        cp -p "$backup/src/foldbindrl/mcts/on_demand_rotamer_packing.py" "$provider" 2>/dev/null || true
        cp -p "$backup/scripts/data/cache_mcts_portfolio_anchor_realization.py" "$anchor_cli" 2>/dev/null || true
        cp -p "$backup/scripts/run/run_production_learning_cycle.py" "$cycle" 2>/dev/null || true
        if grep -qx 'src/foldbindrl/mcts/on_demand_terminal_replay.py' "$backup/CREATED_FILES.txt" 2>/dev/null; then rm -f "$replay"; fi
        if grep -qx 'tests/unit/mcts/test_on_demand_terminal_replay.py' "$backup/CREATED_FILES.txt" 2>/dev/null; then rm -f "$test_file"; fi
        if grep -qx 'docs/architecture/on_demand_terminal_packing_evidence_r1.md' "$backup/CREATED_FILES.txt" 2>/dev/null; then rm -f "$doc_file"; fi
        {
            echo 'STAGE_117F8_STATUS=FAIL'
            echo 'RC=11789'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "STATIC_RC=$static_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 11789
    fi

    chmod 750 "$anchor_cli" "$cycle"
    {
        echo 'STAGE_117F8_STATUS=PASS'
        echo 'ON_DEMAND_TERMINAL_PACKING_EVIDENCE_READY=true'
        echo 'DETERMINISTIC_MUTATION_REPLAY_READY=true'
        echo 'SEARCH_RUNTIME_FINGERPRINT_EXACT_MATCH_READY=true'
        echo 'RUNTIME_ROTAMER_ASSIGNMENT_AND_ANCHOR_INTENT_READY=true'
        echo 'LEGACY_PRECOMPUTED_STAGE13_PATH_PRESERVED=true'
        echo 'FAILED_CYCLE_RESUME_FROM_STAGE13_READY=true'
        echo 'STAGE03_REEXECUTION_REQUIRED=false'
        echo 'ESMFOLD_REEXECUTION_REQUIRED=false'
        echo 'BOLTZ2_REEXECUTION_REQUIRED=false'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
        echo 'TRAINING_LOSS_UNCHANGED=true'
        echo 'PROMOTION_THRESHOLDS_UNCHANGED=true'
        echo "PATCH_RC=$patch_rc"
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "STATIC_RC=$static_rc"
        echo 'ROLLBACK_APPLIED=false'
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
