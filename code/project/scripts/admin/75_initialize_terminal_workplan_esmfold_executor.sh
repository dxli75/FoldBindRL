#!/usr/bin/env bash
# FoldBindRL_next Stage 10X: cache-first ESMFold executor for production terminal workplans.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/75_initialize_terminal_workplan_esmfold_executor.log"
    local payload="${log_root}/foldbindrl_stage10x_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10X_STATUS=FAIL\nRC=751\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 751
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10X_STATUS=FAIL\nRC=752\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 752
    fi
    if [ ! -f "$project/src/foldbindrl/terminal/production_workplan.py" ] || \
       [ ! -f "$project/src/foldbindrl/workers/esmfold_batch.py" ] || \
       [ ! -f "$project/src/foldbindrl/topology/dssp.py" ]; then
        printf 'STAGE_10X_STATUS=FAIL\nRC=753\nREASON=STAGE_10B_4B_OR_10W_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 753
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10X_STATUS=FAIL\nRC=754\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 754
    fi
    mkdir -p "$payload/src/foldbindrl/workers" "$payload/scripts/run" \
        "$payload/tests/unit/workers" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 754

    cat >"$payload/src/foldbindrl/workers/terminal_esmfold.py" <<'PY'
"""Cache-first ESMFold request execution bound to a production terminal workplan."""

from __future__ import annotations

import hashlib
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.terminal.production_workplan import TERMINAL_WORKPLAN_CONTRACT
from foldbindrl.workers.esmfold_batch import (
    ESMFoldBatchError,
    ESMFoldRecordStore,
    esmfold_config_fingerprint,
    validate_sequence,
)


TERMINAL_ESMFOLD_RUN_CONTRACT = "terminal-workplan-esmfold-batch-run-v1"


@dataclass(frozen=True, slots=True)
class TerminalESMFoldRequest:
    request_cache_key: str
    sequence: str
    root_ids: tuple[str, ...]
    cached: bool


def prepare_terminal_esmfold_requests(
    workplan: Mapping[str, Any], *, project_root: str | Path, request_limit: int = 0,
) -> tuple[str, tuple[TerminalESMFoldRequest, ...]]:
    """Validate identities before any GPU process is allowed to start."""
    if workplan.get("contract") != TERMINAL_WORKPLAN_CONTRACT:
        raise ESMFoldBatchError("unsupported production terminal workplan contract")
    if workplan.get("production_terminal_workplan_status") != "READY":
        raise ESMFoldBatchError("production terminal workplan is not ready")
    if int(workplan.get("mcts_backup_count", -1)) != 0 \
            or int(workplan.get("boltz_submission_count", -1)) != 0:
        raise ESMFoldBatchError("workplan already contains forbidden downstream execution")
    if request_limit < 0:
        raise ESMFoldBatchError("request limit cannot be negative")
    config = workplan.get("config")
    if not isinstance(config, Mapping):
        raise ESMFoldBatchError("workplan ESMFold configuration is absent")
    fingerprint = esmfold_config_fingerprint(
        model_version="esmfold_v1",
        num_recycles=int(config["esmfold_num_recycles"]),
        chunk_size=int(config["esmfold_chunk_size"]),
        max_tokens=int(config["esmfold_max_tokens_per_batch"]),
    )
    if fingerprint != workplan.get("esmfold_config_fingerprint"):
        raise ESMFoldBatchError("workplan ESMFold configuration fingerprint differs")
    store = ESMFoldRecordStore(project_root)
    values = workplan.get("monomer_requests")
    if not isinstance(values, list) or not values:
        raise ESMFoldBatchError("workplan has no ESMFold monomer requests")
    requests: list[TerminalESMFoldRequest] = []
    seen: set[str] = set()
    for value in sorted(values, key=lambda item: str(item["request_cache_key"])):
        key = str(value["request_cache_key"])
        sequence = validate_sequence(value["sequence"])
        if value.get("provider_id") != store.provider_id \
                or value.get("model_version") != store.model_version \
                or value.get("config_fingerprint") != fingerprint:
            raise ESMFoldBatchError("workplan monomer request provider identity differs")
        if key != store.request_key(sequence, fingerprint):
            raise ESMFoldBatchError("workplan monomer request cache key differs")
        if key in seen:
            raise ESMFoldBatchError("duplicate ESMFold request cache key")
        seen.add(key)
        roots = tuple(sorted(str(item) for item in value.get("root_ids", [])))
        if not roots:
            raise ESMFoldBatchError("ESMFold request is not referenced by any root")
        requests.append(TerminalESMFoldRequest(
            request_cache_key=key,
            sequence=sequence,
            root_ids=roots,
            cached=store.load(key) is not None,
        ))
    if int(workplan.get("monomer_prediction_request_count", -1)) != len(requests):
        raise ESMFoldBatchError("workplan monomer request count differs")
    if request_limit:
        requests = requests[:request_limit]
    return fingerprint, tuple(requests)


def write_terminal_esmfold_run(
    project_root: str | Path, document: Mapping[str, Any],
) -> tuple[Path, str, bool]:
    if document.get("contract") != TERMINAL_ESMFOLD_RUN_CONTRACT:
        raise ESMFoldBatchError("unsupported terminal ESMFold run contract")
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = Path(project_root).resolve() / "cache" / "terminal_esmfold_runs"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ESMFoldBatchError("content-addressed terminal ESMFold run collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest
PY

    cat >"$payload/scripts/run/run_terminal_workplan_esmfold.py" <<'PY'
#!/usr/bin/env python3
"""Execute cache-missing ESMFold requests from a production terminal workplan."""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.workers.esmfold_batch import (
    ESMFoldBatchError,
    ESMFoldRecordStore,
    ca_plddt_from_pdb,
)
from foldbindrl.workers.terminal_esmfold import (
    TERMINAL_ESMFOLD_RUN_CONTRACT,
    prepare_terminal_esmfold_requests,
    write_terminal_esmfold_run,
)


def _eligible_helix_count(secondary: str, minimum_length: int = 6) -> int:
    count = run = 0
    for value in secondary + "-":
        if value in {"H", "G", "I"}:
            run += 1
        else:
            count += int(run >= minimum_length)
            run = 0
    return count


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--terminal-workplan", required=True, type=Path)
    parser.add_argument("--esm-fold", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--work-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--request-limit", type=int, default=0)
    parser.add_argument("--timeout", type=int, default=7200)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [item.strip() for item in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if item.strip()]
        if visible != [str(args.physical_gpu_id)]:
            raise ESMFoldBatchError(
                "CUDA_VISIBLE_DEVICES must expose exactly the requested physical GPU"
            )
        if not args.esm_fold.is_file() or not os.access(args.esm_fold, os.X_OK):
            raise ESMFoldBatchError("esm-fold executable is absent or not executable")
        if not args.mkdssp.is_file() or not os.access(args.mkdssp, os.X_OK):
            raise ESMFoldBatchError("mkdssp executable is absent or not executable")
        if args.timeout < 1:
            raise ESMFoldBatchError("timeout must be positive")
        workplan_path, workplan = load_content_addressed(
            args.terminal_workplan, "packing-bound-structure-terminal-workplan-v1",
        )
        config_fingerprint, requests = prepare_terminal_esmfold_requests(
            workplan, project_root=args.project_root, request_limit=args.request_limit,
        )
        if not requests:
            raise ESMFoldBatchError("selected ESMFold request set is empty")
        store = ESMFoldRecordStore(args.project_root)
        cached_before = [request for request in requests if request.cached]
        pending = [request for request in requests if not request.cached]
        real_called = False
        model_process_count = 0
        args.work_root.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(
            prefix="terminal_esmfold.", dir=str(args.work_root.resolve()),
        ) as temporary_text:
            temporary = Path(temporary_text)
            output_root = temporary / "predictions"
            output_root.mkdir()
            if pending:
                fasta = temporary / "requests.fasta"
                fasta.write_text("".join(
                    f">{request.request_cache_key}\n{request.sequence}\n" for request in pending
                ), encoding="utf-8")
                config = workplan["config"]
                command = [
                    str(args.esm_fold), "-i", str(fasta), "-o", str(output_root),
                    "--num-recycles", str(config["esmfold_num_recycles"]),
                    "--chunk-size", str(config["esmfold_chunk_size"]),
                    "--max-tokens-per-batch", str(config["esmfold_max_tokens_per_batch"]),
                ]
                environment = dict(os.environ)
                environment.pop("PYTHONPATH", None)
                completed = subprocess.run(
                    command, capture_output=True, text=True, env=environment,
                    timeout=args.timeout, check=False,
                )
                model_process_count = 1
                real_called = True
                (args.work_root / "terminal_esmfold_cli.stdout").write_text(
                    completed.stdout, encoding="utf-8"
                )
                (args.work_root / "terminal_esmfold_cli.stderr").write_text(
                    completed.stderr, encoding="utf-8"
                )
                if completed.returncode != 0:
                    raise ESMFoldBatchError(
                        f"esm-fold failed with return code {completed.returncode}; "
                        f"see {args.work_root}/terminal_esmfold_cli.stderr"
                    )
                dssp = DsspRunner(args.mkdssp)
                for request in pending:
                    pdb = output_root / f"{request.request_cache_key}.pdb"
                    if not pdb.is_file():
                        raise ESMFoldBatchError(f"esm-fold output is absent for {request.request_cache_key}")
                    mean_plddt, ca_count = ca_plddt_from_pdb(pdb)
                    annotation = dssp.annotate(pdb)
                    chain_ids = sorted({record.chain_id for record in annotation.residues})
                    if len(chain_ids) != 1:
                        raise ESMFoldBatchError("ESMFold monomer output must contain exactly one DSSP chain")
                    chain = chain_ids[0]
                    predicted_sequence = annotation.sequence_for_chain(chain)
                    secondary = annotation.secondary_structure_for_chain(chain)
                    if predicted_sequence != request.sequence:
                        raise ESMFoldBatchError("ESMFold/DSSP sequence differs from requested sequence")
                    predicted_helix_count = _eligible_helix_count(secondary)
                    pdb_sha = sha256_file(pdb)
                    document = {
                        "contract": "esmfold-monomer-evidence-v1",
                        "request_cache_key": request.request_cache_key,
                        "provider_id": store.provider_id,
                        "model_version": store.model_version,
                        "config_fingerprint": config_fingerprint,
                        "sequence": request.sequence,
                        "sequence_length": len(request.sequence),
                        "root_ids": list(request.root_ids),
                        "pdb_sha256": pdb_sha,
                        "mean_ca_plddt": mean_plddt,
                        "ca_count": ca_count,
                        "dssp_annotation_sha256": annotation.annotation_sha256,
                        "predicted_secondary_structure": secondary,
                        "predicted_eligible_helix_count": predicted_helix_count,
                        "evidence_scope": "SEQUENCE_ONLY_PENDING_SCAFFOLD_CONDITIONED_MONOMER_GATE",
                        "hhh_retention": {
                            "length_preserved": len(predicted_sequence) == len(request.sequence),
                            "helix_count_preserved": predicted_helix_count == 3,
                            "retained": False,
                            "failure_reason": "DEFERRED_SCAFFOLD_CONDITIONED_EVALUATION",
                        },
                        "real_model_called": True,
                    }
                    store.store(
                        request_cache_key=request.request_cache_key,
                        source_pdb=pdb,
                        document=document,
                    )
        records = []
        for request in requests:
            record = store.load(request.request_cache_key)
            if record is None:
                raise ESMFoldBatchError("post-execution ESMFold cache verification failed")
            records.append(record)
        plddt_values = [float(record["mean_ca_plddt"]) for record in records]
        helix_counts = [int(record.get("predicted_eligible_helix_count", 0)) for record in records]
        run_document = {
            "contract": TERMINAL_ESMFOLD_RUN_CONTRACT,
            "target_id": workplan["target_id"],
            "terminal_workplan_sha256": workplan_path.stem,
            "esmfold_config_fingerprint": config_fingerprint,
            "physical_gpu_id": args.physical_gpu_id,
            "selected_request_count": len(requests),
            "cache_hit_count_before_execution": len(cached_before),
            "prediction_request_count_executed": len(pending),
            "model_process_count": model_process_count,
            "real_esmfold_called": real_called,
            "verified_record_count": len(records),
            "request_cache_keys": sorted(request.request_cache_key for request in requests),
            "mean_ca_plddt_minimum": min(plddt_values),
            "mean_ca_plddt_median": sorted(plddt_values)[len(plddt_values) // 2],
            "mean_ca_plddt_maximum": max(plddt_values),
            "sequence_only_three_helix_count": sum(value == 3 for value in helix_counts),
            "monomer_prediction_stage_status": "COMPLETE",
            "scaffold_conditioned_monomer_gate_status": "PENDING",
            "real_boltz_execution_status": "BLOCKED_BY_MONOMER_GATE",
            "boltz_submission_count": 0,
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        if args.write:
            cache_path, artifact_sha, verified = write_terminal_esmfold_run(
                args.project_root, run_document,
            )
        else:
            cache_path, artifact_sha, verified = Path(""), "", False
        summary = {
            "status": "PASS",
            "target_id": run_document["target_id"],
            "terminal_workplan_sha256": workplan_path.stem,
            "selected_request_count": len(requests),
            "cache_hit_count_before_execution": len(cached_before),
            "prediction_request_count_executed": len(pending),
            "verified_record_count": len(records),
            "real_esmfold_called": real_called,
            "physical_gpu_id": args.physical_gpu_id,
            "mean_ca_plddt_minimum": run_document["mean_ca_plddt_minimum"],
            "mean_ca_plddt_median": run_document["mean_ca_plddt_median"],
            "mean_ca_plddt_maximum": run_document["mean_ca_plddt_maximum"],
            "sequence_only_three_helix_count": run_document["sequence_only_three_helix_count"],
            "monomer_prediction_stage_status": "COMPLETE",
            "scaffold_conditioned_monomer_gate_status": "PENDING",
            "real_boltz_execution_status": "BLOCKED_BY_MONOMER_GATE",
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if args.write else None,
            "roundtrip_verified": verified,
        }
        print(json.dumps(summary, sort_keys=True))
        return 0
    except (ESMFoldBatchError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/workers/test_terminal_esmfold.py" <<'PY'
from foldbindrl.workers.esmfold_batch import ESMFoldRecordStore, esmfold_config_fingerprint
from foldbindrl.workers.terminal_esmfold import prepare_terminal_esmfold_requests


def _workplan(tmp_path):
    store = ESMFoldRecordStore(tmp_path)
    fingerprint = esmfold_config_fingerprint(
        model_version="esmfold_v1", num_recycles=4, chunk_size=128, max_tokens=1024,
    )
    sequence = "ACDEFGHIKLMNPQRSTVWY"
    key = store.request_key(sequence, fingerprint)
    return {
        "contract": "packing-bound-structure-terminal-workplan-v1",
        "production_terminal_workplan_status": "READY",
        "mcts_backup_count": 0,
        "boltz_submission_count": 0,
        "config": {
            "esmfold_num_recycles": 4,
            "esmfold_chunk_size": 128,
            "esmfold_max_tokens_per_batch": 1024,
        },
        "esmfold_config_fingerprint": fingerprint,
        "monomer_prediction_request_count": 1,
        "monomer_requests": [{
            "request_cache_key": key,
            "sequence": sequence,
            "root_ids": ["a" * 64],
            "provider_id": store.provider_id,
            "model_version": store.model_version,
            "config_fingerprint": fingerprint,
        }],
    }


def test_prepare_terminal_requests_binds_config_provider_and_key(tmp_path):
    fingerprint, requests = prepare_terminal_esmfold_requests(
        _workplan(tmp_path), project_root=tmp_path,
    )
    assert len(fingerprint) == 64
    assert len(requests) == 1
    assert requests[0].cached is False


def test_prepare_terminal_requests_rejects_tampered_key(tmp_path):
    document = _workplan(tmp_path)
    document["monomer_requests"][0]["request_cache_key"] = "0" * 64
    try:
        prepare_terminal_esmfold_requests(document, project_root=tmp_path)
    except ValueError as error:
        assert "cache key differs" in str(error)
    else:
        raise AssertionError("tampered request key was accepted")
PY

    cat >"$payload/docs/architecture/terminal_workplan_esmfold_executor.md" <<'MD'
# Terminal-workplan ESMFold executor

This stage consumes only the ESMFold monomer requests already frozen by the
packing-bound production terminal workplan. Request identity binds sequence,
provider, model version, and model configuration. Existing verified records are
cache hits; only misses are submitted to one GPU batch.

The produced evidence is intentionally sequence-level: PDB coordinates, CA
pLDDT, DSSP secondary structure, and an intrinsic helix count. Full HHH retention
is not decided here because that decision is scaffold-conditioned and belongs to
the following monomer-gate stage. Boltz submission, MCTS backup, and RL replay all
remain blocked.
MD

    install -m 0644 "$payload/src/foldbindrl/workers/terminal_esmfold.py" \
        "$project/src/foldbindrl/workers/terminal_esmfold.py" >>"$log_file" 2>&1 || return 755
    install -m 0750 "$payload/scripts/run/run_terminal_workplan_esmfold.py" \
        "$project/scripts/run/run_terminal_workplan_esmfold.py" >>"$log_file" 2>&1 || return 755
    install -m 0644 "$payload/tests/unit/workers/test_terminal_esmfold.py" \
        "$project/tests/unit/workers/test_terminal_esmfold.py" >>"$log_file" 2>&1 || return 755
    install -m 0644 "$payload/docs/architecture/terminal_workplan_esmfold_executor.md" \
        "$project/docs/architecture/terminal_workplan_esmfold_executor.md" >>"$log_file" 2>&1 || return 755

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10X_STATUS=FAIL\nRC=756\nTEST_RC=%s\nREASON=TERMINAL_ESMFOLD_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 756
    fi
    printf '%s\n' \
        'STAGE_10X_STATUS=PASS' \
        'RC=0' \
        "PROJECT=$project" \
        "PYTHON=$python_bin" \
        'TERMINAL_WORKPLAN_ESMFOLD_EXECUTOR_READY=true' \
        'SEQUENCE_DEDUPLICATED_GPU_BATCH_READY=true' \
        'CACHE_FIRST_RESUMABLE_EXECUTION_READY=true' \
        'GPU3_IDENTITY_GUARD_READY=true' \
        'SEQUENCE_LEVEL_PLDDT_DSSP_EVIDENCE_READY=true' \
        'SCAFFOLD_CONDITIONED_MONOMER_GATE_PENDING=true' \
        'REAL_ESMFOLD_EXECUTION_PENDING=true' \
        'REAL_BOLTZ_EXECUTION_BLOCKED_BY_MONOMER_GATE=true' \
        'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" \
        "LOG=$log_file"
}

main "$@"
exit $?
