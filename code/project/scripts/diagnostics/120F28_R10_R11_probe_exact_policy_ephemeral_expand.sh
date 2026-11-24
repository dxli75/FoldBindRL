#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R11
# Exact-production-policy -> ephemeral expand boundary probe.
#
# Purpose
# -------
# R10_R10_R1 proved that the frozen Generation-3 policy is broad:
#   median positive support ~892.5 actions,
#   median top-8 noncommitted actions = 8,
#   illegal policy mass = 0.
#
# This stage now feeds the EXACT production policy probabilities into a NEW
# in-memory PackingPUCTTree using the EXACT historical search-time on-demand
# packing authority (8 rotamers / cumulative probability 0.95).
#
# It answers:
#   1) Does PackingPUCTTree.expand(root, real_policy) create >=4 children?
#   2) How many ranked proposals actually reach provider.evaluate()?
#   3) Of provider calls, how many are feasible/infeasible/exceptions?
#   4) Does every feasible provider return become a child?
#   5) If root-level expansion is healthy, should diagnosis move to historical
#      deeper-node / wave-state / snapshot-restoration behavior?
#
# Safety
# ------
# - Uses CUDA_VISIBLE_DEVICES=3 for ONE policy inference batch only.
# - Releases the active model immediately after numpy probabilities are produced.
# - Never kills or alters external GPU processes.
# - Creates only NEW in-memory trees.
# - Persistent packing cache is redirected to /tmp/a_x and removed on exit.
# - Never writes project content-addressed caches, tree snapshots, ledger,
#   terminal evaluation, native backup, replay, training, or promotion.
# - No src/foldbindrl modification.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R11_probe_exact_policy_ephemeral_expand.sh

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
    local rotamer_sha=090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9
    local geometry_sha=2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9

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
    local rotamer="$project/cache/rotamer_index_manifests/$rotamer_sha.json"
    local geometry="$project/cache/sidechain_geometry_source_audits/$geometry_sha.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"

    local r10r10_report="$log_root/120F28_R10_R10_R1_R1_gpu3_policy_support.json"

    local report="$log_root/120F28_R10_R11_exact_policy_ephemeral_expand.json"
    local log="$log_root/120F28_R10_R11_exact_policy_ephemeral_expand.log"
    local gpu_before="$log_root/120F28_R10_R11_gpu_before.txt"
    local gpu_after="$log_root/120F28_R10_R11_gpu_after.txt"
    local temp_cache="$log_root/120F28_R10_R11_ephemeral_packing_cache"

    mkdir -p "$log_root"
    rm -rf "$temp_cache"
    mkdir -p "$temp_cache"
    : >"$log"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$checkpoint" \
        "$registry" "$roots" "$contexts" "$verified" "$packing_features" \
        "$field" "$rotamer" "$geometry" "$scaffold_root" "$receptor" \
        "$r10r10_report"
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
$rotamer|$rotamer_sha
$geometry|$geometry_sha
EOF

    if ! grep -q "$checkpoint_sha" "$registry"; then
        echo "REGISTRY_ACTIVE_CHECKPOINT_DIFFERS=true" >>"$log"
        preflight_rc=1
    fi

    if [ "$preflight_rc" -ne 0 ]; then
        rm -rf "$temp_cache"
        echo "STAGE_120F28_R10_R11_STATUS=FAIL"
        echo "REASON=EXACT_POLICY_EPHEMERAL_EXPAND_PREREQUISITE_DIFFERS"
        echo "GPU_OBSERVED=false"
        echo "MODEL_INFERENCE_STARTED=false"
        echo "TREE_EXPAND_CALLED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "PROJECT_CACHE_MODIFIED=false"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
        echo "TEMP_CACHE_REMOVED=true"
        echo "LOG=$log"
        return 128
    fi

    # Capacity-aware preflight. Observe only; never terminate external work.
    local free_mib=""
    if command -v nvidia-smi >/dev/null 2>&1; then
        {
            echo "=== GPU3 BEFORE ==="
            nvidia-smi -i 3
            echo
            echo "=== GPU3 COMPUTE APPS BEFORE ==="
            nvidia-smi --query-compute-apps=pid,process_name,used_memory \
                --format=csv,noheader 2>/dev/null || true
        } >"$gpu_before" 2>&1

        free_mib="$(
            nvidia-smi -i 3 --query-gpu=memory.free \
                --format=csv,noheader,nounits 2>/dev/null \
                | head -1 | tr -d ' '
        )"

        if ! [[ "$free_mib" =~ ^[0-9]+$ ]]; then
            echo "GPU3_FREE_MEMORY_QUERY_FAILED=true" >>"$log"
            rm -rf "$temp_cache"
            echo "STAGE_120F28_R10_R11_STATUS=FAIL"
            echo "REASON=GPU3_FREE_MEMORY_QUERY_FAILED"
            echo "GPU_OBSERVED=true"
            echo "MODEL_INFERENCE_STARTED=false"
            echo "TREE_EXPAND_CALLED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "PROJECT_CACHE_MODIFIED=false"
            echo "TEMP_CACHE_REMOVED=true"
            echo "LOG=$log"
            return 128
        fi

        # The policy-value model is small relative to structure models, but do
        # not load it if physical GPU3 has less than 2 GiB free.
        if [ "$free_mib" -lt 2048 ]; then
            echo "GPU3_FREE_MIB=$free_mib" >>"$log"
            rm -rf "$temp_cache"
            echo "STAGE_120F28_R10_R11_STATUS=FAIL"
            echo "REASON=GPU3_CAPACITY_PREFLIGHT_INSUFFICIENT"
            echo "GPU3_FREE_MIB=$free_mib"
            echo "GPU_OBSERVED=true"
            echo "MODEL_INFERENCE_STARTED=false"
            echo "TREE_EXPAND_CALLED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "PROJECT_CACHE_MODIFIED=false"
            echo "TEMP_CACHE_REMOVED=true"
            echo "LOG=$log"
            return 128
        fi
    else
        echo "nvidia-smi unavailable" >"$gpu_before"
    fi

    local probe_rc=0
    CUDA_VISIBLE_DEVICES=3 \
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$wave2" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" \
        "$roots" "$contexts" "$verified" "$packing_features" "$field" \
        "$rotamer" "$geometry" "$scaffold_root" "$receptor" \
        "$checkpoint_sha" "$r10r10_report" "$temp_cache" "$report" \
        >>"$log" 2>&1 <<'PY' || probe_rc=$?
import dataclasses
import gc
import json
import math
import statistics
import sys
import traceback
from collections import Counter
from pathlib import Path

import numpy as np

from foldbindrl.mcts.gpu3_wave_runtime import ActiveGPU3WaveInferenceAdapter
from foldbindrl.model.active_policy_value_provider import ActivePolicyValueProvider
from foldbindrl.mcts.packing_puct_executor import (
    DynamicPackingSampleEncoder,
    PackingPUCTTree,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


(
    project_s, wave2_s, f27_s, workplan_s,
    historical_workplan_s, historical_commit_s, ledger_s,
    roots_s, contexts_s, verified_s, packing_features_s, field_s,
    rotamer_s, geometry_s, scaffold_root_s, receptor_s,
    checkpoint_sha, r10r10_s, temp_cache_s, report_s,
) = sys.argv[1:]

project = Path(project_s)
wave2_p = Path(wave2_s)
f27_p = Path(f27_s)
workplan_p = Path(workplan_s)
historical_workplan_p = Path(historical_workplan_s)
historical_commit_p = Path(historical_commit_s)
ledger_p = Path(ledger_s)
roots_p = Path(roots_s)
contexts_p = Path(contexts_s)
verified_p = Path(verified_s)
packing_features_p = Path(packing_features_s)
field_p = Path(field_s)
rotamer_p = Path(rotamer_s)
geometry_p = Path(geometry_s)
scaffold_root = Path(scaffold_root_s)
receptor = Path(receptor_s)
r10r10_p = Path(r10r10_s)
temp_cache = Path(temp_cache_s)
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


def result_summary(value):
    row = {
        "type": type(value).__name__,
        "repr": repr(value)[:1400],
    }
    keys = (
        "accepted", "feasible", "is_feasible", "valid", "success",
        "status", "reason", "decision", "packing_score",
    )
    if isinstance(value, dict):
        for key in keys:
            if key in value:
                v = value[key]
                row[key] = (
                    v if isinstance(v, (str, int, float, bool, type(None)))
                    else repr(v)
                )
    else:
        for key in keys:
            if hasattr(value, key):
                try:
                    v = getattr(value, key)
                    row[key] = (
                        v if isinstance(v, (str, int, float, bool, type(None)))
                        else repr(v)
                    )
                except Exception:
                    pass
    return row


class SpyProvider:
    def __init__(self, inner):
        self.inner = inner
        self.calls = []

    def __getattr__(self, name):
        value = getattr(self.inner, name)
        if not callable(value):
            return value

        def wrapped(*args, **kwargs):
            rec = {
                "method": name,
                "args": [repr(v)[:900] for v in args],
                "kwargs": {
                    str(k): repr(v)[:900] for k, v in kwargs.items()
                },
            }
            try:
                out = value(*args, **kwargs)
                rec["outcome"] = "RETURN"
                rec["result"] = result_summary(out)
                self.calls.append(rec)
                return out
            except Exception as exc:
                rec["outcome"] = "EXCEPTION"
                rec["exception_type"] = type(exc).__name__
                rec["exception"] = str(exc)
                self.calls.append(rec)
                raise

        return wrapped


def committed_positions(node):
    history = getattr(node, "mutation_history", None)
    if history is None:
        return set()
    out = set()
    for item in history:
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
    return out


def feasible_from_summary(call):
    if call.get("outcome") != "RETURN":
        return None
    result = call.get("result", {})
    for key in ("feasible", "is_feasible", "accepted", "valid", "success"):
        if key in result and isinstance(result[key], bool):
            return bool(result[key])
    text = str(result.get("repr", ""))
    if "feasible=True" in text:
        return True
    if "feasible=False" in text:
        return False
    return None


def median(values):
    values = list(values)
    return float(statistics.median(values)) if values else None


wave2 = load(wave2_p)
workplan = load(workplan_p)
historical_workplan = load(historical_workplan_p)
historical_commit = load(historical_commit_p)
roots_doc = load(roots_p)
verified_doc = load(verified_p)
r10r10 = load(r10r10_p)

if r10r10.get("classification") != \
        "POLICY_SUPPORT_IS_BROAD_AND_COMMITTED_FILTER_DOES_NOT_EXPLAIN_SINGLE_CHILD":
    raise SystemExit("F28_R10_R11_R10_R10_CLASSIFICATION_DIFFERS")
if r10r10.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R10_R11_R10_R10_CHECKPOINT_DIFFERS")
if wave2.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R10_R11_WAVE2_CHECKPOINT_DIFFERS")

# Current authority = 8 expanded tasks + 2 historical tasks.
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
        "F28_R10_R11_CURRENT_TASK_COUNT_DIFFERS:"
        + str(len(task_by_root))
    )

root_by_id = {
    str(x["root_id"]): x for x in roots_doc["roots"]
}
verified_by_id = {
    str(x["context_id"]): x for x in verified_doc["contexts"]
}
if not set(task_by_root) <= set(root_by_id):
    raise SystemExit("F28_R10_R11_ROOT_COVERAGE_DIFFERS")

# Exact real root-level samples.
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
    root_id = getattr(base, "root_id", None)
    if root_id is None:
        root_id = getattr(sample, "root_id", None)
    if root_id is not None:
        sample_by_root[str(root_id)] = sample
if not set(task_by_root) <= set(sample_by_root):
    raise SystemExit("F28_R10_R11_SAMPLE_COVERAGE_DIFFERS")

initial_budget = int(
    roots_doc["config"]["initial_mcts_mutation_budget"]
)
encoder = DynamicPackingSampleEncoder(on_demand_mode=True)

# Build new in-memory root trees without packing providers solely for encoding.
encoding_trees = []
encoded_samples = []
ordered_root_ids = []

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
    encoded = encoder.encode(
        initial_sample=sample_by_root[root_id],
        parent_sequence=str(root_record["parent_sequence"]),
        context=tree.context,
        node=tree.root,
        initial_budget=initial_budget,
    )
    if encoded is None:
        raise RuntimeError(
            "DynamicPackingSampleEncoder returned None for " + root_id
        )
    encoding_trees.append(tree)
    encoded_samples.append(encoded)
    ordered_root_ids.append(root_id)

# Exact frozen active Generation-3 inference.
import torch

gpu_runtime = {
    "cuda_visible_device_count": int(torch.cuda.device_count()),
}
if not torch.cuda.is_available():
    raise RuntimeError("CUDA unavailable under CUDA_VISIBLE_DEVICES=3")
gpu_runtime["cuda_device_name"] = torch.cuda.get_device_name(0)
free_before, total_before = torch.cuda.mem_get_info(0)
gpu_runtime["cuda_free_bytes_before_load"] = int(free_before)
gpu_runtime["cuda_total_bytes"] = int(total_before)

active = ActivePolicyValueProvider.load_active(
    project,
    "pdl1_generic_v1",
    device="cuda:0",
)
adapter = ActiveGPU3WaveInferenceAdapter(active)
outputs = adapter.infer_batch(encoded_samples)

if len(outputs) != len(ordered_root_ids):
    raise RuntimeError(
        "policy output count differs: "
        f"{len(outputs)} != {len(ordered_root_ids)}"
    )

adapter_stats = dict(adapter.statistics())
checkpoint_loaded = str(
    getattr(adapter, "checkpoint_sha256", "")
)
if checkpoint_loaded != checkpoint_sha:
    raise RuntimeError(
        "active adapter checkpoint differs: "
        + checkpoint_loaded
    )

# Materialize numpy policies, then release only model objects created here.
policy_by_root = {}
value_by_root = {}
for root_id, output in zip(ordered_root_ids, outputs):
    policy, scalar = output
    policy_by_root[root_id] = np.asarray(
        policy, dtype=np.float64
    ).copy()
    value_by_root[root_id] = float(scalar)

del outputs
del adapter
del active
gc.collect()
torch.cuda.empty_cache()
torch.cuda.synchronize()
free_after_release, _ = torch.cuda.mem_get_info(0)
gpu_runtime["cuda_free_bytes_after_model_release"] = int(
    free_after_release
)

# Exact historical 8/.95 search-time packing authority.
resolver = StaticGeometryResolver(
    project_root=project,
    context_artifact=contexts_p,
    verified_context_artifact=verified_p,
    field_artifact=field_p,
    scaffold_root=scaffold_root,
    receptor_path=receptor,
)
raw_provider = BBDepOnDemandPackingProvider(
    project_root=project,
    resolver=resolver,
    context_artifact=contexts_p,
    verified_context_artifact=verified_p,
    index_artifact=rotamer_p,
    geometry_audit_artifact=geometry_p,
    config=OnDemandRotamerPackingConfig(
        maximum_candidates_per_amino_acid=8,
        cumulative_probability=0.95,
    ),
)
temp_provider = PersistentOnDemandPackingProvider(
    raw_provider,
    cache_root=temp_cache,
)
spy = SpyProvider(temp_provider)

rows = []
all_calls = []

for root_id in ordered_root_ids:
    row = {
        "root_id": root_id,
        "task_authority": (
            "HISTORICAL_CANARY"
            if root_id in historical_ids
            else "EXPANDED_WORKPLAN"
        ),
    }
    before_calls = len(spy.calls)

    try:
        task = task_by_root[root_id]
        root_record = root_by_id[root_id]
        context_id = str(task["context_id"])
        verified_context = verified_by_id[context_id]
        static_geometry = resolver.resolve(context_id)

        policy = policy_by_root[root_id]
        sample = sample_by_root[root_id]
        legal_path, legal_mask = select_l20(
            find_array(sample, "legal_action_mask")
        )
        if legal_mask is None:
            raise RuntimeError("legal_action_mask not found")
        legal = np.asarray(legal_mask) > 0

        if policy.shape != legal.shape:
            raise RuntimeError(
                "policy/legal shape differs: "
                f"{policy.shape} vs {legal.shape}"
            )
        if not np.isfinite(policy).all() or (policy < 0).any():
            raise RuntimeError("policy contains invalid values")
        if float(policy.sum()) <= 0.0:
            raise RuntimeError("policy has zero mass")

        committed = committed_positions(
            encoding_trees[ordered_root_ids.index(root_id)].root
        )

        flat = policy.reshape(-1)
        order = np.argsort(-flat, kind="stable")
        ranked_positive = [
            int(i) for i in order
            if flat[int(i)] > 0.0
        ]

        top8 = []
        for flat_index in ranked_positive[:8]:
            pos = int(flat_index // 20)
            aa = int(flat_index % 20)
            top8.append({
                "rank": len(top8) + 1,
                "flat_index": flat_index,
                "position": pos,
                "amino_acid_index": aa,
                "probability": float(flat[flat_index]),
                "legal": bool(
                    legal.reshape(-1)[flat_index]
                ),
                "committed_position": pos in committed,
            })

        tree = PackingPUCTTree(
            task=task,
            root_record=root_record,
            verified_context=verified_context,
            maximum_branching=4,
            c_puct=1.5,
            packing_provider=spy,
            static_geometry=static_geometry,
            maximum_on_demand_proposals=8,
        )

        children_before = len(tree.root.children)
        expanded_before = bool(tree.root.expanded)

        tree.expand(tree.root, policy)

        children_after = len(tree.root.children)
        expanded_after = bool(tree.root.expanded)

        child_rows = []
        if isinstance(tree.root.children, dict):
            for key, child in tree.root.children.items():
                child_rows.append({
                    "key": repr(key),
                    "node_id": str(
                        getattr(
                            child,
                            "node_id",
                            getattr(child, "id", ""),
                        )
                    ),
                    "sequence": str(
                        getattr(child, "sequence", "")
                    ),
                    "expanded": bool(
                        getattr(child, "expanded", False)
                    ),
                    "visits": int(
                        getattr(child, "visits", 0)
                    ),
                })

        row.update({
            "outcome": "RETURN",
            "context_id": context_id,
            "policy_shape": list(policy.shape),
            "policy_sum": float(policy.sum()),
            "policy_positive_count": int(
                np.count_nonzero(policy > 0)
            ),
            "legal_mask_path": legal_path,
            "legal_action_count": int(
                np.count_nonzero(legal)
            ),
            "top8": top8,
            "top8_noncommitted_count": int(
                sum(not x["committed_position"] for x in top8)
            ),
            "value": value_by_root[root_id],
            "children_before": children_before,
            "children_after": children_after,
            "root_expanded_before": expanded_before,
            "root_expanded_after": expanded_after,
            "child_nodes": child_rows,
        })

    except Exception as exc:
        row.update({
            "outcome": "EXCEPTION",
            "exception_type": type(exc).__name__,
            "exception": str(exc),
            "traceback": traceback.format_exc(),
        })

    calls = spy.calls[before_calls:]
    feasible_count = sum(
        feasible_from_summary(c) is True for c in calls
    )
    infeasible_count = sum(
        feasible_from_summary(c) is False for c in calls
    )
    unknown_feasibility_count = sum(
        feasible_from_summary(c) is None
        and c.get("outcome") == "RETURN"
        for c in calls
    )
    exception_call_count = sum(
        c.get("outcome") == "EXCEPTION" for c in calls
    )

    row["provider_call_count"] = len(calls)
    row["provider_feasible_count"] = feasible_count
    row["provider_infeasible_count"] = infeasible_count
    row["provider_unknown_feasibility_count"] = (
        unknown_feasibility_count
    )
    row["provider_exception_call_count"] = exception_call_count
    row["provider_calls"] = calls

    all_calls.extend(calls)
    rows.append(row)

success_rows = [
    row for row in rows
    if row.get("outcome") == "RETURN"
]
exception_rows = [
    row for row in rows
    if row.get("outcome") == "EXCEPTION"
]

provider_calls = [
    row["provider_call_count"] for row in success_rows
]
provider_feasible = [
    row["provider_feasible_count"] for row in success_rows
]
provider_infeasible = [
    row["provider_infeasible_count"] for row in success_rows
]
children = [
    row["children_after"] for row in success_rows
]
top8_noncommitted = [
    row["top8_noncommitted_count"] for row in success_rows
]

total_feasible = sum(provider_feasible)
total_children = sum(children)
total_provider_calls = sum(provider_calls)

all_feasible_equal_children = (
    total_feasible == total_children
)

method_counts = Counter(
    call["method"] for call in all_calls
)
outcome_counts = Counter(
    call["outcome"] for call in all_calls
)
result_status_counts = Counter()
for call in all_calls:
    feasibility = feasible_from_summary(call)
    if call.get("outcome") == "EXCEPTION":
        key = (
            "EXCEPTION:"
            + call.get("exception_type", "UNKNOWN")
        )
    elif feasibility is True:
        key = "feasible=True"
    elif feasibility is False:
        key = "feasible=False"
    else:
        key = "RETURN_FEASIBILITY_UNKNOWN"
    result_status_counts[key] += 1

median_calls = median(provider_calls)
median_feasible = median(provider_feasible)
median_infeasible = median(provider_infeasible)
median_children = median(children)
median_top8_noncommitted = median(top8_noncommitted)

roots_with_four_children = sum(
    row.get("children_after", -1) >= 4
    for row in success_rows
)
roots_with_one_child = sum(
    row.get("children_after", -1) == 1
    for row in success_rows
)
roots_with_zero_children = sum(
    row.get("children_after", -1) == 0
    for row in success_rows
)
roots_provider_calls_ge4 = sum(
    row.get("provider_call_count", 0) >= 4
    for row in success_rows
)

if len(exception_rows) == len(rows):
    classification = \
        "EXACT_POLICY_EPHEMERAL_EXPAND_RUNTIME_EXCEPTION"
    next_action = \
        "REVIEW_R10_R11_EXCEPTION_BEFORE_ANY_SOURCE_CHANGE"
elif (
    median_children is not None
    and median_children >= 4
    and median_calls is not None
    and median_calls >= 4
):
    classification = \
        "ROOT_LEVEL_EXPAND_IS_HEALTHY_WITH_EXACT_PRODUCTION_POLICY"
    next_action = \
        "AUDIT_HISTORICAL_DEEPER_NODE_OR_WAVE_STATE_BRANCHING_COLLAPSE"
elif (
    median_calls is not None
    and median_calls < 4
    and median_top8_noncommitted is not None
    and median_top8_noncommitted >= 4
):
    classification = \
        "EXACT_POLICY_PROPOSALS_ARE_LOST_BEFORE_PACKING_PROVIDER"
    next_action = \
        "INSTRUMENT_RANKED_PROPOSAL_TRAVERSAL_AND_PRE_PROVIDER_GUARDS"
elif (
    median_calls is not None
    and median_calls >= 4
    and median_feasible is not None
    and median_feasible < 4
):
    classification = \
        "EXACT_POLICY_TOP_ACTIONS_ARE_LIMITED_BY_PACKING_FEASIBILITY"
    next_action = \
        "AUDIT_POLICY_PACKING_PHYSICS_ALIGNMENT_ON_REAL_TOP_ACTIONS"
elif (
    not all_feasible_equal_children
):
    classification = \
        "POST_PROVIDER_FEASIBLE_CHILD_CREATION_LOSS_PRESENT"
    next_action = \
        "AUDIT_POST_PROVIDER_CHILD_DEDUP_OR_WRITE_CONTROL_FLOW"
else:
    classification = \
        "EXACT_POLICY_EPHEMERAL_EXPAND_BEHAVIOR_MIXED"
    next_action = \
        "REVIEW_R10_R11_PER_ROOT_DIAGNOSTICS"

report = {
    "status": "PASS",
    "probe_mode":
        "GPU3_POLICY_INFERENCE_PLUS_CPU_EPHEMERAL_EXACT_EXPAND",
    "wave2_sha256": wave2_p.stem,
    "source_f27_commit_sha256": f27_p.stem,
    "candidate_ledger_sha256": ledger_p.stem,
    "checkpoint_sha256": checkpoint_sha,
    "root_probe_count": len(rows),
    "successful_expand_root_count": len(success_rows),
    "expand_exception_root_count": len(exception_rows),
    "maximum_branching": 4,
    "maximum_on_demand_proposals": 8,
    "packing_rotamer_candidate_limit": 8,
    "packing_cumulative_probability": 0.95,
    "adapter_statistics": adapter_stats,
    "gpu_runtime": gpu_runtime,
    "median_provider_call_count": median_calls,
    "median_provider_feasible_count": median_feasible,
    "median_provider_infeasible_count": median_infeasible,
    "median_children_created": median_children,
    "median_top8_noncommitted_count":
        median_top8_noncommitted,
    "total_provider_call_count": total_provider_calls,
    "total_provider_feasible_count": total_feasible,
    "total_children_created": total_children,
    "all_feasible_provider_returns_equal_children":
        all_feasible_equal_children,
    "roots_with_provider_calls_ge4":
        roots_provider_calls_ge4,
    "roots_with_four_or_more_children":
        roots_with_four_children,
    "roots_with_one_child": roots_with_one_child,
    "roots_with_zero_children": roots_with_zero_children,
    "provider_method_counts": dict(method_counts),
    "provider_outcome_counts": dict(outcome_counts),
    "provider_result_status_counts":
        dict(result_status_counts),
    "classification": classification,
    "next_action": next_action,
    "per_root": rows,
    "gpu_observed": True,
    "model_gpu_execution_confirmed": True,
    "model_inference_started": True,
    "model_released_before_expand": True,
    "tree_expand_called": True,
    "production_code_modified": False,
    "project_cache_modified": False,
    "candidate_ledger_modified": False,
    "mcts_tree_artifact_modified": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "rl_replay_started": False,
    "training_started": False,
    "promotion_started": False,
}
report_p.write_text(
    json.dumps(report, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F28_R10_R11_PROBE=PASS")
print("ROOT_PROBE_COUNT=", len(rows))
print("SUCCESSFUL_EXPAND_ROOT_COUNT=", len(success_rows))
print("EXPAND_EXCEPTION_ROOT_COUNT=", len(exception_rows))
print("MEDIAN_PROVIDER_CALL_COUNT=", median_calls)
print("MEDIAN_PROVIDER_FEASIBLE_COUNT=", median_feasible)
print("MEDIAN_PROVIDER_INFEASIBLE_COUNT=", median_infeasible)
print("MEDIAN_CHILDREN_CREATED=", median_children)
print(
    "MEDIAN_TOP8_NONCOMMITTED_COUNT=",
    median_top8_noncommitted,
)
print("TOTAL_PROVIDER_CALL_COUNT=", total_provider_calls)
print("TOTAL_PROVIDER_FEASIBLE_COUNT=", total_feasible)
print("TOTAL_CHILDREN_CREATED=", total_children)
print(
    "ALL_FEASIBLE_PROVIDER_RETURNS_EQUAL_CHILDREN=",
    all_feasible_equal_children,
)
print(
    "ROOTS_WITH_PROVIDER_CALLS_GE4=",
    roots_provider_calls_ge4,
)
print(
    "ROOTS_WITH_FOUR_OR_MORE_CHILDREN=",
    roots_with_four_children,
)
print("ROOTS_WITH_ONE_CHILD=", roots_with_one_child)
print("ROOTS_WITH_ZERO_CHILDREN=", roots_with_zero_children)
print(
    "PROVIDER_METHOD_COUNTS=",
    json.dumps(dict(method_counts), sort_keys=True),
)
print(
    "PROVIDER_OUTCOME_COUNTS=",
    json.dumps(dict(outcome_counts), sort_keys=True),
)
print(
    "PROVIDER_RESULT_STATUS_COUNTS=",
    json.dumps(dict(result_status_counts), sort_keys=True),
)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    # Remove the temporary packing cache regardless of probe outcome.
    rm -rf "$temp_cache"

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
        echo "STAGE_120F28_R10_R11_STATUS=FAIL"
        echo "REASON=EXACT_POLICY_EPHEMERAL_EXPAND_RUNTIME_FAILED"
        echo "GPU_OBSERVED=true"
        echo "MODEL_INFERENCE_MAY_HAVE_STARTED=true"
        echo "TREE_EXPAND_MAY_HAVE_STARTED=true"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "PROJECT_CACHE_MODIFIED=false"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "RL_REPLAY_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "PROMOTION_STARTED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TEMP_CACHE_REMOVED=true"
        echo "REPORT=$report"
        echo "LOG=$log"
        echo "GPU_BEFORE=$gpu_before"
        echo "GPU_AFTER=$gpu_after"
        return 128
    fi

    "$python_bin" - "$report" "$log" "$gpu_before" "$gpu_after" <<'PY'
import json
import sys

report, log, gpu_before, gpu_after = sys.argv[1:]
d = json.load(open(report))

print("STAGE_120F28_R10_R11_STATUS=PASS")
print("PROBE_MODE=" + str(d["probe_mode"]))
print("CHECKPOINT_SHA256=" + str(d["checkpoint_sha256"]))
print("ROOT_PROBE_COUNT=" + str(d["root_probe_count"]))
print(
    "SUCCESSFUL_EXPAND_ROOT_COUNT="
    + str(d["successful_expand_root_count"])
)
print(
    "EXPAND_EXCEPTION_ROOT_COUNT="
    + str(d["expand_exception_root_count"])
)
print(
    "MEDIAN_PROVIDER_CALL_COUNT="
    + str(d["median_provider_call_count"])
)
print(
    "MEDIAN_PROVIDER_FEASIBLE_COUNT="
    + str(d["median_provider_feasible_count"])
)
print(
    "MEDIAN_PROVIDER_INFEASIBLE_COUNT="
    + str(d["median_provider_infeasible_count"])
)
print(
    "MEDIAN_CHILDREN_CREATED="
    + str(d["median_children_created"])
)
print(
    "MEDIAN_TOP8_NONCOMMITTED_COUNT="
    + str(d["median_top8_noncommitted_count"])
)
print(
    "TOTAL_PROVIDER_CALL_COUNT="
    + str(d["total_provider_call_count"])
)
print(
    "TOTAL_PROVIDER_FEASIBLE_COUNT="
    + str(d["total_provider_feasible_count"])
)
print(
    "TOTAL_CHILDREN_CREATED="
    + str(d["total_children_created"])
)
print(
    "ALL_FEASIBLE_PROVIDER_RETURNS_EQUAL_CHILDREN="
    + str(d["all_feasible_provider_returns_equal_children"])
)
print(
    "ROOTS_WITH_PROVIDER_CALLS_GE4="
    + str(d["roots_with_provider_calls_ge4"])
)
print(
    "ROOTS_WITH_FOUR_OR_MORE_CHILDREN="
    + str(d["roots_with_four_or_more_children"])
)
print(
    "ROOTS_WITH_ONE_CHILD="
    + str(d["roots_with_one_child"])
)
print(
    "ROOTS_WITH_ZERO_CHILDREN="
    + str(d["roots_with_zero_children"])
)
print(
    "PROVIDER_METHOD_COUNTS="
    + json.dumps(d["provider_method_counts"], sort_keys=True)
)
print(
    "PROVIDER_RESULT_STATUS_COUNTS="
    + json.dumps(
        d["provider_result_status_counts"],
        sort_keys=True,
    )
)
print("CLASSIFICATION=" + str(d["classification"]))
print("NEXT=" + str(d["next_action"]))
print("GPU_OBSERVED=true")
print("MODEL_GPU_EXECUTION_CONFIRMED=true")
print("MODEL_INFERENCE_STARTED=true")
print("MODEL_RELEASED_BEFORE_EXPAND=true")
print("TREE_EXPAND_CALLED=true")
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
print("TEMP_CACHE_REMOVED=true")
print("REPORT=" + report)
print("LOG=" + log)
print("GPU_BEFORE=" + gpu_before)
print("GPU_AFTER=" + gpu_after)
PY
}

main "$@"
