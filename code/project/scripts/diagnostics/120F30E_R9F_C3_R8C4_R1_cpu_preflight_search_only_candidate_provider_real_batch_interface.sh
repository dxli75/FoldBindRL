#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R8C4
#
# CPU-only preflight before the first GPU3 fresh search-only MCTS behavioral
# closure with the independently validated packing-action warmup candidate.
#
# Purpose:
#   1) verify the exact R8C3B_R3 candidate-bound Fresh8 workplan;
#   2) verify the search-only candidate provider remains authority-bound;
#   3) construct a REAL FoldBindRL packing-policy/value batch from the exact
#      production artifacts used by the GPU runner;
#   4) call candidate-provider predict(batch) on CPU and prove that the batch
#      and output interface are compatible with the existing GPU search runner;
#   5) compare the candidate provider's runtime surface with the active
#      production provider on the same real CPU batch, without comparing values;
#   6) make no project-state changes.
#
# This stage MUST NOT use GPU, MCTS, terminal structure evaluation, native
# backup, replay, training, or promotion.
#
# Intended server path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/
#   120F30E_R9F_C3_R8C4_R1_cpu_preflight_search_only_candidate_provider_real_batch_interface.sh

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C4_R1"
TMP_ROOT="/tmp/a_x"
REPORT="${TMP_ROOT}/${STAGE}_cpu_preflight_real_batch_interface.json"
DETAILS="${TMP_ROOT}/${STAGE}_cpu_preflight_real_batch_interface.txt"
LOG="${TMP_ROOT}/${STAGE}_cpu_preflight_real_batch_interface.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  {
    echo "STAGE_${STAGE}_STATUS=FAIL"
    echo "REASON=${reason}"
    echo "RC=${rc}"
    echo "REPORT=${REPORT}"
    echo "DETAILS=${DETAILS}"
    echo "LOG=${LOG}"
  }
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"
[ -d "$PROJECT" ] || fail 120 "PROJECT_ROOT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import importlib.util
import inspect
import json
import math
import os
import re
import sys
from pathlib import Path
from typing import Any, Mapping

import torch

PROJECT = Path(sys.argv[1]).resolve()
REPORT = Path(sys.argv[2]).resolve()
DETAILS = Path(sys.argv[3]).resolve()

TARGET_ID = "pdl1_generic_v1"

CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE_STATE_FP = "683cec72070ff5d521ca4d23178d6f7e08c8f2796dd2df6a22a6fe3a4dce068b"
CANDIDATE_AUTHORITY_SHA = "a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"

ACTIVE_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
REGISTRY_SHA = "564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"

FRESH_AUTHORITY_SHA = "bf5f0c9fee84f4b6a89994f660a005719c13fb82cb3eeb65e3e97ef20518c48e"
WORKPLAN_SHA = "11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
WORKPLAN_FP = "c4ca8bc49ca696e22b3451577fab1dbb190452ef060926c5154120ae0e675a68"

PACKING_ROOT_SHA = "30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
CONTEXT_SHA = "3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218"
VERIFIED_SHA = "8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
PACKING_FEATURE_SHA = "5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
FIELD_SHA = "de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d"
ROTAMER_SHA = "090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9"
GEOMETRY_SHA = "2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9"

PROVIDER_SOURCE_SHA = "b63db172210490fa764e128ed8fb735dd97396d03096dd74e94190dedddf7796"
RUNNER_SHA = "c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"
PRODUCTION_WORKPLAN_SOURCE_SHA = "0533c8369a741e67ef9c7cb02d017d1ac37be97220c61cd7dd047f5f3870257a"

LEDGER_SHA = "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
WAVE2_SHA = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

FRESH8_ROOT_IDS = (
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
    "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
    "7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
    "ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
    "ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
    "f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
)

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def read_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def require_file(path: Path, label: str) -> Path:
    if not path.is_file():
        raise BoundaryError(f"{label}_MISSING:{path}")
    return path.resolve()

def require_dir(path: Path, label: str) -> Path:
    if not path.is_dir():
        raise BoundaryError(f"{label}_MISSING:{path}")
    return path.resolve()

def require_exact_sha(path: Path, expected: str, label: str) -> None:
    observed = sha256_file(path)
    if observed != expected:
        raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected}")

def tensor_summary(value: torch.Tensor) -> dict[str, Any]:
    detached = value.detach().cpu()
    return {
        "shape": list(detached.shape),
        "dtype": str(detached.dtype),
        "requires_grad": bool(value.requires_grad),
        "finite": bool(torch.isfinite(detached).all().item()),
    }

# ------------------------------------------------------------------
# 1. Frozen project identities.
# ------------------------------------------------------------------
if os.environ.get("CUDA_VISIBLE_DEVICES", None) != "":
    raise BoundaryError(
        f"CUDA_VISIBLE_DEVICES_NOT_EMPTY:{os.environ.get('CUDA_VISIBLE_DEVICES')!r}"
    )

candidate = require_file(
    PROJECT / "checkpoints/packing_action_warmup_candidates" / f"{CANDIDATE_SHA}.pt",
    "CANDIDATE_CHECKPOINT",
)
active = require_file(
    PROJECT / "checkpoints/mcts_policy_value" / f"{ACTIVE_SHA}.pt",
    "ACTIVE_CHECKPOINT",
)
registry = require_file(
    PROJECT / "releases/model_registry" / TARGET_ID / "CURRENT.json",
    "ACTIVE_REGISTRY",
)
candidate_authority = require_file(
    PROJECT / "cache/search_only_candidate_authorities" / f"{CANDIDATE_AUTHORITY_SHA}.json",
    "SEARCH_ONLY_CANDIDATE_AUTHORITY",
)
fresh_authority = require_file(
    PROJECT / "cache/fresh_corrected_canary_authorities" / f"{FRESH_AUTHORITY_SHA}.json",
    "FRESH8_AUTHORITY",
)
workplan = require_file(
    PROJECT / "cache/search_only_candidate_mcts_workplans" / f"{WORKPLAN_SHA}.json",
    "CANDIDATE_FRESH8_WORKPLAN",
)

provider_source = require_file(
    PROJECT / "src/foldbindrl/model/search_only_candidate_policy_value_provider.py",
    "SEARCH_ONLY_PROVIDER_SOURCE",
)
runner_source = require_file(
    PROJECT / "scripts/run/run_gpu3_packing_puct_search.py",
    "GPU3_SEARCH_RUNNER",
)

production_workplan_source = require_file(
    PROJECT / "src/foldbindrl/mcts/production_workplan.py",
    "PRODUCTION_WORKPLAN_SOURCE",
)

ledger = require_file(
    PROJECT / "cache/interleaved_terminal_candidate_ledgers" / f"{LEDGER_SHA}.json",
    "FROZEN_TERMINAL_CANDIDATE_LEDGER",
)
wave2 = require_file(
    PROJECT / "cache/interleaved_mcts_wave_runs" / f"{WAVE2_SHA}.json",
    "FROZEN_WAVE2",
)

roots_path = require_file(
    PROJECT / "cache/packing_bound_seed_roots" / f"{PACKING_ROOT_SHA}.json",
    "PACKING_ROOTS",
)
contexts_path = require_file(
    PROJECT / "cache/generalized_scaffold_pose_contexts" / f"{CONTEXT_SHA}.json",
    "GENERALIZED_CONTEXTS",
)
verified_path = require_file(
    PROJECT / "cache/rotamer_verified_contexts" / f"{VERIFIED_SHA}.json",
    "VERIFIED_CONTEXTS",
)
packing_features_path = require_file(
    PROJECT / "cache/packing_policy_features" / f"{PACKING_FEATURE_SHA}.json",
    "PACKING_POLICY_FEATURES",
)
field_path = require_file(
    PROJECT / "cache/interaction_fields" / f"{FIELD_SHA}.json",
    "INTERACTION_FIELD",
)
rotamer_path = require_file(
    PROJECT / "cache/rotamer_index_manifests" / f"{ROTAMER_SHA}.json",
    "ROTAMER_INDEX",
)
geometry_path = require_file(
    PROJECT / "cache/sidechain_geometry_source_audits" / f"{GEOMETRY_SHA}.json",
    "SIDECHAIN_GEOMETRY_AUDIT",
)
scaffold_root = require_dir(
    PROJECT / "resources/scaffold_library/raw/cao_2021/scaffolds",
    "CAO_SCAFFOLD_ROOT",
)
receptor = require_file(
    PROJECT / "resources/targets" / TARGET_ID / "normalized" / f"clean_{TARGET_ID}.pdb",
    "NORMALIZED_RECEPTOR",
)

for path, expected, label in (
    (candidate, CANDIDATE_SHA, "CANDIDATE_CHECKPOINT"),
    (active, ACTIVE_SHA, "ACTIVE_CHECKPOINT"),
    (registry, REGISTRY_SHA, "ACTIVE_REGISTRY"),
    (candidate_authority, CANDIDATE_AUTHORITY_SHA, "SEARCH_ONLY_CANDIDATE_AUTHORITY"),
    (fresh_authority, FRESH_AUTHORITY_SHA, "FRESH8_AUTHORITY"),
    (workplan, WORKPLAN_SHA, "CANDIDATE_FRESH8_WORKPLAN"),
    (provider_source, PROVIDER_SOURCE_SHA, "SEARCH_ONLY_PROVIDER_SOURCE"),
    (runner_source, RUNNER_SHA, "GPU3_SEARCH_RUNNER"),
    (production_workplan_source, PRODUCTION_WORKPLAN_SOURCE_SHA, "PRODUCTION_WORKPLAN_SOURCE"),
    (ledger, LEDGER_SHA, "FROZEN_TERMINAL_CANDIDATE_LEDGER"),
    (wave2, WAVE2_SHA, "FROZEN_WAVE2"),
    (roots_path, PACKING_ROOT_SHA, "PACKING_ROOTS"),
    (verified_path, VERIFIED_SHA, "VERIFIED_CONTEXTS"),
    (packing_features_path, PACKING_FEATURE_SHA, "PACKING_POLICY_FEATURES"),
    (rotamer_path, ROTAMER_SHA, "ROTAMER_INDEX"),
    (geometry_path, GEOMETRY_SHA, "SIDECHAIN_GEOMETRY_AUDIT"),
):
    require_exact_sha(path, expected, label)

# Context and interaction-field filenames are semantic/content-addressed
# authorities in this lineage, but earlier frozen stages intentionally did not
# require raw-file SHA == filename.  Preserve that established boundary.
context_file_sha = sha256_file(contexts_path)
field_file_sha = sha256_file(field_path)

registry_doc = read_json(registry)
if (
    registry_doc.get("status") != "ACTIVE"
    or int(registry_doc.get("generation", -1)) != 3
    or registry_doc.get("checkpoint_sha256") != ACTIVE_SHA
):
    raise BoundaryError(
        "ACTIVE_REGISTRY_SEMANTICS_DIFFER:"
        + json.dumps(registry_doc, sort_keys=True)
    )

# ------------------------------------------------------------------
# 2. Exact R8C3B_R3 workplan semantics.
# ------------------------------------------------------------------
workplan_doc = read_json(workplan)
if workplan_doc.get("contract") != "production-mcts-workplan-v1":
    raise BoundaryError(f"WORKPLAN_CONTRACT_DIFFERS:{workplan_doc.get('contract')}")
if workplan_doc.get("workplan_fingerprint") != WORKPLAN_FP:
    raise BoundaryError(
        f"WORKPLAN_FINGERPRINT_DIFFERS:{workplan_doc.get('workplan_fingerprint')}"
    )
workplan_core = {
    key: value
    for key, value in workplan_doc.items()
    if key != "workplan_fingerprint"
}

# IMPORTANT:
# R8C3B_R3 builds workplan_fingerprint through the authoritative
# foldbindrl.mcts.production_workplan._sha helper.  A locally invented JSON
# canonicalization is a different fingerprint domain and must not be used.
import foldbindrl.mcts.production_workplan as production_workplan
if Path(production_workplan.__file__).resolve() != production_workplan_source:
    raise BoundaryError(
        "PRODUCTION_WORKPLAN_IMPORT_PATH_DIFFERS:"
        f"{Path(production_workplan.__file__).resolve()}:{production_workplan_source}"
    )
sha_helper = getattr(production_workplan, "_sha", None)
if not callable(sha_helper):
    raise BoundaryError("PRODUCTION_WORKPLAN_SHA_HELPER_MISSING")
observed_fp = str(sha_helper(workplan_core))
if observed_fp != WORKPLAN_FP:
    raise BoundaryError(
        f"WORKPLAN_AUTHORITATIVE_FINGERPRINT_RECOMPUTE_DIFFERS:{observed_fp}"
    )

if (
    workplan_doc.get("target_id") != TARGET_ID
    or workplan_doc.get("checkpoint_sha256") != CANDIDATE_SHA
    or workplan_doc.get("parent_checkpoint_sha256") != ACTIVE_SHA
    or workplan_doc.get("candidate_model_state_fingerprint") != CANDIDATE_STATE_FP
    or workplan_doc.get("source_fresh_corrected_authority_sha256") != FRESH_AUTHORITY_SHA
    or workplan_doc.get("source_packing_root_artifact_sha256") != PACKING_ROOT_SHA
    or workplan_doc.get("search_only_candidate_workplan") is not True
    or workplan_doc.get("search_only_behavioral_closure_only") is not True
    or workplan_doc.get("candidate_checkpoint_is_promoted") is not False
    or workplan_doc.get("checkpoint_frozen_for_run") is not True
    or workplan_doc.get("fresh_tree_only") is not True
    or workplan_doc.get("old_wave2_resume_allowed") is not False
    or workplan_doc.get("production_mcts_eligible") is not False
    or workplan_doc.get("production_rl_training_eligible") is not False
    or workplan_doc.get("promotion_eligible") is not False
):
    raise BoundaryError("WORKPLAN_SEARCH_ONLY_SEMANTICS_DIFFER")

config = dict(workplan_doc.get("search_config", {}))
expected_config = {
    "simulations_per_root": 32,
    "maximum_branching": 4,
    "c_puct": 2.5,
    "root_dirichlet_enabled": True,
    "root_dirichlet_alpha": 0.3,
    "root_dirichlet_epsilon": 0.25,
    "root_dirichlet_seed": 20260812,
    "inference_batch_size": 8,
    "maximum_pending_terminal_requests_per_root": 2,
    "physical_gpu_id": 3,
}
if config != expected_config:
    raise BoundaryError(
        "WORKPLAN_RUNTIME_SEARCH_CONFIG_DIFFERS:"
        + json.dumps(config, sort_keys=True)
    )

closure = dict(workplan_doc.get("closure_runtime_constraints", {}))
expected_closure = {
    "on_demand_candidate_limit": 8,
    "on_demand_cumulative_probability": 0.95,
    "on_demand_proposal_multiplier": 2,
    "maximum_on_demand_proposals": 8,
    "terminal_evaluation_allowed": False,
    "native_terminal_backup_allowed": False,
    "training_allowed": False,
    "promotion_allowed": False,
    "old_wave2_resume_allowed": False,
}
if closure != expected_closure:
    raise BoundaryError(
        "WORKPLAN_CLOSURE_RUNTIME_CONSTRAINTS_DIFFER:"
        + json.dumps(closure, sort_keys=True)
    )

tasks = workplan_doc.get("tasks")
if not isinstance(tasks, list) or len(tasks) != 8:
    raise BoundaryError("WORKPLAN_TASK_INVENTORY_DIFFERS")
task_root_ids = tuple(sorted(str(task["root_id"]) for task in tasks))
if task_root_ids != tuple(sorted(FRESH8_ROOT_IDS)):
    raise BoundaryError(
        "WORKPLAN_FRESH8_ROOT_SET_DIFFERS:"
        + json.dumps(task_root_ids)
    )

# ------------------------------------------------------------------
# 3. Search-only authority + provider contract before inference.
# ------------------------------------------------------------------
authority_doc = read_json(candidate_authority)
if (
    authority_doc.get("contract") != "validated-search-only-candidate-authority-v1"
    or authority_doc.get("candidate_checkpoint_sha256") != CANDIDATE_SHA
    or authority_doc.get("candidate_model_state_fingerprint") != CANDIDATE_STATE_FP
    or authority_doc.get("parent_active_checkpoint_sha256") != ACTIVE_SHA
    or authority_doc.get("search_only") is not True
    or authority_doc.get("production_mcts_eligible") is not False
    or authority_doc.get("production_rl_training_eligible") is not False
    or authority_doc.get("promotion_eligible") is not False
):
    raise BoundaryError("SEARCH_ONLY_CANDIDATE_AUTHORITY_SEMANTICS_DIFFER")

from foldbindrl.model.search_only_candidate_policy_value_provider import (
    candidate_model_state_fingerprint,
    load_search_only_candidate_policy_value_provider,
)
from foldbindrl.model.active_policy_value_provider import (
    load_production_policy_value_provider,
)

candidate_provider = load_search_only_candidate_policy_value_provider(
    candidate,
    authority=candidate_authority,
    device="cpu",
)
candidate_readiness = dict(candidate_provider.readiness)
expected_candidate_readiness = {
    "provider_id": "validated-search-only-candidate-policy-value-provider-v1",
    "learned_policy_ready": True,
    "search_only_candidate": True,
    "search_only_mcts_closure_eligible": True,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "promotion_eligible": False,
}
if candidate_readiness != expected_candidate_readiness:
    raise BoundaryError(
        "CANDIDATE_PROVIDER_READINESS_DIFFERS:"
        + json.dumps(candidate_readiness, sort_keys=True)
    )

state_fp_before = candidate_model_state_fingerprint(
    candidate_provider.model.state_dict()
)
if state_fp_before != CANDIDATE_STATE_FP:
    raise BoundaryError(
        f"CANDIDATE_PROVIDER_STATE_FP_BEFORE_INFERENCE_DIFFERS:{state_fp_before}"
    )

active_provider = load_production_policy_value_provider(
    active,
    device="cpu",
)

# ------------------------------------------------------------------
# 4. Import exact runner as a module and construct the real batch using
#    the SAME loader/collate functions that its main() uses.
# ------------------------------------------------------------------
spec = importlib.util.spec_from_file_location(
    "_foldbindrl_r8c4_runner_surface",
    runner_source,
)
if spec is None or spec.loader is None:
    raise BoundaryError("RUNNER_IMPORT_SPEC_FAILED")
runner = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = runner
spec.loader.exec_module(runner)

required_runner_symbols = (
    "load_real_packing_policy_value_samples",
    "collate_packing_policy_value_inputs",
)
missing = [
    name
    for name in required_runner_symbols
    if not callable(getattr(runner, name, None))
]
if missing:
    raise BoundaryError(f"RUNNER_REAL_BATCH_SYMBOLS_MISSING:{missing}")

runner_text = runner_source.read_text(encoding="utf-8")
required_runner_tokens = (
    "--search-only-candidate-authority",
    "load_search_only_candidate_policy_value_provider",
    "provider.predict(batch)",
    'output["policy_probability"]',
    'output["value"]',
)
missing_tokens = [token for token in required_runner_tokens if token not in runner_text]
if missing_tokens:
    raise BoundaryError(
        "RUNNER_PROVIDER_INTERFACE_TOKENS_MISSING:"
        + json.dumps(missing_tokens)
    )

provider_predict_source = inspect.getsource(type(candidate_provider).predict)
if (
    "torch.inference_mode" not in provider_predict_source
    or ".to(self.device)" not in provider_predict_source
    or "self.model(" not in provider_predict_source
):
    raise BoundaryError("CANDIDATE_PROVIDER_PREDICT_IMPLEMENTATION_DIFFERS")

samples = runner.load_real_packing_policy_value_samples(
    context_artifact=contexts_path,
    verified_context_artifact=verified_path,
    packing_seed_root_artifact=roots_path,
    packing_feature_artifact=packing_features_path,
    field_artifact=field_path,
    scaffold_root=scaffold_root,
)
if not isinstance(samples, (list, tuple)) or not samples:
    raise BoundaryError("REAL_SAMPLE_INVENTORY_EMPTY")

sample_by_root: dict[str, Any] = {}
for sample in samples:
    root_id = str(sample.base.root_id)
    if root_id in sample_by_root:
        raise BoundaryError(f"REAL_SAMPLE_ROOT_DUPLICATED:{root_id}")
    sample_by_root[root_id] = sample

missing_fresh = sorted(set(FRESH8_ROOT_IDS) - set(sample_by_root))
if missing_fresh:
    raise BoundaryError(
        "REAL_SAMPLE_FRESH8_COVERAGE_MISSING:"
        + json.dumps(missing_fresh)
    )

# Use two independent Fresh8 roots. This is not a synthetic smoke: the batch
# comes from the exact generalized-context / verified-context / packing-feature
# / interaction-field / Cao-scaffold production artifacts.
probe_root_ids = tuple(sorted(FRESH8_ROOT_IDS)[:2])
probe_samples = [sample_by_root[root_id] for root_id in probe_root_ids]
batch = runner.collate_packing_policy_value_inputs(probe_samples)

if not callable(getattr(batch, "to", None)):
    raise BoundaryError(
        f"REAL_BATCH_TO_METHOD_MISSING:{type(batch).__module__}.{type(batch).__qualname__}"
    )
batch_cpu = batch.to(torch.device("cpu"))
if type(batch_cpu) is not type(batch):
    raise BoundaryError(
        "REAL_BATCH_TO_RETURN_TYPE_DIFFERS:"
        f"{type(batch)}:{type(batch_cpu)}"
    )

# ------------------------------------------------------------------
# 5. CPU-only provider inference parity at the INTERFACE level.
#    Values are expected to differ because the candidate has repaired
#    packing_action parameters. We compare contract, keys, shapes, dtype,
#    finiteness, and no-grad semantics only.
# ------------------------------------------------------------------
candidate_output = candidate_provider.predict(batch)
active_output = active_provider.predict(batch)

if not isinstance(candidate_output, dict) or not isinstance(active_output, dict):
    raise BoundaryError("PROVIDER_OUTPUT_NOT_DICT")

candidate_keys = tuple(sorted(candidate_output))
active_keys = tuple(sorted(active_output))
if candidate_keys != active_keys:
    raise BoundaryError(
        "CANDIDATE_ACTIVE_OUTPUT_KEY_SET_DIFFERS:"
        + json.dumps({"candidate": candidate_keys, "active": active_keys})
    )

for key in ("policy_probability", "value"):
    if key not in candidate_output:
        raise BoundaryError(f"REQUIRED_PROVIDER_OUTPUT_MISSING:{key}")
    if not torch.is_tensor(candidate_output[key]) or not torch.is_tensor(active_output[key]):
        raise BoundaryError(f"REQUIRED_PROVIDER_OUTPUT_NOT_TENSOR:{key}")
    if candidate_output[key].shape != active_output[key].shape:
        raise BoundaryError(
            f"PROVIDER_OUTPUT_SHAPE_DIFFERS:{key}:"
            f"{list(candidate_output[key].shape)}:{list(active_output[key].shape)}"
        )
    if candidate_output[key].dtype != active_output[key].dtype:
        raise BoundaryError(
            f"PROVIDER_OUTPUT_DTYPE_DIFFERS:{key}:"
            f"{candidate_output[key].dtype}:{active_output[key].dtype}"
        )
    if candidate_output[key].requires_grad or active_output[key].requires_grad:
        raise BoundaryError(f"PROVIDER_OUTPUT_REQUIRES_GRAD:{key}")
    if not torch.isfinite(candidate_output[key].detach().cpu()).all():
        raise BoundaryError(f"CANDIDATE_OUTPUT_NONFINITE:{key}")
    if not torch.isfinite(active_output[key].detach().cpu()).all():
        raise BoundaryError(f"ACTIVE_OUTPUT_NONFINITE:{key}")

batch_size = len(probe_root_ids)
policy = candidate_output["policy_probability"]
value = candidate_output["value"]

if policy.ndim != 3 or policy.shape[0] != batch_size or policy.shape[-1] != 20:
    raise BoundaryError(
        f"CANDIDATE_POLICY_SHAPE_INCOMPATIBLE_WITH_RUNNER:{list(policy.shape)}"
    )
if value.ndim != 1 or value.shape[0] != batch_size:
    raise BoundaryError(
        f"CANDIDATE_VALUE_SHAPE_INCOMPATIBLE_WITH_RUNNER:{list(value.shape)}"
    )

# The dedicated provider should be a transparent inference wrapper around
# its model. Verify exact tensor identity for every tensor output.
with torch.inference_mode():
    direct_candidate_output = candidate_provider.model(
        batch.to(candidate_provider.device)
    )

if tuple(sorted(direct_candidate_output)) != candidate_keys:
    raise BoundaryError("DIRECT_MODEL_OUTPUT_KEY_SET_DIFFERS")
for key in candidate_keys:
    lhs = candidate_output[key]
    rhs = direct_candidate_output[key]
    if torch.is_tensor(lhs) != torch.is_tensor(rhs):
        raise BoundaryError(f"DIRECT_MODEL_OUTPUT_TYPE_DIFFERS:{key}")
    if torch.is_tensor(lhs) and not torch.equal(lhs, rhs):
        raise BoundaryError(f"CANDIDATE_PROVIDER_NOT_TRANSPARENT:{key}")

state_fp_after = candidate_model_state_fingerprint(
    candidate_provider.model.state_dict()
)
if state_fp_after != state_fp_before or state_fp_after != CANDIDATE_STATE_FP:
    raise BoundaryError(
        f"CANDIDATE_PROVIDER_STATE_CHANGED_AFTER_INFERENCE:{state_fp_before}:{state_fp_after}"
    )

# The candidate and active outputs SHOULD differ numerically in at least some
# policy entries because the candidate's packing_action branch was repaired.
# This is diagnostic only; equality would be suspicious but is not used as a
# training/promotion gate.
policy_numerically_identical = bool(
    torch.equal(
        candidate_output["policy_probability"].detach().cpu(),
        active_output["policy_probability"].detach().cpu(),
    )
)
value_numerically_identical = bool(
    torch.equal(
        candidate_output["value"].detach().cpu(),
        active_output["value"].detach().cpu(),
    )
)

# ------------------------------------------------------------------
# 6. Post-inference immutable-state verification.
# ------------------------------------------------------------------
post_sha = {
    "candidate_checkpoint": sha256_file(candidate),
    "active_checkpoint": sha256_file(active),
    "registry": sha256_file(registry),
    "candidate_authority": sha256_file(candidate_authority),
    "fresh_authority": sha256_file(fresh_authority),
    "workplan": sha256_file(workplan),
    "provider_source": sha256_file(provider_source),
    "runner_source": sha256_file(runner_source),
    "production_workplan_source": sha256_file(production_workplan_source),
    "ledger": sha256_file(ledger),
    "wave2": sha256_file(wave2),
}
expected_post_sha = {
    "candidate_checkpoint": CANDIDATE_SHA,
    "active_checkpoint": ACTIVE_SHA,
    "registry": REGISTRY_SHA,
    "candidate_authority": CANDIDATE_AUTHORITY_SHA,
    "fresh_authority": FRESH_AUTHORITY_SHA,
    "workplan": WORKPLAN_SHA,
    "provider_source": PROVIDER_SOURCE_SHA,
    "runner_source": RUNNER_SHA,
    "production_workplan_source": PRODUCTION_WORKPLAN_SOURCE_SHA,
    "ledger": LEDGER_SHA,
    "wave2": WAVE2_SHA,
}
if post_sha != expected_post_sha:
    raise BoundaryError(
        "IMMUTABLE_STATE_CHANGED:"
        + json.dumps(
            {"observed": post_sha, "expected": expected_post_sha},
            sort_keys=True,
        )
    )

if torch.cuda.is_initialized():
    raise BoundaryError("CUDA_WAS_INITIALIZED_IN_CPU_PREFLIGHT")

candidate_output_summary = {
    key: tensor_summary(value)
    for key, value in candidate_output.items()
    if torch.is_tensor(value)
}
active_output_summary = {
    key: tensor_summary(value)
    for key, value in active_output.items()
    if torch.is_tensor(value)
}

classification = (
    "AUTHORITATIVE_WORKPLAN_FINGERPRINT_AND_SEARCH_ONLY_CANDIDATE_PROVIDER_"
    "REAL_BATCH_CPU_INTERFACE_CONFIRMED_GPU3_FRESH_MCTS_BEHAVIORAL_CLOSURE_MAY_START"
)

report = {
    "status": "PASS",
    "stage": "120F30E_R9F_C3_R8C4_R1",
    "classification": classification,
    "project_root": str(PROJECT),
    "target_id": TARGET_ID,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "candidate_model_state_fingerprint_before_inference": state_fp_before,
    "candidate_model_state_fingerprint_after_inference": state_fp_after,
    "candidate_authority_sha256": CANDIDATE_AUTHORITY_SHA,
    "fresh8_authority_sha256": FRESH_AUTHORITY_SHA,
    "candidate_workplan_sha256": WORKPLAN_SHA,
    "candidate_workplan_fingerprint": WORKPLAN_FP,
    "workplan_fingerprint_authority": "foldbindrl.mcts.production_workplan._sha",
    "production_workplan_source_sha256": PRODUCTION_WORKPLAN_SOURCE_SHA,
    "fresh8_root_ids": list(FRESH8_ROOT_IDS),
    "real_sample_inventory_count": len(samples),
    "probe_root_ids": list(probe_root_ids),
    "real_batch_type": f"{type(batch).__module__}.{type(batch).__qualname__}",
    "real_batch_to_cpu_type_preserved": True,
    "candidate_provider_id": candidate_provider.provider_id,
    "candidate_provider_readiness": candidate_readiness,
    "active_provider_type": f"{type(active_provider).__module__}.{type(active_provider).__qualname__}",
    "candidate_output_keys": list(candidate_keys),
    "active_output_keys": list(active_keys),
    "candidate_output_summary": candidate_output_summary,
    "active_output_summary": active_output_summary,
    "candidate_provider_transparent_model_forward": True,
    "candidate_policy_numerically_identical_to_active": policy_numerically_identical,
    "candidate_value_numerically_identical_to_active": value_numerically_identical,
    "provider_interface_compatible": True,
    "runner_required_output_keys_verified": True,
    "runner_search_only_opt_in_gate_verified": True,
    "context_artifact_path": str(contexts_path),
    "context_artifact_filename_semantic_sha256": CONTEXT_SHA,
    "context_artifact_raw_file_sha256": context_file_sha,
    "verified_context_artifact_path": str(verified_path),
    "packing_root_artifact_path": str(roots_path),
    "packing_feature_artifact_path": str(packing_features_path),
    "field_artifact_path": str(field_path),
    "field_artifact_filename_semantic_sha256": FIELD_SHA,
    "field_artifact_raw_file_sha256": field_file_sha,
    "rotamer_index_artifact_path": str(rotamer_path),
    "geometry_audit_artifact_path": str(geometry_path),
    "scaffold_root": str(scaffold_root),
    "receptor": str(receptor),
    "frozen_search_config": config,
    "frozen_closure_runtime_constraints": closure,
    "immutable_post_sha256": post_sha,
    "cuda_visible_devices": os.environ.get("CUDA_VISIBLE_DEVICES"),
    "cuda_initialized": torch.cuda.is_initialized(),
    "gpu_used": False,
    "mcts_used": False,
    "on_demand_packing_provider_called": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "replay_modified": False,
    "training_started": False,
    "promotion_started": False,
    "source_modified": False,
    "runner_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "project_cache_modified": False,
    "next": "120F30E_R9F_C3_R8C5_RUN_FRESH_SEARCH_ONLY_MCTS_BEHAVIORAL_CLOSURE_GPU3",
}
REPORT.write_text(
    json.dumps(report, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

detail_lines = [
    f"CLASSIFICATION={classification}",
    f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
    f"CANDIDATE_MODEL_STATE_FINGERPRINT_BEFORE_INFERENCE={state_fp_before}",
    f"CANDIDATE_MODEL_STATE_FINGERPRINT_AFTER_INFERENCE={state_fp_after}",
    f"CANDIDATE_WORKPLAN_SHA256={WORKPLAN_SHA}",
    f"CANDIDATE_WORKPLAN_FINGERPRINT={WORKPLAN_FP}",
    "WORKPLAN_FINGERPRINT_AUTHORITY=foldbindrl.mcts.production_workplan._sha",
    f"PRODUCTION_WORKPLAN_SOURCE_SHA256={PRODUCTION_WORKPLAN_SOURCE_SHA}",
    "FRESH8_ROOT_COUNT=8",
    f"REAL_SAMPLE_INVENTORY_COUNT={len(samples)}",
    "PROBE_ROOT_IDS=" + json.dumps(list(probe_root_ids), separators=(",", ":")),
    f"REAL_BATCH_TYPE={type(batch).__module__}.{type(batch).__qualname__}",
    "REAL_BATCH_TO_CPU_TYPE_PRESERVED=true",
    f"CANDIDATE_PROVIDER_ID={candidate_provider.provider_id}",
    "CANDIDATE_PROVIDER_REAL_BATCH_INFERENCE=true",
    "ACTIVE_PROVIDER_REAL_BATCH_INFERENCE=true",
    "PROVIDER_INTERFACE_COMPATIBLE=true",
    "RUNNER_REQUIRED_OUTPUT_KEYS_VERIFIED=true",
    "RUNNER_SEARCH_ONLY_OPT_IN_GATE_VERIFIED=true",
    "CANDIDATE_PROVIDER_TRANSPARENT_MODEL_FORWARD=true",
    f"CANDIDATE_POLICY_NUMERICALLY_IDENTICAL_TO_ACTIVE={str(policy_numerically_identical).lower()}",
    f"CANDIDATE_VALUE_NUMERICALLY_IDENTICAL_TO_ACTIVE={str(value_numerically_identical).lower()}",
    "POLICY_OUTPUT_SHAPE=" + json.dumps(list(policy.shape), separators=(",", ":")),
    "VALUE_OUTPUT_SHAPE=" + json.dumps(list(value.shape), separators=(",", ":")),
    "FROZEN_MAXIMUM_BRANCHING=4",
    "FROZEN_MAXIMUM_ON_DEMAND_PROPOSALS=8",
    "FROZEN_ON_DEMAND_CANDIDATE_LIMIT=8",
    "FROZEN_ON_DEMAND_CUMULATIVE_PROBABILITY=0.95",
    "FROZEN_ON_DEMAND_PROPOSAL_MULTIPLIER=2",
    "FROZEN_SIMULATIONS_PER_ROOT=32",
    "FROZEN_C_PUCT=2.5",
    "FROZEN_ROOT_DIRICHLET_ALPHA=0.3",
    "FROZEN_ROOT_DIRICHLET_EPSILON=0.25",
    "FROZEN_ROOT_DIRICHLET_SEED=20260812",
    "GPU_USED=false",
    "CUDA_INITIALIZED=false",
    "MCTS_USED=false",
    "ON_DEMAND_PACKING_PROVIDER_CALLED=false",
    "TERMINAL_EVALUATION_STARTED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    "PROMOTION_STARTED=false",
    "SOURCE_MODIFIED=false",
    "RUNNER_MODIFIED=false",
    "CHECKPOINT_MODIFIED=false",
    "REGISTRY_MODIFIED=false",
    "REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false",
    "WAVE2_MODIFIED=false",
    "CACHE_MODIFIED=false",
    "NEXT=120F30E_R9F_C3_R8C5_RUN_FRESH_SEARCH_ONLY_MCTS_BEHAVIORAL_CLOSURE_GPU3",
]
DETAILS.write_text("\n".join(detail_lines) + "\n", encoding="utf-8")
print("\n".join(detail_lines))
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C4 PYTHON FAILURE =====" >>"$LOG"
  tail -80 "$LOG" >&2 || true
  fail 120 "C3_R8C4_CPU_PREFLIGHT_REAL_BATCH_INTERFACE_FAILED"
fi

[ -f "$REPORT" ] || fail 120 "R8C4_REPORT_MISSING"
[ -f "$DETAILS" ] || fail 120 "R8C4_DETAILS_MISSING"

grep -E \
'^(CLASSIFICATION|CANDIDATE_CHECKPOINT_SHA256|CANDIDATE_MODEL_STATE_FINGERPRINT_BEFORE_INFERENCE|CANDIDATE_MODEL_STATE_FINGERPRINT_AFTER_INFERENCE|CANDIDATE_WORKPLAN_SHA256|CANDIDATE_WORKPLAN_FINGERPRINT|WORKPLAN_FINGERPRINT_AUTHORITY|PRODUCTION_WORKPLAN_SOURCE_SHA256|FRESH8_ROOT_COUNT|REAL_SAMPLE_INVENTORY_COUNT|PROBE_ROOT_IDS|REAL_BATCH_TYPE|REAL_BATCH_TO_CPU_TYPE_PRESERVED|CANDIDATE_PROVIDER_ID|CANDIDATE_PROVIDER_REAL_BATCH_INFERENCE|ACTIVE_PROVIDER_REAL_BATCH_INFERENCE|PROVIDER_INTERFACE_COMPATIBLE|RUNNER_REQUIRED_OUTPUT_KEYS_VERIFIED|RUNNER_SEARCH_ONLY_OPT_IN_GATE_VERIFIED|CANDIDATE_PROVIDER_TRANSPARENT_MODEL_FORWARD|CANDIDATE_POLICY_NUMERICALLY_IDENTICAL_TO_ACTIVE|CANDIDATE_VALUE_NUMERICALLY_IDENTICAL_TO_ACTIVE|POLICY_OUTPUT_SHAPE|VALUE_OUTPUT_SHAPE|FROZEN_MAXIMUM_BRANCHING|FROZEN_MAXIMUM_ON_DEMAND_PROPOSALS|FROZEN_ON_DEMAND_CANDIDATE_LIMIT|FROZEN_ON_DEMAND_CUMULATIVE_PROBABILITY|FROZEN_ON_DEMAND_PROPOSAL_MULTIPLIER|FROZEN_SIMULATIONS_PER_ROOT|FROZEN_C_PUCT|FROZEN_ROOT_DIRICHLET_ALPHA|FROZEN_ROOT_DIRICHLET_EPSILON|FROZEN_ROOT_DIRICHLET_SEED|GPU_USED|CUDA_INITIALIZED|MCTS_USED|ON_DEMAND_PACKING_PROVIDER_CALLED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
