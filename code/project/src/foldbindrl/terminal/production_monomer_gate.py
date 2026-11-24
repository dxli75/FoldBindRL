"""Frozen production monomer-gate decisions and content-addressed storage."""

from __future__ import annotations

import hashlib
import os
from dataclasses import asdict
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.terminal.structure_reward import MonomerGateMetrics, StructureRewardConfig


PRODUCTION_MONOMER_GATE_CONTRACT = "production-scaffold-conditioned-monomer-gate-v1"


class ProductionMonomerGateError(ValueError):
    pass


def frozen_monomer_config(workplan: Mapping[str, Any]) -> StructureRewardConfig:
    value = workplan.get("metric_config")
    if not isinstance(value, Mapping):
        raise ProductionMonomerGateError("terminal workplan metric configuration is absent")
    try:
        config = StructureRewardConfig(**dict(value))
    except (TypeError, ValueError) as error:
        raise ProductionMonomerGateError(f"invalid frozen metric configuration: {error}") from error
    fingerprint = hashlib.sha256(canonical({
        "contract": "interface-first-structure-metric-config-v1",
        "config": asdict(config),
    })).hexdigest()
    if fingerprint != workplan.get("metric_config_fingerprint"):
        raise ProductionMonomerGateError("frozen metric configuration fingerprint differs")
    return config


def monomer_gate_failures(
    metrics: MonomerGateMetrics, config: StructureRewardConfig,
) -> tuple[str, ...]:
    checks = (
        ("MEAN_PLDDT_BELOW_MINIMUM", metrics.mean_plddt >= config.monomer_mean_plddt_minimum),
        (
            "TOPOLOGY_RETENTION_BELOW_MINIMUM",
            metrics.topology_retention >= config.monomer_topology_retention_minimum,
        ),
        (
            "HELIX_CONTINUITY_BELOW_MINIMUM",
            metrics.helix_continuity >= config.monomer_helix_continuity_minimum,
        ),
        (
            "CORE_CONTACT_RETENTION_BELOW_MINIMUM",
            metrics.core_contact_retention >= config.monomer_core_contact_retention_minimum,
        ),
        (
            "BACKBONE_SIMILARITY_BELOW_MINIMUM",
            metrics.backbone_similarity >= config.monomer_backbone_similarity_minimum,
        ),
        (
            "PREDICTED_HELIX_COUNT_MISMATCH",
            metrics.predicted_helix_count == config.monomer_required_helix_count,
        ),
        (
            "SEVERE_HEAVY_ATOM_CLASH",
            metrics.severe_clash_count <= config.monomer_severe_clash_maximum,
        ),
    )
    return tuple(name for name, passed in checks if not passed)


class ProductionMonomerGateStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "production_monomer_gates"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str, bool]:
        if document.get("contract") != PRODUCTION_MONOMER_GATE_CONTRACT:
            raise ProductionMonomerGateError("unsupported production monomer-gate contract")
        payload = canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise ProductionMonomerGateError("content-addressed monomer-gate collision")
        if not output.exists():
            temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        return output, digest, sha256_file(output) == digest
