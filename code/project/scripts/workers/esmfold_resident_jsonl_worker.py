#!/usr/bin/env python3
"""Run-scoped ESMFold resident JSONL worker.

This process runs inside the dedicated ESMFold environment. It owns exactly one
ESMFold model for its lifetime, serves multiple JSONL predict requests, returns
PDB text only, and never mutates FoldBindRL learning-cycle state.
"""

from __future__ import annotations

import argparse
import contextlib
import hashlib
import json
import os
import re
import sys
from pathlib import Path
from typing import Any, Iterable, Sequence

PROTOCOL = "ESMFOLD_RESIDENT_JSONL_V1"
AUTHORITY_CONTRACT = "esmfold-resident-worker-authority-v3"
_AA_RE = re.compile(r"^[ACDEFGHIKLMNPQRSTVWY]+$")


class WorkerContractError(RuntimeError):
    pass


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(16 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _load_authority(path: Path) -> dict[str, Any]:
    if not path.is_file():
        raise WorkerContractError(f"authority missing: {path}")
    if path.suffix != ".json":
        raise WorkerContractError("authority must be json")
    expected_from_name = path.stem
    observed = _sha256_file(path)
    if observed != expected_from_name:
        raise WorkerContractError(
            f"authority content address mismatch: {observed} != {expected_from_name}"
        )

    payload = json.loads(path.read_text(encoding="utf-8"))
    if payload.get("contract") != AUTHORITY_CONTRACT:
        raise WorkerContractError("authority contract mismatch")
    if payload.get("protocol") != PROTOCOL:
        raise WorkerContractError("authority protocol mismatch")
    if payload.get("execution_allowed_yet") is not False:
        raise WorkerContractError(
            "implementation authority must remain non-production-executing"
        )
    if (
        payload.get("source_of_truth", {}).get("prediction_pipeline_mode")
        != "INFER_THEN_OUTPUT_TO_PDB_COLLECTION_WRITE"
    ):
        raise WorkerContractError("prediction pipeline mismatch")
    return payload


def _verify_authority_files(authority: dict[str, Any]) -> None:
    source = authority["source_of_truth"]
    for path_key, sha_key in (
        ("fold_source_path", "fold_source_sha256"),
        ("pretrained_source_path", "pretrained_source_sha256"),
        (
            "esmfold_v1_pretrained_source_path",
            "esmfold_v1_pretrained_source_sha256",
        ),
    ):
        raw = source.get(path_key)
        expected = source.get(sha_key)
        if raw is None:
            continue
        path = Path(raw)
        if not path.is_file():
            raise WorkerContractError(f"source missing: {path}")
        if expected and _sha256_file(path) != expected:
            raise WorkerContractError(f"source sha mismatch: {path}")

    model_cache = authority["model_cache"]
    files = model_cache.get("files")
    if not isinstance(files, list) or not files:
        raise WorkerContractError("authority has no frozen model cache files")

    for rec in files:
        path = Path(rec["path"])
        expected = rec["sha256"]
        if not path.is_file():
            raise WorkerContractError(f"model cache missing: {path}")
        if _sha256_file(path) != expected:
            raise WorkerContractError(f"model cache sha mismatch: {path}")


def _block_network_downloads() -> None:
    """Block torch-hub download only after exact cache preflight succeeds."""
    import torch

    def _blocked_download(*args: Any, **kwargs: Any) -> None:
        raise WorkerContractError(
            "network download forbidden by ESMFold resident worker authority"
        )

    # load_state_dict_from_url performs its own cache lookup first; if it needs
    # a download, it eventually calls this helper. Existing cached weights
    # therefore remain usable while cache misses fail closed.
    torch.hub.download_url_to_file = _blocked_download  # type: ignore[assignment]


def _extract_frozen_cli_defaults(fold_source: Path) -> dict[str, Any]:
    """Read only literal argparse defaults from the SHA-bound fold.py source."""
    import ast

    text = fold_source.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    wanted = {
        "--num-recycles": "num_recycles",
        "--max-tokens-per-batch": "max_tokens_per_batch",
        "--chunk-size": "chunk_size",
    }
    result: dict[str, Any] = {
        "num_recycles": None,
        "max_tokens_per_batch": 1024,
        "chunk_size": None,
    }

    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        if not isinstance(node.func, ast.Attribute):
            continue
        if node.func.attr != "add_argument":
            continue

        options = [
            arg.value
            for arg in node.args
            if isinstance(arg, ast.Constant) and isinstance(arg.value, str)
        ]
        matched = next((opt for opt in options if opt in wanted), None)
        if matched is None:
            continue

        key = wanted[matched]
        for kw in node.keywords:
            if kw.arg != "default":
                continue
            try:
                result[key] = ast.literal_eval(kw.value)
            except Exception:
                pass

    return result


def _resolve_runtime_options(
    authority: dict[str, Any],
    *,
    num_recycles: int | None,
    max_tokens_per_batch: int | None,
    chunk_size: int | None,
) -> dict[str, int | None]:
    fold_source = Path(authority["source_of_truth"]["fold_source_path"])
    defaults = _extract_frozen_cli_defaults(fold_source)

    resolved = {
        "num_recycles": (
            defaults["num_recycles"] if num_recycles is None else num_recycles
        ),
        "max_tokens_per_batch": (
            defaults["max_tokens_per_batch"]
            if max_tokens_per_batch is None
            else max_tokens_per_batch
        ),
        "chunk_size": (
            defaults["chunk_size"] if chunk_size is None else chunk_size
        ),
    }

    mtpb = resolved["max_tokens_per_batch"]
    if mtpb is None or int(mtpb) <= 0:
        raise WorkerContractError("max_tokens_per_batch must be positive")
    if resolved["num_recycles"] is not None and int(resolved["num_recycles"]) < 0:
        raise WorkerContractError("num_recycles must be >= 0")
    if resolved["chunk_size"] is not None and int(resolved["chunk_size"]) <= 0:
        raise WorkerContractError("chunk_size must be positive")

    return {
        "num_recycles": (
            None
            if resolved["num_recycles"] is None
            else int(resolved["num_recycles"])
        ),
        "max_tokens_per_batch": int(mtpb),
        "chunk_size": (
            None
            if resolved["chunk_size"] is None
            else int(resolved["chunk_size"])
        ),
    }


def _load_model(runtime_options: dict[str, int | None]) -> Any:
    # Imports and model construction are intentionally delayed until after all
    # authority/source/cache checks and the no-network guard.
    import esm

    model = esm.pretrained.esmfold_v1()
    model = model.eval()
    chunk_size = runtime_options["chunk_size"]
    if chunk_size is not None:
        model.set_chunk_size(chunk_size)
    model = model.cuda()
    return model


def _validate_records(records: Any) -> list[dict[str, str]]:
    if not isinstance(records, list) or not records:
        raise WorkerContractError("predict records must be a non-empty list")

    out: list[dict[str, str]] = []
    seen = set()
    for idx, rec in enumerate(records):
        if not isinstance(rec, dict):
            raise WorkerContractError(f"record[{idx}] must be an object")
        record_id = rec.get("record_id")
        sequence = rec.get("sequence")
        if not isinstance(record_id, str) or not record_id:
            raise WorkerContractError(f"record[{idx}].record_id invalid")
        if record_id in seen:
            raise WorkerContractError(f"duplicate record_id: {record_id}")
        seen.add(record_id)
        if not isinstance(sequence, str) or not sequence:
            raise WorkerContractError(f"record[{idx}].sequence invalid")
        sequence = sequence.strip().upper()
        if not _AA_RE.fullmatch(sequence):
            raise WorkerContractError(
                f"record[{idx}].sequence contains non-standard residues"
            )
        out.append({"record_id": record_id, "sequence": sequence})
    return out


def _batch_indices(
    records: Sequence[dict[str, str]],
    max_tokens_per_batch: int,
) -> list[list[int]]:
    """Length-sorted batching equivalent to CLI intent, preserving output map."""
    order = sorted(range(len(records)), key=lambda i: len(records[i]["sequence"]))
    batches: list[list[int]] = []
    current: list[int] = []
    current_tokens = 0

    for idx in order:
        tokens = len(records[idx]["sequence"]) + 1
        if current and current_tokens + tokens > max_tokens_per_batch:
            batches.append(current)
            current = []
            current_tokens = 0
        current.append(idx)
        current_tokens += tokens

    if current:
        batches.append(current)
    return batches


def _predict_records(
    model: Any,
    records: Sequence[dict[str, str]],
    runtime_options: dict[str, int | None],
) -> dict[str, Any]:
    import torch

    max_tokens = int(runtime_options["max_tokens_per_batch"] or 1024)
    num_recycles = runtime_options["num_recycles"]
    results_by_index: dict[int, dict[str, str]] = {}
    errors_by_index: dict[int, dict[str, str]] = {}

    for batch in _batch_indices(records, max_tokens):
        seqs = [records[i]["sequence"] for i in batch]
        try:
            with torch.no_grad():
                output = model.infer(
                    seqs,
                    num_recycles=num_recycles,
                )
                pdbs = model.output_to_pdb(output)
            if not isinstance(pdbs, (list, tuple)) or len(pdbs) != len(batch):
                raise WorkerContractError(
                    "output_to_pdb result count differs from input batch"
                )

            for idx, pdb_text in zip(batch, pdbs):
                if not isinstance(pdb_text, str) or not pdb_text.strip():
                    raise WorkerContractError(
                        f"empty pdb text for {records[idx]['record_id']}"
                    )
                results_by_index[idx] = {
                    "record_id": records[idx]["record_id"],
                    "pdb_text": pdb_text,
                }

        except Exception as exc:
            for idx in batch:
                errors_by_index[idx] = {
                    "record_id": records[idx]["record_id"],
                    "error_type": type(exc).__name__,
                    "message": str(exc),
                }

    results = [
        results_by_index[i]
        for i in range(len(records))
        if i in results_by_index
    ]
    errors = [
        errors_by_index[i]
        for i in range(len(records))
        if i in errors_by_index
    ]

    if results and errors:
        status = "PARTIAL"
    elif results and not errors:
        status = "PASS"
    else:
        status = "FAIL"

    return {
        "status": status,
        "results": results,
        "errors": errors,
    }


def _emit(stream: Any, payload: dict[str, Any]) -> None:
    stream.write(
        json.dumps(payload, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
        + "\n"
    )
    stream.flush()


def _request_id(request: Any) -> str:
    if not isinstance(request, dict):
        raise WorkerContractError("request must be an object")
    request_id = request.get("request_id")
    if not isinstance(request_id, str) or not request_id:
        raise WorkerContractError("request_id must be non-empty")
    if request.get("protocol") != PROTOCOL:
        raise WorkerContractError("request protocol mismatch")
    return request_id


def serve(
    *,
    authority_path: Path,
    num_recycles: int | None = None,
    max_tokens_per_batch: int | None = None,
    chunk_size: int | None = None,
    stdin: Any = None,
    stdout: Any = None,
) -> int:
    protocol_in = sys.stdin if stdin is None else stdin
    protocol_out = sys.stdout if stdout is None else stdout

    authority = _load_authority(authority_path)
    _verify_authority_files(authority)

    expected_gpu = str(authority["gpu_contract"]["physical_gpu"])
    visible_gpu = os.environ.get("CUDA_VISIBLE_DEVICES")
    if visible_gpu != expected_gpu:
        raise WorkerContractError(
            f"CUDA_VISIBLE_DEVICES mismatch: {visible_gpu!r} != {expected_gpu!r}"
        )

    runtime_options = _resolve_runtime_options(
        authority,
        num_recycles=num_recycles,
        max_tokens_per_batch=max_tokens_per_batch,
        chunk_size=chunk_size,
    )

    _block_network_downloads()

    # Keep JSONL stdout clean. ESM/torch library chatter goes to stderr.
    with contextlib.redirect_stdout(sys.stderr):
        model = _load_model(runtime_options)

    _emit(
        protocol_out,
        {
            "protocol": PROTOCOL,
            "op": "ready",
            "status": "PASS",
            "pid": os.getpid(),
            "model_loaded": True,
            "gpu_physical": expected_gpu,
            "model_cache_manifest_sha256":
                authority["model_cache"]["manifest_sha256"],
        },
    )

    for raw in protocol_in:
        raw = raw.strip()
        if not raw:
            continue

        try:
            request = json.loads(raw)
            request_id = _request_id(request)
            op = request.get("op")

            if op == "health":
                _emit(
                    protocol_out,
                    {
                        "protocol": PROTOCOL,
                        "op": "health_result",
                        "request_id": request_id,
                        "status": "PASS",
                        "model_loaded": True,
                    },
                )
                continue

            if op == "close":
                _emit(
                    protocol_out,
                    {
                        "protocol": PROTOCOL,
                        "op": "close_result",
                        "request_id": request_id,
                        "status": "PASS",
                    },
                )
                return 0

            if op != "predict":
                raise WorkerContractError(f"unsupported op: {op!r}")

            records = _validate_records(request.get("records"))
            with contextlib.redirect_stdout(sys.stderr):
                result = _predict_records(model, records, runtime_options)

            _emit(
                protocol_out,
                {
                    "protocol": PROTOCOL,
                    "op": "predict_result",
                    "request_id": request_id,
                    **result,
                },
            )

        except Exception as exc:
            request_id = None
            try:
                parsed = json.loads(raw)
                if isinstance(parsed, dict):
                    request_id = parsed.get("request_id")
            except Exception:
                pass

            _emit(
                protocol_out,
                {
                    "protocol": PROTOCOL,
                    "op": "error",
                    "request_id": request_id,
                    "status": "FAIL",
                    "error_type": type(exc).__name__,
                    "message": str(exc),
                },
            )

    # EOF is an owned shutdown path.
    return 0


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser()
    parser.add_argument("--authority", required=True, type=Path)
    parser.add_argument("--num-recycles", type=int, default=None)
    parser.add_argument("--max-tokens-per-batch", type=int, default=None)
    parser.add_argument("--chunk-size", type=int, default=None)
    return parser


def main() -> int:
    args = _parser().parse_args()
    try:
        return serve(
            authority_path=args.authority,
            num_recycles=args.num_recycles,
            max_tokens_per_batch=args.max_tokens_per_batch,
            chunk_size=args.chunk_size,
        )
    except Exception as exc:
        print(
            f"ESMFOLD_RESIDENT_WORKER_FATAL={type(exc).__name__}:{exc}",
            file=sys.stderr,
            flush=True,
        )
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
