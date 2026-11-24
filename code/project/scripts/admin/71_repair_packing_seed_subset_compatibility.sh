#!/usr/bin/env bash
# FoldBindRL_next Stage 10T-R1: accept sequence-compatible subset/superset packing support.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/71_repair_packing_seed_subset_compatibility.log"
    local source="$project/src/foldbindrl/seed/packing_bound.py"
    local test_file="$project/tests/unit/seed/test_packing_bound_seed_subset_compatibility.py"
    local backup="${log_root}/packing_bound.py.before_stage10t_r1.$$"
    local patch_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10T_R1_STATUS=FAIL\nRC=711\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 711
    fi
    if [ ! -x "$python_bin" ] || [ ! -f "$source" ]; then
        printf 'STAGE_10T_R1_STATUS=FAIL\nRC=712\nREASON=PYTHON_OR_STAGE_10T_SOURCE_MISSING\nLOG=%s\n' "$log_file"
        return 712
    fi
    cp "$source" "$backup" >>"$log_file" 2>&1 || {
        printf 'STAGE_10T_R1_STATUS=FAIL\nRC=713\nREASON=BACKUP_FAILED\nLOG=%s\n' "$log_file"
        return 713
    }

    "$python_bin" - "$source" >>"$log_file" 2>&1 <<'PY' || patch_rc=$?
from pathlib import Path
import os
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
old = '''            for sequence in ranked_sequences:
                supporting = grouped[sequence]
                compatible = compatible_packing_fingerprints(context, sequence)
                expected = tuple(sorted(
                    str(value["packing_fingerprint"]) for value in supporting
                ))
                if compatible != expected:
                    raise PackingBoundSeedError(
                        "sequence-compatible packing inventory differs from assignment grouping"
                    )
'''
new = '''            for sequence in ranked_sequences:
                generated_supporting = grouped[sequence]
                compatible = compatible_packing_fingerprints(context, sequence)
                if not compatible:
                    raise PackingBoundSeedError(
                        "packing-derived sequence is unsupported by every complete packing"
                    )
                compatible_set = set(compatible)
                generated_fingerprints = {
                    str(value["packing_fingerprint"]) for value in generated_supporting
                }
                if not generated_fingerprints.issubset(compatible_set):
                    raise PackingBoundSeedError(
                        "sequence lost one or more generating packing alternatives"
                    )
                supporting = [
                    value for value in alternatives
                    if str(value["packing_fingerprint"]) in compatible_set
                ]
'''
if old in text:
    if text.count(old) != 1:
        raise SystemExit("installed Stage 10T source contains duplicate patch targets")
    updated = text.replace(old, new)
elif new in text:
    updated = text
else:
    raise SystemExit("installed Stage 10T source is not recognized")
temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
temporary.write_text(updated, encoding="utf-8")
os.replace(temporary, path)
PY
    if [ "$patch_rc" -ne 0 ]; then
        printf 'STAGE_10T_R1_STATUS=FAIL\nRC=714\nPATCH_RC=%s\nREASON=INSTALLED_STAGE_10T_SOURCE_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup" "$log_file"
        return 714
    fi

    mkdir -p "$(dirname "$test_file")" >>"$log_file" 2>&1 || return 715
    if [ -f "$test_file" ]; then
        if ! grep -q 'test_three_position_sequence_can_also_use_two_position_subset_packing' "$test_file"; then
            printf 'STAGE_10T_R1_STATUS=FAIL\nRC=715\nREASON=EXISTING_REPAIR_TEST_CONFLICT\nBACKUP=%s\nLOG=%s\n' \
                "$backup" "$log_file"
            return 715
        fi
    else
        cat >"$test_file" <<'PY'
from foldbindrl.seed.packing_bound import PackingBoundSeedRootBuilder


def test_three_position_sequence_can_also_use_two_position_subset_packing():
    verified = {
        "contract": "rotamer-verified-mcts-context-collection-v1",
        "target_id": "T",
        "collection_fingerprint": "f" * 64,
        "eligibility": {
            "production_rotamer_feasibility_ready": True,
            "mcts_static_context_ready": True,
        },
        "contexts": [{
            "context_id": "v", "source_context_id": "s",
            "scaffold_static_id": "static", "scaffold_id": "scaffold",
            "pose_id": "pose", "packing_rank": 1,
            "sequence_length": 4, "parent_sequence": "AAAA",
            "packing_alternatives": [
                {
                    "packing_fingerprint": "two-position", "packing_score": 1.0,
                    "packed_position_count": 2,
                    "assignments": [
                        {"residue_index_zero_based": 0, "amino_acid": "K"},
                        {"residue_index_zero_based": 1, "amino_acid": "E"},
                    ],
                },
                {
                    "packing_fingerprint": "three-position", "packing_score": 2.0,
                    "packed_position_count": 3,
                    "assignments": [
                        {"residue_index_zero_based": 0, "amino_acid": "K"},
                        {"residue_index_zero_based": 1, "amino_acid": "E"},
                        {"residue_index_zero_based": 2, "amino_acid": "R"},
                    ],
                },
            ],
        }],
    }
    result = PackingBoundSeedRootBuilder().build(
        verified_contexts=verified, verified_context_sha256="a" * 64,
    )
    root = next(value for value in result["roots"] if value["sequence"] == "KERA")
    assert root["compatible_packing_count"] == 2
    assert set(root["compatible_packing_fingerprints"]) == {
        "two-position", "three-position",
    }
PY
    fi

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" \
        "$project/tests/unit/input" "$project/tests/unit/scaffold_library" \
        "$project/tests/unit/topology" "$project/tests/unit/interaction_field" \
        "$project/tests/unit/pose" "$project/tests/unit/prior" \
        "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" \
        "$project/tests/unit/terminal" "$project/tests/unit/workers" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10T_R1_STATUS=FAIL\nRC=716\nTEST_RC=%s\nREASON=PACKING_SUBSET_COMPATIBILITY_OR_REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$test_rc" "$backup" "$log_file"
        return 716
    fi
    printf 'STAGE_10T_R1_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nPACKING_SUBSET_COMPATIBILITY_REPAIRED=true\nGENERATING_PACKINGS_PRESERVED=true\nADDITIONAL_SEQUENCE_COMPATIBLE_PACKINGS_ACCEPTED=true\nTHREE_POSITION_SEED_CAN_USE_TWO_POSITION_SUBPACKING=true\nREAL_PACKING_SEED_REBUILD_REQUIRED=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nBACKUP=%s\nLOG=%s\n' \
        "$project" "$python_bin" "$backup" "$log_file"
}

main "$@"
