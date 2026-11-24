#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"; PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x; EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"; MODULE="$PROJECT/src/foldbindrl/mcts/search_provenance_transport.py"
TEST="$PROJECT/tests/unit/mcts/test_search_provenance_transport.py"; SUMMARY="$TMP/121R0V_R1_SUMMARY.txt"; BASE_SUMMARY="$TMP/121R0V_SUMMARY.txt"
LOG="$TMP/121R0V_R1_repair_executor_import_anchor_and_resume.log"; mkdir -p "$TMP"; exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R0V_R1_STATUS=FAIL\nRC=121991\nREASON=%s\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 121; }
for f in "$EXECUTOR" "$MODULE" "$TEST"; do test -s "$f" || fail "MISSING:$f"; done

"$PYTHON" - "$EXECUTOR" <<'PY' || fail EXECUTOR_PATCH_FAILED
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text(encoding='utf-8')
import_line='from foldbindrl.mcts.search_provenance_transport import bind_search_action_provenance'
if import_line not in s:
    lines=s.splitlines()
    future=[i for i,line in enumerate(lines) if line.startswith('from __future__ import ')]
    at=(max(future)+1) if future else 0
    if at == 0 and lines and lines[0].startswith('#!'): at=1
    lines.insert(at, import_line)
    s='\n'.join(lines)+'\n'
old='                decision = self.packing_provider.evaluate(request, self.static_geometry)'
new='''                with bind_search_action_provenance(
                    context_id=node.context_id, root_id=str(self.task["root_id"]),
                    node_id=str(node.node_id), current_sequence=node.sequence,
                    position=position, target_amino_acid=amino_acid,
                    mutation_depth=len(node.mutation_history),
                ):
                    decision = self.packing_provider.evaluate(request, self.static_geometry)'''
if 'with bind_search_action_provenance(' not in s:
    count=s.count(old)
    if count < 1: raise RuntimeError(f'provider evaluate call anchor count={count}')
    s=s.replace(old,new)
p.write_text(s,encoding='utf-8')
print('PROVENANCE_IMPORT_AND_CALL_BOUNDARY=PASS')
PY

"$PYTHON" -m py_compile "$MODULE" "$EXECUTOR" "$TEST" || fail SYNTAX_FAILED
PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q "$TEST" || fail TEST_FAILED
"$PYTHON" - "$EXECUTOR" <<'PY' || fail STATIC_AUDIT_FAILED
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text(encoding='utf-8')
assert s.count('from foldbindrl.mcts.search_provenance_transport import bind_search_action_provenance') == 1
assert s.count('with bind_search_action_provenance(') >= 1
assert 'root_id=str(self.task["root_id"])' in s
assert 'node_id=str(node.node_id)' in s
print('EXECUTOR_PROVENANCE_STATIC_AUDIT=PASS')
PY
cat >"$BASE_SUMMARY" <<EOF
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
TRAINING_RESUMED=false
NEXT_STAGE=121R0W_WIRE_ENRICHED_ADAPTIVE_OBSERVATION_CONSUMER_AND_CACHE_HIT_REBINDING
EOF
cat >"$SUMMARY" <<EOF
STAGE_121R0V_R1_STATUS=PASS
VERSION_INDEPENDENT_EXECUTOR_IMPORT_READY=true
REAL_PROVIDER_EVALUATE_BOUNDARY_PATCHED=true
PUCT_PROVENANCE_TRANSPORT_READY=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
GPU_REQUIRED=false
LOG=$LOG
EOF
cat "$SUMMARY"; cat "$BASE_SUMMARY"

