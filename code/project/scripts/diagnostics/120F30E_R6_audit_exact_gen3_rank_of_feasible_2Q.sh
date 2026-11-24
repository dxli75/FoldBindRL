#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R6
#
# Exact GPU3 inference audit for the proven feasible control action 2:Q.
#
# Questions answered:
#   1) What is the exact Generation-3 raw policy rank/probability of 2:Q?
#   2) What is its rank after the exact F30E_R1 Root Dirichlet transform?
#   3) Does the reconstructed post-Dirichlet top-8 reproduce F30E_R1?
#
# Safety:
#   - NO src modification
#   - NO provider call / no new BBDep evaluation
#   - NO MCTS expansion
#   - NO ESMFold/Boltz/PyRosetta
#   - NO terminal reward / native backup
#   - NO replay / training / promotion
#   - frozen Generation-3 checkpoint only
#   - observes GPU3; never kills external processes
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F30E_R6_audit_exact_gen3_rank_of_feasible_2Q.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local r5_report="$log_root/120F30E_R5_targeted_two_support_action_feasibility_canary.json"
    local r4_report="$log_root/120F30E_R4_static_support_dynamic_geometry_provenance.json"
    local r2_report="$log_root/120F30E_R2_provider_rejection_tree_expansion_audit.json"
    local result="$log_root/120F30E_R1_gpu3_canary_result.json"
    local runtime="$log_root/120F30E_R1_runtime_assets.json"

    local report="$log_root/120F30E_R6_exact_gen3_rank_of_feasible_2Q.json"
    local details="$log_root/120F30E_R6_exact_gen3_rank_of_feasible_2Q.txt"
    local log_file="$log_root/120F30E_R6_exact_gen3_rank_of_feasible_2Q.log"
    local stderr_file="$log_root/120F30E_R6_exact_gen3_rank_of_feasible_2Q.stderr"
    local summary="$log_root/120F30E_R6_SUMMARY.txt"
    local gpu_before="$log_root/120F30E_R6_gpu3_before.txt"
    local gpu_after="$log_root/120F30E_R6_gpu3_after.txt"

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    : > "$summary"
    : > "$gpu_before"
    : > "$gpu_after"
    rm -f "$report" "$details"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30E_R6_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi

    cd "$project" || return 120

    # --------------------------------------------------------------
    # CPU preflight: prove R5 established the exact feasible control.
    # --------------------------------------------------------------
    local preflight_rc=0
    "$python_bin" - \
        "$project" "$r5_report" "$r4_report" "$r2_report" "$result" "$runtime" \
        >>"$log_file" 2>&1 <<'PY' || preflight_rc=$?
import hashlib
import json
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
r5_path, r4_path, r2_path, result_path, runtime_path = map(
    lambda x: Path(x).resolve(), sys.argv[2:7]
)

for label, path in (
    ("R5", r5_path), ("R4", r4_path), ("R2", r2_path),
    ("RESULT", result_path), ("RUNTIME", runtime_path),
):
    if not path.is_file():
        raise SystemExit(f"F30E_R6_{label}_MISSING:{path}")

r5 = json.loads(r5_path.read_text(encoding="utf-8"))
r4 = json.loads(r4_path.read_text(encoding="utf-8"))
r2 = json.loads(r2_path.read_text(encoding="utf-8"))
result = json.loads(result_path.read_text(encoding="utf-8"))

if r5.get("status") != "PASS":
    raise SystemExit("F30E_R6_R5_NOT_PASS")
if r5.get("classification") != (
    "SECOND_STATIC_SUPPORT_ACTION_IS_EXACT_DYNAMIC_FEASIBLE_"
    "POLICY_TOP8_MISSED_FEASIBLE_SUPPORT_CONTROL"
):
    raise SystemExit("F30E_R6_R5_CLASSIFICATION_DIFFERS")
if r5.get("two_q_exact_dynamic_feasible") is not True:
    raise SystemExit("F30E_R6_2Q_NOT_PROVEN_FEASIBLE")
if r5.get("six_r_rejection_reproduced") is not True:
    raise SystemExit("F30E_R6_6R_REJECTION_CONTROL_NOT_REPRODUCED")

actions = {str(row["action"]): row for row in r5["actions"]}
if actions["2:Q"]["feasible"] is not True \
        or actions["2:Q"]["reason"] != "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING":
    raise SystemExit("F30E_R6_2Q_FEASIBLE_CONTROL_FIELDS_DIFFER")
if actions["6:R"]["feasible"] is not False \
        or actions["6:R"]["reason"] != "REJECT_PROPOSED_ROTAMER_GEOMETRY":
    raise SystemExit("F30E_R6_6R_REJECTION_CONTROL_FIELDS_DIFFER")

if r4.get("static_support_action_count") != 2:
    raise SystemExit("F30E_R6_STATIC_SUPPORT_COUNT_DIFFERS")
if sorted(row["action"] for row in r4["support_actions"]) != ["2:Q", "6:R"]:
    raise SystemExit("F30E_R6_STATIC_SUPPORT_ACTIONS_DIFFER")

recorded_top8 = [
    f"{int(row['position'])}:{str(row['amino_acid'])}"
    for row in sorted(r2["proposal_rows"], key=lambda row: int(row["rank"]))
]
if len(recorded_top8) != 8 or "2:Q" in recorded_top8:
    raise SystemExit("F30E_R6_RECORDED_TOP8_CONTROL_DIFFERS")

checkpoint_sha = str(result["checkpoint_sha256"])
checkpoint = project / "checkpoints/mcts_policy_value" / f"{checkpoint_sha}.pt"
if not checkpoint.is_file() \
        or hashlib.sha256(checkpoint.read_bytes()).hexdigest() != checkpoint_sha:
    raise SystemExit("F30E_R6_CHECKPOINT_IDENTITY_DIFFERS")

print("F30E_R6_PREFLIGHT=PASS")
print("FEASIBLE_CONTROL_ACTION=2:Q")
print("REJECTED_SUPPORT_CONTROL_ACTION=6:R")
print("RECORDED_F30E_R1_TOP8=" + json.dumps(recorded_top8,separators=(",",":")))
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_R6_STATUS=FAIL'
            echo 'REASON=R5_FEASIBLE_CONTROL_PREFLIGHT_FAILED'
            echo "PREFLIGHT_RC=$preflight_rc"
            echo 'GPU_STARTED=false'
            echo 'PROVIDER_CALLED=false'
            echo 'MCTS_EXPANSION_USED=false'
            echo 'TRAINING_STARTED=false'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    # Frozen identities before GPU inference.
    local checkpoint_sha wave2_sha ledger_sha pointer_sha
    checkpoint_sha="$(sha256sum checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt | awk '{print $1}')"
    wave2_sha="$(sha256sum cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json | awk '{print $1}')"
    ledger_sha="$(sha256sum cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json | awk '{print $1}')"
    pointer_sha="$(sha256sum releases/model_registry/pdl1_generic_v1/CURRENT.json | awk '{print $1}')"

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

    # --------------------------------------------------------------
    # Exact one-sample Generation-3 inference on physical GPU3.
    # No provider and no MCTS expand() call.
    # --------------------------------------------------------------
    local gpu_rc=0
    CUDA_VISIBLE_DEVICES=3 \
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
    "$python_bin" - \
        "$project" "$r5_report" "$r4_report" "$r2_report" "$result" "$runtime" \
        "$report" "$details" >"$log_root/120F30E_R6.stdout" 2>"$stderr_file" <<'PY' || gpu_rc=$?
from __future__ import annotations

import collections
import hashlib
import json
import math
import sys
from pathlib import Path

import numpy as np

from foldbindrl.mcts.exploration import (
    RootDirichletConfig,
    mix_root_prior_with_dirichlet,
)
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
r5_path = Path(sys.argv[2]).resolve()
r4_path = Path(sys.argv[3]).resolve()
r2_path = Path(sys.argv[4]).resolve()
result_path = Path(sys.argv[5]).resolve()
runtime_path = Path(sys.argv[6]).resolve()
report_path = Path(sys.argv[7]).resolve()
details_path = Path(sys.argv[8]).resolve()

r5 = json.loads(r5_path.read_text(encoding="utf-8"))
r4 = json.loads(r4_path.read_text(encoding="utf-8"))
r2 = json.loads(r2_path.read_text(encoding="utf-8"))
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
    raise RuntimeError("F30E_R6_REAL_ROOT_SAMPLE_MISSING")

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
if sample is None:
    raise RuntimeError("F30E_R6_DYNAMIC_ROOT_SAMPLE_NONE")
if bool(sample.packing_features_current) is not True:
    raise RuntimeError("F30E_R6_ROOT_PACKING_FEATURES_NOT_CURRENT")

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

if int(effective.sum()) != int(r4.get("effective_proposal_action_count", 942)):
    # R4 report may not carry this field; R3 established exact count=942.
    if int(effective.sum()) != 942:
        raise RuntimeError(
            "F30E_R6_EFFECTIVE_PROPOSAL_COUNT_DIFFERS:"
            + str(int(effective.sum()))
        )
if int(support.sum()) != 2:
    raise RuntimeError("F30E_R6_STATIC_SUPPORT_COUNT_DIFFERS")

gpu = audit_physical_gpu_binding(3)
provider_model = load_production_policy_value_provider(
    checkpoint_path, device="cuda:0"
)
adapter = ActiveGPU3WaveInferenceAdapter(provider_model)
if adapter.checkpoint_sha256 != checkpoint_sha:
    raise RuntimeError("F30E_R6_ACTIVE_PROVIDER_CHECKPOINT_DIFFERS")

predictions = adapter.infer_batch((sample,))
if len(predictions) != 1:
    raise RuntimeError("F30E_R6_INFERENCE_RESULT_COUNT_DIFFERS")
raw_policy, scalar_value = predictions[0]
raw_policy = np.asarray(raw_policy, dtype=np.float64)
if raw_policy.shape != effective.shape:
    raise RuntimeError("F30E_R6_POLICY_AXIS_DIFFERS")
if not np.isfinite(raw_policy).all() or (raw_policy < 0).any():
    raise RuntimeError("F30E_R6_RAW_POLICY_INVALID")

def stable_root_seed(base_seed, root_id):
    payload = (
        f"foldbindrl-root-dirichlet-v1:{int(base_seed)}:{root_id}"
    ).encode("utf-8")
    return int.from_bytes(
        hashlib.sha256(payload).digest()[:8], "big", signed=False
    )

mixed_policy = mix_root_prior_with_dirichlet(
    np.array(raw_policy, copy=True),
    effective,
    config=RootDirichletConfig(
        alpha=float(cfg["root_dirichlet_alpha"]),
        epsilon=float(cfg["root_dirichlet_epsilon"]),
        seed=stable_root_seed(
            int(cfg["root_dirichlet_seed"]), root_id
        ),
    ),
)
mixed_policy = np.asarray(mixed_policy, dtype=np.float64)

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

raw_ranked = ranked(raw_policy)
mixed_ranked = ranked(mixed_policy)
if len(raw_ranked) != 942 or len(mixed_ranked) != 942:
    raise RuntimeError(
        "F30E_R6_RANKED_DOMAIN_COUNT_DIFFERS:"
        + f"{len(raw_ranked)}:{len(mixed_ranked)}"
    )

raw_by_action = {row["action"]: row for row in raw_ranked}
mixed_by_action = {row["action"]: row for row in mixed_ranked}
for action in ("2:Q", "6:R"):
    if action not in raw_by_action or action not in mixed_by_action:
        raise RuntimeError("F30E_R6_SUPPORT_ACTION_OUTSIDE_PROPOSAL_DOMAIN:" + action)

recorded_rows = sorted(r2["proposal_rows"], key=lambda row: int(row["rank"]))
recorded_actions = [
    f"{int(row['position'])}:{str(row['amino_acid'])}"
    for row in recorded_rows
]
reconstructed_mixed_top8 = [row["action"] for row in mixed_ranked[:8]]
if reconstructed_mixed_top8 != recorded_actions:
    raise RuntimeError(
        "F30E_R6_POST_DIRICHLET_TOP8_DOES_NOT_REPRODUCE_F30E_R1:"
        + json.dumps({
            "recorded": recorded_actions,
            "reconstructed": reconstructed_mixed_top8,
        }, sort_keys=True)
    )

max_probability_delta = max(
    abs(
        float(recorded["policy_probability"])
        - float(reconstructed["probability"])
    )
    for recorded, reconstructed in zip(
        recorded_rows, mixed_ranked[:8], strict=True
    )
)
if max_probability_delta > 1e-6:
    raise RuntimeError(
        "F30E_R6_POST_DIRICHLET_TOP8_PROBABILITY_DIFFERS:"
        + str(max_probability_delta)
    )

q_raw = raw_by_action["2:Q"]
q_mixed = mixed_by_action["2:Q"]
r_raw = raw_by_action["6:R"]
r_mixed = mixed_by_action["6:R"]

if q_mixed["rank"] <= 8:
    raise RuntimeError(
        "F30E_R6_2Q_POST_DIRICHLET_RANK_CONTRADICTS_RECORDED_TOP8:"
        + str(q_mixed["rank"])
    )

def support_count_top(rows, n):
    return sum(bool(row["static_support"]) for row in rows[:n])

cutoffs = (8, 16, 32, 64, 128)
support_cutoff = {
    str(n): {
        "raw": support_count_top(raw_ranked, n),
        "post_dirichlet": support_count_top(mixed_ranked, n),
    }
    for n in cutoffs
}

if q_raw["rank"] <= 8 and q_mixed["rank"] > 8:
    classification = (
        "ROOT_DIRICHLET_DISPLACED_EXACT_FEASIBLE_2Q_FROM_RAW_TOP8"
    )
    next_stage = (
        "120F30E_R7_AUDIT_ROOT_DIRICHLET_EXPLORATION_POLICY_"
        "WITHOUT_CHANGING_PACKING_LIMITS"
    )
elif q_raw["rank"] > 8 and q_mixed["rank"] > 8:
    classification = (
        "GEN3_RAW_POLICY_ALREADY_RANKS_EXACT_FEASIBLE_2Q_BELOW_TOP8"
    )
    next_stage = (
        "120F30E_R7_AUDIT_PACKING_FEATURE_POLICY_DELTA_AND_"
        "FEASIBILITY_GUIDANCE_SIGNAL"
    )
else:
    classification = "UNEXPECTED_2Q_RANK_TRANSITION"
    next_stage = "STOP_AND_AUDIT_RANK_CONTRACT"

adapter_stats = adapter.statistics()

# Frozen artifacts/source checks after inference.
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
    raise RuntimeError("F30E_R6_FROZEN_AUTHORITY_CHANGED")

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
    raise RuntimeError("F30E_R6_F30D_SOURCE_CHANGED")

report = {
    "stage": "120F30E_R6",
    "status": "PASS",
    "mode": "ONE_SAMPLE_FROZEN_GEN3_GPU3_POLICY_RANK_AUDIT",
    "classification": classification,
    "next_stage": next_stage,
    "root_id": root_id,
    "context_id": context_id,
    "checkpoint_sha256": checkpoint_sha,
    "physical_gpu_id": 3,
    "gpu_binding_verified": gpu["gpu_binding_verified"],
    "effective_proposal_action_count": len(raw_ranked),
    "static_support_action_count": int(support.sum()),
    "packing_features_current": bool(sample.packing_features_current),
    "packing_feature_fingerprint": str(sample.packing_feature_fingerprint),
    "policy_action_view_fingerprint":
        str(sample.policy_action_view_fingerprint),
    "network_value": float(scalar_value),
    "feasible_control_action": {
        "action": "2:Q",
        "exact_dynamic_feasible": True,
        "exact_dynamic_reason": "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING",
        "raw_policy_rank": int(q_raw["rank"]),
        "raw_policy_probability": float(q_raw["probability"]),
        "post_dirichlet_rank": int(q_mixed["rank"]),
        "post_dirichlet_probability": float(q_mixed["probability"]),
        "rank_delta_post_minus_raw":
            int(q_mixed["rank"] - q_raw["rank"]),
        "probability_delta_post_minus_raw":
            float(q_mixed["probability"] - q_raw["probability"]),
    },
    "rejected_support_control_action": {
        "action": "6:R",
        "exact_dynamic_feasible": False,
        "exact_dynamic_reason": "REJECT_PROPOSED_ROTAMER_GEOMETRY",
        "raw_policy_rank": int(r_raw["rank"]),
        "raw_policy_probability": float(r_raw["probability"]),
        "post_dirichlet_rank": int(r_mixed["rank"]),
        "post_dirichlet_probability": float(r_mixed["probability"]),
        "rank_delta_post_minus_raw":
            int(r_mixed["rank"] - r_raw["rank"]),
        "probability_delta_post_minus_raw":
            float(r_mixed["probability"] - r_raw["probability"]),
    },
    "raw_top8": raw_ranked[:8],
    "post_dirichlet_top8": mixed_ranked[:8],
    "recorded_f30e_r1_top8_actions": recorded_actions,
    "post_dirichlet_top8_reproduced": True,
    "post_dirichlet_top8_max_probability_delta":
        float(max_probability_delta),
    "static_support_counts_by_cutoff": support_cutoff,
    "raw_top32": raw_ranked[:32],
    "post_dirichlet_top32": mixed_ranked[:32],
    "inference_statistics": adapter_stats,
    "frozen_authority": frozen_status,
    "source_status": source_status,
    "provider_called": False,
    "mcts_expansion_used": False,
    "production_code_modified": False,
    "terminal_evaluation_started": False,
    "native_terminal_backup_started": False,
    "training_started": False,
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

lines = [
    "F30E_R6 EXACT GEN3 POLICY RANK OF FEASIBLE 2:Q",
    "=" * 112,
    f"CLASSIFICATION={classification}",
    f"ROOT_ID={root_id}",
    f"CHECKPOINT_SHA256={checkpoint_sha}",
    f"EFFECTIVE_PROPOSAL_ACTION_COUNT={len(raw_ranked)}",
    f"STATIC_SUPPORT_ACTION_COUNT={int(support.sum())}",
    f"NETWORK_VALUE={float(scalar_value):.12g}",
    "",
    "FEASIBLE CONTROL 2:Q",
    "-" * 112,
    f"RAW_RANK={q_raw['rank']}",
    f"RAW_PROBABILITY={q_raw['probability']:.12g}",
    f"POST_DIRICHLET_RANK={q_mixed['rank']}",
    f"POST_DIRICHLET_PROBABILITY={q_mixed['probability']:.12g}",
    f"RANK_DELTA={q_mixed['rank'] - q_raw['rank']}",
    "",
    "REJECTED SUPPORT CONTROL 6:R",
    "-" * 112,
    f"RAW_RANK={r_raw['rank']}",
    f"RAW_PROBABILITY={r_raw['probability']:.12g}",
    f"POST_DIRICHLET_RANK={r_mixed['rank']}",
    f"POST_DIRICHLET_PROBABILITY={r_mixed['probability']:.12g}",
    f"RANK_DELTA={r_mixed['rank'] - r_raw['rank']}",
    "",
    "RAW TOP32",
    "-" * 112,
]
for row in raw_ranked[:32]:
    lines.append(
        "RANK={rank} ACTION={action} P={prob:.12g} STATIC_SUPPORT={support}".format(
            rank=row["rank"],
            action=row["action"],
            prob=row["probability"],
            support=row["static_support"],
        )
    )
lines.extend(["", "POST-DIRICHLET TOP32", "-" * 112])
for row in mixed_ranked[:32]:
    lines.append(
        "RANK={rank} ACTION={action} P={prob:.12g} STATIC_SUPPORT={support}".format(
            rank=row["rank"],
            action=row["action"],
            prob=row["probability"],
            support=row["static_support"],
        )
    )
lines.extend([
    "",
    "STATIC SUPPORT COUNTS BY CUTOFF",
    "-" * 112,
    json.dumps(support_cutoff, sort_keys=True, indent=2),
    "",
    "F30E_R1 TOP8 REPRODUCTION",
    "-" * 112,
    "RECORDED=" + json.dumps(recorded_actions, separators=(",", ":")),
    "RECONSTRUCTED=" + json.dumps(reconstructed_mixed_top8, separators=(",", ":")),
    f"MAX_PROBABILITY_DELTA={max_probability_delta:.12g}",
])
details_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

print("CLASSIFICATION=" + classification)
print("NEXT_STAGE=" + next_stage)
print("FEASIBLE_2Q_RAW_RANK=" + str(q_raw["rank"]))
print("FEASIBLE_2Q_RAW_PROBABILITY=" + f"{q_raw['probability']:.12g}")
print("FEASIBLE_2Q_POST_DIRICHLET_RANK=" + str(q_mixed["rank"]))
print("FEASIBLE_2Q_POST_DIRICHLET_PROBABILITY=" + f"{q_mixed['probability']:.12g}")
print("REJECTED_6R_RAW_RANK=" + str(r_raw["rank"]))
print("REJECTED_6R_POST_DIRICHLET_RANK=" + str(r_mixed["rank"]))
print("POST_DIRICHLET_TOP8_REPRODUCED=true")
print("POST_DIRICHLET_TOP8_MAX_PROBABILITY_DELTA=" + f"{max_probability_delta:.12g}")
print("RAW_TOP8_STATIC_SUPPORT_COUNT=" + str(support_cutoff["8"]["raw"]))
print("POST_DIRICHLET_TOP8_STATIC_SUPPORT_COUNT=" + str(support_cutoff["8"]["post_dirichlet"]))
PY

    if [ -f "$log_root/120F30E_R6.stdout" ]; then
        cat "$log_root/120F30E_R6.stdout" >>"$log_file"
        rm -f "$log_root/120F30E_R6.stdout"
    fi

    if [ "$gpu_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_R6_STATUS=FAIL'
            echo 'REASON=EXACT_GEN3_GPU3_POLICY_RANK_AUDIT_FAILED'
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

    # Verify frozen inputs remained byte-identical.
    if [ "$checkpoint_sha" != "$(sha256sum checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt | awk '{print $1}')" ] \
        || [ "$wave2_sha" != "$(sha256sum cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json | awk '{print $1}')" ] \
        || [ "$ledger_sha" != "$(sha256sum cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json | awk '{print $1}')" ] \
        || [ "$pointer_sha" != "$(sha256sum releases/model_registry/pdl1_generic_v1/CURRENT.json | awk '{print $1}')" ]; then
        {
            echo 'STAGE_120F30E_R6_STATUS=FAIL'
            echo 'REASON=FROZEN_AUTHORITY_CHANGED_DURING_RANK_AUDIT'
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

    local classification next_stage q_raw_rank q_raw_prob q_mix_rank q_mix_prob r_raw_rank r_mix_rank raw_support mixed_support max_delta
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
    q_raw_rank="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["feasible_control_action"]["raw_policy_rank"])
PY
)"
    q_raw_prob="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["feasible_control_action"]["raw_policy_probability"])
PY
)"
    q_mix_rank="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["feasible_control_action"]["post_dirichlet_rank"])
PY
)"
    q_mix_prob="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["feasible_control_action"]["post_dirichlet_probability"])
PY
)"
    r_raw_rank="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["rejected_support_control_action"]["raw_policy_rank"])
PY
)"
    r_mix_rank="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["rejected_support_control_action"]["post_dirichlet_rank"])
PY
)"
    raw_support="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["static_support_counts_by_cutoff"]["8"]["raw"])
PY
)"
    mixed_support="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["static_support_counts_by_cutoff"]["8"]["post_dirichlet"])
PY
)"
    max_delta="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["post_dirichlet_top8_max_probability_delta"])
PY
)"

    {
        echo 'STAGE_120F30E_R6_STATUS=PASS'
        echo 'MODE=ONE_SAMPLE_FROZEN_GEN3_GPU3_POLICY_RANK_AUDIT'
        echo "CLASSIFICATION=$classification"
        echo "FEASIBLE_2Q_RAW_RANK=$q_raw_rank"
        echo "FEASIBLE_2Q_RAW_PROBABILITY=$q_raw_prob"
        echo "FEASIBLE_2Q_POST_DIRICHLET_RANK=$q_mix_rank"
        echo "FEASIBLE_2Q_POST_DIRICHLET_PROBABILITY=$q_mix_prob"
        echo "REJECTED_6R_RAW_RANK=$r_raw_rank"
        echo "REJECTED_6R_POST_DIRICHLET_RANK=$r_mix_rank"
        echo "RAW_TOP8_STATIC_SUPPORT_COUNT=$raw_support"
        echo "POST_DIRICHLET_TOP8_STATIC_SUPPORT_COUNT=$mixed_support"
        echo 'POST_DIRICHLET_TOP8_REPRODUCED=true'
        echo "POST_DIRICHLET_TOP8_MAX_PROBABILITY_DELTA=$max_delta"
        echo 'OLD_WAVE2_UNCHANGED=true'
        echo 'OLD_CANDIDATE_LEDGER_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'ACTIVE_MODEL_POINTER_UNCHANGED=true'
        echo 'F30D_SOURCE_UNCHANGED=true'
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
