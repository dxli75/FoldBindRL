#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R7
#
# Diagnostic GPU3 ablation:
# compare the exact frozen Generation-3 root policy with packing features current
# versus the same exact root sample with the packing branch validity gate disabled.
#
# This isolates the learned packing-policy contribution without changing the
# proposal domain, checkpoint, tensors, tree state, provider, or search limits.
#
# Safety:
#   - NO src/foldbindrl/** modification
#   - frozen Generation-3 checkpoint only
#   - NO BBDep provider call
#   - NO MCTS expansion
#   - NO ESMFold / Boltz2 / PyRosetta
#   - NO terminal reward / native backup
#   - NO replay / training / promotion
#   - observes GPU3 only; never terminates external processes
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F30E_R7_audit_packing_branch_policy_delta.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local r6_report="$log_root/120F30E_R6_exact_gen3_rank_of_feasible_2Q.json"
    local r5_report="$log_root/120F30E_R5_targeted_two_support_action_feasibility_canary.json"
    local r4_report="$log_root/120F30E_R4_static_support_dynamic_geometry_provenance.json"
    local result="$log_root/120F30E_R1_gpu3_canary_result.json"
    local runtime="$log_root/120F30E_R1_runtime_assets.json"

    local report="$log_root/120F30E_R7_packing_branch_policy_delta.json"
    local details="$log_root/120F30E_R7_packing_branch_policy_delta.txt"
    local log_file="$log_root/120F30E_R7_packing_branch_policy_delta.log"
    local stderr_file="$log_root/120F30E_R7_packing_branch_policy_delta.stderr"
    local summary="$log_root/120F30E_R7_SUMMARY.txt"
    local gpu_before="$log_root/120F30E_R7_gpu3_before.txt"
    local gpu_after="$log_root/120F30E_R7_gpu3_after.txt"

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    : > "$summary"
    : > "$gpu_before"
    : > "$gpu_after"
    rm -f "$report" "$details"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30E_R7_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi

    cd "$project" || return 120

    local preflight_rc=0
    "$python_bin" - \
        "$project" "$r6_report" "$r5_report" "$r4_report" "$result" "$runtime" \
        >>"$log_file" 2>&1 <<'PY' || preflight_rc=$?
import hashlib
import json
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
paths = [Path(value).resolve() for value in sys.argv[2:7]]
labels = ("R6_REPORT", "R5_REPORT", "R4_REPORT", "R1_RESULT", "R1_RUNTIME")
for label, path in zip(labels, paths, strict=True):
    if not path.is_file():
        raise SystemExit(f"F30E_R7_{label}_MISSING:{path}")

r6 = json.loads(paths[0].read_text(encoding="utf-8"))
r5 = json.loads(paths[1].read_text(encoding="utf-8"))
r4 = json.loads(paths[2].read_text(encoding="utf-8"))
result = json.loads(paths[3].read_text(encoding="utf-8"))

if r6.get("status") != "PASS" \
        or r6.get("classification") \
            != "GEN3_RAW_POLICY_ALREADY_RANKS_EXACT_FEASIBLE_2Q_BELOW_TOP8":
    raise SystemExit("F30E_R7_R6_AUTHORITY_DIFFERS")
if r5.get("two_q_exact_dynamic_feasible") is not True:
    raise SystemExit("F30E_R7_2Q_FEASIBLE_CONTROL_NOT_PROVEN")
if r5.get("six_r_rejection_reproduced") is not True:
    raise SystemExit("F30E_R7_6R_REJECTED_CONTROL_NOT_PROVEN")
if r4.get("packing_features_current") is not True:
    raise SystemExit("F30E_R7_ROOT_PACKING_FEATURES_NOT_CURRENT")

q = r6["feasible_control_action"]
r = r6["rejected_support_control_action"]
if q.get("action") != "2:Q" or q.get("raw_policy_rank") != 23:
    raise SystemExit("F30E_R7_R6_2Q_CONTROL_DIFFERS")
if r.get("action") != "6:R" or r.get("raw_policy_rank") != 1:
    raise SystemExit("F30E_R7_R6_6R_CONTROL_DIFFERS")

checkpoint_sha = str(result["checkpoint_sha256"])
checkpoint = project / "checkpoints/mcts_policy_value" / f"{checkpoint_sha}.pt"
if not checkpoint.is_file() \
        or hashlib.sha256(checkpoint.read_bytes()).hexdigest() != checkpoint_sha:
    raise SystemExit("F30E_R7_CHECKPOINT_IDENTITY_DIFFERS")

expected_sources = {
    "src/foldbindrl/model/packing_aware_policy_value.py":
        "e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60",
    "src/foldbindrl/mcts/packing_puct_executor.py":
        "e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664",
    "src/foldbindrl/mcts/gpu3_wave_runtime.py":
        "27bafed096bde56842931ebff1e2e6e7c3e8d66c93e78f4ffd8131855037623a",
    "src/foldbindrl/mcts/resumable_search_wave.py":
        "07f9a94910d71a3a853baba0da55fb694f4ae3ea179adee72096ee0790ee9d11",
}
for relative, expected in expected_sources.items():
    path = project / relative
    if not path.is_file():
        raise SystemExit(f"F30E_R7_SOURCE_MISSING:{relative}")
    observed = hashlib.sha256(path.read_bytes()).hexdigest()
    if observed != expected:
        raise SystemExit(
            f"F30E_R7_SOURCE_SHA_DIFFERS:{relative}:{observed}:{expected}"
        )

print("F30E_R7_PREFLIGHT=PASS")
print("FEASIBLE_CONTROL=2:Q")
print("FEASIBLE_CONTROL_RAW_RANK=23")
print("REJECTED_SUPPORT_CONTROL=6:R")
print("REJECTED_SUPPORT_CONTROL_RAW_RANK=1")
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_R7_STATUS=FAIL'
            echo 'REASON=R6_OR_SOURCE_PREFLIGHT_FAILED'
            echo "PREFLIGHT_RC=$preflight_rc"
            echo 'GPU_STARTED=false'
            echo 'PROVIDER_CALLED=false'
            echo 'MCTS_EXPANSION_USED=false'
            echo 'TRAINING_STARTED=false'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    local checkpoint_before wave2_before ledger_before pointer_before
    checkpoint_before="$(sha256sum checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt | awk '{print $1}')"
    wave2_before="$(sha256sum cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json | awk '{print $1}')"
    ledger_before="$(sha256sum cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json | awk '{print $1}')"
    pointer_before="$(sha256sum releases/model_registry/pdl1_generic_v1/CURRENT.json | awk '{print $1}')"

    if command -v nvidia-smi >/dev/null 2>&1; then
        {
            echo '=== GPU3 SUMMARY ==='
            nvidia-smi -i 3 \
              --query-gpu=index,name,memory.total,memory.used,memory.free,utilization.gpu \
              --format=csv,noheader,nounits 2>&1 || true
            echo '=== GPU3 PROCESSES ==='
            nvidia-smi -i 3 \
              --query-compute-apps=pid,process_name,used_memory \
              --format=csv,noheader,nounits 2>&1 || true
        } >"$gpu_before"
    fi

    local gpu_rc=0
    CUDA_VISIBLE_DEVICES=3 \
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
    "$python_bin" - \
        "$project" "$r6_report" "$r5_report" "$r4_report" "$result" "$runtime" \
        "$report" "$details" \
        >"$log_root/120F30E_R7.stdout" 2>"$stderr_file" <<'PY' || gpu_rc=$?
from __future__ import annotations

import copy
import dataclasses
import hashlib
import json
import math
import sys
from pathlib import Path

import numpy as np

from foldbindrl.mcts.gpu3_wave_runtime import (
    ActiveGPU3WaveInferenceAdapter,
    audit_physical_gpu_binding,
)
from foldbindrl.mcts.packing_puct_executor import (
    AMINO_ACID_ORDER,
    DynamicPackingSampleEncoder,
    PackingPUCTTree,
)
from foldbindrl.model.active_policy_value_provider import (
    load_production_policy_value_provider,
)
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)

project = Path(sys.argv[1]).resolve()
r6_path = Path(sys.argv[2]).resolve()
r5_path = Path(sys.argv[3]).resolve()
r4_path = Path(sys.argv[4]).resolve()
result_path = Path(sys.argv[5]).resolve()
runtime_path = Path(sys.argv[6]).resolve()
report_path = Path(sys.argv[7]).resolve()
details_path = Path(sys.argv[8]).resolve()

r6 = json.loads(r6_path.read_text(encoding="utf-8"))
r5 = json.loads(r5_path.read_text(encoding="utf-8"))
r4 = json.loads(r4_path.read_text(encoding="utf-8"))
result = json.loads(result_path.read_text(encoding="utf-8"))
runtime = json.loads(runtime_path.read_text(encoding="utf-8"))

root_id = str(r4["root_id"])
context_id = str(r4["context_id"])
authority_sha = str(result["authority_sha256"])
checkpoint_sha = str(result["checkpoint_sha256"])

authority_path = (
    project / "cache/fresh_corrected_canary_authorities"
    / f"{authority_sha}.json"
).resolve()
checkpoint_path = (
    project / "checkpoints/mcts_policy_value"
    / f"{checkpoint_sha}.pt"
).resolve()
authority = json.loads(authority_path.read_text(encoding="utf-8"))
cfg = authority["search_config"]

roots_path = Path(runtime["packing_root_artifact"]).resolve()
verified_path = Path(runtime["verified_context_artifact"]).resolve()
roots = json.loads(roots_path.read_text(encoding="utf-8"))
verified = json.loads(verified_path.read_text(encoding="utf-8"))
root_by_id = {str(row["root_id"]): row for row in roots["roots"]}
context_by_id = {str(row["context_id"]): row for row in verified["contexts"]}
task_by_root = {str(row["root_id"]): row for row in authority["tasks"]}

root_record = root_by_id[root_id]
task = task_by_root[root_id]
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
    raise RuntimeError("F30E_R7_REAL_ROOT_SAMPLE_MISSING")

tree = PackingPUCTTree(
    task=task,
    root_record=root_record,
    verified_context=context,
    maximum_branching=4,
    c_puct=float(cfg["c_puct"]),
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
if sample is None or bool(sample.packing_features_current) is not True:
    raise RuntimeError("F30E_R7_ROOT_SAMPLE_OR_PACKING_CURRENT_INVALID")

# Diagnostic-only ablation. Production semantics remain untouched.
# F29A defined packing_features_current as the gate for whether packing-derived
# policy/value deltas are current. We flip only that gate, preserving all tensors,
# masks, fingerprints, proposal domain, root sequence, and checkpoint.
if dataclasses.is_dataclass(sample):
    ablated = dataclasses.replace(sample, packing_features_current=False)
else:
    ablated = copy.copy(sample)
    try:
        setattr(ablated, "packing_features_current", False)
    except Exception as exc:
        raise RuntimeError(
            "F30E_R7_SAMPLE_CANNOT_BE_DIAGNOSTICALLY_ABLATED"
        ) from exc

if bool(ablated.packing_features_current) is not False:
    raise RuntimeError("F30E_R7_ABLATION_GATE_NOT_DISABLED")

# Preserve every identity-bearing/action-domain field.
for field in (
    "packing_feature_fingerprint",
    "policy_action_view_fingerprint",
):
    if str(getattr(sample, field)) != str(getattr(ablated, field)):
        raise RuntimeError(f"F30E_R7_ABLATION_IDENTITY_CHANGED:{field}")

def to_bool(value):
    if hasattr(value, "detach"):
        value = value.detach().cpu().numpy()
    return np.asarray(value, dtype=bool)

state = to_bool(sample.base.encoded.state_action_mask)
proposal = to_bool(sample.proposal_action_mask)
packing = to_bool(sample.packing_action_mask)
binder = to_bool(sample.base.encoded.binder_valid_mask)
effective = state & proposal & binder[:, None]
support = state & packing & binder[:, None]
if int(effective.sum()) != 942 or int(support.sum()) != 2:
    raise RuntimeError(
        f"F30E_R7_DOMAIN_OR_SUPPORT_COUNT_DIFFERS:{effective.sum()}:{support.sum()}"
    )

gpu = audit_physical_gpu_binding(3)
provider_model = load_production_policy_value_provider(
    checkpoint_path, device="cuda:0"
)
adapter = ActiveGPU3WaveInferenceAdapter(provider_model)
if adapter.checkpoint_sha256 != checkpoint_sha:
    raise RuntimeError("F30E_R7_CHECKPOINT_PROVIDER_BINDING_DIFFERS")

predictions = adapter.infer_batch((sample, ablated))
if len(predictions) != 2:
    raise RuntimeError("F30E_R7_INFERENCE_PAIR_COUNT_DIFFERS")

full_policy, full_value = predictions[0]
off_policy, off_value = predictions[1]
full_policy = np.asarray(full_policy, dtype=np.float64)
off_policy = np.asarray(off_policy, dtype=np.float64)

if full_policy.shape != effective.shape or off_policy.shape != effective.shape:
    raise RuntimeError("F30E_R7_POLICY_AXIS_DIFFERS")
for name, policy in (("full", full_policy), ("off", off_policy)):
    if not np.isfinite(policy).all() or (policy < 0).any():
        raise RuntimeError(f"F30E_R7_{name.upper()}_POLICY_INVALID")

def ranked(policy):
    rows = []
    for pos in range(policy.shape[0]):
        for aa_index, aa in enumerate(AMINO_ACID_ORDER):
            if not bool(effective[pos, aa_index]):
                continue
            rows.append({
                "position": pos,
                "amino_acid": aa,
                "action": f"{pos}:{aa}",
                "probability": float(policy[pos, aa_index]),
                "static_support": bool(support[pos, aa_index]),
            })
    rows.sort(
        key=lambda row: (
            -row["probability"],
            row["position"],
            AMINO_ACID_ORDER.index(row["amino_acid"]),
        )
    )
    for rank, row in enumerate(rows, start=1):
        row["rank"] = rank
    return rows

full_ranked = ranked(full_policy)
off_ranked = ranked(off_policy)
full_by = {row["action"]: row for row in full_ranked}
off_by = {row["action"]: row for row in off_ranked}

# Reproduce R6 full-policy values exactly enough to validate the ablation basis.
r6_q = r6["feasible_control_action"]
r6_r = r6["rejected_support_control_action"]
for action, authority_row in (("2:Q", r6_q), ("6:R", r6_r)):
    observed = full_by[action]
    if int(observed["rank"]) != int(authority_row["raw_policy_rank"]):
        raise RuntimeError(
            f"F30E_R7_FULL_RANK_DOES_NOT_REPRODUCE_R6:{action}:"
            f"{observed['rank']}:{authority_row['raw_policy_rank']}"
        )
    if abs(
        float(observed["probability"])
        - float(authority_row["raw_policy_probability"])
    ) > 1e-7:
        raise RuntimeError(
            f"F30E_R7_FULL_PROBABILITY_DOES_NOT_REPRODUCE_R6:{action}"
        )

def action_delta(action):
    full = full_by[action]
    off = off_by[action]
    p_full = float(full["probability"])
    p_off = float(off["probability"])
    return {
        "action": action,
        "static_support": bool(full["static_support"]),
        "full_rank": int(full["rank"]),
        "packing_gated_off_rank": int(off["rank"]),
        "rank_delta_full_minus_off":
            int(full["rank"] - off["rank"]),
        "full_probability": p_full,
        "packing_gated_off_probability": p_off,
        "probability_delta_full_minus_off": p_full - p_off,
        "log_probability_delta_full_minus_off":
            float(math.log(max(p_full, 1e-30)) - math.log(max(p_off, 1e-30))),
    }

q_delta = action_delta("2:Q")
r_delta = action_delta("6:R")

all_deltas = []
for row in full_ranked:
    action = row["action"]
    value = action_delta(action)
    all_deltas.append(value)

support_deltas = [row for row in all_deltas if row["static_support"]]
unsupported_deltas = [row for row in all_deltas if not row["static_support"]]

def mean(values):
    return float(sum(values) / len(values)) if values else 0.0

aggregate = {
    "support_action_count": len(support_deltas),
    "unsupported_action_count": len(unsupported_deltas),
    "support_mean_probability_delta": mean(
        [row["probability_delta_full_minus_off"] for row in support_deltas]
    ),
    "unsupported_mean_probability_delta": mean(
        [row["probability_delta_full_minus_off"] for row in unsupported_deltas]
    ),
    "support_mean_log_probability_delta": mean(
        [row["log_probability_delta_full_minus_off"] for row in support_deltas]
    ),
    "unsupported_mean_log_probability_delta": mean(
        [row["log_probability_delta_full_minus_off"] for row in unsupported_deltas]
    ),
    "full_vs_off_top8_overlap_count":
        len(
            {row["action"] for row in full_ranked[:8]}
            & {row["action"] for row in off_ranked[:8]}
        ),
    "full_vs_off_top32_overlap_count":
        len(
            {row["action"] for row in full_ranked[:32]}
            & {row["action"] for row in off_ranked[:32]}
        ),
}

# Classification uses rank transitions, not arbitrary magnitude thresholds.
if q_delta["packing_gated_off_rank"] <= 8 and q_delta["full_rank"] > 8:
    classification = (
        "PACKING_BRANCH_DISPLACES_EXACT_FEASIBLE_2Q_FROM_TOP8"
    )
    next_stage = (
        "120F30E_R8_AUDIT_PACKING_FEATURE_ENCODING_AND_TRAINING_SEMANTICS"
    )
elif q_delta["full_rank"] < q_delta["packing_gated_off_rank"] \
        and q_delta["full_rank"] > 8:
    classification = (
        "PACKING_BRANCH_PROMOTES_EXACT_FEASIBLE_2Q_BUT_NOT_ENOUGH_FOR_TOP8"
    )
    next_stage = (
        "120F30E_R8_AUDIT_PACKING_GUIDANCE_MAGNITUDE_AND_SUPERVISION"
    )
elif q_delta["full_rank"] > q_delta["packing_gated_off_rank"]:
    classification = (
        "PACKING_BRANCH_WORSENS_EXACT_FEASIBLE_2Q_RANK"
    )
    next_stage = (
        "120F30E_R8_AUDIT_PACKING_FEATURE_ENCODING_AND_LABEL_ALIGNMENT"
    )
elif q_delta["full_rank"] == q_delta["packing_gated_off_rank"] \
        and r_delta["full_rank"] == r_delta["packing_gated_off_rank"]:
    classification = (
        "BASE_POLICY_DOMINATES_FEASIBILITY_MISORDERING_PACKING_BRANCH_NO_RANK_CORRECTION"
    )
    next_stage = (
        "120F30E_R8_AUDIT_GEN3_TRAINING_SUPERVISION_FOR_PACKING_FEASIBILITY"
    )
elif r_delta["full_rank"] < r_delta["packing_gated_off_rank"] \
        and q_delta["full_rank"] >= q_delta["packing_gated_off_rank"]:
    classification = (
        "PACKING_BRANCH_PREFERENTIALLY_PROMOTES_REJECTED_6R_OVER_FEASIBLE_2Q"
    )
    next_stage = (
        "120F30E_R8_AUDIT_PACKING_FEATURE_ENCODING_AND_LABEL_ALIGNMENT"
    )
else:
    classification = (
        "MIXED_PACKING_BRANCH_EFFECT_REQUIRES_TRAINING_SIGNAL_AUDIT"
    )
    next_stage = (
        "120F30E_R8_AUDIT_GEN3_PACKING_SUPERVISION_AND_POLICY_CALIBRATION"
    )

# Frozen identities.
frozen = {
    "checkpoint": (
        checkpoint_path,
        checkpoint_sha,
    ),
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
    raise RuntimeError("F30E_R7_FROZEN_AUTHORITY_CHANGED")

source_expected = {
    "src/foldbindrl/model/packing_aware_policy_value.py":
        "e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60",
    "src/foldbindrl/mcts/packing_puct_executor.py":
        "e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664",
    "src/foldbindrl/mcts/gpu3_wave_runtime.py":
        "27bafed096bde56842931ebff1e2e6e7c3e8d66c93e78f4ffd8131855037623a",
    "src/foldbindrl/mcts/resumable_search_wave.py":
        "07f9a94910d71a3a853baba0da55fb694f4ae3ea179adee72096ee0790ee9d11",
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
    raise RuntimeError("F30E_R7_SOURCE_CHANGED")

adapter_stats = adapter.statistics()

report = {
    "stage": "120F30E_R7",
    "status": "PASS",
    "mode": "FROZEN_GEN3_PACKING_BRANCH_VALIDITY_GATE_ABLATION",
    "classification": classification,
    "next_stage": next_stage,
    "root_id": root_id,
    "context_id": context_id,
    "checkpoint_sha256": checkpoint_sha,
    "physical_gpu_id": 3,
    "gpu_binding_verified": gpu["gpu_binding_verified"],
    "effective_proposal_action_count": len(full_ranked),
    "static_support_action_count": int(support.sum()),
    "packing_feature_fingerprint": str(sample.packing_feature_fingerprint),
    "policy_action_view_fingerprint":
        str(sample.policy_action_view_fingerprint),
    "diagnostic_ablation": {
        "full_packing_features_current": True,
        "ablated_packing_features_current": False,
        "packing_tensors_modified": False,
        "packing_evidence_mask_modified": False,
        "proposal_action_mask_modified": False,
        "policy_action_view_fingerprint_modified": False,
        "checkpoint_modified": False,
    },
    "feasible_control_2Q": {
        **q_delta,
        "exact_dynamic_feasible": True,
        "exact_dynamic_reason":
            "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING",
    },
    "rejected_support_control_6R": {
        **r_delta,
        "exact_dynamic_feasible": False,
        "exact_dynamic_reason":
            "REJECT_PROPOSED_ROTAMER_GEOMETRY",
    },
    "network_values": {
        "full": float(full_value),
        "packing_gated_off": float(off_value),
        "delta_full_minus_off": float(full_value - off_value),
    },
    "aggregate_policy_delta": aggregate,
    "full_top32": full_ranked[:32],
    "packing_gated_off_top32": off_ranked[:32],
    "support_action_deltas": support_deltas,
    "largest_positive_probability_deltas":
        sorted(
            all_deltas,
            key=lambda row: -row["probability_delta_full_minus_off"],
        )[:32],
    "largest_negative_probability_deltas":
        sorted(
            all_deltas,
            key=lambda row: row["probability_delta_full_minus_off"],
        )[:32],
    "inference_statistics": adapter_stats,
    "frozen_authority": frozen_status,
    "source_status": source_status,
    "production_code_modified": False,
    "provider_called": False,
    "mcts_expansion_used": False,
    "terminal_evaluation_started": False,
    "native_terminal_backup_started": False,
    "training_started": False,
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

lines = [
    "F30E_R7 PACKING BRANCH POLICY DELTA",
    "=" * 112,
    f"CLASSIFICATION={classification}",
    f"ROOT_ID={root_id}",
    f"CHECKPOINT_SHA256={checkpoint_sha}",
    f"EFFECTIVE_PROPOSAL_ACTION_COUNT={len(full_ranked)}",
    f"STATIC_SUPPORT_ACTION_COUNT={int(support.sum())}",
    "",
    "EXACT FEASIBLE CONTROL 2:Q",
    "-" * 112,
    json.dumps(q_delta, sort_keys=True, indent=2),
    "",
    "EXACT REJECTED SUPPORT CONTROL 6:R",
    "-" * 112,
    json.dumps(r_delta, sort_keys=True, indent=2),
    "",
    "NETWORK VALUE DELTA",
    "-" * 112,
    f"FULL={float(full_value):.12g}",
    f"PACKING_GATED_OFF={float(off_value):.12g}",
    f"DELTA={float(full_value - off_value):.12g}",
    "",
    "AGGREGATE POLICY DELTA",
    "-" * 112,
    json.dumps(aggregate, sort_keys=True, indent=2),
    "",
    "FULL TOP32",
    "-" * 112,
]
for row in full_ranked[:32]:
    lines.append(
        "RANK={rank} ACTION={action} P={p:.12g} SUPPORT={support}".format(
            rank=row["rank"], action=row["action"],
            p=row["probability"], support=row["static_support"],
        )
    )
lines.extend(["", "PACKING-GATED-OFF TOP32", "-" * 112])
for row in off_ranked[:32]:
    lines.append(
        "RANK={rank} ACTION={action} P={p:.12g} SUPPORT={support}".format(
            rank=row["rank"], action=row["action"],
            p=row["probability"], support=row["static_support"],
        )
    )
details_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

print("CLASSIFICATION=" + classification)
print("NEXT_STAGE=" + next_stage)
print("FEASIBLE_2Q_FULL_RANK=" + str(q_delta["full_rank"]))
print("FEASIBLE_2Q_PACKING_GATED_OFF_RANK=" + str(
    q_delta["packing_gated_off_rank"]
))
print("FEASIBLE_2Q_PROBABILITY_DELTA_FULL_MINUS_OFF=" + f"{q_delta['probability_delta_full_minus_off']:.12g}")
print("REJECTED_6R_FULL_RANK=" + str(r_delta["full_rank"]))
print("REJECTED_6R_PACKING_GATED_OFF_RANK=" + str(
    r_delta["packing_gated_off_rank"]
))
print("REJECTED_6R_PROBABILITY_DELTA_FULL_MINUS_OFF=" + f"{r_delta['probability_delta_full_minus_off']:.12g}")
print("FULL_VS_OFF_TOP8_OVERLAP_COUNT=" + str(
    aggregate["full_vs_off_top8_overlap_count"]
))
print("SUPPORT_MEAN_PROBABILITY_DELTA=" + f"{aggregate['support_mean_probability_delta']:.12g}")
print("UNSUPPORTED_MEAN_PROBABILITY_DELTA=" + f"{aggregate['unsupported_mean_probability_delta']:.12g}")
PY

    if [ -f "$log_root/120F30E_R7.stdout" ]; then
        cat "$log_root/120F30E_R7.stdout" >>"$log_file"
        rm -f "$log_root/120F30E_R7.stdout"
    fi

    if [ "$gpu_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_R7_STATUS=FAIL'
            echo 'REASON=PACKING_BRANCH_POLICY_DELTA_AUDIT_FAILED'
            echo "GPU_RC=$gpu_rc"
            echo 'GPU_STARTED=true'
            echo 'PROVIDER_CALLED=false'
            echo 'MCTS_EXPANSION_USED=false'
            echo 'TRAINING_STARTED=false'
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    local checkpoint_after wave2_after ledger_after pointer_after
    checkpoint_after="$(sha256sum checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt | awk '{print $1}')"
    wave2_after="$(sha256sum cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json | awk '{print $1}')"
    ledger_after="$(sha256sum cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json | awk '{print $1}')"
    pointer_after="$(sha256sum releases/model_registry/pdl1_generic_v1/CURRENT.json | awk '{print $1}')"

    if [ "$checkpoint_before" != "$checkpoint_after" ] \
        || [ "$wave2_before" != "$wave2_after" ] \
        || [ "$ledger_before" != "$ledger_after" ] \
        || [ "$pointer_before" != "$pointer_after" ]; then
        {
            echo 'STAGE_120F30E_R7_STATUS=FAIL'
            echo 'REASON=FROZEN_AUTHORITY_CHANGED_DURING_R7'
            echo 'GPU_STARTED=true'
            echo 'PROVIDER_CALLED=false'
            echo 'TRAINING_STARTED=false'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    if command -v nvidia-smi >/dev/null 2>&1; then
        {
            echo '=== GPU3 SUMMARY ==='
            nvidia-smi -i 3 \
              --query-gpu=index,name,memory.total,memory.used,memory.free,utilization.gpu \
              --format=csv,noheader,nounits 2>&1 || true
            echo '=== GPU3 PROCESSES ==='
            nvidia-smi -i 3 \
              --query-compute-apps=pid,process_name,used_memory \
              --format=csv,noheader,nounits 2>&1 || true
        } >"$gpu_after"
    fi

    local classification next_stage q_full q_off q_delta r_full r_off r_delta overlap support_delta unsupported_delta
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
    q_full="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["feasible_control_2Q"]["full_rank"])
PY
)"
    q_off="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["feasible_control_2Q"]["packing_gated_off_rank"])
PY
)"
    q_delta="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["feasible_control_2Q"]["probability_delta_full_minus_off"])
PY
)"
    r_full="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["rejected_support_control_6R"]["full_rank"])
PY
)"
    r_off="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["rejected_support_control_6R"]["packing_gated_off_rank"])
PY
)"
    r_delta="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["rejected_support_control_6R"]["probability_delta_full_minus_off"])
PY
)"
    overlap="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["aggregate_policy_delta"]["full_vs_off_top8_overlap_count"])
PY
)"
    support_delta="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["aggregate_policy_delta"]["support_mean_probability_delta"])
PY
)"
    unsupported_delta="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["aggregate_policy_delta"]["unsupported_mean_probability_delta"])
PY
)"

    {
        echo 'STAGE_120F30E_R7_STATUS=PASS'
        echo 'MODE=FROZEN_GEN3_PACKING_BRANCH_VALIDITY_GATE_ABLATION'
        echo "CLASSIFICATION=$classification"
        echo "FEASIBLE_2Q_FULL_RANK=$q_full"
        echo "FEASIBLE_2Q_PACKING_GATED_OFF_RANK=$q_off"
        echo "FEASIBLE_2Q_PROBABILITY_DELTA_FULL_MINUS_OFF=$q_delta"
        echo "REJECTED_6R_FULL_RANK=$r_full"
        echo "REJECTED_6R_PACKING_GATED_OFF_RANK=$r_off"
        echo "REJECTED_6R_PROBABILITY_DELTA_FULL_MINUS_OFF=$r_delta"
        echo "FULL_VS_OFF_TOP8_OVERLAP_COUNT=$overlap"
        echo "SUPPORT_MEAN_PROBABILITY_DELTA=$support_delta"
        echo "UNSUPPORTED_MEAN_PROBABILITY_DELTA=$unsupported_delta"
        echo 'PACKING_TENSORS_MODIFIED=false'
        echo 'PROPOSAL_ACTION_MASK_MODIFIED=false'
        echo 'PACKING_EVIDENCE_MASK_MODIFIED=false'
        echo 'OLD_WAVE2_UNCHANGED=true'
        echo 'OLD_CANDIDATE_LEDGER_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'ACTIVE_MODEL_POINTER_UNCHANGED=true'
        echo 'PRODUCTION_CODE_MODIFIED=false'
        echo 'GPU_USED=true'
        echo 'PROVIDER_CALLED=false'
        echo 'MCTS_EXPANSION_USED=false'
        echo 'TERMINAL_EVALUATION_STARTED=false'
        echo 'NATIVE_TERMINAL_BACKUP_STARTED=false'
        echo 'TRAINING_STARTED=false'
        echo 'EXTERNAL_GPU_PROCESSES_TERMINATED=false'
        echo "REPORT=$report"
        echo "DETAILS=$details"
        echo "GPU_BEFORE=$gpu_before"
        echo "GPU_AFTER=$gpu_after"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
        echo "NEXT=$next_stage"
    } | tee "$summary"

    return 0
}

main "$@"
