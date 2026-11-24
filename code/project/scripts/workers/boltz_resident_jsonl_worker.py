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
