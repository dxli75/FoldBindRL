#!/usr/bin/env bash
# FoldBindRL_next Stage 10X R2: residue-identity alignment for incomplete DSSP annotation views.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/77_repair_terminal_esmfold_dssp_residue_alignment.log"
    local patcher="${log_root}/stage10x_r2_patcher.$$"
    local backup_root="${log_root}/terminal_esmfold_dssp_alignment_backup.77.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -x "$python_bin" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10X_R2_STATUS=FAIL\nRC=771\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 771
    fi
    local module="$project/src/foldbindrl/workers/terminal_esmfold.py"
    local runner="$project/scripts/run/run_terminal_workplan_esmfold.py"
    if [ ! -f "$module" ] || [ ! -f "$runner" ] || \
       [ ! -f "$project/tests/unit/workers/test_terminal_esmfold_sequence_authority.py" ]; then
        printf 'STAGE_10X_R2_STATUS=FAIL\nRC=772\nREASON=STAGE_10X_R1_SOURCE_MISSING\nLOG=%s\n' "$log_file"
        return 772
    fi
    mkdir -p "$backup_root"
    cp "$module" "$backup_root/terminal_esmfold.py.before" || return 773
    cp "$runner" "$backup_root/run_terminal_workplan_esmfold.py.before" || return 773

    cat >"$patcher" <<'PY'
from pathlib import Path
import sys

project = Path(sys.argv[1])
module = project / "src/foldbindrl/workers/terminal_esmfold.py"
runner = project / "scripts/run/run_terminal_workplan_esmfold.py"

module_text = module.read_text("utf-8")
module_anchor = '''def validate_prediction_sequence_views(
    requested_sequence: str, pdb_sequence: str, dssp_sequence: str,
) -> tuple[int, ...]:
'''
module_replacement = '''@dataclass(frozen=True, slots=True)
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
'''
if module_anchor not in module_text:
    raise SystemExit("MODULE_STAGE10X_R1_SOURCE_NOT_RECOGNIZED")
module.write_text(module_text.replace(module_anchor, module_replacement, 1), "utf-8")

runner_text = runner.read_text("utf-8")
worker_import_anchor = '''    prepare_terminal_esmfold_requests,
    validate_prediction_sequence_views,
    write_terminal_esmfold_run,
)'''
worker_import_replacement = '''    prepare_terminal_esmfold_requests,
    reconcile_dssp_residue_view,
    validate_prediction_sequence_views,
    write_terminal_esmfold_run,
)'''
if worker_import_anchor not in runner_text:
    raise SystemExit("RUNNER_WORKER_IMPORT_SOURCE_NOT_RECOGNIZED")
runner_text = runner_text.replace(worker_import_anchor, worker_import_replacement, 1)

helper_anchor = '''def _pdb_chain_sequence(path: Path, chain_id: str) -> str:
    try:
        structure = PDBParser(QUIET=True).get_structure(path.stem, str(path))
        models = list(structure.get_models())
        if len(models) != 1 or chain_id not in models[0]:
            raise ESMFoldBatchError("ESMFold PDB must contain one model and the DSSP chain")
        values = []
        for residue in models[0][chain_id]:
            if residue.id[0] != " ":
                continue
            code = protein_letters_3to1.get(str(residue.resname).strip().upper())
            if code is None:
                raise ESMFoldBatchError(
                    f"ESMFold PDB contains unsupported residue name: {residue.resname}"
                )
            values.append(code)
        if not values:
            raise ESMFoldBatchError("ESMFold PDB contains no canonical protein residues")
        return "".join(values)
    except ESMFoldBatchError:
        raise
    except (KeyError, OSError, ValueError) as error:
        raise ESMFoldBatchError(f"cannot derive authoritative PDB sequence: {error}") from error
'''
helper_replacement = '''def _pdb_chain_view(path: Path, chain_id: str) -> tuple[str, tuple[tuple[int, str], ...]]:
    try:
        structure = PDBParser(QUIET=True).get_structure(path.stem, str(path))
        models = list(structure.get_models())
        if len(models) != 1 or chain_id not in models[0]:
            raise ESMFoldBatchError("ESMFold PDB must contain one model and the DSSP chain")
        values, identities = [], []
        for residue in models[0][chain_id]:
            if residue.id[0] != " ":
                continue
            code = protein_letters_3to1.get(str(residue.resname).strip().upper())
            if code is None:
                raise ESMFoldBatchError(
                    f"ESMFold PDB contains unsupported residue name: {residue.resname}"
                )
            values.append(code)
            identities.append((int(residue.id[1]), str(residue.id[2]).strip()))
        if not values or len(set(identities)) != len(identities):
            raise ESMFoldBatchError("ESMFold PDB residue inventory is empty or duplicated")
        return "".join(values), tuple(identities)
    except ESMFoldBatchError:
        raise
    except (KeyError, OSError, ValueError) as error:
        raise ESMFoldBatchError(f"cannot derive authoritative PDB sequence: {error}") from error
'''
if helper_anchor not in runner_text:
    raise SystemExit("RUNNER_STAGE10X_R1_HELPER_NOT_RECOGNIZED")
runner_text = runner_text.replace(helper_anchor, helper_replacement, 1)

validation_anchor = '''                    dssp_sequence = annotation.sequence_for_chain(chain)
                    pdb_sequence = _pdb_chain_sequence(pdb, chain)
                    secondary = annotation.secondary_structure_for_chain(chain)
                    dssp_difference_positions = validate_prediction_sequence_views(
                        request.sequence, pdb_sequence, dssp_sequence,
                    )
                    predicted_helix_count = _eligible_helix_count(secondary)
'''
validation_replacement = '''                    pdb_sequence, pdb_residue_ids = _pdb_chain_view(pdb, chain)
                    aligned_dssp = reconcile_dssp_residue_view(
                        pdb_residue_ids,
                        tuple(
                            (
                                (record.sequence_number, record.insertion_code),
                                record.amino_acid,
                                record.secondary_structure,
                            )
                            for record in annotation.for_chain(chain)
                        ),
                        maximum_missing=1,
                    )
                    dssp_sequence = aligned_dssp.sequence
                    secondary = aligned_dssp.secondary_structure
                    dssp_difference_positions = validate_prediction_sequence_views(
                        request.sequence, pdb_sequence, dssp_sequence,
                    )
                    predicted_helix_count = _eligible_helix_count(secondary)
'''
if validation_anchor not in runner_text:
    raise SystemExit("RUNNER_STAGE10X_R1_VALIDATION_NOT_RECOGNIZED")
runner_text = runner_text.replace(validation_anchor, validation_replacement, 1)

document_anchor = '''                        "dssp_sequence_difference_count": len(dssp_difference_positions),
                        "dssp_sequence_difference_positions": list(dssp_difference_positions),
                        "predicted_secondary_structure": secondary,
'''
document_replacement = '''                        "dssp_sequence_difference_count": len(dssp_difference_positions),
                        "dssp_sequence_difference_positions": list(dssp_difference_positions),
                        "dssp_missing_annotation_count": len(aligned_dssp.missing_positions),
                        "dssp_missing_annotation_positions": list(aligned_dssp.missing_positions),
                        "dssp_missing_annotation_residue_labels": list(
                            aligned_dssp.missing_residue_labels
                        ),
                        "dssp_missing_annotation_policy": "MAXIMUM_ONE_FILL_UNKNOWN_COIL",
                        "predicted_secondary_structure": secondary,
'''
if document_anchor not in runner_text:
    raise SystemExit("RUNNER_STAGE10X_R1_DOCUMENT_NOT_RECOGNIZED")
runner_text = runner_text.replace(document_anchor, document_replacement, 1)

aggregate_anchor = '''        helix_counts = [int(record.get("predicted_eligible_helix_count", 0)) for record in records]
        run_document = {
'''
aggregate_replacement = '''        helix_counts = [int(record.get("predicted_eligible_helix_count", 0)) for record in records]
        dssp_missing_counts = [int(record.get("dssp_missing_annotation_count", 0)) for record in records]
        run_document = {
'''
if aggregate_anchor not in runner_text:
    raise SystemExit("RUNNER_AGGREGATE_SOURCE_NOT_RECOGNIZED")
runner_text = runner_text.replace(aggregate_anchor, aggregate_replacement, 1)

run_anchor = '''            "sequence_only_three_helix_count": sum(value == 3 for value in helix_counts),
            "monomer_prediction_stage_status": "COMPLETE",
'''
run_replacement = '''            "sequence_only_three_helix_count": sum(value == 3 for value in helix_counts),
            "dssp_missing_annotation_count_total": sum(dssp_missing_counts),
            "dssp_missing_annotation_record_count": sum(value > 0 for value in dssp_missing_counts),
            "dssp_missing_annotation_count_maximum": max(dssp_missing_counts),
            "dssp_missing_annotation_policy": "MAXIMUM_ONE_PER_RECORD_FILL_UNKNOWN_COIL",
            "monomer_prediction_stage_status": "COMPLETE",
'''
if run_anchor not in runner_text:
    raise SystemExit("RUNNER_RUN_DOCUMENT_SOURCE_NOT_RECOGNIZED")
runner_text = runner_text.replace(run_anchor, run_replacement, 1)

summary_anchor = '''            "sequence_only_three_helix_count": run_document["sequence_only_three_helix_count"],
            "monomer_prediction_stage_status": "COMPLETE",
'''
summary_replacement = '''            "sequence_only_three_helix_count": run_document["sequence_only_three_helix_count"],
            "dssp_missing_annotation_count_total": run_document[
                "dssp_missing_annotation_count_total"
            ],
            "dssp_missing_annotation_record_count": run_document[
                "dssp_missing_annotation_record_count"
            ],
            "dssp_missing_annotation_count_maximum": run_document[
                "dssp_missing_annotation_count_maximum"
            ],
            "monomer_prediction_stage_status": "COMPLETE",
'''
if summary_anchor not in runner_text:
    raise SystemExit("RUNNER_SUMMARY_SOURCE_NOT_RECOGNIZED")
runner.write_text(runner_text.replace(summary_anchor, summary_replacement, 1), "utf-8")
PY

    "$python_bin" "$patcher" "$project" >>"$log_file" 2>&1
    local patch_rc=$?
    rm -f "$patcher"
    if [ "$patch_rc" -ne 0 ]; then
        cp "$backup_root/terminal_esmfold.py.before" "$module"
        cp "$backup_root/run_terminal_workplan_esmfold.py.before" "$runner"
        printf 'STAGE_10X_R2_STATUS=FAIL\nRC=774\nPATCH_RC=%s\nREASON=INSTALLED_STAGE_10X_R1_SOURCE_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup_root" "$log_file"
        return 774
    fi

    cat >"$project/tests/unit/workers/test_terminal_esmfold_dssp_alignment.py" <<'PY'
import pytest

from foldbindrl.workers.terminal_esmfold import reconcile_dssp_residue_view


def test_single_missing_dssp_residue_is_identity_aligned_and_audited():
    view = reconcile_dssp_residue_view(
        ((1, ""), (2, ""), (3, "")),
        (((1, ""), "A", "H"), ((3, ""), "D", "H")),
        maximum_missing=1,
    )
    assert view.sequence == "AXD"
    assert view.secondary_structure == "H-H"
    assert view.missing_positions == (2,)
    assert view.missing_residue_labels == ("2",)


def test_missing_dssp_limit_is_strict():
    with pytest.raises(ValueError, match="limit exceeded"):
        reconcile_dssp_residue_view(
            ((1, ""), (2, ""), (3, "")),
            (((1, ""), "A", "H"),),
            maximum_missing=1,
        )


def test_extra_dssp_residue_is_rejected():
    with pytest.raises(ValueError, match="absent from PDB"):
        reconcile_dssp_residue_view(
            ((1, ""),),
            (((1, ""), "A", "H"), ((2, ""), "C", "-")),
            maximum_missing=1,
        )
PY

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        cp "$backup_root/terminal_esmfold.py.before" "$module"
        cp "$backup_root/run_terminal_workplan_esmfold.py.before" "$runner"
        printf 'STAGE_10X_R2_STATUS=FAIL\nRC=775\nTEST_RC=%s\nREASON=DSSP_ALIGNMENT_OR_REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$test_rc" "$backup_root" "$log_file"
        return 775
    fi
    printf '%s\n' \
        'STAGE_10X_R2_STATUS=PASS' \
        'RC=0' \
        "PROJECT=$project" \
        "PYTHON=$python_bin" \
        'RESIDUE_IDENTITY_DSSP_ALIGNMENT_READY=true' \
        'SINGLE_MISSING_DSSP_ANNOTATION_AUDITED=true' \
        'UNKNOWN_COIL_FILL_READY=true' \
        'DSSP_EXTRA_OR_DUPLICATE_RESIDUES_REJECTED=true' \
        'PDB_SEQUENCE_IDENTITY_GATE_PRESERVED=true' \
        'REAL_ESMFOLD_REEXECUTION_REQUIRED=true' \
        'SCAFFOLD_CONDITIONED_MONOMER_GATE_PENDING=true' \
        'REAL_BOLTZ_EXECUTION_BLOCKED_BY_MONOMER_GATE=true' \
        'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" \
        "BACKUP=$backup_root" \
        "LOG=$log_file"
}

main "$@"
exit $?
