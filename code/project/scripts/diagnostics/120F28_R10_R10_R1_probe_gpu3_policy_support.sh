#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R10_R1_R1_R1
# Read-only GPU3 policy-probability support probe using the exact production
# DynamicPackingSampleEncoder -> ActivePolicyValueProvider ->
# ActiveGPU3WaveInferenceAdapter.infer_batch path.
#
# Scientific question:
#   Does the frozen Generation-3 policy itself collapse the effective MCTS
#   branching support to ~1 action at the initial states of the current 10 roots?
#
# The probe:
#   - uses the exact active checkpoint and active registry authority;
#   - uses exact current mixed 8+2 task authority;
#   - recreates only fresh IN-MEMORY root trees (no snapshot writes);
#   - reconstructs the exact production encode_leaf closure from the R10_R9
#     audited runner source;
#   - performs one batched GPU3 policy/value inference;
#   - measures raw policy support, legal support, top-k mass, entropy, and
#     top-ranked actions surviving the committed-position filter;
#   - never calls tree.expand(), terminal evaluation, native backup, replay,
#     training, or promotion.
#
# GPU discipline:
#   CUDA_VISIBLE_DEVICES=3; production code still addresses device='cuda:0',
#   therefore cuda:0 maps to physical GPU3 exactly as in the production runner.
#   Existing external GPU processes are observed but NEVER terminated.
#
# Safety:
#   READ_ONLY; no production source/cache/tree/ledger mutation.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R10_R1_R1_probe_gpu3_policy_support.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local wave2_sha=b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99
    local f27_commit_sha=adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c
    local workplan_sha=6a0679f3eadd3959903006a8698bdfd1a27c3ec59354326fb20cf44b6f897d1a
    local historical_workplan_sha=a31ba5ce45bd32c5e0f66bf40e103cb2db3981d08376148a53be3e519d326c3f
    local historical_commit_sha=f693aa29c0b8e23796b9b3721472ed4b2d6e9635f55d1cf9aa6aebb53df39e79
    local ledger_sha=423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d
    local checkpoint_sha=bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a

    local roots_sha=30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
    local contexts_sha=3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218
    local verified_sha=8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8
    local packing_features_sha=5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9
    local field_sha=de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d

    local wave2="$project/cache/interleaved_mcts_wave_runs/$wave2_sha.json"
    local f27_commit="$project/cache/interleaved_native_terminal_backup_commits/$f27_commit_sha.json"
    local workplan="$project/cache/interleaved_mcts_expanded_root_workplans/$workplan_sha.json"
    local historical_workplan="$project/cache/interleaved_mcts_canary_workplans/$historical_workplan_sha.json"
    local historical_commit="$project/cache/interleaved_native_terminal_backup_commits/$historical_commit_sha.json"
    local ledger="$project/cache/interleaved_terminal_candidate_ledgers/$ledger_sha.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"
    local registry="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"

    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local contexts="$project/cache/generalized_scaffold_pose_contexts/$contexts_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local packing_features="$project/cache/packing_policy_features/$packing_features_sha.json"
    local field="$project/cache/interaction_fields/$field_sha.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"

    local r10r9_report="$log_root/120F28_R10_R9_active_gpu3_runtime_contract.json"

    local report="$log_root/120F28_R10_R10_R1_R1_gpu3_policy_support.json"
    local log="$log_root/120F28_R10_R10_R1_R1_gpu3_policy_support.log"
    local gpu_before="$log_root/120F28_R10_R10_R1_R1_gpu_before.txt"
    local gpu_after="$log_root/120F28_R10_R10_R1_R1_gpu_after.txt"

    mkdir -p "$log_root"
    : >"$log"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$checkpoint" \
        "$registry" "$roots" "$contexts" "$verified" "$packing_features" \
        "$field" "$scaffold_root" "$r10r9_report"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >>"$log"
            preflight_rc=1
        fi
    done

    local p expected observed
    while IFS='|' read -r p expected; do
        [ -z "$p" ] && continue
        observed="$(sha256sum "$p" 2>>"$log" | awk '{print $1}')"
        if [ "$observed" != "$expected" ]; then
            echo "AUTHORITY_SHA_DIFFERS=$p EXPECTED=$expected OBSERVED=$observed" >>"$log"
            preflight_rc=1
        fi
    done <<EOF
$wave2|$wave2_sha
$f27_commit|$f27_commit_sha
$workplan|$workplan_sha
$historical_workplan|$historical_workplan_sha
$historical_commit|$historical_commit_sha
$ledger|$ledger_sha
$checkpoint|$checkpoint_sha
$roots|$roots_sha
$verified|$verified_sha
$packing_features|$packing_features_sha
EOF

    if ! grep -q "$checkpoint_sha" "$registry"; then
        echo "REGISTRY_ACTIVE_CHECKPOINT_DIFFERS=true" >>"$log"
        preflight_rc=1
    fi

    if [ "$preflight_rc" -ne 0 ]; then
        echo "STAGE_120F28_R10_R10_R1_R1_STATUS=FAIL"
        echo "REASON=GPU3_POLICY_PROBE_PREREQUISITE_DIFFERS"
        echo "GPU_USED=false"
        echo "MODEL_INFERENCE_STARTED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "PROJECT_CACHE_MODIFIED=false"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
        echo "LOG=$log"
        return 128
    fi

    # Observe physical GPU3. Never terminate or alter any existing process.
    if command -v nvidia-smi >/dev/null 2>&1; then
        {
            echo "=== GPU3 BEFORE ==="
            nvidia-smi -i 3
            echo
            echo "=== GPU3 COMPUTE APPS BEFORE ==="
            nvidia-smi --query-compute-apps=pid,process_name,used_memory \
                --format=csv,noheader 2>/dev/null || true
        } >"$gpu_before" 2>&1
    else
        echo "nvidia-smi unavailable" >"$gpu_before"
    fi

    local probe_rc=0
    CUDA_VISIBLE_DEVICES=3 \
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$workplan" "$historical_workplan" "$historical_commit" \
        "$roots" "$contexts" "$verified" "$packing_features" "$field" \
        "$scaffold_root" "$r10r9_report" "$checkpoint_sha" "$report" \
        >>"$log" 2>&1 <<'PY' || probe_rc=$?
import dataclasses
import gc
import json
import math
import statistics
import sys
import traceback
from pathlib import Path

import numpy as np

from foldbindrl.mcts.gpu3_wave_runtime import ActiveGPU3WaveInferenceAdapter
from foldbindrl.model.active_policy_value_provider import ActivePolicyValueProvider
from foldbindrl.mcts.packing_puct_executor import (
    DynamicPackingSampleEncoder,
    PackingPUCTTree,
)
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)

(
    project_s, workplan_s, historical_workplan_s, historical_commit_s,
    roots_s, contexts_s, verified_s, packing_features_s, field_s,
    scaffold_root_s, r10r9_s, checkpoint_sha, report_s,
) = sys.argv[1:]

project = Path(project_s)
workplan_p = Path(workplan_s)
historical_workplan_p = Path(historical_workplan_s)
historical_commit_p = Path(historical_commit_s)
roots_p = Path(roots_s)
contexts_p = Path(contexts_s)
verified_p = Path(verified_s)
packing_features_p = Path(packing_features_s)
field_p = Path(field_s)
scaffold_root = Path(scaffold_root_s)
r10r9_p = Path(r10r9_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def iter_fields(obj):
    seen = set()
    if dataclasses.is_dataclass(obj):
        for f in dataclasses.fields(obj):
            try:
                value = getattr(obj, f.name)
            except Exception:
                continue
            seen.add(f.name)
            yield f.name, value
    d = getattr(obj, "__dict__", None)
    if isinstance(d, dict):
        for name, value in d.items():
            if name not in seen:
                seen.add(name)
                yield name, value
    slots = getattr(type(obj), "__slots__", ())
    if isinstance(slots, str):
        slots = (slots,)
    for name in slots:
        name = str(name)
        if name in seen:
            continue
        try:
            value = getattr(obj, name)
        except Exception:
            continue
        seen.add(name)
        yield name, value


def as_numpy(value):
    if isinstance(value, np.ndarray):
        return value
    detach = getattr(value, "detach", None)
    if callable(detach):
        try:
            return value.detach().cpu().numpy()
        except Exception:
            pass
    if isinstance(value, (list, tuple)):
        try:
            arr = np.asarray(value)
            if arr.dtype.kind in "biuf":
                return arr
        except Exception:
            pass
    return None


def find_array(obj, token, prefix="", depth=0):
    matches = []
    if depth > 5:
        return matches
    for name, value in iter_fields(obj):
        path = f"{prefix}.{name}" if prefix else name
        arr = as_numpy(value)
        if arr is not None and token.lower() in path.lower():
            matches.append((path, arr))
        if depth < 5 and not isinstance(
            value, (str, bytes, int, float, bool, type(None), np.ndarray)
        ):
            if (
                type(value).__module__.startswith("foldbindrl")
                or dataclasses.is_dataclass(value)
            ):
                matches.extend(find_array(value, token, path, depth + 1))
    return matches


def select_l20(matches):
    if not matches:
        return None, None
    rows = list(matches)
    rows.sort(
        key=lambda x: (
            int(x[1].ndim >= 2 and x[1].shape[-1] == 20),
            x[1].size,
        ),
        reverse=True,
    )
    return rows[0]


def extract_committed_positions(node):
    history = getattr(node, "mutation_history", None)
    if history is None:
        return set(), []
    out = set()
    serial = []
    for item in history:
        serial.append(repr(item))
        if isinstance(item, dict):
            for key in ("position", "position_zero_based", "index"):
                if key in item:
                    out.add(int(item[key]))
                    break
        elif isinstance(item, (tuple, list)) and item:
            try:
                out.add(int(item[0]))
            except Exception:
                pass
        else:
            for key in ("position", "position_zero_based", "index"):
                if hasattr(item, key):
                    try:
                        out.add(int(getattr(item, key)))
                        break
                    except Exception:
                        pass
    return out, serial


def entropy_and_effective_support(prob):
    p = np.asarray(prob, dtype=np.float64).reshape(-1)
    p = p[np.isfinite(p) & (p > 0)]
    if p.size == 0:
        return 0.0, 0.0
    p = p / p.sum()
    h = float(-(p * np.log(p)).sum())
    return h, float(math.exp(h))


r10r9 = load(r10r9_p)
if r10r9.get("classification") != "EXACT_GPU3_POLICY_RUNTIME_CONTRACT_READY":
    raise SystemExit("F28_R10_R10_R1_R10_R9_CLASSIFICATION_DIFFERS")
if not r10r9.get("gpu_probe_contract_ready"):
    raise SystemExit("F28_R10_R10_R1_GPU_PROBE_CONTRACT_NOT_READY")
if not r10r9.get("encode_leaf_semantically_same"):
    raise SystemExit("F28_R10_R10_R1_ENCODE_LEAF_SEMANTICS_DIFFER")

workplan = load(workplan_p)
historical_workplan = load(historical_workplan_p)
historical_commit = load(historical_commit_p)
roots_doc = load(roots_p)
verified_doc = load(verified_p)

target_id = str(
    roots_doc.get("target_id")
    or workplan.get("target_id")
    or "pdl1_generic_v1"
)
if target_id != "pdl1_generic_v1":
    raise SystemExit("F28_R10_R10_R1_TARGET_ID_DIFFERS:" + target_id)

# Exact mixed 8+2 task authority.
primary_tasks = {str(x["root_id"]): x for x in workplan["tasks"]}
historical_tasks = {
    str(x["root_id"]): x for x in historical_workplan["tasks"]
}
historical_ids = {
    str(x["root_id"])
    for x in historical_commit["output_tree_snapshots"]
}
task_by_root = dict(primary_tasks)
for root_id in historical_ids:
    task_by_root[root_id] = historical_tasks[root_id]
if len(task_by_root) != 10:
    raise SystemExit(
        "F28_R10_R10_R1_CURRENT_TASK_COUNT_DIFFERS:"
        + str(len(task_by_root))
    )

root_by_id = {str(x["root_id"]): x for x in roots_doc["roots"]}
verified_by_id = {
    str(x["context_id"]): x for x in verified_doc["contexts"]
}

samples = load_real_packing_policy_value_samples(
    context_artifact=contexts_p,
    verified_context_artifact=verified_p,
    packing_seed_root_artifact=roots_p,
    packing_feature_artifact=packing_features_p,
    field_artifact=field_p,
    scaffold_root=scaffold_root,
)
sample_by_root = {}
for sample in samples:
    base = getattr(sample, "base", sample)
    rid = getattr(base, "root_id", None)
    if rid is None:
        rid = getattr(sample, "root_id", None)
    if rid is not None:
        sample_by_root[str(rid)] = sample

if not set(task_by_root) <= set(sample_by_root):
    raise SystemExit("F28_R10_R10_R1_SAMPLE_COVERAGE_DIFFERS")

initial_budget = int(roots_doc["config"]["initial_mcts_mutation_budget"])
encoder = DynamicPackingSampleEncoder(on_demand_mode=True)

# Exact audited encode_leaf semantics. Instead of guessing a runner helper API,
# reproduce the audited closure body directly through the public encoder method.
# R10_R9 proved both production runners have AST-identical encode semantics.
def encode_leaf(tree, node):
    initial_sample = sample_by_root[str(tree.task["root_id"])]
    return encoder.encode(
        initial_sample=initial_sample,
        parent_sequence=str(tree.root_record["parent_sequence"]),
        context=tree.context,
        node=node,
        initial_budget=initial_budget,
    )

# Fresh in-memory root trees only; no provider and no expand call.
trees = []
encoded_samples = []
root_ids = []
encode_rows = []

for root_id in sorted(task_by_root):
    task = task_by_root[root_id]
    root_record = root_by_id[root_id]
    context_id = str(task["context_id"])
    verified_context = verified_by_id[context_id]

    tree = PackingPUCTTree(
        task=task,
        root_record=root_record,
        verified_context=verified_context,
        maximum_branching=4,
        c_puct=1.5,
        packing_provider=None,
        static_geometry=None,
        maximum_on_demand_proposals=8,
    )

    encoded = encode_leaf(tree, tree.root)
    if encoded is None:
        raise RuntimeError(
            "encoder returned None for root " + root_id
        )

    legal_path, legal_mask = select_l20(
        find_array(encoded, "legal_action_mask")
    )
    packing_path, packing_mask = select_l20(
        find_array(encoded, "packing_action_mask")
    )

    if legal_mask is None:
        raise RuntimeError(
            "legal_action_mask unavailable for root " + root_id
        )

    committed, history_serial = extract_committed_positions(tree.root)

    trees.append(tree)
    encoded_samples.append(encoded)
    root_ids.append(root_id)
    encode_rows.append({
        "root_id": root_id,
        "context_id": context_id,
        "task_authority": (
            "HISTORICAL_CANARY"
            if root_id in historical_ids
            else "EXPANDED_WORKPLAN"
        ),
        "legal_mask_path": legal_path,
        "legal_action_count": int(
            np.count_nonzero(np.asarray(legal_mask) > 0)
        ),
        "packing_mask_path": packing_path,
        "packing_feature_positive_count": (
            None if packing_mask is None else
            int(np.count_nonzero(np.asarray(packing_mask) > 0))
        ),
        "committed_positions": sorted(committed),
        "mutation_history": history_serial,
    })

# Exact production active provider + adapter. CUDA_VISIBLE_DEVICES=3 maps
# production device cuda:0 to physical GPU3.
gpu_runtime = {}
try:
    import torch

    if not torch.cuda.is_available():
        raise RuntimeError("CUDA unavailable under CUDA_VISIBLE_DEVICES=3")

    gpu_runtime["cuda_visible_device_count"] = int(torch.cuda.device_count())
    gpu_runtime["cuda_device_name"] = torch.cuda.get_device_name(0)
    free_before, total_before = torch.cuda.mem_get_info(0)
    gpu_runtime["cuda_free_bytes_before"] = int(free_before)
    gpu_runtime["cuda_total_bytes"] = int(total_before)

    active = ActivePolicyValueProvider.load_active(
        project,
        target_id,
        device="cuda:0",
    )
    adapter = ActiveGPU3WaveInferenceAdapter(active)

    outputs = adapter.infer_batch(encoded_samples)
    if len(outputs) != len(encoded_samples):
        raise RuntimeError(
            "infer_batch output count differs: "
            f"{len(outputs)} != {len(encoded_samples)}"
        )

    free_after_infer, _ = torch.cuda.mem_get_info(0)
    gpu_runtime["cuda_free_bytes_after_infer"] = int(free_after_infer)

    per_root = []
    positive_counts = []
    legal_positive_counts = []
    top1_values = []
    top4_masses = []
    top8_masses = []
    entropy_values = []
    effective_support_values = []
    noncommitted_top8_counts = []
    illegal_mass_values = []
    raw_sums = []
    negative_counts = []

    for root_id, tree, encoded, enc_row, output in zip(
        root_ids, trees, encoded_samples, encode_rows, outputs
    ):
        policy, value = output
        arr = np.asarray(policy, dtype=np.float64)
        if arr.ndim < 2 or arr.shape[-1] != 20:
            raise RuntimeError(
                f"policy shape differs for {root_id}: {arr.shape}"
            )

        legal_path, legal_mask = select_l20(
            find_array(encoded, "legal_action_mask")
        )
        legal = np.asarray(legal_mask) > 0
        if legal.shape != arr.shape:
            raise RuntimeError(
                f"legal/policy shape differs for {root_id}: "
                f"{legal.shape} vs {arr.shape}"
            )

        finite = np.isfinite(arr)
        negative_count = int(np.count_nonzero(finite & (arr < 0)))
        positive_count = int(np.count_nonzero(finite & (arr > 0)))
        raw_sum = float(np.nansum(arr[finite]))

        # Adapter contract is expected to produce probabilities. For diagnostic
        # statistics normalize nonnegative mass without altering the returned
        # policy sent to the report.
        nonnegative = np.where(finite & (arr > 0), arr, 0.0)
        total_mass = float(nonnegative.sum())
        if total_mass <= 0:
            q = np.zeros_like(nonnegative)
        else:
            q = nonnegative / total_mass

        legal_positive_count = int(
            np.count_nonzero((q > 0) & legal)
        )
        legal_mass = float(q[legal].sum())
        illegal_mass = float(q[~legal].sum())

        flat = q.reshape(-1)
        order = np.argsort(-flat, kind="stable")
        positive_order = [
            int(i) for i in order if flat[int(i)] > 0
        ]

        top1 = float(flat[positive_order[0]]) if positive_order else 0.0
        top4_mass = float(
            sum(flat[i] for i in positive_order[:4])
        )
        top8_mass = float(
            sum(flat[i] for i in positive_order[:8])
        )

        h, eff = entropy_and_effective_support(q)

        committed, _ = extract_committed_positions(tree.root)
        top8 = []
        for flat_index in positive_order[:8]:
            position = int(flat_index // 20)
            amino_index = int(flat_index % 20)
            top8.append({
                "flat_index": flat_index,
                "position": position,
                "amino_acid_index": amino_index,
                "probability": float(flat[flat_index]),
                "legal": bool(legal.reshape(-1)[flat_index]),
                "committed_position": position in committed,
            })
        noncommitted_top8 = sum(
            not x["committed_position"] for x in top8
        )

        thresholds = {}
        for threshold in (1e-8, 1e-6, 1e-4, 1e-3, 1e-2):
            thresholds[str(threshold)] = int(
                np.count_nonzero(q >= threshold)
            )

        positive_counts.append(positive_count)
        legal_positive_counts.append(legal_positive_count)
        top1_values.append(top1)
        top4_masses.append(top4_mass)
        top8_masses.append(top8_mass)
        entropy_values.append(h)
        effective_support_values.append(eff)
        noncommitted_top8_counts.append(noncommitted_top8)
        illegal_mass_values.append(illegal_mass)
        raw_sums.append(raw_sum)
        negative_counts.append(negative_count)

        per_root.append({
            **enc_row,
            "policy_shape": list(arr.shape),
            "value": float(value),
            "policy_raw_sum": raw_sum,
            "policy_negative_count": negative_count,
            "policy_positive_count": positive_count,
            "legal_positive_policy_count": legal_positive_count,
            "legal_probability_mass": legal_mass,
            "illegal_probability_mass": illegal_mass,
            "top1_probability": top1,
            "top4_probability_mass": top4_mass,
            "top8_probability_mass": top8_mass,
            "entropy_nats": h,
            "effective_support_exp_entropy": eff,
            "positive_support_by_threshold": thresholds,
            "top8": top8,
            "top8_noncommitted_count": noncommitted_top8,
        })

    def med(values):
        return float(statistics.median(values)) if values else None

    median_positive = med(positive_counts)
    median_legal_positive = med(legal_positive_counts)
    median_top1 = med(top1_values)
    median_top4 = med(top4_masses)
    median_top8 = med(top8_masses)
    median_entropy = med(entropy_values)
    median_eff = med(effective_support_values)
    median_noncommitted_top8 = med(noncommitted_top8_counts)
    max_illegal_mass = max(illegal_mass_values) if illegal_mass_values else None
    max_negative = max(negative_counts) if negative_counts else None

    if max_negative and max_negative > 0:
        classification = "ADAPTER_OUTPUT_CONTAINS_NEGATIVE_VALUES_NOT_PROBABILITY_DISTRIBUTION"
        next_action = "AUDIT_ACTIVE_PROVIDER_OUTPUT_CONTRACT_BEFORE_BRANCHING_INFERENCE"
    elif median_positive is not None and median_positive <= 1:
        classification = "POLICY_OUTPUT_SUPPORT_COLLAPSES_TO_ONE_AT_ROOT"
        next_action = "AUDIT_POLICY_MASKING_OR_CHECKPOINT_TRAINING_CAUSING_SPARSE_SUPPORT"
    elif (
        median_noncommitted_top8 is not None
        and median_noncommitted_top8 < 4
    ):
        classification = "POLICY_TOP_RANKING_COLLAPSES_AFTER_COMMITTED_POSITION_FILTER"
        next_action = "AUDIT_COMMITTED_POSITION_POLICY_MASS_AND_PROPOSAL_ENUMERATION"
    elif (
        median_positive is not None
        and median_positive > 8
        and median_noncommitted_top8 is not None
        and median_noncommitted_top8 >= 4
    ):
        classification = "POLICY_SUPPORT_IS_BROAD_AND_COMMITTED_FILTER_DOES_NOT_EXPLAIN_SINGLE_CHILD"
        next_action = "PROBE_EPHEMERAL_EXPAND_WITH_EXACT_PRODUCTION_POLICY_PROBABILITIES"
    else:
        classification = "POLICY_SUPPORT_BEHAVIOR_INTERMEDIATE_OR_MIXED"
        next_action = "REVIEW_R10_R10_PER_ROOT_POLICY_SUPPORT"

    report = {
        "status": "PASS",
        "probe_mode": "GPU3_READ_ONLY_POLICY_SUPPORT",
        "target_id": target_id,
        "checkpoint_sha256": checkpoint_sha,
        "root_count": len(root_ids),
        "initial_budget": initial_budget,
        "policy_output_count": len(outputs),
        "median_policy_positive_count": median_positive,
        "median_legal_positive_policy_count": median_legal_positive,
        "median_top1_probability": median_top1,
        "median_top4_probability_mass": median_top4,
        "median_top8_probability_mass": median_top8,
        "median_entropy_nats": median_entropy,
        "median_effective_support_exp_entropy": median_eff,
        "median_top8_noncommitted_count": median_noncommitted_top8,
        "maximum_illegal_probability_mass": max_illegal_mass,
        "maximum_negative_policy_count": max_negative,
        "median_raw_policy_sum": med(raw_sums),
        "classification": classification,
        "next_action": next_action,
        "per_root": per_root,
        "gpu_runtime": gpu_runtime,
        "gpu_used": True,
        "model_inference_started": True,
        "tree_expand_called": False,
        "terminal_evaluation_started": False,
        "native_backup_started": False,
        "rl_replay_started": False,
        "training_started": False,
        "promotion_started": False,
        "production_code_modified": False,
        "project_cache_modified": False,
        "candidate_ledger_modified": False,
        "mcts_tree_artifact_modified": False,
    }
    report_p.write_text(
        json.dumps(report, sort_keys=True, indent=2) + "\n",
        encoding="utf-8",
    )

    print("F28_R10_R10_R1_GPU_PROBE=PASS")
    print("ROOT_COUNT=", len(root_ids))
    print("POLICY_OUTPUT_COUNT=", len(outputs))
    print("MEDIAN_POLICY_POSITIVE_COUNT=", median_positive)
    print("MEDIAN_LEGAL_POSITIVE_POLICY_COUNT=", median_legal_positive)
    print("MEDIAN_TOP1_PROBABILITY=", median_top1)
    print("MEDIAN_TOP4_PROBABILITY_MASS=", median_top4)
    print("MEDIAN_TOP8_PROBABILITY_MASS=", median_top8)
    print("MEDIAN_ENTROPY_NATS=", median_entropy)
    print("MEDIAN_EFFECTIVE_SUPPORT=", median_eff)
    print("MEDIAN_TOP8_NONCOMMITTED_COUNT=", median_noncommitted_top8)
    print("MAXIMUM_ILLEGAL_PROBABILITY_MASS=", max_illegal_mass)
    print("MAXIMUM_NEGATIVE_POLICY_COUNT=", max_negative)
    print("MEDIAN_RAW_POLICY_SUM=", med(raw_sums))
    print("CLASSIFICATION=", classification)
    print("NEXT_ACTION=", next_action)
    print("REPORT=", report_p)

finally:
    # Release only objects created by this process. Never inspect/kill external PIDs.
    for name in ("adapter", "active", "outputs"):
        if name in globals():
            try:
                del globals()[name]
            except Exception:
                pass
    gc.collect()
    try:
        import torch
        if torch.cuda.is_available():
            torch.cuda.empty_cache()
            torch.cuda.synchronize()
    except Exception:
        pass
PY

    if command -v nvidia-smi >/dev/null 2>&1; then
        {
            echo "=== GPU3 AFTER ==="
            nvidia-smi -i 3
            echo
            echo "=== GPU3 COMPUTE APPS AFTER ==="
            nvidia-smi --query-compute-apps=pid,process_name,used_memory \
                --format=csv,noheader 2>/dev/null || true
        } >"$gpu_after" 2>&1
    else
        echo "nvidia-smi unavailable" >"$gpu_after"
    fi

    if [ "$probe_rc" -ne 0 ]; then
        echo "STAGE_120F28_R10_R10_R1_R1_STATUS=FAIL"
        echo "REASON=GPU3_POLICY_SUPPORT_PROBE_RUNTIME_FAILED"
        echo "GPU_OBSERVED=true"
        echo "MODEL_GPU_EXECUTION_CONFIRMED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "PROJECT_CACHE_MODIFIED=false"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
        echo "TREE_EXPAND_CALLED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "RL_REPLAY_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "REPORT=$report"
        echo "LOG=$log"
        echo "GPU_BEFORE=$gpu_before"
        echo "GPU_AFTER=$gpu_after"
        return 128
    fi

    # Single JSON summary path: avoids fragile eval/python -c shell quoting.
    "$python_bin" - "$report" "$log" "$gpu_before" "$gpu_after" <<'PY'
import json
import sys

report, log, gpu_before, gpu_after = sys.argv[1:]
d = json.load(open(report))

print("STAGE_120F28_R10_R10_R1_R1_STATUS=PASS")
print("PROBE_MODE=GPU3_READ_ONLY_POLICY_SUPPORT")
print("CHECKPOINT_SHA256=" + str(d["checkpoint_sha256"]))
print("ROOT_COUNT=" + str(d["root_count"]))
print("POLICY_OUTPUT_COUNT=" + str(d["policy_output_count"]))
print("MEDIAN_POLICY_POSITIVE_COUNT=" + str(d["median_policy_positive_count"]))
print("MEDIAN_LEGAL_POSITIVE_POLICY_COUNT=" + str(d["median_legal_positive_policy_count"]))
print("MEDIAN_TOP1_PROBABILITY=" + str(d["median_top1_probability"]))
print("MEDIAN_TOP4_PROBABILITY_MASS=" + str(d["median_top4_probability_mass"]))
print("MEDIAN_TOP8_PROBABILITY_MASS=" + str(d["median_top8_probability_mass"]))
print("MEDIAN_ENTROPY_NATS=" + str(d["median_entropy_nats"]))
print("MEDIAN_EFFECTIVE_SUPPORT=" + str(d["median_effective_support_exp_entropy"]))
print("MEDIAN_TOP8_NONCOMMITTED_COUNT=" + str(d["median_top8_noncommitted_count"]))
print("MAXIMUM_ILLEGAL_PROBABILITY_MASS=" + str(d["maximum_illegal_probability_mass"]))
print("MAXIMUM_NEGATIVE_POLICY_COUNT=" + str(d["maximum_negative_policy_count"]))
print("MEDIAN_RAW_POLICY_SUM=" + str(d["median_raw_policy_sum"]))
print("CLASSIFICATION=" + str(d["classification"]))
print("NEXT=" + str(d["next_action"]))
print("GPU_OBSERVED=true")
print("MODEL_GPU_EXECUTION_CONFIRMED=true")
print("MODEL_INFERENCE_STARTED=true")
print("TREE_EXPAND_CALLED=false")
print("PRODUCTION_CODE_MODIFIED=false")
print("PROJECT_CACHE_MODIFIED=false")
print("CANDIDATE_LEDGER_UNCHANGED=true")
print("MCTS_TREE_ARTIFACT_MODIFIED=false")
print("TERMINAL_EVALUATION_STARTED=false")
print("NATIVE_BACKUP_STARTED=false")
print("RL_REPLAY_STARTED=false")
print("TRAINING_STARTED=false")
print("PROMOTION_STARTED=false")
print("ACTIVE_CHECKPOINT_UNCHANGED=true")
print("REPORT=" + report)
print("LOG=" + log)
print("GPU_BEFORE=" + gpu_before)
print("GPU_AFTER=" + gpu_after)
PY
}

main "$@"
