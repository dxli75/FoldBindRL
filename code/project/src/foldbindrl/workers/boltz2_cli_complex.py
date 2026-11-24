"""Runtime-bound, cache-first Boltz2 CLI complex evidence."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file


BOLTZ2_RUNTIME_CONTRACT = "boltz2-cli-runtime-policy-v1"
BOLTZ2_EVIDENCE_CONTRACT = "boltz2-complex-prediction-evidence-v1"
BOLTZ2_RUN_CONTRACT = "boltz2-complex-batch-run-v1"
BOLTZ2_OFFLINE_ASSET_CONTRACT = "boltz2-offline-runtime-assets-v1"


class Boltz2CLIError(ValueError):
    pass


def audit_boltz2_offline_assets(cache_root: str | Path) -> dict[str, Any]:
    root = Path(cache_root).expanduser().resolve()
    if not root.is_dir():
        raise Boltz2CLIError("Boltz offline cache root is absent")
    required = {
        "mols_archive_sha256": root / "mols.tar",
        "structure_checkpoint_sha256": root / "boltz2_conf.ckpt",
        "affinity_checkpoint_sha256": root / "boltz2_aff.ckpt",
    }
    for name, path in required.items():
        if not path.is_file() or path.stat().st_size < 1:
            raise Boltz2CLIError(f"required offline Boltz asset is absent or empty: {path}")
    mols = root / "mols"
    if not mols.is_dir():
        raise Boltz2CLIError("extracted Boltz mols directory is absent")
    inventory = []
    for path in sorted((value for value in mols.rglob("*") if value.is_file()), key=str):
        inventory.append({"path": path.relative_to(mols).as_posix(), "size": path.stat().st_size})
    if not inventory:
        raise Boltz2CLIError("extracted Boltz mols directory is empty")
    hashes = {name: sha256_file(path) for name, path in required.items()}
    mols_inventory_sha256 = hashlib.sha256(canonical(inventory)).hexdigest()
    core = {
        "contract": BOLTZ2_OFFLINE_ASSET_CONTRACT,
        **hashes,
        "mols_inventory_sha256": mols_inventory_sha256,
        "mols_file_count": len(inventory),
        "mols_total_bytes": sum(value["size"] for value in inventory),
    }
    return {
        **core,
        "cache_root": str(root),
        "offline_asset_fingerprint": hashlib.sha256(canonical(core)).hexdigest(),
    }


@dataclass(frozen=True)
class Boltz2RuntimePolicy:
    provider_id: str
    model_version: str
    installed_boltz_version: str
    base_config_fingerprint: str
    recycling_steps: int
    sampling_steps: int
    diffusion_samples: int
    offline_asset_fingerprint: str
    mols_archive_sha256: str
    structure_checkpoint_sha256: str
    affinity_checkpoint_sha256: str
    mols_inventory_sha256: str
    input_schema_version: int = 1
    output_format: str = "mmcif"
    msa_policy: str = "EXPLICIT_EMPTY_BOTH_CHAINS"
    use_msa_server: bool = False
    max_parallel_samples: int = 1
    random_seed: int = 42
    step_scale: float = 1.5
    use_potentials: bool = False
    affinity_property_requested: bool = False

    def validate(self) -> None:
        if self.provider_id != "boltz2-cli-complex-v1" or self.model_version != "boltz2":
            raise Boltz2CLIError("Boltz provider or model identity differs")
        if self.installed_boltz_version != "2.2.1":
            raise Boltz2CLIError("this executor is frozen to installed Boltz 2.2.1")
        if len(self.base_config_fingerprint) != 64:
            raise Boltz2CLIError("base Boltz configuration fingerprint is invalid")
        asset_hashes = (self.offline_asset_fingerprint, self.mols_archive_sha256,
                        self.structure_checkpoint_sha256, self.affinity_checkpoint_sha256,
                        self.mols_inventory_sha256)
        if any(len(value) != 64 for value in asset_hashes):
            raise Boltz2CLIError("offline Boltz asset identity is invalid")
        if min(self.recycling_steps, self.sampling_steps, self.diffusion_samples) < 1:
            raise Boltz2CLIError("Boltz sampling configuration must be positive")
        if self.input_schema_version != 1 or self.output_format != "mmcif":
            raise Boltz2CLIError("Boltz input schema or output format differs")
        if self.msa_policy != "EXPLICIT_EMPTY_BOTH_CHAINS" or self.use_msa_server:
            raise Boltz2CLIError("this stage permits only explicit offline empty-MSA inference")
        if self.max_parallel_samples != 1 or self.random_seed < 0 \
                or self.step_scale != 1.5 or self.use_potentials:
            raise Boltz2CLIError("Boltz parallelism or random seed differs")
        if self.affinity_property_requested:
            raise Boltz2CLIError("affinity-property prediction is outside this structural stage")

    @property
    def fingerprint(self) -> str:
        self.validate()
        core = {"contract": BOLTZ2_RUNTIME_CONTRACT, **asdict(self)}
        return hashlib.sha256(canonical(core)).hexdigest()


def runtime_request_key(base_request_key: str, runtime_fingerprint: str) -> str:
    if len(base_request_key) != 64 or len(runtime_fingerprint) != 64:
        raise Boltz2CLIError("base request key or runtime fingerprint is invalid")
    return hashlib.sha256(canonical({
        "contract": "boltz2-runtime-request-key-v1",
        "base_request_key": base_request_key,
        "runtime_fingerprint": runtime_fingerprint,
    })).hexdigest()


def boltz_yaml(receptor_sequence: str, binder_sequence: str) -> bytes:
    allowed = set("ACDEFGHIKLMNPQRSTVWY")
    if not receptor_sequence or not binder_sequence \
            or set(receptor_sequence) - allowed or set(binder_sequence) - allowed:
        raise Boltz2CLIError("Boltz protein sequence contains unsupported residues")
    text = (
        "version: 1\n"
        "sequences:\n"
        "  - protein:\n"
        "      id: A\n"
        f"      sequence: {receptor_sequence}\n"
        "      msa: empty\n"
        "  - protein:\n"
        "      id: B\n"
        f"      sequence: {binder_sequence}\n"
        "      msa: empty\n"
    )
    return text.encode("utf-8")


class Boltz2EvidenceStore:
    def __init__(self, project_root: str | Path) -> None:
        self.project_root = Path(project_root).resolve()
        cache = self.project_root / "cache"
        self.record_root = cache / "boltz2_complex_predictions"
        self.structure_root = cache / "boltz2_complex_structures"
        self.confidence_root = cache / "boltz2_complex_confidence"

    def _paths(self, key: str) -> tuple[Path, Path, Path]:
        if len(key) != 64:
            raise Boltz2CLIError("runtime request key is invalid")
        return (
            self.record_root / f"{key}.json",
            self.structure_root / f"{key}.cif",
            self.confidence_root / f"{key}.json",
        )

    @staticmethod
    def _atomic_bytes(path: Path, payload: bytes) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        if path.exists():
            if path.read_bytes() != payload:
                raise Boltz2CLIError(f"content-addressed collision: {path}")
            return
        temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, path)

    def store(
        self,
        *,
        runtime_key: str,
        source_structure: str | Path,
        confidence: Mapping[str, Any],
        document: Mapping[str, Any],
    ) -> dict[str, Any]:
        record_path, structure_path, confidence_path = self._paths(runtime_key)
        if document.get("contract") != BOLTZ2_EVIDENCE_CONTRACT \
                or document.get("runtime_request_key") != runtime_key:
            raise Boltz2CLIError("Boltz evidence contract or runtime key differs")
        structure_bytes = Path(source_structure).resolve().read_bytes()
        confidence_bytes = canonical(confidence)
        structure_sha = hashlib.sha256(structure_bytes).hexdigest()
        confidence_sha = hashlib.sha256(confidence_bytes).hexdigest()
        self._atomic_bytes(structure_path, structure_bytes)
        self._atomic_bytes(confidence_path, confidence_bytes)
        complete = {
            **document,
            "structure_path": str(structure_path.relative_to(self.project_root)),
            "structure_sha256": structure_sha,
            "confidence_path": str(confidence_path.relative_to(self.project_root)),
            "confidence_sha256": confidence_sha,
        }
        self._atomic_bytes(record_path, canonical(complete))
        loaded = self.load(runtime_key)
        if loaded is None:
            raise Boltz2CLIError("Boltz evidence roundtrip verification failed")
        return loaded

    def load(self, runtime_key: str) -> dict[str, Any] | None:
        record_path, structure_path, confidence_path = self._paths(runtime_key)
        if not record_path.is_file():
            return None
        try:
            document = json.loads(record_path.read_bytes())
        except (json.JSONDecodeError, OSError) as error:
            raise Boltz2CLIError(f"invalid cached Boltz evidence: {error}") from error
        if document.get("contract") != BOLTZ2_EVIDENCE_CONTRACT \
                or document.get("runtime_request_key") != runtime_key:
            raise Boltz2CLIError("cached Boltz evidence identity differs")
        if not structure_path.is_file() or not confidence_path.is_file() \
                or sha256_file(structure_path) != document.get("structure_sha256") \
                or sha256_file(confidence_path) != document.get("confidence_sha256"):
            raise Boltz2CLIError("cached Boltz evidence payload hash differs")
        return document


def write_boltz2_run(
    project_root: str | Path, document: Mapping[str, Any],
) -> tuple[Path, str, bool]:
    if document.get("contract") != BOLTZ2_RUN_CONTRACT:
        raise Boltz2CLIError("unsupported Boltz2 run contract")
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = Path(project_root).resolve() / "cache" / "boltz2_complex_runs"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise Boltz2CLIError("content-addressed Boltz2 run collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest
