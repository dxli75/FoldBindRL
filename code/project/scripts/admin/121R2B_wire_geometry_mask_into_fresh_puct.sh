#!/usr/bin/env bash
set -u

PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
TMP_ROOT=${TMP_ROOT:-/tmp/a_x}
STAGE=121R2B
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
LOG="$TMP_ROOT/${STAGE}_wire_geometry_mask_into_fresh_puct.log"
REPORT="$TMP_ROOT/foldbindrl_stage121r2b_$(date -u +%Y%m%dT%H%M%SZ)_$$"
BACKUP="$REPORT/backup"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"

mkdir -p "$TMP_ROOT" "$REPORT" "$BACKUP"
exec > >(tee "$LOG") 2>&1

fail() {
  rc=$1
  reason=$2
  rollback=false
  for path in "$EXECUTOR" "$RUNNER" "$SNAPSHOT"; do
    name=$(basename "$path")
    if [ -f "$BACKUP/$name" ]; then
      cp "$BACKUP/$name" "$path"
      rollback=true
    fi
  done
  {
    echo "STAGE_121R2B_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "ROLLBACK_APPLIED=$rollback"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$EXECUTOR" "$RUNNER" "$SNAPSHOT"; do
  [ -f "$path" ] || fail 125 "MISSING_$(basename "$path")"
  cp "$path" "$BACKUP/$(basename "$path")"
done

MASK=$(find "$PROJECT/cache/geometry_bound_design_position_masks" -maxdepth 1 -type f -name '*.json' -printf '%T@ %p\n' | sort -nr | head -n1 | cut -d' ' -f2-)
[ -n "$MASK" ] && [ -f "$MASK" ] || fail 125 "GEOMETRY_MASK_ABSENT"

"$PYTHON" - "$MASK" "$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json" <<'PY'
import json, pathlib, sys
mask=json.loads(pathlib.Path(sys.argv[1]).read_text())
verified=json.loads(pathlib.Path(sys.argv[2]).read_text())
assert mask["contract"] == "geometry-bound-design-position-mask-collection-v1"
assert mask["classification_mode"] == "INITIAL_GEOMETRY_ONLY_SHADOW"
assert mask["terminal_information_used"] is False
by_id={str(x["context_id"]):x for x in mask["records"]}
missing=[]
empty=[]
for item in verified["contexts"]:
    source=str(item["source_context_id"])
    if source not in by_id:
        missing.append(source)
    elif not by_id[source]["designable_interface_positions"]:
        empty.append(source)
assert not missing, ("missing mask contexts", missing)
assert not empty, ("verified contexts without designable positions", empty)
print("GEOMETRY_MASK_VERIFIED_CONTEXT_COVERAGE=PASS")
PY
[ "$?" -eq 0 ] || fail 125 "MASK_PREFLIGHT_FAILED"

"$PYTHON" - "$EXECUTOR" "$RUNNER" "$SNAPSHOT" <<'PY'
from pathlib import Path
import sys

executor=Path(sys.argv[1])
runner=Path(sys.argv[2])
snapshot=Path(sys.argv[3])

text=executor.read_text()
if "geometry_designable_positions: tuple[int, ...] | None = None" not in text:
    old="""        maximum_on_demand_proposals: int | None = None,\n    ) -> None:\n"""
    new="""        maximum_on_demand_proposals: int | None = None,\n        geometry_designable_positions: tuple[int, ...] | None = None,\n        geometry_design_mask_sha256: str | None = None,\n    ) -> None:\n"""
    if text.count(old) != 1:
        raise RuntimeError("executor constructor anchor differs")
    text=text.replace(old,new,1)
    old="""        self.on_demand_request_count = 0\n"""
    new="""        if geometry_designable_positions is None:\n            self.geometry_designable_positions = None\n            self.geometry_design_mask_sha256 = None\n        else:\n            values = tuple(sorted({int(value) for value in geometry_designable_positions}))\n            if not values or values[0] < 0 or values[-1] >= len(str(state[\"sequence\"])):\n                raise PackingPUCTError(\"geometry designable position inventory is invalid\")\n            digest = str(geometry_design_mask_sha256 or \"\")\n            if len(digest) != 64 or any(value not in \"0123456789abcdef\" for value in digest):\n                raise PackingPUCTError(\"geometry design mask identity is invalid\")\n            self.geometry_designable_positions = values\n            self.geometry_design_mask_sha256 = digest\n        self.on_demand_request_count = 0\n"""
    if text.count(old) != 1:
        raise RuntimeError("executor state anchor differs")
    text=text.replace(old,new,1)
    old="""        for position in range(len(node.sequence)):\n            if position in committed:\n                continue\n"""
    new="""        allowed_positions = (\n            range(len(node.sequence))\n            if self.geometry_designable_positions is None\n            else self.geometry_designable_positions\n        )\n        for position in allowed_positions:\n            if position in committed:\n                continue\n"""
    if text.count(old) != 1:
        raise RuntimeError("executor candidate loop anchor differs")
    text=text.replace(old,new,1)
executor.write_text(text)

text=runner.read_text()
if 'parser.add_argument("--geometry-design-mask-artifact"' not in text:
    old='    parser.add_argument("--packing-feature-artifact", required=True, type=Path)\n'
    new=old+'    parser.add_argument("--geometry-design-mask-artifact", type=Path)\n'
    if text.count(old) != 1:
        raise RuntimeError("runner argument anchor differs")
    text=text.replace(old,new,1)
    old='        context_by_id = {str(value["context_id"]): value for value in verified["contexts"]}\n'
    new=old+'''        geometry_mask_sha256 = None\n        geometry_mask_by_source_context = {}\n        if args.geometry_design_mask_artifact is not None:\n            mask_path = args.geometry_design_mask_artifact.resolve()\n            geometry_mask = json.loads(mask_path.read_text(encoding="utf-8"))\n            if geometry_mask.get("contract") != "geometry-bound-design-position-mask-collection-v1" \\\n                    or geometry_mask.get("terminal_information_used") is not False:\n                raise PackingPUCTError("geometry design mask contract differs")\n            geometry_mask_sha256 = str(geometry_mask.get("artifact_sha256", ""))\n            if mask_path.stem != geometry_mask_sha256:\n                raise PackingPUCTError("geometry design mask filename/identity differs")\n            geometry_mask_by_source_context = {\n                str(value["context_id"]): value for value in geometry_mask["records"]\n            }\n            missing = [str(value["source_context_id"]) for value in verified["contexts"]\n                       if str(value["source_context_id"]) not in geometry_mask_by_source_context]\n            if missing:\n                raise PackingPUCTError("verified context geometry design mask is absent")\n'''
    if text.count(old) != 1:
        raise RuntimeError("runner context anchor differs")
    text=text.replace(old,new,1)
    old='''                maximum_on_demand_proposals=(\n                    int(config["maximum_branching"]) * args.on_demand_proposal_multiplier\n                ),\n            ))\n'''
    new='''                maximum_on_demand_proposals=(\n                    int(config["maximum_branching"]) * args.on_demand_proposal_multiplier\n                ),\n                geometry_designable_positions=(\n                    None if geometry_mask_sha256 is None else tuple(\n                        int(value) for value in geometry_mask_by_source_context[\n                            str(context["source_context_id"])\n                        ]["designable_interface_positions"]\n                    )\n                ),\n                geometry_design_mask_sha256=geometry_mask_sha256,\n            ))\n'''
    if text.count(old) != 1:
        raise RuntimeError("runner tree construction anchor differs")
    text=text.replace(old,new,1)
runner.write_text(text)

text=snapshot.read_text()
if '"geometry_design_mask_sha256"' not in text:
    old='''        "maximum_on_demand_proposals": int(\n            getattr(tree, "maximum_on_demand_proposals", tree.maximum_branching)\n        ),\n'''
    new=old+'''        "geometry_design_mask_sha256": getattr(\n            tree, "geometry_design_mask_sha256", None\n        ),\n        "geometry_designable_positions": (\n            None if getattr(tree, "geometry_designable_positions", None) is None\n            else list(tree.geometry_designable_positions)\n        ),\n'''
    if text.count(old) != 1:
        raise RuntimeError("snapshot write anchor differs")
    text=text.replace(old,new,1)
    old='''        maximum_on_demand_proposals=int(value["maximum_on_demand_proposals"]),\n    )\n'''
    new='''        maximum_on_demand_proposals=int(value["maximum_on_demand_proposals"]),\n        geometry_designable_positions=(\n            None if value.get("geometry_designable_positions") is None\n            else tuple(int(item) for item in value["geometry_designable_positions"])\n        ),\n        geometry_design_mask_sha256=value.get("geometry_design_mask_sha256"),\n    )\n'''
    if text.count(old) != 1:
        raise RuntimeError("snapshot restore anchor differs")
    text=text.replace(old,new,1)
snapshot.write_text(text)
print("GEOMETRY_MASK_PUCT_PATCH=PASS")
PY
PATCH_RC=$?
[ "$PATCH_RC" -eq 0 ] || fail 125 "PATCH_FAILED"

"$PYTHON" -m py_compile "$EXECUTOR" "$RUNNER" "$SNAPSHOT" || fail 125 "SYNTAX_FAILED"

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$MASK" <<'PY'
import json, pathlib, sys
import numpy as np
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree

mask=json.loads(pathlib.Path(sys.argv[1]).read_text())
record=next(value for value in mask["records"] if value["designable_interface_positions"])
sequence="A" * int(record["sequence_length"])
allowed=tuple(int(value) for value in record["designable_interface_positions"])
amino_acids="ACDEFGHIKLMNPQRSTVWY"
alternatives=[]
for position in allowed:
    for amino_acid in amino_acids:
        if amino_acid == "A":
            continue
        alternatives.append({
            "packing_fingerprint": f"fixture:{position}:{amino_acid}",
            "assignments": [{
                "residue_index_zero_based": position,
                "amino_acid": amino_acid,
            }],
        })
verified_context_fixture={
    "context_id": record["context_id"],
    "sequence_length": len(sequence),
    "packing_alternatives": alternatives,
}
task={
 "task_id":"t", "root_id":"r", "scaffold_id":record["scaffold_id"],
 "pose_id":record["pose_id"],
 "initial_state":{"context_id":record["context_id"],"sequence":sequence,
 "mutation_history":[],"remaining_budget":12,"viable_packing_fingerprints":[
     value["packing_fingerprint"] for value in alternatives
 ],
 "rotamer_assignments":[]},
}
tree=PackingPUCTTree(task=task,root_record={},verified_context=verified_context_fixture,maximum_branching=4,
 c_puct=1.0,geometry_designable_positions=allowed,
 geometry_design_mask_sha256=mask["artifact_sha256"])
policy=np.ones((len(sequence),20),dtype=float)
tree.expand(tree.root,policy)
assert tree.root.children
assert all(child.action_from_parent.position in allowed for child in tree.root.children.values())
assert not any(child.action_from_parent.position not in allowed for child in tree.root.children.values())
print("FRESH_PUCT_GEOMETRY_ACTION_FILTER_SMOKE=PASS")
PY
SMOKE_RC=$?
[ "$SMOKE_RC" -eq 0 ] || fail 125 "PUCT_SMOKE_FAILED"

{
  echo "STAGE_121R2B_STATUS=PASS"
  echo "GEOMETRY_MASK_VERIFIED_CONTEXT_COVERAGE=true"
  echo "FRESH_PUCT_DESIGNABLE_INTERFACE_FILTER_WIRED=true"
  echo "REPACK_ONLY_EXCLUDED_FROM_SEQUENCE_ACTIONS=true"
  echo "FROZEN_EXCLUDED_FROM_SEQUENCE_ACTIONS=true"
  echo "TREE_SNAPSHOT_MASK_IDENTITY_READY=true"
  echo "OLD_TREE_SNAPSHOTS_USED_FOR_NEW_TRAINING=false"
  echo "REAL_GPU_CANARY_EXECUTED=false"
  echo "PRODUCTION_LEARNING_CYCLE_WIRED=false"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "GEOMETRY_MASK=$MASK"
  echo "NEXT_STAGE=121R2C_EXECUTE_FRESH_GPU_GEOMETRY_MASK_CANARY"
  echo "REPORT=$REPORT"
  echo "LOG=$LOG"
} | tee "$SUMMARY"

exit 0
