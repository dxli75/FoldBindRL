"""Persistent step ledger and strict subprocess boundary for production learning cycles."""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Mapping, Sequence


PRODUCTION_LEARNING_CYCLE_STATE_CONTRACT = "production-learning-cycle-state-v1"
PRODUCTION_LEARNING_CYCLE_SUMMARY_CONTRACT = "production-learning-cycle-summary-v1"


class ProductionLearningCycleError(RuntimeError):
    pass


class ProductionLearningCycleBlocked(ProductionLearningCycleError):
    pass


def utc_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def canonical_json(value: Any) -> bytes:
    return (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode("utf-8")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def read_object(path: Path, label: str) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ProductionLearningCycleError(f"cannot read {label}: {error}") from error
    if not isinstance(value, dict):
        raise ProductionLearningCycleError(f"{label} must be a JSON object")
    return value


def atomic_write(path: Path, value: Mapping[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
    temporary.write_bytes(canonical_json(dict(value)))
    os.replace(temporary, path)


def require_path(value: Any, label: str) -> Path:
    path = Path(str(value)).resolve()
    if not path.is_file():
        raise ProductionLearningCycleError(f"{label} output path does not exist: {path}")
    return path


def require_positive_int(result: Mapping[str, Any], key: str) -> int:
    value = int(result.get(key, 0))
    if value < 1:
        raise ProductionLearningCycleBlocked(f"{key} is zero; the cycle cannot create truthful training data")
    return value


@dataclass(slots=True)
class JsonStepRunner:
    run_root: Path
    state_path: Path
    state: dict[str, Any]
    environment: dict[str, str]
    resume: bool

    def save(self) -> None:
        self.state["updated_utc"] = utc_now()
        atomic_write(self.state_path, self.state)

    def run(self, name: str, command: Sequence[str]) -> dict[str, Any]:
        existing = self.state["steps"].get(name)
        if self.resume and isinstance(existing, dict) and existing.get("status") == "PASS":
            result = existing.get("result")
            if isinstance(result, dict):
                cache_path = result.get("cache_path")
                checkpoint_path = result.get("checkpoint_path")
                if (cache_path is None or Path(str(cache_path)).is_file()) \
                        and (checkpoint_path is None or Path(str(checkpoint_path)).is_file()):
                    print(f"[RESUME] {name}=SKIP_PASS", flush=True)
                    return result
        stdout_path = self.run_root / f"{name}.json"
        stderr_path = self.run_root / f"{name}.stderr"
        record = {
            "status": "RUNNING",
            "started_utc": utc_now(),
            "command": list(command),
            "stdout_path": str(stdout_path),
            "stderr_path": str(stderr_path),
        }
        self.state["steps"][name] = record
        self.state["status"] = "RUNNING"
        self.state["current_step"] = name
        self.save()
        print(f"[RUN] {name}", flush=True)
        with stdout_path.open("w", encoding="utf-8") as stdout, \
                stderr_path.open("w", encoding="utf-8") as stderr:
            completed = subprocess.run(
                list(command), stdout=stdout, stderr=stderr,
                env=self.environment, cwd=self.state["project_root"], check=False,
            )
        try:
            result = read_object(stdout_path, f"{name} stdout")
        except ProductionLearningCycleError as error:
            try:
                stderr_tail = stderr_path.read_text(encoding="utf-8", errors="replace")[-4000:].strip()
            except OSError:
                stderr_tail = ""
            reason = str(error) + (f"; stderr_tail={stderr_tail}" if stderr_tail else "")
            record.update({"status": "FAIL", "return_code": completed.returncode, "reason": reason})
            self.state["status"] = "FAIL"
            self.save()
            raise ProductionLearningCycleError(reason) from error
        if completed.returncode != 0 or result.get("status") != "PASS":
            reason = str(result.get("reason", f"return code {completed.returncode}"))
            record.update({
                "status": "FAIL", "return_code": completed.returncode,
                "reason": reason, "result": result, "finished_utc": utc_now(),
            })
            self.state["status"] = "FAIL"
            self.save()
            raise ProductionLearningCycleError(f"{name} failed: {reason}")
        record.update({
            "status": "PASS", "return_code": completed.returncode,
            "result": result, "finished_utc": utc_now(),
        })
        self.state["completed_step_count"] = sum(
            value.get("status") == "PASS" for value in self.state["steps"].values()
        )
        self.save()
        print(f"[PASS] {name}", flush=True)
        return result
