#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
BOLTZ_PYTHON="${BOLTZ_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R6_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_resident_boltz_nonexecuting_${STAMP}"
STAGE_ROOT="$OUT/staged"
BACKUP="$PROJECT/backups/${STAGE}_before_resident_boltz_${STAMP}"
LOG="$OUT/install.log"
TEST_LOG="$OUT/tests.log"
AUDIT="$OUT/postinstall_audit.txt"

ENTRY_REL="scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRY="$PROJECT/$ENTRY_REL"
ENTRY_EXPECTED_SHA="850248dd01859509ac530d570eb730c216c18132b4935272ff94caed89be28db"

RUNNER_REL="scripts/run/run_boltz2_complex_workplan.py"
RUNNER="$PROJECT/$RUNNER_REL"
RUNNER_EXPECTED_SHA="0ed43b5bf00ce0a57b5fde6b5d2e323a6fd3e77700ae13041ac78074d52b2136"

INTERFACE_REL="scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE="$PROJECT/$INTERFACE_REL"
INTERFACE_EXPECTED_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

HELPER_REL="src/foldbindrl/workers/boltz2_cli_complex.py"
HELPER="$PROJECT/$HELPER_REL"

WORKER_REL="scripts/workers/boltz_resident_jsonl_worker.py"
CLIENT_REL="src/foldbindrl/runtime/boltz_resident_worker_client.py"
ADAPTER_REL="src/foldbindrl/runtime/terminal_boltz_resident_artifact_adapter.py"

WORKER_TEST_REL="tests/unit/workers/test_boltz_resident_jsonl_worker.py"
CLIENT_TEST_REL="tests/unit/runtime/test_boltz_resident_worker_client.py"
ADAPTER_TEST_REL="tests/unit/runtime/test_terminal_boltz_resident_artifact_adapter.py"
ENTRY_TEST_REL="tests/unit/run/test_run_scoped_resident_boltz_entrypoint_binding.py"

NEW_FILES=(
  "$WORKER_REL"
  "$CLIENT_REL"
  "$ADAPTER_REL"
  "$WORKER_TEST_REL"
  "$CLIENT_TEST_REL"
  "$ADAPTER_TEST_REL"
  "$ENTRY_TEST_REL"
)

mkdir -p "$OUT" "$STAGE_ROOT" "$BACKUP"
: >"$LOG"

fail() {
    local rc="$1"
    shift
    printf 'ERROR=%s\n' "$*" | tee -a "$LOG"
    exit "$rc"
}

sha() {
    sha256sum "$1" | awk '{print $1}'
}

[ -d "$PROJECT" ] || fail 2 "PROJECT_NOT_FOUND"
[ -x "$PYTHON" ] || fail 2 "MAIN_PYTHON_NOT_EXECUTABLE"
[ -x "$BOLTZ_PYTHON" ] || fail 2 "BOLTZ_PYTHON_NOT_EXECUTABLE"

for f in "$ENTRY" "$RUNNER" "$INTERFACE" "$HELPER"; do
    [ -s "$f" ] || fail 3 "MISSING_REQUIRED_FILE:$f"
done

[ "$(sha "$ENTRY")" = "$ENTRY_EXPECTED_SHA" ] || fail 4 "ENTRYPOINT_PRE_SHA_DIFFERS"
[ "$(sha "$RUNNER")" = "$RUNNER_EXPECTED_SHA" ] || fail 4 "BOLTZ_WORKPLAN_RUNNER_PRE_SHA_DIFFERS"
[ "$(sha "$INTERFACE")" = "$INTERFACE_EXPECTED_SHA" ] || fail 4 "INTERFACE_CONSUMER_PRE_SHA_DIFFERS"

for token in     BOLTZ2_EVIDENCE_CONTRACT     BOLTZ2_RUN_CONTRACT     Boltz2EvidenceStore     Boltz2RuntimePolicy     audit_boltz2_offline_assets     boltz_yaml     runtime_request_key     write_boltz2_run
do
    grep -q "$token" "$HELPER" || fail 5 "BOLTZ_HELPER_TOKEN_MISSING:$token"
done

"$PYTHON" -c 'import pytest' >/dev/null 2>&1 || fail 5 "PYTEST_NOT_AVAILABLE"

BOLTZ_VERSION="$(
  "$BOLTZ_PYTHON" - <<'PY'
import importlib.metadata
print(importlib.metadata.version("boltz"))
PY
)"
[ "$BOLTZ_VERSION" = "2.2.1" ] || fail 5 "BOLTZ_VERSION_DIFFERS:$BOLTZ_VERSION"

for rel in "${NEW_FILES[@]}"; do
    [ ! -e "$PROJECT/$rel" ] || fail 6 "NEW_TARGET_ALREADY_EXISTS:$rel"
done

"$PYTHON" - "$PROJECT" >"$OUT/isolation_preflight.txt" <<'PY'
from __future__ import annotations
import json
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
OLD = "/public/ldx/x_proj/FoldBindRL/cache/boltz2"
NEW = str((P / "cache" / "boltz2").resolve())
configs = [
    P / "configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json",
    P / "configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json",
    P / "configs/learning_cycles/pdl1_generic_v1_explore_v2_rootnoise_canary.json",
    P / "configs/learning_cycles/pdl1_generic_v1.json",
    P / "configs/learning_cycles/pdl1_generic_v1_explore_v1.json",
]

def count(obj, target):
    if isinstance(obj, dict):
        return sum(count(v, target) for v in obj.values())
    if isinstance(obj, list):
        return sum(count(v, target) for v in obj)
    return int(isinstance(obj, str) and obj == target)

old_total = 0
new_total = 0
for path in configs:
    data = json.loads(path.read_text(encoding="utf-8"))
    old_total += count(data, OLD)
    new_total += count(data, NEW)

pattern = re.compile(r"/public/ldx/x_proj/FoldBindRL(?![A-Za-z0-9_])")
refs = []
for root in (
    P / "src",
    P / "scripts/run",
    P / "scripts/workers",
    P / "scripts/data",
    P / "configs",
):
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in {
            ".py", ".sh", ".json", ".jsonl", ".yaml", ".yml",
            ".toml", ".ini", ".cfg", ".txt"
        }:
            continue
        try:
            lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
        except OSError:
            continue
        for lineno, line in enumerate(lines, 1):
            if pattern.search(line):
                refs.append((str(path.relative_to(P)), lineno, line.strip()))

cache_dir = P / "cache" / "boltz2"
ready = (
    old_total == 0
    and new_total == 5
    and not refs
    and cache_dir.is_dir()
)
print(f"OLD_CACHE_SCALAR_COUNT={old_total}")
print(f"NEW_CACHE_SCALAR_COUNT={new_total}")
print(f"EXACT_OLD_PROJECT_RUNTIME_REFERENCE_COUNT={len(refs)}")
print(f"PROJECT_LOCAL_BOLTZ_CACHE_DIR_EXISTS={str(cache_dir.is_dir()).lower()}")
print(f"R46_R6_ISOLATION_PREFLIGHT_READY={str(ready).lower()}")
PY

grep -q '^R46_R6_ISOLATION_PREFLIGHT_READY=true$' "$OUT/isolation_preflight.txt" \
    || fail 7 "R46_R5C_ISOLATION_PREFLIGHT_NOT_READY"

mkdir -p "$BACKUP/$(dirname "$ENTRY_REL")"
cp -p "$ENTRY" "$BACKUP/$ENTRY_REL"

{
    echo "STAGE=$STAGE"
    echo "STAMP=$STAMP"
    echo "PROJECT=$PROJECT"
    echo "ENTRYPOINT=$ENTRY_REL"
    echo "ENTRYPOINT_SHA256_BEFORE=$(sha "$ENTRY")"
    echo "RUNNER=$RUNNER_REL"
    echo "RUNNER_SHA256_FROZEN=$(sha "$RUNNER")"
    echo "INTERFACE_CONSUMER=$INTERFACE_REL"
    echo "INTERFACE_CONSUMER_SHA256_FROZEN=$(sha "$INTERFACE")"
    echo "BOLTZ_HELPER=$HELPER_REL"
    echo "BOLTZ_HELPER_SHA256_FROZEN=$(sha "$HELPER")"
} >"$BACKUP/MANIFEST.txt"

for rel in "${NEW_FILES[@]}" "$ENTRY_REL"; do
    mkdir -p "$STAGE_ROOT/$(dirname "$rel")"
done
cp -p "$ENTRY" "$STAGE_ROOT/$ENTRY_REL"

cat >"$STAGE_ROOT/$WORKER_REL" <<'R46_WORKER_PY'
#!/usr/bin/env python3
"""Run-scoped resident Boltz 2.2.1 JSONL worker.

This worker deliberately bypasses the monolithic ``boltz predict`` CLI entrypoint.
It loads the structure model exactly once, retains the model object in-process,
and serves multiple prediction requests over stdin/stdout JSONL.

All network downloads are forbidden.  The worker consumes only a complete,
project-local FoldBindRL_next Boltz asset cache and writes only beneath the
FoldBindRL_next project root.
"""

from __future__ import annotations

import argparse
import contextlib
import gc
import hashlib
import importlib.metadata
import json
import os
import re
import sys
import urllib.request
import uuid
from dataclasses import asdict
from pathlib import Path
from typing import Any, Mapping, Sequence

PROTOCOL = "BOLTZ_RESIDENT_JSONL_V1"
WORKER_CONTRACT = "run-scoped-resident-boltz-worker-v1"
EXPECTED_BOLTZ_VERSION = "2.2.1"
_ID_RE = re.compile(r"^[A-Za-z0-9_.-]{1,160}$")


class BoltzResidentWorkerError(RuntimeError):
    pass


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _sha256_text(value: str) -> str:
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def _require_under(path: Path, root: Path, *, field: str) -> Path:
    value = path.resolve()
    root = root.resolve()
    try:
        value.relative_to(root)
    except ValueError as exc:
        raise BoltzResidentWorkerError(
            f"{field} escapes allowed root: {value}"
        ) from exc
    return value


def _exact_output(root: Path, name: str) -> Path:
    values = list(root.glob(f"**/{name}"))
    if len(values) != 1:
        raise BoltzResidentWorkerError(
            f"expected exactly one Boltz output named {name}; found {len(values)}"
        )
    return values[0].resolve()


def _deny_download(*args: Any, **kwargs: Any) -> Any:
    raise BoltzResidentWorkerError(
        "silent network download is forbidden in the resident Boltz worker"
    )


class Boltz2ResidentInProcessRuntime:
    """Version-frozen Boltz-2 structure runtime with one retained model object."""

    def __init__(
        self,
        *,
        project_root: Path,
        cache_root: Path,
        physical_gpu_id: str,
        expected_boltz_version: str,
        base_config_fingerprint: str,
        recycling_steps: int,
        sampling_steps: int,
        diffusion_samples: int,
        max_parallel_samples: int,
        step_scale: float,
        random_seed: int,
        num_workers: int,
        use_kernels: bool,
        expected_runtime_policy_fingerprint: str,
        expected_offline_asset_fingerprint: str,
    ) -> None:
        self.project_root = Path(project_root).resolve()
        self.cache_root = _require_under(
            Path(cache_root),
            self.project_root,
            field="boltz cache root",
        )
        if self.cache_root != self.project_root / "cache" / "boltz2":
            raise BoltzResidentWorkerError(
                "Boltz resident cache must be FoldBindRL_next/cache/boltz2"
            )

        visible = [
            value.strip()
            for value in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",")
            if value.strip()
        ]
        if visible != [str(physical_gpu_id)]:
            raise BoltzResidentWorkerError(
                "CUDA_VISIBLE_DEVICES must expose exactly the requested physical GPU"
            )

        installed = importlib.metadata.version("boltz")
        if installed != expected_boltz_version or installed != EXPECTED_BOLTZ_VERSION:
            raise BoltzResidentWorkerError(
                f"installed Boltz version differs: {installed}"
            )

        # Project helper performs immutable asset inventory/hash validation only.
        from foldbindrl.workers.boltz2_cli_complex import (
            Boltz2RuntimePolicy,
            audit_boltz2_offline_assets,
        )

        offline_assets = audit_boltz2_offline_assets(self.cache_root)
        if (
            offline_assets["offline_asset_fingerprint"]
            != expected_offline_asset_fingerprint
        ):
            raise BoltzResidentWorkerError(
                "offline Boltz asset fingerprint differs from client preflight"
            )

        self.policy = Boltz2RuntimePolicy(
            provider_id="boltz2-cli-complex-v1",
            model_version="boltz2",
            installed_boltz_version=installed,
            base_config_fingerprint=base_config_fingerprint,
            recycling_steps=int(recycling_steps),
            sampling_steps=int(sampling_steps),
            diffusion_samples=int(diffusion_samples),
            offline_asset_fingerprint=offline_assets[
                "offline_asset_fingerprint"
            ],
            mols_archive_sha256=offline_assets["mols_archive_sha256"],
            structure_checkpoint_sha256=offline_assets[
                "structure_checkpoint_sha256"
            ],
            affinity_checkpoint_sha256=offline_assets[
                "affinity_checkpoint_sha256"
            ],
            mols_inventory_sha256=offline_assets["mols_inventory_sha256"],
            max_parallel_samples=int(max_parallel_samples),
            random_seed=int(random_seed),
            step_scale=float(step_scale),
        )
        runtime_policy_fingerprint = self.policy.fingerprint
        if runtime_policy_fingerprint != expected_runtime_policy_fingerprint:
            raise BoltzResidentWorkerError(
                "runtime policy fingerprint differs from client preflight"
            )

        self.runtime_policy_fingerprint = runtime_policy_fingerprint
        self.offline_assets = offline_assets
        self.physical_gpu_id = str(physical_gpu_id)
        self.num_workers = int(num_workers)
        self.use_kernels = bool(use_kernels)
        if self.num_workers < 0:
            raise BoltzResidentWorkerError("num_workers must be non-negative")

        # The worker must never call Boltz's download_boltz2() path.
        urllib.request.urlretrieve = _deny_download

        # Keep these imports and objects inside the resident worker process.
        import torch
        from rdkit import Chem
        from pytorch_lightning import Trainer, seed_everything
        from boltz.data.module.inferencev2 import Boltz2InferenceDataModule
        from boltz.data.types import Manifest
        from boltz.data.write.writer import BoltzWriter
        from boltz.main import (
            Boltz2DiffusionParams,
            BoltzProcessedInput,
            BoltzSteeringParams,
            MSAModuleArgs,
            PairformerArgsV2,
            filter_inputs_structure,
            process_inputs,
        )
        from boltz.model.models.boltz2 import Boltz2

        self._torch = torch
        self._Chem = Chem
        self._Trainer = Trainer
        self._seed_everything = seed_everything
        self._Boltz2InferenceDataModule = Boltz2InferenceDataModule
        self._Manifest = Manifest
        self._BoltzWriter = BoltzWriter
        self._BoltzProcessedInput = BoltzProcessedInput
        self._filter_inputs_structure = filter_inputs_structure
        self._process_inputs = process_inputs

        torch.set_grad_enabled(False)
        torch.set_float32_matmul_precision("highest")
        Chem.SetDefaultPickleProperties(Chem.PropertyPickleOptions.AllProps)
        seed_everything(self.policy.random_seed)
        for key in ("CUEQ_DEFAULT_CONFIG", "CUEQ_DISABLE_AOT_TUNING"):
            os.environ[key] = os.environ.get(key, "1")

        diffusion_params = Boltz2DiffusionParams()
        diffusion_params.step_scale = self.policy.step_scale
        pairformer_args = PairformerArgsV2()

        # CLI --subsample_msa is not passed by the existing FoldBindRL runner;
        # Click therefore supplies False. Preserve that exact runtime behavior.
        msa_args = MSAModuleArgs(
            subsample_msa=False,
            num_subsampled_msa=1024,
            use_paired_feature=True,
        )
        steering_args = BoltzSteeringParams()
        steering_args.fk_steering = False
        steering_args.physical_guidance_update = False

        predict_args = {
            "recycling_steps": self.policy.recycling_steps,
            "sampling_steps": self.policy.sampling_steps,
            "diffusion_samples": self.policy.diffusion_samples,
            "max_parallel_samples": self.policy.max_parallel_samples,
            "write_confidence_summary": True,
            "write_full_pae": False,
            "write_full_pde": False,
        }

        checkpoint = self.cache_root / "boltz2_conf.ckpt"
        if not checkpoint.is_file():
            raise BoltzResidentWorkerError(
                f"structure checkpoint missing: {checkpoint}"
            )

        # This is the only structure checkpoint load in the resident worker.
        self._model = Boltz2.load_from_checkpoint(
            checkpoint,
            strict=True,
            predict_args=predict_args,
            map_location="cpu",
            diffusion_process_args=asdict(diffusion_params),
            ema=False,
            use_kernels=self.use_kernels,
            pairformer_args=asdict(pairformer_args),
            msa_args=asdict(msa_args),
            steering_args=asdict(steering_args),
        )
        self._model.eval()
        self.model_load_count = 1

        self._trainer: Any = None
        self.trainer_create_count = 0
        self.predict_request_count = 0
        self.worker_instance_id = uuid.uuid4().hex
        self.closed = False

    def ready_document(self) -> dict[str, Any]:
        return {
            "protocol": PROTOCOL,
            "contract": WORKER_CONTRACT,
            "op": "ready",
            "status": "PASS",
            "pid": os.getpid(),
            "worker_instance_id": self.worker_instance_id,
            "model_loaded": self._model is not None,
            "model_load_count": self.model_load_count,
            "trainer_create_count": self.trainer_create_count,
            "predict_request_count": self.predict_request_count,
            "gpu_physical": self.physical_gpu_id,
            "installed_boltz_version": self.policy.installed_boltz_version,
            "runtime_policy_fingerprint": self.runtime_policy_fingerprint,
            "offline_asset_fingerprint": self.offline_assets[
                "offline_asset_fingerprint"
            ],
            "boltz_cache_root": str(self.cache_root),
            "silent_network_downloads_forbidden": True,
        }

    def health_document(self) -> dict[str, Any]:
        return {
            **self.ready_document(),
            "op": "health_result",
            "status": "PASS" if not self.closed else "FAIL",
        }

    def _trainer_for_writer(self, writer: Any, *, request_root: Path) -> Any:
        if self._trainer is None:
            self._trainer = self._Trainer(
                default_root_dir=request_root,
                strategy="auto",
                callbacks=[writer],
                accelerator="gpu",
                devices=1,
                precision="bf16-mixed",
            )
            self.trainer_create_count += 1
        else:
            if not self._trainer.callbacks:
                raise BoltzResidentWorkerError(
                    "resident Trainer unexpectedly has no callbacks"
                )
            self._trainer.callbacks[0] = writer
        return self._trainer

    def predict(
        self,
        records: Sequence[Mapping[str, Any]],
        *,
        output_root: Path,
    ) -> list[dict[str, Any]]:
        if self.closed:
            raise BoltzResidentWorkerError("resident runtime is closed")
        if not records:
            raise BoltzResidentWorkerError(
                "resident Boltz prediction requires at least one record"
            )

        # The historical one-shot workplan runner supplied the same --seed to
        # each Boltz CLI invocation. Re-seed each resident request so model
        # residency changes lifecycle cost, not the frozen request semantics.
        self._seed_everything(self.policy.random_seed)

        output_root = _require_under(
            Path(output_root),
            self.project_root,
            field="resident output root",
        )
        expected_output_prefix = (
            self.project_root / "outputs" / "cache" / "boltz2_resident"
        ).resolve()
        try:
            output_root.relative_to(expected_output_prefix)
        except ValueError as exc:
            raise BoltzResidentWorkerError(
                "resident Boltz output must be under "
                "FoldBindRL_next/outputs/cache/boltz2_resident"
            ) from exc

        if output_root.exists() and any(output_root.iterdir()):
            raise BoltzResidentWorkerError(
                f"resident request output root is not empty: {output_root}"
            )
        output_root.mkdir(parents=True, exist_ok=True)

        input_root = output_root / "inputs"
        boltz_root = output_root / "boltz"
        input_root.mkdir()
        boltz_root.mkdir()

        seen: set[str] = set()
        ordered_ids: list[str] = []
        expected_yaml_sha: dict[str, str] = {}

        for index, raw in enumerate(records):
            if not isinstance(raw, Mapping):
                raise BoltzResidentWorkerError(
                    f"record[{index}] must be a mapping"
                )
            record_id = raw.get("record_id")
            yaml_text = raw.get("input_yaml")
            input_yaml_sha256 = raw.get("input_yaml_sha256")

            if (
                not isinstance(record_id, str)
                or not _ID_RE.fullmatch(record_id)
                or record_id in seen
            ):
                raise BoltzResidentWorkerError(
                    f"record[{index}] identity invalid or duplicated"
                )
            if not isinstance(yaml_text, str) or not yaml_text:
                raise BoltzResidentWorkerError(
                    f"record[{index}] input_yaml is absent"
                )
            observed_yaml_sha = _sha256_text(yaml_text)
            if input_yaml_sha256 != observed_yaml_sha:
                raise BoltzResidentWorkerError(
                    f"record[{index}] input YAML SHA256 differs"
                )
            seen.add(record_id)
            ordered_ids.append(record_id)
            expected_yaml_sha[record_id] = observed_yaml_sha
            (input_root / f"{record_id}.yaml").write_text(
                yaml_text,
                encoding="utf-8",
            )

        input_paths = [
            input_root / f"{record_id}.yaml"
            for record_id in ordered_ids
        ]

        # This is the pre-processing portion of Boltz 2.2.1 predict(), without
        # download_boltz2() and without loading a new model.
        self._process_inputs(
            data=input_paths,
            out_dir=boltz_root,
            ccd_path=self.cache_root / "ccd.pkl",
            mol_dir=self.cache_root / "mols",
            use_msa_server=False,
            msa_server_url="https://api.colabfold.com",
            msa_pairing_strategy="greedy",
            msa_server_username=None,
            msa_server_password=None,
            api_key_header=None,
            api_key_value=None,
            boltz2=True,
            preprocessing_threads=1,
            max_msa_seqs=8192,
        )

        manifest = self._Manifest.load(
            boltz_root / "processed" / "manifest.json"
        )
        filtered_manifest = self._filter_inputs_structure(
            manifest=manifest,
            outdir=boltz_root,
            override=True,
        )
        filtered_ids = sorted(str(record.id) for record in filtered_manifest.records)
        if filtered_ids != sorted(ordered_ids):
            raise BoltzResidentWorkerError(
                "processed Boltz manifest differs from resident request inventory"
            )

        processed_dir = boltz_root / "processed"
        processed = self._BoltzProcessedInput(
            manifest=filtered_manifest,
            targets_dir=processed_dir / "structures",
            msa_dir=processed_dir / "msa",
            constraints_dir=(
                processed_dir / "constraints"
                if (processed_dir / "constraints").exists()
                else None
            ),
            template_dir=(
                processed_dir / "templates"
                if (processed_dir / "templates").exists()
                else None
            ),
            extra_mols_dir=(
                processed_dir / "mols"
                if (processed_dir / "mols").exists()
                else None
            ),
        )

        writer = self._BoltzWriter(
            data_dir=processed.targets_dir,
            output_dir=boltz_root / "predictions",
            output_format="mmcif",
            boltz2=True,
            write_embeddings=False,
        )
        trainer = self._trainer_for_writer(
            writer,
            request_root=output_root,
        )

        data_module = self._Boltz2InferenceDataModule(
            manifest=processed.manifest,
            target_dir=processed.targets_dir,
            msa_dir=processed.msa_dir,
            mol_dir=self.cache_root / "mols",
            num_workers=self.num_workers,
            constraints_dir=processed.constraints_dir,
            template_dir=processed.template_dir,
            extra_mols_dir=processed.extra_mols_dir,
            override_method=None,
        )

        # Same model object and same worker process are reused for every request.
        trainer.predict(
            self._model,
            datamodule=data_module,
            return_predictions=False,
        )
        self.predict_request_count += 1

        results = []
        for record_id in ordered_ids:
            structure = _exact_output(
                boltz_root,
                f"{record_id}_model_0.cif",
            )
            confidence = _exact_output(
                boltz_root,
                f"confidence_{record_id}_model_0.json",
            )
            # Parse once so malformed confidence output fails inside worker.
            value = json.loads(confidence.read_text(encoding="utf-8"))
            if not isinstance(value, Mapping):
                raise BoltzResidentWorkerError(
                    f"confidence output is not an object: {confidence}"
                )

            results.append(
                {
                    "record_id": record_id,
                    "input_yaml_sha256": expected_yaml_sha[record_id],
                    "structure_path": str(structure),
                    "structure_sha256": _sha256_file(structure),
                    "confidence_path": str(confidence),
                    "confidence_sha256": _sha256_file(confidence),
                }
            )

        return results

    def close(self) -> None:
        if self.closed:
            return
        self._trainer = None
        self._model = None
        gc.collect()
        try:
            if self._torch.cuda.is_available():
                self._torch.cuda.empty_cache()
        except Exception:
            pass
        self.closed = True


class BoltzResidentJSONLService:
    """Protocol dispatcher. Runtime may be injected for CPU-only unit tests."""

    def __init__(self, runtime: Any) -> None:
        self.runtime = runtime

    def dispatch(self, request: Mapping[str, Any]) -> tuple[dict[str, Any], bool]:
        if not isinstance(request, Mapping):
            raise BoltzResidentWorkerError("request must be a mapping")
        if request.get("protocol") != PROTOCOL:
            raise BoltzResidentWorkerError("request protocol mismatch")
        request_id = request.get("request_id")
        if not isinstance(request_id, str) or not request_id:
            raise BoltzResidentWorkerError("request_id is required")

        op = request.get("op")
        if op == "health":
            response = dict(self.runtime.health_document())
            response["request_id"] = request_id
            return response, False

        if op == "predict":
            if (
                request.get("runtime_policy_fingerprint")
                != self.runtime.runtime_policy_fingerprint
            ):
                raise BoltzResidentWorkerError(
                    "predict request runtime policy fingerprint differs"
                )
            if (
                request.get("offline_asset_fingerprint")
                != self.runtime.offline_assets["offline_asset_fingerprint"]
            ):
                raise BoltzResidentWorkerError(
                    "predict request offline asset fingerprint differs"
                )
            records = request.get("records")
            output_root = request.get("output_root")
            if not isinstance(records, list):
                raise BoltzResidentWorkerError(
                    "predict records must be a list"
                )
            if not isinstance(output_root, str) or not output_root:
                raise BoltzResidentWorkerError(
                    "predict output_root is required"
                )
            results = self.runtime.predict(
                records,
                output_root=Path(output_root),
            )
            status = "PASS" if len(results) == len(records) else "PARTIAL"
            return {
                "protocol": PROTOCOL,
                "contract": WORKER_CONTRACT,
                "op": "predict_result",
                "request_id": request_id,
                "status": status,
                "pid": os.getpid(),
                "worker_instance_id": self.runtime.worker_instance_id,
                "model_loaded": not self.runtime.closed,
                "model_load_count": self.runtime.model_load_count,
                "trainer_create_count": self.runtime.trainer_create_count,
                "predict_request_count": self.runtime.predict_request_count,
                "runtime_policy_fingerprint":
                    self.runtime.runtime_policy_fingerprint,
                "offline_asset_fingerprint":
                    self.runtime.offline_assets["offline_asset_fingerprint"],
                "records": results,
            }, False

        if op == "close":
            self.runtime.close()
            return {
                "protocol": PROTOCOL,
                "contract": WORKER_CONTRACT,
                "op": "close_result",
                "request_id": request_id,
                "status": "PASS",
                "pid": os.getpid(),
                "worker_instance_id": self.runtime.worker_instance_id,
                "model_load_count": self.runtime.model_load_count,
                "predict_request_count": self.runtime.predict_request_count,
            }, True

        raise BoltzResidentWorkerError(f"unsupported op: {op}")


def _emit(document: Mapping[str, Any]) -> None:
    sys.stdout.write(
        json.dumps(
            dict(document),
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        )
        + "\n"
    )
    sys.stdout.flush()


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--boltz-cache", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True)
    parser.add_argument(
        "--expected-boltz-version",
        default=EXPECTED_BOLTZ_VERSION,
    )
    parser.add_argument("--base-config-fingerprint", required=True)
    parser.add_argument("--recycling-steps", required=True, type=int)
    parser.add_argument("--sampling-steps", required=True, type=int)
    parser.add_argument("--diffusion-samples", required=True, type=int)
    parser.add_argument("--max-parallel-samples", default=1, type=int)
    parser.add_argument("--step-scale", default=1.5, type=float)
    parser.add_argument("--seed", default=42, type=int)
    parser.add_argument("--num-workers", default=2, type=int)
    parser.add_argument("--use-kernels", action="store_true")
    parser.add_argument(
        "--expected-runtime-policy-fingerprint",
        required=True,
    )
    parser.add_argument(
        "--expected-offline-asset-fingerprint",
        required=True,
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    args = _build_parser().parse_args(argv)

    try:
        # Redirect every library/model message away from protocol stdout.
        with contextlib.redirect_stdout(sys.stderr):
            runtime = Boltz2ResidentInProcessRuntime(
                project_root=args.project_root,
                cache_root=args.boltz_cache,
                physical_gpu_id=args.physical_gpu_id,
                expected_boltz_version=args.expected_boltz_version,
                base_config_fingerprint=args.base_config_fingerprint,
                recycling_steps=args.recycling_steps,
                sampling_steps=args.sampling_steps,
                diffusion_samples=args.diffusion_samples,
                max_parallel_samples=args.max_parallel_samples,
                step_scale=args.step_scale,
                random_seed=args.seed,
                num_workers=args.num_workers,
                use_kernels=args.use_kernels,
                expected_runtime_policy_fingerprint=
                    args.expected_runtime_policy_fingerprint,
                expected_offline_asset_fingerprint=
                    args.expected_offline_asset_fingerprint,
            )
        service = BoltzResidentJSONLService(runtime)
        _emit(runtime.ready_document())
    except Exception as exc:
        _emit(
            {
                "protocol": PROTOCOL,
                "contract": WORKER_CONTRACT,
                "op": "fatal",
                "status": "FAIL",
                "error_type": type(exc).__name__,
                "message": str(exc),
            }
        )
        print(
            f"BOLTZ_RESIDENT_WORKER_FATAL={type(exc).__name__}:{exc}",
            file=sys.stderr,
            flush=True,
        )
        return 2

    for raw in sys.stdin:
        raw = raw.strip()
        if not raw:
            continue
        request_id = ""
        try:
            request = json.loads(raw)
            if isinstance(request, Mapping):
                request_id = str(request.get("request_id", ""))
            with contextlib.redirect_stdout(sys.stderr):
                response, should_close = service.dispatch(request)
            _emit(response)
            if should_close:
                return 0
        except Exception as exc:
            _emit(
                {
                    "protocol": PROTOCOL,
                    "contract": WORKER_CONTRACT,
                    "op": "error",
                    "request_id": request_id,
                    "status": "FAIL",
                    "error_type": type(exc).__name__,
                    "message": str(exc),
                }
            )

    try:
        runtime.close()
    except Exception:
        pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
R46_WORKER_PY

cat >"$STAGE_ROOT/$CLIENT_REL" <<'R46_CLIENT_PY'
"""Owned client for the run-scoped resident Boltz 2.2.1 JSONL worker."""

from __future__ import annotations

import json
import os
import select
import subprocess
import time
import uuid
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.workers.boltz2_cli_complex import (
    Boltz2RuntimePolicy,
    audit_boltz2_offline_assets,
)

PROTOCOL = "BOLTZ_RESIDENT_JSONL_V1"
WORKER_CONTRACT = "run-scoped-resident-boltz-worker-v1"


class BoltzResidentWorkerError(RuntimeError):
    pass


@dataclass(frozen=True)
class BoltzResidentWorkerConfig:
    project: Path
    boltz_python: Path
    worker_script: Path
    boltz_cache: Path
    base_config_fingerprint: str
    recycling_steps: int
    sampling_steps: int
    diffusion_samples: int
    gpu_physical: str = "3"
    expected_boltz_version: str = "2.2.1"
    max_parallel_samples: int = 1
    step_scale: float = 1.5
    random_seed: int = 42
    num_workers: int = 2
    use_kernels: bool = True
    output_root: Path | None = None
    stderr_log: Path | None = None
    startup_timeout_s: float = 900.0
    request_timeout_s: float = 43200.0
    close_timeout_s: float = 30.0


@dataclass(frozen=True)
class BoltzResidentWorkerStats:
    started: bool
    closed: bool
    pid: int | None
    worker_instance_id: str | None
    request_count: int
    predict_request_count: int
    model_load_count: int | None


class BoltzResidentWorkerClient:
    """Starts, owns, reuses, and closes exactly one Boltz worker process."""

    def __init__(
        self,
        config: BoltzResidentWorkerConfig,
        *,
        popen_factory: Any = subprocess.Popen,
    ) -> None:
        self._cfg = config
        self._popen_factory = popen_factory
        self._proc: Any = None
        self._stderr_handle: Any = None
        self._closed = False
        self._request_count = 0
        self._predict_request_count = 0
        self._ready: dict[str, Any] | None = None
        self._policy: Boltz2RuntimePolicy | None = None
        self._offline_assets: dict[str, Any] | None = None

    @property
    def process(self) -> Any:
        return self._proc

    @property
    def pid(self) -> int | None:
        return None if self._proc is None else int(self._proc.pid)

    @property
    def runtime_policy(self) -> Boltz2RuntimePolicy | None:
        return self._policy

    @property
    def offline_assets(self) -> dict[str, Any] | None:
        return self._offline_assets

    @property
    def stats(self) -> BoltzResidentWorkerStats:
        return BoltzResidentWorkerStats(
            started=self._proc is not None,
            closed=self._closed,
            pid=self.pid,
            worker_instance_id=(
                None
                if self._ready is None
                else str(self._ready.get("worker_instance_id"))
            ),
            request_count=self._request_count,
            predict_request_count=self._predict_request_count,
            model_load_count=(
                None
                if self._ready is None
                else int(self._ready.get("model_load_count", 0))
            ),
        )

    def _resolved_output_root(self) -> Path:
        value = (
            self._cfg.output_root
            if self._cfg.output_root is not None
            else self._cfg.project / "outputs" / "cache" / "boltz2_resident"
        )
        value = Path(value).resolve()
        project = Path(self._cfg.project).resolve()
        expected = (project / "outputs" / "cache" / "boltz2_resident").resolve()
        try:
            value.relative_to(expected)
        except ValueError as exc:
            raise BoltzResidentWorkerError(
                "Boltz resident output_root must be under "
                "FoldBindRL_next/outputs/cache/boltz2_resident"
            ) from exc
        return value

    def _prepare_policy(self) -> tuple[Boltz2RuntimePolicy, dict[str, Any]]:
        project = Path(self._cfg.project).resolve()
        cache = Path(self._cfg.boltz_cache).resolve()
        expected_cache = (project / "cache" / "boltz2").resolve()
        if cache != expected_cache:
            raise BoltzResidentWorkerError(
                "Boltz resident cache must be FoldBindRL_next/cache/boltz2"
            )

        assets = audit_boltz2_offline_assets(cache)
        policy = Boltz2RuntimePolicy(
            provider_id="boltz2-cli-complex-v1",
            model_version="boltz2",
            installed_boltz_version=self._cfg.expected_boltz_version,
            base_config_fingerprint=self._cfg.base_config_fingerprint,
            recycling_steps=int(self._cfg.recycling_steps),
            sampling_steps=int(self._cfg.sampling_steps),
            diffusion_samples=int(self._cfg.diffusion_samples),
            offline_asset_fingerprint=assets["offline_asset_fingerprint"],
            mols_archive_sha256=assets["mols_archive_sha256"],
            structure_checkpoint_sha256=assets[
                "structure_checkpoint_sha256"
            ],
            affinity_checkpoint_sha256=assets[
                "affinity_checkpoint_sha256"
            ],
            mols_inventory_sha256=assets["mols_inventory_sha256"],
            max_parallel_samples=int(self._cfg.max_parallel_samples),
            random_seed=int(self._cfg.random_seed),
            step_scale=float(self._cfg.step_scale),
        )
        policy.validate()
        return policy, assets

    def _argv(self) -> list[str]:
        if self._policy is None or self._offline_assets is None:
            raise BoltzResidentWorkerError(
                "Boltz runtime policy has not been prepared"
            )
        argv = [
            str(self._cfg.boltz_python),
            str(self._cfg.worker_script),
            "--project-root",
            str(Path(self._cfg.project).resolve()),
            "--boltz-cache",
            str(Path(self._cfg.boltz_cache).resolve()),
            "--physical-gpu-id",
            str(self._cfg.gpu_physical),
            "--expected-boltz-version",
            self._cfg.expected_boltz_version,
            "--base-config-fingerprint",
            self._cfg.base_config_fingerprint,
            "--recycling-steps",
            str(self._cfg.recycling_steps),
            "--sampling-steps",
            str(self._cfg.sampling_steps),
            "--diffusion-samples",
            str(self._cfg.diffusion_samples),
            "--max-parallel-samples",
            str(self._cfg.max_parallel_samples),
            "--step-scale",
            str(self._cfg.step_scale),
            "--seed",
            str(self._cfg.random_seed),
            "--num-workers",
            str(self._cfg.num_workers),
            "--expected-runtime-policy-fingerprint",
            self._policy.fingerprint,
            "--expected-offline-asset-fingerprint",
            self._offline_assets["offline_asset_fingerprint"],
        ]
        if self._cfg.use_kernels:
            argv.append("--use-kernels")
        return argv

    def start(self) -> "BoltzResidentWorkerClient":
        if self._closed:
            raise BoltzResidentWorkerError("closed client cannot restart")
        if self._proc is not None:
            return self

        project = Path(self._cfg.project).resolve()
        if not self._cfg.boltz_python.is_file():
            raise BoltzResidentWorkerError(
                f"Boltz python missing: {self._cfg.boltz_python}"
            )
        if not self._cfg.worker_script.is_file():
            raise BoltzResidentWorkerError(
                f"Boltz worker script missing: {self._cfg.worker_script}"
            )

        self._policy, self._offline_assets = self._prepare_policy()
        output_root = self._resolved_output_root()
        output_root.mkdir(parents=True, exist_ok=True)

        stderr_target: Any = subprocess.PIPE
        if self._cfg.stderr_log is not None:
            self._cfg.stderr_log.parent.mkdir(parents=True, exist_ok=True)
            self._stderr_handle = self._cfg.stderr_log.open(
                "a",
                encoding="utf-8",
                buffering=1,
            )
            stderr_target = self._stderr_handle

        env = dict(os.environ)
        env["CUDA_VISIBLE_DEVICES"] = str(self._cfg.gpu_physical)
        env["PYTHONUNBUFFERED"] = "1"
        # Do not inherit a PYTHONPATH that could resolve the old FoldBindRL tree.
        env["PYTHONPATH"] = (
            f"{project / 'src'}{os.pathsep}{project}"
        )
        env["BOLTZ_CACHE"] = str(Path(self._cfg.boltz_cache).resolve())

        try:
            self._proc = self._popen_factory(
                self._argv(),
                shell=False,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=stderr_target,
                text=True,
                bufsize=1,
                env=env,
                cwd=str(project),
            )
            ready = self._read_response(self._cfg.startup_timeout_s)
            self._validate_ready(ready)
            self._ready = ready
            return self
        except Exception:
            self._close_owned_process(force=True)
            raise

    def _validate_ready(self, ready: Mapping[str, Any]) -> None:
        if ready.get("protocol") != PROTOCOL:
            raise BoltzResidentWorkerError("worker ready protocol mismatch")
        if ready.get("contract") != WORKER_CONTRACT:
            raise BoltzResidentWorkerError("worker contract mismatch")
        if ready.get("op") != "ready" or ready.get("status") != "PASS":
            raise BoltzResidentWorkerError(
                f"worker did not become ready: {dict(ready)}"
            )
        if ready.get("model_loaded") is not True:
            raise BoltzResidentWorkerError("Boltz resident model not loaded")
        if int(ready.get("model_load_count", 0)) != 1:
            raise BoltzResidentWorkerError(
                "Boltz resident worker must load the structure model exactly once"
            )
        if str(ready.get("gpu_physical")) != str(self._cfg.gpu_physical):
            raise BoltzResidentWorkerError("worker GPU binding mismatch")
        if ready.get("installed_boltz_version") != self._cfg.expected_boltz_version:
            raise BoltzResidentWorkerError("worker Boltz version mismatch")
        if self._policy is None or self._offline_assets is None:
            raise BoltzResidentWorkerError("client runtime policy missing")
        if ready.get("runtime_policy_fingerprint") != self._policy.fingerprint:
            raise BoltzResidentWorkerError(
                "worker runtime policy fingerprint mismatch"
            )
        if (
            ready.get("offline_asset_fingerprint")
            != self._offline_assets["offline_asset_fingerprint"]
        ):
            raise BoltzResidentWorkerError(
                "worker offline asset fingerprint mismatch"
            )
        if (
            Path(str(ready.get("boltz_cache_root", ""))).resolve()
            != Path(self._cfg.boltz_cache).resolve()
        ):
            raise BoltzResidentWorkerError("worker Boltz cache root mismatch")
        if ready.get("silent_network_downloads_forbidden") is not True:
            raise BoltzResidentWorkerError(
                "worker does not attest network-download guard"
            )
        if self._proc is None or int(ready.get("pid")) != int(self._proc.pid):
            raise BoltzResidentWorkerError(
                "worker PID does not match owned process handle"
            )

    def _readline_timeout(self, timeout_s: float) -> str:
        if self._proc is None or self._proc.stdout is None:
            raise BoltzResidentWorkerError("worker stdout unavailable")
        stdout = self._proc.stdout
        try:
            fd = stdout.fileno()
        except (AttributeError, OSError):
            line = stdout.readline()
            if not line:
                raise BoltzResidentWorkerError("worker stdout closed")
            return line

        deadline = time.monotonic() + timeout_s
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise BoltzResidentWorkerError("worker response timeout")
            readable, _, _ = select.select([fd], [], [], remaining)
            if not readable:
                raise BoltzResidentWorkerError("worker response timeout")
            line = stdout.readline()
            if line:
                return line
            rc = self._proc.poll()
            if rc is not None:
                raise BoltzResidentWorkerError(
                    f"worker exited before response: rc={rc}"
                )

    def _read_response(self, timeout_s: float) -> dict[str, Any]:
        raw = self._readline_timeout(timeout_s).strip()
        try:
            response = json.loads(raw)
        except json.JSONDecodeError as exc:
            raise BoltzResidentWorkerError(
                f"worker emitted non-JSON protocol stdout: {raw[:500]!r}"
            ) from exc
        if not isinstance(response, dict):
            raise BoltzResidentWorkerError("worker response must be an object")
        return response

    def _send(self, payload: Mapping[str, Any]) -> None:
        if self._proc is None or self._proc.stdin is None:
            raise BoltzResidentWorkerError("worker stdin unavailable")
        if self._proc.poll() is not None:
            raise BoltzResidentWorkerError(
                f"worker is not running: rc={self._proc.returncode}"
            )
        self._proc.stdin.write(
            json.dumps(
                dict(payload),
                ensure_ascii=False,
                sort_keys=True,
                separators=(",", ":"),
            )
            + "\n"
        )
        self._proc.stdin.flush()

    def _request(
        self,
        op: str,
        *,
        records: Sequence[Mapping[str, Any]] | None = None,
        timeout_s: float | None = None,
    ) -> dict[str, Any]:
        if self._closed:
            raise BoltzResidentWorkerError("client is closed")
        self.start()

        request_id = uuid.uuid4().hex
        payload: dict[str, Any] = {
            "protocol": PROTOCOL,
            "op": op,
            "request_id": request_id,
        }
        if records is not None:
            if self._policy is None or self._offline_assets is None:
                raise BoltzResidentWorkerError(
                    "runtime policy missing before predict"
                )
            worker_instance_id = str(
                (self._ready or {}).get("worker_instance_id", "")
            )
            if not worker_instance_id:
                raise BoltzResidentWorkerError(
                    "worker instance identity is missing"
                )
            request_output_root = (
                self._resolved_output_root()
                / worker_instance_id
                / request_id
            )
            payload.update(
                {
                    "records": [dict(record) for record in records],
                    "output_root": str(request_output_root),
                    "runtime_policy_fingerprint": self._policy.fingerprint,
                    "offline_asset_fingerprint":
                        self._offline_assets["offline_asset_fingerprint"],
                }
            )

        self._send(payload)
        self._request_count += 1
        if op == "predict":
            self._predict_request_count += 1

        response = self._read_response(
            self._cfg.request_timeout_s
            if timeout_s is None
            else timeout_s
        )

        if response.get("protocol") != PROTOCOL:
            raise BoltzResidentWorkerError("response protocol mismatch")
        if response.get("request_id") != request_id:
            raise BoltzResidentWorkerError("response request_id mismatch")
        if response.get("op") == "error":
            raise BoltzResidentWorkerError(
                f"worker error {response.get('error_type')}: "
                f"{response.get('message')}"
            )
        if self._proc is None or int(response.get("pid", self._proc.pid)) != int(
            self._proc.pid
        ):
            raise BoltzResidentWorkerError(
                "response PID differs from owned worker"
            )
        return response

    def health(self) -> bool:
        response = self._request("health")
        return (
            response.get("op") == "health_result"
            and response.get("status") == "PASS"
            and response.get("model_loaded") is True
            and int(response.get("model_load_count", 0)) == 1
        )

    def predict_records(
        self,
        records: Sequence[Mapping[str, Any]],
    ) -> dict[str, Any]:
        response = self._request("predict", records=records)
        if response.get("op") != "predict_result":
            raise BoltzResidentWorkerError(
                f"unexpected predict response: {response}"
            )
        if response.get("status") not in ("PASS", "PARTIAL", "FAIL"):
            raise BoltzResidentWorkerError("invalid predict status")
        if int(response.get("model_load_count", 0)) != 1:
            raise BoltzResidentWorkerError(
                "resident model-load count changed"
            )
        return response

    def _close_owned_process(self, *, force: bool) -> None:
        proc = self._proc
        if proc is None:
            self._finish_stderr()
            return

        try:
            if proc.poll() is None and not force:
                try:
                    request_id = uuid.uuid4().hex
                    self._send(
                        {
                            "protocol": PROTOCOL,
                            "op": "close",
                            "request_id": request_id,
                        }
                    )
                    response = self._read_response(self._cfg.close_timeout_s)
                    if (
                        response.get("op") != "close_result"
                        or response.get("request_id") != request_id
                        or response.get("status") != "PASS"
                    ):
                        raise BoltzResidentWorkerError(
                            f"invalid close response: {response}"
                        )
                except Exception:
                    pass

            if proc.poll() is None:
                try:
                    proc.wait(timeout=self._cfg.close_timeout_s)
                except subprocess.TimeoutExpired:
                    proc.terminate()
                    try:
                        proc.wait(timeout=self._cfg.close_timeout_s)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait(timeout=self._cfg.close_timeout_s)
        finally:
            self._proc = None
            self._finish_stderr()

    def _finish_stderr(self) -> None:
        if self._stderr_handle is not None:
            self._stderr_handle.close()
            self._stderr_handle = None

    def close(self) -> None:
        if self._closed:
            return
        self._close_owned_process(force=False)
        self._closed = True

    def __enter__(self) -> "BoltzResidentWorkerClient":
        return self.start()

    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> None:
        self.close()
R46_CLIENT_PY

cat >"$STAGE_ROOT/$ADAPTER_REL" <<'R46_ADAPTER_PY'
"""Convert run-scoped resident Boltz outputs to the frozen run-artifact contract."""

from __future__ import annotations

import hashlib
import json
import statistics
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
    sha256_file,
)
from foldbindrl.workers.boltz2_cli_complex import (
    BOLTZ2_EVIDENCE_CONTRACT,
    BOLTZ2_RUN_CONTRACT,
    Boltz2CLIError,
    Boltz2EvidenceStore,
    Boltz2RuntimePolicy,
    audit_boltz2_offline_assets,
    boltz_yaml,
    runtime_request_key,
    write_boltz2_run,
)

PROTOCOL = "BOLTZ_RESIDENT_JSONL_V1"
REQUEST_PLAN_CONTRACT = "terminal-boltz-resident-request-plan-v1"
ARTIFACT_ADAPTER_CONTRACT = "terminal-boltz-resident-artifact-adapter-v1"


class TerminalBoltzResidentArtifactError(RuntimeError):
    pass


@dataclass(frozen=True)
class TerminalBoltzResidentRequestPlan:
    contract: str
    workplan_path: Path
    workplan_sha256: str
    target_id: str
    runtime_policy: Boltz2RuntimePolicy
    runtime_policy_fingerprint: str
    offline_asset_fingerprint: str
    runtime_request_keys: tuple[str, ...]
    cached_runtime_request_keys: tuple[str, ...]
    pending_records: tuple[dict[str, Any], ...]
    tasks_by_runtime_key: Mapping[str, Mapping[str, Any]]


@dataclass(frozen=True)
class TerminalBoltzResidentRunArtifact:
    contract: str
    path: Path
    sha256: str
    record_count: int
    runtime_policy_fingerprint: str
    offline_asset_fingerprint: str
    resident_worker_pid: int | None
    resident_worker_instance_id: str | None
    resident_worker_request_index: int | None


def _confidence_summary(value: Mapping[str, Any]) -> dict[str, float]:
    keys = (
        "confidence_score",
        "ptm",
        "iptm",
        "protein_iptm",
        "complex_plddt",
        "complex_iplddt",
    )
    missing = [
        key for key in keys
        if not isinstance(value.get(key), (int, float))
    ]
    if missing:
        raise TerminalBoltzResidentArtifactError(
            f"Boltz confidence JSON lacks numeric fields: {missing}"
        )
    return {key: float(value[key]) for key in keys}


def _require_under(path: Path, root: Path, *, field: str) -> Path:
    value = path.resolve()
    root = root.resolve()
    try:
        value.relative_to(root)
    except ValueError as exc:
        raise TerminalBoltzResidentArtifactError(
            f"{field} escapes FoldBindRL_next: {value}"
        ) from exc
    return value


def _assert_pristine_learning_state(workplan: Mapping[str, Any]) -> None:
    backup_keys = (
        "mcts_backup_count",
        "native_terminal_tree_backup_count",
    )
    present = [key for key in backup_keys if key in workplan]
    if not present:
        raise TerminalBoltzResidentArtifactError(
            "Boltz workplan lacks a terminal-backup audit field"
        )
    try:
        backups = [int(workplan[key]) for key in present]
        replay = int(workplan.get("rl_replay_record_count", -1))
    except (TypeError, ValueError) as exc:
        raise TerminalBoltzResidentArtifactError(
            "Boltz workplan learning-state audit is not integral"
        ) from exc
    if any(value != 0 for value in backups) or replay != 0:
        raise TerminalBoltzResidentArtifactError(
            "Boltz workplan already contains learning state"
        )


class TerminalBoltzResidentArtifactAdapter:
    """Prepare resident requests and materialize the existing Boltz run schema."""

    def __init__(
        self,
        *,
        project_root: Path,
        boltz_cache: Path,
        physical_gpu_id: int = 3,
        expected_boltz_version: str = "2.2.1",
    ) -> None:
        self.project_root = Path(project_root).resolve()
        self.boltz_cache = _require_under(
            Path(boltz_cache),
            self.project_root,
            field="Boltz cache",
        )
        expected = (self.project_root / "cache" / "boltz2").resolve()
        if self.boltz_cache != expected:
            raise TerminalBoltzResidentArtifactError(
                "Boltz cache must be FoldBindRL_next/cache/boltz2"
            )
        self.physical_gpu_id = int(physical_gpu_id)
        self.expected_boltz_version = expected_boltz_version
        self.store = Boltz2EvidenceStore(self.project_root)

    def _runtime_policy(
        self,
        tasks: Sequence[Mapping[str, Any]],
    ) -> tuple[Boltz2RuntimePolicy, dict[str, Any]]:
        if not tasks:
            raise TerminalBoltzResidentArtifactError(
                "Boltz resident workplan contains no tasks"
            )
        assets = audit_boltz2_offline_assets(self.boltz_cache)
        first = tasks[0]
        policy = Boltz2RuntimePolicy(
            provider_id=str(first["provider_id"]),
            model_version=str(first["model_version"]),
            installed_boltz_version=self.expected_boltz_version,
            base_config_fingerprint=str(first["config_fingerprint"]),
            recycling_steps=int(first["recycling_steps"]),
            sampling_steps=int(first["sampling_steps"]),
            diffusion_samples=int(first["diffusion_samples"]),
            offline_asset_fingerprint=assets["offline_asset_fingerprint"],
            mols_archive_sha256=assets["mols_archive_sha256"],
            structure_checkpoint_sha256=assets[
                "structure_checkpoint_sha256"
            ],
            affinity_checkpoint_sha256=assets[
                "affinity_checkpoint_sha256"
            ],
            mols_inventory_sha256=assets["mols_inventory_sha256"],
        )
        policy.validate()

        for task in tasks:
            if (
                task["provider_id"] != policy.provider_id
                or task["model_version"] != policy.model_version
                or task["config_fingerprint"] != policy.base_config_fingerprint
                or int(task["recycling_steps"]) != policy.recycling_steps
                or int(task["sampling_steps"]) != policy.sampling_steps
                or int(task["diffusion_samples"]) != policy.diffusion_samples
            ):
                raise TerminalBoltzResidentArtifactError(
                    "Boltz workplan tasks have different runtime configurations"
                )
        return policy, assets

    def build_request_plan(
        self,
        workplan_artifact: Path,
        *,
        expected_workplan_sha256: str | None = None,
    ) -> TerminalBoltzResidentRequestPlan:
        try:
            workplan_path, workplan = load_content_addressed(
                workplan_artifact,
                "boltz2-complex-execution-workplan-v1",
            )
        except Exception as exc:
            raise TerminalBoltzResidentArtifactError(
                f"Boltz workplan load failed: {exc}"
            ) from exc

        if (
            expected_workplan_sha256 is not None
            and workplan_path.stem != expected_workplan_sha256
        ):
            raise TerminalBoltzResidentArtifactError(
                "Boltz workplan SHA256 differs from expected authority"
            )
        _assert_pristine_learning_state(workplan)

        raw_tasks = workplan.get("tasks")
        if not isinstance(raw_tasks, list):
            raise TerminalBoltzResidentArtifactError(
                "Boltz workplan tasks must be a list"
            )
        tasks = sorted(raw_tasks, key=lambda item: str(item["task_id"]))
        if not tasks or len(tasks) != int(workplan.get("task_count", -1)):
            raise TerminalBoltzResidentArtifactError(
                "Boltz workplan task inventory differs"
            )

        policy, assets = self._runtime_policy(tasks)
        runtime_fingerprint = policy.fingerprint

        runtime_keys: list[str] = []
        cached: list[str] = []
        pending: list[dict[str, Any]] = []
        task_map: dict[str, Mapping[str, Any]] = {}

        for task in tasks:
            key = runtime_request_key(
                str(task["request_cache_key"]),
                runtime_fingerprint,
            )
            if key in task_map:
                raise TerminalBoltzResidentArtifactError(
                    "Boltz runtime request key duplicated"
                )
            task_map[key] = task
            runtime_keys.append(key)

            if self.store.load(key) is not None:
                cached.append(key)
                continue

            yaml_bytes = boltz_yaml(
                str(task["receptor_resource"]["sequence"]),
                str(task["binder_resource"]["sequence"]),
            )
            pending.append(
                {
                    "record_id": key,
                    "input_yaml": yaml_bytes.decode("utf-8"),
                    "input_yaml_sha256": hashlib.sha256(
                        yaml_bytes
                    ).hexdigest(),
                }
            )

        return TerminalBoltzResidentRequestPlan(
            contract=REQUEST_PLAN_CONTRACT,
            workplan_path=workplan_path,
            workplan_sha256=workplan_path.stem,
            target_id=str(workplan["target_id"]),
            runtime_policy=policy,
            runtime_policy_fingerprint=runtime_fingerprint,
            offline_asset_fingerprint=assets[
                "offline_asset_fingerprint"
            ],
            runtime_request_keys=tuple(sorted(runtime_keys)),
            cached_runtime_request_keys=tuple(sorted(cached)),
            pending_records=tuple(pending),
            tasks_by_runtime_key=task_map,
        )

    def materialize_run_artifact(
        self,
        plan: TerminalBoltzResidentRequestPlan,
        worker_response: Mapping[str, Any] | None,
        *,
        write: bool = True,
    ) -> TerminalBoltzResidentRunArtifact:
        if plan.contract != REQUEST_PLAN_CONTRACT:
            raise TerminalBoltzResidentArtifactError(
                "resident request plan contract mismatch"
            )

        pending_keys = {
            str(record["record_id"])
            for record in plan.pending_records
        }
        worker_pid: int | None = None
        worker_instance_id: str | None = None
        worker_request_index: int | None = None
        model_load_count = 0

        response_records: dict[str, Mapping[str, Any]] = {}

        if pending_keys:
            if not isinstance(worker_response, Mapping):
                raise TerminalBoltzResidentArtifactError(
                    "resident worker response is required for pending tasks"
                )
            if (
                worker_response.get("protocol") != PROTOCOL
                or worker_response.get("op") != "predict_result"
                or worker_response.get("status") != "PASS"
            ):
                raise TerminalBoltzResidentArtifactError(
                    "resident worker response contract/status differs"
                )
            if (
                worker_response.get("runtime_policy_fingerprint")
                != plan.runtime_policy_fingerprint
            ):
                raise TerminalBoltzResidentArtifactError(
                    "worker runtime policy fingerprint differs"
                )
            if (
                worker_response.get("offline_asset_fingerprint")
                != plan.offline_asset_fingerprint
            ):
                raise TerminalBoltzResidentArtifactError(
                    "worker offline asset fingerprint differs"
                )
            model_load_count = int(
                worker_response.get("model_load_count", 0)
            )
            if model_load_count != 1:
                raise TerminalBoltzResidentArtifactError(
                    "resident worker did not retain exactly one model load"
                )
            worker_pid = int(worker_response["pid"])
            worker_instance_id = str(
                worker_response["worker_instance_id"]
            )
            worker_request_index = int(
                worker_response.get("predict_request_count", 0)
            )

            rows = worker_response.get("records")
            if not isinstance(rows, list):
                raise TerminalBoltzResidentArtifactError(
                    "resident worker result inventory missing"
                )
            for row in rows:
                if not isinstance(row, Mapping):
                    raise TerminalBoltzResidentArtifactError(
                        "resident worker result row must be a mapping"
                    )
                key = str(row.get("record_id", ""))
                if key in response_records:
                    raise TerminalBoltzResidentArtifactError(
                        "resident worker result identity duplicated"
                    )
                response_records[key] = row
            if set(response_records) != pending_keys:
                raise TerminalBoltzResidentArtifactError(
                    "resident worker result inventory differs from pending tasks"
                )
        elif worker_response is not None:
            raise TerminalBoltzResidentArtifactError(
                "worker response supplied although all tasks are cache hits"
            )

        for key in sorted(pending_keys):
            task = plan.tasks_by_runtime_key[key]
            row = response_records[key]
            structure = _require_under(
                Path(str(row["structure_path"])),
                self.project_root,
                field="resident structure output",
            )
            confidence_path = _require_under(
                Path(str(row["confidence_path"])),
                self.project_root,
                field="resident confidence output",
            )
            if not structure.is_file() or not confidence_path.is_file():
                raise TerminalBoltzResidentArtifactError(
                    "resident Boltz output file is missing"
                )
            if sha256_file(structure) != row.get("structure_sha256"):
                raise TerminalBoltzResidentArtifactError(
                    "resident structure SHA256 differs"
                )
            if sha256_file(confidence_path) != row.get(
                "confidence_sha256"
            ):
                raise TerminalBoltzResidentArtifactError(
                    "resident confidence SHA256 differs"
                )
            confidence = json.loads(
                confidence_path.read_text(encoding="utf-8")
            )
            if not isinstance(confidence, Mapping):
                raise TerminalBoltzResidentArtifactError(
                    "resident confidence JSON is not an object"
                )

            expected_yaml = boltz_yaml(
                str(task["receptor_resource"]["sequence"]),
                str(task["binder_resource"]["sequence"]),
            )
            expected_yaml_sha = hashlib.sha256(expected_yaml).hexdigest()
            if row.get("input_yaml_sha256") != expected_yaml_sha:
                raise TerminalBoltzResidentArtifactError(
                    "resident input YAML SHA256 differs"
                )

            self.store.store(
                runtime_key=key,
                source_structure=structure,
                confidence=confidence,
                document={
                    "contract": BOLTZ2_EVIDENCE_CONTRACT,
                    "runtime_request_key": key,
                    "base_request_cache_key": task["request_cache_key"],
                    "runtime_policy_fingerprint":
                        plan.runtime_policy_fingerprint,
                    "runtime_policy": plan.runtime_policy.__dict__,
                    "target_id": plan.target_id,
                    "root_ids": task["root_ids"],
                    "receptor_sha256":
                        task["receptor_resource"]["sha256"],
                    "receptor_chain_id": "A",
                    "receptor_sequence_length": int(
                        task["receptor_resource"]["sequence_length"]
                    ),
                    "binder_chain_id": "B",
                    "binder_sequence":
                        task["binder_resource"]["sequence"],
                    "binder_sequence_length": int(
                        task["binder_resource"]["sequence_length"]
                    ),
                    "input_yaml_sha256": expected_yaml_sha,
                    "confidence_summary":
                        _confidence_summary(confidence),
                    "real_model_called": True,
                    "prediction_status": "COMPLETE",
                    "resident_runtime_contract":
                        ARTIFACT_ADAPTER_CONTRACT,
                    "resident_worker_pid": worker_pid,
                    "resident_worker_instance_id": worker_instance_id,
                    "resident_worker_request_index":
                        worker_request_index,
                    "resident_model_load_count": model_load_count,
                },
            )

        records = []
        for key in plan.runtime_request_keys:
            record = self.store.load(key)
            if record is None:
                raise TerminalBoltzResidentArtifactError(
                    f"Boltz evidence record missing after resident run: {key}"
                )
            records.append(record)

        confidence_scores = [
            float(record["confidence_summary"]["confidence_score"])
            for record in records
        ]
        run_document = {
            "contract": BOLTZ2_RUN_CONTRACT,
            "target_id": plan.target_id,
            "boltz2_workplan_sha256": plan.workplan_sha256,
            "runtime_policy_fingerprint":
                plan.runtime_policy_fingerprint,
            "runtime_policy": plan.runtime_policy.__dict__,
            "offline_asset_fingerprint":
                plan.offline_asset_fingerprint,
            "boltz_cache_root": str(self.boltz_cache),
            "physical_gpu_id": self.physical_gpu_id,
            "selected_task_count": len(plan.runtime_request_keys),
            "total_workplan_task_count": len(plan.runtime_request_keys),
            "cache_hit_count_before_execution":
                len(plan.cached_runtime_request_keys),
            "prediction_request_count_executed": len(pending_keys),
            "verified_record_count": len(records),
            "model_process_count": 1 if pending_keys else 0,
            "real_boltz_called": bool(pending_keys),
            "runtime_request_keys":
                list(plan.runtime_request_keys),
            "confidence_score_count": len(confidence_scores),
            "confidence_score_minimum": min(confidence_scores),
            "confidence_score_median":
                statistics.median(confidence_scores),
            "confidence_score_maximum": max(confidence_scores),
            "execution_scope": "FULL",
            "complex_prediction_stage_status": "COMPLETE",
            "complex_evaluation_status": "PENDING",
            "mcts_backup_count": 0,
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "execution_mode":
                "RUN_SCOPED_RESIDENT_BOLTZ_INPROCESS_V1",
            "resident_worker_pid": worker_pid,
            "resident_worker_instance_id": worker_instance_id,
            "resident_worker_request_index": worker_request_index,
            "resident_model_load_count": model_load_count,
        }

        if not write:
            raise TerminalBoltzResidentArtifactError(
                "current-run Boltz artifact adapter requires write=True"
            )
        try:
            path, digest, verified = write_boltz2_run(
                self.project_root,
                run_document,
            )
        except Boltz2CLIError as exc:
            raise TerminalBoltzResidentArtifactError(str(exc)) from exc
        if not verified or sha256_file(path) != digest:
            raise TerminalBoltzResidentArtifactError(
                "resident Boltz run artifact roundtrip verification failed"
            )

        return TerminalBoltzResidentRunArtifact(
            contract=ARTIFACT_ADAPTER_CONTRACT,
            path=path,
            sha256=digest,
            record_count=len(records),
            runtime_policy_fingerprint=
                plan.runtime_policy_fingerprint,
            offline_asset_fingerprint=
                plan.offline_asset_fingerprint,
            resident_worker_pid=worker_pid,
            resident_worker_instance_id=worker_instance_id,
            resident_worker_request_index=worker_request_index,
        )
R46_ADAPTER_PY

cat >"$STAGE_ROOT/$WORKER_TEST_REL" <<'R46_WORKER_TEST_PY'
from __future__ import annotations

import ast
import importlib.util
from pathlib import Path


PROJECT = Path(__file__).resolve().parents[3]
WORKER = PROJECT / "scripts" / "workers" / "boltz_resident_jsonl_worker.py"


def _load_worker_module():
    spec = importlib.util.spec_from_file_location(
        "foldbindrl_r46_boltz_resident_worker",
        WORKER,
    )
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class _FakeRuntime:
    runtime_policy_fingerprint = "runtime-fingerprint"
    offline_assets = {"offline_asset_fingerprint": "offline-fingerprint"}
    worker_instance_id = "worker-instance"
    model_load_count = 1
    trainer_create_count = 0
    predict_request_count = 0
    closed = False

    def health_document(self):
        return {
            "protocol": "BOLTZ_RESIDENT_JSONL_V1",
            "contract": "run-scoped-resident-boltz-worker-v1",
            "op": "health_result",
            "status": "PASS",
            "pid": 1234,
            "worker_instance_id": self.worker_instance_id,
            "model_loaded": not self.closed,
            "model_load_count": self.model_load_count,
            "trainer_create_count": self.trainer_create_count,
            "predict_request_count": self.predict_request_count,
            "runtime_policy_fingerprint": self.runtime_policy_fingerprint,
            "offline_asset_fingerprint":
                self.offline_assets["offline_asset_fingerprint"],
        }

    def predict(self, records, *, output_root):
        self.predict_request_count += 1
        return [
            {
                "record_id": row["record_id"],
                "input_yaml_sha256": row["input_yaml_sha256"],
                "structure_path": str(Path(output_root) / f"{row['record_id']}.cif"),
                "structure_sha256": "s" * 64,
                "confidence_path": str(
                    Path(output_root) / f"{row['record_id']}.json"
                ),
                "confidence_sha256": "c" * 64,
            }
            for row in records
        ]

    def close(self):
        self.closed = True


def _call_name(node):
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        return _call_name(node.value) + "." + node.attr
    return ""


def test_worker_service_reuses_one_runtime_for_multiple_predict_requests(tmp_path):
    module = _load_worker_module()
    runtime = _FakeRuntime()
    service = module.BoltzResidentJSONLService(runtime)

    health, close = service.dispatch(
        {
            "protocol": module.PROTOCOL,
            "op": "health",
            "request_id": "health-1",
        }
    )
    assert close is False
    assert health["status"] == "PASS"
    assert health["model_load_count"] == 1

    record = {
        "record_id": "r1",
        "input_yaml": "version: 1\n",
        "input_yaml_sha256": "y" * 64,
    }
    for request_id in ("predict-1", "predict-2"):
        response, close = service.dispatch(
            {
                "protocol": module.PROTOCOL,
                "op": "predict",
                "request_id": request_id,
                "runtime_policy_fingerprint":
                    runtime.runtime_policy_fingerprint,
                "offline_asset_fingerprint":
                    runtime.offline_assets["offline_asset_fingerprint"],
                "records": [record],
                "output_root": str(tmp_path / request_id),
            }
        )
        assert close is False
        assert response["status"] == "PASS"
        assert response["model_load_count"] == 1

    assert runtime.predict_request_count == 2
    assert runtime.model_load_count == 1

    response, close = service.dispatch(
        {
            "protocol": module.PROTOCOL,
            "op": "close",
            "request_id": "close-1",
        }
    )
    assert close is True
    assert response["status"] == "PASS"
    assert runtime.closed is True


def test_worker_static_model_load_and_network_contract():
    source = WORKER.read_text(encoding="utf-8")
    tree = ast.parse(source)

    calls = [
        _call_name(node.func)
        for node in ast.walk(tree)
        if isinstance(node, ast.Call)
    ]

    assert sum(name.endswith("Boltz2.load_from_checkpoint") for name in calls) == 1
    assert sum(name.endswith("trainer.predict") for name in calls) == 1
    assert not any(name.endswith("download_boltz2") for name in calls)
    assert not any(name.startswith("subprocess.") for name in calls)
    assert "pkill" not in source
    assert "killall" not in source
    assert "shell=True" not in source
    assert "self._seed_everything(self.policy.random_seed)" in source
R46_WORKER_TEST_PY

cat >"$STAGE_ROOT/$CLIENT_TEST_REL" <<'R46_CLIENT_TEST_PY'
from __future__ import annotations

import io
import json
from pathlib import Path
from types import SimpleNamespace

import foldbindrl.runtime.boltz_resident_worker_client as client_module
from foldbindrl.runtime.boltz_resident_worker_client import (
    BoltzResidentWorkerClient,
    BoltzResidentWorkerConfig,
)


class _FakeProc:
    def __init__(self, stdout_text: str):
        self.pid = 4321
        self.returncode = None
        self.stdin = io.StringIO()
        self.stdout = io.StringIO(stdout_text)
        self.stderr = io.StringIO()
        self.terminated = False
        self.killed = False

    def poll(self):
        return self.returncode

    def wait(self, timeout=None):
        self.returncode = 0
        return 0

    def terminate(self):
        self.terminated = True
        self.returncode = 0

    def kill(self):
        self.killed = True
        self.returncode = -9


def _jsonl(rows):
    return "".join(json.dumps(row) + "\n" for row in rows)


def test_client_owns_one_process_and_reuses_it(monkeypatch, tmp_path):
    project = tmp_path / "FoldBindRL_next"
    cache = project / "cache" / "boltz2"
    worker = project / "scripts" / "workers" / "boltz_resident_jsonl_worker.py"
    boltz_python = tmp_path / "boltz-python"

    cache.mkdir(parents=True)
    worker.parent.mkdir(parents=True)
    worker.write_text("# fake worker\n", encoding="utf-8")
    boltz_python.write_text("# fake python\n", encoding="utf-8")

    policy = SimpleNamespace(fingerprint="policy-fingerprint")
    assets = {"offline_asset_fingerprint": "offline-fingerprint"}

    ready = {
        "protocol": "BOLTZ_RESIDENT_JSONL_V1",
        "contract": "run-scoped-resident-boltz-worker-v1",
        "op": "ready",
        "status": "PASS",
        "pid": 4321,
        "worker_instance_id": "worker-1",
        "model_loaded": True,
        "model_load_count": 1,
        "gpu_physical": "3",
        "installed_boltz_version": "2.2.1",
        "runtime_policy_fingerprint": "policy-fingerprint",
        "offline_asset_fingerprint": "offline-fingerprint",
        "boltz_cache_root": str(cache.resolve()),
        "silent_network_downloads_forbidden": True,
    }
    health = {
        "protocol": "BOLTZ_RESIDENT_JSONL_V1",
        "op": "health_result",
        "request_id": "health-id",
        "status": "PASS",
        "pid": 4321,
        "model_loaded": True,
        "model_load_count": 1,
    }
    predict = {
        "protocol": "BOLTZ_RESIDENT_JSONL_V1",
        "op": "predict_result",
        "request_id": "predict-id",
        "status": "PASS",
        "pid": 4321,
        "model_load_count": 1,
        "records": [],
    }
    close = {
        "protocol": "BOLTZ_RESIDENT_JSONL_V1",
        "op": "close_result",
        "request_id": "close-id",
        "status": "PASS",
        "pid": 4321,
    }

    proc = _FakeProc(_jsonl([ready, health, predict, close]))
    popen_calls = []

    def popen_factory(argv, **kwargs):
        popen_calls.append((argv, kwargs))
        return proc

    ids = iter(("health-id", "predict-id", "close-id"))
    monkeypatch.setattr(
        client_module.uuid,
        "uuid4",
        lambda: SimpleNamespace(hex=next(ids)),
    )

    cfg = BoltzResidentWorkerConfig(
        project=project,
        boltz_python=boltz_python,
        worker_script=worker,
        boltz_cache=cache,
        base_config_fingerprint="base",
        recycling_steps=3,
        sampling_steps=200,
        diffusion_samples=1,
        gpu_physical="3",
    )
    client = BoltzResidentWorkerClient(
        cfg,
        popen_factory=popen_factory,
    )
    monkeypatch.setattr(
        client,
        "_prepare_policy",
        lambda: (policy, assets),
    )

    returned = client.start()
    assert returned is client
    assert client.pid == 4321
    assert len(popen_calls) == 1
    assert client.health() is True
    response = client.predict_records([])
    assert response["model_load_count"] == 1
    assert len(popen_calls) == 1

    argv, kwargs = popen_calls[0]
    assert kwargs["shell"] is False
    assert kwargs["env"]["CUDA_VISIBLE_DEVICES"] == "3"
    assert kwargs["env"]["BOLTZ_CACHE"] == str(cache.resolve())
    assert kwargs["env"]["PYTHONPATH"] == (
        f"{project.resolve() / 'src'}:{project.resolve()}"
    )
    assert "/public/ldx/x_proj/FoldBindRL/" not in kwargs["env"]["PYTHONPATH"]
    assert str(worker) in argv

    client.close()
    assert client.stats.closed is True
    assert proc.terminated is False
    assert proc.killed is False


def test_client_source_has_no_broad_kill():
    source = Path(client_module.__file__).read_text(encoding="utf-8")
    assert "pkill" not in source
    assert "killall" not in source
    assert "shell=True" not in source
    assert "os.kill(" not in source
    assert "os.killpg(" not in source
R46_CLIENT_TEST_PY

cat >"$STAGE_ROOT/$ADAPTER_TEST_REL" <<'R46_ADAPTER_TEST_PY'
from __future__ import annotations

import hashlib
import json
from pathlib import Path
from types import SimpleNamespace

import pytest

import foldbindrl.runtime.terminal_boltz_resident_artifact_adapter as adapter_module
from foldbindrl.runtime.terminal_boltz_resident_artifact_adapter import (
    ARTIFACT_ADAPTER_CONTRACT,
    REQUEST_PLAN_CONTRACT,
    TerminalBoltzResidentArtifactAdapter,
    TerminalBoltzResidentArtifactError,
    TerminalBoltzResidentRequestPlan,
)
from foldbindrl.workers.boltz2_cli_complex import (
    BOLTZ2_EVIDENCE_CONTRACT,
    BOLTZ2_RUN_CONTRACT,
    boltz_yaml,
)


def _sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


class _FakeStore:
    def __init__(self, project: Path):
        self.project = project
        self.records = {}

    def store(self, *, runtime_key, source_structure, confidence, document):
        record = {
            **document,
            "structure_path": str(
                Path(source_structure).resolve().relative_to(self.project)
            ),
            "structure_sha256": _sha(Path(source_structure)),
            "confidence_path": "fake-confidence.json",
            "confidence_sha256": "f" * 64,
        }
        self.records[runtime_key] = record
        return record

    def load(self, runtime_key):
        return self.records.get(runtime_key)


def test_adapter_materializes_existing_evidence_and_run_contracts(
    monkeypatch,
    tmp_path,
):
    project = (tmp_path / "FoldBindRL_next").resolve()
    cache = project / "cache" / "boltz2"
    cache.mkdir(parents=True)

    adapter = TerminalBoltzResidentArtifactAdapter(
        project_root=project,
        boltz_cache=cache,
        physical_gpu_id=3,
    )
    fake_store = _FakeStore(project)
    adapter.store = fake_store

    runtime_key = "k" * 64
    task = {
        "request_cache_key": "a" * 64,
        "root_ids": ["root-1"],
        "receptor_resource": {
            "sha256": "b" * 64,
            "sequence": "ACDE",
            "sequence_length": 4,
        },
        "binder_resource": {
            "sequence": "FGHI",
            "sequence_length": 4,
        },
    }
    expected_yaml = boltz_yaml("ACDE", "FGHI")
    expected_yaml_sha = hashlib.sha256(expected_yaml).hexdigest()

    policy = SimpleNamespace(
        provider_id="boltz2-cli-complex-v1",
        model_version="boltz2",
        base_config_fingerprint="base",
        recycling_steps=3,
        sampling_steps=200,
        diffusion_samples=1,
        fingerprint="runtime-fingerprint",
    )
    plan = TerminalBoltzResidentRequestPlan(
        contract=REQUEST_PLAN_CONTRACT,
        workplan_path=project / "cache" / "workplan.json",
        workplan_sha256="w" * 64,
        target_id="pdl1",
        runtime_policy=policy,
        runtime_policy_fingerprint="runtime-fingerprint",
        offline_asset_fingerprint="offline-fingerprint",
        runtime_request_keys=(runtime_key,),
        cached_runtime_request_keys=(),
        pending_records=(
            {
                "record_id": runtime_key,
                "input_yaml": expected_yaml.decode("utf-8"),
                "input_yaml_sha256": expected_yaml_sha,
            },
        ),
        tasks_by_runtime_key={runtime_key: task},
    )

    output = (
        project
        / "outputs"
        / "cache"
        / "boltz2_resident"
        / "worker-1"
        / "request-1"
    )
    output.mkdir(parents=True)
    structure = output / "model.cif"
    confidence = output / "confidence.json"
    structure.write_text("data_test\n", encoding="utf-8")
    confidence_doc = {
        "confidence_score": 0.8,
        "ptm": 0.7,
        "iptm": 0.6,
        "protein_iptm": 0.6,
        "complex_plddt": 0.75,
        "complex_iplddt": 0.72,
    }
    confidence.write_text(
        json.dumps(confidence_doc),
        encoding="utf-8",
    )

    worker_response = {
        "protocol": "BOLTZ_RESIDENT_JSONL_V1",
        "op": "predict_result",
        "status": "PASS",
        "pid": 9876,
        "worker_instance_id": "worker-1",
        "predict_request_count": 1,
        "model_load_count": 1,
        "runtime_policy_fingerprint": "runtime-fingerprint",
        "offline_asset_fingerprint": "offline-fingerprint",
        "records": [
            {
                "record_id": runtime_key,
                "input_yaml_sha256": expected_yaml_sha,
                "structure_path": str(structure),
                "structure_sha256": _sha(structure),
                "confidence_path": str(confidence),
                "confidence_sha256": _sha(confidence),
            }
        ],
    }

    captured = {}

    def fake_write(project_root, document):
        captured.update(document)
        path = project / "cache" / "boltz2_complex_runs" / "run.json"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"resident-run-artifact")
        digest = _sha(path)
        return path, digest, True

    monkeypatch.setattr(
        adapter_module,
        "write_boltz2_run",
        fake_write,
    )

    result = adapter.materialize_run_artifact(
        plan,
        worker_response,
    )

    assert result.contract == ARTIFACT_ADAPTER_CONTRACT
    assert result.resident_worker_pid == 9876
    assert result.resident_worker_instance_id == "worker-1"

    evidence = fake_store.records[runtime_key]
    assert evidence["contract"] == BOLTZ2_EVIDENCE_CONTRACT
    assert evidence["real_model_called"] is True
    assert evidence["prediction_status"] == "COMPLETE"
    assert evidence["resident_model_load_count"] == 1

    assert captured["contract"] == BOLTZ2_RUN_CONTRACT
    assert captured["execution_scope"] == "FULL"
    assert captured["complex_prediction_stage_status"] == "COMPLETE"
    assert captured["selected_task_count"] == 1
    assert captured["total_workplan_task_count"] == 1
    assert captured["verified_record_count"] == 1
    assert captured["mcts_backup_count"] == 0
    assert captured["native_terminal_tree_backup_count"] == 0
    assert captured["rl_replay_record_count"] == 0
    assert captured["production_mcts_eligible"] is False
    assert captured["production_rl_training_eligible"] is False
    assert (
        captured["execution_mode"]
        == "RUN_SCOPED_RESIDENT_BOLTZ_INPROCESS_V1"
    )


def test_adapter_rejects_old_foldbindrl_cache(tmp_path):
    project = (tmp_path / "FoldBindRL_next").resolve()
    project.mkdir()

    with pytest.raises(TerminalBoltzResidentArtifactError):
        TerminalBoltzResidentArtifactAdapter(
            project_root=project,
            boltz_cache=Path(
                "/public/ldx/x_proj/FoldBindRL/cache/boltz2"
            ),
        )
R46_ADAPTER_TEST_PY

cat >"$STAGE_ROOT/$ENTRY_TEST_REL" <<'R46_ENTRY_TEST_PY'
from __future__ import annotations

import ast
import importlib.util
import sys
from pathlib import Path


PROJECT = Path(__file__).resolve().parents[3]
ENTRYPOINT = PROJECT / "scripts" / "run" / "run_controlled_terminal_only_evaluation.py"


def _load_entrypoint():
    module_name = "foldbindrl_r46_controlled_terminal_entrypoint"
    spec = importlib.util.spec_from_file_location(
        module_name,
        ENTRYPOINT,
    )
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)

    # dataclasses resolves postponed annotations through
    # sys.modules[cls.__module__]. Register the temporary module before
    # exec_module(), matching normal Python import semantics.
    previous = sys.modules.get(module_name)
    sys.modules[module_name] = module
    try:
        spec.loader.exec_module(module)
    except Exception:
        if previous is None:
            sys.modules.pop(module_name, None)
        else:
            sys.modules[module_name] = previous
        raise
    return module


class _FakeClient:
    def __init__(self):
        self.start_count = 0
        self.close_count = 0
        self.predict_count = 0

    def start(self):
        self.start_count += 1
        return self

    def predict_records(self, records):
        self.predict_count += 1
        return {"records": list(records)}

    def close(self):
        self.close_count += 1


def test_entrypoint_owns_one_client_for_entire_context():
    module = _load_entrypoint()
    fake = _FakeClient()

    with module.owned_run_scoped_resident_boltz_client(
        object(),
        client_factory=lambda config: fake,
    ) as client:
        assert client is fake
        client.predict_records([{"id": 1}])
        client.predict_records([{"id": 2}])

    assert fake.start_count == 1
    assert fake.predict_count == 2
    assert fake.close_count == 1


def test_entrypoint_main_does_not_execute_resident_boltz_yet():
    source = ENTRYPOINT.read_text(encoding="utf-8")
    tree = ast.parse(source)

    functions = {
        node.name: node
        for node in tree.body
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    }
    required = {
        "build_run_scoped_resident_boltz_worker_config",
        "build_run_scoped_resident_boltz_client",
        "owned_run_scoped_resident_boltz_client",
        "build_terminal_boltz_resident_artifact_adapter",
    }
    assert required <= set(functions)

    main = functions["main"]
    calls = []
    for node in ast.walk(main):
        if isinstance(node, ast.Call):
            func = node.func
            if isinstance(func, ast.Name):
                calls.append(func.id)
            elif isinstance(func, ast.Attribute):
                calls.append(func.attr)

    assert not required.intersection(calls)
R46_ENTRY_TEST_PY

PATCH_BLOCK_FILE="$OUT/r46_entrypoint_patch.pyfrag"
cat >"$PATCH_BLOCK_FILE" <<'R46_ENTRY_PATCH'

# R46_R6_RUN_SCOPED_RESIDENT_BOLTZ_BINDING_V1
from contextlib import contextmanager as _r46_contextmanager
from pathlib import Path as _R46Path


def build_run_scoped_resident_boltz_worker_config(
    *,
    project,
    boltz_python,
    boltz_cache,
    base_config_fingerprint,
    recycling_steps,
    sampling_steps,
    diffusion_samples,
    physical_gpu_id=3,
    output_root=None,
    stderr_log=None,
):
    """Build the frozen run-scoped resident Boltz worker configuration."""
    from foldbindrl.runtime.boltz_resident_worker_client import (
        BoltzResidentWorkerConfig,
    )

    project_root = _R46Path(project).resolve()
    cache_root = _R46Path(boltz_cache).resolve()
    expected_cache = (project_root / "cache" / "boltz2").resolve()
    if cache_root != expected_cache:
        raise ValueError(
            "resident Boltz cache must be FoldBindRL_next/cache/boltz2"
        )

    worker_script = (
        project_root
        / "scripts"
        / "workers"
        / "boltz_resident_jsonl_worker.py"
    )
    return BoltzResidentWorkerConfig(
        project=project_root,
        boltz_python=_R46Path(boltz_python).resolve(),
        worker_script=worker_script,
        boltz_cache=cache_root,
        base_config_fingerprint=str(base_config_fingerprint),
        recycling_steps=int(recycling_steps),
        sampling_steps=int(sampling_steps),
        diffusion_samples=int(diffusion_samples),
        gpu_physical=str(physical_gpu_id),
        output_root=(
            None if output_root is None else _R46Path(output_root).resolve()
        ),
        stderr_log=(
            None if stderr_log is None else _R46Path(stderr_log).resolve()
        ),
    )


def build_run_scoped_resident_boltz_client(
    worker_config,
    *,
    client_factory=None,
):
    """Construct but do not implicitly execute an owned resident Boltz client."""
    if client_factory is None:
        from foldbindrl.runtime.boltz_resident_worker_client import (
            BoltzResidentWorkerClient,
        )
        client_factory = BoltzResidentWorkerClient
    return client_factory(worker_config)


@_r46_contextmanager
def owned_run_scoped_resident_boltz_client(
    worker_config,
    *,
    client_factory=None,
):
    """Start exactly one owned client and close it in the run-level finalizer."""
    client = build_run_scoped_resident_boltz_client(
        worker_config,
        client_factory=client_factory,
    )
    try:
        yield client.start()
    finally:
        client.close()


def build_terminal_boltz_resident_artifact_adapter(
    *,
    project,
    boltz_cache,
    physical_gpu_id=3,
    adapter_factory=None,
):
    """Build the current-run artifact adapter without invoking Boltz."""
    if adapter_factory is None:
        from foldbindrl.runtime.terminal_boltz_resident_artifact_adapter import (
            TerminalBoltzResidentArtifactAdapter,
        )
        adapter_factory = TerminalBoltzResidentArtifactAdapter
    return adapter_factory(
        project_root=_R46Path(project).resolve(),
        boltz_cache=_R46Path(boltz_cache).resolve(),
        physical_gpu_id=int(physical_gpu_id),
    )
R46_ENTRY_PATCH

"$PYTHON" - "$STAGE_ROOT/$ENTRY_REL" "$PATCH_BLOCK_FILE" >"$OUT/entrypoint_patch.txt" <<'PY'
from __future__ import annotations
import ast
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
patch = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8")
text = path.read_text(encoding="utf-8")

marker = "R46_R6_RUN_SCOPED_RESIDENT_BOLTZ_BINDING_V1"
if marker in text:
    raise SystemExit("R46_R6_ENTRYPOINT_MARKER_ALREADY_PRESENT")

anchor = "\ndef _build_parser() -> argparse.ArgumentParser:\n"
if text.count(anchor) != 1:
    raise SystemExit("R46_R6_ENTRYPOINT_PATCH_ANCHOR_DIFFERS")

updated = text.replace(
    anchor,
    "\n" + patch.rstrip() + "\n\n" + anchor.lstrip(),
    1,
)
ast.parse(updated)
path.write_text(updated, encoding="utf-8")

tree = ast.parse(updated)
functions = {
    node.name: node
    for node in tree.body
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
}
required = {
    "build_run_scoped_resident_boltz_worker_config",
    "build_run_scoped_resident_boltz_client",
    "owned_run_scoped_resident_boltz_client",
    "build_terminal_boltz_resident_artifact_adapter",
}
if not required <= set(functions):
    raise SystemExit("R46_R6_ENTRYPOINT_FACTORY_SURFACE_MISSING")

main = functions.get("main")
if main is None:
    raise SystemExit("R46_R6_ENTRYPOINT_MAIN_MISSING")

calls = []
for node in ast.walk(main):
    if not isinstance(node, ast.Call):
        continue
    func = node.func
    if isinstance(func, ast.Name):
        calls.append(func.id)
    elif isinstance(func, ast.Attribute):
        calls.append(func.attr)

if required.intersection(calls):
    raise SystemExit("R46_R6_ENTRYPOINT_MAIN_EXECUTES_RESIDENT_BOLTZ")

print("ENTRYPOINT_PATCH_READY=true")
print("ENTRYPOINT_MAIN_REMAINS_NONEXECUTING=true")
PY

STAGED_PY=(
  "$STAGE_ROOT/$WORKER_REL"
  "$STAGE_ROOT/$CLIENT_REL"
  "$STAGE_ROOT/$ADAPTER_REL"
  "$STAGE_ROOT/$ENTRY_REL"
  "$STAGE_ROOT/$WORKER_TEST_REL"
  "$STAGE_ROOT/$CLIENT_TEST_REL"
  "$STAGE_ROOT/$ADAPTER_TEST_REL"
  "$STAGE_ROOT/$ENTRY_TEST_REL"
)

"$PYTHON" -m py_compile "${STAGED_PY[@]}" >"$OUT/py_compile.txt" 2>&1 \
    || fail 20 "STAGED_PY_COMPILE_FAILED"

grep -q 'sys.modules\[module_name\] = module' "$STAGE_ROOT/$ENTRY_TEST_REL" \
    || fail 20 "RUN_OWNER_TEST_MODULE_REGISTRATION_FIX_MISSING"

"$PYTHON" - \
  "$STAGE_ROOT/$WORKER_REL" \
  "$STAGE_ROOT/$CLIENT_REL" \
  "$STAGE_ROOT/$ADAPTER_REL" \
  "$STAGE_ROOT/$ENTRY_REL" \
  >"$OUT/static_contract.txt" <<'PY'
from __future__ import annotations
import ast
import pathlib
import sys

worker, client, adapter, entry = map(pathlib.Path, sys.argv[1:])

def call_name(node):
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        return call_name(node.value) + "." + node.attr
    return ""

def calls(path):
    tree = ast.parse(path.read_text(encoding="utf-8"))
    return tree, [
        call_name(node.func)
        for node in ast.walk(tree)
        if isinstance(node, ast.Call)
    ]

wtree, wcalls = calls(worker)
ctree, ccalls = calls(client)
atree, acalls = calls(adapter)
etree, ecalls = calls(entry)

if sum(x.endswith("Boltz2.load_from_checkpoint") for x in wcalls) != 1:
    raise SystemExit("WORKER_STRUCTURE_MODEL_LOAD_CALL_COUNT_DIFFERS")
if sum(x.endswith("trainer.predict") for x in wcalls) != 1:
    raise SystemExit("WORKER_TRAINER_PREDICT_SURFACE_COUNT_DIFFERS")
if any(x.endswith("download_boltz2") for x in wcalls):
    raise SystemExit("WORKER_DOWNLOAD_HELPER_CALL_PRESENT")
if any(x.startswith("subprocess.") for x in wcalls):
    raise SystemExit("WORKER_SUBPROCESS_CALL_PRESENT")
if any(x.startswith("subprocess.") for x in acalls):
    raise SystemExit("ARTIFACT_ADAPTER_SUBPROCESS_CALL_PRESENT")

client_text = client.read_text(encoding="utf-8")
adapter_text = adapter.read_text(encoding="utf-8")
entry_text = entry.read_text(encoding="utf-8")

for token in ("pkill", "killall", "os.kill(", "os.killpg("):
    if token in client_text:
        raise SystemExit(f"CLIENT_BROAD_KILL_PRESENT:{token}")
if "shell=True" in client_text:
    raise SystemExit("CLIENT_SHELL_TRUE_PRESENT")
if "RUN_SCOPED_RESIDENT_BOLTZ_INPROCESS_V1" not in adapter_text:
    raise SystemExit("ARTIFACT_ADAPTER_EXECUTION_MODE_MISSING")
if "R46_R6_RUN_SCOPED_RESIDENT_BOLTZ_BINDING_V1" not in entry_text:
    raise SystemExit("ENTRYPOINT_BINDING_MARKER_MISSING")

functions = {
    node.name: node
    for node in etree.body
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
}
main = functions["main"]
main_calls = []
for node in ast.walk(main):
    if isinstance(node, ast.Call):
        main_calls.append(call_name(node.func).split(".")[-1])

required = {
    "build_run_scoped_resident_boltz_worker_config",
    "build_run_scoped_resident_boltz_client",
    "owned_run_scoped_resident_boltz_client",
    "build_terminal_boltz_resident_artifact_adapter",
}
if required.intersection(main_calls):
    raise SystemExit("ENTRYPOINT_MAIN_EXECUTES_NEW_BOLTZ_RUNTIME")

print("WORKER_STRUCTURE_MODEL_LOAD_STATIC_COUNT=1")
print("WORKER_TRAINER_PREDICT_STATIC_SURFACE_COUNT=1")
print("WORKER_SUBPROCESS_CALL_COUNT=0")
print("WORKER_DOWNLOAD_HELPER_CALL_COUNT=0")
print("CLIENT_BROAD_KILL_PRESENT=false")
print("CLIENT_SHELL_TRUE_PRESENT=false")
print("ARTIFACT_ADAPTER_SUBPROCESS_CALL_COUNT=0")
print("ENTRYPOINT_MAIN_EXECUTES_RESIDENT_BOLTZ=false")
print("R46_R6_STATIC_CONTRACT_READY=true")
PY

mkdir -p \
  "$PROJECT/scripts/workers" \
  "$PROJECT/src/foldbindrl/runtime" \
  "$PROJECT/tests/unit/workers" \
  "$PROJECT/tests/unit/runtime" \
  "$PROJECT/tests/unit/run"

install -m 750 "$STAGE_ROOT/$WORKER_REL" "$PROJECT/$WORKER_REL"
install -m 640 "$STAGE_ROOT/$CLIENT_REL" "$PROJECT/$CLIENT_REL"
install -m 640 "$STAGE_ROOT/$ADAPTER_REL" "$PROJECT/$ADAPTER_REL"
install -m 750 "$STAGE_ROOT/$ENTRY_REL" "$PROJECT/$ENTRY_REL"
install -m 640 "$STAGE_ROOT/$WORKER_TEST_REL" "$PROJECT/$WORKER_TEST_REL"
install -m 640 "$STAGE_ROOT/$CLIENT_TEST_REL" "$PROJECT/$CLIENT_TEST_REL"
install -m 640 "$STAGE_ROOT/$ADAPTER_TEST_REL" "$PROJECT/$ADAPTER_TEST_REL"
install -m 640 "$STAGE_ROOT/$ENTRY_TEST_REL" "$PROJECT/$ENTRY_TEST_REL"

rollback() {
    cp -p "$BACKUP/$ENTRY_REL" "$ENTRY"
    for rel in "${NEW_FILES[@]}"; do
        rm -f "$PROJECT/$rel"
    done
}

TEST_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" -m pytest -q \
  "$PROJECT/$WORKER_TEST_REL" \
  "$PROJECT/$CLIENT_TEST_REL" \
  "$PROJECT/$ADAPTER_TEST_REL" \
  "$PROJECT/$ENTRY_TEST_REL" \
  "$PROJECT/tests/unit/run/test_controlled_terminal_only_evaluation.py" \
  >"$TEST_LOG" 2>&1 || TEST_RC=$?

if [ "$TEST_RC" -ne 0 ]; then
    rollback
    echo "CLASSIFICATION=R46_R6_R1_FOCUSED_TEST_FAILURE_ROLLED_BACK"
    echo "R46_R6_R1_STATUS=FAIL"
    echo "ROLLBACK_EXECUTED=true"
    echo "TEST_RC=$TEST_RC"
    echo "TEST_LOG=$TEST_LOG"
    echo "BACKUP=$BACKUP"
    exit 30
fi

"$PYTHON" - "$PROJECT" "$ENTRY_EXPECTED_SHA" \
  "$RUNNER_EXPECTED_SHA" "$INTERFACE_EXPECTED_SHA" \
  >"$AUDIT" <<'PY'
from __future__ import annotations
import ast
import hashlib
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
pre_entry_sha, runner_expected, interface_expected = sys.argv[2:]

worker = P / "scripts/workers/boltz_resident_jsonl_worker.py"
client = P / "src/foldbindrl/runtime/boltz_resident_worker_client.py"
adapter = P / "src/foldbindrl/runtime/terminal_boltz_resident_artifact_adapter.py"
entry = P / "scripts/run/run_controlled_terminal_only_evaluation.py"
runner = P / "scripts/run/run_boltz2_complex_workplan.py"
interface = P / "scripts/data/cache_boltz2_complex_interface_evidence.py"
cache = P / "cache/boltz2"

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def call_name(node):
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        return call_name(node.value) + "." + node.attr
    return ""

def calls(path):
    tree = ast.parse(path.read_text(encoding="utf-8"))
    return tree, [
        call_name(node.func)
        for node in ast.walk(tree)
        if isinstance(node, ast.Call)
    ]

wtree, wcalls = calls(worker)
ctree, ccalls = calls(client)
atree, acalls = calls(adapter)
etree, ecalls = calls(entry)

worker_model_loads = sum(
    x.endswith("Boltz2.load_from_checkpoint") for x in wcalls
)
worker_predict_surfaces = sum(
    x.endswith("trainer.predict") for x in wcalls
)
worker_subprocess = sum(
    x.startswith("subprocess.") for x in wcalls
)
worker_download = sum(
    x.endswith("download_boltz2") for x in wcalls
)
adapter_subprocess = sum(
    x.startswith("subprocess.") for x in acalls
)

functions = {
    node.name: node
    for node in etree.body
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
}
required = {
    "build_run_scoped_resident_boltz_worker_config",
    "build_run_scoped_resident_boltz_client",
    "owned_run_scoped_resident_boltz_client",
    "build_terminal_boltz_resident_artifact_adapter",
}
main = functions.get("main")
main_calls = []
if main is not None:
    for node in ast.walk(main):
        if isinstance(node, ast.Call):
            main_calls.append(call_name(node.func).split(".")[-1])

old_re = re.compile(r"/public/ldx/x_proj/FoldBindRL(?![A-Za-z0-9_])")
old_refs = []
for root in (
    P / "src",
    P / "scripts/run",
    P / "scripts/workers",
    P / "scripts/data",
    P / "configs",
):
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in {
            ".py", ".sh", ".json", ".jsonl", ".yaml", ".yml",
            ".toml", ".ini", ".cfg", ".txt"
        }:
            continue
        try:
            lines = path.read_text(
                encoding="utf-8",
                errors="ignore",
            ).splitlines()
        except OSError:
            continue
        for lineno, line in enumerate(lines, 1):
            if old_re.search(line):
                old_refs.append((str(path.relative_to(P)), lineno, line.strip()))

assets = {
    "mols.tar": cache / "mols.tar",
    "boltz2_conf.ckpt": cache / "boltz2_conf.ckpt",
    "boltz2_aff.ckpt": cache / "boltz2_aff.ckpt",
    "mols": cache / "mols",
}
asset_ready = (
    assets["mols.tar"].is_file()
    and assets["boltz2_conf.ckpt"].is_file()
    and assets["boltz2_aff.ckpt"].is_file()
    and assets["mols"].is_dir()
    and any(assets["mols"].iterdir())
)

ready = (
    worker_model_loads == 1
    and worker_predict_surfaces == 1
    and worker_subprocess == 0
    and worker_download == 0
    and adapter_subprocess == 0
    and required <= set(functions)
    and not required.intersection(main_calls)
    and sha(runner) == runner_expected
    and sha(interface) == interface_expected
    and len(old_refs) == 0
)

print(f"WORKER={worker.relative_to(P)}")
print(f"WORKER_SHA256={sha(worker)}")
print(f"CLIENT={client.relative_to(P)}")
print(f"CLIENT_SHA256={sha(client)}")
print(f"ARTIFACT_ADAPTER={adapter.relative_to(P)}")
print(f"ARTIFACT_ADAPTER_SHA256={sha(adapter)}")
print(f"ENTRYPOINT={entry.relative_to(P)}")
print(f"ENTRYPOINT_SHA256_BEFORE={pre_entry_sha}")
print(f"ENTRYPOINT_SHA256_AFTER={sha(entry)}")
print(f"FROZEN_RUNNER_UNCHANGED={str(sha(runner) == runner_expected).lower()}")
print(f"FROZEN_INTERFACE_CONSUMER_UNCHANGED={str(sha(interface) == interface_expected).lower()}")
print(f"WORKER_STRUCTURE_MODEL_LOAD_STATIC_COUNT={worker_model_loads}")
print(f"WORKER_TRAINER_PREDICT_STATIC_SURFACE_COUNT={worker_predict_surfaces}")
print(f"WORKER_SUBPROCESS_CALL_COUNT={worker_subprocess}")
print(f"WORKER_DOWNLOAD_HELPER_CALL_COUNT={worker_download}")
print(f"ARTIFACT_ADAPTER_SUBPROCESS_CALL_COUNT={adapter_subprocess}")
print(f"RUN_OWNER_FACTORY_SURFACE_COUNT={len(required.intersection(functions))}")
print(f"ENTRYPOINT_MAIN_EXECUTES_RESIDENT_BOLTZ={str(bool(required.intersection(main_calls))).lower()}")
print(f"EXACT_OLD_PROJECT_RUNTIME_REFERENCE_COUNT={len(old_refs)}")
print(f"PROJECT_LOCAL_BOLTZ_CACHE_DIR_READY={str(cache.is_dir()).lower()}")
print(f"FIRST_REAL_BOLTZ_SMOKE_ASSET_READY={str(asset_ready).lower()}")
print(f"R46_R6_NONEXECUTING_IMPLEMENTATION_READY={str(ready).lower()}")
PY

if ! grep -q '^R46_R6_NONEXECUTING_IMPLEMENTATION_READY=true$' "$AUDIT"; then
    rollback
    echo "CLASSIFICATION=R46_R6_R1_POSTINSTALL_AUDIT_FAILURE_ROLLED_BACK"
    echo "R46_R6_R1_STATUS=FAIL"
    echo "ROLLBACK_EXECUTED=true"
    echo "AUDIT=$AUDIT"
    echo "BACKUP=$BACKUP"
    exit 31
fi

ASSET_READY="$(
  grep -E '^FIRST_REAL_BOLTZ_SMOKE_ASSET_READY=' "$AUDIT" \
  | tail -1 | cut -d= -f2 || true
)"

{
    echo "CLASSIFICATION=R46_R6_R1_RUN_SCOPED_RESIDENT_BOLTZ_INPROCESS_MODEL_RETENTION_IMPLEMENTED_NONEXECUTING"
    echo "SOURCE_MODIFIED=true"
    echo "RUN_OWNER_MODIFIED=true"
    echo "NEW_PRODUCTION_FILE_COUNT=3"
    echo "NEW_TEST_FILE_COUNT=4"
    echo "CACHE_MODIFIED=false"
    echo "GPU_USED=false"
    echo "BOLTZ_MODEL_LOADED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"
    echo "ESMFOLD_INFERENCE_EXECUTED=false"
    echo "TERMINAL_EVALUATION_STARTED=false"
    echo "MCTS_USED=false"
    echo "NATIVE_BACKUP_STARTED=false"
    echo "TRAINING_STARTED=false"
    echo "PROMOTION_STARTED=false"
    echo "ROLLBACK_EXECUTED=false"
    echo "FOCUSED_TEST_RC=0"

    grep -E \
'^(WORKER|WORKER_SHA256|CLIENT|CLIENT_SHA256|ARTIFACT_ADAPTER|ARTIFACT_ADAPTER_SHA256|ENTRYPOINT|ENTRYPOINT_SHA256_BEFORE|ENTRYPOINT_SHA256_AFTER|FROZEN_RUNNER_UNCHANGED|FROZEN_INTERFACE_CONSUMER_UNCHANGED|WORKER_STRUCTURE_MODEL_LOAD_STATIC_COUNT|WORKER_TRAINER_PREDICT_STATIC_SURFACE_COUNT|WORKER_SUBPROCESS_CALL_COUNT|WORKER_DOWNLOAD_HELPER_CALL_COUNT|ARTIFACT_ADAPTER_SUBPROCESS_CALL_COUNT|RUN_OWNER_FACTORY_SURFACE_COUNT|ENTRYPOINT_MAIN_EXECUTES_RESIDENT_BOLTZ|EXACT_OLD_PROJECT_RUNTIME_REFERENCE_COUNT|PROJECT_LOCAL_BOLTZ_CACHE_DIR_READY|FIRST_REAL_BOLTZ_SMOKE_ASSET_READY|R46_R6_NONEXECUTING_IMPLEMENTATION_READY)=' \
      "$AUDIT"

    echo "RUN_SCOPED_RESIDENT_BOLTZ_SOURCE_IMPLEMENTED=true"
    echo "INPROCESS_BOLTZ_MODEL_RETENTION_IMPLEMENTED=true"
    echo "MODEL_LOAD_EXACTLY_ONCE_STATIC_CONTRACT=true"
    echo "OWNED_WORKER_PROCESS_LIFECYCLE_IMPLEMENTED=true"
    echo "CURRENT_RUN_BOLTZ_ARTIFACT_ADAPTER_IMPLEMENTED=true"
    echo "RUN_LEVEL_OWNER_BINDING_IMPLEMENTED=true"
    echo "MULTI_REQUEST_FAKE_RUNTIME_TESTED=true"
    echo "RUN_OWNER_DYNAMIC_IMPORT_DATACLASS_REGRESSION_FIXED=true"
    echo "R46_R6_R0_FAILURE_SCOPE_PRESERVED=RUN_OWNER_BINDING_ONLY"
    echo "REAL_MULTI_REQUEST_BOLTZ_RUNTIME_PROVEN=false"
    echo "REAL_GPU_MODEL_RESIDENCY_PROVEN=false"
    echo "REAL_TERMINAL_EXECUTION_ALLOWED=false"
    echo "FIRST_REAL_SMOKE_ALLOWED=false"

    if [ "$ASSET_READY" = "true" ]; then
        echo "BOLTZ_ASSET_STAGING_REQUIRED_BEFORE_REAL_SMOKE=false"
        echo "NEXT=120F30E_R9F_C3_R8C13_R46_R6A_AUDIT_PROJECT_LOCAL_BOLTZ_ASSETS_BEFORE_REAL_LIFECYCLE_SMOKE"
    else
        echo "BOLTZ_ASSET_STAGING_REQUIRED_BEFORE_REAL_SMOKE=true"
        echo "NEXT=120F30E_R9F_C3_R8C13_R46_R6A_STAGE_PROJECT_LOCAL_BOLTZ_IMMUTABLE_ASSETS_WITH_PROVENANCE_NONEXECUTING"
    fi

    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R6_R1_STATUS=PASS"
    echo "BACKUP=$BACKUP"
    echo "TEST_LOG=$TEST_LOG"
    echo "POSTINSTALL_AUDIT=$AUDIT"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
