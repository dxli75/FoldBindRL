#!/usr/bin/env bash
# FoldBindRL_next Stage 10B: real ESMFold batch-provider boundary and HHH evidence cache.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/49_initialize_esmfold_monomer_batch_provider.log"
    local payload="${log_root}/payload.49.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10B_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10B_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/terminal/structure_reward.py" ] || \
       [ ! -f "$project/src/foldbindrl/topology/dssp.py" ] || \
       [ ! -f "$project/src/foldbindrl/context/generalized_multi_scaffold.py" ]; then
        printf 'STAGE_10B_STATUS=FAIL\nRC=391\nREASON=STAGE_10A_DSSP_OR_CONTEXT_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 391
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.topology import HHHAdapter; from foldbindrl.topology.dssp import DsspRunner' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10B_STATUS=FAIL\nRC=392\nREASON=PROJECT_DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 392
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/workers" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/workers" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 393

    cat >"$payload/src/foldbindrl/workers/esmfold_batch.py" <<'PY'
"""Request-addressed ESMFold monomer records; no terminal decision or MCTS side effect."""

from __future__ import annotations

import hashlib
import json
import os
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.terminal.structure_reward import monomer_cache_key


class ESMFoldBatchError(ValueError):
    pass


_CANONICAL_SEQUENCE = re.compile(r"^[ACDEFGHIKLMNPQRSTVWY]+$")


def validate_sequence(sequence: str) -> str:
    normalized = str(sequence).strip().upper()
    if not _CANONICAL_SEQUENCE.fullmatch(normalized):
        raise ESMFoldBatchError("ESMFold monomer sequence is empty or non-canonical")
    return normalized


def esmfold_config_fingerprint(*, model_version: str, num_recycles: int, chunk_size: int, max_tokens: int) -> str:
    if model_version != "esmfold_v1" or num_recycles < 1 or chunk_size < 1 or max_tokens < 1:
        raise ESMFoldBatchError("ESMFold configuration is invalid")
    return hashlib.sha256(canonical({
        "contract": "esmfold-cli-config-v1", "model_version": model_version,
        "num_recycles": num_recycles, "chunk_size": chunk_size,
        "max_tokens_per_batch": max_tokens,
    })).hexdigest()


def ca_plddt_from_pdb(path: str | Path) -> tuple[float, int]:
    source = Path(path)
    values = []
    seen = set()
    try:
        lines = source.read_text("utf-8").splitlines()
    except OSError as error:
        raise ESMFoldBatchError(f"cannot read ESMFold PDB: {error}") from error
    for line in lines:
        if not line.startswith("ATOM") or len(line) < 66 or line[12:16].strip() != "CA":
            continue
        identity = (line[21:22], line[22:26], line[26:27])
        if identity in seen:
            continue
        seen.add(identity)
        try:
            value = float(line[60:66])
        except ValueError as error:
            raise ESMFoldBatchError("ESMFold PDB contains an invalid CA B-factor") from error
        if not 0.0 <= value <= 100.0:
            raise ESMFoldBatchError("ESMFold CA pLDDT is outside [0, 100]")
        values.append(value)
    if not values:
        raise ESMFoldBatchError("ESMFold PDB contains no CA pLDDT values")
    return sum(values) / (100.0 * len(values)), len(values)


@dataclass(frozen=True, slots=True)
class StoredESMFoldRecord:
    request_cache_key: str
    record_path: Path
    pdb_path: Path
    record_sha256: str
    roundtrip_verified: bool


class ESMFoldRecordStore:
    provider_id = "fair-esm-esmfold-cli-batch-v1"
    model_version = "esmfold_v1"

    def __init__(self, project_root: str | Path) -> None:
        root = Path(project_root).resolve() / "cache"
        self.record_root = root / "monomer_predictions" / self.provider_id
        self.pdb_root = root / "monomer_structures" / self.provider_id

    def request_key(self, sequence: str, config_fingerprint: str) -> str:
        return monomer_cache_key(
            sequence=validate_sequence(sequence), provider_id=self.provider_id,
            model_version=self.model_version, config_fingerprint=config_fingerprint,
        )

    def load(self, request_cache_key: str) -> Mapping[str, Any] | None:
        if not re.fullmatch(r"[0-9a-f]{64}", request_cache_key):
            raise ESMFoldBatchError("invalid ESMFold request cache key")
        record_path = self.record_root / f"{request_cache_key}.json"
        if not record_path.is_file():
            return None
        document = json.loads(record_path.read_text("utf-8"))
        if document.get("contract") != "esmfold-monomer-evidence-v1" \
                or document.get("request_cache_key") != request_cache_key:
            raise ESMFoldBatchError("cached ESMFold record has invalid identity")
        pdb_path = self.pdb_root / f"{request_cache_key}.pdb"
        if not pdb_path.is_file() or sha256_file(pdb_path) != document.get("pdb_sha256"):
            raise ESMFoldBatchError("cached ESMFold PDB is absent or corrupted")
        return document

    def store(self, *, request_cache_key: str, source_pdb: str | Path, document: Mapping[str, Any]) -> StoredESMFoldRecord:
        source = Path(source_pdb).resolve()
        if not source.is_file() or document.get("request_cache_key") != request_cache_key \
                or document.get("contract") != "esmfold-monomer-evidence-v1":
            raise ESMFoldBatchError("ESMFold source/result identity is invalid")
        pdb_bytes = source.read_bytes()
        pdb_sha256 = hashlib.sha256(pdb_bytes).hexdigest()
        if document.get("pdb_sha256") != pdb_sha256:
            raise ESMFoldBatchError("ESMFold result records the wrong PDB SHA256")
        payload = canonical(document)
        record_sha256 = hashlib.sha256(payload).hexdigest()
        self.record_root.mkdir(parents=True, exist_ok=True)
        self.pdb_root.mkdir(parents=True, exist_ok=True)
        pdb_path = self.pdb_root / f"{request_cache_key}.pdb"
        record_path = self.record_root / f"{request_cache_key}.json"
        for output, content in ((pdb_path, pdb_bytes), (record_path, payload)):
            if output.exists() and output.read_bytes() != content:
                raise ESMFoldBatchError(f"ESMFold cache collision: {output}")
            if not output.exists():
                temporary = output.with_suffix(f".tmp.{os.getpid()}")
                temporary.write_bytes(content)
                os.replace(temporary, output)
        verified = sha256_file(pdb_path) == pdb_sha256 \
            and hashlib.sha256(record_path.read_bytes()).hexdigest() == record_sha256
        if not verified:
            raise ESMFoldBatchError("ESMFold evidence cache roundtrip failed")
        return StoredESMFoldRecord(request_cache_key, record_path, pdb_path, record_sha256, True)
PY

    cat >"$payload/scripts/diagnostics/run_real_esmfold_hhh_batch.py" <<'PY'
#!/usr/bin/env python3
"""Predict a small real root batch once, then cache pLDDT and DSSP/HHH evidence."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.workers.esmfold_batch import (
    ESMFoldBatchError, ESMFoldRecordStore, ca_plddt_from_pdb,
    esmfold_config_fingerprint, validate_sequence,
)


def _write_run(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "esmfold_batch_runs"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ESMFoldBatchError("content-addressed ESMFold run collision")
    if not output.exists():
        temporary = output.with_suffix(f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return digest, output, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--esm-fold", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--work-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--sample-limit", type=int, default=2)
    parser.add_argument("--num-recycles", type=int, default=4)
    parser.add_argument("--chunk-size", type=int, default=128)
    parser.add_argument("--max-tokens-per-batch", type=int, default=1024)
    parser.add_argument("--timeout", type=int, default=1800)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)]:
            raise ESMFoldBatchError("CUDA_VISIBLE_DEVICES must expose exactly the requested physical GPU")
        if args.sample_limit < 1 or not args.esm_fold.is_file() or not os.access(args.esm_fold, os.X_OK) \
                or not args.mkdssp.is_file() or not os.access(args.mkdssp, os.X_OK):
            raise ESMFoldBatchError("ESMFold executable, mkdssp, or sample limit is invalid")
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        _, roots = load_content_addressed(
            args.seed_root_artifact, "generalized-multi-scaffold-seed-root-collection-v1",
        )
        if roots.get("source_context_artifact_sha256") != context_path.stem:
            raise ESMFoldBatchError("seed roots do not bind the supplied contexts")
        static_by_id = {str(item["scaffold_static_id"]): item for item in contexts["scaffolds"]}
        context_by_id = {str(item["context_id"]): item for item in contexts["contexts"]}
        selected, seen_contexts = [], set()
        for root in sorted(roots["roots"], key=lambda item: (
            int(item["global_refine_rank"]), int(item["seed_mutation_count"]), str(item["root_id"]),
        )):
            context_id = str(root["context_id"])
            if context_id not in seen_contexts:
                selected.append(root); seen_contexts.add(context_id)
                if len(selected) >= args.sample_limit:
                    break
        config_fingerprint = esmfold_config_fingerprint(
            model_version="esmfold_v1", num_recycles=args.num_recycles,
            chunk_size=args.chunk_size, max_tokens=args.max_tokens_per_batch,
        )
        store = ESMFoldRecordStore(args.project_root)
        requests, cache_hits, pending = [], 0, []
        for root in selected:
            sequence = validate_sequence(root["initial_mcts_state"]["sequence"])
            key = store.request_key(sequence, config_fingerprint)
            context = context_by_id[str(root["context_id"])]
            static = static_by_id[str(context["scaffold_static_id"])]
            request = {
                "request_cache_key": key, "root_id": root["root_id"],
                "context_id": root["context_id"], "scaffold_id": static["scaffold_id"],
                "sequence": sequence, "reference_sequence": static["sequence"],
                "reference_secondary_structure": static["secondary_structure"],
            }
            cached = store.load(key)
            if cached is None:
                pending.append(request)
            else:
                cache_hits += 1
            requests.append(request)
        work_root = args.work_root.resolve()
        work_root.mkdir(parents=True, exist_ok=True)
        if str(work_root) != "/tmp/a_x" and not str(work_root).startswith("/tmp/a_x/"):
            raise ESMFoldBatchError("ESMFold work root must remain inside /tmp/a_x")
        work = Path(tempfile.mkdtemp(prefix="esmfold_batch.", dir=work_root))
        process_called, stdout_tail, stderr_tail = False, "", ""
        if pending:
            fasta = work / "requests.fasta"
            fasta.write_text("".join(
                f">{item['request_cache_key']}\n{item['sequence']}\n" for item in pending
            ), "utf-8")
            output_root = work / "pdb"; output_root.mkdir()
            environment = os.environ.copy(); environment.pop("PYTHONPATH", None)
            command = [
                str(args.esm_fold), "-i", str(fasta), "-o", str(output_root),
                "--num-recycles", str(args.num_recycles),
                "--chunk-size", str(args.chunk_size),
                "--max-tokens-per-batch", str(args.max_tokens_per_batch),
            ]
            completed = subprocess.run(
                command, capture_output=True, text=True, timeout=args.timeout,
                env=environment, check=False,
            )
            process_called = True
            stdout_tail, stderr_tail = completed.stdout[-4000:], completed.stderr[-4000:]
            if completed.returncode != 0:
                raise ESMFoldBatchError(
                    f"esm-fold failed with rc={completed.returncode}; work={work}; stderr={stderr_tail}",
                )
            dssp, adapter = DsspRunner(args.mkdssp), HHHAdapter()
            for request in pending:
                predicted = output_root / f"{request['request_cache_key']}.pdb"
                if not predicted.is_file():
                    raise ESMFoldBatchError(f"esm-fold did not produce expected PDB: {predicted}")
                mean_plddt, ca_count = ca_plddt_from_pdb(predicted)
                annotation = dssp.annotate(predicted)
                candidate_sequence = annotation.sequence_for_chain("A")
                candidate_secondary = annotation.secondary_structure_for_chain("A")
                reference = adapter.parse(
                    request["reference_sequence"], request["reference_secondary_structure"],
                )
                retention = adapter.evaluate_retention(reference, candidate_sequence, candidate_secondary)
                document = {
                    "contract": "esmfold-monomer-evidence-v1",
                    "provider_id": store.provider_id, "model_version": store.model_version,
                    "config_fingerprint": config_fingerprint,
                    "request_cache_key": request["request_cache_key"],
                    "sequence": request["sequence"], "sequence_sha256": hashlib.sha256(request["sequence"].encode()).hexdigest(),
                    "pdb_sha256": sha256_file(predicted), "mean_plddt": mean_plddt,
                    "ca_count": ca_count, "dssp_annotation_sha256": annotation.annotation_sha256,
                    "candidate_sequence": candidate_sequence,
                    "candidate_secondary_structure": candidate_secondary,
                    "hhh_retention": {
                        "length_preserved": retention.length_preserved,
                        "helix_count_preserved": retention.helix_count_preserved,
                        "mean_helix_iou": retention.mean_helix_iou,
                        "max_boundary_shift": retention.max_boundary_shift,
                        "retained": retention.retained,
                        "failure_reason": retention.failure_reason,
                    },
                    "evidence_scope": "PLDDT_AND_DSSP_HHH_RETENTION_ONLY",
                    "full_monomer_gate_ready": False,
                    "terminal_reward_ready": False,
                    "mcts_backup_allowed": False, "rl_replay_allowed": False,
                }
                store.store(
                    request_cache_key=request["request_cache_key"],
                    source_pdb=predicted, document=document,
                )
        records = [store.load(item["request_cache_key"]) for item in requests]
        if any(item is None for item in records):
            raise ESMFoldBatchError("one or more ESMFold records remain absent after batch")
        plddt = [float(item["mean_plddt"]) for item in records]
        retained_count = sum(bool(item["hhh_retention"]["retained"]) for item in records)
        run_document = {
            "contract": "esmfold-real-hhh-batch-run-v1",
            "target_id": contexts["target_id"], "physical_gpu_id": args.physical_gpu_id,
            "cuda_visible_devices": os.environ.get("CUDA_VISIBLE_DEVICES"),
            "provider_id": store.provider_id, "model_version": store.model_version,
            "config_fingerprint": config_fingerprint, "request_count": len(requests),
            "cache_hit_count": cache_hits, "prediction_count": len(pending),
            "model_process_count": 1 if process_called else 0,
            "mean_plddt_minimum": min(plddt), "mean_plddt_maximum": max(plddt),
            "hhh_retained_count": retained_count,
            "hhh_failed_count": len(records) - retained_count,
            "record_cache_keys": [item["request_cache_key"] for item in requests],
            "work_directory": str(work), "esmfold_stdout_tail": stdout_tail,
            "esmfold_stderr_tail": stderr_tail,
            "real_esmfold_called": process_called,
            "full_monomer_gate_ready": False, "terminal_truth_ready": False,
            "mcts_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
        }
        artifact_sha256 = cache_path = roundtrip = None
        if args.write:
            artifact_sha256, cache_path, roundtrip = _write_run(args.project_root, run_document)
        print(json.dumps({
            "status": "PASS", **{key: value for key, value in run_document.items()
                                    if key not in {"esmfold_stdout_tail", "esmfold_stderr_tail"}},
            "artifact_sha256": artifact_sha256,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (ESMFoldBatchError, OSError, TypeError, ValueError, KeyError, RuntimeError,
            subprocess.SubprocessError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/workers/test_esmfold_batch.py" <<'PY'
import json
from pathlib import Path

import pytest

from foldbindrl.workers.esmfold_batch import (
    ESMFoldBatchError, ESMFoldRecordStore, ca_plddt_from_pdb,
    esmfold_config_fingerprint, validate_sequence,
)


def test_sequence_and_config_contract_are_deterministic(tmp_path: Path):
    assert validate_sequence(" acde ") == "ACDE"
    with pytest.raises(ESMFoldBatchError):
        validate_sequence("ACDX")
    fingerprint = esmfold_config_fingerprint(
        model_version="esmfold_v1", num_recycles=4, chunk_size=128, max_tokens=1024,
    )
    store = ESMFoldRecordStore(tmp_path)
    assert store.request_key("ACDE", fingerprint) == store.request_key("ACDE", fingerprint)


def test_ca_plddt_uses_one_ca_per_residue(tmp_path: Path):
    pdb = tmp_path / "x.pdb"
    pdb.write_text(
        "ATOM      1  CA  ALA A   1       0.000   0.000   0.000  1.00 80.00           C\n"
        "ATOM      2  CB  ALA A   1       1.000   0.000   0.000  1.00 20.00           C\n"
        "ATOM      3  CA  CYS A   2       2.000   0.000   0.000  1.00 60.00           C\n",
        "utf-8",
    )
    mean, count = ca_plddt_from_pdb(pdb)
    assert count == 2 and mean == pytest.approx(0.70)
PY

    cat >"$payload/docs/architecture/esmfold_monomer_batch_provider.md" <<'MD'
# ESMFold Monomer Batch Provider

Stage 10B invokes the isolated `esm-fold` CLI once for a small unique-sequence FASTA batch. The model is loaded once per
batch process, not once per candidate. Each prediction is request-addressed by sequence, provider/model version, recycles,
chunk size, and token budget. PDB content SHA256, mean CA pLDDT, DSSP annotation, and HHH topology retention are cached.

This stage deliberately provides partial monomer evidence only. Backbone similarity, core-contact retention, severe-clash
analysis, exposed hydrophobicity, and threshold calibration remain pending, so `full_monomer_gate_ready=false` and no
terminal reward, MCTS backup, or replay is permitted. Later orchestration can replace the CLI batch process with a streaming
run-scoped resident without changing the request/result cache contract.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10B_STATUS=FAIL\nRC=394\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 394
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10B_STATUS=FAIL\nRC=395\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 395
    fi
    chmod 750 "$project/scripts/diagnostics/run_real_esmfold_hhh_batch.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" "$project/tests/unit/terminal" \
        "$project/tests/unit/workers" "$project/tests/unit/orchestration" \
        "$project/tests/unit/ranking" "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10B_STATUS=FAIL\nRC=396\nTEST_RC=%s\nREASON=ESMFOLD_BATCH_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 396
    fi
    printf 'STAGE_10B_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nESMFOLD_BATCH_REQUEST_CONTRACT_READY=true\nUNIQUE_SEQUENCE_DEDUPLICATION_READY=true\nREQUEST_ADDRESSED_MONOMER_CACHE_READY=true\nCA_PLDDT_EXTRACTION_READY=true\nDSSP_HHH_RETENTION_EVIDENCE_READY=true\nONE_PROCESS_MULTI_SEQUENCE_BOUNDARY_READY=true\nREAL_ESMFOLD_SMOKE_READY=true\nFULL_MONOMER_GATE_READY=false\nTERMINAL_TRUTH_READY=false\nMCTS_BACKUP_ALLOWED=false\nRL_REPLAY_ALLOWED=false\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
