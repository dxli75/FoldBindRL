"""Strict task selection and atomic storage for explicit-rotamer sentinel shard results."""

from __future__ import annotations

import hashlib
import os
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file

from .screen_workplan import WORKPLAN_CONTRACT, RotamerScreenWorkplanError


SHARD_CONTRACT = "rotamer-screen-sentinel-shard-v1"


class RotamerScreenShardError(ValueError):
    pass


def select_shard_tasks(workplan: Mapping[str, Any], shard_id: int) -> tuple[Mapping[str, Any], ...]:
    if workplan.get("contract") != WORKPLAN_CONTRACT:
        raise RotamerScreenShardError("unsupported rotamer workplan contract")
    shard_count = int(workplan.get("config", {}).get("shard_count", -1))
    if shard_id < 0 or shard_id >= shard_count:
        raise RotamerScreenShardError("shard ID is outside the workplan shard range")
    tasks = tuple(task for task in workplan.get("tasks", []) if int(task.get("shard_id", -1)) == shard_id)
    if not tasks:
        raise RotamerScreenShardError("selected shard contains no tasks")
    if len({str(task["task_id"]) for task in tasks}) != len(tasks):
        raise RotamerScreenShardError("selected shard contains duplicate task IDs")
    expected = sum(int(value) == shard_id for value in (task["shard_id"] for task in workplan["tasks"]))
    if len(tasks) != expected:
        raise RotamerScreenShardError("selected shard task inventory is inconsistent")
    return tuple(sorted(tasks, key=lambda task: (
        int(task["global_refine_rank"]), int(task["residue_index_zero_based"]), str(task["task_id"])
    )))


class RotamerScreenShardStore:
    def __init__(self, project_root: str | Path, workplan_sha256: str) -> None:
        if len(workplan_sha256) != 64 or any(value not in "0123456789abcdef" for value in workplan_sha256):
            raise RotamerScreenShardError("workplan SHA256 is invalid")
        self.root = (
            Path(project_root).resolve() / "cache" / "rotamer_screen_shards" / workplan_sha256
        )

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != SHARD_CONTRACT:
            raise RotamerScreenShardError("unsupported sentinel shard contract")
        shard_id = int(document.get("shard_id", -1))
        if shard_id < 0:
            raise RotamerScreenShardError("sentinel shard ID is invalid")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = self.root / f"shard_{shard_id:03d}_{artifact_sha}.json"
        self.root.mkdir(parents=True, exist_ok=True)
        existing_for_id = sorted(self.root.glob(f"shard_{shard_id:03d}_*.json"))
        if existing_for_id and destination not in existing_for_id:
            raise RotamerScreenShardError("shard ID already has a different immutable result")
        if destination.exists() and destination.read_bytes() != payload:
            raise RotamerScreenShardError("content-addressed sentinel shard collision")
        if not destination.exists():
            temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload); os.replace(temporary, destination)
        if sha256_file(destination) != artifact_sha:
            raise RotamerScreenShardError("stored sentinel shard failed SHA256 roundtrip")
        return destination, artifact_sha
