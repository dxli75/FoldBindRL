#!/usr/bin/env bash
# FoldBindRL_next Stage 10AO: offline Boltz2 workplan for monomer-gated MCTS candidates.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/97_initialize_mcts_portfolio_boltz2_workplan.log"
    local payload="${log_root}/stage10ao_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -d "$project/src/foldbindrl" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AO_STATUS=FAIL\nRC=970\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 970
    fi
    if [ ! -f "$project/src/foldbindrl/mcts/portfolio_monomer_gate.py" ] || \
       [ ! -f "$project/src/foldbindrl/workers/boltz2_cli_complex.py" ] || \
       [ ! -f "$project/src/foldbindrl/workers/boltz2_complex.py" ] || \
       [ ! -f "$project/scripts/run/run_boltz2_complex_workplan.py" ]; then
        printf 'STAGE_10AO_STATUS=FAIL\nRC=971\nREASON=STAGE_10AN_OR_OFFLINE_BOLTZ2_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 971
    fi

    rm -rf "$payload"
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/data" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture"

    cat >"$payload/src/foldbindrl/mcts/portfolio_boltz2_workplan.py" <<'PY'
"""Build a sequence-deduplicated Boltz2 workplan from passed MCTS monomer gates."""

from __future__ import annotations

import hashlib
from collections import defaultdict
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.mcts.portfolio_monomer_gate import MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT
from foldbindrl.workers.boltz2_complex import BOLTZ2_COMPLEX_WORKPLAN_CONTRACT
from foldbindrl.terminal.structure_reward import complex_cache_key


MCTS_PORTFOLIO_BOLTZ2_WORKPLAN_BRIDGE_CONTRACT = "mcts-portfolio-boltz2-workplan-bridge-v1"


class MCTSPortfolioBoltz2WorkplanError(ValueError):
    pass


def _boltz_config_fingerprint(config: Mapping[str, Any]) -> str:
    return hashlib.sha256(canonical({
        "contract": "boltz2-complex-cli-config-v1",
        "model_version": config["boltz_model_version"],
        "recycling_steps": int(config["boltz_recycling_steps"]),
        "sampling_steps": int(config["boltz_sampling_steps"]),
        "diffusion_samples": int(config["boltz_diffusion_samples"]),
        "msa_policy": "LOCAL_OR_PRECOMPUTED_ONLY_NO_REMOTE_SERVER",
    })).hexdigest()


def build_mcts_portfolio_boltz2_workplan(
    *, gate: Mapping[str, Any], gate_sha256: str,
    metric_source: Mapping[str, Any], metric_source_sha256: str,
    receptor_path: str | Path, receptor_sha256: str,
    receptor_chain_id: str, receptor_sequence: str,
) -> dict[str, Any]:
    if gate.get("contract") != MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT \
            or gate.get("production_monomer_gate_status") != "COMPLETE" \
            or gate.get("real_boltz_execution_status") != "READY_AFTER_MONOMER_GATE":
        raise MCTSPortfolioBoltz2WorkplanError("MCTS portfolio monomer gate is not Boltz-ready")
    if int(gate.get("native_terminal_tree_backup_count", -1)) != 0 \
            or int(gate.get("rl_replay_record_count", -1)) != 0:
        raise MCTSPortfolioBoltz2WorkplanError("monomer gate already contains downstream learning state")
    eligible = gate.get("boltz_eligible_candidates")
    if not isinstance(eligible, Sequence) or isinstance(eligible, (str, bytes)) \
            or len(eligible) != int(gate.get("boltz_prediction_candidate_count", -1)):
        raise MCTSPortfolioBoltz2WorkplanError("Boltz-eligible candidate inventory differs")
    if metric_source.get("contract") != "packing-bound-structure-terminal-workplan-v1" \
            or metric_source.get("target_id") != gate.get("target_id"):
        raise MCTSPortfolioBoltz2WorkplanError("frozen terminal metric source differs")
    config = metric_source.get("config")
    if not isinstance(config, Mapping):
        raise MCTSPortfolioBoltz2WorkplanError("frozen Boltz configuration is absent")
    provider_id = str(config.get("boltz_provider_id", ""))
    model_version = str(config.get("boltz_model_version", ""))
    config_fingerprint = str(metric_source.get("boltz_config_fingerprint", ""))
    if provider_id != "boltz2-cli-complex-v1" or model_version != "boltz2" \
            or _boltz_config_fingerprint(config) != config_fingerprint:
        raise MCTSPortfolioBoltz2WorkplanError("frozen Boltz provider/configuration identity differs")
    path = Path(receptor_path).resolve()
    if not path.is_file() or sha256_file(path) != receptor_sha256 \
            or len(receptor_chain_id) != 1 or not receptor_sequence:
        raise MCTSPortfolioBoltz2WorkplanError("normalized receptor identity is invalid")
    if gate.get("target_id") != metric_source.get("target_id"):
        raise MCTSPortfolioBoltz2WorkplanError("target identity differs")

    by_sequence: dict[str, list[Mapping[str, Any]]] = defaultdict(list)
    seen_candidates: set[str] = set()
    for candidate in eligible:
        candidate_id = str(candidate.get("candidate_id", ""))
        sequence = str(candidate.get("sequence", ""))
        if len(candidate_id) != 64 or candidate_id in seen_candidates \
                or candidate.get("gate_status") != "PASS" \
                or candidate.get("boltz_submission_eligible") is not True \
                or not sequence:
            raise MCTSPortfolioBoltz2WorkplanError("eligible candidate identity or status differs")
        seen_candidates.add(candidate_id)
        by_sequence[sequence].append(candidate)

    tasks = []
    for sequence in sorted(by_sequence):
        candidates = by_sequence[sequence]
        base_key = complex_cache_key(
            receptor_sha256=receptor_sha256, binder_sequence=sequence,
            provider_id=provider_id, model_version=model_version,
            config_fingerprint=config_fingerprint,
        )
        root_ids = sorted({str(value["root_id"]) for value in candidates})
        candidate_ids = sorted(str(value["candidate_id"]) for value in candidates)
        if not root_ids or any(len(value) != 64 for value in root_ids):
            raise MCTSPortfolioBoltz2WorkplanError("Boltz task root identity is invalid")
        tasks.append({
            "task_id": base_key, "request_cache_key": base_key,
            "root_ids": root_ids, "candidate_ids": candidate_ids,
            "receptor_resource": {
                "path": str(path), "sha256": receptor_sha256,
                "source_chain_id": receptor_chain_id, "boltz_chain_id": "A",
                "sequence": receptor_sequence, "sequence_length": len(receptor_sequence),
            },
            "binder_resource": {
                "boltz_chain_id": "B", "sequence": sequence,
                "sequence_length": len(sequence),
            },
            "provider_id": provider_id, "model_version": model_version,
            "config_fingerprint": config_fingerprint,
            "recycling_steps": int(config["boltz_recycling_steps"]),
            "sampling_steps": int(config["boltz_sampling_steps"]),
            "diffusion_samples": int(config["boltz_diffusion_samples"]),
            "prediction_status": "PENDING_RUNTIME_CONTRACT",
        })
    core = {
        "contract": BOLTZ2_COMPLEX_WORKPLAN_CONTRACT,
        "bridge_contract": MCTS_PORTFOLIO_BOLTZ2_WORKPLAN_BRIDGE_CONTRACT,
        "target_id": gate["target_id"],
        "mcts_portfolio_monomer_gate_sha256": gate_sha256,
        "metric_source_workplan_sha256": metric_source_sha256,
        "source_portfolio_sha256": gate["source_portfolio_sha256"],
        "source_search_path_terminal_count": len(eligible),
        "receptor_sha256": receptor_sha256,
        "provider_id": provider_id, "model_version": model_version,
        "config_fingerprint": config_fingerprint,
        "task_count": len(tasks),
        "eligible_candidate_count": len(eligible),
        "eligible_root_count": len({root for task in tasks for root in task["root_ids"]}),
        "tasks": tasks, "sequence_deduplication_ready": True,
        "input_schema_status": "AUDITED_BOLTZ2_2_1_OFFLINE_EMPTY_MSA",
        "execution_status": "PENDING", "real_boltz_called": False,
        "native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0,
        "production_mcts_eligible": False, "production_rl_training_eligible": False,
    }
    return {**core, "workplan_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
PY

    cat >"$payload/scripts/data/build_mcts_portfolio_boltz2_workplan.py" <<'PY'
#!/usr/bin/env python3
"""Build an offline Boltz2 workplan for passed MCTS portfolio candidates."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from Bio.Data.PDBData import protein_letters_3to1

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.mcts.portfolio_boltz2_workplan import (
    MCTSPortfolioBoltz2WorkplanError,
    build_mcts_portfolio_boltz2_workplan,
)
from foldbindrl.mcts.portfolio_monomer_gate import MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT
from foldbindrl.workers.boltz2_complex import Boltz2ComplexWorkplanStore


def _chain_sequence(loaded, chain_id: str) -> str:
    if chain_id not in loaded.first_model:
        raise MCTSPortfolioBoltz2WorkplanError("normalized receptor chain is absent")
    values = []
    for residue in loaded.first_model[chain_id]:
        if str(residue.id[0]).strip():
            continue
        value = protein_letters_3to1.get(str(residue.resname).strip().upper())
        if value is None:
            raise MCTSPortfolioBoltz2WorkplanError("normalized receptor has unsupported residue")
        values.append(value)
    if not values:
        raise MCTSPortfolioBoltz2WorkplanError("normalized receptor sequence is empty")
    return "".join(values)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--monomer-gate-artifact", required=True, type=Path)
    parser.add_argument("--metric-source-workplan", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        gate_path, gate = load_content_addressed(
            args.monomer_gate_artifact, MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT,
        )
        metric_path, metric_source = load_content_addressed(
            args.metric_source_workplan, "packing-bound-structure-terminal-workplan-v1",
        )
        manifest = json.loads(args.target_manifest.resolve().read_bytes())
        normalized = manifest["normalized_receptor"]
        resources = args.project_root.resolve() / "resources"
        receptor = (resources / str(normalized["path"])).resolve()
        if not receptor.is_relative_to(resources):
            raise MCTSPortfolioBoltz2WorkplanError("normalized receptor path escapes resources")
        sequence = _chain_sequence(StructureLoader().load(receptor), str(normalized["chain_id"]))
        document = build_mcts_portfolio_boltz2_workplan(
            gate=gate, gate_sha256=gate_path.stem,
            metric_source=metric_source, metric_source_sha256=metric_path.stem,
            receptor_path=receptor, receptor_sha256=str(normalized["sha256"]),
            receptor_chain_id=str(normalized["chain_id"]), receptor_sequence=sequence,
        )
        if args.expected_candidate_count \
                and document["eligible_candidate_count"] != args.expected_candidate_count:
            raise MCTSPortfolioBoltz2WorkplanError("eligible candidate count differs from expectation")
        cache_path = artifact_sha = None
        verified = False
        if args.write:
            cache_path, artifact_sha, verified = Boltz2ComplexWorkplanStore(
                args.project_root,
            ).write(document)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "workplan_fingerprint": document["workplan_fingerprint"],
            "eligible_candidate_count": document["eligible_candidate_count"],
            "eligible_root_count": document["eligible_root_count"],
            "task_count": document["task_count"],
            "sequence_deduplication_count": (
                document["eligible_candidate_count"] - document["task_count"]
            ),
            "receptor_sequence_length": len(sequence),
            "input_schema_status": document["input_schema_status"],
            "execution_status": "PENDING_GPU3_OFFLINE_BOLTZ2",
            "native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "roundtrip_verified": verified,
        }, sort_keys=True, separators=(",", ":")))
        return 0
    except (MCTSPortfolioBoltz2WorkplanError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"reason": str(error), "status": "FAIL"}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/mcts/test_portfolio_boltz2_workplan.py" <<'PY'
from dataclasses import asdict

from foldbindrl.mcts.portfolio_boltz2_workplan import (
    _boltz_config_fingerprint,
    build_mcts_portfolio_boltz2_workplan,
)
from foldbindrl.terminal.production_workplan import ProductionTerminalWorkplanConfig


def test_boltz_workplan_deduplicates_sequence_and_preserves_candidates(tmp_path):
    receptor = tmp_path / "receptor.pdb"
    receptor.write_text("MODEL\n", encoding="utf-8")
    import hashlib
    receptor_sha = hashlib.sha256(receptor.read_bytes()).hexdigest()
    config = ProductionTerminalWorkplanConfig()
    metric = {
        "contract": "packing-bound-structure-terminal-workplan-v1",
        "target_id": "target", "config": asdict(config),
        "boltz_config_fingerprint": _boltz_config_fingerprint(asdict(config)),
    }
    base = {
        "sequence": "ACDE", "gate_status": "PASS", "boltz_submission_eligible": True,
    }
    gate = {
        "contract": "mcts-portfolio-scaffold-conditioned-monomer-gate-v1",
        "target_id": "target", "source_portfolio_sha256": "a" * 64,
        "production_monomer_gate_status": "COMPLETE",
        "real_boltz_execution_status": "READY_AFTER_MONOMER_GATE",
        "native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0,
        "boltz_prediction_candidate_count": 2,
        "boltz_eligible_candidates": [
            {**base, "candidate_id": "b" * 64, "root_id": "c" * 64},
            {**base, "candidate_id": "d" * 64, "root_id": "e" * 64},
        ],
    }
    result = build_mcts_portfolio_boltz2_workplan(
        gate=gate, gate_sha256="f" * 64,
        metric_source=metric, metric_source_sha256="1" * 64,
        receptor_path=receptor, receptor_sha256=receptor_sha,
        receptor_chain_id="A", receptor_sequence="ACDE",
    )
    assert result["task_count"] == 1
    assert result["tasks"][0]["candidate_ids"] == ["b" * 64, "d" * 64]
    assert result["tasks"][0]["root_ids"] == ["c" * 64, "e" * 64]
    assert result["execution_status"] == "PENDING"
PY

    cat >"$payload/docs/architecture/mcts_portfolio_boltz2_workplan.md" <<'MD'
# MCTS portfolio offline Boltz2 workplan

Stage 10AO converts only scaffold-conditioned monomer-gate PASS candidates into
Boltz2 receptor–binder prediction tasks. Tasks are deduplicated by binder sequence
because the Boltz input is receptor sequence plus binder sequence; candidate, root
and search-path provenance remains in the workplan for later native backup mapping.

The stage reuses the frozen Boltz configuration, audited Boltz 2.2.1 CLI, explicit
empty-MSA policy, immutable offline model assets and GPU3 executor. It performs no
prediction, reward, MCTS backup or RL replay write by itself.
MD

    mkdir -p "$project/src/foldbindrl/mcts" "$project/scripts/data" \
        "$project/tests/unit/mcts" "$project/docs/architecture"
    install -m 0644 "$payload/src/foldbindrl/mcts/portfolio_boltz2_workplan.py" \
        "$project/src/foldbindrl/mcts/portfolio_boltz2_workplan.py"
    install -m 0750 "$payload/scripts/data/build_mcts_portfolio_boltz2_workplan.py" \
        "$project/scripts/data/build_mcts_portfolio_boltz2_workplan.py"
    install -m 0644 "$payload/tests/unit/mcts/test_portfolio_boltz2_workplan.py" \
        "$project/tests/unit/mcts/test_portfolio_boltz2_workplan.py"
    install -m 0644 "$payload/docs/architecture/mcts_portfolio_boltz2_workplan.md" \
        "$project/docs/architecture/mcts_portfolio_boltz2_workplan.md"

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/mcts/test_portfolio_boltz2_workplan.py" \
        "$project/tests/unit/workers/test_boltz2_cli_complex.py" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AO_STATUS=FAIL\nRC=972\nTEST_RC=%s\nREASON=PORTFOLIO_BOLTZ2_WORKPLAN_OR_RUNTIME_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 972
    fi
    printf '%s\n' \
        'STAGE_10AO_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'MONOMER_GATE_PASS_ONLY_BOLTZ_WORKPLAN_READY=true' \
        'BINDER_SEQUENCE_DEDUPLICATION_READY=true' \
        'CANDIDATE_ROOT_SEARCH_PROVENANCE_PRESERVED=true' \
        'FROZEN_BOLTZ2_CONFIGURATION_REUSED=true' \
        'EXPLICIT_OFFLINE_ASSET_CONTRACT_REUSED=true' \
        'GPU3_BOLTZ2_EXECUTION_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
