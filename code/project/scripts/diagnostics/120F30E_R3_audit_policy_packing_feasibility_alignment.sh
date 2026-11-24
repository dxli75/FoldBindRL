#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R3
# READ-ONLY audit of policy proposal ranking versus static packing evidence
# and already-cached exact-state on-demand packing feasibility.
#
# This script:
#   - DOES NOT modify src/foldbindrl/**
#   - DOES NOT use GPU
#   - DOES NOT call the BBDep provider
#   - DOES NOT run ESMFold/Boltz/PyRosetta
#   - DOES NOT train
#   - DOES NOT modify terminal reward / backup / promotion authority
#
# Install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F30E_R3_audit_policy_packing_feasibility_alignment.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local result="$log_root/120F30E_R1_gpu3_canary_result.json"
    local runtime="$log_root/120F30E_R1_runtime_assets.json"
    local r2_report="$log_root/120F30E_R2_provider_rejection_tree_expansion_audit.json"

    local report="$log_root/120F30E_R3_policy_packing_feasibility_alignment.json"
    local details="$log_root/120F30E_R3_policy_packing_feasibility_alignment.txt"
    local log_file="$log_root/120F30E_R3_policy_packing_feasibility_alignment.log"
    local summary="$log_root/120F30E_R3_SUMMARY.txt"

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$details"
    : > "$summary"
    rm -f "$report"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30E_R3_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi

    cd "$project" || return 120

    local rc=0
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
    "$python_bin" - \
        "$project" "$result" "$runtime" "$r2_report" "$report" "$details" \
        >>"$log_file" 2>&1 <<'PY' || rc=$?
import collections
import hashlib
import json
import math
import sys
from pathlib import Path

import numpy as np

from foldbindrl.mcts.packing_puct_executor import (
    AMINO_ACID_ORDER,
    DynamicPackingSampleEncoder,
    PackingPUCTTree,
)
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)

project = Path(sys.argv[1]).resolve()
result_path = Path(sys.argv[2]).resolve()
runtime_path = Path(sys.argv[3]).resolve()
r2_path = Path(sys.argv[4]).resolve()
report_path = Path(sys.argv[5]).resolve()
details_path = Path(sys.argv[6]).resolve()

for label, path in (
    ("F30E_R1_RESULT", result_path),
    ("F30E_R1_RUNTIME_ASSETS", runtime_path),
    ("F30E_R2_REPORT", r2_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")

result = json.loads(result_path.read_text(encoding="utf-8"))
runtime = json.loads(runtime_path.read_text(encoding="utf-8"))
r2 = json.loads(r2_path.read_text(encoding="utf-8"))

if result.get("status") != "PASS":
    raise SystemExit("F30E_R1_RESULT_NOT_PASS")
if r2.get("status") != "PASS":
    raise SystemExit("F30E_R2_REPORT_NOT_PASS")
if r2.get("classification") != "ALL_TOP8_PROVIDER_PROPOSALS_REJECTED_NO_CHILD_CREATED":
    raise SystemExit("F30E_R2_CLASSIFICATION_DIFFERS")

root_id = str(result.get("root_id", ""))
authority_sha = str(result.get("authority_sha256", ""))
if len(root_id) != 64 or len(authority_sha) != 64:
    raise SystemExit("F30E_R1_ROOT_OR_AUTHORITY_ID_INVALID")

authority_path = (
    project / "cache/fresh_corrected_canary_authorities"
    / f"{authority_sha}.json"
).resolve()
if not authority_path.is_file():
    raise SystemExit("F30D_FRESH_AUTHORITY_MISSING")
if hashlib.sha256(authority_path.read_bytes()).hexdigest() != authority_sha:
    raise SystemExit("F30D_FRESH_AUTHORITY_SHA_DIFFERS")
authority = json.loads(authority_path.read_text(encoding="utf-8"))

if root_id != str(authority["fresh_root_ids"][0]):
    raise SystemExit("F30E_CANARY_ROOT_DIFFERS_FROM_F30D_AUTHORITY_FIRST_ROOT")

required_runtime = (
    "context_artifact",
    "verified_context_artifact",
    "packing_root_artifact",
    "packing_feature_artifact",
    "field_artifact",
    "scaffold_root",
)
for key in required_runtime:
    value = runtime.get(key)
    if not isinstance(value, str) or not value:
        raise SystemExit(f"F30E_RUNTIME_ASSET_MISSING:{key}")
    path = Path(value).resolve()
    if not path.exists():
        raise SystemExit(f"F30E_RUNTIME_ASSET_PATH_MISSING:{key}:{path}")

roots_path = Path(runtime["packing_root_artifact"]).resolve()
verified_path = Path(runtime["verified_context_artifact"]).resolve()

roots = json.loads(roots_path.read_text(encoding="utf-8"))
verified = json.loads(verified_path.read_text(encoding="utf-8"))
root_by_id = {str(row["root_id"]): row for row in roots["roots"]}
context_by_id = {str(row["context_id"]): row for row in verified["contexts"]}
task_by_root = {str(row["root_id"]): row for row in authority["tasks"]}

if root_id not in root_by_id or root_id not in task_by_root:
    raise SystemExit("F30E_CANARY_ROOT_RUNTIME_RECORD_MISSING")

task = task_by_root[root_id]
root_record = root_by_id[root_id]
context_id = str(task["context_id"])
if context_id not in context_by_id:
    raise SystemExit("F30E_CANARY_CONTEXT_RUNTIME_RECORD_MISSING")
context = context_by_id[context_id]

samples = load_real_packing_policy_value_samples(
    context_artifact=Path(runtime["context_artifact"]),
    verified_context_artifact=verified_path,
    packing_seed_root_artifact=roots_path,
    packing_feature_artifact=Path(runtime["packing_feature_artifact"]),
    field_artifact=Path(runtime["field_artifact"]),
    scaffold_root=Path(runtime["scaffold_root"]),
)
sample_by_root = {str(sample.base.root_id): sample for sample in samples}
if root_id not in sample_by_root:
    raise SystemExit("F30E_CANARY_REAL_TENSOR_SAMPLE_MISSING")

# Build a fresh structural tree only to obtain the exact root SearchNode used by
# DynamicPackingSampleEncoder. No packing provider is attached and expand() is
# never called in this audit.
tree = PackingPUCTTree(
    task=task,
    root_record=root_record,
    verified_context=context,
    maximum_branching=4,
    c_puct=float(authority["search_config"]["c_puct"]),
    packing_provider=None,
    static_geometry=None,
    maximum_on_demand_proposals=8,
)
if tree.root.visits != 0 or len(tree.nodes) != 1:
    raise SystemExit("F30E_R3_AUDIT_TREE_NOT_FRESH")

encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
sample = encoder.encode(
    initial_sample=sample_by_root[root_id],
    parent_sequence=str(root_record["parent_sequence"]),
    context=context,
    node=tree.root,
    initial_budget=int(roots["config"]["initial_mcts_mutation_budget"]),
)
if sample is None:
    raise SystemExit("F30E_R3_ROOT_DYNAMIC_SAMPLE_NONE")

def to_bool(value):
    if hasattr(value, "detach"):
        value = value.detach().cpu().numpy()
    return np.asarray(value, dtype=bool)

state_mask = to_bool(sample.base.encoded.state_action_mask)
packing_mask = to_bool(sample.packing_action_mask)
proposal_mask = to_bool(sample.proposal_action_mask)
binder_valid = to_bool(sample.base.encoded.binder_valid_mask)

if state_mask.shape != packing_mask.shape or state_mask.shape != proposal_mask.shape:
    raise SystemExit("F30E_R3_ACTION_MASK_SHAPE_DIFFERS")
if state_mask.ndim != 2 or state_mask.shape[1] != len(AMINO_ACID_ORDER):
    raise SystemExit("F30E_R3_ACTION_MASK_AXES_INVALID")
if binder_valid.shape != (state_mask.shape[0],):
    raise SystemExit("F30E_R3_BINDER_VALID_MASK_AXES_INVALID")

effective_proposal = state_mask & proposal_mask & binder_valid[:, None]
static_support = packing_mask & state_mask & binder_valid[:, None]

packing_features_current = bool(sample.packing_features_current)
if not packing_features_current:
    raise SystemExit("F30E_R3_ROOT_PACKING_FEATURES_NOT_CURRENT")

packing_feature_fp = str(sample.packing_feature_fingerprint)
policy_view_fp = str(sample.policy_action_view_fingerprint)
if len(packing_feature_fp) != 64 or len(policy_view_fp) != 64:
    raise SystemExit("F30E_R3_ROOT_FEATURE_OR_ACTION_VIEW_FINGERPRINT_INVALID")

def action_key(position, aa):
    return (int(position), str(aa))

def mask_actions(mask):
    result = set()
    for position in range(mask.shape[0]):
        for aa_index, aa in enumerate(AMINO_ACID_ORDER):
            if bool(mask[position, aa_index]):
                result.add((position, aa))
    return result

support_actions = mask_actions(static_support)
proposal_actions = mask_actions(effective_proposal)

top8_rows = sorted(r2["proposal_rows"], key=lambda row: int(row["rank"]))
if len(top8_rows) != 8:
    raise SystemExit("F30E_R3_TOP8_INVENTORY_DIFFERS")
top8_actions = [action_key(row["position"], row["amino_acid"]) for row in top8_rows]
if len(set(top8_actions)) != 8:
    raise SystemExit("F30E_R3_TOP8_ACTION_DUPLICATION")

for row, key in zip(top8_rows, top8_actions, strict=True):
    if key not in proposal_actions:
        raise SystemExit(
            "F30E_R3_TOP8_ACTION_OUTSIDE_RECONSTRUCTED_PROPOSAL_DOMAIN:"
            + f"{key[0]}:{key[1]}"
        )

# The provider evidence sidecar exposes the exact physical geometry identity used
# by the real F30E_R1 request. All 8 should agree on one root physical state.
sidecar_identities = []
for row in r2.get("provider_sidecars", []):
    identity = row.get("request_action_identity")
    if isinstance(identity, dict):
        sidecar_identities.append(identity)
if len(sidecar_identities) != 8:
    raise SystemExit("F30E_R3_PROVIDER_SIDECAR_IDENTITY_COUNT_DIFFERS")

physical_fields = (
    "context_id",
    "current_sequence",
    "pose_id",
    "scaffold_id",
    "geometry_fingerprint",
)
physical_state_values = {
    field: {str(identity.get(field, "")) for identity in sidecar_identities}
    for field in physical_fields
}
if any(len(values) != 1 or "" in values for values in physical_state_values.values()):
    raise SystemExit(
        "F30E_R3_PROVIDER_PHYSICAL_STATE_NOT_UNIQUE:"
        + json.dumps(
            {key: sorted(values) for key, values in physical_state_values.items()},
            sort_keys=True,
        )
    )
physical_state = {
    key: next(iter(values)) for key, values in physical_state_values.items()
}

if physical_state["context_id"] != context_id \
        or physical_state["current_sequence"] != str(tree.root.sequence) \
        or physical_state["pose_id"] != str(task["pose_id"]) \
        or physical_state["scaffold_id"] != str(task["scaffold_id"]):
    raise SystemExit("F30E_R3_RECONSTRUCTED_ROOT_AND_PROVIDER_PHYSICAL_STATE_DIFFER")

# Read only the persistent decision cache. Never call provider.evaluate().
cache_root = project / "cache/on_demand_packing_decisions"
matched_cache_rows = []
if cache_root.is_dir():
    for path in cache_root.rglob("*.json"):
        try:
            row = json.loads(path.read_text(encoding="utf-8"))
        except Exception:
            continue
        query = row.get("query_identity")
        if not isinstance(query, dict):
            continue
        if any(
            str(query.get(field, "")) != physical_state[field]
            for field in physical_fields
        ):
            continue
        position = query.get("position")
        aa = query.get("target_amino_acid")
        try:
            position = int(position)
        except (TypeError, ValueError):
            continue
        aa = str(aa)
        if aa not in AMINO_ACID_ORDER:
            continue
        matched_cache_rows.append({
            "path": str(path.resolve()),
            "position": position,
            "amino_acid": aa,
            "action": f"{position}:{aa}",
            "feasible": bool(row.get("feasible")),
            "reason": row.get("reason"),
            "evaluated_candidate_count": row.get("evaluated_candidate_count"),
            "packing_fingerprints": list(row.get("packing_fingerprints", [])),
            "provider_id": row.get("provider_id"),
            "query_key": row.get("query_key"),
            "record_fingerprint": row.get("record_fingerprint"),
            "source_decision_fingerprint": row.get("source_decision_fingerprint"),
        })

# Fail closed if the same exact physical action has contradictory cache truth.
by_action = collections.defaultdict(list)
for row in matched_cache_rows:
    by_action[(row["position"], row["amino_acid"])].append(row)

cache_action_truth = {}
for key, rows in by_action.items():
    truths = {bool(row["feasible"]) for row in rows}
    reasons = {str(row.get("reason")) for row in rows}
    if len(truths) != 1:
        raise SystemExit(
            "F30E_R3_CONTRADICTORY_EXACT_STATE_CACHE_TRUTH:"
            + f"{key[0]}:{key[1]}"
        )
    cache_action_truth[key] = {
        "feasible": next(iter(truths)),
        "reasons": sorted(reasons),
        "record_count": len(rows),
    }

known_feasible_actions = {
    key for key, truth in cache_action_truth.items() if truth["feasible"]
}
known_rejected_actions = {
    key for key, truth in cache_action_truth.items() if not truth["feasible"]
}

def count_overlap(left, right):
    return len(set(left) & set(right))

top8_set = set(top8_actions)
top8_support = top8_set & support_actions
top8_known_feasible = top8_set & known_feasible_actions
top8_known_rejected = top8_set & known_rejected_actions
known_feasible_support = known_feasible_actions & support_actions
known_feasible_unsupported = known_feasible_actions - support_actions

confusion = {
    "supported_feasible": len(support_actions & known_feasible_actions),
    "supported_rejected": len(support_actions & known_rejected_actions),
    "unsupported_feasible": len(known_feasible_actions - support_actions),
    "unsupported_rejected": len(known_rejected_actions - support_actions),
}

position_counts = collections.Counter(position for position, _ in top8_actions)
amino_acid_counts = collections.Counter(aa for _, aa in top8_actions)
top8_probability_sum = float(sum(float(row["policy_probability"]) for row in top8_rows))
top8_probability_min = float(min(float(row["policy_probability"]) for row in top8_rows))
top8_probability_max = float(max(float(row["policy_probability"]) for row in top8_rows))

# Classification is deliberately conservative. Static packing support is evidence,
# not a legal-action hard mask. Exact-state cached feasibility is stronger.
if known_feasible_actions and not top8_known_feasible:
    if top8_support:
        classification = (
            "POLICY_TOP8_MISSES_KNOWN_EXACT_STATE_FEASIBLE_ACTIONS_"
            "DESPITE_PARTIAL_STATIC_SUPPORT"
        )
    else:
        classification = (
            "POLICY_TOP8_MISSES_KNOWN_EXACT_STATE_FEASIBLE_ACTIONS_"
            "AND_STATIC_SUPPORT"
        )
    next_stage = "120F30E_R4_AUDIT_EXACT_POLICY_RANK_OF_KNOWN_FEASIBLE_ACTIONS"
elif known_feasible_actions and top8_known_feasible:
    classification = "TOP8_CONTAINS_CACHED_FEASIBLE_ACTION_BUT_F30E_REJECTED_CONTRACT_CONFLICT"
    next_stage = "120F30E_R4_AUDIT_PERSISTENT_CACHE_QUERY_IDENTITY_CONFLICT"
elif not known_feasible_actions and not top8_support and support_actions:
    classification = "TOP8_MISSES_STATIC_PACKING_SUPPORT_WITH_NO_EXACT_STATE_FEASIBLE_CACHE_PROOF"
    next_stage = "120F30E_R4_AUDIT_POLICY_RANK_OF_STATIC_SUPPORT_ACTIONS"
elif not known_feasible_actions and top8_support:
    classification = "TOP8_STATIC_SUPPORT_PRESENT_BUT_DYNAMIC_GEOMETRY_REJECTED_NO_CACHED_FEASIBLE_CONTROL"
    next_stage = "120F30E_R4_AUDIT_SUPPORTED_ACTION_DYNAMIC_GEOMETRY_FAILURE"
else:
    classification = "NO_STATIC_SUPPORT_OR_EXACT_STATE_FEASIBLE_CACHE_CONTROL"
    next_stage = "120F30E_R4_TARGETED_READ_ONLY_FEASIBILITY_AUTHORITY_AUDIT"

# Frozen invariants.
frozen = {
    "wave2": (
        project / "cache/interleaved_mcts_wave_runs"
        / "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json",
        "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99",
    ),
    "old_ledger": (
        project / "cache/interleaved_terminal_candidate_ledgers"
        / "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json",
        "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d",
    ),
    "checkpoint": (
        project / "checkpoints/mcts_policy_value"
        / "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt",
        "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a",
    ),
}
frozen_status = {}
for label, (path, expected) in frozen.items():
    observed = hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None
    frozen_status[label] = {
        "path": str(path),
        "expected_sha256": expected,
        "observed_sha256": observed,
        "unchanged": observed == expected,
    }
if not all(row["unchanged"] for row in frozen_status.values()):
    raise SystemExit("F30E_R3_FROZEN_AUTHORITY_CHANGED")

source_expected = {
    "src/foldbindrl/mcts/resumable_search_wave.py":
        "07f9a94910d71a3a853baba0da55fb694f4ae3ea179adee72096ee0790ee9d11",
    "src/foldbindrl/mcts/gpu3_wave_runtime.py":
        "27bafed096bde56842931ebff1e2e6e7c3e8d66c93e78f4ffd8131855037623a",
    "src/foldbindrl/mcts/fresh_corrected_canary_authority.py":
        "d29234f9997be35edc4d3ec148a4a76cf0bc94154ecd1a51a361053202bc1dc8",
    "src/foldbindrl/mcts/internal_node_evidence.py":
        "5c7fa18a239d4c03dc7105bb126612c405a3f76dada8fc3c53ad5da67924fd7f",
    "src/foldbindrl/mcts/persistent_on_demand_packing_cache.py":
        "0eea0209fc5c81485abcde645bc19440f793391121b4e490be46880e654dff48",
    "src/foldbindrl/mcts/packing_puct_executor.py":
        "e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664",
}
source_status = {}
for relative, expected in source_expected.items():
    path = project / relative
    observed = hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None
    source_status[relative] = {
        "expected_sha256": expected,
        "observed_sha256": observed,
        "unchanged": observed == expected,
    }
if not all(row["unchanged"] for row in source_status.values()):
    raise SystemExit("F30E_R3_F30D_SOURCE_CHANGED")

top8_detail = []
for row, key in zip(top8_rows, top8_actions, strict=True):
    cache_truth = cache_action_truth.get(key)
    top8_detail.append({
        "rank": int(row["rank"]),
        "position": key[0],
        "amino_acid": key[1],
        "action": f"{key[0]}:{key[1]}",
        "policy_probability": float(row["policy_probability"]),
        "static_packing_support": key in support_actions,
        "effective_proposal_domain": key in proposal_actions,
        "known_exact_state_cache_truth": (
            None if cache_truth is None else bool(cache_truth["feasible"])
        ),
        "known_exact_state_cache_reasons": (
            [] if cache_truth is None else cache_truth["reasons"]
        ),
        "f30e_provider_feasible": bool(row["feasible"]),
        "f30e_provider_reason": row["decision_reason"],
        "provider_evidence_fingerprint": row["provider_evidence_fingerprint"],
    })

known_feasible_detail = []
for key in sorted(known_feasible_actions):
    known_feasible_detail.append({
        "position": key[0],
        "amino_acid": key[1],
        "action": f"{key[0]}:{key[1]}",
        "static_packing_support": key in support_actions,
        "in_top8": key in top8_set,
        "cache_truth": cache_action_truth[key],
    })

report = {
    "stage": "120F30E_R3",
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "next_stage": next_stage,
    "root_id": root_id,
    "context_id": context_id,
    "sequence": str(tree.root.sequence),
    "scaffold_id": str(task["scaffold_id"]),
    "pose_id": str(task["pose_id"]),
    "geometry_fingerprint": physical_state["geometry_fingerprint"],
    "packing_features_current": packing_features_current,
    "packing_feature_fingerprint": packing_feature_fp,
    "policy_action_view_fingerprint": policy_view_fp,
    "effective_proposal_action_count": len(proposal_actions),
    "static_packing_support_action_count": len(support_actions),
    "top8_count": len(top8_actions),
    "top8_static_support_count": len(top8_support),
    "top8_known_exact_state_feasible_count": len(top8_known_feasible),
    "top8_known_exact_state_rejected_count": len(top8_known_rejected),
    "top8_probability_sum": top8_probability_sum,
    "top8_probability_min": top8_probability_min,
    "top8_probability_max": top8_probability_max,
    "top8_position_counts": {
        str(key): value for key, value in sorted(position_counts.items())
    },
    "top8_amino_acid_counts": dict(sorted(amino_acid_counts.items())),
    "persistent_exact_state_cache_record_count": len(matched_cache_rows),
    "persistent_exact_state_cache_action_count": len(cache_action_truth),
    "known_exact_state_feasible_action_count": len(known_feasible_actions),
    "known_exact_state_rejected_action_count": len(known_rejected_actions),
    "known_feasible_static_support_count": len(known_feasible_support),
    "known_feasible_unsupported_count": len(known_feasible_unsupported),
    "support_vs_exact_cache_confusion": confusion,
    "top8": top8_detail,
    "known_exact_state_feasible_actions": known_feasible_detail,
    "matched_persistent_cache_rows": sorted(
        matched_cache_rows,
        key=lambda row: (row["position"], row["amino_acid"], row["path"]),
    ),
    "physical_state_identity": physical_state,
    "frozen_authority": frozen_status,
    "source_status": source_status,
    "production_code_modified": False,
    "gpu_used": False,
    "provider_called": False,
    "training_started": False,
    "terminal_evaluation_started": False,
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

detail_lines = [
    "F30E_R3 POLICY / PACKING FEASIBILITY ALIGNMENT",
    "=" * 108,
    f"CLASSIFICATION={classification}",
    f"ROOT_ID={root_id}",
    f"CONTEXT_ID={context_id}",
    f"SCAFFOLD_ID={task['scaffold_id']}",
    f"POSE_ID={task['pose_id']}",
    f"GEOMETRY_FINGERPRINT={physical_state['geometry_fingerprint']}",
    f"PACKING_FEATURES_CURRENT={packing_features_current}",
    f"PACKING_FEATURE_FINGERPRINT={packing_feature_fp}",
    f"POLICY_ACTION_VIEW_FINGERPRINT={policy_view_fp}",
    f"EFFECTIVE_PROPOSAL_ACTION_COUNT={len(proposal_actions)}",
    f"STATIC_PACKING_SUPPORT_ACTION_COUNT={len(support_actions)}",
    f"EXACT_STATE_CACHE_ACTION_COUNT={len(cache_action_truth)}",
    f"KNOWN_EXACT_STATE_FEASIBLE_ACTION_COUNT={len(known_feasible_actions)}",
    f"KNOWN_EXACT_STATE_REJECTED_ACTION_COUNT={len(known_rejected_actions)}",
    "",
    "TOP8",
    "-" * 108,
]
for row in top8_detail:
    detail_lines.append(
        "RANK={rank} ACTION={action} P={p:.12g} STATIC_SUPPORT={support} "
        "CACHE_TRUTH={cache} F30E_TRUTH={f30e} REASON={reason}".format(
            rank=row["rank"],
            action=row["action"],
            p=row["policy_probability"],
            support=row["static_packing_support"],
            cache=row["known_exact_state_cache_truth"],
            f30e=row["f30e_provider_feasible"],
            reason=row["f30e_provider_reason"],
        )
    )
detail_lines.extend([
    "",
    "KNOWN EXACT-STATE FEASIBLE ACTIONS",
    "-" * 108,
])
if known_feasible_detail:
    for row in known_feasible_detail:
        detail_lines.append(
            "ACTION={action} STATIC_SUPPORT={support} IN_TOP8={top8} "
            "REASONS={reasons}".format(
                action=row["action"],
                support=row["static_packing_support"],
                top8=row["in_top8"],
                reasons=",".join(row["cache_truth"]["reasons"]),
            )
        )
else:
    detail_lines.append("NONE")
detail_lines.extend([
    "",
    "SUPPORT / EXACT CACHE CONFUSION",
    "-" * 108,
    json.dumps(confusion, sort_keys=True),
    "",
    "TOP8 POSITION COUNTS",
    "-" * 108,
    json.dumps(
        {str(key): value for key, value in sorted(position_counts.items())},
        sort_keys=True,
    ),
])
details_path.write_text("\n".join(detail_lines) + "\n", encoding="utf-8")

print("CLASSIFICATION=" + classification)
print("NEXT_STAGE=" + next_stage)
print("ROOT_ID=" + root_id)
print("EFFECTIVE_PROPOSAL_ACTION_COUNT=" + str(len(proposal_actions)))
print("STATIC_PACKING_SUPPORT_ACTION_COUNT=" + str(len(support_actions)))
print("TOP8_STATIC_SUPPORT_COUNT=" + str(len(top8_support)))
print("EXACT_STATE_CACHE_ACTION_COUNT=" + str(len(cache_action_truth)))
print("KNOWN_EXACT_STATE_FEASIBLE_ACTION_COUNT=" + str(len(known_feasible_actions)))
print("TOP8_KNOWN_EXACT_STATE_FEASIBLE_COUNT=" + str(len(top8_known_feasible)))
print("TOP8_POSITION_COUNTS=" + json.dumps(
    {str(key): value for key, value in sorted(position_counts.items())},
    sort_keys=True,
    separators=(",", ":"),
))
print("SUPPORT_CACHE_CONFUSION=" + json.dumps(
    confusion, sort_keys=True, separators=(",", ":")
))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_R3_STATUS=FAIL'
            echo "AUDIT_RC=$rc"
            echo 'AUDIT_MODE=READ_ONLY'
            echo 'PRODUCTION_CODE_MODIFIED=false'
            echo 'GPU_USED=false'
            echo 'PROVIDER_CALLED=false'
            echo 'TRAINING_STARTED=false'
            echo 'TERMINAL_EVALUATION_STARTED=false'
            echo "REPORT=$report"
            echo "DETAILS=$details"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    local classification next_stage root_id proposal_count support_count top8_support cache_count feasible_count top8_feasible position_counts confusion

    classification="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["classification"])
PY
)"
    next_stage="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["next_stage"])
PY
)"
    root_id="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["root_id"])
PY
)"
    proposal_count="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["effective_proposal_action_count"])
PY
)"
    support_count="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["static_packing_support_action_count"])
PY
)"
    top8_support="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["top8_static_support_count"])
PY
)"
    cache_count="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["persistent_exact_state_cache_action_count"])
PY
)"
    feasible_count="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["known_exact_state_feasible_action_count"])
PY
)"
    top8_feasible="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["top8_known_exact_state_feasible_count"])
PY
)"
    position_counts="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.dumps(json.load(open(sys.argv[1]))["top8_position_counts"], sort_keys=True, separators=(",",":")))
PY
)"
    confusion="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.dumps(json.load(open(sys.argv[1]))["support_vs_exact_cache_confusion"], sort_keys=True, separators=(",",":")))
PY
)"

    {
        echo 'STAGE_120F30E_R3_STATUS=PASS'
        echo 'AUDIT_MODE=READ_ONLY'
        echo "CLASSIFICATION=$classification"
        echo "ROOT_ID=$root_id"
        echo "EFFECTIVE_PROPOSAL_ACTION_COUNT=$proposal_count"
        echo "STATIC_PACKING_SUPPORT_ACTION_COUNT=$support_count"
        echo "TOP8_STATIC_SUPPORT_COUNT=$top8_support"
        echo "EXACT_STATE_CACHE_ACTION_COUNT=$cache_count"
        echo "KNOWN_EXACT_STATE_FEASIBLE_ACTION_COUNT=$feasible_count"
        echo "TOP8_KNOWN_EXACT_STATE_FEASIBLE_COUNT=$top8_feasible"
        echo "TOP8_POSITION_COUNTS=$position_counts"
        echo "SUPPORT_CACHE_CONFUSION=$confusion"
        echo 'OLD_WAVE2_UNCHANGED=true'
        echo 'OLD_CANDIDATE_LEDGER_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'F30D_SOURCE_UNCHANGED=true'
        echo 'PRODUCTION_CODE_MODIFIED=false'
        echo 'GPU_USED=false'
        echo 'PROVIDER_CALLED=false'
        echo 'TRAINING_STARTED=false'
        echo 'TERMINAL_EVALUATION_STARTED=false'
        echo "REPORT=$report"
        echo "DETAILS=$details"
        echo "LOG=$log_file"
        echo "NEXT=$next_stage"
    } | tee "$summary"

    return 0
}

main "$@"
