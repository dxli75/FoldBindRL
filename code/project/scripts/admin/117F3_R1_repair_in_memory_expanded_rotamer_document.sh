#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F3-R1
# Repair the in-memory tuple/list boundary between coordinate expansion and the
# Stage 67 directional-geometry evaluator. Production MCTS remains untouched.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stamp report backup summary source test_file doc_file
    local patch_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f3_r1_${stamp}"
    backup="$report/backup"
    summary="$log_root/117F3_R1_SUMMARY.txt"
    source="$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
    test_file="$project/tests/unit/mcts/test_on_demand_rotamer_runtime_document.py"
    doc_file="$project/docs/architecture/on_demand_rotamer_runtime_document_boundary_r1.md"

    mkdir -p "$backup" "$(dirname "$test_file")" "$(dirname "$doc_file")" "$log_root"

    if [ ! -f "$source" ] || [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F3_R1_STATUS=FAIL'
            echo 'REASON=F3_SOURCE_OR_PYTHON_MISSING'
            echo "PROJECT=$project"
            echo "REPORT=$report"
        } | tee "$summary"
        return 31
    fi

    mkdir -p "$backup/src/foldbindrl/mcts"
    cp -p "$source" "$backup/src/foldbindrl/mcts/on_demand_rotamer_packing.py" || patch_rc=1
    if [ -f "$test_file" ]; then
        mkdir -p "$backup/tests/unit/mcts"
        cp -p "$test_file" "$backup/tests/unit/mcts/$(basename "$test_file")" || patch_rc=1
    else
        echo 'tests/unit/mcts/test_on_demand_rotamer_runtime_document.py' >> "$backup/CREATED_FILES.txt"
    fi
    if [ -f "$doc_file" ]; then
        mkdir -p "$backup/docs/architecture"
        cp -p "$doc_file" "$backup/docs/architecture/$(basename "$doc_file")" || patch_rc=1
    else
        echo 'docs/architecture/on_demand_rotamer_runtime_document_boundary_r1.md' >> "$backup/CREATED_FILES.txt"
    fi

    cat > "$report/patch.py" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

helper = '''def _runtime_expanded_rotamer_document(expanded: Any) -> dict[str, Any]:
    """Return the JSON-shaped document required by downstream evaluators.

    ``dataclasses.asdict`` preserves tuple-valued atom collections in memory,
    whereas the historical artifact pipeline converted them to JSON arrays.
    The directional evaluator intentionally consumes that JSON-shaped contract.
    """
    document = dict(expanded_rotamer_to_document(expanded))
    atoms = document.get("atoms", ())
    document["atoms"] = [dict(atom) for atom in atoms]
    return document


'''

anchor = '''class OnDemandRotamerPackingError(OnDemandPackingError):
    pass


def _load_content_addressed'''
if "def _runtime_expanded_rotamer_document" not in text:
    if text.count(anchor) != 1:
        raise SystemExit("F3 helper insertion anchor not recognized")
    text = text.replace(
        anchor,
        '''class OnDemandRotamerPackingError(OnDemandPackingError):
    pass


''' + helper + '''def _load_content_addressed''',
        1,
    )

old_expand = '''                expanded = self._expander.expand(
                    candidate, n_xyz=frame.n_xyz, ca_xyz=frame.ca_xyz, c_xyz=frame.c_xyz,
                )
                coarse = self._coarse.screen('''
new_expand = '''                expanded = self._expander.expand(
                    candidate, n_xyz=frame.n_xyz, ca_xyz=frame.ca_xyz, c_xyz=frame.c_xyz,
                )
                expanded_document = _runtime_expanded_rotamer_document(expanded)
                # Glycine has no side-chain heavy atoms. It is a normal
                # physically unsupported proposal here, not a runtime error.
                if not expanded_document["atoms"]:
                    continue
                coarse = self._coarse.screen('''
if old_expand in text:
    text = text.replace(old_expand, new_expand, 1)
elif new_expand not in text:
    raise SystemExit("F3 expansion call site not recognized")

old_record = '                    "expanded_rotamer": expanded_rotamer_to_document(expanded),'
new_record = '                    "expanded_rotamer": expanded_document,'
if old_record in text:
    text = text.replace(old_record, new_record, 1)
elif new_record not in text:
    raise SystemExit("F3 expanded-rotamer record site not recognized")

path.write_text(text, encoding="utf-8", newline="\n")
PY

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" "$report/patch.py" "$source" >"$report/patch.log" 2>&1 || patch_rc=$?
    fi

    cat > "$test_file" <<'PY'
import foldbindrl.mcts.on_demand_rotamer_packing as runtime


def test_runtime_expanded_document_converts_tuple_atoms_to_json_list(monkeypatch):
    monkeypatch.setattr(
        runtime,
        "expanded_rotamer_to_document",
        lambda value: {"atoms": ({"name": "CB", "xyz": [1.0, 2.0, 3.0]},)},
    )
    document = runtime._runtime_expanded_rotamer_document(object())
    assert isinstance(document["atoms"], list)
    assert document["atoms"][0]["name"] == "CB"


def test_runtime_expanded_document_preserves_empty_glycine_sidechain(monkeypatch):
    monkeypatch.setattr(
        runtime,
        "expanded_rotamer_to_document",
        lambda value: {"atoms": ()},
    )
    assert runtime._runtime_expanded_rotamer_document(object())["atoms"] == []
PY

    cat > "$doc_file" <<'MD'
# Stage 117F3-R1: In-memory Expanded Rotamer Document Boundary

The historical rotamer pipeline wrote an expanded rotamer to JSON before the
directional interaction stage. JSON converted the tuple of side-chain atoms to a list.
Stage 117F3 connects the same components directly in memory, so the conversion no
longer occurred and the Stage 67 evaluator rejected the tuple as an invalid document.

F3-R1 introduces one canonical runtime adapter. It converts the expanded atom tuple to
the JSON-shaped list expected by existing geometric evaluators. An empty atom list is
handled as a normal unsupported Glycine proposal and is rejected before directional
evaluation. BBDep data, physical thresholds, action masks, rewards, MCTS, replay and
training behavior are unchanged.
MD

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$source" "$test_file" \
            >"$report/syntax.log" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >"$report/import.log" 2>&1 || import_rc=$?
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    _runtime_expanded_rotamer_document,
)
print("F3_R1_RUNTIME_DOCUMENT_IMPORT=PASS")
PY
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$project/tests/unit/mcts/test_on_demand_rotamer_packing.py" \
            "$test_file" >"$report/tests.log" 2>&1 || test_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        cp -p "$backup/src/foldbindrl/mcts/on_demand_rotamer_packing.py" "$source"
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        [ -f "$backup/tests/unit/mcts/$(basename "$test_file")" ] && \
            cp -p "$backup/tests/unit/mcts/$(basename "$test_file")" "$test_file"
        [ -f "$backup/docs/architecture/$(basename "$doc_file")" ] && \
            cp -p "$backup/docs/architecture/$(basename "$doc_file")" "$doc_file"
        {
            echo 'STAGE_117F3_R1_STATUS=FAIL'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "PROJECT=$project"
            echo "REPORT=$report"
        } | tee "$summary"
        return 33
    fi

    {
        echo 'STAGE_117F3_R1_STATUS=PASS'
        echo 'IN_MEMORY_EXPANDED_ROTAMER_DOCUMENT_REPAIRED=true'
        echo 'TUPLE_TO_JSON_LIST_ADAPTER_READY=true'
        echo 'GLYCINE_EMPTY_SIDECHAIN_REJECTED_NORMALLY=true'
        echo 'BBDEP_DATA_UNCHANGED=true'
        echo 'PHYSICAL_THRESHOLDS_UNCHANGED=true'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'PACKING_ACTION_MASK_BEHAVIOR_UNCHANGED=true'
        echo 'EXPLORE02_RESUMED=false'
        echo 'GPU_REQUIRED=false'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
    } | tee "$summary"
}

main "$@"
exit $?
