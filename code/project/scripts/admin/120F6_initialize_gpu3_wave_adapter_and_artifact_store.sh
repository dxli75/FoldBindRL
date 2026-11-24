#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F6
# Active GPU3 policy/value adapter and content-addressed interleaved-wave storage.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local install_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage120f6_${stamp}"
    backup="$report/backup"
    summary="$log_root/120F6_SUMMARY.txt"
    log_file="$log_root/120F6_initialize_gpu3_wave_adapter_and_artifact_store.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local module="$project/src/foldbindrl/mcts/gpu3_wave_runtime.py"
    local test_file="$project/tests/unit/mcts/test_gpu3_wave_runtime.py"
    local doc_file="$project/docs/architecture/gpu3_wave_runtime_and_artifact_store_v1.md"

    for required in "$project/pyproject.toml" \
            "$project/src/foldbindrl/model/active_policy_value_provider.py" \
            "$project/src/foldbindrl/model/packing_aware_policy_value.py" \
            "$project/src/foldbindrl/mcts/resumable_search_wave.py" \
            "$project/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_120F6_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
            } | tee "$summary" "$log_file"
            return 12061
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_120F6_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
        } | tee "$summary" "$log_file"
        return 12062
    fi

    for target in "$module" "$test_file" "$doc_file"; do
        if [ -f "$target" ]; then
            relative="${target#"$project/"}"
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || install_rc=1
        else
            echo "${target#"$project/"}" >> "$backup/CREATED_FILES.txt"
        fi
    done
    mkdir -p "$(dirname "$module")" "$(dirname "$test_file")" "$(dirname "$doc_file")"

    cat > "$module" <<'PY'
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
        "manifest_fingerprint": manifest["manifest_fingerprint"],
        "roundtrip_verified": True,
    }


__all__ = [
    "INTERLEAVED_WAVE_ARTIFACT_CONTRACT", "ActiveGPU3WaveInferenceAdapter",
    "GPU3WaveRuntimeError", "audit_physical_gpu_binding",
    "write_interleaved_wave_artifacts",
]
PY

    cat > "$test_file" <<'PY'
from pathlib import Path
from types import SimpleNamespace

import numpy as np
import pytest
import torch

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.gpu3_wave_runtime import (
    ActiveGPU3WaveInferenceAdapter,
    GPU3WaveRuntimeError,
    write_interleaved_wave_artifacts,
)
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree
from foldbindrl.mcts.resumable_search_wave import TerminalCandidateLedger


def _checkpoint(tmp_path):
    payload = b"checkpoint"
    import hashlib
    digest = hashlib.sha256(payload).hexdigest()
    path = tmp_path / f"{digest}.pt"
    path.write_bytes(payload)
    return path


def _sample(length, padded):
    mask = np.zeros((padded,), dtype=bool); mask[:length] = True
    features = np.zeros((padded, 50), dtype=np.float32)
    encoded = SimpleNamespace(binder_valid_mask=mask, binder_features=features)
    return SimpleNamespace(base=SimpleNamespace(encoded=encoded))


class Provider:
    def __init__(self, checkpoint): self.checkpoint_path = checkpoint
    def predict(self, batch):
        count = len(batch)
        policy = torch.ones((count, 5, 20), dtype=torch.float32)
        policy /= policy.flatten(1).sum(dim=1)[:, None, None]
        return {"policy_probability": policy, "value": torch.tensor([0.2] * count)}


def test_gpu_adapter_slices_policy_to_each_real_sequence_length(tmp_path):
    provider = Provider(_checkpoint(tmp_path))
    adapter = ActiveGPU3WaveInferenceAdapter(provider, collate=lambda values: values)
    values = adapter.infer_batch((_sample(3, 5), _sample(5, 5)))
    assert values[0][0].shape == (3, 20) and values[1][0].shape == (5, 20)
    assert values[0][1] == pytest.approx(0.2)
    assert adapter.statistics()["wave_inference_sample_count"] == 2


def _tree():
    task = {
        "task_id": "task", "root_id": "root", "context_id": "ctx",
        "scaffold_id": "HHH", "pose_id": "pose", "known_root_value_target": -1.0,
        "initial_state": {"context_id": "ctx", "sequence": "AAA",
            "mutation_history": [], "remaining_budget": 2,
            "viable_packing_fingerprints": ["a" * 64], "rotamer_assignments": []},
    }
    return PackingPUCTTree(
        task=task, root_record={}, verified_context={}, maximum_branching=2, c_puct=1.5,
    )


def _wave_result():
    snapshot = snapshot_tree(
        tree=_tree(), target_id="target", cycle_id="cycle", run_id="run",
        wave_index=0, search_workplan_sha256="c" * 64,
        checkpoint_sha256="d" * 64,
    )
    ledger = TerminalCandidateLedger.create(run_id="run").to_dict()
    core = {
        "contract": "resumable-packing-puct-wave-result-v1",
        "target_id": "target", "cycle_id": "cycle", "run_id": "run",
        "wave_index": 0, "search_workplan_sha256": "c" * 64,
        "checkpoint_sha256": "d" * 64, "root_count": 1,
        "simulations_per_root": 1, "total_simulation_count": 1,
        "fresh_terminal_request_count": 0, "terminal_requests": [],
        "terminal_candidate_ledger": ledger, "per_root_results": [],
        "tree_snapshots": [snapshot],
        "tree_snapshot_fingerprints": [snapshot["snapshot_fingerprint"]],
    }
    import hashlib
    return {**core, "wave_result_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}


def test_wave_store_writes_hash_bound_manifest_snapshot_and_ledger(tmp_path):
    first = write_interleaved_wave_artifacts(tmp_path, _wave_result())
    second = write_interleaved_wave_artifacts(tmp_path, _wave_result())
    assert first == second and first["roundtrip_verified"] is True
    assert Path(first["cache_path"]).is_file()
    assert len(list((tmp_path / "cache" / "interleaved_mcts_tree_snapshots").glob("*.json"))) == 1
    assert len(list((tmp_path / "cache" / "interleaved_terminal_candidate_ledgers").glob("*.json"))) == 1


def test_damaged_wave_fingerprint_is_rejected(tmp_path):
    value = _wave_result(); value["root_count"] = 2
    with pytest.raises(GPU3WaveRuntimeError, match="fingerprint differs"):
        write_interleaved_wave_artifacts(tmp_path, value)
PY

    cat > "$doc_file" <<'MD'
# GPU3 Wave Runtime and Artifact Store v1

Stage 120F6 adapts the hash-bound active Policy-Value Provider to resumable search-wave
inference. It validates exact physical GPU visibility, promoted checkpoint content,
variable-length binder masks, `Lx20` policy dimensions and scalar value range.

The artifact writer separates each lossless tree snapshot, the run-scoped terminal
candidate ledger and the wave manifest into immutable content-addressed JSON files.
Every write uses an atomic temporary file replacement and verifies the final SHA256.

Cache roots:

- `cache/interleaved_mcts_tree_snapshots/`
- `cache/interleaved_terminal_candidate_ledgers/`
- `cache/interleaved_mcts_wave_runs/`

This stage installs and tests the adapter but does not perform a real GPU3 forward pass
or modify the production learning-cycle orchestrator.
MD

    "$python_bin" -m py_compile "$module" "$test_file" \
        >> "$log_file" 2>&1 || syntax_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -c \
        'from foldbindrl.mcts.gpu3_wave_runtime import ActiveGPU3WaveInferenceAdapter, write_interleaved_wave_artifacts; print("GPU3_WAVE_RUNTIME_IMPORT=PASS")' \
        >> "$log_file" 2>&1 || import_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$test_file" \
        "$project/tests/unit/mcts/test_resumable_search_wave.py" \
        "$project/tests/unit/mcts/test_multi_root_native_terminal.py" \
        "$project/tests/unit/mcts/test_native_terminal_microbatch.py" \
        "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
        "$project/tests/unit/mcts/test_interleaved_wave_contract.py" \
        -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?

    if [ "$install_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        for target in "$module" "$test_file" "$doc_file"; do
            relative="${target#"$project/"}"
            [ -f "$backup/$relative" ] && cp -p "$backup/$relative" "$target"
        done
        {
            echo 'STAGE_120F6_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 12069
    fi

    {
        echo 'STAGE_120F6_STATUS=PASS'
        echo 'GPU3_ACTIVE_PROVIDER_WAVE_ADAPTER_READY=true'
        echo 'VARIABLE_LENGTH_LX20_POLICY_SLICE_READY=true'
        echo 'SCALAR_VALUE_RANGE_AUDIT_READY=true'
        echo 'HASH_BOUND_ACTIVE_CHECKPOINT_READY=true'
        echo 'CONTENT_ADDRESSED_TREE_SNAPSHOT_STORE_READY=true'
        echo 'CONTENT_ADDRESSED_TERMINAL_LEDGER_STORE_READY=true'
        echo 'CONTENT_ADDRESSED_WAVE_MANIFEST_STORE_READY=true'
        echo 'ATOMIC_ARTIFACT_WRITE_READY=true'
        echo 'REAL_GPU3_FORWARD_PENDING=true'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'NEW_LEARNING_CYCLE_LAUNCHED=false'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
