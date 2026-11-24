#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"; PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x; TEST="$PROJECT/tests/unit/mcts/test_search_provenance_transport.py"
R1="$PROJECT/scripts/admin/121R0V_R1_repair_executor_import_anchor_and_resume.sh"
SUMMARY="$TMP/121R0V_R2_SUMMARY.txt"; LOG="$TMP/121R0V_R2_restore_missing_test_and_resume.log"
mkdir -p "$TMP" "$(dirname "$TEST")"; exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R0V_R2_STATUS=FAIL\nRC=121992\nREASON=%s\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 121; }
test -s "$R1" || fail R1_ADMIN_SCRIPT_ABSENT
test -s "$PROJECT/src/foldbindrl/mcts/search_provenance_transport.py" || fail PROVENANCE_MODULE_ABSENT

cat > "$TEST" <<'PY'
from foldbindrl.mcts.search_provenance_transport import (
    bind_search_action_provenance, current_search_action_provenance,
)

def test_nested_provider_call_can_read_provenance_and_scope_clears():
    assert current_search_action_provenance() is None
    with bind_search_action_provenance(
        context_id="ctx", root_id="a" * 64, node_id="b" * 64,
        current_sequence="AAAA", position=1, target_amino_acid="K",
        mutation_depth=2,
    ) as value:
        assert current_search_action_provenance() == value
        assert value.context_id == "ctx"
        assert value.position == 1
        assert value.target_amino_acid == "K"
        assert value.mutation_depth == 2
    assert current_search_action_provenance() is None
PY

"$PYTHON" -m py_compile "$TEST" || fail RESTORED_TEST_SYNTAX_FAILED
PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$R1"
R1_RC=$?
test "$R1_RC" -eq 0 || fail "RESUMED_R1_FAILED:$R1_RC"
grep -q '^STAGE_121R0V_STATUS=PASS$' "$TMP/121R0V_SUMMARY.txt" || fail R0V_PASS_NOT_EMITTED
cat > "$SUMMARY" <<EOF
STAGE_121R0V_R2_STATUS=PASS
MISSING_PROVENANCE_TEST_RESTORED=true
R0V_R1_RESUMED=true
PUCT_PROVENANCE_TRANSPORT_READY=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
GPU_REQUIRED=false
NEXT_STAGE=121R0W_WIRE_ENRICHED_ADAPTIVE_OBSERVATION_CONSUMER_AND_CACHE_HIT_REBINDING
TEST=$TEST
LOG=$LOG
EOF
cat "$SUMMARY"; cat "$TMP/121R0V_R1_SUMMARY.txt"; cat "$TMP/121R0V_SUMMARY.txt"

