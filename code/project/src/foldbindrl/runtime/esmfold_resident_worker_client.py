"""Owned client for the run-scoped ESMFold JSONL resident worker."""

from __future__ import annotations

import hashlib
import json
import os
import select
import subprocess
import time
import uuid
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Sequence

PROTOCOL = "ESMFOLD_RESIDENT_JSONL_V1"
AUTHORITY_CONTRACT = "esmfold-resident-worker-authority-v3"


class ESMFoldResidentWorkerError(RuntimeError):
    pass


@dataclass(frozen=True)
class ESMFoldResidentWorkerConfig:
    project: Path
    authority: Path
    esmfold_python: Path
    worker_script: Path
    gpu_physical: str = "3"
    stderr_log: Path | None = None
    startup_timeout_s: float = 180.0
    request_timeout_s: float = 900.0
    close_timeout_s: float = 15.0
    num_recycles: int | None = None
    max_tokens_per_batch: int | None = None
    chunk_size: int | None = None


@dataclass(frozen=True)
class ESMFoldResidentWorkerStats:
    started: bool
    closed: bool
    pid: int | None
    request_count: int
    predict_request_count: int


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _load_authority(path: Path) -> dict[str, Any]:
    if not path.is_file():
        raise ESMFoldResidentWorkerError(f"authority missing: {path}")
    observed = _sha256_file(path)
    if observed != path.stem:
        raise ESMFoldResidentWorkerError("authority content address mismatch")
    payload = json.loads(path.read_text(encoding="utf-8"))
    if payload.get("contract") != AUTHORITY_CONTRACT:
        raise ESMFoldResidentWorkerError("authority contract mismatch")
    if payload.get("protocol") != PROTOCOL:
        raise ESMFoldResidentWorkerError("authority protocol mismatch")
    return payload


class ESMFoldResidentWorkerClient:
    """Starts, owns, reuses, and closes exactly one ESMFold worker process."""

    def __init__(
        self,
        config: ESMFoldResidentWorkerConfig,
        *,
        popen_factory: Any = subprocess.Popen,
    ) -> None:
        self._cfg = config
        self._popen_factory = popen_factory
        self._authority = _load_authority(config.authority)
        self._proc: Any = None
        self._stderr_handle: Any = None
        self._closed = False
        self._request_count = 0
        self._predict_request_count = 0
        self._ready: dict[str, Any] | None = None

    @property
    def process(self) -> Any:
        return self._proc

    @property
    def pid(self) -> int | None:
        return None if self._proc is None else int(self._proc.pid)

    @property
    def stats(self) -> ESMFoldResidentWorkerStats:
        return ESMFoldResidentWorkerStats(
            started=self._proc is not None,
            closed=self._closed,
            pid=self.pid,
            request_count=self._request_count,
            predict_request_count=self._predict_request_count,
        )

    def _argv(self) -> list[str]:
        argv = [
            str(self._cfg.esmfold_python),
            str(self._cfg.worker_script),
            "--authority",
            str(self._cfg.authority),
        ]
        if self._cfg.num_recycles is not None:
            argv += ["--num-recycles", str(self._cfg.num_recycles)]
        if self._cfg.max_tokens_per_batch is not None:
            argv += [
                "--max-tokens-per-batch",
                str(self._cfg.max_tokens_per_batch),
            ]
        if self._cfg.chunk_size is not None:
            argv += ["--chunk-size", str(self._cfg.chunk_size)]
        return argv

    def start(self) -> "ESMFoldResidentWorkerClient":
        if self._closed:
            raise ESMFoldResidentWorkerError("closed client cannot restart")
        if self._proc is not None:
            return self

        if not self._cfg.esmfold_python.is_file():
            raise ESMFoldResidentWorkerError(
                f"ESMFold python missing: {self._cfg.esmfold_python}"
            )
        if not self._cfg.worker_script.is_file():
            raise ESMFoldResidentWorkerError(
                f"worker script missing: {self._cfg.worker_script}"
            )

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
                cwd=str(self._cfg.project),
            )
            ready = self._read_response(self._cfg.startup_timeout_s)
            self._validate_ready(ready)
            self._ready = ready
            return self
        except Exception:
            self._close_owned_process(force=True)
            raise

    def _validate_ready(self, ready: dict[str, Any]) -> None:
        if ready.get("protocol") != PROTOCOL:
            raise ESMFoldResidentWorkerError("worker ready protocol mismatch")
        if ready.get("op") != "ready" or ready.get("status") != "PASS":
            raise ESMFoldResidentWorkerError(
                f"worker did not become ready: {ready}"
            )
        if ready.get("model_loaded") is not True:
            raise ESMFoldResidentWorkerError("worker model not loaded")
        if str(ready.get("gpu_physical")) != str(self._cfg.gpu_physical):
            raise ESMFoldResidentWorkerError("worker GPU binding mismatch")
        expected_manifest = self._authority["model_cache"]["manifest_sha256"]
        if ready.get("model_cache_manifest_sha256") != expected_manifest:
            raise ESMFoldResidentWorkerError("worker model cache manifest mismatch")
        if self._proc is None or int(ready.get("pid")) != int(self._proc.pid):
            raise ESMFoldResidentWorkerError("worker PID does not match owned handle")

    def _readline_timeout(self, timeout_s: float) -> str:
        if self._proc is None or self._proc.stdout is None:
            raise ESMFoldResidentWorkerError("worker stdout unavailable")

        stdout = self._proc.stdout

        # Real file descriptors use select. Test doubles may provide a simple
        # readline-only object; use that path only when fileno is unavailable.
        try:
            fd = stdout.fileno()
        except (AttributeError, OSError):
            line = stdout.readline()
            if not line:
                raise ESMFoldResidentWorkerError("worker stdout closed")
            return line

        deadline = time.monotonic() + timeout_s
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise ESMFoldResidentWorkerError("worker response timeout")
            readable, _, _ = select.select([fd], [], [], remaining)
            if not readable:
                raise ESMFoldResidentWorkerError("worker response timeout")
            line = stdout.readline()
            if line:
                return line
            rc = self._proc.poll()
            if rc is not None:
                raise ESMFoldResidentWorkerError(
                    f"worker exited before response: rc={rc}"
                )

    def _read_response(self, timeout_s: float) -> dict[str, Any]:
        raw = self._readline_timeout(timeout_s).strip()
        try:
            response = json.loads(raw)
        except json.JSONDecodeError as exc:
            raise ESMFoldResidentWorkerError(
                f"worker emitted non-JSON stdout: {raw[:500]!r}"
            ) from exc
        if not isinstance(response, dict):
            raise ESMFoldResidentWorkerError("worker response must be object")
        return response

    def _send(self, payload: dict[str, Any]) -> None:
        if self._proc is None or self._proc.stdin is None:
            raise ESMFoldResidentWorkerError("worker stdin unavailable")
        if self._proc.poll() is not None:
            raise ESMFoldResidentWorkerError(
                f"worker is not running: rc={self._proc.returncode}"
            )
        self._proc.stdin.write(
            json.dumps(
                payload,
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
        records: Sequence[dict[str, str]] | None = None,
        timeout_s: float | None = None,
    ) -> dict[str, Any]:
        if self._closed:
            raise ESMFoldResidentWorkerError("client is closed")
        self.start()

        request_id = uuid.uuid4().hex
        payload: dict[str, Any] = {
            "protocol": PROTOCOL,
            "op": op,
            "request_id": request_id,
        }
        if records is not None:
            payload["records"] = list(records)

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
            raise ESMFoldResidentWorkerError("response protocol mismatch")
        if response.get("request_id") != request_id:
            raise ESMFoldResidentWorkerError("response request_id mismatch")
        if response.get("op") == "error":
            raise ESMFoldResidentWorkerError(
                f"worker error {response.get('error_type')}: "
                f"{response.get('message')}"
            )
        return response

    def health(self) -> bool:
        response = self._request("health")
        return (
            response.get("op") == "health_result"
            and response.get("status") == "PASS"
            and response.get("model_loaded") is True
        )

    def predict_records(
        self,
        records: Sequence[dict[str, str]],
    ) -> dict[str, Any]:
        response = self._request("predict", records=records)
        if response.get("op") != "predict_result":
            raise ESMFoldResidentWorkerError(
                f"unexpected predict response: {response}"
            )
        if response.get("status") not in ("PASS", "PARTIAL", "FAIL"):
            raise ESMFoldResidentWorkerError("invalid predict status")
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
                        raise ESMFoldResidentWorkerError(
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

    def __enter__(self) -> "ESMFoldResidentWorkerClient":
        return self.start()

    def __exit__(self, exc_type: Any, exc: Any, tb: Any) -> None:
        self.close()
