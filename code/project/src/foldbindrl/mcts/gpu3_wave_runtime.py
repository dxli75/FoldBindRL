"""GPU3 active-model adapter and immutable storage for interleaved search waves."""

from __future__ import annotations

import hashlib
import json
import os
import re
from pathlib import Path
from typing import Any, Callable, Mapping, Sequence

import numpy as np
import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.mcts.packing_puct_tree_snapshot import (
    PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
)
from foldbindrl.mcts.resumable_search_wave import (
    INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT,
    RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT,
    TERMINAL_CANDIDATE_LEDGER_CONTRACT,
    TerminalCandidateLedger,
)
from foldbindrl.model.packing_aware_policy_value import (
    collate_packing_policy_value_inputs,
)


INTERLEAVED_WAVE_ARTIFACT_CONTRACT = "content-addressed-interleaved-wave-artifact-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class GPU3WaveRuntimeError(ValueError):
    """Raised when GPU inference or wave artifact identity is inconsistent."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _fingerprinted(document: Mapping[str, Any], key: str, contract: str) -> None:
    if document.get("contract") != contract:
        raise GPU3WaveRuntimeError(f"{contract} contract differs")
    fingerprint = str(document.get(key, ""))
    core = {name: value for name, value in document.items() if name != key}
    if not _HEX64.fullmatch(fingerprint) or fingerprint != _sha(core):
        raise GPU3WaveRuntimeError(f"{contract} fingerprint differs")


def audit_physical_gpu_binding(physical_gpu_id: int) -> Mapping[str, Any]:
    if isinstance(physical_gpu_id, bool) or physical_gpu_id < 0:
        raise GPU3WaveRuntimeError("physical GPU ID must be non-negative")
    visible = [value.strip() for value in os.environ.get(
        "CUDA_VISIBLE_DEVICES", ""
    ).split(",") if value.strip()]
    if visible != [str(physical_gpu_id)]:
        raise GPU3WaveRuntimeError("exactly the requested physical GPU must be visible")
    if not torch.cuda.is_available() or torch.cuda.device_count() != 1:
        raise GPU3WaveRuntimeError("one logical CUDA device must be available")
    return {
        "physical_gpu_id": physical_gpu_id,
        "logical_cuda_device": 0,
        "cuda_visible_devices": visible,
        "gpu_binding_verified": True,
    }


class ActiveGPU3WaveInferenceAdapter:
    """Convert promoted provider output to per-leaf variable-length wave results."""

    def __init__(
        self, provider: Any,
        *, collate: Callable[[Sequence[Any]], Any] = collate_packing_policy_value_inputs,
    ) -> None:
        self.provider = provider
        self.collate = collate
        path = Path(provider.checkpoint_path).resolve()
        if not path.is_file() or not _HEX64.fullmatch(path.stem) \
                or sha256_file(path) != path.stem:
            raise GPU3WaveRuntimeError("wave provider checkpoint is not hash-bound")
        self.checkpoint_sha256 = path.stem
        self.inference_batch_count = 0
        self.inference_sample_count = 0

    @staticmethod
    def _length(sample: Any) -> int:
        try:
            mask = np.asarray(sample.base.encoded.binder_valid_mask, dtype=bool)
            binder = np.asarray(sample.base.encoded.binder_features)
        except (AttributeError, TypeError, ValueError) as error:
            raise GPU3WaveRuntimeError("wave sample tensor contract is incomplete") from error
        if mask.ndim != 1 or binder.ndim != 2 or binder.shape[0] != mask.shape[0]:
            raise GPU3WaveRuntimeError("wave sample binder mask/feature dimensions differ")
        length = int(mask.sum())
        if length < 1 or not bool(mask[:length].all()) or bool(mask[length:].any()):
            raise GPU3WaveRuntimeError("wave sample valid mask must be a contiguous prefix")
        return length

    def infer_batch(self, samples: Sequence[Any]) -> Sequence[tuple[np.ndarray, float]]:
        values = tuple(samples)
        if not values:
            raise GPU3WaveRuntimeError("wave inference batch must be non-empty")
        lengths = [self._length(sample) for sample in values]
        batch = self.collate(values)
        output = self.provider.predict(batch)
        if not isinstance(output, Mapping) \
                or not {"policy_probability", "value"}.issubset(output):
            raise GPU3WaveRuntimeError("active provider wave output inventory differs")
        try:
            policy = output["policy_probability"].detach().cpu().numpy()
            scalar = output["value"].detach().cpu().numpy().reshape(-1)
        except (AttributeError, RuntimeError, TypeError, ValueError) as error:
            raise GPU3WaveRuntimeError("active provider output cannot be materialized") from error
        if policy.ndim != 3 or policy.shape[0] != len(values) or policy.shape[2] != 20 \
                or scalar.shape != (len(values),) or not np.isfinite(policy).all() \
                or not np.isfinite(scalar).all() or (policy < 0.0).any() \
                or ((scalar < -1.0) | (scalar > 1.0)).any():
            raise GPU3WaveRuntimeError("active provider wave policy/value dimensions differ")
        results = []
        for index, length in enumerate(lengths):
            if policy.shape[1] < length:
                raise GPU3WaveRuntimeError("active provider policy is shorter than binder")
            row = np.asarray(policy[index, :length, :], dtype=np.float64)
            if float(row.sum()) <= 0.0:
                raise GPU3WaveRuntimeError("active provider policy has zero valid mass")
            results.append((row, float(scalar[index])))
        self.inference_batch_count += 1
        self.inference_sample_count += len(values)
        return tuple(results)

    def statistics(self) -> Mapping[str, Any]:
        return {
            "checkpoint_sha256": self.checkpoint_sha256,
            "wave_inference_batch_count": self.inference_batch_count,
            "wave_inference_sample_count": self.inference_sample_count,
        }


def _write_content_addressed(root: Path, document: Mapping[str, Any]) -> tuple[Path, str]:
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists():
        if output.read_bytes() != payload:
            raise GPU3WaveRuntimeError("content-addressed wave artifact collision")
    else:
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        try:
            os.replace(temporary, output)
        finally:
            if temporary.exists():
                temporary.unlink()
    if sha256_file(output) != digest:
        raise GPU3WaveRuntimeError("written wave artifact hash differs")
    return output, digest


def write_interleaved_wave_artifacts(
    project_root: str | Path, wave_result: Mapping[str, Any],
) -> Mapping[str, Any]:
    project = Path(project_root).resolve()
    if wave_result.get("contract") != RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT:
        raise GPU3WaveRuntimeError("resumable wave result contract differs")
    wave_fingerprint = str(wave_result.get("wave_result_fingerprint", ""))
    wave_core = {key: value for key, value in wave_result.items()
                 if key != "wave_result_fingerprint"}
    if not _HEX64.fullmatch(wave_fingerprint) or wave_fingerprint != _sha(wave_core):
        raise GPU3WaveRuntimeError("resumable wave result fingerprint differs")
    snapshots = wave_result.get("tree_snapshots")
    ledger_document = wave_result.get("terminal_candidate_ledger")
    if not isinstance(snapshots, list) or not snapshots \
            or not isinstance(ledger_document, Mapping):
        raise GPU3WaveRuntimeError("wave snapshots or terminal ledger are absent")
    snapshot_records = []
    for document in snapshots:
        if not isinstance(document, Mapping):
            raise GPU3WaveRuntimeError("wave tree snapshot must be an object")
        _fingerprinted(
            document, "snapshot_fingerprint", PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
        )
        path, digest = _write_content_addressed(
            project / "cache" / "interleaved_mcts_tree_snapshots", document,
        )
        snapshot_records.append({
            "root_id": document["root_id"],
            "snapshot_fingerprint": document["snapshot_fingerprint"],
            "artifact_sha256": digest, "cache_path": str(path),
        })
    reconstructed = TerminalCandidateLedger.create(
        run_id=str(ledger_document["run_id"]),
        issued_request_ids=ledger_document["issued_request_ids"],
        issued_node_ids=ledger_document["issued_node_ids"],
        issued_context_sequence_keys=ledger_document["issued_context_sequence_keys"],
    )
    if reconstructed.to_dict() != dict(ledger_document):
        raise GPU3WaveRuntimeError("terminal candidate ledger roundtrip differs")
    ledger_path, ledger_sha = _write_content_addressed(
        project / "cache" / "interleaved_terminal_candidate_ledgers",
        ledger_document,
    )

    evidence_document = wave_result.get("internal_node_evidence")
    evidence_path = None
    evidence_sha = None
    evidence_count = 0
    evidence_collection_fingerprint = None
    if evidence_document is not None:
        if not isinstance(evidence_document, Mapping) \
                or evidence_document.get("contract") \
                    != INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT:
            raise GPU3WaveRuntimeError(
                "internal-node evidence collection contract differs"
            )
        evidence_records = evidence_document.get("records")
        if not isinstance(evidence_records, list) \
                or int(evidence_document.get("record_count", -1)) \
                    != len(evidence_records):
            raise GPU3WaveRuntimeError(
                "internal-node evidence record inventory differs"
            )
        evidence_core = {
            "contract": INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT,
            "records": evidence_records,
        }
        evidence_collection_fingerprint = str(
            evidence_document.get("collection_fingerprint", "")
        )
        if not _HEX64.fullmatch(evidence_collection_fingerprint) \
                or evidence_collection_fingerprint != _sha(evidence_core):
            raise GPU3WaveRuntimeError(
                "internal-node evidence collection fingerprint differs"
            )
        evidence_path, evidence_sha = _write_content_addressed(
            project / "cache" / "interleaved_internal_node_evidence",
            evidence_document,
        )
        evidence_count = len(evidence_records)

    manifest_core = {
        "contract": INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        "target_id": wave_result["target_id"], "cycle_id": wave_result["cycle_id"],
        "run_id": wave_result["run_id"], "wave_index": wave_result["wave_index"],
        "search_workplan_sha256": wave_result["search_workplan_sha256"],
        "checkpoint_sha256": wave_result["checkpoint_sha256"],
        "source_wave_result_fingerprint": wave_fingerprint,
        "root_count": wave_result["root_count"],
        "simulations_per_root": wave_result["simulations_per_root"],
        "total_simulation_count": wave_result["total_simulation_count"],
        "fresh_terminal_request_count": wave_result["fresh_terminal_request_count"],
        "terminal_requests": wave_result["terminal_requests"],
        "per_root_results": wave_result["per_root_results"],
        "tree_snapshot_artifacts": sorted(
            snapshot_records, key=lambda value: str(value["root_id"])
        ),
        "terminal_candidate_ledger_artifact_sha256": ledger_sha,
        "terminal_candidate_ledger_cache_path": str(ledger_path),
    }
    if evidence_document is not None:
        manifest_core.update({
            "internal_node_evidence_artifact_sha256": evidence_sha,
            "internal_node_evidence_cache_path": str(evidence_path),
            "internal_node_evidence_record_count": evidence_count,
            "internal_node_evidence_collection_fingerprint":
                evidence_collection_fingerprint,
        })
    manifest = {**manifest_core, "manifest_fingerprint": _sha(manifest_core)}
    path, digest = _write_content_addressed(
        project / "cache" / "interleaved_mcts_wave_runs", manifest,
    )
    return {
        "status": "PASS", "artifact_sha256": digest,
        "cache_path": str(path), "wave_index": wave_result["wave_index"],
        "root_count": wave_result["root_count"],
        "fresh_terminal_request_count": wave_result["fresh_terminal_request_count"],
        "tree_snapshot_artifact_count": len(snapshot_records),
        "terminal_candidate_ledger_artifact_sha256": ledger_sha,
        "internal_node_evidence_artifact_sha256": evidence_sha,
        "internal_node_evidence_record_count": evidence_count,
        "internal_node_evidence_collection_fingerprint":
            evidence_collection_fingerprint,
        "manifest_fingerprint": manifest["manifest_fingerprint"],
        "roundtrip_verified": True,
    }


__all__ = [
    "INTERLEAVED_WAVE_ARTIFACT_CONTRACT", "ActiveGPU3WaveInferenceAdapter",
    "GPU3WaveRuntimeError", "audit_physical_gpu_binding",
    "write_interleaved_wave_artifacts",
]
