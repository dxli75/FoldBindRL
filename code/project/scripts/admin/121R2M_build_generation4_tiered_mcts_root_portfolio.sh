#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
SOURCE="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
MASK="$PROJECT/cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"
OUT_ROOT="$PROJECT/cache/generation4_mcts_root_portfolios"
CSV="$PROJECT/runs/data_processing/pdl1_generic_v1/generation4/mcts_root_portfolio.csv"
RESULT="$TMP_ROOT/121R2M_generation4_tiered_mcts_root_portfolio.json"
SUMMARY="$TMP_ROOT/121R2M_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2M_generation4_tiered_mcts_root_portfolio.stderr"
LOG="$TMP_ROOT/121R2M_build_generation4_tiered_mcts_root_portfolio.log"

mkdir -p "$TMP_ROOT" "$OUT_ROOT" "$(dirname "$CSV")"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2M_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$SOURCE" "$VERIFIED" "$MASK"; do
  test -f "$path" || fail 139 "MISSING:$path"
done

"$PYTHON" - "$SOURCE" "$VERIFIED" "$MASK" "$OUT_ROOT" "$CSV" "$RESULT" \
  >"$LOG" 2>"$STDERR" <<'PY'
import csv, hashlib, json, os, sys, tempfile
from collections import Counter
from pathlib import Path

source_path, verified_path, mask_path, out_root, csv_path, result_path = map(Path, sys.argv[1:])

def load(path):
    return json.loads(path.read_text(encoding="utf-8"))

def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()

source, verified, masks = load(source_path), load(verified_path), load(mask_path)
if len(source.get("contexts", [])) != 512:
    raise RuntimeError("authoritative initial pose context inventory is not 512")
if len(verified.get("contexts", [])) != 10:
    raise RuntimeError("generation4 verified context inventory is not 10")

mask_by_id = {str(x["context_id"]): x for x in masks["records"]}
verified_by_source = {str(x["source_context_id"]): x for x in verified["contexts"]}
static_by_id = {str(x["scaffold_static_id"]): x for x in source["scaffolds"]}
source_ids = {str(x["context_id"]) for x in source["contexts"]}
if not set(verified_by_source).issubset(source_ids):
    raise RuntimeError("verified contexts are not a subset of the 512 source contexts")
if set(mask_by_id) != source_ids:
    raise RuntimeError("geometry mask coverage differs from source context inventory")

roots=[]
for ordinal, context in enumerate(source["contexts"]):
    source_id=str(context["context_id"])
    high=verified_by_source.get(source_id)
    tier="TIER_A_VERIFIED_PRIMARY" if high else "TIER_B_UNVERIFIED_QUERYABLE"
    mask=mask_by_id[source_id]
    static=static_by_id[str(context["scaffold_static_id"])]
    sequence=context.get("initial_sequence") or context.get("sequence") or static.get("initial_sequence") or static.get("sequence")
    if not isinstance(sequence, str) or not sequence:
        raise RuntimeError("authoritative initial sequence absent: "+source_id)
    seed={
        "source_context_id": source_id,
        "scaffold_id": str(context["scaffold_id"]),
        "scaffold_static_id": str(context["scaffold_static_id"]),
        "initial_sequence": sequence,
        "generation": 4,
    }
    root_id=hashlib.sha256(canonical(seed)).hexdigest()
    record={
        "root_id": root_id,
        **seed,
        "root_tier": tier,
        "verified_context_id": str(high["context_id"]) if high else None,
        "geometry_designable_positions": list(mask["designable_interface_positions"]),
        "geometry_design_mask_sha256": mask_path.stem,
        "initial_mutation_depth": 0,
        "initial_visit_count": 0,
        "tree_state": "FRESH",
        "unknown_actions_remain_queryable": True,
        "bounded_negative_is_hard_mask": False,
        "full_mcts_eligible": bool(high),
        "exploration_rotation_eligible": True,
        "portfolio_ordinal": ordinal,
    }
    roots.append(record)

# First wave: all ten high-confidence roots plus 22 deterministic exploration roots.
# Subsequent waves rotate through every remaining root using the persisted cursor.
primary=[x for x in roots if x["root_tier"]=="TIER_A_VERIFIED_PRIMARY"]
explore=[x for x in roots if x["root_tier"]=="TIER_B_UNVERIFIED_QUERYABLE"]
active=primary+explore[:22]
active_ids={x["root_id"] for x in active}
for row in roots:
    row["first_wave_active"] = row["root_id"] in active_ids
    row["first_wave_simulation_budget"] = 12 if row["root_tier"]=="TIER_A_VERIFIED_PRIMARY" else (4 if row["first_wave_active"] else 0)

document={
    "contract":"generation4-tiered-mcts-root-portfolio-v1",
    "status":"PASS",
    "target_id":source.get("target_id","pdl1_generic_v1"),
    "generation":4,
    "data_namespace":"generation4_fresh",
    "source_context_artifact_sha256":source_path.stem,
    "verified_context_artifact_sha256":verified_path.stem,
    "geometry_design_mask_sha256":mask_path.stem,
    "total_root_count":len(roots),
    "tier_counts":dict(sorted(Counter(x["root_tier"] for x in roots).items())),
    "first_wave_active_root_count":len(active),
    "first_wave_total_simulation_budget":sum(x["first_wave_simulation_budget"] for x in roots),
    "coverage_policy":{
        "all_512_contexts_retained":True,
        "equal_full_search_for_every_context_each_wave":False,
        "verified_primary_roots_receive_full_budget":True,
        "unverified_roots_rotate_across_waves":True,
        "minimum_eventual_context_coverage_required":True,
        "coverage_ledger_required":True,
    },
    "rotation_state":{"next_unverified_ordinal":22,"completed_root_ids":[]},
    "roots":roots,
    "production_mcts_wired":False,
    "training_resumed":False,
    "next_stage":"121R2N_WIRE_ROOT_PORTFOLIO_INTO_FRESH_PUCT_AND_RUN_CANARY",
}
digest=hashlib.sha256(canonical(document)).hexdigest()
document["artifact_sha256"]=digest
path=out_root/f"{digest}.json"
payload=json.dumps(document,sort_keys=True,separators=(",",":"),ensure_ascii=False)+"\n"
fd,tmp=tempfile.mkstemp(prefix=".root_portfolio_",dir=out_root)
try:
    with os.fdopen(fd,"w",encoding="utf-8") as handle:
        handle.write(payload); handle.flush(); os.fsync(handle.fileno())
    os.replace(tmp,path)
finally:
    if os.path.exists(tmp): os.unlink(tmp)

csv_path.parent.mkdir(parents=True,exist_ok=True)
with csv_path.open("w",newline="",encoding="utf-8") as handle:
    fields=["root_id","source_context_id","scaffold_id","root_tier","verified_context_id","first_wave_active","first_wave_simulation_budget","designable_position_count"]
    writer=csv.DictWriter(handle,fieldnames=fields); writer.writeheader()
    for row in roots:
        writer.writerow({**{key:row.get(key) for key in fields},"designable_position_count":len(row["geometry_designable_positions"])})

result={
    "status":"PASS","artifact":str(path),"artifact_sha256":digest,
    "total_context_count":len(roots),"verified_primary_context_count":len(primary),
    "unverified_queryable_context_count":len(explore),"first_wave_active_root_count":len(active),
    "first_wave_total_simulation_budget":document["first_wave_total_simulation_budget"],
    "all_512_contexts_retained":True,"csv":str(csv_path),"production_mcts_wired":False,
    "training_resumed":False,"next_stage":document["next_stage"],
}
result_path.write_text(json.dumps(result,sort_keys=True)+"\n",encoding="utf-8")
print(json.dumps(result,sort_keys=True))
PY
RC=$?
test "$RC" -eq 0 || fail 139 "ROOT_PORTFOLIO_BUILD_FAILED"

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))
lines=[
"STAGE_121R2M_STATUS=PASS",
"GENERATION4_TIERED_MCTS_ROOT_PORTFOLIO_READY=true",
f"TOTAL_CONTEXT_COUNT={v['total_context_count']}",
f"VERIFIED_PRIMARY_CONTEXT_COUNT={v['verified_primary_context_count']}",
f"UNVERIFIED_QUERYABLE_CONTEXT_COUNT={v['unverified_queryable_context_count']}",
"ALL_512_CONTEXTS_RETAINED=true",
f"FIRST_WAVE_ACTIVE_ROOT_COUNT={v['first_wave_active_root_count']}",
f"FIRST_WAVE_TOTAL_SIMULATION_BUDGET={v['first_wave_total_simulation_budget']}",
"EQUAL_FULL_SEARCH_FOR_EVERY_CONTEXT_EACH_WAVE=false",
"CROSS_WAVE_CONTEXT_ROTATION_REQUIRED=true",
"COVERAGE_LEDGER_REQUIRED=true",
f"ARTIFACT={v['artifact']}",f"ARTIFACT_SHA256={v['artifact_sha256']}",f"CSV={v['csv']}",
"PRODUCTION_MCTS_WIRED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",
f"NEXT_STAGE={v['next_stage']}"]
open(sys.argv[2],"w",encoding="utf-8").write("\n".join(lines)+"\n")
print("\n".join(lines))
PY
cat "$SUMMARY"
