#!/usr/bin/env bash
# FoldBindRL_next Stage 9B repair: reject unknown TargetDesignSpec keys instead of silently using defaults.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_9b"
    local log_file="${log_root}/33_repair_target_design_spec_strict_keys.log"
    local target="$project/src/foldbindrl/input/target_design_spec.py"
    local backup="${log_root}/target_design_spec.py.before_strict_keys"
    local payload="${log_root}/payload.$$"
    local conflict_count=0 install_rc=0 patch_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -f "$target" ] || [ ! -f "$project/src/foldbindrl/input/receptor_preparation.py" ]; then
        printf 'STAGE_9B_STATUS=FAIL\nRC=231\nREASON=STAGE_9A_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 231
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9B_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 255
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/input" "$payload/tests/unit/input" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || {
        printf 'STAGE_9B_STATUS=FAIL\nRC=232\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$log_file"
        return 232
    }

    cat >"$payload/src/foldbindrl/input/target_design_spec_strict_contract.py" <<'PY'
"""Installed marker and public contract for strict TargetDesignSpec key validation."""

STRICT_TARGET_DESIGN_SPEC_KEYS_VERSION = "strict-target-design-spec-keys-v1"

ROOT_KEYS = frozenset({
    "spec_version", "target", "binding_site", "scaffold_search",
    "pose_search", "interaction", "selection",
})
PY

    cat >"$payload/tests/unit/input/test_target_design_spec_strict_keys.py" <<'PY'
from pathlib import Path

import pytest
import yaml

from foldbindrl.input.target_design_spec import TargetDesignSpecError, TargetDesignSpecLoader


def _base(structure: Path) -> dict:
    return {
        "spec_version": "1.0.0",
        "target": {"target_id": "fixture", "source_structure": str(structure)},
        "binding_site": {
            "mode": "explicit_residues", "receptor_chain": "A",
            "residues": ["1", "2", "3"],
        },
    }


def test_unknown_root_key_is_rejected_instead_of_silently_defaulted(tmp_path: Path) -> None:
    structure = tmp_path / "target.pdb"
    structure.write_text("END\n", encoding="ascii")
    document = _base(structure)
    document["YAMLximum_per_structural_cluster"] = 2
    source = tmp_path / "bad.yaml"
    source.write_text(yaml.safe_dump(document), encoding="utf-8")
    with pytest.raises(TargetDesignSpecError, match="unknown keys"):
        TargetDesignSpecLoader().load(source, project_root=tmp_path)


def test_unknown_nested_selection_key_is_rejected(tmp_path: Path) -> None:
    structure = tmp_path / "target.pdb"
    structure.write_text("END\n", encoding="ascii")
    document = _base(structure)
    document["selection"] = {"output_context_count": 32, "maximun_sequence_identity": 0.9}
    source = tmp_path / "bad_nested.yaml"
    source.write_text(yaml.safe_dump(document), encoding="utf-8")
    with pytest.raises(TargetDesignSpecError, match="selection contains unknown keys"):
        TargetDesignSpecLoader().load(source, project_root=tmp_path)


def test_declared_keys_remain_valid(tmp_path: Path) -> None:
    structure = tmp_path / "target.pdb"
    structure.write_text("END\n", encoding="ascii")
    document = _base(structure)
    document["selection"] = {
        "output_context_count": 32,
        "maximum_sequence_identity": 0.9,
        "maximum_per_structural_cluster": 2,
    }
    source = tmp_path / "good.yaml"
    source.write_text(yaml.safe_dump(document), encoding="utf-8")
    loaded = TargetDesignSpecLoader().load(source, project_root=tmp_path)
    assert loaded.selection.maximum_per_structural_cluster == 2
PY

    cat >"$payload/docs/architecture/target_design_spec_strict_keys_repair.md" <<'MD'
# TargetDesignSpec Strict-Key Repair

Stage 9A originally accepted unknown YAML keys because optional sections used defaults. A misspelled field could therefore
appear to work while the requested value was ignored. Stage 9B makes every mapping closed: root, target, binding-site,
scaffold-search, pose-search, interaction, and selection keys must belong to their versioned schemas.

This is a fail-closed configuration boundary. A spelling mistake now returns `TargetDesignSpecError` before structure
preparation or cache publication. Existing correctly spelled Stage 9A documents retain the same semantic fingerprint.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9B_STATUS=FAIL\nRC=233\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 233
    fi

    cp "$target" "$backup" >>"$log_file" 2>&1 || {
        printf 'STAGE_9B_STATUS=FAIL\nRC=234\nREASON=BACKUP_FAILED\nLOG=%s\n' "$log_file"
        return 234
    }
    TARGET_SPEC_SOURCE="$target" "$python_bin" - <<'PY' >>"$log_file" 2>&1 || patch_rc=$?
from __future__ import annotations

import ast
import os
from pathlib import Path

path = Path(os.environ["TARGET_SPEC_SOURCE"])
source = path.read_text(encoding="utf-8")
marker = "_STRICT_TARGET_DESIGN_SPEC_KEYS_V1 = True"
if marker in source:
    ast.parse(source)
    raise SystemExit(0)

replacements = [
    (
        '''def _mapping(value: Any, name: str) -> Mapping[str, Any]:
    if not isinstance(value, Mapping):
        raise TargetDesignSpecError(f"{name} must be a mapping")
    return value


def _tuple_strings''',
        '''_STRICT_TARGET_DESIGN_SPEC_KEYS_V1 = True


def _mapping(value: Any, name: str) -> Mapping[str, Any]:
    if not isinstance(value, Mapping):
        raise TargetDesignSpecError(f"{name} must be a mapping")
    return value


def _require_keys(value: Mapping[str, Any], allowed: frozenset[str], name: str) -> None:
    unknown = sorted(set(value) - allowed)
    if unknown:
        raise TargetDesignSpecError(f"{name} contains unknown keys: {unknown}")


def _tuple_strings''',
    ),
    (
        '''        document = _mapping(document, "target design spec")
        version = str(document.get("spec_version", "")).strip()''',
        '''        document = _mapping(document, "target design spec")
        _require_keys(document, frozenset({
            "spec_version", "target", "binding_site", "scaffold_search",
            "pose_search", "interaction", "selection",
        }), "target design spec")
        version = str(document.get("spec_version", "")).strip()''',
    ),
    (
        '''        target = _mapping(document.get("target"), "target")
        target_id = str(target.get("target_id", "")).strip().lower()''',
        '''        target = _mapping(document.get("target"), "target")
        _require_keys(target, frozenset({"target_id", "source_structure"}), "target")
        target_id = str(target.get("target_id", "")).strip().lower()''',
    ),
    (
        '''        site = _mapping(document.get("binding_site"), "binding_site")
        try:''',
        '''        site = _mapping(document.get("binding_site"), "binding_site")
        _require_keys(site, frozenset({
            "mode", "receptor_chain", "residues", "partner_chains",
            "contact_cutoff", "center", "radius",
        }), "binding_site")
        try:''',
    ),
    (
        '''        scaffold_doc = _mapping(document.get("scaffold_search", {}), "scaffold_search")
        scaffold = ScaffoldSearchSpec(''',
        '''        scaffold_doc = _mapping(document.get("scaffold_search", {}), "scaffold_search")
        _require_keys(scaffold_doc, frozenset({
            "topology", "minimum_length", "maximum_length", "prefilter_limit",
        }), "scaffold_search")
        scaffold = ScaffoldSearchSpec(''',
    ),
    (
        '''        pose_doc = _mapping(document.get("pose_search", {}), "pose_search")
        pose = PoseSearchSpec(''',
        '''        pose_doc = _mapping(document.get("pose_search", {}), "pose_search")
        _require_keys(pose_doc, frozenset({
            "separation_minimum", "separation_maximum", "coarse_pose_limit", "refine_pose_limit",
        }), "pose_search")
        pose = PoseSearchSpec(''',
    ),
    (
        '''        selection_doc = _mapping(document.get("selection", {}), "selection")
        selection = SelectionSpec(''',
        '''        selection_doc = _mapping(document.get("selection", {}), "selection")
        _require_keys(selection_doc, frozenset({
            "output_context_count", "maximum_sequence_identity", "maximum_per_structural_cluster",
        }), "selection")
        selection = SelectionSpec(''',
    ),
    (
        '''        interaction = _mapping(document.get("interaction", {}), "interaction")
        unsigned = {''',
        '''        interaction = _mapping(document.get("interaction", {}), "interaction")
        _require_keys(interaction, frozenset({
            "target_rotamers_required", "directional_hydrogen_bonds_required",
        }), "interaction")
        unsigned = {''',
    ),
]

for old, new in replacements:
    count = source.count(old)
    if count != 1:
        raise RuntimeError(f"strict-key repair anchor count is {count}, expected 1: {old[:60]!r}")
    source = source.replace(old, new, 1)
ast.parse(source)
temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
temporary.write_text(source, encoding="utf-8")
os.replace(temporary, path)
PY
    if [ "$patch_rc" -ne 0 ]; then
        printf 'STAGE_9B_STATUS=FAIL\nRC=235\nPATCH_RC=%s\nREASON=STRICT_KEY_PATCH_FAILED\nLOG=%s\n' \
            "$patch_rc" "$log_file"
        return 235
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        cp "$backup" "$target" >>"$log_file" 2>&1 || true
        printf 'STAGE_9B_STATUS=FAIL\nRC=236\nREASON=INSTALL_FAILED_SOURCE_ROLLED_BACK\nLOG=%s\n' "$log_file"
        return 236
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        cp "$backup" "$target" >>"$log_file" 2>&1 || true
        printf 'STAGE_9B_STATUS=FAIL\nRC=237\nTEST_RC=%s\nREASON=STRICT_KEY_OR_REGRESSION_TESTS_FAILED_SOURCE_ROLLED_BACK\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 237
    fi
    printf 'STAGE_9B_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nTARGET_DESIGN_SPEC_STRICT_KEYS_READY=true\nUNKNOWN_ROOT_KEYS_REJECTED=true\nUNKNOWN_NESTED_KEYS_REJECTED=true\nSILENT_DEFAULT_ON_TYPO_PREVENTED=true\nHHH_INDEX_DEFERRED_TO_STAGE_9C=true\nTEST_RC=0\nBACKUP=%s\nLOG=%s\n' \
        "$project" "$python_bin" "$backup" "$log_file"
}

main "$@"
