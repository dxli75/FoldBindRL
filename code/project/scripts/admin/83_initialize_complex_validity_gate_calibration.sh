#!/usr/bin/env bash
# FoldBindRL_next Stage 10AC: non-compensatory complex-validity gate calibration.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/83_initialize_complex_validity_gate_calibration.log"
    local payload="${log_root}/foldbindrl_stage10ac_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10AC_STATUS=FAIL\nRC=831\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 831
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AC_STATUS=FAIL\nRC=832\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 832
    fi
    if [ ! -f "$project/src/foldbindrl/evaluators/boltz2_complex_interface.py" ] || \
       [ ! -f "$project/src/foldbindrl/terminal/structure_reward.py" ]; then
        printf 'STAGE_10AC_STATUS=FAIL\nRC=833\nREASON=STAGE_10AB_OR_STRUCTURE_REWARD_CONTRACT_MISSING\nLOG=%s\n' "$log_file"
        return 833
    fi
    mkdir -p "$project/src/foldbindrl/evaluators" "$project/scripts/data" \
        "$project/tests/unit/evaluators" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || {
        printf 'STAGE_10AC_STATUS=FAIL\nRC=834\nREASON=PROJECT_DESTINATION_DIRECTORY_CREATION_FAILED\nLOG=%s\n' "$log_file"
        return 834
    }
    if [ -e "$payload" ]; then
        printf 'STAGE_10AC_STATUS=FAIL\nRC=834\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 834
    fi
    mkdir -p "$payload/src/foldbindrl/evaluators" "$payload/scripts/data" \
        "$payload/tests/unit/evaluators" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 834

    cat >"$payload/src/foldbindrl/evaluators/complex_validity_gate.py" <<'PY'
"""Non-compensatory validity gate over observed Boltz complex evidence."""

from __future__ import annotations

import hashlib
from collections.abc import Mapping
from dataclasses import asdict, dataclass
from typing import Any

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.terminal.structure_reward import StructureRewardConfig


COMPLEX_VALIDITY_DECISION_CONTRACT = "boltz2-complex-validity-decision-v1"


class ComplexValidityError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class ComplexValidityGateConfig:
    prediction_confidence_minimum: float = 0.50
    interface_confidence_minimum: float = 0.45
    interface_contact_minimum: int = 6
    severe_inter_chain_clash_maximum: int = 0
    contacted_target_patch_residue_minimum: int = 1
    interface_confidence_mapping: str = "MIN_IPTM_AND_PROTEIN_IPTM"

    def validate(self) -> None:
        for value in (self.prediction_confidence_minimum, self.interface_confidence_minimum):
            if not 0.0 <= value <= 1.0:
                raise ComplexValidityError("confidence thresholds must be in [0, 1]")
        if self.interface_contact_minimum < 1 \
                or self.severe_inter_chain_clash_maximum < 0 \
                or self.contacted_target_patch_residue_minimum < 1:
            raise ComplexValidityError("complex validity count thresholds are invalid")
        if self.interface_confidence_mapping != "MIN_IPTM_AND_PROTEIN_IPTM":
            raise ComplexValidityError("unsupported interface-confidence mapping")
        inherited = StructureRewardConfig()
        if self.prediction_confidence_minimum != inherited.complex_prediction_confidence_minimum \
                or self.interface_confidence_minimum != inherited.complex_interface_confidence_minimum \
                or self.interface_contact_minimum != inherited.complex_interface_contact_minimum \
                or self.severe_inter_chain_clash_maximum != inherited.complex_severe_chain_clash_maximum:
            raise ComplexValidityError("validity thresholds drift from the installed terminal contract")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return hashlib.sha256(canonical({
            "contract": "complex-validity-gate-config-v1", **asdict(self),
        })).hexdigest()


def evaluate_complex_validity(
    evidence: Mapping[str, Any],
    *,
    config: ComplexValidityGateConfig | None = None,
) -> dict[str, Any]:
    cfg = config or ComplexValidityGateConfig()
    cfg.validate()
    try:
        confidence = evidence["confidence_summary"]
        geometry = evidence["geometry"]
        prediction_confidence = float(confidence["confidence_score"])
        iptm = float(confidence["iptm"])
        protein_iptm = float(confidence["protein_iptm"])
        interface_confidence = min(iptm, protein_iptm)
        contact_count = int(geometry["contact_residue_pair_count"])
        clash_count = int(geometry["severe_inter_chain_clash_atom_pair_count"])
        patch_contact_count = int(geometry["contacted_target_patch_residue_count"])
        patch_coverage = float(geometry["target_patch_coverage"])
    except (KeyError, TypeError, ValueError) as error:
        raise ComplexValidityError(f"complex evidence metric is missing or invalid: {error}") from error
    values = (prediction_confidence, iptm, protein_iptm, interface_confidence, patch_coverage)
    if any(not 0.0 <= value <= 1.0 for value in values) \
            or min(contact_count, clash_count, patch_contact_count) < 0:
        raise ComplexValidityError("complex evidence metric is outside its valid domain")
    reasons = []
    if prediction_confidence < cfg.prediction_confidence_minimum:
        reasons.append("PREDICTION_CONFIDENCE_BELOW_MINIMUM")
    if interface_confidence < cfg.interface_confidence_minimum:
        reasons.append("INTERFACE_CONFIDENCE_BELOW_MINIMUM")
    if contact_count < cfg.interface_contact_minimum:
        reasons.append("INTERFACE_CONTACT_COUNT_BELOW_MINIMUM")
    if clash_count > cfg.severe_inter_chain_clash_maximum:
        reasons.append("SEVERE_INTER_CHAIN_CLASH")
    if patch_contact_count < cfg.contacted_target_patch_residue_minimum:
        reasons.append("NO_TARGET_PATCH_CONTACT")
    core = {
        "contract": COMPLEX_VALIDITY_DECISION_CONTRACT,
        "runtime_request_key": str(evidence["runtime_request_key"]),
        "config_fingerprint": cfg.fingerprint,
        "prediction_confidence": prediction_confidence,
        "iptm": iptm,
        "protein_iptm": protein_iptm,
        "interface_confidence": interface_confidence,
        "interface_contact_count": contact_count,
        "severe_inter_chain_clash_count": clash_count,
        "contacted_target_patch_residue_count": patch_contact_count,
        "target_patch_coverage": patch_coverage,
        "validity_status": "PASS" if not reasons else "FAIL",
        "failure_reasons": reasons,
        "non_compensatory": True,
        "score_is_affinity": False,
    }
    return {**core, "decision_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
PY

    cat >"$payload/scripts/data/cache_complex_validity_gate.py" <<'PY'
#!/usr/bin/env python3
"""Apply the frozen validity-only gate to Stage 10AB interface evidence."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.evaluators.complex_validity_gate import (
    ComplexValidityError, ComplexValidityGateConfig, evaluate_complex_validity,
)


CONTRACT = "boltz2-complex-validity-gate-collection-v1"


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "complex_validity_gates"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ComplexValidityError("content-addressed complex-validity collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--interface-evidence-artifact", required=True, type=Path)
    parser.add_argument("--expected-record-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        source_path, source = load_content_addressed(
            args.interface_evidence_artifact,
            "boltz2-complex-interface-evidence-collection-v1",
        )
        records = source.get("results")
        if not isinstance(records, list) \
                or len(records) != int(source.get("record_count", -1)) \
                or source.get("complex_interface_geometry_status") != "COMPLETE":
            raise ComplexValidityError("complex-interface evidence is incomplete")
        if args.expected_record_count > 0 and len(records) != args.expected_record_count:
            raise ComplexValidityError("complex-interface record count differs")
        if int(source.get("mcts_backup_count", -1)) != 0 \
                or int(source.get("rl_replay_record_count", -1)) != 0:
            raise ComplexValidityError("upstream interface evidence contains learning state")
        config = ComplexValidityGateConfig()
        decisions = [evaluate_complex_validity(value, config=config) for value in records]
        if len({value["runtime_request_key"] for value in decisions}) != len(decisions):
            raise ComplexValidityError("complex-validity decision identity is duplicated")
        failures = Counter(
            reason for value in decisions for reason in value["failure_reasons"]
        )
        passing = [value for value in decisions if value["validity_status"] == "PASS"]
        interface_confidences = [value["interface_confidence"] for value in decisions]
        document = {
            "contract": CONTRACT,
            "target_id": source["target_id"],
            "source_interface_evidence_sha256": source_path.stem,
            "source_boltz_run_sha256": source["source_boltz_run_sha256"],
            "target_registry_fingerprint": source["target_registry_fingerprint"],
            "target_patch_fingerprint": source["target_patch_fingerprint"],
            "gate_config": config.__dict__ if hasattr(config, "__dict__") else {
                name: getattr(config, name) for name in config.__dataclass_fields__
            },
            "gate_config_fingerprint": config.fingerprint,
            "candidate_count": len(decisions),
            "validity_pass_count": len(passing),
            "validity_fail_count": len(decisions) - len(passing),
            "failure_reason_counts": dict(sorted(failures.items())),
            "interface_confidence_minimum": min(interface_confidences),
            "interface_confidence_median": statistics.median(interface_confidences),
            "interface_confidence_maximum": max(interface_confidences),
            "eligible_runtime_request_keys": sorted(value["runtime_request_key"] for value in passing),
            "decisions": decisions,
            "threshold_policy": "INSTALLED_STRUCTURE_REWARD_VALIDITY_THRESHOLDS_PLUS_ONE_PATCH_CONTACT",
            "thresholds_frozen_for_validity_gate": True,
            "thresholds_frozen_for_terminal_reward": False,
            "gate_semantics": "NON_COMPENSATORY_COMPLEX_VALIDITY_NOT_AFFINITY",
            "interface_chemistry_status": "PENDING",
            "terminal_reward_status": "PENDING_INTERFACE_CHEMISTRY_AND_METRIC_MAPPING",
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "validity_pass_count": document["validity_pass_count"],
            "validity_fail_count": document["validity_fail_count"],
            "failure_reason_counts": document["failure_reason_counts"],
            "interface_confidence_minimum": document["interface_confidence_minimum"],
            "interface_confidence_median": document["interface_confidence_median"],
            "interface_confidence_maximum": document["interface_confidence_maximum"],
            "thresholds_frozen_for_validity_gate": True,
            "thresholds_frozen_for_terminal_reward": False,
            "interface_chemistry_status": "PENDING",
            "terminal_reward_status": document["terminal_reward_status"],
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ComplexValidityError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/evaluators/test_complex_validity_gate.py" <<'PY'
from foldbindrl.evaluators.complex_validity_gate import evaluate_complex_validity


def _evidence(*, clashes=0, patch_contacts=2, confidence=0.8, iptm=0.7, contacts=20):
    return {
        "runtime_request_key": "a" * 64,
        "confidence_summary": {
            "confidence_score": confidence,
            "iptm": iptm,
            "protein_iptm": iptm + 0.05,
        },
        "geometry": {
            "contact_residue_pair_count": contacts,
            "severe_inter_chain_clash_atom_pair_count": clashes,
            "contacted_target_patch_residue_count": patch_contacts,
            "target_patch_coverage": patch_contacts / 18,
        },
    }


def test_valid_complex_passes_without_affinity_claim():
    value = evaluate_complex_validity(_evidence())
    assert value["validity_status"] == "PASS"
    assert value["interface_confidence"] == 0.7
    assert value["score_is_affinity"] is False


def test_severe_clash_is_non_compensatory():
    value = evaluate_complex_validity(_evidence(clashes=1, confidence=0.99, iptm=0.99))
    assert value["validity_status"] == "FAIL"
    assert "SEVERE_INTER_CHAIN_CLASH" in value["failure_reasons"]


def test_no_target_patch_contact_fails():
    value = evaluate_complex_validity(_evidence(patch_contacts=0))
    assert value["validity_status"] == "FAIL"
    assert "NO_TARGET_PATCH_CONTACT" in value["failure_reasons"]
PY

    cat >"$payload/docs/architecture/complex_validity_gate_calibration.md" <<'MD'
# Complex-validity gate calibration

This stage separates physical validity from reward. The installed terminal
contract supplies the confidence, contact and clash limits; Stage 10AC adds the
minimal target-specific requirement that at least one registered patch residue
must be contacted. High confidence cannot compensate for a severe inter-chain
clash or a complex that completely misses the requested target patch.

For a protein-protein complex, interface confidence is conservatively mapped to
the minimum of native Boltz `iptm` and `protein_iptm`. This mapping is explicitly
fingerprinted. It is a validity signal, not affinity and not a calibrated reward.

Passing candidates remain pending interface-chemistry evaluation. No MCTS
backup and no RL replay record may be written by this stage.
MD

    install -m 0644 "$payload/src/foldbindrl/evaluators/complex_validity_gate.py" \
        "$project/src/foldbindrl/evaluators/complex_validity_gate.py" >>"$log_file" 2>&1 || return 835
    install -m 0750 "$payload/scripts/data/cache_complex_validity_gate.py" \
        "$project/scripts/data/cache_complex_validity_gate.py" >>"$log_file" 2>&1 || return 835
    install -m 0644 "$payload/tests/unit/evaluators/test_complex_validity_gate.py" \
        "$project/tests/unit/evaluators/test_complex_validity_gate.py" >>"$log_file" 2>&1 || return 835
    install -m 0644 "$payload/docs/architecture/complex_validity_gate_calibration.md" \
        "$project/docs/architecture/complex_validity_gate_calibration.md" >>"$log_file" 2>&1 || return 835

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AC_STATUS=FAIL\nRC=836\nTEST_RC=%s\nREASON=COMPLEX_VALIDITY_GATE_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 836
    fi
    printf '%s\n' \
        'STAGE_10AC_STATUS=PASS' \
        'RC=0' \
        "PROJECT=$project" \
        "PYTHON=$python_bin" \
        'NON_COMPENSATORY_COMPLEX_VALIDITY_GATE_READY=true' \
        'NATIVE_BOLTZ_INTERFACE_CONFIDENCE_MAPPING_READY=true' \
        'TARGET_PATCH_CONTACT_GATE_READY=true' \
        'VALIDITY_THRESHOLDS_FROZEN=true' \
        'INTERFACE_CHEMISTRY_PENDING=true' \
        'TERMINAL_REWARD_THRESHOLDS_FROZEN=false' \
        'MCTS_BACKUP_COUNT=0' \
        'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" \
        "LOG=$log_file"
}

main "$@"
exit $?
