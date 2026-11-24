#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
QUERYABLE="$PROJECT/cache/generation4_queryable_mcts_contexts/06205b99e897761b740ddd33160d049b696bc3346929bf69ab5cece02058ef6c.json"
MODULE="$PROJECT/src/foldbindrl/mcts/mixed_tier_tree_bridge.py"
RESULT="$TMP_ROOT/121R2R_mixed_tier_tree_bridge.json"
SUMMARY="$TMP_ROOT/121R2R_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2R_mixed_tier_tree_bridge.stderr"
LOG="$TMP_ROOT/121R2R_install_mixed_tier_tree_bridge_and_snapshot_smoke.log"
BACKUP="$TMP_ROOT/foldbindrl_stage121r2r_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2R_STATUS=FAIL"; echo "RC=$rc"; echo "REASON=$reason"; echo "MODEL_AND_CHECKPOINT_CHANGED=false"; echo "TRAINING_RESUMED=false"; echo "BACKUP=$BACKUP"; echo "LOG=$LOG"; } | tee "$SUMMARY"; exit "$rc"; }
for p in "$PYTHON" "$QUERYABLE"; do test -f "$p" || fail 147 "MISSING:$p"; done
test -f "$MODULE" && cp -a "$MODULE" "$BACKUP/" || true

cat >"$MODULE" <<'PY'
"""Generation-4 mixed-tier root/tree bridge.

This module only converts UNKNOWN_QUERYABLE context records into immutable
root/tree inputs. It does not fabricate rotamers, physical labels, tensors, or
terminal rewards. Actual actions remain conditional on an on-demand receipt.
"""
from __future__ import annotations
from dataclasses import dataclass
from typing import Any, Mapping
import hashlib, json

AA_ORDER = "ACDEFGHIKLMNPQRSTVWY"

def _sha(value: Any) -> str:
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode()).hexdigest()

@dataclass(frozen=True)
class MixedTierTreeInputs:
    task: Mapping[str, Any]
    root_record: Mapping[str, Any]
    context_record: Mapping[str, Any]
    geometry_designable_positions: tuple[int, ...]
    queryable_action_mask: tuple[tuple[bool, ...], ...]
    binding_fingerprint: str

def build_unknown_queryable_tree_inputs(record: Mapping[str, Any], *, mutation_budget: int) -> MixedTierTreeInputs:
    if mutation_budget < 1 or record.get("on_demand_packing_required") is not True:
        raise ValueError("queryable record or mutation budget is invalid")
    if record.get("unknown_action_is_negative") is not False or record.get("bounded_negative_is_hard_mask") is not False:
        raise ValueError("soft-negative semantics differ")
    sequence = str(record["initial_sequence"])
    context_id = str(record["context_id"])
    root_id = str(record["portfolio_root_id"])
    mask = tuple(tuple(bool(v) for v in row) for row in record["unknown_queryable_action_mask"])
    if len(mask) != len(sequence) or any(len(row) != len(AA_ORDER) for row in mask):
        raise ValueError("Lx20 queryable mask shape differs")
    positions = tuple(sorted({int(v) for v in record["geometry_designable_positions"]}))
    if not positions or any(v < 0 or v >= len(sequence) for v in positions):
        raise ValueError("geometry position inventory differs")
    if not any(mask[p][a] for p in positions for a in range(len(AA_ORDER))):
        raise ValueError("record contains no queryable action")
    initial_state = {"context_id": context_id, "sequence": sequence, "mutation_history": [],
                     "remaining_budget": int(mutation_budget), "viable_packing_fingerprints": [],
                     "rotamer_assignments": []}
    task = {"task_id": "generation4-queryable-" + root_id, "root_id": root_id,
            "context_id": context_id, "scaffold_id": str(record["scaffold_id"]),
            "pose_id": context_id, "initial_state": initial_state,
            "known_root_value_target": 0.0}
    root = {"root_id": root_id, "parent_sequence": sequence,
            "source_context_id": context_id, "initial_mcts_state": initial_state}
    context = {"context_id": context_id, "source_context_id": context_id,
               "packing_alternatives": [], "queryable_only": True}
    identity = _sha({"root_id": root_id, "context_id": context_id, "sequence": sequence,
                     "positions": positions, "mask": mask})
    return MixedTierTreeInputs(task, root, context, positions, mask, identity)
PY

"$PYTHON" -m py_compile "$MODULE" >>"$LOG" 2>"$STDERR" || fail 147 "SYNTAX_FAILED"

PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" "$PYTHON" - "$QUERYABLE" "$RESULT" >>"$LOG" 2>>"$STDERR" <<'PY'
import json,sys
from pathlib import Path
from foldbindrl.mcts.mixed_tier_tree_bridge import build_unknown_queryable_tree_inputs
from foldbindrl.mcts.queryable_context_runtime import QueryableContextRuntime, ResumableTreeSnapshotStore

source=json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
if source.get("contract") != "generation4-unknown-queryable-mcts-context-collection-v1" or len(source["records"]) != 502:
    raise RuntimeError("Tier B queryable collection differs")
values=[]
for record in source["records"][:22]:
    item=build_unknown_queryable_tree_inputs(record, mutation_budget=4)
    runtime=QueryableContextRuntime(record)
    if item.task["root_id"] != item.root_record["root_id"] or item.task["context_id"] != item.context_record["context_id"]:
        raise RuntimeError("root/tree immutable binding differs")
    allowed=sum(runtime.queryable(p,a) for p in range(len(record["initial_sequence"])) for a in range(20))
    if allowed != int(record["unknown_queryable_action_count"]):
        raise RuntimeError("queryable action inventory differs")
    values.append((item,allowed))
store=ResumableTreeSnapshotStore(Path("/tmp/a_x/121R2R_snapshot_smoke"))
first=values[0][0]
p0,s0=store.write(tree_id=first.binding_fingerprint,root_id=first.task["root_id"],context_id=first.task["context_id"],wave_index=0,root_visit_count=0,nodes=[],previous_snapshot_sha256=None)
p1,s1=store.write(tree_id=first.binding_fingerprint,root_id=first.task["root_id"],context_id=first.task["context_id"],wave_index=1,root_visit_count=1,nodes=[],previous_snapshot_sha256=s0)
restored=store.resume(p1,expected_tree_id=first.binding_fingerprint,expected_root_id=first.task["root_id"],minimum_wave_index=1)
if restored["wave_index"] != 1: raise RuntimeError("snapshot resume differs")
result={"status":"PASS","contract":"generation4-mixed-tier-tree-bridge-v1","tier_b_context_count":502,
        "first_rotation_context_count":len(values),"first_rotation_queryable_action_count":sum(v for _,v in values),
        "root_tree_binding_verified":True,"snapshot_roundtrip_verified":True,
        "physical_labels_fabricated":False,"model_features_fabricated":False,
        "production_puct_wired":False,"gpu_canary_executed":False,
        "next_stage":"121R2S_WIRE_MIXED_TIER_BRIDGE_INTO_PUCT_AND_RUN_GPU_CANARY"}
Path(sys.argv[2]).write_text(json.dumps(result,sort_keys=True)+"\n",encoding="utf-8")
print(json.dumps(result,sort_keys=True))
PY
RC=$?; test "$RC" -eq 0 || fail 147 "BRIDGE_OR_SNAPSHOT_SMOKE_FAILED"

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1])); lines=["STAGE_121R2R_STATUS=PASS","MIXED_TIER_TREE_BRIDGE_READY=true","TIER_B_CONTEXT_COUNT=502",f"FIRST_ROTATION_CONTEXT_COUNT={v['first_rotation_context_count']}",f"FIRST_ROTATION_QUERYABLE_ACTION_COUNT={v['first_rotation_queryable_action_count']}","ROOT_TREE_IMMUTABLE_BINDING_VERIFIED=true","QUERYABLE_ACTION_INVENTORY_VERIFIED=true","SNAPSHOT_ROUNDTRIP_VERIFIED=true","PHYSICAL_LABELS_FABRICATED=false","MODEL_FEATURES_FABRICATED=false","PRODUCTION_PUCT_WIRED=false","GPU_CANARY_EXECUTED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",f"MODULE={sys.argv[1].replace('/tmp/a_x/121R2R_mixed_tier_tree_bridge.json','/public/ldx/x_proj/FoldBindRL_next/src/foldbindrl/mcts/mixed_tier_tree_bridge.py')}",f"RESULT={sys.argv[1]}",f"NEXT_STAGE={v['next_stage']}"]
open(sys.argv[2],"w").write("\n".join(lines)+"\n"); print("\n".join(lines))
PY
cat "$SUMMARY"
