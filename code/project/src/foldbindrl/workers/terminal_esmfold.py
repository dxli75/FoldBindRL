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


@dataclass(frozen=True, slots=True)
class AlignedDsspResidueView:
    sequence: str
    secondary_structure: str
    missing_positions: tuple[int, ...]
    missing_residue_labels: tuple[str, ...]


def reconcile_dssp_residue_view(
    pdb_residue_ids: Sequence[tuple[int, str]],
    dssp_records: Sequence[tuple[tuple[int, str], str, str]],
    *, maximum_missing: int = 1,
) -> AlignedDsspResidueView:
    """Map DSSP annotations to the authoritative ordered PDB residue inventory."""
    if not pdb_residue_ids or maximum_missing < 0:
        raise ESMFoldBatchError("PDB residue inventory or DSSP missing limit is invalid")
    normalized_pdb = tuple((int(number), str(code).strip()) for number, code in pdb_residue_ids)
    if len(set(normalized_pdb)) != len(normalized_pdb):
        raise ESMFoldBatchError("PDB residue inventory contains duplicate identifiers")
    dssp_by_id: dict[tuple[int, str], tuple[str, str]] = {}
    for identity, amino_acid, secondary in dssp_records:
        key = (int(identity[0]), str(identity[1]).strip())
        if key in dssp_by_id:
            raise ESMFoldBatchError("DSSP annotation contains duplicate residue identifiers")
        amino = str(amino_acid).strip().upper()
        ss = str(secondary).strip().upper() or "-"
        if len(amino) != 1 or len(ss) != 1:
            raise ESMFoldBatchError("DSSP residue annotation contains invalid symbols")
        dssp_by_id[key] = (amino, ss)
    pdb_set = set(normalized_pdb)
    extras = sorted(set(dssp_by_id) - pdb_set)
    if extras:
        raise ESMFoldBatchError(f"DSSP contains residues absent from PDB: {extras[:8]}")
    sequence, secondary, missing_positions, missing_labels = [], [], [], []
    for position, identity in enumerate(normalized_pdb, start=1):
        value = dssp_by_id.get(identity)
        if value is None:
            sequence.append("X")
            secondary.append("-")
            missing_positions.append(position)
            missing_labels.append(f"{identity[0]}{identity[1]}")
        else:
            sequence.append(value[0])
            secondary.append(value[1])
    if len(missing_positions) > maximum_missing:
        raise ESMFoldBatchError(
            "DSSP missing-residue limit exceeded: "
            f"missing={len(missing_positions)}, maximum={maximum_missing}, "
            f"positions={missing_positions[:8]}"
        )
    return AlignedDsspResidueView(
        sequence="".join(sequence),
        secondary_structure="".join(secondary),
        missing_positions=tuple(missing_positions),
        missing_residue_labels=tuple(missing_labels),
    )


def validate_prediction_sequence_views(
    requested_sequence: str, pdb_sequence: str, dssp_sequence: str,
) -> tuple[int, ...]:
    """Require exact PDB identity while treating DSSP as an annotation view."""
    requested = validate_sequence(requested_sequence)
    pdb_view = validate_sequence(pdb_sequence)
    if pdb_view != requested:
        mismatch = [
            index + 1 for index, (left, right) in enumerate(zip(requested, pdb_view))
            if left != right
        ]
        if len(requested) != len(pdb_view):
            mismatch.append(min(len(requested), len(pdb_view)) + 1)
        raise ESMFoldBatchError(
            "ESMFold PDB sequence differs from requested sequence: "
            f"requested_length={len(requested)}, pdb_length={len(pdb_view)}, "
            f"first_mismatch_positions={mismatch[:8]}"
        )
    dssp_view = str(dssp_sequence).strip()
    if len(dssp_view) != len(requested):
        raise ESMFoldBatchError(
            "DSSP annotation length differs from authoritative PDB sequence: "
            f"pdb_length={len(requested)}, dssp_length={len(dssp_view)}"
        )
    return tuple(
        index + 1 for index, (left, right) in enumerate(zip(requested, dssp_view.upper()))
        if left != right
    )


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
