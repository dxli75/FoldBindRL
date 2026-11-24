#!/usr/bin/env bash
# FoldBindRL_next Stage 10X R1: use PDB residues as ESMFold sequence authority; DSSP supplies SS labels.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/76_repair_terminal_esmfold_sequence_authority.log"
    local patcher="${log_root}/stage10x_r1_patcher.$$"
    local backup_root="${log_root}/terminal_esmfold_sequence_authority_backup.76.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -x "$python_bin" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10X_R1_STATUS=FAIL\nRC=761\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 761
    fi
    local module="$project/src/foldbindrl/workers/terminal_esmfold.py"
    local runner="$project/scripts/run/run_terminal_workplan_esmfold.py"
    if [ ! -f "$module" ] || [ ! -f "$runner" ]; then
        printf 'STAGE_10X_R1_STATUS=FAIL\nRC=762\nREASON=STAGE_10X_SOURCE_MISSING\nLOG=%s\n' "$log_file"
        return 762
    fi
    mkdir -p "$backup_root"
    cp "$module" "$backup_root/terminal_esmfold.py.before" || return 763
    cp "$runner" "$backup_root/run_terminal_workplan_esmfold.py.before" || return 763

    cat >"$patcher" <<'PY'
from pathlib import Path
import sys

project = Path(sys.argv[1])
module = project / "src/foldbindrl/workers/terminal_esmfold.py"
runner = project / "scripts/run/run_terminal_workplan_esmfold.py"

module_text = module.read_text("utf-8")
module_anchor = '''class TerminalESMFoldRequest:
    request_cache_key: str
    sequence: str
    root_ids: tuple[str, ...]
    cached: bool


def prepare_terminal_esmfold_requests(
'''
module_replacement = '''class TerminalESMFoldRequest:
    request_cache_key: str
    sequence: str
    root_ids: tuple[str, ...]
    cached: bool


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
'''
if module_anchor not in module_text:
    raise SystemExit("MODULE_STAGE10X_SOURCE_NOT_RECOGNIZED")
module.write_text(module_text.replace(module_anchor, module_replacement, 1), "utf-8")

runner_text = runner.read_text("utf-8")
import_anchor = '''from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
'''
import_replacement = '''from pathlib import Path

from Bio.Data.PDBData import protein_letters_3to1
from Bio.PDB import PDBParser

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
'''
if import_anchor not in runner_text:
    raise SystemExit("RUNNER_IMPORT_SOURCE_NOT_RECOGNIZED")
runner_text = runner_text.replace(import_anchor, import_replacement, 1)

worker_import_anchor = '''    TERMINAL_ESMFOLD_RUN_CONTRACT,
    prepare_terminal_esmfold_requests,
    write_terminal_esmfold_run,
)'''
worker_import_replacement = '''    TERMINAL_ESMFOLD_RUN_CONTRACT,
    prepare_terminal_esmfold_requests,
    validate_prediction_sequence_views,
    write_terminal_esmfold_run,
)'''
if worker_import_anchor not in runner_text:
    raise SystemExit("RUNNER_WORKER_IMPORT_SOURCE_NOT_RECOGNIZED")
runner_text = runner_text.replace(worker_import_anchor, worker_import_replacement, 1)

helper_anchor = '''def main(argv=None) -> int:
'''
helper_replacement = '''def _pdb_chain_sequence(path: Path, chain_id: str) -> str:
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


def main(argv=None) -> int:
'''
if helper_anchor not in runner_text:
    raise SystemExit("RUNNER_MAIN_SOURCE_NOT_RECOGNIZED")
runner_text = runner_text.replace(helper_anchor, helper_replacement, 1)

validation_anchor = '''                    predicted_sequence = annotation.sequence_for_chain(chain)
                    secondary = annotation.secondary_structure_for_chain(chain)
                    if predicted_sequence != request.sequence:
                        raise ESMFoldBatchError("ESMFold/DSSP sequence differs from requested sequence")
                    predicted_helix_count = _eligible_helix_count(secondary)
'''
validation_replacement = '''                    dssp_sequence = annotation.sequence_for_chain(chain)
                    pdb_sequence = _pdb_chain_sequence(pdb, chain)
                    secondary = annotation.secondary_structure_for_chain(chain)
                    dssp_difference_positions = validate_prediction_sequence_views(
                        request.sequence, pdb_sequence, dssp_sequence,
                    )
                    predicted_helix_count = _eligible_helix_count(secondary)
'''
if validation_anchor not in runner_text:
    raise SystemExit("RUNNER_VALIDATION_SOURCE_NOT_RECOGNIZED")
runner_text = runner_text.replace(validation_anchor, validation_replacement, 1)

document_anchor = '''                        "predicted_secondary_structure": secondary,
                        "predicted_eligible_helix_count": predicted_helix_count,
                        "evidence_scope": "SEQUENCE_ONLY_PENDING_SCAFFOLD_CONDITIONED_MONOMER_GATE",
'''
document_replacement = '''                        "pdb_sequence": pdb_sequence,
                        "dssp_sequence": dssp_sequence,
                        "dssp_sequence_difference_count": len(dssp_difference_positions),
                        "dssp_sequence_difference_positions": list(dssp_difference_positions),
                        "predicted_secondary_structure": secondary,
                        "predicted_eligible_helix_count": predicted_helix_count,
                        "sequence_authority": "PDB_RESIDUE_NAMES",
                        "evidence_scope": "SEQUENCE_ONLY_PENDING_SCAFFOLD_CONDITIONED_MONOMER_GATE",
'''
if document_anchor not in runner_text:
    raise SystemExit("RUNNER_DOCUMENT_SOURCE_NOT_RECOGNIZED")
runner_text = runner_text.replace(document_anchor, document_replacement, 1)

length_anchor = '''                            "length_preserved": len(predicted_sequence) == len(request.sequence),
'''
length_replacement = '''                            "length_preserved": len(pdb_sequence) == len(request.sequence),
'''
if length_anchor not in runner_text:
    raise SystemExit("RUNNER_LENGTH_SOURCE_NOT_RECOGNIZED")
runner_text = runner_text.replace(length_anchor, length_replacement, 1)
runner.write_text(runner_text, "utf-8")
PY

    "$python_bin" "$patcher" "$project" >>"$log_file" 2>&1
    local patch_rc=$?
    rm -f "$patcher"
    if [ "$patch_rc" -ne 0 ]; then
        cp "$backup_root/terminal_esmfold.py.before" "$module"
        cp "$backup_root/run_terminal_workplan_esmfold.py.before" "$runner"
        printf 'STAGE_10X_R1_STATUS=FAIL\nRC=764\nPATCH_RC=%s\nREASON=INSTALLED_STAGE_10X_SOURCE_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup_root" "$log_file"
        return 764
    fi

    cat >"$project/tests/unit/workers/test_terminal_esmfold_sequence_authority.py" <<'PY'
import pytest

from foldbindrl.workers.terminal_esmfold import validate_prediction_sequence_views


def test_exact_pdb_sequence_allows_dssp_annotation_label_difference():
    differences = validate_prediction_sequence_views("ACDC", "ACDC", "ACXC")
    assert differences == (3,)


def test_pdb_sequence_mismatch_remains_a_hard_failure():
    with pytest.raises(ValueError, match="PDB sequence differs"):
        validate_prediction_sequence_views("ACDC", "ACAC", "ACAC")


def test_dssp_length_mismatch_remains_a_hard_failure():
    with pytest.raises(ValueError, match="annotation length differs"):
        validate_prediction_sequence_views("ACDC", "ACDC", "ACD")
PY

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        cp "$backup_root/terminal_esmfold.py.before" "$module"
        cp "$backup_root/run_terminal_workplan_esmfold.py.before" "$runner"
        printf 'STAGE_10X_R1_STATUS=FAIL\nRC=765\nTEST_RC=%s\nREASON=SEQUENCE_AUTHORITY_OR_REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$test_rc" "$backup_root" "$log_file"
        return 765
    fi
    printf '%s\n' \
        'STAGE_10X_R1_STATUS=PASS' \
        'RC=0' \
        "PROJECT=$project" \
        "PYTHON=$python_bin" \
        'PDB_RESIDUE_SEQUENCE_AUTHORITY_READY=true' \
        'DSSP_SECONDARY_STRUCTURE_ANNOTATION_VIEW_READY=true' \
        'DSSP_LABEL_DIFFERENCES_AUDITED=true' \
        'TRUE_PDB_SEQUENCE_MISMATCH_STILL_REJECTED=true' \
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
