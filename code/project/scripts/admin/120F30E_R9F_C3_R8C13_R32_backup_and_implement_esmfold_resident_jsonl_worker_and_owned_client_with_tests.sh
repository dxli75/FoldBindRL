#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R32"
TMP_ROOT="/tmp/a_x"

R31R3_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R31_R3_resident_worker_authority_build.json"
R31R3_SCRIPT="$PROJECT/scripts/data/120F30E_R9F_C3_R8C13_R31_R3_trace_output_to_pdb_persistence_and_freeze_resident_worker_authority.sh"
R31R3_SCRIPT_SHA="4078f735471723b72be303fe68962533139c4e79e59664a538df068931587729"

AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${AUTHORITY_SHA}.json"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"

WORKER_REL="scripts/workers/esmfold_resident_jsonl_worker.py"
CLIENT_REL="src/foldbindrl/runtime/esmfold_resident_worker_client.py"
WORKER_TEST_REL="tests/unit/workers/test_esmfold_resident_jsonl_worker.py"
CLIENT_TEST_REL="tests/unit/runtime/test_esmfold_resident_worker_client.py"

WORKER="$PROJECT/$WORKER_REL"
CLIENT="$PROJECT/$CLIENT_REL"
WORKER_TEST="$PROJECT/$WORKER_TEST_REL"
CLIENT_TEST="$PROJECT/$CLIENT_TEST_REL"

BACKUP_ROOT="${TMP_ROOT}/${STAGE}_source_backup"
BACKUP_MANIFEST="$BACKUP_ROOT/manifest.json"
STAGE_ROOT="${TMP_ROOT}/${STAGE}_staging"

REPORT="${TMP_ROOT}/${STAGE}_worker_client_install.json"
DETAILS="${TMP_ROOT}/${STAGE}_worker_client_install.txt"
LOG="${TMP_ROOT}/${STAGE}_worker_client_install.log"

mkdir -p "$TMP_ROOT"
rm -rf "$STAGE_ROOT"
mkdir -p "$STAGE_ROOT"
: >"$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "BACKUP_MANIFEST=${BACKUP_MANIFEST}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  exit "$rc"
}

for p in "$R31R3_REPORT" "$R31R3_SCRIPT" "$AUTHORITY" "$ADAPTER"; do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R31R3_SCRIPT" | grep -q "^${R31R3_SCRIPT_SHA}  " \
  || fail 120 "R31_R3_SCRIPT_SHA_DIFFERS"
sha256sum "$AUTHORITY" | grep -q "^${AUTHORITY_SHA}  " \
  || fail 120 "R31_R3_AUTHORITY_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "R24_ADAPTER_SHA_DIFFERS"

# ---------------------------------------------------------------------------
# Phase A: exact prerequisite audit + backup manifest.
# ---------------------------------------------------------------------------
rc=0
PROJECT="$PROJECT" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R31R3_REPORT" "$AUTHORITY" "$AUTHORITY_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$BACKUP_ROOT" "$BACKUP_MANIFEST" \
  "$WORKER_REL" "$CLIENT_REL" "$WORKER_TEST_REL" "$CLIENT_TEST_REL" \
  >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import json
import shutil
import sys
from pathlib import Path

(
    _,
    project_s, report_s, authority_s, authority_sha,
    adapter_s, adapter_sha,
    backup_root_s, manifest_s,
    *target_rels,
) = sys.argv

PROJECT = Path(project_s).resolve()
REPORT = Path(report_s).resolve()
AUTHORITY = Path(authority_s).resolve()
ADAPTER = Path(adapter_s).resolve()
BACKUP_ROOT = Path(backup_root_s).resolve()
MANIFEST = Path(manifest_s).resolve()

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

report = json.loads(REPORT.read_text(encoding="utf-8"))
authority = json.loads(AUTHORITY.read_text(encoding="utf-8"))

if report.get("status") != "PASS":
    raise SystemExit("R31_R3_NOT_PASS")
if report.get("authority_artifact_sha256") != authority_sha:
    raise SystemExit("R31_R3_REPORT_AUTHORITY_SHA_DIFFERS")
if report.get("authority_contract") != "esmfold-resident-worker-authority-v3":
    raise SystemExit("R31_R3_AUTHORITY_CONTRACT_DIFFERS")
if report.get("protocol") != "ESMFOLD_RESIDENT_JSONL_V1":
    raise SystemExit("R31_R3_PROTOCOL_DIFFERS")
if report.get("request_schema_frozen") is not True:
    raise SystemExit("R31_R3_REQUEST_SCHEMA_NOT_FROZEN")
if report.get("response_schema_frozen") is not True:
    raise SystemExit("R31_R3_RESPONSE_SCHEMA_NOT_FROZEN")
if report.get("process_ownership_frozen") is not True:
    raise SystemExit("R31_R3_PROCESS_OWNERSHIP_NOT_FROZEN")
if report.get("model_cache_sha_frozen") is not True:
    raise SystemExit("R31_R3_MODEL_CACHE_SHA_NOT_FROZEN")
if report.get("silent_network_download_forbidden") is not True:
    raise SystemExit("R31_R3_NETWORK_POLICY_DIFFERS")
if report.get("production_execution_allowed") is not False:
    raise SystemExit("R31_R3_PRODUCTION_EXECUTION_UNEXPECTEDLY_ALLOWED")
if sha(AUTHORITY) != authority_sha:
    raise SystemExit("AUTHORITY_SHA_DIFFERS")
if sha(ADAPTER) != adapter_sha:
    raise SystemExit("ADAPTER_SHA_DIFFERS")

if authority.get("contract") != "esmfold-resident-worker-authority-v3":
    raise SystemExit("AUTHORITY_CONTRACT_DIFFERS")
if authority.get("protocol") != "ESMFOLD_RESIDENT_JSONL_V1":
    raise SystemExit("AUTHORITY_PROTOCOL_DIFFERS")
if authority.get("execution_allowed_yet") is not False:
    raise SystemExit("AUTHORITY_EXECUTION_ALLOWED_UNEXPECTEDLY")
if authority.get("source_of_truth", {}).get("prediction_pipeline_mode") != \
        "INFER_THEN_OUTPUT_TO_PDB_COLLECTION_WRITE":
    raise SystemExit("AUTHORITY_PREDICTION_PIPELINE_DIFFERS")

# Exact external source-of-truth identities are immutable.
for key_path, key_sha in (
    ("fold_source_path", "fold_source_sha256"),
    ("pretrained_source_path", "pretrained_source_sha256"),
    ("esmfold_v1_pretrained_source_path", "esmfold_v1_pretrained_source_sha256"),
):
    raw = authority.get("source_of_truth", {}).get(key_path)
    expected = authority.get("source_of_truth", {}).get(key_sha)
    if raw is None:
        continue
    p = Path(raw)
    if not p.is_file():
        raise SystemExit(f"SOURCE_OF_TRUTH_MISSING:{key_path}:{p}")
    if expected and sha(p) != expected:
        raise SystemExit(f"SOURCE_OF_TRUTH_SHA_DIFFERS:{key_path}")

BACKUP_ROOT.mkdir(parents=True, exist_ok=True)

records = []
for rel in target_rels:
    target = PROJECT / rel
    rec = {
        "path": rel,
        "existed": target.is_file(),
        "sha256": sha(target) if target.is_file() else None,
        "backup_path": None,
    }
    if target.is_file():
        backup = BACKUP_ROOT / rel
        backup.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(target, backup)
        if sha(backup) != rec["sha256"]:
            raise SystemExit(f"BACKUP_SHA_DIFFERS:{rel}")
        rec["backup_path"] = str(backup)
    records.append(rec)

# Freeze immutable dependencies too, but do not copy large model cache weights.
dependency_records = [
    {
        "label": "R31_R3_AUTHORITY",
        "path": str(AUTHORITY),
        "sha256": sha(AUTHORITY),
    },
    {
        "label": "R24_ADAPTER",
        "path": str(ADAPTER),
        "sha256": sha(ADAPTER),
    },
]
for key_path, key_sha in (
    ("fold_source_path", "fold_source_sha256"),
    ("pretrained_source_path", "pretrained_source_sha256"),
    ("esmfold_v1_pretrained_source_path", "esmfold_v1_pretrained_source_sha256"),
):
    raw = authority.get("source_of_truth", {}).get(key_path)
    expected = authority.get("source_of_truth", {}).get(key_sha)
    if raw:
        dependency_records.append({
            "label": key_path,
            "path": raw,
            "sha256": expected,
        })

manifest = {
    "stage": "120F30E_R9F_C3_R8C13_R32",
    "targets": records,
    "immutable_dependencies": dependency_records,
}
MANIFEST.parent.mkdir(parents=True, exist_ok=True)
MANIFEST.write_text(
    json.dumps(manifest, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)
print("BACKUP_READY=true")
print(f"BACKUP_MANIFEST={MANIFEST}")
PY

[ "$rc" -eq 0 ] || fail "$rc" "R32_PREREQUISITE_AUDIT_OR_BACKUP_FAILED"

# ---------------------------------------------------------------------------
# Phase B: stage new source + tests. No project file is modified yet.
# ---------------------------------------------------------------------------
mkdir -p \
  "$STAGE_ROOT/scripts/workers" \
  "$STAGE_ROOT/src/foldbindrl/runtime" \
  "$STAGE_ROOT/tests/unit/workers" \
  "$STAGE_ROOT/tests/unit/runtime"

cat >"$STAGE_ROOT/$WORKER_REL" <<'PY'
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
PY

cat >"$STAGE_ROOT/$CLIENT_REL" <<'PY'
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
PY

cat >"$STAGE_ROOT/$WORKER_TEST_REL" <<'PY'
from __future__ import annotations

import importlib.util
import io
from pathlib import Path
from types import SimpleNamespace

import pytest


PROJECT = Path(__file__).resolve().parents[3]
WORKER = PROJECT / "scripts/workers/esmfold_resident_jsonl_worker.py"


def _load_worker():
    spec = importlib.util.spec_from_file_location("esmfold_resident_worker", WORKER)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class _NoGrad:
    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, tb):
        return False


class _FakeModel:
    def __init__(self):
        self.infer_calls = []
        self.output_calls = 0

    def infer(self, seqs, num_recycles=None):
        self.infer_calls.append((list(seqs), num_recycles))
        return {"seqs": list(seqs)}

    def output_to_pdb(self, output):
        self.output_calls += 1
        return [f"PDB::{seq}" for seq in output["seqs"]]


def test_batch_indices_respect_token_budget():
    worker = _load_worker()
    records = [
        {"record_id": "a", "sequence": "AAAA"},
        {"record_id": "b", "sequence": "AAAAAA"},
        {"record_id": "c", "sequence": "AAA"},
    ]
    batches = worker._batch_indices(records, max_tokens_per_batch=9)
    seen = sorted(i for batch in batches for i in batch)
    assert seen == [0, 1, 2]
    for batch in batches:
        assert sum(len(records[i]["sequence"]) + 1 for i in batch) <= 9 or len(batch) == 1


def test_validate_records_is_strict():
    worker = _load_worker()
    assert worker._validate_records(
        [{"record_id": "x", "sequence": "ACDEFGHIKLMNPQRSTVWY"}]
    )[0]["record_id"] == "x"

    with pytest.raises(worker.WorkerContractError):
        worker._validate_records(
            [{"record_id": "x", "sequence": "ACD*"}]
        )

    with pytest.raises(worker.WorkerContractError):
        worker._validate_records(
            [
                {"record_id": "x", "sequence": "ACD"},
                {"record_id": "x", "sequence": "EFG"},
            ]
        )


def test_predict_records_reuses_passed_model(monkeypatch):
    worker = _load_worker()
    fake_torch = SimpleNamespace(no_grad=lambda: _NoGrad())
    monkeypatch.setitem(__import__("sys").modules, "torch", fake_torch)

    model = _FakeModel()
    records = [
        {"record_id": "a", "sequence": "AAAA"},
        {"record_id": "b", "sequence": "CCCC"},
    ]
    options = {
        "num_recycles": 3,
        "max_tokens_per_batch": 100,
        "chunk_size": None,
    }

    first = worker._predict_records(model, records, options)
    second = worker._predict_records(model, records, options)

    assert first["status"] == "PASS"
    assert second["status"] == "PASS"
    assert len(model.infer_calls) == 2
    assert model.infer_calls[0][1] == 3
    assert model.output_calls == 2
    assert [r["record_id"] for r in first["results"]] == ["a", "b"]


def test_worker_source_forbids_broad_cleanup_and_learning_cycle_state():
    text = WORKER.read_text(encoding="utf-8")
    for forbidden in ("pkill", "killall", "fuser -k", "optimizer.step(", ".backward("):
        assert forbidden not in text
    assert "run_production_learning_cycle" not in text
    assert "model = model.cuda()" in text
    assert "model.infer(" in text
    assert "model.output_to_pdb(" in text
PY

cat >"$STAGE_ROOT/$CLIENT_TEST_REL" <<'PY'
from __future__ import annotations

import io
import json
from pathlib import Path
from types import SimpleNamespace

import pytest

from foldbindrl.runtime.esmfold_resident_worker_client import (
    AUTHORITY_CONTRACT,
    PROTOCOL,
    ESMFoldResidentWorkerClient,
    ESMFoldResidentWorkerConfig,
    ESMFoldResidentWorkerError,
)


class _FakeIn:
    def __init__(self):
        self.lines = []

    def write(self, value):
        self.lines.append(value)
        return len(value)

    def flush(self):
        return None


class _FakeOut:
    def __init__(self, responses):
        self.responses = [json.dumps(x) + "\n" for x in responses]

    def readline(self):
        return self.responses.pop(0) if self.responses else ""

    def fileno(self):
        raise OSError("fake")


class _FakeProc:
    def __init__(self, responses, pid=4242):
        self.pid = pid
        self.stdin = _FakeIn()
        self.stdout = _FakeOut(responses)
        self.returncode = None
        self.terminated = 0
        self.killed = 0
        self.waited = 0

    def poll(self):
        return self.returncode

    def wait(self, timeout=None):
        self.waited += 1
        self.returncode = 0
        return 0

    def terminate(self):
        self.terminated += 1

    def kill(self):
        self.killed += 1


def _authority(tmp_path: Path) -> Path:
    payload = {
        "contract": AUTHORITY_CONTRACT,
        "protocol": PROTOCOL,
        "model_cache": {"manifest_sha256": "m"},
    }

    # Client validates content-addressed filename, so solve by writing then renaming.
    import hashlib
    raw = (json.dumps(payload, sort_keys=True) + "\n").encode()
    sha = hashlib.sha256(raw).hexdigest()
    path = tmp_path / f"{sha}.json"
    path.write_bytes(raw)
    return path


def _config(tmp_path: Path, authority: Path) -> ESMFoldResidentWorkerConfig:
    py = tmp_path / "python"
    py.write_text("#!/bin/sh\n", encoding="utf-8")
    worker = tmp_path / "worker.py"
    worker.write_text("pass\n", encoding="utf-8")
    return ESMFoldResidentWorkerConfig(
        project=tmp_path,
        authority=authority,
        esmfold_python=py,
        worker_script=worker,
        gpu_physical="3",
        startup_timeout_s=1,
        request_timeout_s=1,
        close_timeout_s=1,
    )


def test_start_owns_exact_process_and_gpu_binding(tmp_path):
    authority = _authority(tmp_path)
    cfg = _config(tmp_path, authority)
    fake = _FakeProc(
        [
            {
                "protocol": PROTOCOL,
                "op": "ready",
                "status": "PASS",
                "pid": 4242,
                "model_loaded": True,
                "gpu_physical": "3",
                "model_cache_manifest_sha256": "m",
            }
        ]
    )
    captured = {}

    def factory(argv, **kwargs):
        captured["argv"] = argv
        captured["kwargs"] = kwargs
        return fake

    client = ESMFoldResidentWorkerClient(cfg, popen_factory=factory)
    client.start()

    assert client.process is fake
    assert captured["kwargs"]["shell"] is False
    assert captured["kwargs"]["env"]["CUDA_VISIBLE_DEVICES"] == "3"
    assert "--authority" in captured["argv"]
    assert str(authority) in captured["argv"]


def test_predict_and_close_use_same_owned_handle(tmp_path, monkeypatch):
    authority = _authority(tmp_path)
    cfg = _config(tmp_path, authority)
    ready = {
        "protocol": PROTOCOL,
        "op": "ready",
        "status": "PASS",
        "pid": 4242,
        "model_loaded": True,
        "gpu_physical": "3",
        "model_cache_manifest_sha256": "m",
    }
    fake = _FakeProc([ready])
    client = ESMFoldResidentWorkerClient(
        cfg,
        popen_factory=lambda *a, **k: fake,
    )
    client.start()

    request_ids = []

    def synthetic_response(timeout):
        sent = json.loads(fake.stdin.lines[-1])
        request_ids.append(sent["request_id"])
        if sent["op"] == "predict":
            return {
                "protocol": PROTOCOL,
                "op": "predict_result",
                "request_id": sent["request_id"],
                "status": "PASS",
                "results": [{"record_id": "x", "pdb_text": "PDB"}],
                "errors": [],
            }
        if sent["op"] == "close":
            return {
                "protocol": PROTOCOL,
                "op": "close_result",
                "request_id": sent["request_id"],
                "status": "PASS",
            }
        raise AssertionError(sent)

    monkeypatch.setattr(client, "_read_response", synthetic_response)

    result = client.predict_records(
        [{"record_id": "x", "sequence": "AAAA"}]
    )
    assert result["status"] == "PASS"
    assert client.process is fake

    client.close()
    assert client.process is None
    assert fake.waited >= 1
    assert fake.terminated == 0
    assert fake.killed == 0
    assert len(request_ids) == 2


def test_close_is_idempotent(tmp_path):
    authority = _authority(tmp_path)
    cfg = _config(tmp_path, authority)
    client = ESMFoldResidentWorkerClient(
        cfg,
        popen_factory=lambda *a, **k: None,
    )
    client._closed = True
    client.close()
    client.close()
    assert client.stats.closed is True


def test_client_source_has_no_broad_process_discovery():
    import foldbindrl.runtime.esmfold_resident_worker_client as mod

    text = Path(mod.__file__).read_text(encoding="utf-8")
    for forbidden in ("pkill", "killall", "fuser -k", "psutil", "pgrep"):
        assert forbidden not in text
    assert "proc.terminate()" in text
    assert "proc.kill()" in text
    assert "shell=False" in text
PY

chmod 750 "$STAGE_ROOT/$WORKER_REL"
chmod 640 "$STAGE_ROOT/$CLIENT_REL" "$STAGE_ROOT/$WORKER_TEST_REL" "$STAGE_ROOT/$CLIENT_TEST_REL"

# Compile the staged files before installation.
for p in \
  "$STAGE_ROOT/$WORKER_REL" \
  "$STAGE_ROOT/$CLIENT_REL" \
  "$STAGE_ROOT/$WORKER_TEST_REL" \
  "$STAGE_ROOT/$CLIENT_TEST_REL"
do
  "$PYTHON" -m py_compile "$p" >>"$LOG" 2>&1 \
    || fail 121 "STAGED_PYTHON_COMPILE_FAILED:$p"
done

# ---------------------------------------------------------------------------
# Phase C: atomic install with byte-identical rollback.
# ---------------------------------------------------------------------------
rollback() {
  local manifest="$BACKUP_MANIFEST"
  PROJECT="$PROJECT" "$PYTHON" - "$PROJECT" "$manifest" >>"$LOG" 2>&1 <<'PY'
import json
import shutil
import sys
from pathlib import Path

_, project_s, manifest_s = sys.argv
project = Path(project_s)
manifest = json.loads(Path(manifest_s).read_text(encoding="utf-8"))

for rec in manifest["targets"]:
    target = project / rec["path"]
    if rec["existed"]:
        backup = Path(rec["backup_path"])
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(backup, target)
    else:
        target.unlink(missing_ok=True)
PY
}

install_one() {
  local rel="$1"
  local src="$STAGE_ROOT/$rel"
  local dst="$PROJECT/$rel"
  mkdir -p "$(dirname "$dst")"
  local tmp="${dst}.r32tmp.$$"
  cp "$src" "$tmp" || return 1
  mv -f "$tmp" "$dst" || return 1
}

for rel in \
  "$WORKER_REL" \
  "$CLIENT_REL" \
  "$WORKER_TEST_REL" \
  "$CLIENT_TEST_REL"
do
  if ! install_one "$rel"; then
    rollback
    fail 122 "ATOMIC_INSTALL_FAILED:$rel"
  fi
done

chmod 750 "$WORKER"
chmod 640 "$CLIENT" "$WORKER_TEST" "$CLIENT_TEST"

# ---------------------------------------------------------------------------
# Phase D: unit validation with CUDA hidden. No ESMFold model is loaded.
# ---------------------------------------------------------------------------
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" -m pytest -q \
  "$WORKER_TEST" "$CLIENT_TEST" \
  >>"$LOG" 2>&1 || rc=$?

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R32_UNIT_TESTS_FAILED_ROLLED_BACK"
fi

# ---------------------------------------------------------------------------
# Phase E: post-install immutable-source verification + final report.
# ---------------------------------------------------------------------------
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$AUTHORITY" "$AUTHORITY_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$BACKUP_MANIFEST" \
  "$WORKER_REL" "$CLIENT_REL" "$WORKER_TEST_REL" "$CLIENT_TEST_REL" \
  "$REPORT" "$DETAILS" \
  >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

(
    _,
    project_s, authority_s, authority_sha,
    adapter_s, adapter_sha,
    manifest_s,
    worker_rel, client_rel, worker_test_rel, client_test_rel,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
AUTHORITY = Path(authority_s).resolve()
ADAPTER = Path(adapter_s).resolve()
MANIFEST = Path(manifest_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

authority = json.loads(AUTHORITY.read_text(encoding="utf-8"))
manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))

if sha(AUTHORITY) != authority_sha:
    raise SystemExit("AUTHORITY_CHANGED")
if sha(ADAPTER) != adapter_sha:
    raise SystemExit("ADAPTER_CHANGED")

for rec in manifest["immutable_dependencies"]:
    p = Path(rec["path"])
    expected = rec["sha256"]
    if not p.is_file():
        raise SystemExit(f"IMMUTABLE_DEPENDENCY_MISSING:{p}")
    if expected and sha(p) != expected:
        raise SystemExit(f"IMMUTABLE_DEPENDENCY_CHANGED:{p}")

paths = {
    "worker": PROJECT / worker_rel,
    "client": PROJECT / client_rel,
    "worker_test": PROJECT / worker_test_rel,
    "client_test": PROJECT / client_test_rel,
}
for p in paths.values():
    if not p.is_file():
        raise SystemExit(f"INSTALLED_TARGET_MISSING:{p}")

worker_text = paths["worker"].read_text(encoding="utf-8")
client_text = paths["client"].read_text(encoding="utf-8")

for forbidden in ("pkill", "killall", "fuser -k", "pgrep", "psutil"):
    if forbidden in worker_text:
        raise SystemExit(f"WORKER_BROAD_PROCESS_TOKEN:{forbidden}")
    if forbidden in client_text:
        raise SystemExit(f"CLIENT_BROAD_PROCESS_TOKEN:{forbidden}")

if "model.infer(" not in worker_text:
    raise SystemExit("WORKER_INFER_CALL_MISSING")
if "model.output_to_pdb(" not in worker_text:
    raise SystemExit("WORKER_OUTPUT_TO_PDB_CALL_MISSING")
if "torch.hub.download_url_to_file = _blocked_download" not in worker_text:
    raise SystemExit("WORKER_NETWORK_GUARD_MISSING")
if "shell=False" not in client_text:
    raise SystemExit("CLIENT_SHELL_FALSE_MISSING")
if "proc.terminate()" not in client_text or "proc.kill()" not in client_text:
    raise SystemExit("CLIENT_OWNED_ESCALATION_MISSING")

result = {
    "stage": "120F30E_R9F_C3_R8C13_R32",
    "status": "PASS",
    "classification": (
        "ESMFOLD_RESIDENT_JSONL_WORKER_AND_EXACT_OWNED_CLIENT_IMPLEMENTED_"
        "UNIT_VALIDATED_AUTHORITY_BOUND_NO_BROAD_PROCESS_KILL_NO_MODEL_EXECUTION_"
        "READY_FOR_GPU3_RESIDENT_WORKER_SMOKE_BEFORE_TERMINAL_ONLY_INTEGRATION"
    ),
    "authority_sha256": authority_sha,
    "authority_contract": authority["contract"],
    "protocol": authority["protocol"],
    "worker": worker_rel,
    "worker_sha256": sha(paths["worker"]),
    "client": client_rel,
    "client_sha256": sha(paths["client"]),
    "worker_test": worker_test_rel,
    "worker_test_sha256": sha(paths["worker_test"]),
    "client_test": client_test_rel,
    "client_test_sha256": sha(paths["client_test"]),
    "backup_manifest": str(MANIFEST),
    "backup_manifest_sha256": sha(MANIFEST),
    "worker_unit_tests_pass": True,
    "client_unit_tests_pass": True,
    "authority_bound": True,
    "model_cache_preflight_implemented": True,
    "silent_network_download_guard_implemented": True,
    "infer_output_to_pdb_pipeline_implemented": True,
    "same_worker_multi_request_ready": True,
    "owned_process_cleanup_ready": True,
    "broad_process_kill_forbidden": True,
    "r24_adapter_unchanged": True,
    "external_esm_source_unchanged": True,
    "source_modified": True,
    "adapter_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "production_execution_allowed": False,
    "next": (
        "120F30E_R9F_C3_R8C13_R33_GPU3_REAL_ESMFOLD_RESIDENT_WORKER_"
        "TWO_REQUEST_SAME_PID_SAME_MODEL_SMOKE_AND_CLI_PARITY_AUDIT"
    ),
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={result['classification']}",
        f"AUTHORITY_SHA256={authority_sha}",
        f"AUTHORITY_CONTRACT={result['authority_contract']}",
        f"PROTOCOL={result['protocol']}",
        f"WORKER={worker_rel}",
        f"WORKER_SHA256={result['worker_sha256']}",
        f"CLIENT={client_rel}",
        f"CLIENT_SHA256={result['client_sha256']}",
        f"WORKER_TEST={worker_test_rel}",
        f"CLIENT_TEST={client_test_rel}",
        f"BACKUP_MANIFEST={MANIFEST}",
        f"BACKUP_MANIFEST_SHA256={result['backup_manifest_sha256']}",
        "WORKER_UNIT_TESTS_PASS=true",
        "CLIENT_UNIT_TESTS_PASS=true",
        "AUTHORITY_BOUND=true",
        "MODEL_CACHE_PREFLIGHT_IMPLEMENTED=true",
        "SILENT_NETWORK_DOWNLOAD_GUARD_IMPLEMENTED=true",
        "INFER_OUTPUT_TO_PDB_PIPELINE_IMPLEMENTED=true",
        "SAME_WORKER_MULTI_REQUEST_READY=true",
        "OWNED_PROCESS_CLEANUP_READY=true",
        "BROAD_PROCESS_KILL_FORBIDDEN=true",
        "R24_ADAPTER_UNCHANGED=true",
        "EXTERNAL_ESM_SOURCE_UNCHANGED=true",
        "SOURCE_MODIFIED=true",
        "ADAPTER_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
        "MCTS_USED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={result['next']}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R32_POSTINSTALL_VALIDATION_FAILED_ROLLED_BACK"
fi

grep -E \
'^(CLASSIFICATION|AUTHORITY_SHA256|AUTHORITY_CONTRACT|PROTOCOL|WORKER|WORKER_SHA256|CLIENT|CLIENT_SHA256|WORKER_TEST|CLIENT_TEST|BACKUP_MANIFEST|BACKUP_MANIFEST_SHA256|WORKER_UNIT_TESTS_PASS|CLIENT_UNIT_TESTS_PASS|AUTHORITY_BOUND|MODEL_CACHE_PREFLIGHT_IMPLEMENTED|SILENT_NETWORK_DOWNLOAD_GUARD_IMPLEMENTED|INFER_OUTPUT_TO_PDB_PIPELINE_IMPLEMENTED|SAME_WORKER_MULTI_REQUEST_READY|OWNED_PROCESS_CLEANUP_READY|BROAD_PROCESS_KILL_FORBIDDEN|R24_ADAPTER_UNCHANGED|EXTERNAL_ESM_SOURCE_UNCHANGED|SOURCE_MODIFIED|ADAPTER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
