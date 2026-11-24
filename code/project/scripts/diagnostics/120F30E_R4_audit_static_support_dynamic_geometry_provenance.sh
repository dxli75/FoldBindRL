#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R4
# READ-ONLY provenance audit:
# static packing support evidence vs exact dynamic geometry decisions.
#
# No src modification. No GPU. No provider call. No ESMFold/Boltz/PyRosetta.
# No terminal evaluation, backup, replay, training, or promotion.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F30E_R4_audit_static_support_dynamic_geometry_provenance.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local r3_report="$log_root/120F30E_R3_policy_packing_feasibility_alignment.json"
    local r2_report="$log_root/120F30E_R2_provider_rejection_tree_expansion_audit.json"
    local result="$log_root/120F30E_R1_gpu3_canary_result.json"
    local runtime="$log_root/120F30E_R1_runtime_assets.json"

    local report="$log_root/120F30E_R4_static_support_dynamic_geometry_provenance.json"
    local details="$log_root/120F30E_R4_static_support_dynamic_geometry_provenance.txt"
    local log_file="$log_root/120F30E_R4_static_support_dynamic_geometry_provenance.log"
    local summary="$log_root/120F30E_R4_SUMMARY.txt"

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$details"
    : > "$summary"
    rm -f "$report"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30E_R4_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi

    cd "$project" || return 120

    local rc=0
    CUDA_VISIBLE_DEVICES="" \
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
    "$python_bin" - \
        "$project" "$r3_report" "$r2_report" "$result" "$runtime" \
        "$report" "$details" >>"$log_file" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import collections
import dataclasses
import hashlib
import json
import math
import sys
from pathlib import Path
from typing import Any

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
r3_path = Path(sys.argv[2]).resolve()
r2_path = Path(sys.argv[3]).resolve()
result_path = Path(sys.argv[4]).resolve()
runtime_path = Path(sys.argv[5]).resolve()
report_path = Path(sys.argv[6]).resolve()
details_path = Path(sys.argv[7]).resolve()

for label, path in (
    ("R3_REPORT", r3_path),
    ("R2_REPORT", r2_path),
    ("R1_RESULT", result_path),
    ("R1_RUNTIME", runtime_path),
):
    if not path.is_file():
        raise SystemExit(f"F30E_R4_{label}_MISSING:{path}")

r3 = json.loads(r3_path.read_text(encoding="utf-8"))
r2 = json.loads(r2_path.read_text(encoding="utf-8"))
result = json.loads(result_path.read_text(encoding="utf-8"))
runtime = json.loads(runtime_path.read_text(encoding="utf-8"))

if r3.get("status") != "PASS" or r3.get("audit_mode") != "READ_ONLY":
    raise SystemExit("F30E_R4_R3_NOT_PASS_READ_ONLY")
if result.get("status") != "PASS":
    raise SystemExit("F30E_R4_R1_RESULT_NOT_PASS")
if r2.get("status") != "PASS":
    raise SystemExit("F30E_R4_R2_REPORT_NOT_PASS")

root_id = str(r3["root_id"])
context_id = str(r3["context_id"])
sequence = str(r3["sequence"])
geometry_fingerprint = str(r3["geometry_fingerprint"])
authority_sha = str(result["authority_sha256"])

authority_path = (
    project / "cache/fresh_corrected_canary_authorities"
    / f"{authority_sha}.json"
).resolve()
if not authority_path.is_file() \
        or hashlib.sha256(authority_path.read_bytes()).hexdigest() != authority_sha:
    raise SystemExit("F30E_R4_F30D_AUTHORITY_IDENTITY_DIFFERS")
authority = json.loads(authority_path.read_text(encoding="utf-8"))

roots_path = Path(runtime["packing_root_artifact"]).resolve()
verified_path = Path(runtime["verified_context_artifact"]).resolve()
packing_feature_path = Path(runtime["packing_feature_artifact"]).resolve()

for label, path in (
    ("ROOTS", roots_path),
    ("VERIFIED", verified_path),
    ("PACKING_FEATURE", packing_feature_path),
):
    if not path.is_file():
        raise SystemExit(f"F30E_R4_{label}_ARTIFACT_MISSING:{path}")

roots = json.loads(roots_path.read_text(encoding="utf-8"))
verified = json.loads(verified_path.read_text(encoding="utf-8"))
packing_feature_document = json.loads(
    packing_feature_path.read_text(encoding="utf-8")
)

root_by_id = {str(row["root_id"]): row for row in roots["roots"]}
context_by_id = {str(row["context_id"]): row for row in verified["contexts"]}
task_by_root = {str(row["root_id"]): row for row in authority["tasks"]}

if root_id not in root_by_id or root_id not in task_by_root:
    raise SystemExit("F30E_R4_ROOT_RUNTIME_RECORD_MISSING")
root_record = root_by_id[root_id]
task = task_by_root[root_id]
if context_id not in context_by_id:
    raise SystemExit("F30E_R4_CONTEXT_RUNTIME_RECORD_MISSING")
context = context_by_id[context_id]

samples = load_real_packing_policy_value_samples(
    context_artifact=Path(runtime["context_artifact"]),
    verified_context_artifact=verified_path,
    packing_seed_root_artifact=roots_path,
    packing_feature_artifact=packing_feature_path,
    field_artifact=Path(runtime["field_artifact"]),
    scaffold_root=Path(runtime["scaffold_root"]),
)
sample_by_root = {str(sample.base.root_id): sample for sample in samples}
if root_id not in sample_by_root:
    raise SystemExit("F30E_R4_REAL_SAMPLE_MISSING")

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
encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
sample = encoder.encode(
    initial_sample=sample_by_root[root_id],
    parent_sequence=str(root_record["parent_sequence"]),
    context=context,
    node=tree.root,
    initial_budget=int(roots["config"]["initial_mcts_mutation_budget"]),
)
if sample is None:
    raise SystemExit("F30E_R4_DYNAMIC_ROOT_SAMPLE_NONE")

def to_numpy(value: Any):
    if value is None:
        return None
    if hasattr(value, "detach"):
        value = value.detach().cpu().numpy()
    try:
        return np.asarray(value)
    except Exception:
        return None

def to_bool(value: Any):
    arr = to_numpy(value)
    if arr is None:
        raise SystemExit("F30E_R4_REQUIRED_MASK_MISSING")
    return np.asarray(arr, dtype=bool)

state_mask = to_bool(sample.base.encoded.state_action_mask)
packing_mask = to_bool(sample.packing_action_mask)
proposal_mask = to_bool(sample.proposal_action_mask)
binder_valid = to_bool(sample.base.encoded.binder_valid_mask)

support_mask = packing_mask & state_mask & binder_valid[:, None]
proposal_effective = proposal_mask & state_mask & binder_valid[:, None]

def mask_actions(mask):
    result = []
    for pos in range(mask.shape[0]):
        for aa_index, aa in enumerate(AMINO_ACID_ORDER):
            if bool(mask[pos, aa_index]):
                result.append((pos, aa))
    return result

support_actions = mask_actions(support_mask)
if len(support_actions) != int(r3["static_packing_support_action_count"]):
    raise SystemExit(
        "F30E_R4_STATIC_SUPPORT_RECONSTRUCTION_DIFFERS:"
        f"{len(support_actions)}:{r3['static_packing_support_action_count']}"
    )
if len(support_actions) != 2:
    raise SystemExit(
        "F30E_R4_EXPECTED_TWO_STATIC_SUPPORT_ACTIONS:"
        + str(len(support_actions))
    )

top8_rows = sorted(r2["proposal_rows"], key=lambda row: int(row["rank"]))
top8_by_action = {
    (int(row["position"]), str(row["amino_acid"])): row
    for row in top8_rows
}

# Extract exact root packing feature vectors without assuming a single field name.
# Known F29A semantics are Lx20x4 action features + D=7 state features, but this
# audit records actual runtime shapes and names rather than inventing missing data.
sample_feature_inventory = {}
support_feature_vectors = collections.defaultdict(dict)

candidate_sample_fields = set()
if dataclasses.is_dataclass(sample):
    candidate_sample_fields.update(field.name for field in dataclasses.fields(sample))
if hasattr(sample, "__dict__"):
    candidate_sample_fields.update(sample.__dict__.keys())
candidate_sample_fields.update((
    "packing_action_features",
    "packing_state_features",
    "packing_features",
    "packing_feature_tensor",
))

for name in sorted(candidate_sample_fields):
    if "packing" not in name.lower() or "mask" in name.lower():
        continue
    try:
        value = getattr(sample, name)
    except Exception:
        continue
    arr = to_numpy(value)
    if arr is None:
        continue
    sample_feature_inventory[name] = {
        "shape": list(arr.shape),
        "dtype": str(arr.dtype),
    }
    if arr.ndim >= 2 and arr.shape[0] == state_mask.shape[0] \
            and arr.shape[1] == len(AMINO_ACID_ORDER):
        for pos, aa in support_actions:
            aa_index = AMINO_ACID_ORDER.index(aa)
            vector = np.asarray(arr[pos, aa_index]).reshape(-1)
            support_feature_vectors[(pos, aa)][name] = [
                float(value) for value in vector.tolist()
            ]

# Recursively find raw packing-feature artifact objects relevant to this root.
# This is provenance extraction only; no schema is silently assumed.
raw_matches = []

def compact(obj, max_list=24):
    if isinstance(obj, dict):
        result = {}
        for key, value in obj.items():
            if isinstance(value, (dict, list)):
                if isinstance(value, list) and len(value) <= max_list:
                    result[key] = compact(value, max_list)
                elif isinstance(value, dict) and len(value) <= max_list:
                    result[key] = compact(value, max_list)
                else:
                    result[key] = f"<{type(value).__name__}:len={len(value)}>"
            else:
                result[key] = value
        return result
    if isinstance(obj, list):
        return [compact(value, max_list) for value in obj[:max_list]]
    return obj

def walk(obj, path="$"):
    if len(raw_matches) >= 120:
        return
    if isinstance(obj, dict):
        values = {str(value) for value in obj.values()
                  if isinstance(value, (str, int, float))}
        key_hits = []
        if root_id in values:
            key_hits.append("root_id_value")
        if context_id in values:
            key_hits.append("context_id_value")
        if str(task["scaffold_id"]) in values:
            key_hits.append("scaffold_id_value")
        if str(task["pose_id"]) in values:
            key_hits.append("pose_id_value")
        if sequence in values:
            key_hits.append("sequence_value")
        if key_hits:
            raw_matches.append({
                "path": path,
                "hits": key_hits,
                "value": compact(obj),
            })
        for key, value in obj.items():
            walk(value, f"{path}.{key}")
    elif isinstance(obj, list):
        for index, value in enumerate(obj):
            walk(value, f"{path}[{index}]")

walk(packing_feature_document)

# Search raw artifact for explicit action-specific support evidence.
raw_action_matches = {f"{pos}:{aa}": [] for pos, aa in support_actions}

def action_walk(obj, path="$"):
    if isinstance(obj, dict):
        possible_pos = None
        possible_aa = None
        for key in ("position", "position_zero_based", "residue_index", "site"):
            if key in obj:
                try:
                    possible_pos = int(obj[key])
                except Exception:
                    pass
        for key in (
            "amino_acid", "target_amino_acid", "aa",
            "residue", "residue_name",
        ):
            if key in obj:
                value = str(obj[key])
                if value in AMINO_ACID_ORDER:
                    possible_aa = value
        if possible_pos is not None and possible_aa is not None:
            action = (possible_pos, possible_aa)
            if action in support_actions:
                key = f"{action[0]}:{action[1]}"
                if len(raw_action_matches[key]) < 40:
                    raw_action_matches[key].append({
                        "path": path,
                        "value": compact(obj),
                    })
        for key, value in obj.items():
            action_walk(value, f"{path}.{key}")
    elif isinstance(obj, list):
        for index, value in enumerate(obj):
            action_walk(value, f"{path}[{index}]")

action_walk(packing_feature_document)

# Exact-state persistent cache truth from R3 is authoritative for what was
# actually evaluated under the current physical state.
cache_rows = r3.get("matched_persistent_cache_rows", [])
cache_by_action = collections.defaultdict(list)
for row in cache_rows:
    cache_by_action[(int(row["position"]), str(row["amino_acid"]))].append(row)

# Provider sidecar records from R2 are evidence linkage. The exact rejection
# truth itself is already present in R2 proposal rows and persistent decisions.
sidecar_by_action = {}
for row in r2.get("provider_sidecars", []):
    identity = row.get("request_action_identity")
    if not isinstance(identity, dict):
        continue
    try:
        key = (int(identity["position"]), str(identity["target_amino_acid"]))
    except Exception:
        continue
    sidecar_by_action[key] = row

root_static_provenance = {
    "root_id": root_id,
    "sequence": str(root_record.get("sequence")),
    "parent_sequence": str(root_record.get("parent_sequence")),
    "initial_state_semantics": root_record.get("initial_state_semantics"),
    "seed_mutation_count": root_record.get("seed_mutation_count"),
    "seed_mutation_positions_zero_based":
        root_record.get("seed_mutation_positions_zero_based"),
    "packing_assignments": root_record.get("packing_assignments"),
    "packing_assignment_count": root_record.get("packing_assignment_count"),
    "compatible_packing_count": root_record.get("compatible_packing_count"),
    "compatible_packing_fingerprints":
        root_record.get("compatible_packing_fingerprints"),
    "best_supporting_packing_score":
        root_record.get("best_supporting_packing_score"),
    "maximum_supported_packed_position_count":
        root_record.get("maximum_supported_packed_position_count"),
    "terminal_packing_gate": root_record.get("terminal_packing_gate"),
}

support_rows = []
for pos, aa in sorted(support_actions):
    key = (pos, aa)
    top8 = top8_by_action.get(key)
    cache = cache_by_action.get(key, [])
    cache_truths = sorted({bool(row.get("feasible")) for row in cache})
    if len(cache_truths) > 1:
        raise SystemExit(
            f"F30E_R4_CONTRADICTORY_CACHE_TRUTH:{pos}:{aa}"
        )
    exact_truth = cache_truths[0] if cache_truths else None
    reasons = sorted({
        str(row.get("reason")) for row in cache if row.get("reason") is not None
    })
    support_rows.append({
        "position": pos,
        "amino_acid": aa,
        "action": f"{pos}:{aa}",
        "in_effective_proposal_domain": key in mask_actions(proposal_effective),
        "in_top8": top8 is not None,
        "top8_rank": None if top8 is None else int(top8["rank"]),
        "top8_policy_probability":
            None if top8 is None else float(top8["policy_probability"]),
        "f30e_provider_truth":
            None if top8 is None else bool(top8["feasible"]),
        "f30e_provider_reason":
            None if top8 is None else top8["decision_reason"],
        "exact_state_cache_truth": exact_truth,
        "exact_state_cache_reasons": reasons,
        "exact_state_cache_record_count": len(cache),
        "provider_evidence_fingerprint":
            None if top8 is None else top8["provider_evidence_fingerprint"],
        "provider_sidecar_path":
            None if key not in sidecar_by_action
            else sidecar_by_action[key].get("path"),
        "runtime_packing_feature_vectors":
            support_feature_vectors.get(key, {}),
        "raw_packing_feature_artifact_action_matches":
            raw_action_matches.get(f"{pos}:{aa}", []),
    })

top8_support_rows = [row for row in support_rows if row["in_top8"]]
non_top8_support_rows = [row for row in support_rows if not row["in_top8"]]

if len(top8_support_rows) != 1 or len(non_top8_support_rows) != 1:
    raise SystemExit(
        "F30E_R4_EXPECTED_ONE_TOP8_AND_ONE_NON_TOP8_SUPPORT_ACTION"
    )

evaluated_support = top8_support_rows[0]
unevaluated_support = non_top8_support_rows[0]

# Provenance classification.
# A static support hit that is explicitly rejected by the exact current-state
# provider proves "support != guaranteed dynamic feasibility". It does NOT prove
# static support is useless, and the unevaluated support action remains unknown.
if evaluated_support["exact_state_cache_truth"] is False:
    if evaluated_support["f30e_provider_reason"] == "REJECT_PROPOSED_ROTAMER_GEOMETRY":
        classification = (
            "STATIC_PACKING_SUPPORT_IS_SOFT_PRIOR_NOT_EXACT_DYNAMIC_FEASIBILITY_"
            "ONE_SUPPORTED_ACTION_REJECTED_ONE_SUPPORTED_ACTION_UNEVALUATED"
        )
        next_stage = (
            "120F30E_R5_RUN_TARGETED_TWO_SUPPORT_ACTION_FEASIBILITY_CANARY"
        )
    else:
        classification = "SUPPORTED_ACTION_REJECTED_FOR_NON_GEOMETRY_REASON"
        next_stage = "120F30E_R5_AUDIT_SUPPORTED_ACTION_REJECTION_REASON"
elif evaluated_support["exact_state_cache_truth"] is True:
    classification = "STATIC_SUPPORT_EXACT_CACHE_FEASIBLE_BUT_F30E_RESULT_CONFLICT"
    next_stage = "120F30E_R5_AUDIT_CACHE_AND_PROVIDER_DECISION_CONTRACT"
else:
    classification = "TOP8_SUPPORTED_ACTION_HAS_NO_EXACT_CACHE_TRUTH"
    next_stage = "120F30E_R5_TARGETED_SUPPORT_ACTION_FEASIBILITY_CONTROL"

# Frozen authority checks.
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
    observed = (
        hashlib.sha256(path.read_bytes()).hexdigest()
        if path.is_file() else None
    )
    frozen_status[label] = {
        "path": str(path),
        "expected_sha256": expected,
        "observed_sha256": observed,
        "unchanged": observed == expected,
    }
if not all(row["unchanged"] for row in frozen_status.values()):
    raise SystemExit("F30E_R4_FROZEN_AUTHORITY_CHANGED")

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
    observed = (
        hashlib.sha256(path.read_bytes()).hexdigest()
        if path.is_file() else None
    )
    source_status[relative] = {
        "expected_sha256": expected,
        "observed_sha256": observed,
        "unchanged": observed == expected,
    }
if not all(row["unchanged"] for row in source_status.values()):
    raise SystemExit("F30E_R4_F30D_SOURCE_CHANGED")

report = {
    "stage": "120F30E_R4",
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "next_stage": next_stage,
    "root_id": root_id,
    "context_id": context_id,
    "sequence": sequence,
    "scaffold_id": str(task["scaffold_id"]),
    "pose_id": str(task["pose_id"]),
    "geometry_fingerprint": geometry_fingerprint,
    "packing_features_current": bool(sample.packing_features_current),
    "packing_feature_fingerprint": str(sample.packing_feature_fingerprint),
    "policy_action_view_fingerprint":
        str(sample.policy_action_view_fingerprint),
    "static_support_action_count": len(support_actions),
    "top8_static_support_action_count": len(top8_support_rows),
    "unevaluated_static_support_action_count": len(non_top8_support_rows),
    "evaluated_supported_action": evaluated_support,
    "unevaluated_supported_action": unevaluated_support,
    "support_actions": support_rows,
    "sample_feature_inventory": sample_feature_inventory,
    "root_static_provenance": root_static_provenance,
    "packing_feature_artifact_path": str(packing_feature_path),
    "packing_feature_artifact_sha256":
        hashlib.sha256(packing_feature_path.read_bytes()).hexdigest(),
    "packing_feature_artifact_root_match_count": len(raw_matches),
    "packing_feature_artifact_root_matches": raw_matches,
    "frozen_authority": frozen_status,
    "source_status": source_status,
    "interpretation": {
        "static_support_is_hard_feasibility_truth": False,
        "observed_supported_action_dynamic_geometry_rejected":
            evaluated_support["exact_state_cache_truth"] is False,
        "second_supported_action_exact_dynamic_truth_known":
            unevaluated_support["exact_state_cache_truth"] is not None,
        "safe_conclusion":
            "STATIC SUPPORT REMAINS USEFUL EVIDENCE BUT CANNOT BE USED AS AN "
            "EXACT DYNAMIC FEASIBILITY HARD MASK FROM THIS CANARY.",
    },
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

lines = [
    "F30E_R4 STATIC SUPPORT / DYNAMIC GEOMETRY PROVENANCE",
    "=" * 112,
    f"CLASSIFICATION={classification}",
    f"ROOT_ID={root_id}",
    f"SEQUENCE={sequence}",
    f"GEOMETRY_FINGERPRINT={geometry_fingerprint}",
    "",
    "STATIC SUPPORT ACTIONS",
    "-" * 112,
]
for row in support_rows:
    lines.append(
        "ACTION={action} TOP8={top8} RANK={rank} P={prob} "
        "EXACT_CACHE_TRUTH={truth} REASONS={reasons}".format(
            action=row["action"],
            top8=row["in_top8"],
            rank=row["top8_rank"],
            prob=row["top8_policy_probability"],
            truth=row["exact_state_cache_truth"],
            reasons=",".join(row["exact_state_cache_reasons"]),
        )
    )
    for field, vector in sorted(
        row["runtime_packing_feature_vectors"].items()
    ):
        lines.append(
            f"  FEATURE={field} VECTOR={json.dumps(vector, separators=(',', ':'))}"
        )
    raw = row["raw_packing_feature_artifact_action_matches"]
    lines.append(f"  RAW_ARTIFACT_ACTION_MATCH_COUNT={len(raw)}")
    for match in raw[:10]:
        lines.append(
            "  RAW_MATCH_PATH=" + str(match["path"])
        )
        lines.append(
            "  RAW_MATCH_VALUE="
            + json.dumps(match["value"], ensure_ascii=False, sort_keys=True)
        )
lines.extend([
    "",
    "ROOT STATIC PROVENANCE",
    "-" * 112,
    json.dumps(
        root_static_provenance,
        ensure_ascii=False,
        sort_keys=True,
        indent=2,
    ),
    "",
    "RUNTIME PACKING FEATURE INVENTORY",
    "-" * 112,
    json.dumps(sample_feature_inventory, sort_keys=True, indent=2),
    "",
    f"PACKING_FEATURE_ARTIFACT_ROOT_MATCH_COUNT={len(raw_matches)}",
])
for match in raw_matches[:30]:
    lines.append(
        "ROOT_MATCH="
        + json.dumps(match, ensure_ascii=False, sort_keys=True)
    )
details_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

print("CLASSIFICATION=" + classification)
print("NEXT_STAGE=" + next_stage)
print("ROOT_ID=" + root_id)
print("STATIC_SUPPORT_ACTIONS=" + json.dumps(
    [row["action"] for row in support_rows],
    separators=(",", ":"),
))
print("TOP8_SUPPORTED_ACTION=" + evaluated_support["action"])
print("TOP8_SUPPORTED_ACTION_EXACT_CACHE_TRUTH=" + str(
    evaluated_support["exact_state_cache_truth"]
))
print("TOP8_SUPPORTED_ACTION_REASONS=" + json.dumps(
    evaluated_support["exact_state_cache_reasons"],
    separators=(",", ":"),
))
print("UNEVALUATED_SUPPORTED_ACTION=" + unevaluated_support["action"])
print("UNEVALUATED_SUPPORTED_ACTION_EXACT_CACHE_TRUTH=" + str(
    unevaluated_support["exact_state_cache_truth"]
))
print("PACKING_FEATURE_ARTIFACT_ROOT_MATCH_COUNT=" + str(len(raw_matches)))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_R4_STATUS=FAIL'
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

    local classification next_stage support_actions top8_support top8_truth top8_reasons unevaluated_support unevaluated_truth artifact_matches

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
    support_actions="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(json.dumps([r["action"] for r in d["support_actions"]],separators=(",",":")))
PY
)"
    top8_support="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["evaluated_supported_action"]["action"])
PY
)"
    top8_truth="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["evaluated_supported_action"]["exact_state_cache_truth"])
PY
)"
    top8_reasons="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.dumps(json.load(open(sys.argv[1]))["evaluated_supported_action"]["exact_state_cache_reasons"],separators=(",",":")))
PY
)"
    unevaluated_support="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["unevaluated_supported_action"]["action"])
PY
)"
    unevaluated_truth="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["unevaluated_supported_action"]["exact_state_cache_truth"])
PY
)"
    artifact_matches="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["packing_feature_artifact_root_match_count"])
PY
)"

    {
        echo 'STAGE_120F30E_R4_STATUS=PASS'
        echo 'AUDIT_MODE=READ_ONLY'
        echo "CLASSIFICATION=$classification"
        echo "STATIC_SUPPORT_ACTIONS=$support_actions"
        echo "TOP8_SUPPORTED_ACTION=$top8_support"
        echo "TOP8_SUPPORTED_ACTION_EXACT_CACHE_TRUTH=$top8_truth"
        echo "TOP8_SUPPORTED_ACTION_REASONS=$top8_reasons"
        echo "UNEVALUATED_SUPPORTED_ACTION=$unevaluated_support"
        echo "UNEVALUATED_SUPPORTED_ACTION_EXACT_CACHE_TRUTH=$unevaluated_truth"
        echo "PACKING_FEATURE_ARTIFACT_ROOT_MATCH_COUNT=$artifact_matches"
        echo 'STATIC_SUPPORT_HARD_FEASIBILITY_TRUTH=false'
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
