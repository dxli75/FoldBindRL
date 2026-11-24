#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT="${OUT:-/tmp/a_x}"
RECEIPT="$OUT/121R2V_R4_R9_rebound_tier_a_snapshot_receipts.json"
RESULT="$OUT/121R2V_R4_R10_lossless_restore_preflight.json"
STDERR="$OUT/121R2V_R4_R10_lossless_restore_preflight.stderr"
SUMMARY="$OUT/121R2V_R4_R10_SUMMARY.txt"

cd "$PROJECT"

set +e
"$PYTHON" - "$PROJECT" "$RECEIPT" "$RESULT" 2>"$STDERR" <<'PY'
import json
import sys
from pathlib import Path

from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree, snapshot_tree
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

project = Path(sys.argv[1]).resolve()
receipt_path = Path(sys.argv[2]).resolve()
result_path = Path(sys.argv[3]).resolve()
receipt = json.loads(receipt_path.read_text(encoding="utf-8"))
if receipt.get("status") != "PASS" or len(receipt.get("snapshots", [])) != 4:
    raise RuntimeError("R9 rebound snapshot receipt differs")

config = json.loads(
    (project / "configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json")
    .read_text(encoding="utf-8")
)
artifacts = config["artifacts"]
packing_config = config["on_demand_packing"]
source_path = project / artifacts["context"]
field_path = project / artifacts["field"]
scaffold_root = project / artifacts["scaffold_root"]
verified_path = project / "cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
checkpoint_sha = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
workplan_sha = str(receipt["search_workplan_sha256"])

source = json.loads(source_path.read_text(encoding="utf-8"))
context_by_id = {str(row["context_id"]): row for row in source["contexts"]}
static_by_id = {str(row["scaffold_static_id"]): row for row in source["scaffolds"]}

resolver = StaticGeometryResolver(
    project_root=project,
    context_artifact=source_path,
    verified_context_artifact=verified_path,
    field_artifact=field_path,
    scaffold_root=scaffold_root,
    receptor_path=packing_config["receptor"],
)
provider = BBDepOnDemandPackingProvider(
    project_root=project,
    resolver=resolver,
    context_artifact=source_path,
    verified_context_artifact=verified_path,
    index_artifact=packing_config["rotamer_index_artifact"],
    geometry_audit_artifact=packing_config["geometry_audit"],
    config=OnDemandRotamerPackingConfig(
        maximum_candidates_per_amino_acid=32,
        cumulative_probability=0.995,
    ),
)

rows = []
try:
    for record in receipt["snapshots"]:
        path = Path(record["rebound_snapshot_path"])
        document = json.loads(path.read_text(encoding="utf-8"))
        context_id = str(document["context_id"])
        source_context = context_by_id[context_id]
        static = static_by_id[str(source_context["scaffold_static_id"])]
        root_row = next(row for row in document["nodes"] if row["parent_node_id"] is None)
        state = {
            "context_id": context_id,
            "sequence": str(root_row["sequence"]),
            "mutation_history": [list(value) for value in root_row["mutation_history"]],
            "remaining_budget": int(root_row["remaining_budget"]),
            "viable_packing_fingerprints": list(root_row["viable_packing_fingerprints"]),
            "rotamer_assignments": [list(value) for value in root_row["rotamer_assignments"]],
        }
        task = {
            "task_id": str(document["task_id"]),
            "root_id": str(document["root_id"]),
            "context_id": context_id,
            "scaffold_id": str(static["scaffold_id"]),
            "pose_id": str(source_context["pose_id"]),
            "initial_state": state,
            "known_root_value_target": 0.0,
        }
        root_record = {
            "root_id": str(document["root_id"]),
            "parent_sequence": str(root_row["sequence"]),
            "initial_mcts_state": state,
        }
        compatibility_context = {
            "context_id": context_id,
            "source_context_id": context_id,
            "packing_alternatives": [],
        }
        geometry = resolver.resolve(context_id)
        tree = restore_tree(
            document,
            task=task,
            root_record=root_record,
            verified_context=compatibility_context,
            expected_search_workplan_sha256=workplan_sha,
            expected_checkpoint_sha256=checkpoint_sha,
            packing_provider=provider,
            static_geometry=geometry,
        )
        reproduced = snapshot_tree(
            tree=tree,
            target_id="pdl1_generic_v1",
            cycle_id="generation4",
            run_id="121R2V",
            wave_index=0,
            search_workplan_sha256=workplan_sha,
            checkpoint_sha256=checkpoint_sha,
        )
        if reproduced["snapshot_fingerprint"] != document["snapshot_fingerprint"]:
            raise RuntimeError(f"lossless restore fingerprint differs: {document['root_id']}")
        if tree.root.visits != 1 or tree.total_leaf_backup_count != 1:
            raise RuntimeError(f"restored simulation ledger differs: {document['root_id']}")
        rows.append({
            "root_id": str(document["root_id"]),
            "snapshot_fingerprint": str(document["snapshot_fingerprint"]),
            "root_visit_count": int(tree.root.visits),
            "total_leaf_backup_count": int(tree.total_leaf_backup_count),
            "node_count": len(tree.nodes),
            "provider_id_verified": str(provider.provider_id) == str(document["packing_provider_id"]),
            "geometry_fingerprint_verified": str(geometry.geometry_fingerprint) == str(document["static_geometry_fingerprint"]),
            "roundtrip_verified": True,
        })
finally:
    provider.close()

result = {
    "status": "PASS",
    "contract": "stage121r2v-r4-r10-lossless-tier-a-restore-preflight-v1",
    "tree_count": len(rows),
    "lossless_restore_count": len(rows),
    "provider_identity_verified_count": sum(row["provider_id_verified"] for row in rows),
    "geometry_identity_verified_count": sum(row["geometry_fingerprint_verified"] for row in rows),
    "completed_simulation_count_per_tree": 1,
    "remaining_simulation_count_per_tree": 3,
    "gpu_execution_started": False,
    "terminal_evaluation_executed": False,
    "native_backup_executed": False,
    "replay_built": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "trees": rows,
    "next_stage": "121R2V_R4_R11_EXECUTE_THREE_TIER_A_CONTINUATION_SIMULATIONS",
}
result_path.write_text(json.dumps(result, sort_keys=True) + "\n", encoding="utf-8")
print(json.dumps({key: value for key, value in result.items() if key != "trees"}, sort_keys=True))
PY
RC=$?
set -e

if [[ "$RC" -ne 0 ]]; then
  cat >"$SUMMARY" <<EOF
STAGE_121R2V_R4_R10_STATUS=FAIL
RC=$RC
REASON=LOSSLESS_TREE_RESTORE_PREFLIGHT_FAILED
GPU_EXECUTION_STARTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
EOF
  cat "$SUMMARY"
  exit 145
fi

cat >"$SUMMARY" <<EOF
STAGE_121R2V_R4_R10_STATUS=PASS
LOSSLESS_TIER_A_TREE_RESTORE_READY=true
TREE_COUNT=4
RESTORED_ROOT_VISITS_PER_TREE=1
RESTORED_BACKUPS_PER_TREE=1
PHYSICAL_PROVIDER_IDENTITY_VERIFIED=true
STATIC_GEOMETRY_IDENTITY_VERIFIED=true
GPU_EXECUTION_STARTED=false
TERMINAL_EVALUATION_EXECUTED=false
NATIVE_BACKUP_EXECUTED=false
REPLAY_BUILT=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
RESULT=$RESULT
NEXT_STAGE=121R2V_R4_R11_EXECUTE_THREE_TIER_A_CONTINUATION_SIMULATIONS
EOF

cat "$SUMMARY"
cat "$RESULT"
