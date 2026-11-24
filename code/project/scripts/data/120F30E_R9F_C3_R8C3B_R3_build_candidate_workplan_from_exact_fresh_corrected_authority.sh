#!/usr/bin/env bash
# Stage 120F30E_R9F_C3_R8C3B_R3
# Build exactly one content-addressed Fresh8 candidate-bound SEARCH-ONLY MCTS
# workplan from the verified fresh-corrected-canary authority.
#
# This stage DOES:
#   - verify the exact Fresh8 authority and its semantic fingerprint;
#   - verify the validated search-only candidate authority;
#   - recompute the candidate model-state fingerprint through the installed
#     provider fingerprint helper(s);
#   - map the frozen Fresh8 search configuration onto the exact executor
#     ProductionSearchConfig envelope without changing search knobs;
#   - recompute candidate-bound production task identities;
#   - recompute search_config_fingerprint and workplan_fingerprint;
#   - write one new content-addressed SEARCH-ONLY workplan artifact.
#
# This stage DOES NOT:
#   - use GPU;
#   - run provider inference or MCTS;
#   - run ESMFold/Boltz/PyRosetta;
#   - start terminal evaluation/native backup/replay/training/promotion;
#   - modify source, runner, checkpoints, registry, replay, terminal ledgers,
#     prior Wave2, or persistent on-demand packing decisions.

set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C3B_R3"
TMP_ROOT="/tmp/a_x"
REPORT="${TMP_ROOT}/${STAGE}_candidate_bound_fresh8_workplan.json"
DETAILS="${TMP_ROOT}/${STAGE}_candidate_bound_fresh8_workplan.txt"
LOG="${TMP_ROOT}/${STAGE}_candidate_bound_fresh8_workplan.log"

mkdir -p "${TMP_ROOT}"

if [[ ! -d "${PROJECT}" ]]; then
    echo "STAGE_${STAGE}_STATUS=FAIL"
    echo "REASON=PROJECT_NOT_FOUND"
    exit 121
fi
if [[ ! -x "${PYTHON}" ]]; then
    echo "STAGE_${STAGE}_STATUS=FAIL"
    echo "REASON=PYTHON_NOT_EXECUTABLE"
    exit 122
fi

export PYTHONPATH="${PROJECT}/src${PYTHONPATH:+:${PYTHONPATH}}"
# Hard CPU-only boundary.
export CUDA_VISIBLE_DEVICES=""

"${PYTHON}" - "${PROJECT}" "${REPORT}" "${DETAILS}" >"${LOG}" 2>&1 <<'PY'
from __future__ import annotations

import ast
import hashlib
import inspect
import json
import os
import re
import sys
from dataclasses import asdict
from pathlib import Path
from typing import Any, Mapping

PROJECT = Path(sys.argv[1]).resolve()
REPORT = Path(sys.argv[2]).resolve()
DETAILS = Path(sys.argv[3]).resolve()

TARGET_ID = "pdl1_generic_v1"
PARENT_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
FRESH_AUTHORITY_SHA = "bf5f0c9fee84f4b6a89994f660a005719c13fb82cb3eeb65e3e97ef20518c48e"
PACKING_ROOT_SHA = "30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
RUNNER_SHA = "c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"
PRODUCTION_WORKPLAN_SOURCE_SHA = "0533c8369a741e67ef9c7cb02d017d1ac37be97220c61cd7dd047f5f3870257a"
FRESH_AUTHORITY_SOURCE_SHA = "d29234f9997be35edc4d3ec148a4a76cf0bc94154ecd1a51a361053202bc1dc8"

FRESH8 = (
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
    "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
    "7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
    "ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
    "ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
    "f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
)
FRESH8_SET = set(FRESH8)
HEX64 = re.compile(r"^[0-9a-f]{64}$")

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

def require_sha(value: Any, label: str) -> str:
    text = str(value)
    if HEX64.fullmatch(text) is None:
        raise BoundaryError(f"{label}_NOT_SHA256:{text!r}")
    return text

def read_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except Exception as error:
        raise BoundaryError(f"JSON_READ_FAILED:{path}:{error}") from error
    if not isinstance(value, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def require_content_addressed(path: Path, expected_sha: str, label: str) -> dict[str, Any]:
    path = path.resolve()
    if not path.is_file():
        raise BoundaryError(f"{label}_MISSING:{path}")
    observed = sha256_file(path)
    if observed != expected_sha or path.stem != expected_sha:
        raise BoundaryError(
            f"{label}_HASH_DIFFERS:path={path}:stem={path.stem}:sha={observed}:expected={expected_sha}"
        )
    return read_json(path)

def locate_by_stem(
    sha: str,
    *,
    contract: str | None = None,
    roots: tuple[Path, ...] = (),
) -> tuple[Path, dict[str, Any], int]:
    candidates: list[tuple[Path, dict[str, Any]]] = []
    seen: set[Path] = set()
    for root in roots:
        if not root.exists():
            continue
        direct = root / f"{sha}.json"
        paths = [direct] if direct.is_file() else list(root.rglob(f"{sha}.json"))
        for path in paths:
            rp = path.resolve()
            if rp in seen:
                continue
            seen.add(rp)
            if sha256_file(rp) != sha:
                continue
            obj = read_json(rp)
            if contract is not None and obj.get("contract") != contract:
                continue
            candidates.append((rp, obj))
    if not candidates:
        raise BoundaryError(f"CONTENT_ADDRESSED_ARTIFACT_NOT_FOUND:{sha}:{contract}")
    # Multiple byte-identical copies are allowed; semantic authority is the SHA.
    candidates.sort(key=lambda item: str(item[0]))
    return candidates[0][0], candidates[0][1], len(candidates)

def fingerprint_helper_results(modules, *, state_dict, model) -> dict[str, str]:
    results: dict[str, str] = {}
    for module in modules:
        for name in dir(module):
            low = name.lower()
            if "fingerprint" not in low:
                continue
            if "state" not in low and "model" not in low:
                continue
            fn = getattr(module, name)
            if not callable(fn):
                continue
            # Only invoke single-argument helpers. Do not guess multi-argument APIs.
            try:
                sig = inspect.signature(fn)
            except Exception:
                continue
            params = [
                p for p in sig.parameters.values()
                if p.kind in (p.POSITIONAL_ONLY, p.POSITIONAL_OR_KEYWORD)
                and p.default is inspect._empty
            ]
            if len(params) != 1:
                continue
            for label, arg in (("state_dict", state_dict), ("model", model)):
                try:
                    value = fn(arg)
                except Exception:
                    continue
                text = str(value)
                if HEX64.fullmatch(text):
                    results[f"{module.__name__}.{name}({label})"] = text
    return results

def snapshot_sha(path: Path) -> str | None:
    return sha256_file(path) if path.is_file() else None

# ---------------------------------------------------------------------
# 1. Exact source modules / runner authority.
# ---------------------------------------------------------------------
import torch
from foldbindrl.context.generalized_multi_scaffold import canonical
import foldbindrl.mcts.production_workplan as production
import foldbindrl.mcts.fresh_corrected_canary_authority as fresh
import foldbindrl.model.search_only_candidate_policy_value_provider as candidate_provider_module
import foldbindrl.model.active_policy_value_provider as active_provider_module

production_source = Path(production.__file__).resolve()
fresh_source = Path(fresh.__file__).resolve()
candidate_provider_source = Path(candidate_provider_module.__file__).resolve()
active_provider_source = Path(active_provider_module.__file__).resolve()
runner_source = (PROJECT / "scripts/run/run_gpu3_packing_puct_search.py").resolve()

expected_source = {
    production_source: PRODUCTION_WORKPLAN_SOURCE_SHA,
    fresh_source: FRESH_AUTHORITY_SOURCE_SHA,
    runner_source: RUNNER_SHA,
}
for path, expected in expected_source.items():
    if not path.is_file() or sha256_file(path) != expected:
        raise BoundaryError(
            f"PINNED_SOURCE_DIFFERS:{path}:{snapshot_sha(path)}:{expected}"
        )

runner_text = runner_source.read_text(encoding="utf-8")
runner_tree = ast.parse(runner_text)
required_runner_tokens = (
    "PRODUCTION_MCTS_WORKPLAN_CONTRACT",
    "--search-only-candidate-authority",
    "load_search_only_candidate_policy_value_provider",
    'workplan.get("checkpoint_sha256")',
    'config["maximum_branching"]',
    'config["c_puct"]',
    'config["inference_batch_size"]',
    'config["simulations_per_root"]',
    'config["maximum_pending_terminal_requests_per_root"]',
)
missing_runner_tokens = [token for token in required_runner_tokens if token not in runner_text]
if missing_runner_tokens:
    raise BoundaryError(f"RUNNER_CONTRACT_TOKENS_MISSING:{missing_runner_tokens}")

# ---------------------------------------------------------------------
# 2. Freeze mutation-sensitive pre-state.
# ---------------------------------------------------------------------
pointer_path = PROJECT / "releases/model_registry" / TARGET_ID / "CURRENT.json"
parent_checkpoint = (
    PROJECT / "checkpoints/mcts_policy_value" / f"{PARENT_SHA}.pt"
)
candidate_checkpoint = (
    PROJECT / "checkpoints/packing_action_warmup_candidates" / f"{CANDIDATE_SHA}.pt"
)
if not pointer_path.is_file():
    raise BoundaryError("ACTIVE_POINTER_MISSING")
pointer_before_sha = sha256_file(pointer_path)
pointer = read_json(pointer_path)
if (
    pointer.get("status") != "ACTIVE"
    or pointer.get("target_id") != TARGET_ID
    or int(pointer.get("generation", -1)) != 3
    or pointer.get("checkpoint_sha256") != PARENT_SHA
):
    raise BoundaryError(f"ACTIVE_POINTER_DIFFERS:{pointer}")

if (
    not parent_checkpoint.is_file()
    or sha256_file(parent_checkpoint) != PARENT_SHA
):
    raise BoundaryError("PARENT_CHECKPOINT_DIFFERS")
if (
    not candidate_checkpoint.is_file()
    or sha256_file(candidate_checkpoint) != CANDIDATE_SHA
):
    raise BoundaryError("CANDIDATE_CHECKPOINT_DIFFERS")

parent_before_sha = sha256_file(parent_checkpoint)
candidate_before_sha = sha256_file(candidate_checkpoint)

# Pin the prior Wave2 artifact if it is still present; it must never change.
WAVE2_SHA = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
wave2_paths = sorted(PROJECT.glob(f"cache/**/{WAVE2_SHA}.json"))
wave2_before = {
    str(p.resolve()): sha256_file(p)
    for p in wave2_paths
    if p.is_file()
}

# ---------------------------------------------------------------------
# 3. Exact Fresh8 corrected authority.
# ---------------------------------------------------------------------
fresh_path = (
    PROJECT
    / "cache/fresh_corrected_canary_authorities"
    / f"{FRESH_AUTHORITY_SHA}.json"
).resolve()
fresh_doc = require_content_addressed(
    fresh_path, FRESH_AUTHORITY_SHA, "FRESH8_AUTHORITY"
)
fresh_contract = str(
    getattr(fresh, "FRESH_CORRECTED_CANARY_AUTHORITY_CONTRACT")
)
if fresh_doc.get("contract") != fresh_contract:
    raise BoundaryError(
        f"FRESH8_AUTHORITY_CONTRACT_DIFFERS:{fresh_doc.get('contract')}:{fresh_contract}"
    )

fresh_core = dict(fresh_doc)
fresh_observed_fp = str(fresh_core.pop("authority_fingerprint", ""))
fresh_recomputed_fp = str(getattr(fresh, "_sha")(fresh_core))
if fresh_observed_fp != fresh_recomputed_fp:
    raise BoundaryError(
        f"FRESH8_AUTHORITY_FINGERPRINT_DIFFERS:{fresh_observed_fp}:{fresh_recomputed_fp}"
    )

fresh_config = fresh.FreshCorrectedCanaryConfig(**dict(fresh_doc["search_config"]))
fresh_config.validate()
if fresh_config.fingerprint != fresh_doc.get("search_config_fingerprint"):
    raise BoundaryError("FRESH8_SEARCH_CONFIG_FINGERPRINT_DIFFERS")

fresh_tasks = fresh_doc.get("tasks")
if not isinstance(fresh_tasks, list) or len(fresh_tasks) != 8:
    raise BoundaryError("FRESH8_TASK_COUNT_DIFFERS")
fresh_root_ids = [str(task.get("root_id")) for task in fresh_tasks]
if set(fresh_root_ids) != FRESH8_SET or len(set(fresh_root_ids)) != 8:
    raise BoundaryError(f"FRESH8_ROOT_SET_DIFFERS:{fresh_root_ids}")
if (
    fresh_doc.get("target_id") != TARGET_ID
    or fresh_doc.get("checkpoint_sha256") != PARENT_SHA
    or fresh_doc.get("source_packing_roots_sha256") != PACKING_ROOT_SHA
    or fresh_doc.get("checkpoint_frozen_for_run") is not True
    or fresh_doc.get("old_wave_resume_allowed") is not False
    or fresh_doc.get("reward_transfer_from_prior_run") is not False
    or int(fresh_doc.get("native_terminal_backup_count_at_start", -1)) != 0
):
    raise BoundaryError("FRESH8_FROZEN_AUTHORITY_FLAGS_DIFFER")

expected_fresh_config = {
    "simulations_per_root": 32,
    "maximum_branching": 4,
    "c_puct": 2.5,
    "root_dirichlet_enabled": True,
    "root_dirichlet_alpha": 0.3,
    "root_dirichlet_epsilon": 0.25,
    "root_dirichlet_seed": 20260812,
    "inference_batch_size": 8,
    "terminal_candidate_budget": 8,
    "maximum_candidates_per_root": 2,
    "on_demand_candidate_limit": 8,
    "on_demand_cumulative_probability": 0.95,
    "maximum_on_demand_proposals": 8,
    "physical_gpu_id": 3,
}
observed_fresh_config = dict(fresh_doc["search_config"])
if observed_fresh_config != expected_fresh_config:
    raise BoundaryError(
        "FRESH8_FROZEN_SEARCH_CONFIG_DIFFERS:"
        + json.dumps(observed_fresh_config, sort_keys=True)
    )

# ---------------------------------------------------------------------
# 4. Exact source packing roots + terminal truth.
# ---------------------------------------------------------------------
packing_contract = "packing-bound-mcts-seed-root-collection-v1"
packing_path, packing_doc, packing_copy_count = locate_by_stem(
    PACKING_ROOT_SHA,
    contract=packing_contract,
    roots=(PROJECT / "cache", PROJECT / "data"),
)
if packing_doc.get("target_id") != TARGET_ID:
    raise BoundaryError("PACKING_ROOT_TARGET_DIFFERS")

truth_sha = require_sha(
    fresh_doc.get("source_terminal_truth_sha256"),
    "SOURCE_TERMINAL_TRUTH_SHA",
)
truth_contract = "terminal-truth-value-label-ledger-v1"
truth_path, truth_doc, truth_copy_count = locate_by_stem(
    truth_sha,
    contract=truth_contract,
    roots=(PROJECT / "cache", PROJECT / "data"),
)
if truth_doc.get("target_id") != TARGET_ID:
    raise BoundaryError("TERMINAL_TRUTH_TARGET_DIFFERS")

root_rows = packing_doc.get("roots")
label_rows = truth_doc.get("labels")
if not isinstance(root_rows, list) or not isinstance(label_rows, list):
    raise BoundaryError("PACKING_OR_TRUTH_INVENTORY_ABSENT")
root_by_id = {str(row["root_id"]): row for row in root_rows}
label_by_root = {str(row["root_id"]): row for row in label_rows}
if len(root_by_id) != len(root_rows) or len(label_by_root) != len(label_rows):
    raise BoundaryError("PACKING_OR_TRUTH_IDENTITY_DUPLICATED")

for task in fresh_tasks:
    root_id = str(task["root_id"])
    root = root_by_id.get(root_id)
    label = label_by_root.get(root_id)
    if root is None or label is None:
        raise BoundaryError(f"FRESH8_SOURCE_ROW_MISSING:{root_id}")
    if (
        str(root.get("context_id")) != str(task.get("context_id"))
        or str(root.get("scaffold_id")) != str(task.get("scaffold_id"))
        or str(root.get("pose_id")) != str(task.get("pose_id"))
        or dict(root.get("initial_mcts_state", {})) != dict(task.get("initial_state", {}))
        or str(label.get("label_id")) != str(task.get("source_terminal_label_id"))
        or float(label.get("value_target")) != float(task.get("known_root_value_target"))
        or str(label.get("context_id")) != str(task.get("context_id"))
    ):
        raise BoundaryError(f"FRESH8_SOURCE_BINDING_DIFFERS:{root_id}")

# ---------------------------------------------------------------------
# 5. Resolve exactly one validated search-only candidate authority.
# ---------------------------------------------------------------------
authority_dir = PROJECT / "cache/search_only_candidate_authorities"
authority_contract_values = {
    str(getattr(candidate_provider_module, name))
    for name in dir(candidate_provider_module)
    if "AUTHORITY" in name.upper()
    and "CONTRACT" in name.upper()
    and isinstance(getattr(candidate_provider_module, name), str)
}
authority_candidates: dict[str, tuple[Path, dict[str, Any]]] = {}
if authority_dir.is_dir():
    for path in sorted(authority_dir.glob("*.json")):
        if HEX64.fullmatch(path.stem) is None:
            continue
        if sha256_file(path) != path.stem:
            continue
        doc = read_json(path)
        if authority_contract_values and str(doc.get("contract")) not in authority_contract_values:
            continue
        checkpoint_fields = (
            doc.get("checkpoint_sha256"),
            doc.get("candidate_checkpoint_sha256"),
        )
        if CANDIDATE_SHA not in checkpoint_fields:
            continue
        authority_candidates[path.stem] = (path.resolve(), doc)

if len(authority_candidates) != 1:
    raise BoundaryError(
        "SEARCH_ONLY_CANDIDATE_AUTHORITY_NOT_UNIQUE:"
        + json.dumps(sorted(authority_candidates), separators=(",", ":"))
    )
candidate_authority_sha, (candidate_authority_path, candidate_authority) = next(
    iter(authority_candidates.items())
)

# The authority artifact and provider readiness are deliberately different
# contracts. R8C2 authority stores provenance + search-only safety semantics;
# learned-policy readiness is a runtime property exposed by provider.readiness.
expected_authority_keys = {
    "contract",
    "candidate_checkpoint_sha256",
    "candidate_model_state_fingerprint",
    "parent_active_checkpoint_sha256",
    "r7_independent_audit_sha256",
    "r8c0_adapter_contract_audit_sha256",
    "r8c1_boundary_audit_sha256",
    "search_only",
    "production_mcts_eligible",
    "production_rl_training_eligible",
    "promotion_eligible",
}
if set(candidate_authority) != expected_authority_keys:
    raise BoundaryError(
        "CANDIDATE_AUTHORITY_SCHEMA_DIFFERS:"
        + json.dumps(
            {
                "missing": sorted(expected_authority_keys - set(candidate_authority)),
                "extra": sorted(set(candidate_authority) - expected_authority_keys),
            },
            sort_keys=True,
            separators=(",", ":"),
        )
    )
if candidate_authority.get("candidate_checkpoint_sha256") != CANDIDATE_SHA:
    raise BoundaryError("CANDIDATE_AUTHORITY_CHECKPOINT_DIFFERS")
if candidate_authority.get("parent_active_checkpoint_sha256") != PARENT_SHA:
    raise BoundaryError(
        "CANDIDATE_AUTHORITY_PARENT_DIFFERS:"
        f"{candidate_authority.get('parent_active_checkpoint_sha256')}:{PARENT_SHA}"
    )
if candidate_authority.get("search_only") is not True:
    raise BoundaryError("CANDIDATE_AUTHORITY_SEARCH_ONLY_DIFFERS")
for key in (
    "production_mcts_eligible",
    "production_rl_training_eligible",
    "promotion_eligible",
):
    if candidate_authority.get(key) is not False:
        raise BoundaryError(f"CANDIDATE_AUTHORITY_REQUIRED_FALSE_DIFFERS:{key}")
for key in (
    "r7_independent_audit_sha256",
    "r8c0_adapter_contract_audit_sha256",
    "r8c1_boundary_audit_sha256",
):
    if HEX64.fullmatch(str(candidate_authority.get(key, ""))) is None:
        raise BoundaryError(f"CANDIDATE_AUTHORITY_PROVENANCE_SHA_DIFFERS:{key}")

# Exact loader verification on CPU only.
loader = getattr(
    candidate_provider_module,
    "load_search_only_candidate_policy_value_provider",
)
provider = loader(
    candidate_checkpoint,
    authority=candidate_authority_path,
    device="cpu",
)
provider_checkpoint = Path(provider.checkpoint_path).resolve()
if provider_checkpoint != candidate_checkpoint.resolve():
    raise BoundaryError("SEARCH_ONLY_PROVIDER_CHECKPOINT_PATH_DIFFERS")

expected_provider_readiness = {
    "provider_id": str(
        getattr(candidate_provider_module, "SEARCH_ONLY_CANDIDATE_PROVIDER_ID")
    ),
    "learned_policy_ready": True,
    "search_only_candidate": True,
    "search_only_mcts_closure_eligible": True,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "promotion_eligible": False,
}
provider_readiness = dict(provider.readiness)
if provider_readiness != expected_provider_readiness:
    raise BoundaryError(
        "SEARCH_ONLY_PROVIDER_READINESS_DIFFERS:"
        + json.dumps(provider_readiness, sort_keys=True, separators=(",", ":"))
    )

# ---------------------------------------------------------------------
# 6. Recompute BOTH fingerprint domains explicitly.
# ---------------------------------------------------------------------
# These helpers are intentionally NOT equivalent:
#   - search_only_candidate_policy_value_provider.candidate_model_state_fingerprint
#       hashes the candidate state_dict contract used by the R8C2 authority.
#   - active_policy_value_provider.model_state_fingerprint
#       hashes the loaded runtime model contract used by production provider audits.
# R8C2/R8C1 already established the state_dict fingerprint as the candidate
# provenance authority.  The production-shaped workplan's
# `model_state_fingerprint` must retain production runtime-model semantics.
try:
    payload = torch.load(candidate_checkpoint, map_location="cpu", weights_only=False)
except TypeError:
    payload = torch.load(candidate_checkpoint, map_location="cpu")
if not isinstance(payload, Mapping) or not isinstance(
    payload.get("model_state_dict"), Mapping
):
    raise BoundaryError("CANDIDATE_PAYLOAD_MODEL_STATE_ABSENT")
state_dict = payload["model_state_dict"]
model = getattr(provider, "model", None)
if model is None:
    model = getattr(provider, "_model", None)
if model is None:
    raise BoundaryError("SEARCH_ONLY_PROVIDER_MODEL_ABSENT")

candidate_state_fp_helper = getattr(
    candidate_provider_module,
    "candidate_model_state_fingerprint",
    None,
)
runtime_model_fp_helper = getattr(
    active_provider_module,
    "model_state_fingerprint",
    None,
)
if not callable(candidate_state_fp_helper):
    raise BoundaryError("CANDIDATE_STATE_FINGERPRINT_HELPER_NOT_RESOLVED")
if not callable(runtime_model_fp_helper):
    raise BoundaryError("RUNTIME_MODEL_FINGERPRINT_HELPER_NOT_RESOLVED")

candidate_model_state_fp = str(candidate_state_fp_helper(state_dict))
loaded_candidate_model_state_fp = str(
    candidate_state_fp_helper(model.state_dict())
)
runtime_model_state_fp = str(runtime_model_fp_helper(model))

for label, value in (
    ("CANDIDATE_MODEL_STATE_FINGERPRINT", candidate_model_state_fp),
    ("LOADED_CANDIDATE_MODEL_STATE_FINGERPRINT", loaded_candidate_model_state_fp),
    ("RUNTIME_MODEL_STATE_FINGERPRINT", runtime_model_state_fp),
):
    if HEX64.fullmatch(value) is None:
        raise BoundaryError(f"{label}_NOT_SHA256:{value}")

authority_model_state_fp = str(
    candidate_authority.get("candidate_model_state_fingerprint", "")
)
if authority_model_state_fp != candidate_model_state_fp:
    raise BoundaryError(
        f"CANDIDATE_MODEL_STATE_FINGERPRINT_DIFFERS:{authority_model_state_fp}:{candidate_model_state_fp}"
    )
if loaded_candidate_model_state_fp != candidate_model_state_fp:
    raise BoundaryError(
        "CANDIDATE_STATE_DICT_NOT_PRESERVED_AFTER_PROVIDER_LOAD:"
        f"{candidate_model_state_fp}:{loaded_candidate_model_state_fp}"
    )

# The two domains are allowed to differ.  Record the difference explicitly
# instead of imposing a false equality invariant.
fingerprint_domain_relation = (
    "DISTINCT_SEMANTIC_DOMAINS"
    if runtime_model_state_fp != candidate_model_state_fp
    else "COINCIDENTAL_EQUAL_DIGESTS_DISTINCT_SEMANTICS"
)
helper_results = {
    "foldbindrl.model.search_only_candidate_policy_value_provider."
    "candidate_model_state_fingerprint(raw_state_dict)": candidate_model_state_fp,
    "foldbindrl.model.search_only_candidate_policy_value_provider."
    "candidate_model_state_fingerprint(loaded_model_state_dict)":
        loaded_candidate_model_state_fp,
    "foldbindrl.model.active_policy_value_provider."
    "model_state_fingerprint(loaded_model)": runtime_model_state_fp,
}

# ---------------------------------------------------------------------
# 7. Exact frozen Fresh8 -> production executor config mapping.
# ---------------------------------------------------------------------
# The production runner has no global terminal_candidate_budget field. Its
# exact per-root terminal-request cap is maximum_pending_terminal_requests_per_root.
# The verified Fresh8 authority's maximum_candidates_per_root=2 is the exact
# corresponding per-root cap. No numeric search knob is loosened.
runtime_config = production.ProductionSearchConfig(
    simulations_per_root=int(observed_fresh_config["simulations_per_root"]),
    maximum_branching=int(observed_fresh_config["maximum_branching"]),
    c_puct=float(observed_fresh_config["c_puct"]),
    root_dirichlet_enabled=bool(observed_fresh_config["root_dirichlet_enabled"]),
    root_dirichlet_alpha=float(observed_fresh_config["root_dirichlet_alpha"]),
    root_dirichlet_epsilon=float(observed_fresh_config["root_dirichlet_epsilon"]),
    root_dirichlet_seed=int(observed_fresh_config["root_dirichlet_seed"]),
    inference_batch_size=int(observed_fresh_config["inference_batch_size"]),
    maximum_pending_terminal_requests_per_root=int(
        observed_fresh_config["maximum_candidates_per_root"]
    ),
    physical_gpu_id=int(observed_fresh_config["physical_gpu_id"]),
)
runtime_config.validate()
runtime_search_config = asdict(runtime_config)
runtime_search_config_fp = runtime_config.fingerprint

# Frozen limits that are CLI/runtime authorities and MUST be explicit at R8C4.
closure_runtime_constraints = {
    "on_demand_candidate_limit": int(
        observed_fresh_config["on_demand_candidate_limit"]
    ),
    "on_demand_cumulative_probability": float(
        observed_fresh_config["on_demand_cumulative_probability"]
    ),
    # Runner expresses the same frozen 8-proposal ceiling as branch4 × multiplier2.
    "on_demand_proposal_multiplier": 2,
    "maximum_on_demand_proposals": int(
        observed_fresh_config["maximum_on_demand_proposals"]
    ),
    "terminal_evaluation_allowed": False,
    "native_terminal_backup_allowed": False,
    "training_allowed": False,
    "promotion_allowed": False,
    "old_wave2_resume_allowed": False,
}

if (
    runtime_search_config["simulations_per_root"] != 32
    or runtime_search_config["maximum_branching"] != 4
    or float(runtime_search_config["c_puct"]) != 2.5
    or runtime_search_config["root_dirichlet_enabled"] is not True
    or float(runtime_search_config["root_dirichlet_alpha"]) != 0.3
    or float(runtime_search_config["root_dirichlet_epsilon"]) != 0.25
    or int(runtime_search_config["root_dirichlet_seed"]) != 20260812
    or runtime_search_config["inference_batch_size"] != 8
    or runtime_search_config["maximum_pending_terminal_requests_per_root"] != 2
    or int(observed_fresh_config["on_demand_candidate_limit"]) != 8
    or float(observed_fresh_config["on_demand_cumulative_probability"]) != 0.95
    or int(observed_fresh_config["maximum_on_demand_proposals"]) != 8
    or runtime_search_config["physical_gpu_id"] != 3
):
    raise BoundaryError(
        "EXECUTOR_SEARCH_CONFIG_MAPPING_DIFFERS:"
        + json.dumps(runtime_search_config, sort_keys=True)
    )

# ---------------------------------------------------------------------
# 8. Candidate-bound production-envelope task identities.
# ---------------------------------------------------------------------
production_task_contract = str(
    getattr(production, "PRODUCTION_MCTS_TASK_CONTRACT")
)
production_workplan_contract = str(
    getattr(production, "PRODUCTION_MCTS_WORKPLAN_CONTRACT")
)
sha_helper = getattr(production, "_sha")

candidate_tasks = []
for source_task in fresh_tasks:
    root_id = str(source_task["root_id"])
    context_id = str(source_task["context_id"])
    label = label_by_root[root_id]
    identity = {
        "contract": "production-mcts-search-task-identity-v1",
        "target_id": TARGET_ID,
        "root_id": root_id,
        "context_id": context_id,
        "checkpoint_sha256": CANDIDATE_SHA,
        "search_config_fingerprint": runtime_search_config_fp,
    }
    task_id = sha_helper(identity)
    candidate_tasks.append(
        {
            "contract": production_task_contract,
            "task_id": task_id,
            "root_id": root_id,
            "context_id": context_id,
            "scaffold_id": str(source_task["scaffold_id"]),
            "pose_id": str(source_task["pose_id"]),
            "initial_state": dict(source_task["initial_state"]),
            "known_root_terminal_label_id": str(
                source_task["source_terminal_label_id"]
            ),
            "known_root_terminal_decision_fingerprint": str(
                label["terminal_decision_fingerprint"]
            ),
            "known_root_value_target": float(
                source_task["known_root_value_target"]
            ),
            "policy_source": "VALIDATED_SEARCH_ONLY_CANDIDATE_LEARNED_POLICY",
            "leaf_value_source": (
                "VALIDATED_SEARCH_ONLY_CANDIDATE_VALUE_HEAD_"
                "NOT_NATIVE_TERMINAL_TRUTH"
            ),
            "dynamic_packing_transition_required": True,
            "novel_terminal_structure_evaluation_required": False,
            "execution_status": "PENDING",
            "source_fresh_corrected_task_id": str(source_task["task_id"]),
            "source_fresh_corrected_authority_sha256": FRESH_AUTHORITY_SHA,
        }
    )

if len({task["task_id"] for task in candidate_tasks}) != 8:
    raise BoundaryError("CANDIDATE_TASK_ID_COLLISION")
if {task["root_id"] for task in candidate_tasks} != FRESH8_SET:
    raise BoundaryError("CANDIDATE_TASK_ROOT_SET_DIFFERS")
if any(
    task["task_id"] == source["task_id"]
    for task, source in zip(candidate_tasks, fresh_tasks, strict=True)
):
    raise BoundaryError("CANDIDATE_TASK_ID_WAS_NOT_RECOMPUTED")

# ---------------------------------------------------------------------
# 9. Build candidate-bound SEARCH-ONLY production envelope.
# ---------------------------------------------------------------------
candidate_authority_contract = str(candidate_authority["contract"])
core = {
    "contract": production_workplan_contract,
    "target_id": TARGET_ID,
    "source_bootstrap_provider_audit_sha256": None,
    # Compatibility field required by the existing production workplan schema.
    # The bound artifact is explicitly a SEARCH-ONLY candidate authority, not
    # a promoted production-provider audit.
    "source_policy_value_provider_audit_sha256": candidate_authority_sha,
    "policy_value_provider_audit_contract": candidate_authority_contract,
    "source_fresh_corrected_authority_sha256": FRESH_AUTHORITY_SHA,
    "source_terminal_truth_ledger_sha256": truth_sha,
    "source_packing_root_artifact_sha256": PACKING_ROOT_SHA,
    "parent_checkpoint_sha256": PARENT_SHA,
    "checkpoint_sha256": CANDIDATE_SHA,
    # Production-workplan compatibility field: use the production runtime-model
    # fingerprint semantic, not the candidate state_dict semantic.
    "model_state_fingerprint": runtime_model_state_fp,
    # Search-only provenance extension: preserves the exact R8C2 candidate
    # state_dict authority without pretending it is the production helper.
    "candidate_model_state_fingerprint": candidate_model_state_fp,
    "model_state_fingerprint_semantics":
        "ACTIVE_POLICY_VALUE_PROVIDER_RUNTIME_MODEL_V1",
    "candidate_model_state_fingerprint_semantics":
        "SEARCH_ONLY_CANDIDATE_STATE_DICT_V1",
    "source_fresh_search_config": dict(observed_fresh_config),
    "source_fresh_search_config_fingerprint": str(
        fresh_doc["search_config_fingerprint"]
    ),
    "search_config_boundary_mapping": {
        "simulations_per_root": "IDENTICAL",
        "maximum_branching": "IDENTICAL",
        "c_puct": "IDENTICAL",
        "root_dirichlet_enabled": "IDENTICAL",
        "root_dirichlet_alpha": "IDENTICAL",
        "root_dirichlet_epsilon": "IDENTICAL",
        "root_dirichlet_seed": "IDENTICAL",
        "inference_batch_size": "IDENTICAL",
        "physical_gpu_id": "IDENTICAL",
        "maximum_pending_terminal_requests_per_root":
            "SOURCE_FRESH_MAXIMUM_CANDIDATES_PER_ROOT",
        "source_terminal_candidate_budget":
            int(observed_fresh_config["terminal_candidate_budget"]),
    },
    "search_config": runtime_search_config,
    "search_config_fingerprint": runtime_search_config_fp,
    "task_count": 8,
    "root_count": 8,
    "context_count": len({task["context_id"] for task in candidate_tasks}),
    "scaffold_count": len({task["scaffold_id"] for task in candidate_tasks}),
    "planned_simulation_count": 8 * int(runtime_config.simulations_per_root),
    "tasks": candidate_tasks,
    "leaf_evaluation_contract": {
        "neural_bootstrap_is_terminal_truth": False,
        "native_terminal_truth_requires_terminal_label": True,
        "novel_terminal_requires_structure_workplan": False,
        "search_only_behavioral_closure": True,
    },
    "backup_commit_contract": {
        "identity": "SEARCH_ID_PLUS_SIMULATION_ID",
        "full_path_required": True,
        "duplicate_receipt_rejected": True,
        "neural_leaf_backup_is_not_native_terminal_backup": True,
        "native_terminal_backup_forbidden_in_this_stage": True,
    },
    "search_only_candidate_workplan": True,
    "search_only_behavioral_closure_only": True,
    "production_contract_spoof_forbidden": True,
    "candidate_checkpoint_is_promoted": False,
    "checkpoint_frozen_for_run": True,
    "fresh_tree_only": True,
    "old_wave2_resume_allowed": False,
    "reward_transfer_from_prior_run": False,
    "closure_runtime_constraints": closure_runtime_constraints,
    "workplan_status": "READY",
    "execution_status": "PENDING",
    "native_terminal_tree_backup_count": 0,
    "policy_supervision_record_count": 0,
    "rl_replay_record_count": 0,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "promotion_eligible": False,
}
document = {**core, "workplan_fingerprint": sha_helper(core)}

# Recompute all dynamic identities independently one more time.
if document["workplan_fingerprint"] != sha_helper(
    {k: v for k, v in document.items() if k != "workplan_fingerprint"}
):
    raise BoundaryError("WORKPLAN_FINGERPRINT_RECOMPUTE_DIFFERS")
if document["search_config_fingerprint"] != production.ProductionSearchConfig(
    **document["search_config"]
).fingerprint:
    raise BoundaryError("SEARCH_CONFIG_FINGERPRINT_RECOMPUTE_DIFFERS")
for task in document["tasks"]:
    identity = {
        "contract": "production-mcts-search-task-identity-v1",
        "target_id": TARGET_ID,
        "root_id": task["root_id"],
        "context_id": task["context_id"],
        "checkpoint_sha256": CANDIDATE_SHA,
        "search_config_fingerprint": runtime_search_config_fp,
    }
    if task["task_id"] != sha_helper(identity):
        raise BoundaryError(f"TASK_ID_RECOMPUTE_DIFFERS:{task['root_id']}")

# ---------------------------------------------------------------------
# 10. Content-addressed write to a search-only cache namespace.
# ---------------------------------------------------------------------
cache_root = (
    PROJECT / "cache/search_only_candidate_mcts_workplans"
).resolve()
cache_root.mkdir(parents=True, exist_ok=True)
payload_bytes = canonical(document)
artifact_sha = hashlib.sha256(payload_bytes).hexdigest()
workplan_path = cache_root / f"{artifact_sha}.json"

preexisting_same = workplan_path.is_file()
if preexisting_same and workplan_path.read_bytes() != payload_bytes:
    raise BoundaryError("CONTENT_ADDRESS_COLLISION")
if not preexisting_same:
    temporary = cache_root / f".{artifact_sha}.tmp.{os.getpid()}"
    temporary.write_bytes(payload_bytes)
    if sha256_file(temporary) != artifact_sha:
        temporary.unlink(missing_ok=True)
        raise BoundaryError("TEMPORARY_WORKPLAN_HASH_DIFFERS")
    os.replace(temporary, workplan_path)

if sha256_file(workplan_path) != artifact_sha:
    raise BoundaryError("WRITTEN_WORKPLAN_HASH_DIFFERS")
roundtrip = read_json(workplan_path)
if roundtrip != document:
    raise BoundaryError("WRITTEN_WORKPLAN_ROUNDTRIP_DIFFERS")
if (
    roundtrip.get("contract") != production_workplan_contract
    or roundtrip.get("checkpoint_sha256") != CANDIDATE_SHA
    or roundtrip.get("source_fresh_corrected_authority_sha256")
        != FRESH_AUTHORITY_SHA
    or roundtrip.get("source_policy_value_provider_audit_sha256")
        != candidate_authority_sha
    or roundtrip.get("search_only_candidate_workplan") is not True
    or roundtrip.get("production_mcts_eligible") is not False
    or roundtrip.get("production_rl_training_eligible") is not False
    or roundtrip.get("promotion_eligible") is not False
):
    raise BoundaryError("WRITTEN_WORKPLAN_SEARCH_ONLY_GATE_DIFFERS")

# ---------------------------------------------------------------------
# 11. Post-state immutability audit.
# ---------------------------------------------------------------------
if sha256_file(pointer_path) != pointer_before_sha:
    raise BoundaryError("ACTIVE_POINTER_CHANGED")
if sha256_file(parent_checkpoint) != parent_before_sha:
    raise BoundaryError("PARENT_CHECKPOINT_CHANGED")
if sha256_file(candidate_checkpoint) != candidate_before_sha:
    raise BoundaryError("CANDIDATE_CHECKPOINT_CHANGED")

wave2_after = {
    str(p.resolve()): sha256_file(p)
    for p in sorted(PROJECT.glob(f"cache/**/{WAVE2_SHA}.json"))
    if p.is_file()
}
if wave2_after != wave2_before:
    raise BoundaryError("PRIOR_WAVE2_CHANGED")

# Search-only provider must remain CPU and no model inference was invoked.
provider_device = None
try:
    first_parameter = next(model.parameters())
    provider_device = str(first_parameter.device)
except StopIteration:
    provider_device = "NO_PARAMETERS"
if provider_device != "cpu":
    raise BoundaryError(f"SEARCH_ONLY_PROVIDER_NOT_CPU:{provider_device}")

classification = (
    "EXACT_FRESH_CORRECTED_FRESH8_AUTHORITY_REBOUND_TO_VALIDATED_"
    "SEARCH_ONLY_CANDIDATE_WORKPLAN_WITH_RECOMPUTED_DYNAMIC_IDENTITIES"
)
next_stage = (
    "120F30E_R9F_C3_R8C4_RUN_FRESH_SEARCH_ONLY_MCTS_BEHAVIORAL_CLOSURE_GPU3"
)

report = {
    "stage": "120F30E_R9F_C3_R8C3B_R3",
    "status": "PASS",
    "classification": classification,
    "target_id": TARGET_ID,
    "parent_checkpoint_sha256": PARENT_SHA,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "candidate_model_state_fingerprint": candidate_model_state_fp,
    "loaded_candidate_model_state_fingerprint": loaded_candidate_model_state_fp,
    "runtime_model_state_fingerprint": runtime_model_state_fp,
    "fingerprint_domain_relation": fingerprint_domain_relation,
    "model_state_fingerprint_helper_results": helper_results,
    "candidate_state_dict_preserved_after_provider_load": True,
    "fresh_corrected_authority_path": str(fresh_path),
    "fresh_corrected_authority_sha256": FRESH_AUTHORITY_SHA,
    "fresh_corrected_authority_fingerprint": fresh_observed_fp,
    "fresh_search_config": observed_fresh_config,
    "fresh_search_config_fingerprint": fresh_doc["search_config_fingerprint"],
    "runtime_search_config": runtime_search_config,
    "runtime_search_config_fingerprint": runtime_search_config_fp,
    "search_config_boundary_mapping": core["search_config_boundary_mapping"],
    "candidate_authority_path": str(candidate_authority_path),
    "candidate_authority_sha256": candidate_authority_sha,
    "candidate_authority_contract": candidate_authority_contract,
    "candidate_authority_schema_verified": True,
    "candidate_authority_search_only_verified": True,
    "search_only_provider_readiness": provider_readiness,
    "search_only_provider_readiness_verified": True,
    "packing_root_path": str(packing_path),
    "packing_root_sha256": PACKING_ROOT_SHA,
    "packing_root_copy_count": packing_copy_count,
    "terminal_truth_path": str(truth_path),
    "terminal_truth_sha256": truth_sha,
    "terminal_truth_copy_count": truth_copy_count,
    "task_count": 8,
    "candidate_task_ids": [
        {"root_id": task["root_id"], "task_id": task["task_id"]}
        for task in candidate_tasks
    ],
    "workplan_contract": production_workplan_contract,
    "workplan_fingerprint": document["workplan_fingerprint"],
    "artifact_sha256": artifact_sha,
    "cache_path": str(workplan_path),
    "roundtrip_verified": True,
    "preexisting_identical_artifact": preexisting_same,
    "search_only_candidate_workplan": True,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "promotion_eligible": False,
    "fresh_tree_only": True,
    "old_wave2_resume_allowed": False,
    "on_demand_candidate_limit": 8,
    "on_demand_cumulative_probability": 0.95,
    "on_demand_proposal_multiplier": 2,
    "maximum_on_demand_proposals": 8,
    "source_modified": False,
    "runner_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": not preexisting_same,
    "gpu_used": False,
    "provider_inference_called": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "terminal_evaluation_started": False,
    "promotion_started": False,
    "next": next_stage,
}
REPORT.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

lines = [
    f"CLASSIFICATION={classification}",
    f"FRESH8_AUTHORITY_SHA256={FRESH_AUTHORITY_SHA}",
    f"FRESH8_AUTHORITY_FINGERPRINT={fresh_observed_fp}",
    f"FRESH8_SOURCE_SEARCH_CONFIG_FINGERPRINT={fresh_doc['search_config_fingerprint']}",
    "FRESH8_ON_DEMAND_AUTHORITY_FIELDS_VERIFIED=true",
    f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
    f"CANDIDATE_MODEL_STATE_FINGERPRINT={candidate_model_state_fp}",
    f"LOADED_CANDIDATE_MODEL_STATE_FINGERPRINT={loaded_candidate_model_state_fp}",
    f"RUNTIME_MODEL_STATE_FINGERPRINT={runtime_model_state_fp}",
    f"FINGERPRINT_DOMAIN_RELATION={fingerprint_domain_relation}",
    "CANDIDATE_STATE_DICT_PRESERVED_AFTER_PROVIDER_LOAD=true",
    f"SEARCH_ONLY_CANDIDATE_AUTHORITY_SHA256={candidate_authority_sha}",
    f"SEARCH_ONLY_CANDIDATE_AUTHORITY_CONTRACT={candidate_authority_contract}",
    "RUNTIME_SEARCH_CONFIG="
    + json.dumps(runtime_search_config, sort_keys=True, separators=(",", ":")),
    f"RUNTIME_SEARCH_CONFIG_FINGERPRINT={runtime_search_config_fp}",
    "FROZEN_ON_DEMAND_CANDIDATE_LIMIT=8",
    "FROZEN_ON_DEMAND_CUMULATIVE_PROBABILITY=0.95",
    "FROZEN_ON_DEMAND_PROPOSAL_MULTIPLIER=2",
    "FROZEN_MAXIMUM_ON_DEMAND_PROPOSALS=8",
    "FRESH8_ROOT_COUNT=8",
    "TASK_IDENTITY_RECOMPUTED=true",
    "MODEL_STATE_FINGERPRINT_DOMAINS_RECOMPUTED=true",
    "SEARCH_CONFIG_FINGERPRINT_RECOMPUTED=true",
    "WORKPLAN_FINGERPRINT_RECOMPUTED=true",
    f"WORKPLAN_FINGERPRINT={document['workplan_fingerprint']}",
    f"WORKPLAN_ARTIFACT_SHA256={artifact_sha}",
    f"WORKPLAN={workplan_path}",
    "WORKPLAN_ROUNDTRIP_VERIFIED=true",
    "SEARCH_ONLY_CANDIDATE_WORKPLAN=true",
    "PRODUCTION_MCTS_ELIGIBLE=false",
    "PRODUCTION_RL_TRAINING_ELIGIBLE=false",
    "PROMOTION_ELIGIBLE=false",
    "FRESH_TREE_ONLY=true",
    "OLD_WAVE2_RESUME_ALLOWED=false",
    "SOURCE_MODIFIED=false",
    "RUNNER_MODIFIED=false",
    "CHECKPOINT_MODIFIED=false",
    "REGISTRY_MODIFIED=false",
    "REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false",
    "WAVE2_MODIFIED=false",
    f"CACHE_MODIFIED={str(not preexisting_same).lower()}",
    "GPU_USED=false",
    "PROVIDER_INFERENCE_CALLED=false",
    "MCTS_USED=false",
    "TERMINAL_EVALUATION_STARTED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    "PROMOTION_STARTED=false",
    f"NEXT={next_stage}",
]
DETAILS.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("\n".join(lines))
PY

rc=$?

if [[ ${rc} -ne 0 ]]; then
    echo "STAGE_${STAGE}_STATUS=FAIL"
    echo "REASON=C3_R8C3B_R3_CANDIDATE_WORKPLAN_BUILD_FAILED"
    echo "RC=${rc}"
    if [[ -s "${LOG}" ]]; then
        tail -n 1 "${LOG}" | sed 's/^/ERROR=/'
    fi
    echo "REPORT=${REPORT}"
    echo "DETAILS=${DETAILS}"
    echo "LOG=${LOG}"
    exit "${rc}"
fi

grep -E \
'^(CLASSIFICATION|FRESH8_AUTHORITY_SHA256|FRESH8_AUTHORITY_FINGERPRINT|FRESH8_SOURCE_SEARCH_CONFIG_FINGERPRINT|FRESH8_ON_DEMAND_AUTHORITY_FIELDS_VERIFIED|CANDIDATE_CHECKPOINT_SHA256|CANDIDATE_MODEL_STATE_FINGERPRINT|LOADED_CANDIDATE_MODEL_STATE_FINGERPRINT|RUNTIME_MODEL_STATE_FINGERPRINT|FINGERPRINT_DOMAIN_RELATION|CANDIDATE_STATE_DICT_PRESERVED_AFTER_PROVIDER_LOAD|SEARCH_ONLY_CANDIDATE_AUTHORITY_SHA256|SEARCH_ONLY_CANDIDATE_AUTHORITY_CONTRACT|RUNTIME_SEARCH_CONFIG|RUNTIME_SEARCH_CONFIG_FINGERPRINT|FROZEN_ON_DEMAND_CANDIDATE_LIMIT|FROZEN_ON_DEMAND_CUMULATIVE_PROBABILITY|FROZEN_ON_DEMAND_PROPOSAL_MULTIPLIER|FROZEN_MAXIMUM_ON_DEMAND_PROPOSALS|FRESH8_ROOT_COUNT|TASK_IDENTITY_RECOMPUTED|MODEL_STATE_FINGERPRINT_DOMAINS_RECOMPUTED|SEARCH_CONFIG_FINGERPRINT_RECOMPUTED|WORKPLAN_FINGERPRINT_RECOMPUTED|WORKPLAN_FINGERPRINT|WORKPLAN_ARTIFACT_SHA256|WORKPLAN|WORKPLAN_ROUNDTRIP_VERIFIED|SEARCH_ONLY_CANDIDATE_WORKPLAN|PRODUCTION_MCTS_ELIGIBLE|PRODUCTION_RL_TRAINING_ELIGIBLE|PROMOTION_ELIGIBLE|FRESH_TREE_ONLY|OLD_WAVE2_RESUME_ALLOWED|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"${DETAILS}"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
