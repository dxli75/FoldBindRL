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
