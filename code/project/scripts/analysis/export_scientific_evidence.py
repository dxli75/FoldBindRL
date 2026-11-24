#!/usr/bin/env python3
"""Export immutable learning-cycle evidence for figures, tables and SCI reporting."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
import os
import sys
from datetime import datetime
from pathlib import Path
from typing import Any, Iterable, Mapping


CONTRACT = "foldbindrl-scientific-evidence-export-v1"


class ScientificEvidenceExportError(ValueError):
    pass


def _canonical(value: Any) -> bytes:
    return json.dumps(
        value, ensure_ascii=False, sort_keys=True, separators=(",", ":"),
        allow_nan=False,
    ).encode("utf-8")


def _sha_bytes(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


def _sha_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _load(path: Path) -> Any:
    with path.open(encoding="utf-8") as handle:
        return json.load(handle)


def _seconds(start: Any, finish: Any) -> float | None:
    if not isinstance(start, str) or not isinstance(finish, str):
        return None
    try:
        a = datetime.fromisoformat(start.replace("Z", "+00:00"))
        b = datetime.fromisoformat(finish.replace("Z", "+00:00"))
    except ValueError:
        return None
    return max(0.0, (b - a).total_seconds())


def _scalar(value: Any) -> bool:
    return value is None or isinstance(value, (str, int, float, bool))


def _flatten(value: Any, prefix: str = "") -> Iterable[tuple[str, Any]]:
    if _scalar(value):
        yield prefix or "value", value
    elif isinstance(value, Mapping):
        for key in sorted(value):
            child = f"{prefix}.{key}" if prefix else str(key)
            yield from _flatten(value[key], child)
    elif isinstance(value, list):
        for index, child_value in enumerate(value):
            child = f"{prefix}[{index}]" if prefix else f"[{index}]"
            yield from _flatten(child_value, child)


def _candidate_documents(value: Any) -> Iterable[Mapping[str, Any]]:
    if isinstance(value, Mapping):
        if isinstance(value.get("candidate_id"), str):
            yield value
        for child in value.values():
            yield from _candidate_documents(child)
    elif isinstance(value, list):
        for child in value:
            yield from _candidate_documents(child)


def _write_csv(path: Path, rows: list[dict[str, Any]], fields: list[str]) -> None:
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def _artifact_from_result(result: Mapping[str, Any]) -> Path | None:
    value = result.get("cache_path")
    if isinstance(value, str):
        path = Path(value)
        if path.is_file() and path.suffix == ".json":
            return path.resolve()
    return None


def build_export(project: Path, target_id: str, include_failed: bool) -> dict[str, Any]:
    cycle_root = project / "runs" / "learning_cycles" / target_id
    if not cycle_root.is_dir():
        raise ScientificEvidenceExportError("target learning-cycle directory does not exist")
    state_paths = sorted(cycle_root.glob("*/state.json"))
    if not state_paths:
        raise ScientificEvidenceExportError("no learning-cycle states were found")

    cycle_rows: list[dict[str, Any]] = []
    step_rows: list[dict[str, Any]] = []
    metric_rows: list[dict[str, Any]] = []
    candidate_rows: list[dict[str, Any]] = []
    training_rows: list[dict[str, Any]] = []
    artifact_rows: list[dict[str, Any]] = []
    source_state_sha256: dict[str, str] = {}
    exported_cycle_count = 0

    for state_path in state_paths:
        state = _load(state_path)
        status = str(state.get("status", "UNKNOWN"))
        if not include_failed and status != "COMPLETE":
            continue
        cycle_id = str(state.get("cycle_id", state_path.parent.name))
        exported_cycle_count += 1
        source_state_sha256[cycle_id] = _sha_file(state_path)
        cycle_rows.append({
            "cycle_id": cycle_id,
            "status": status,
            "target_id": str(state.get("target_id", target_id)),
            "starting_generation": state.get("starting_generation"),
            "ending_generation": state.get("ending_generation"),
            "starting_checkpoint_sha256": state.get("starting_checkpoint_sha256"),
            "ending_checkpoint_sha256": state.get("ending_checkpoint_sha256"),
            "started_utc": state.get("started_utc"),
            "finished_utc": state.get("finished_utc"),
            "duration_seconds": _seconds(state.get("started_utc"), state.get("finished_utc")),
            "completed_step_count": state.get("completed_step_count"),
            "config_sha256": state.get("config_sha256"),
            "state_sha256": source_state_sha256[cycle_id],
        })
        steps = state.get("steps", {})
        if not isinstance(steps, Mapping):
            raise ScientificEvidenceExportError(f"cycle step inventory is invalid: {cycle_id}")
        for step_name, step in sorted(steps.items()):
            if not isinstance(step, Mapping):
                continue
            result = step.get("result", {})
            if not isinstance(result, Mapping):
                result = {}
            step_rows.append({
                "cycle_id": cycle_id,
                "step": step_name,
                "status": step.get("status"),
                "return_code": step.get("return_code"),
                "started_utc": step.get("started_utc"),
                "finished_utc": step.get("finished_utc"),
                "duration_seconds": _seconds(step.get("started_utc"), step.get("finished_utc")),
                "artifact_sha256": result.get("artifact_sha256"),
                "cache_path": result.get("cache_path"),
            })
            for key, value in sorted(result.items()):
                if _scalar(value) and isinstance(value, (int, float, bool)):
                    metric_rows.append({
                        "cycle_id": cycle_id, "source_step": step_name,
                        "metric": key, "value": value,
                    })
            artifact_path = _artifact_from_result(result)
            if artifact_path is None:
                continue
            artifact_sha = _sha_file(artifact_path)
            artifact_rows.append({
                "cycle_id": cycle_id, "source_step": step_name,
                "path": str(artifact_path), "sha256": artifact_sha,
                "size_bytes": artifact_path.stat().st_size,
            })
            document = _load(artifact_path)
            history = document.get("training_history", []) if isinstance(document, Mapping) else []
            if isinstance(history, list):
                for row in history:
                    if isinstance(row, Mapping):
                        training_rows.append({"cycle_id": cycle_id, **{
                            str(key): value for key, value in row.items() if _scalar(value)
                        }})
            seen_candidates = set()
            for candidate in _candidate_documents(document):
                candidate_id = str(candidate["candidate_id"])
                fingerprint = _sha_bytes(_canonical(candidate))
                identity = (candidate_id, fingerprint)
                if identity in seen_candidates:
                    continue
                seen_candidates.add(identity)
                for metric, value in _flatten(candidate):
                    if metric == "candidate_id" or not _scalar(value):
                        continue
                    candidate_rows.append({
                        "cycle_id": cycle_id, "source_step": step_name,
                        "candidate_id": candidate_id,
                        "candidate_document_fingerprint": fingerprint,
                        "metric": metric, "value": value,
                    })

    if exported_cycle_count < 1:
        raise ScientificEvidenceExportError("no cycles matched the requested status policy")
    registry_path = project / "releases" / "model_registry" / target_id / "CURRENT.json"
    active_model = _load(registry_path) if registry_path.is_file() else None
    core = {
        "contract": CONTRACT,
        "target_id": target_id,
        "include_failed_cycles": include_failed,
        "source_state_sha256": dict(sorted(source_state_sha256.items())),
        "cycle_count": len(cycle_rows),
        "step_record_count": len(step_rows),
        "scalar_metric_record_count": len(metric_rows),
        "candidate_metric_record_count": len(candidate_rows),
        "training_history_record_count": len(training_rows),
        "artifact_record_count": len(artifact_rows),
        "active_model": active_model,
        "cycle_rows": cycle_rows,
        "step_rows": step_rows,
        "metric_rows": metric_rows,
        "candidate_rows": candidate_rows,
        "training_rows": training_rows,
        "artifact_rows": artifact_rows,
    }
    return {**core, "export_fingerprint": _sha_bytes(_canonical(core))}


def write_export(project: Path, document: Mapping[str, Any]) -> tuple[Path, str]:
    digest = str(document["export_fingerprint"])
    root = project / "runs" / "scientific_evidence" / str(document["target_id"]) / digest
    root.mkdir(parents=True, exist_ok=True)
    json_path = root / "scientific_evidence.json"
    payload = _canonical(document)
    if json_path.exists() and json_path.read_bytes() != payload:
        raise ScientificEvidenceExportError("scientific evidence export collision")
    if not json_path.exists():
        temporary = json_path.with_suffix(f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, json_path)
    _write_csv(root / "cycles.csv", list(document["cycle_rows"]), [
        "cycle_id", "status", "target_id", "starting_generation", "ending_generation",
        "starting_checkpoint_sha256", "ending_checkpoint_sha256", "started_utc",
        "finished_utc", "duration_seconds", "completed_step_count", "config_sha256",
        "state_sha256",
    ])
    _write_csv(root / "step_runtime.csv", list(document["step_rows"]), [
        "cycle_id", "step", "status", "return_code", "started_utc", "finished_utc",
        "duration_seconds", "artifact_sha256", "cache_path",
    ])
    _write_csv(root / "cycle_metrics_long.csv", list(document["metric_rows"]), [
        "cycle_id", "source_step", "metric", "value",
    ])
    _write_csv(root / "candidate_metrics_long.csv", list(document["candidate_rows"]), [
        "cycle_id", "source_step", "candidate_id", "candidate_document_fingerprint",
        "metric", "value",
    ])
    training_fields = sorted({key for row in document["training_rows"] for key in row})
    _write_csv(root / "training_history.csv", list(document["training_rows"]), training_fields or ["cycle_id"])
    _write_csv(root / "artifact_manifest.csv", list(document["artifact_rows"]), [
        "cycle_id", "source_step", "path", "sha256", "size_bytes",
    ])
    generated = sorted(root.glob("*"))
    manifest = {
        "contract": "foldbindrl-scientific-evidence-file-manifest-v1",
        "export_fingerprint": digest,
        "files": [{
            "name": path.name, "sha256": _sha_file(path), "size_bytes": path.stat().st_size,
        } for path in generated if path.name != "MANIFEST.json"],
    }
    (root / "MANIFEST.json").write_bytes(_canonical(manifest))
    return root, _sha_file(root / "MANIFEST.json")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--include-failed", action="store_true")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        document = build_export(project, args.target_id, args.include_failed)
        output = manifest_sha = None
        if args.write:
            output, manifest_sha = write_export(project, document)
        print(json.dumps({
            "status": "PASS", "target_id": args.target_id,
            "export_fingerprint": document["export_fingerprint"],
            "output_directory": str(output) if output else None,
            "manifest_sha256": manifest_sha,
            "cycle_count": document["cycle_count"],
            "step_record_count": document["step_record_count"],
            "scalar_metric_record_count": document["scalar_metric_record_count"],
            "candidate_metric_record_count": document["candidate_metric_record_count"],
            "training_history_record_count": document["training_history_record_count"],
            "artifact_record_count": document["artifact_record_count"],
            "active_generation": (
                document["active_model"].get("generation") if document["active_model"] else None
            ),
            "read_only_source_processing": True,
        }, sort_keys=True))
        return 0
    except (ScientificEvidenceExportError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
