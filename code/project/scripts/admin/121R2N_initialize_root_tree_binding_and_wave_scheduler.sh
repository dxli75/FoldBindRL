#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
PORTFOLIO="$PROJECT/cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json"
MODULE="$PROJECT/src/foldbindrl/mcts/tiered_root_wave_scheduler.py"
RESULT="$TMP_ROOT/121R2N_root_tree_binding_and_wave_scheduler.json"
SUMMARY="$TMP_ROOT/121R2N_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2N_root_tree_binding_and_wave_scheduler.stderr"
LOG="$TMP_ROOT/121R2N_initialize_root_tree_binding_and_wave_scheduler.log"

mkdir -p "$TMP_ROOT" "$(dirname "$MODULE")"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2N_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -f "$PYTHON" || fail 140 "PYTHON_MISSING"
test -f "$PORTFOLIO" || fail 140 "ROOT_PORTFOLIO_MISSING"

cat >"$MODULE" <<'PY'
"""Immutable Root-to-Tree binding and cross-wave portfolio scheduling.

A tree never changes root. Rotation means suspending/resuming tree snapshots and
introducing a new tree for a different root into an interleaved wave.
"""
from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from typing import Any, Iterable, Mapping

CONTRACT = "generation4-root-tree-wave-scheduler-v1"


def _fingerprint(value: Any) -> str:
    payload = json.dumps(value, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(payload).hexdigest()


def tree_id_for(root_id: str, generation: int) -> str:
    return _fingerprint({"contract": CONTRACT, "root_id": str(root_id), "generation": int(generation)})


@dataclass(frozen=True)
class TreeBinding:
    tree_id: str
    root_id: str
    source_context_id: str
    root_tier: str


def bindings(portfolio: Mapping[str, Any]) -> list[TreeBinding]:
    generation = int(portfolio["generation"])
    values = []
    for root in portfolio["roots"]:
        values.append(TreeBinding(
            tree_id=tree_id_for(str(root["root_id"]), generation),
            root_id=str(root["root_id"]),
            source_context_id=str(root["source_context_id"]),
            root_tier=str(root["root_tier"]),
        ))
    if len({x.tree_id for x in values}) != len(values):
        raise ValueError("tree identity collision")
    return values


def schedule_wave(
    portfolio: Mapping[str, Any], *, wave_index: int,
    tier_b_batch_size: int = 22,
) -> dict[str, Any]:
    if wave_index < 0 or tier_b_batch_size < 1:
        raise ValueError("invalid scheduler bounds")
    root_by_id = {str(x["root_id"]): x for x in portfolio["roots"]}
    all_bindings = bindings(portfolio)
    primary = [x for x in all_bindings if x.root_tier == "TIER_A_VERIFIED_PRIMARY"]
    rotating = [x for x in all_bindings if x.root_tier == "TIER_B_UNVERIFIED_QUERYABLE"]
    start = (wave_index * tier_b_batch_size) % len(rotating)
    selected = [rotating[(start + offset) % len(rotating)] for offset in range(min(tier_b_batch_size, len(rotating)))]
    active = primary + selected
    tasks=[]
    for binding in active:
        root=root_by_id[binding.root_id]
        budget=12 if binding.root_tier == "TIER_A_VERIFIED_PRIMARY" else 4
        tasks.append({
            "tree_id":binding.tree_id,
            "root_id":binding.root_id,
            "source_context_id":binding.source_context_id,
            "root_tier":binding.root_tier,
            "wave_index":wave_index,
            "additional_simulation_budget":budget,
            "resume_existing_tree_if_snapshot_present":True,
            "create_fresh_tree_only_if_snapshot_absent":True,
            "expected_snapshot_root_id":binding.root_id,
            "expected_previous_wave_index":wave_index-1 if wave_index else None,
            "initial_sequence":root["initial_sequence"],
        })
    return {
        "contract":CONTRACT,
        "wave_index":wave_index,
        "active_tree_count":len(tasks),
        "additional_simulation_budget":sum(x["additional_simulation_budget"] for x in tasks),
        "tasks":tasks,
        "root_change_within_existing_tree_forbidden":True,
        "tree_snapshot_required_after_wave":True,
        "coverage_ledger_update_required":True,
    }


def validate_resume(previous: Mapping[str, Any], current: Mapping[str, Any]) -> None:
    previous_binding={str(x["tree_id"]):str(x["root_id"]) for x in previous["tasks"]}
    for task in current["tasks"]:
        tree_id=str(task["tree_id"]); root_id=str(task["root_id"])
        if tree_id in previous_binding and previous_binding[tree_id] != root_id:
            raise ValueError("existing tree attempted to change root")
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PORTFOLIO" "$RESULT" \
  >"$LOG" 2>"$STDERR" <<'PY'
import json,sys
from pathlib import Path
from foldbindrl.mcts.tiered_root_wave_scheduler import bindings,schedule_wave,validate_resume

portfolio=json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
all_bindings=bindings(portfolio)
wave0=schedule_wave(portfolio,wave_index=0)
wave1=schedule_wave(portfolio,wave_index=1)
validate_resume(wave0,wave1)

def ids(wave,tier):
    return {x["root_id"] for x in wave["tasks"] if x["root_tier"]==tier}

a0=ids(wave0,"TIER_A_VERIFIED_PRIMARY"); a1=ids(wave1,"TIER_A_VERIFIED_PRIMARY")
b0=ids(wave0,"TIER_B_UNVERIFIED_QUERYABLE"); b1=ids(wave1,"TIER_B_UNVERIFIED_QUERYABLE")
if a0 != a1 or len(a0) != 10: raise RuntimeError("Tier A continuity differs")
if b0 & b1: raise RuntimeError("first two Tier B rotation batches overlap")
if len(all_bindings) != 512: raise RuntimeError("tree binding inventory differs")
if len({x.tree_id for x in all_bindings}) != 512: raise RuntimeError("tree id inventory differs")
for wave in (wave0,wave1):
    for task in wave["tasks"]:
        if task["root_id"] != task["expected_snapshot_root_id"]:
            raise RuntimeError("snapshot root invariant differs")

result={
    "status":"PASS","total_root_count":512,"total_tree_binding_count":512,
    "root_tree_binding_is_immutable":True,"one_root_has_one_independent_tree":True,
    "wave_is_interleaved_multi_tree_batch":True,"wave0_active_tree_count":wave0["active_tree_count"],
    "wave1_active_tree_count":wave1["active_tree_count"],"persistent_primary_tree_count":len(a0),
    "wave0_tier_b_tree_count":len(b0),"wave1_new_tier_b_tree_count":len(b1),
    "tree_snapshot_required_after_each_wave":True,"tree_resume_preserves_root":True,
    "production_puct_wired":False,"real_gpu_canary_executed":False,
    "next_stage":"121R2O_WIRE_SCHEDULER_INTO_RESUMABLE_INTERLEAVED_PUCT_AND_RUN_GPU_CANARY",
}
Path(sys.argv[2]).write_text(json.dumps(result,sort_keys=True)+"\n",encoding="utf-8")
print(json.dumps(result,sort_keys=True))
PY
RC=$?
test "$RC" -eq 0 || fail 140 "ROOT_TREE_SCHEDULER_CANARY_FAILED"

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))
lines=["STAGE_121R2N_STATUS=PASS","ROOT_TREE_IMMUTABLE_BINDING_READY=true",
"ONE_ROOT_HAS_ONE_INDEPENDENT_TREE=true","WAVE_IS_INTERLEAVED_MULTI_TREE_BATCH=true",
f"TOTAL_ROOT_COUNT={v['total_root_count']}",f"TOTAL_TREE_BINDING_COUNT={v['total_tree_binding_count']}",
f"WAVE0_ACTIVE_TREE_COUNT={v['wave0_active_tree_count']}",f"WAVE1_ACTIVE_TREE_COUNT={v['wave1_active_tree_count']}",
f"PERSISTENT_PRIMARY_TREE_COUNT={v['persistent_primary_tree_count']}",
f"WAVE0_TIER_B_TREE_COUNT={v['wave0_tier_b_tree_count']}",
f"WAVE1_NEW_TIER_B_TREE_COUNT={v['wave1_new_tier_b_tree_count']}",
"TREE_SNAPSHOT_REQUIRED_AFTER_EACH_WAVE=true","TREE_RESUME_PRESERVES_ROOT=true",
"ROOT_CHANGE_WITHIN_EXISTING_TREE_FORBIDDEN=true","PRODUCTION_PUCT_WIRED=false",
"REAL_GPU_CANARY_EXECUTED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",
f"NEXT_STAGE={v['next_stage']}",f"RESULT={sys.argv[1]}"]
open(sys.argv[2],"w",encoding="utf-8").write("\n".join(lines)+"\n")
print("\n".join(lines))
PY
cat "$SUMMARY"
