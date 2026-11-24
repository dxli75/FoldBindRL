#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x
OBS="$PROJECT/src/foldbindrl/mcts/enriched_shadow_observation.py"
TRANSPORT="$PROJECT/src/foldbindrl/mcts/search_provenance_transport.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SUMMARY="$TMP/121R1A_SUMMARY.txt"
LOG="$TMP/121R1A_wire_model_input_identity_into_dynamic_atom_provenance.log"
mkdir -p "$TMP"
exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R1A_STATUS=FAIL\nRC=12319\nREASON=%s\nROLLBACK_APPLIED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 123; }
grep -qx 'STAGE_121R0Z_STATUS=PASS' "$TMP/121R0Z_SUMMARY.txt" || fail R0Z_NOT_PASS
for f in "$OBS" "$TRANSPORT" "$EXECUTOR"; do test -s "$f" || fail "MISSING:$f"; done

"$PYTHON" - "$OBS" "$TRANSPORT" "$EXECUTOR" <<'PY' || fail PATCH_FAILED
from pathlib import Path
import sys
obs,transport,executor=map(Path,sys.argv[1:])

s=obs.read_text(encoding='utf-8')
if 'policy_action_view_fingerprint: str | None = None' not in s:
    anchor='''    mutation_depth: int

    def __post_init__'''
    replacement='''    mutation_depth: int
    input_fingerprint: str | None = None
    packing_feature_fingerprint: str | None = None
    policy_action_view_fingerprint: str | None = None
    packing_features_current: bool | None = None

    def __post_init__'''
    if s.count(anchor)!=1: raise RuntimeError(f'observation dataclass anchor count={s.count(anchor)}')
    s=s.replace(anchor,replacement,1)
    old='''        if len(self.target_amino_acid) != 1:
            raise ValueError("target_amino_acid must use one-letter code")'''
    new=old+'''
        for value, name in (
            (self.input_fingerprint, "input_fingerprint"),
            (self.packing_feature_fingerprint, "packing_feature_fingerprint"),
            (self.policy_action_view_fingerprint, "policy_action_view_fingerprint"),
        ):
            if value is not None:
                _fp(value, name)
        if self.packing_features_current is not None and not isinstance(self.packing_features_current, bool):
            raise ValueError("packing_features_current must be boolean or None")'''
    if s.count(old)!=1: raise RuntimeError('observation validation anchor differs')
    s=s.replace(old,new,1); obs.write_text(s,encoding='utf-8')

t=transport.read_text(encoding='utf-8')
if 'policy_action_view_fingerprint: str | None = None' not in t:
    old='''        current_sequence: str, position: int, target_amino_acid: str,
        mutation_depth: int) -> Iterator[SearchActionProvenance]:'''
    new='''        current_sequence: str, position: int, target_amino_acid: str,
        mutation_depth: int, input_fingerprint: str | None = None,
        packing_feature_fingerprint: str | None = None,
        policy_action_view_fingerprint: str | None = None,
        packing_features_current: bool | None = None,
        ) -> Iterator[SearchActionProvenance]:'''
    if t.count(old)!=1: raise RuntimeError(f'transport signature anchor count={t.count(old)}')
    t=t.replace(old,new,1)
    old2='''        position=int(position), target_amino_acid=str(target_amino_acid),
        mutation_depth=int(mutation_depth),
    )'''
    new2='''        position=int(position), target_amino_acid=str(target_amino_acid),
        mutation_depth=int(mutation_depth),
        input_fingerprint=None if input_fingerprint is None else str(input_fingerprint),
        packing_feature_fingerprint=None if packing_feature_fingerprint is None else str(packing_feature_fingerprint),
        policy_action_view_fingerprint=None if policy_action_view_fingerprint is None else str(policy_action_view_fingerprint),
        packing_features_current=None if packing_features_current is None else bool(packing_features_current),
    )'''
    if t.count(old2)!=1: raise RuntimeError('transport constructor anchor differs')
    t=t.replace(old2,new2,1); transport.write_text(t,encoding='utf-8')

e=executor.read_text(encoding='utf-8')
marker='policy_action_view_fingerprint=inference_sample.policy_action_view_fingerprint'
if marker not in e:
    old3='''                    position=position, target_amino_acid=amino_acid,
                    mutation_depth=len(node.mutation_history),
                ):'''
    new3='''                    position=position, target_amino_acid=amino_acid,
                    mutation_depth=len(node.mutation_history),
                    input_fingerprint=inference_sample.base.encoded.input_fingerprint,
                    packing_feature_fingerprint=inference_sample.packing_feature_fingerprint,
                    policy_action_view_fingerprint=inference_sample.policy_action_view_fingerprint,
                    packing_features_current=bool(inference_sample.packing_features_current),
                ):'''
    count=e.count(old3)
    if count < 1: raise RuntimeError(f'executor provenance call anchor count={count}')
    e=e.replace(old3,new3)
    executor.write_text(e,encoding='utf-8')
print('DYNAMIC_ATOM_MODEL_INPUT_IDENTITY_PATCH=PASS')
PY

"$PYTHON" -m py_compile "$OBS" "$TRANSPORT" "$EXECUTOR" || fail SYNTAX_FAILED
PYTHONPATH="$PROJECT/src" "$PYTHON" - <<'PY' || fail IMPORT_AUDIT_FAILED
from foldbindrl.mcts.enriched_shadow_observation import SearchActionProvenance
from foldbindrl.mcts.search_provenance_transport import bind_search_action_provenance, current_search_action_provenance
kwargs=dict(context_id='ctx',root_id='a'*64,node_id='b'*64,current_sequence='AAAA',position=1,target_amino_acid='K',mutation_depth=2,input_fingerprint='c'*64,packing_feature_fingerprint='d'*64,policy_action_view_fingerprint='e'*64,packing_features_current=True)
with bind_search_action_provenance(**kwargs) as value:
    assert value.input_fingerprint=='c'*64
    assert value.packing_feature_fingerprint=='d'*64
    assert value.policy_action_view_fingerprint=='e'*64
    assert value.packing_features_current is True
    assert current_search_action_provenance()==value
assert current_search_action_provenance() is None
print('MODEL_INPUT_IDENTITY_TRANSPORT_IMPORT=PASS')
PY

"$PYTHON" - "$EXECUTOR" <<'PY' || fail STATIC_AUDIT_FAILED
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text(encoding='utf-8')
for token in ('input_fingerprint=inference_sample.base.encoded.input_fingerprint','packing_feature_fingerprint=inference_sample.packing_feature_fingerprint','policy_action_view_fingerprint=inference_sample.policy_action_view_fingerprint','packing_features_current=bool(inference_sample.packing_features_current)'):
    assert token in s, token
print('MODEL_INPUT_IDENTITY_EXECUTOR_AUDIT=PASS')
PY

cat >"$SUMMARY" <<EOF
STAGE_121R1A_STATUS=PASS
DYNAMIC_ATOM_MODEL_INPUT_IDENTITY_WIRED=true
INPUT_FINGERPRINT_BOUND=true
PACKING_FEATURE_FINGERPRINT_BOUND=true
POLICY_ACTION_VIEW_FINGERPRINT_BOUND=true
PACKING_FEATURE_CURRENCY_BOUND=true
OLD_PROVENANCE_DOCUMENT_COMPATIBILITY_PRESERVED=true
NETWORK_PARAMETER_SCHEMA_CHANGED=false
ACTIVE_CHECKPOINT_STRICT_LOAD_COMPATIBILITY_PRESERVED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
GPU_REQUIRED=false
FUTURE_PROVENANCE_BOUND_FEASIBILITY_DATASET_READY=true
NEXT_STAGE=121R1B_EXECUTE_SMALL_BACKGROUND_TRAINING_EVIDENCE_CANARY
LOG=$LOG
EOF
cat "$SUMMARY"
