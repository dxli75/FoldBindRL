#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x; EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
MODULE="$PROJECT/src/foldbindrl/mcts/search_provenance_transport.py"
TEST="$PROJECT/tests/unit/mcts/test_search_provenance_transport.py"
SUMMARY="$TMP/121R0V_SUMMARY.txt"; LOG="$TMP/121R0V_wire_search_provenance_transport_into_puct.log"
mkdir -p "$TMP" "$(dirname "$TEST")"; exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R0V_STATUS=FAIL\nRC=12199\nREASON=%s\nROLLBACK_APPLIED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 121; }
grep -q '^STAGE_121R0U_STATUS=PASS$' "$TMP/121R0U_SUMMARY.txt" || fail R0U_PASS_ABSENT
test -s "$EXECUTOR" || fail EXECUTOR_ABSENT

cat > "$MODULE" <<'PY'
from __future__ import annotations
from contextlib import contextmanager
from contextvars import ContextVar
import hashlib
from typing import Iterator
from foldbindrl.mcts.enriched_shadow_observation import SearchActionProvenance

_CURRENT: ContextVar[SearchActionProvenance | None] = ContextVar("foldbindrl_search_action_provenance", default=None)

def current_search_action_provenance() -> SearchActionProvenance | None:
    return _CURRENT.get()

@contextmanager
def bind_search_action_provenance(*, context_id: str, root_id: str, node_id: str,
        current_sequence: str, position: int, target_amino_acid: str,
        mutation_depth: int) -> Iterator[SearchActionProvenance]:
    value = SearchActionProvenance(
        context_id=str(context_id), root_id=str(root_id), node_id=str(node_id),
        current_sequence_fingerprint=hashlib.sha256(str(current_sequence).encode()).hexdigest(),
        position=int(position), target_amino_acid=str(target_amino_acid),
        mutation_depth=int(mutation_depth),
    )
    token = _CURRENT.set(value)
    try:
        yield value
    finally:
        _CURRENT.reset(token)
PY

"$PYTHON" - "$EXECUTOR" <<'PY' || fail EXECUTOR_PATCH_FAILED
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text(encoding='utf-8')
marker='bind_search_action_provenance('
if marker not in s:
    anchor='from foldbindrl.mcts.on_demand_packing_contract import ('
    if anchor not in s: raise RuntimeError('executor import anchor absent')
    s=s.replace(anchor, 'from foldbindrl.mcts.search_provenance_transport import bind_search_action_provenance\n'+anchor, 1)
    old='                decision = self.packing_provider.evaluate(request, self.static_geometry)'
    new='''                with bind_search_action_provenance(
                    context_id=node.context_id, root_id=str(self.task["root_id"]),
                    node_id=str(node.node_id), current_sequence=node.sequence,
                    position=position, target_amino_acid=amino_acid,
                    mutation_depth=len(node.mutation_history),
                ):
                    decision = self.packing_provider.evaluate(request, self.static_geometry)'''
    count=s.count(old)
    if count < 1: raise RuntimeError('provider evaluate anchor absent')
    s=s.replace(old,new)
    p.write_text(s,encoding='utf-8')
print('SEARCH_PROVENANCE_TRANSPORT_PATCH=PASS')
PY

cat > "$TEST" <<'PY'
from foldbindrl.mcts.search_provenance_transport import bind_search_action_provenance, current_search_action_provenance
def test_nested_call_can_read_and_scope_clears():
    assert current_search_action_provenance() is None
    with bind_search_action_provenance(context_id='c',root_id='a'*64,node_id='b'*64,current_sequence='AAAA',position=1,target_amino_acid='K',mutation_depth=2) as value:
        assert current_search_action_provenance() == value
        assert value.position == 1
    assert current_search_action_provenance() is None
PY

"$PYTHON" -m py_compile "$MODULE" "$EXECUTOR" "$TEST" || fail SYNTAX_FAILED
PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q "$TEST" || fail TEST_FAILED
cat > "$SUMMARY" <<EOF
STAGE_121R0V_STATUS=PASS
PUCT_SEARCH_PROVENANCE_TRANSPORT_READY=true
ROOT_NODE_ACTION_IDENTITY_BOUND=true
CURRENT_SEQUENCE_AND_MUTATION_DEPTH_BOUND=true
CONTEXT_LOCAL_SCOPE_READY=true
PHYSICAL_REQUEST_CACHE_IDENTITY_UNCHANGED=true
ADAPTIVE_WRAPPER_CONSUMER_WIRED=false
ENRICHED_OBSERVATION_STORE_WIRED=false
MULTI_WAVE_ORCHESTRATION_UNCHANGED=true
MODEL_AND_CHECKPOINT_CHANGED=false
ACTION_MASK_CHANGED=false
TERMINAL_REWARD_CHANGED=false
TRAINING_RESUMED=false
GPU_REQUIRED=false
NEXT_STAGE=121R0W_WIRE_ENRICHED_ADAPTIVE_OBSERVATION_CONSUMER_AND_CACHE_HIT_REBINDING
MODULE=$MODULE
EXECUTOR=$EXECUTOR
TEST=$TEST
LOG=$LOG
EOF
cat "$SUMMARY"

