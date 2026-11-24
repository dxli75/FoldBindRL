#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E
#
# Real GPU3 canary for the F29A + F30B_R2 + F30D corrected search path.
#
# Execution scope:
#   - exactly ONE F30C/F30D fresh root
#   - 4 PUCT simulations (bounded canary subset; authority remains 32/root)
#   - frozen Generation 3 checkpoint
#   - ON_DEMAND BBDep packing
#   - maximum_branching = 4
#   - maximum_on_demand_proposals = 8
#   - BBDep candidate_limit = 8
#   - cumulative_probability = 0.95
#   - root-only Dirichlet noise through F30D root_policy_transform hook
#
# PASS requires:
#   real GPU inference > 0
#   real provider request > 0
#   internal-node evidence > 0
#   at least one provider-evidence fingerprint persisted
#   wave/tree/ledger/internal-evidence content-addressed artifacts written
#   old Wave2, old ledger, active checkpoint and model pointer unchanged
#
# This stage DOES NOT run ESMFold, Boltz2, terminal reward, native terminal
# backup, training or promotion. It never kills any GPU process.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/run/120F30E_run_fresh_corrected_gpu3_canary.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
    local authority_sha="bf5f0c9fee84f4b6a89994f660a005719c13fb82cb3eeb65e3e97ef20518c48e"
    local roots_sha="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
    local verified_sha="8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
    local source_context_sha="3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218"
    local wave2_sha="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
    local old_ledger_sha="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"

    local authority="$project/cache/fresh_corrected_canary_authorities/$authority_sha.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"
    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local wave2="$project/cache/interleaved_mcts_wave_runs/$wave2_sha.json"
    local old_ledger="$project/cache/interleaved_terminal_candidate_ledgers/$old_ledger_sha.json"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"

    local runtime_json="$log_root/120F30E_runtime_assets.json"
    local result_json="$log_root/120F30E_gpu3_canary_result.json"
    local report="$log_root/120F30E_gpu3_canary_report.json"
    local log_file="$log_root/120F30E_gpu3_canary.log"
    local stderr_file="$log_root/120F30E_gpu3_canary.stderr"
    local summary="$log_root/120F30E_SUMMARY.txt"
    local gpu_before="$log_root/120F30E_gpu3_before.txt"
    local gpu_after="$log_root/120F30E_gpu3_after.txt"

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    : > "$summary"
    : > "$gpu_before"
    : > "$gpu_after"
    rm -f "$runtime_json" "$result_json" "$report"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30E_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi
    cd "$project" || return 120

    # ------------------------------------------------------------------
    # F30D source and frozen-authority preflight. CPU only.
    # ------------------------------------------------------------------
    local preflight_rc=0
    "$python_bin" - "$project" "$authority_sha" "$checkpoint_sha" \
        "$roots_sha" "$verified_sha" "$wave2_sha" "$old_ledger_sha" \
        >>"$log_file" 2>&1 <<'PY' || preflight_rc=$?
import hashlib
import json
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
authority_sha, checkpoint_sha, roots_sha, verified_sha, wave2_sha, ledger_sha = sys.argv[2:]

expected_sources = {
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

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

for relative, expected in expected_sources.items():
    path = project / relative
    if not path.is_file() or sha(path) != expected:
        raise SystemExit(f"F30E_SOURCE_IDENTITY_DIFFERS:{relative}")

fixed = (
    (project / "cache/fresh_corrected_canary_authorities" / f"{authority_sha}.json",
     authority_sha),
    (project / "checkpoints/mcts_policy_value" / f"{checkpoint_sha}.pt",
     checkpoint_sha),
    (project / "cache/packing_bound_seed_roots" / f"{roots_sha}.json",
     roots_sha),
    (project / "cache/rotamer_verified_contexts" / f"{verified_sha}.json",
     verified_sha),
    (project / "cache/interleaved_mcts_wave_runs" / f"{wave2_sha}.json",
     wave2_sha),
    (project / "cache/interleaved_terminal_candidate_ledgers" / f"{ledger_sha}.json",
     ledger_sha),
)
for path, expected in fixed:
    if not path.is_file() or sha(path) != expected:
        raise SystemExit(f"F30E_FROZEN_ARTIFACT_DIFFERS:{path}")

authority = json.loads(fixed[0][0].read_text(encoding="utf-8"))
if authority.get("contract") != "fresh-corrected-canary-run-authority-v1":
    raise SystemExit("F30E_AUTHORITY_CONTRACT_DIFFERS")
if authority.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F30E_AUTHORITY_CHECKPOINT_DIFFERS")
if authority.get("old_wave_resume_allowed") is not False \
        or authority.get("old_wave_snapshot_restore_forbidden") is not True:
    raise SystemExit("F30E_OLD_WAVE_POLICY_DIFFERS")
if authority.get("fresh_root_count") != 8 or authority.get("task_count") != 8:
    raise SystemExit("F30E_FRESH_ROOT_AUTHORITY_COUNT_DIFFERS")
if authority["terminal_candidate_ledger"].get("issued_candidate_count") != 0:
    raise SystemExit("F30E_NEW_LEDGER_NOT_EMPTY")

cfg = authority["search_config"]
required = {
    "physical_gpu_id": 3,
    "maximum_branching": 4,
    "maximum_on_demand_proposals": 8,
    "on_demand_candidate_limit": 8,
    "on_demand_cumulative_probability": 0.95,
    "root_dirichlet_enabled": True,
    "root_dirichlet_alpha": 0.3,
    "root_dirichlet_epsilon": 0.25,
    "root_dirichlet_seed": 20260812,
}
for key, value in required.items():
    if cfg.get(key) != value:
        raise SystemExit(f"F30E_AUTHORITY_SEARCH_CONFIG_DIFFERS:{key}")

pointer = json.loads(
    (project / "releases/model_registry/pdl1_generic_v1/CURRENT.json").read_text(
        encoding="utf-8"
    )
)
if pointer.get("status") != "ACTIVE" \
        or pointer.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F30E_ACTIVE_MODEL_POINTER_DIFFERS")

print("F30E_PRECHECK=PASS")
print("CANARY_ROOT_ID=" + authority["fresh_root_ids"][0])
print("AUTHORITY_SIMULATIONS_PER_ROOT=" + str(cfg["simulations_per_root"]))
print("CANARY_SIMULATIONS_PER_ROOT=4")
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_STATUS=FAIL'
            echo 'REASON=F30D_OR_FROZEN_AUTHORITY_PREFLIGHT_FAILED'
            echo "PREFLIGHT_RC=$preflight_rc"
            echo 'GPU_STARTED=false'
            echo 'TRAINING_STARTED=false'
            echo 'TERMINAL_EVALUATION_STARTED=false'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    # Save immutable identities before any canary write.
    local wave2_before ledger_before checkpoint_before pointer_before
    wave2_before="$(sha256sum "$wave2" | awk '{print $1}')"
    ledger_before="$(sha256sum "$old_ledger" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"

    # ------------------------------------------------------------------
    # Resolve exact runtime assets from the active learning-cycle config.
    # Search settings come from F30D authority, NOT from Stage13 config.
    # CPU only; fail closed before touching CUDA.
    # ------------------------------------------------------------------
    local resolve_rc=0
    "$python_bin" - "$project" "$runtime_json" "$source_context_sha" \
        "$roots_sha" "$verified_sha" >>"$log_file" 2>&1 <<'PY' || resolve_rc=$?
import hashlib
import json
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
output = Path(sys.argv[2]).resolve()
source_context_sha = sys.argv[3]
roots_sha = sys.argv[4]
verified_sha = sys.argv[5]

config_path = project / "configs/learning_cycles/pdl1_generic_v1_interleaved.json"
if not config_path.is_file():
    raise SystemExit("F30E_ACTIVE_INTERLEAVED_CONFIG_MISSING")
cfg = json.loads(config_path.read_text(encoding="utf-8"))

def walk(value, prefix=""):
    if isinstance(value, dict):
        for key, child in value.items():
            kp = f"{prefix}.{key}" if prefix else str(key)
            yield kp, str(key), child
            yield from walk(child, kp)
    elif isinstance(value, list):
        for i, child in enumerate(value):
            kp = f"{prefix}[{i}]"
            yield kp, str(i), child
            yield from walk(child, kp)

def resolve_file(value):
    if not isinstance(value, str) or not value:
        return None
    p = Path(value)
    p = p if p.is_absolute() else project / p
    p = p.resolve()
    return p if p.is_file() else None

def resolve_dir(value):
    if not isinstance(value, str) or not value:
        return None
    p = Path(value)
    p = p if p.is_absolute() else project / p
    p = p.resolve()
    return p if p.is_dir() else None

def unique_path_for_aliases(aliases, kind="file"):
    hits = []
    for keypath, key, value in walk(cfg):
        if key not in aliases:
            continue
        p = resolve_file(value) if kind == "file" else resolve_dir(value)
        if p is not None:
            hits.append((keypath, p))
    unique = {}
    for keypath, p in hits:
        unique[str(p)] = keypath
    if len(unique) != 1:
        raise SystemExit(
            "F30E_CONFIG_PATH_AUTHORITY_COUNT_DIFFERS:"
            + ",".join(sorted(aliases))
            + ":" + str(len(unique))
            + ":" + json.dumps(hits[:50], default=str)
        )
    path_s, keypath = next(iter(unique.items()))
    return keypath, Path(path_s)

# Production run_production_learning_cycle.py uses these logical path roles.
context_key, context_path = unique_path_for_aliases(
    {"context", "context_artifact"}
)
verified_key, verified_path = unique_path_for_aliases(
    {"verified_contexts", "verified_context_artifact"}
)
roots_key, roots_path = unique_path_for_aliases(
    {"packing_roots", "packing_root_artifact"}
)
packing_features_key, packing_features_path = unique_path_for_aliases(
    {"packing_features", "packing_feature_artifact"}
)
field_key, field_path = unique_path_for_aliases(
    {"field", "field_artifact"}
)
scaffold_key, scaffold_root = unique_path_for_aliases(
    {"scaffold_root"}, kind="dir"
)

if roots_path.stem != roots_sha:
    raise SystemExit("F30E_CONFIG_PACKING_ROOT_AUTHORITY_DIFFERS")
if verified_path.stem != verified_sha:
    raise SystemExit("F30E_CONFIG_VERIFIED_CONTEXT_AUTHORITY_DIFFERS")

# The source context semantic artifact is expected to be the exact byte-SHA
# artifact resolved in F26E_R2. Do not substitute another context collection.
def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

if sha(context_path) != source_context_sha:
    raise SystemExit(
        "F30E_CONTEXT_ARTIFACT_SHA_DIFFERS:"
        + sha(context_path) + ":expected=" + source_context_sha
    )

on_demand = cfg.get("on_demand_packing")
if not isinstance(on_demand, dict) or on_demand.get("enabled") is not True:
    raise SystemExit("F30E_ON_DEMAND_RUNTIME_CONFIG_DISABLED")

required = ("rotamer_index_artifact", "geometry_audit", "receptor")
assets = {}
for key in required:
    p = resolve_file(on_demand.get(key))
    if p is None:
        raise SystemExit("F30E_ON_DEMAND_RUNTIME_ASSET_MISSING:" + key)
    assets[key] = str(p)

# Search uses the F30D authority values 8/.95. Stage13 may intentionally use
# different values, so we record but do not inherit candidate/probability.
resolved = {
    "status": "PASS",
    "active_config": str(config_path.resolve()),
    "context_artifact": str(context_path),
    "context_artifact_sha256": sha(context_path),
    "verified_context_artifact": str(verified_path),
    "verified_context_artifact_sha256": sha(verified_path),
    "packing_root_artifact": str(roots_path),
    "packing_root_artifact_sha256": sha(roots_path),
    "packing_feature_artifact": str(packing_features_path),
    "packing_feature_artifact_sha256": sha(packing_features_path),
    "field_artifact": str(field_path),
    "field_artifact_actual_sha256": sha(field_path),
    "scaffold_root": str(scaffold_root),
    "rotamer_index_artifact": assets["rotamer_index_artifact"],
    "rotamer_index_artifact_sha256":
        sha(Path(assets["rotamer_index_artifact"])),
    "geometry_audit": assets["geometry_audit"],
    "geometry_audit_sha256": sha(Path(assets["geometry_audit"])),
    "receptor": assets["receptor"],
    "receptor_sha256": sha(Path(assets["receptor"])),
    "stage13_candidate_limit": on_demand.get("candidate_limit"),
    "stage13_cumulative_probability":
        on_demand.get("cumulative_probability"),
    "search_candidate_limit": 8,
    "search_cumulative_probability": 0.95,
    "path_keypaths": {
        "context": context_key,
        "verified_contexts": verified_key,
        "packing_roots": roots_key,
        "packing_features": packing_features_key,
        "field": field_key,
        "scaffold_root": scaffold_key,
    },
}
output.write_text(
    json.dumps(resolved, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)
print("F30E_RUNTIME_ASSET_RESOLUTION=PASS")
print("CONTEXT_ARTIFACT=" + str(context_path))
print("PACKING_FEATURE_ARTIFACT=" + str(packing_features_path))
print("FIELD_ARTIFACT=" + str(field_path))
print("ROTAMER_INDEX_ARTIFACT=" + assets["rotamer_index_artifact"])
print("GEOMETRY_AUDIT=" + assets["geometry_audit"])
print("RECEPTOR=" + assets["receptor"])
PY

    if [ "$resolve_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_STATUS=FAIL'
            echo 'REASON=RUNTIME_ASSET_AUTHORITY_RESOLUTION_FAILED'
            echo "RESOLVE_RC=$resolve_rc"
            echo 'GPU_STARTED=false'
            echo 'TRAINING_STARTED=false'
            echo 'TERMINAL_EVALUATION_STARTED=false'
            echo "RUNTIME_ASSETS=$runtime_json"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    # ------------------------------------------------------------------
    # GPU3 visibility/capacity snapshot. Never kill or suspend processes.
    # ------------------------------------------------------------------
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
    else
        echo 'NVIDIA_SMI_UNAVAILABLE=true' >"$gpu_before"
    fi

    # ------------------------------------------------------------------
    # Real canary. Exactly one fresh root, four simulations.
    # ------------------------------------------------------------------
    local gpu_rc=0
    CUDA_VISIBLE_DEVICES=3 \
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$authority" "$checkpoint" "$roots" "$verified" \
        "$runtime_json" "$result_json" \
        >"$result_json.tmp.stdout" 2>"$stderr_file" <<'PY' || gpu_rc=$?
import hashlib
import json
import math
import os
import sys
from pathlib import Path

import numpy as np

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.mcts.exploration import (
    RootDirichletConfig,
    mix_root_prior_with_dirichlet,
)
from foldbindrl.mcts.gpu3_wave_runtime import (
    ActiveGPU3WaveInferenceAdapter,
    audit_physical_gpu_binding,
    write_interleaved_wave_artifacts,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_executor import (
    DynamicPackingSampleEncoder,
    PackingPUCTTree,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.mcts.resumable_search_wave import (
    TerminalCandidateLedger,
    execute_resumable_search_wave,
)
from foldbindrl.model.active_policy_value_provider import (
    load_production_policy_value_provider,
)
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

project = Path(sys.argv[1]).resolve()
authority_path = Path(sys.argv[2]).resolve()
checkpoint = Path(sys.argv[3]).resolve()
roots_path = Path(sys.argv[4]).resolve()
verified_path = Path(sys.argv[5]).resolve()
runtime_path = Path(sys.argv[6]).resolve()
result_path = Path(sys.argv[7]).resolve()

authority = json.loads(authority_path.read_text(encoding="utf-8"))
runtime = json.loads(runtime_path.read_text(encoding="utf-8"))
roots = json.loads(roots_path.read_text(encoding="utf-8"))
verified = json.loads(verified_path.read_text(encoding="utf-8"))
cfg = authority["search_config"]

gpu = audit_physical_gpu_binding(3)

provider_model = load_production_policy_value_provider(
    checkpoint, device="cuda:0"
)
adapter = ActiveGPU3WaveInferenceAdapter(provider_model)
if adapter.checkpoint_sha256 != authority["checkpoint_sha256"]:
    raise RuntimeError("F30E active GPU provider checkpoint differs")

samples = load_real_packing_policy_value_samples(
    context_artifact=Path(runtime["context_artifact"]),
    verified_context_artifact=verified_path,
    packing_seed_root_artifact=roots_path,
    packing_feature_artifact=Path(runtime["packing_feature_artifact"]),
    field_artifact=Path(runtime["field_artifact"]),
    scaffold_root=Path(runtime["scaffold_root"]),
)
sample_by_root = {str(value.base.root_id): value for value in samples}
root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
context_by_id = {
    str(value["context_id"]): value for value in verified["contexts"]
}

root_id = str(authority["fresh_root_ids"][0])
tasks = {
    str(value["root_id"]): value for value in authority["tasks"]
}
task = tasks[root_id]
root = root_by_id[root_id]
context = context_by_id[str(task["context_id"])]
if root_id not in sample_by_root:
    raise RuntimeError("F30E canary root tensor sample is absent")

resolver = StaticGeometryResolver(
    project_root=project,
    context_artifact=Path(runtime["context_artifact"]),
    verified_context_artifact=verified_path,
    field_artifact=Path(runtime["field_artifact"]),
    scaffold_root=Path(runtime["scaffold_root"]),
    receptor_path=Path(runtime["receptor"]),
)
raw_provider = BBDepOnDemandPackingProvider(
    project_root=project,
    resolver=resolver,
    context_artifact=Path(runtime["context_artifact"]),
    verified_context_artifact=verified_path,
    index_artifact=Path(runtime["rotamer_index_artifact"]),
    geometry_audit_artifact=Path(runtime["geometry_audit"]),
    config=OnDemandRotamerPackingConfig(
        maximum_candidates_per_amino_acid=8,
        cumulative_probability=0.95,
    ),
)
packing_provider = PersistentOnDemandPackingProvider(
    raw_provider,
    cache_root=project / "cache" / "on_demand_packing_decisions",
)

tree = PackingPUCTTree(
    task=task,
    root_record=root,
    verified_context=context,
    maximum_branching=4,
    c_puct=float(cfg["c_puct"]),
    packing_provider=packing_provider,
    static_geometry=resolver.resolve(str(task["context_id"])),
    maximum_on_demand_proposals=8,
)
if tree.root.visits != 0 \
        or tree.native_terminal_backup_count != 0 \
        or tree.applied_terminal_event_ids:
    raise RuntimeError("F30E fresh tree inherited prior search or terminal state")

encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])

def encode_leaf(tree, leaf):
    return encoder.encode(
        initial_sample=sample_by_root[root_id],
        parent_sequence=str(tree.root_record["parent_sequence"]),
        context=tree.context,
        node=leaf,
        initial_budget=initial_budget,
    )

def _as_bool_array(value):
    if hasattr(value, "detach"):
        value = value.detach().cpu().numpy()
    return np.asarray(value, dtype=bool)

def proposal_effective_mask(sample):
    state = _as_bool_array(sample.base.encoded.state_action_mask)
    proposal = _as_bool_array(sample.proposal_action_mask)
    binder = _as_bool_array(sample.base.encoded.binder_valid_mask)
    if state.shape != proposal.shape \
            or state.ndim != 2 or state.shape[1] != 20 \
            or binder.shape != (state.shape[0],):
        raise RuntimeError("F30E proposal effective mask shape differs")
    return state & proposal & binder[:, None]

def stable_root_seed(base_seed, root_id):
    payload = (
        f"foldbindrl-root-dirichlet-v1:{int(base_seed)}:{root_id}"
    ).encode("utf-8")
    return int.from_bytes(
        hashlib.sha256(payload).digest()[:8], "big", signed=False
    )

root_transform_count = 0

def root_policy_transform(tree, leaf, sample, policy):
    global root_transform_count
    if leaf is not tree.root:
        raise RuntimeError("F30E root transform called for non-root node")
    mask = proposal_effective_mask(sample)
    if policy.shape != mask.shape:
        raise RuntimeError("F30E root policy/mask axes differ")
    mixed = mix_root_prior_with_dirichlet(
        policy,
        mask,
        config=RootDirichletConfig(
            alpha=float(cfg["root_dirichlet_alpha"]),
            epsilon=float(cfg["root_dirichlet_epsilon"]),
            seed=stable_root_seed(
                int(cfg["root_dirichlet_seed"]), root_id
            ),
        ),
    )
    root_transform_count += 1
    return mixed

ledger_doc = authority["terminal_candidate_ledger"]
ledger = TerminalCandidateLedger.create(
    run_id=str(ledger_doc["run_id"]),
    issued_request_ids=ledger_doc["issued_request_ids"],
    issued_node_ids=ledger_doc["issued_node_ids"],
    issued_context_sequence_keys=ledger_doc["issued_context_sequence_keys"],
)
if ledger.to_dict() != ledger_doc:
    raise RuntimeError("F30E fresh authority ledger roundtrip differs")

wave_result = execute_resumable_search_wave(
    trees=(tree,),
    encode_leaf=encode_leaf,
    infer_batch=adapter.infer_batch,
    ledger=ledger,
    target_id=str(authority["target_id"]),
    cycle_id=str(authority["cycle_id"]),
    run_id=str(authority["run_id"]),
    wave_index=0,
    search_workplan_sha256=authority_path.stem,
    checkpoint_sha256=adapter.checkpoint_sha256,
    simulations_per_root=4,
    inference_batch_size=1,
    terminal_candidate_budget=1,
    maximum_candidates_per_root=1,
    root_policy_transform=root_policy_transform,
)

evidence = wave_result["internal_node_evidence"]
records = evidence["records"]
provider_evidence_fps = set()
for record in records:
    proposal_rows = record.get("proposals")
    if proposal_rows is None:
        proposal_rows = record.get("bounded_proposals")
    if proposal_rows is None:
        proposal_rows = record.get("proposal_rows")
    if not isinstance(proposal_rows, list):
        raise RuntimeError(
            "F30E internal-node evidence proposal inventory is absent"
        )
    for row in proposal_rows:
        if not isinstance(row, dict):
            raise RuntimeError(
                "F30E internal-node evidence proposal row is invalid"
            )
        if row.get("provider_evaluated") is True \
                and row.get("provider_evidence_fingerprint"):
            provider_evidence_fps.add(
                str(row["provider_evidence_fingerprint"])
            )
provider_evidence_fps = sorted(provider_evidence_fps)

stats = packing_provider.statistics()
adapter_stats = adapter.statistics()
if adapter_stats["wave_inference_sample_count"] < 1:
    raise RuntimeError("F30E observed no real GPU inference sample")
if int(stats.get("on_demand_packing_request_count", 0)) < 1:
    # Older statistics schema may expose request counts under another key;
    # verify from the tree as authoritative fallback.
    if int(getattr(tree, "on_demand_request_count", 0)) < 1:
        raise RuntimeError("F30E observed no on-demand provider request")
if int(evidence["record_count"]) < 1:
    raise RuntimeError("F30E observed no internal-node inference evidence")
if not provider_evidence_fps:
    raise RuntimeError("F30E observed no persisted provider-evidence identity")
if root_transform_count != 1:
    raise RuntimeError(
        "F30E root-only Dirichlet transform count differs:"
        + str(root_transform_count)
    )

provider_evidence_files = []
for fingerprint in provider_evidence_fps:
    hits = list(
        (project / "cache" / "on_demand_packing_evidence").rglob(
            f"{fingerprint}.json"
        )
    )
    if len(hits) != 1:
        raise RuntimeError(
            "F30E provider evidence sidecar count differs:"
            + fingerprint + ":" + str(len(hits))
        )
    path = hits[0].resolve()
    document = json.loads(path.read_text(encoding="utf-8"))
    if document.get("evidence_fingerprint") != fingerprint:
        raise RuntimeError(
            "F30E provider evidence sidecar identity differs:" + fingerprint
        )
    evidence_core = {
        key: value for key, value in document.items()
        if key != "evidence_fingerprint"
    }
    if hashlib.sha256(canonical(evidence_core)).hexdigest() != fingerprint:
        raise RuntimeError(
            "F30E provider evidence sidecar semantic hash differs:" + fingerprint
        )
    provider_evidence_files.append(str(path))

wave_artifact = write_interleaved_wave_artifacts(project, wave_result)
if wave_artifact["internal_node_evidence_record_count"] < 1 \
        or not wave_artifact["internal_node_evidence_artifact_sha256"]:
    raise RuntimeError("F30E wave writer dropped internal-node evidence")
if wave_artifact["tree_snapshot_artifact_count"] != 1:
    raise RuntimeError("F30E tree snapshot artifact count differs")

result = {
    "status": "PASS",
    "contract": "stage120f30e-fresh-corrected-gpu3-canary-v1",
    "execution_scope": "ONE_FRESH_ROOT_FOUR_SIMULATION_CANARY",
    "authority_sha256": authority_path.stem,
    "authority_simulations_per_root": int(cfg["simulations_per_root"]),
    "canary_simulations_per_root": 4,
    "authority_config_modified": False,
    "target_id": authority["target_id"],
    "cycle_id": authority["cycle_id"],
    "run_id": authority["run_id"],
    "root_id": root_id,
    "checkpoint_sha256": adapter.checkpoint_sha256,
    "physical_gpu_id": 3,
    "gpu_binding_verified": gpu["gpu_binding_verified"],
    "root_policy_domain": "STATE_ACTION_AND_PROPOSAL_ACTION_AND_BINDER_VALID",
    "root_dirichlet_applied_count": root_transform_count,
    "maximum_branching": 4,
    "maximum_on_demand_proposals": 8,
    "on_demand_candidate_limit": 8,
    "on_demand_cumulative_probability": 0.95,
    "wave_inference_sample_count":
        adapter_stats["wave_inference_sample_count"],
    "wave_inference_batch_count":
        adapter_stats["wave_inference_batch_count"],
    "tree_on_demand_request_count":
        int(getattr(tree, "on_demand_request_count", 0)),
    "tree_on_demand_feasible_count":
        int(getattr(tree, "on_demand_feasible_count", 0)),
    "tree_on_demand_rejection_count":
        int(getattr(tree, "on_demand_rejection_count", 0)),
    "root_visit_count": tree.root.visits,
    "node_count": len(tree.nodes),
    "fresh_terminal_request_count":
        wave_result["fresh_terminal_request_count"],
    "internal_node_evidence_record_count":
        evidence["record_count"],
    "internal_node_evidence_collection_fingerprint":
        evidence["collection_fingerprint"],
    "provider_evidence_fingerprints": provider_evidence_fps,
    "provider_evidence_files": provider_evidence_files,
    "wave_artifact": wave_artifact,
    "packing_provider_statistics": stats,
    "terminal_evaluation_started": False,
    "native_terminal_backup_started": False,
    "training_started": False,
}
result_path.write_text(
    json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)
print(json.dumps(result, sort_keys=True, separators=(",", ":")))
PY

    if [ -f "$result_json.tmp.stdout" ]; then
        cat "$result_json.tmp.stdout" >>"$log_file"
        rm -f "$result_json.tmp.stdout"
    fi

    if [ "$gpu_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_STATUS=FAIL'
            echo 'REASON=REAL_FRESH_CORRECTED_GPU3_CANARY_FAILED'
            echo "GPU_RC=$gpu_rc"
            echo 'GPU_STARTED=true'
            echo 'TRAINING_STARTED=false'
            echo 'TERMINAL_EVALUATION_STARTED=false'
            echo 'NATIVE_TERMINAL_BACKUP_STARTED=false'
            echo "RUNTIME_ASSETS=$runtime_json"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    # ------------------------------------------------------------------
    # Post-run immutable/frozen audit and compact report. CPU only.
    # ------------------------------------------------------------------
    local post_rc=0
    "$python_bin" - "$project" "$result_json" "$report" \
        "$checkpoint_sha" "$authority_sha" "$wave2_sha" "$old_ledger_sha" \
        >>"$log_file" 2>&1 <<'PY' || post_rc=$?
import hashlib
import json
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
result_path = Path(sys.argv[2]).resolve()
report_path = Path(sys.argv[3]).resolve()
checkpoint_sha, authority_sha, wave2_sha, ledger_sha = sys.argv[4:]

result = json.loads(result_path.read_text(encoding="utf-8"))
if result.get("status") != "PASS":
    raise SystemExit("F30E_RESULT_NOT_PASS")

wave = result["wave_artifact"]
wave_path = Path(wave["cache_path"]).resolve()
if not wave_path.is_file():
    raise SystemExit("F30E_WAVE_ARTIFACT_MISSING")
if hashlib.sha256(wave_path.read_bytes()).hexdigest() != wave["artifact_sha256"]:
    raise SystemExit("F30E_WAVE_ARTIFACT_SHA_DIFFERS")

manifest = json.loads(wave_path.read_text(encoding="utf-8"))
required_manifest = (
    "internal_node_evidence_artifact_sha256",
    "internal_node_evidence_cache_path",
    "internal_node_evidence_record_count",
    "internal_node_evidence_collection_fingerprint",
)
if any(key not in manifest for key in required_manifest):
    raise SystemExit("F30E_WAVE_MANIFEST_EVIDENCE_BINDING_INCOMPLETE")
if int(manifest["internal_node_evidence_record_count"]) < 1:
    raise SystemExit("F30E_WAVE_MANIFEST_EVIDENCE_EMPTY")

evidence_path = Path(manifest["internal_node_evidence_cache_path"]).resolve()
if not evidence_path.is_file() \
        or hashlib.sha256(evidence_path.read_bytes()).hexdigest() \
            != manifest["internal_node_evidence_artifact_sha256"]:
    raise SystemExit("F30E_INTERNAL_EVIDENCE_ARTIFACT_SHA_DIFFERS")

ledger_path = Path(manifest["terminal_candidate_ledger_cache_path"]).resolve()
if not ledger_path.is_file() \
        or hashlib.sha256(ledger_path.read_bytes()).hexdigest() \
            != manifest["terminal_candidate_ledger_artifact_sha256"]:
    raise SystemExit("F30E_NEW_LEDGER_ARTIFACT_SHA_DIFFERS")
ledger = json.loads(ledger_path.read_text(encoding="utf-8"))
if ledger.get("run_id") != result["run_id"]:
    raise SystemExit("F30E_NEW_LEDGER_RUN_ID_DIFFERS")

report = {
    "stage": "120F30E",
    "status": "PASS",
    "classification":
        "REAL_FRESH_CORRECTED_GPU3_CANARY_END_TO_END_EVIDENCE_PERSISTENCE_CONFIRMED",
    "authority_sha256": authority_sha,
    "root_id": result["root_id"],
    "checkpoint_sha256": result["checkpoint_sha256"],
    "root_visit_count": result["root_visit_count"],
    "node_count": result["node_count"],
    "wave_inference_sample_count": result["wave_inference_sample_count"],
    "tree_on_demand_request_count": result["tree_on_demand_request_count"],
    "tree_on_demand_feasible_count": result["tree_on_demand_feasible_count"],
    "tree_on_demand_rejection_count": result["tree_on_demand_rejection_count"],
    "root_dirichlet_applied_count": result["root_dirichlet_applied_count"],
    "internal_node_evidence_record_count":
        result["internal_node_evidence_record_count"],
    "provider_evidence_count":
        len(result["provider_evidence_fingerprints"]),
    "fresh_terminal_request_count":
        result["fresh_terminal_request_count"],
    "wave_artifact_sha256": wave["artifact_sha256"],
    "wave_artifact_path": str(wave_path),
    "internal_node_evidence_artifact_sha256":
        manifest["internal_node_evidence_artifact_sha256"],
    "internal_node_evidence_artifact_path": str(evidence_path),
    "new_terminal_candidate_ledger_sha256":
        manifest["terminal_candidate_ledger_artifact_sha256"],
    "new_terminal_candidate_ledger_path": str(ledger_path),
    "old_wave_resume_allowed": False,
    "terminal_evaluation_started": False,
    "native_terminal_backup_started": False,
    "training_started": False,
    "next": "120F30F_RUN_EIGHT_ROOT_FRESH_CORRECTED_WAVE",
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)
print(json.dumps(report, sort_keys=True, separators=(",", ":")))
PY

    if [ "$post_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_STATUS=FAIL'
            echo 'REASON=CANARY_POSTRUN_EVIDENCE_AUDIT_FAILED'
            echo "POST_RC=$post_rc"
            echo 'GPU_STARTED=true'
            echo 'TRAINING_STARTED=false'
            echo 'TERMINAL_EVALUATION_STARTED=false'
            echo "RESULT=$result_json"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    # Frozen inputs must remain byte-identical.
    local wave2_after ledger_after checkpoint_after pointer_after
    wave2_after="$(sha256sum "$wave2" | awk '{print $1}')"
    ledger_after="$(sha256sum "$old_ledger" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$wave2_before" != "$wave2_after" ] \
        || [ "$ledger_before" != "$ledger_after" ] \
        || [ "$checkpoint_before" != "$checkpoint_after" ] \
        || [ "$pointer_before" != "$pointer_after" ]; then
        {
            echo 'STAGE_120F30E_STATUS=FAIL'
            echo 'REASON=FROZEN_AUTHORITY_CHANGED_DURING_CANARY'
            echo 'GPU_STARTED=true'
            echo 'TRAINING_STARTED=false'
            echo 'TERMINAL_EVALUATION_STARTED=false'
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

    local wave_sha evidence_count provider_count request_count node_count visits
    wave_sha="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["wave_artifact_sha256"])
PY
)"
    evidence_count="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["internal_node_evidence_record_count"])
PY
)"
    provider_count="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["provider_evidence_count"])
PY
)"
    request_count="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["tree_on_demand_request_count"])
PY
)"
    node_count="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["node_count"])
PY
)"
    visits="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["root_visit_count"])
PY
)"

    {
        echo 'STAGE_120F30E_STATUS=PASS'
        echo 'CLASSIFICATION=REAL_FRESH_CORRECTED_GPU3_CANARY_END_TO_END_EVIDENCE_PERSISTENCE_CONFIRMED'
        echo 'CANARY_ROOT_COUNT=1'
        echo "ROOT_VISIT_COUNT=$visits"
        echo "NODE_COUNT=$node_count"
        echo "ON_DEMAND_REQUEST_COUNT=$request_count"
        echo "INTERNAL_NODE_EVIDENCE_RECORD_COUNT=$evidence_count"
        echo "PROVIDER_EVIDENCE_COUNT=$provider_count"
        echo 'ROOT_DIRICHLET_APPLIED_COUNT=1'
        echo 'ROOT_POLICY_DOMAIN=STATE_ACTION_AND_PROPOSAL_ACTION_AND_BINDER_VALID'
        echo "WAVE_ARTIFACT_SHA256=$wave_sha"
        echo 'OLD_WAVE2_UNCHANGED=true'
        echo 'OLD_CANDIDATE_LEDGER_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'ACTIVE_MODEL_POINTER_UNCHANGED=true'
        echo 'TERMINAL_EVALUATION_STARTED=false'
        echo 'NATIVE_TERMINAL_BACKUP_STARTED=false'
        echo 'TRAINING_STARTED=false'
        echo 'EXTERNAL_GPU_PROCESSES_TERMINATED=false'
        echo "RUNTIME_ASSETS=$runtime_json"
        echo "RESULT=$result_json"
        echo "REPORT=$report"
        echo "GPU_BEFORE=$gpu_before"
        echo "GPU_AFTER=$gpu_after"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
        echo 'NEXT=120F30F_RUN_EIGHT_ROOT_FRESH_CORRECTED_WAVE'
    } | tee "$summary"

    return 0
}

main "$@"
