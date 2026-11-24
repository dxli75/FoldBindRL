#!/usr/bin/env bash
# Stage 120F30E_R9F_C3_R8C3B
# Build a content-addressed, search-only candidate-bound Fresh8 workplan.
#
# Scope:
#   - NO src/foldbindrl/** modification
#   - NO runner modification
#   - NO checkpoint / registry / replay / ledger / prior-wave modification
#   - NO GPU
#   - NO provider inference
#   - CPU-only search-only provider loader validation is permitted
#   - Writes exactly one dedicated search-only candidate workplan cache artifact
#     plus /tmp/a_x report/details/log.
#
# This stage deliberately does NOT promote the warmup candidate.  The emitted
# workplan keeps production_mcts_eligible=false and production_rl_training_eligible=false.

set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C3B"
TMP_ROOT="/tmp/a_x"
REPORT="${TMP_ROOT}/${STAGE}_candidate_bound_fresh8_workplan.json"
DETAILS="${TMP_ROOT}/${STAGE}_candidate_bound_fresh8_workplan.txt"
LOG="${TMP_ROOT}/${STAGE}_candidate_bound_fresh8_workplan.log"

mkdir -p "${TMP_ROOT}"

if [[ ! -x "${PYTHON}" ]]; then
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=PYTHON_NOT_EXECUTABLE"
  echo "PYTHON=${PYTHON}"
  exit 121
fi

if [[ ! -d "${PROJECT}" ]]; then
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=PROJECT_NOT_FOUND"
  echo "PROJECT=${PROJECT}"
  exit 122
fi

export PYTHONPATH="${PROJECT}/src${PYTHONPATH:+:${PYTHONPATH}}"
export CUDA_VISIBLE_DEVICES=""

"${PYTHON}" - "${PROJECT}" "${REPORT}" "${DETAILS}" >"${LOG}" 2>&1 <<'PY'
from __future__ import annotations

import hashlib
import json
import os
import re
import sys
import traceback
from pathlib import Path
from typing import Any, Mapping

PROJECT = Path(sys.argv[1]).resolve()
REPORT = Path(sys.argv[2]).resolve()
DETAILS = Path(sys.argv[3]).resolve()

CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
PARENT_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
PACKING_ROOT_SHA = "30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
TARGET_ID = "pdl1_generic_v1"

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

CANDIDATE = (
    PROJECT
    / "checkpoints"
    / "packing_action_warmup_candidates"
    / f"{CANDIDATE_SHA}.pt"
)
PARENT = (
    PROJECT
    / "checkpoints"
    / "mcts_policy_value"
    / f"{PARENT_SHA}.pt"
)
REGISTRY = PROJECT / "releases" / "model_registry" / TARGET_ID / "CURRENT.json"

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

def canonical_bytes(value: Any) -> bytes:
    return json.dumps(
        value,
        ensure_ascii=False,
        sort_keys=True,
        separators=(",", ":"),
        allow_nan=False,
    ).encode("utf-8")

def load_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))

def is_content_addressed_json(path: Path) -> bool:
    return (
        path.is_file()
        and path.suffix == ".json"
        and HEX64.fullmatch(path.stem) is not None
        and sha256_file(path) == path.stem
    )

def iter_json(root: Path):
    if not root.exists():
        return
    for base, dirs, files in os.walk(root):
        # Avoid expensive or irrelevant trees.
        dirs[:] = [
            d for d in dirs
            if d not in {
                ".git", "__pycache__", "node_modules", "outputs",
                "runs", "logs", "tmp",
            }
        ]
        for name in files:
            if name.endswith(".json"):
                yield Path(base) / name

def collect_hex_values_by_key_fragment(value: Any, fragment: str) -> set[str]:
    out: set[str] = set()
    if isinstance(value, Mapping):
        for key, item in value.items():
            if fragment in str(key).lower() and isinstance(item, str):
                candidate = item.strip().lower()
                if HEX64.fullmatch(candidate):
                    out.add(candidate)
            out.update(collect_hex_values_by_key_fragment(item, fragment))
    elif isinstance(value, list):
        for item in value:
            out.update(collect_hex_values_by_key_fragment(item, fragment))
    return out

def require_file_sha(path: Path, expected: str, label: str) -> None:
    if not path.is_file():
        raise RuntimeError(f"{label}_MISSING:{path}")
    observed = sha256_file(path)
    if observed != expected:
        raise RuntimeError(f"{label}_SHA256_DIFFERS:{observed}")

# Exact project authorities resolved in R8C3A_R1.
from foldbindrl.mcts.production_workplan import (  # noqa: E402
    PRODUCTION_MCTS_WORKPLAN_CONTRACT,
    ProductionSearchConfig,
    _sha as production_sha,
)

import foldbindrl.mcts.production_workplan as production_workplan_module  # noqa: E402

PRODUCTION_WORKPLAN_SOURCE = Path(production_workplan_module.__file__).resolve()
EXPECTED_PRODUCTION_WORKPLAN_SOURCE_SHA = (
    "0533c8369a741e67ef9c7cb02d017d1ac37be97220c61cd7dd047f5f3870257a"
)
if sha256_file(PRODUCTION_WORKPLAN_SOURCE) != EXPECTED_PRODUCTION_WORKPLAN_SOURCE_SHA:
    raise RuntimeError("PRODUCTION_WORKPLAN_AUTHORITY_SOURCE_SHA_DIFFERS")

require_file_sha(CANDIDATE, CANDIDATE_SHA, "CANDIDATE_CHECKPOINT")
require_file_sha(PARENT, PARENT_SHA, "PARENT_CHECKPOINT")
if not REGISTRY.is_file():
    raise RuntimeError("REGISTRY_MISSING")
registry_sha_before = sha256_file(REGISTRY)
registry_before = load_json(REGISTRY)
if (
    str(registry_before.get("checkpoint_sha256")) != PARENT_SHA
    or int(registry_before.get("generation", -1)) != 3
):
    raise RuntimeError("ACTIVE_REGISTRY_POINTER_DIFFERS_FROM_FROZEN_GEN3")

# Validate candidate payload parent lineage without touching GPU.
import torch  # noqa: E402

try:
    payload = torch.load(CANDIDATE, map_location="cpu", weights_only=False)
except TypeError:
    payload = torch.load(CANDIDATE, map_location="cpu")

if not isinstance(payload, Mapping):
    raise RuntimeError("CANDIDATE_PAYLOAD_NOT_MAPPING")
if str(payload.get("contract")) != "packing-action-geometry-sgd-warmup-candidate-v1":
    raise RuntimeError("CANDIDATE_CONTRACT_DIFFERS")
if str(payload.get("parent_checkpoint_sha256")) != PARENT_SHA:
    raise RuntimeError("CANDIDATE_PARENT_CHECKPOINT_DIFFERS")
if not isinstance(payload.get("model_state_dict"), Mapping):
    raise RuntimeError("CANDIDATE_MODEL_STATE_DICT_MISSING")

# ---------------------------------------------------------------------------
# Resolve the exact search-only candidate authority by asking the installed
# search-only provider loader itself to validate candidate + authority on CPU.
# No predict()/inference call is made.
# ---------------------------------------------------------------------------
from foldbindrl.model.search_only_candidate_policy_value_provider import (  # noqa: E402
    load_search_only_candidate_policy_value_provider,
)

authority_candidates: list[tuple[str, Path, Mapping[str, Any], Any]] = []
seen_authority_digests: set[str] = set()

search_roots = (
    PROJECT / "cache",
    Path("/tmp/a_x"),
)
for root in search_roots:
    for path in iter_json(root):
        try:
            # Cheap content filter before JSON parsing.
            if path.stat().st_size > 16 * 1024 * 1024:
                continue
            text = path.read_text(encoding="utf-8")
            if CANDIDATE_SHA not in text:
                continue
            obj = json.loads(text)
            if not isinstance(obj, Mapping):
                continue
            contract = str(obj.get("contract", "")).lower()
            if "candidate" not in contract or "search" not in contract:
                continue

            digest = sha256_file(path)
            if digest in seen_authority_digests:
                continue

            # The runtime loader is the semantic authority.  If this succeeds,
            # the authority/checkpoint binding and candidate state contract are
            # validated by current installed source.
            provider = load_search_only_candidate_policy_value_provider(
                CANDIDATE,
                authority=path,
                device="cpu",
            )
            seen_authority_digests.add(digest)
            authority_candidates.append((digest, path.resolve(), obj, provider))
        except Exception:
            continue

if len(authority_candidates) != 1:
    rows = [
        {
            "sha256": digest,
            "path": str(path),
            "contract": obj.get("contract"),
        }
        for digest, path, obj, _provider in authority_candidates
    ]
    raise RuntimeError(
        "SEARCH_ONLY_CANDIDATE_AUTHORITY_NOT_UNIQUE:"
        + json.dumps(rows, sort_keys=True)
    )

authority_sha, authority_path, authority, candidate_provider = authority_candidates[0]
authority_contract = str(authority.get("contract", ""))
if not authority_contract:
    raise RuntimeError("CANDIDATE_AUTHORITY_CONTRACT_MISSING")

# Exact model-state fingerprint must be present in the authority/provider
# chain validated by the runtime loader.
fingerprints = collect_hex_values_by_key_fragment(authority, "model_state_fingerprint")
for attr in dir(candidate_provider):
    if "model_state_fingerprint" not in attr.lower():
        continue
    try:
        value = getattr(candidate_provider, attr)
    except Exception:
        continue
    if isinstance(value, str) and HEX64.fullmatch(value.strip().lower()):
        fingerprints.add(value.strip().lower())

statistics = getattr(candidate_provider, "statistics", None)
if callable(statistics):
    try:
        stats = statistics()
    except Exception:
        stats = None
    if isinstance(stats, Mapping):
        fingerprints.update(
            collect_hex_values_by_key_fragment(stats, "model_state_fingerprint")
        )

if len(fingerprints) != 1:
    raise RuntimeError(
        "CANDIDATE_MODEL_STATE_FINGERPRINT_NOT_UNIQUE:"
        + json.dumps(sorted(fingerprints))
    )
candidate_model_state_fingerprint = next(iter(fingerprints))

# Ensure provider is bound to the exact candidate path if it exposes a path.
provider_checkpoint_path = getattr(candidate_provider, "checkpoint_path", None)
if provider_checkpoint_path is not None:
    if Path(provider_checkpoint_path).resolve() != CANDIDATE:
        raise RuntimeError("SEARCH_ONLY_PROVIDER_CHECKPOINT_PATH_DIFFERS")

# ---------------------------------------------------------------------------
# Resolve one authoritative parent-bound Fresh8 production workplan.
# We intentionally require:
#   * exact Fresh8 root inventory,
#   * exact Gen3 parent checkpoint,
#   * exact packing-root artifact,
#   * exact frozen search dimensions,
#   * exact ProductionSearchConfig fingerprint round-trip,
#   * content-addressed artifact bytes.
# If more than one semantic authority survives, fail closed.
# ---------------------------------------------------------------------------
def frozen_config_matches(config: Mapping[str, Any]) -> bool:
    try:
        return (
            int(config["simulations_per_root"]) == 32
            and int(config["maximum_branching"]) == 4
            and abs(float(config["c_puct"]) - 2.5) <= 1e-12
            and bool(config["root_dirichlet_enabled"]) is True
            and abs(float(config["root_dirichlet_alpha"]) - 0.3) <= 1e-12
            and abs(float(config["root_dirichlet_epsilon"]) - 0.25) <= 1e-12
            and int(config["root_dirichlet_seed"]) == 20260812
            and int(config["inference_batch_size"]) == 8
            and int(config["physical_gpu_id"]) == 3
            and 1 <= int(config["maximum_pending_terminal_requests_per_root"]) <= 8
        )
    except Exception:
        return False

source_workplans: dict[str, tuple[Path, Mapping[str, Any]]] = {}

for path in iter_json(PROJECT / "cache"):
    try:
        if not is_content_addressed_json(path):
            continue
        obj = load_json(path)
        if not isinstance(obj, Mapping):
            continue
        if obj.get("contract") != PRODUCTION_MCTS_WORKPLAN_CONTRACT:
            continue
        if str(obj.get("target_id")) != TARGET_ID:
            continue
        if str(obj.get("checkpoint_sha256")) != PARENT_SHA:
            continue
        if str(obj.get("source_packing_root_artifact_sha256")) != PACKING_ROOT_SHA:
            continue
        tasks = obj.get("tasks")
        if not isinstance(tasks, list) or len(tasks) != 8:
            continue
        root_ids = {str(task.get("root_id")) for task in tasks}
        if root_ids != FRESH8_SET:
            continue
        if int(obj.get("task_count", -1)) != 8 or int(obj.get("root_count", -1)) != 8:
            continue
        config_dict = obj.get("search_config")
        if not isinstance(config_dict, Mapping) or not frozen_config_matches(config_dict):
            continue
        try:
            config = ProductionSearchConfig(**dict(config_dict))
            config.validate()
        except Exception:
            continue
        if config.fingerprint != str(obj.get("search_config_fingerprint")):
            continue
        source_core = dict(obj)
        observed_workplan_fp = str(source_core.pop("workplan_fingerprint", ""))
        if production_sha(source_core) != observed_workplan_fp:
            continue
        source_workplans[path.stem] = (path.resolve(), obj)
    except Exception:
        continue

if len(source_workplans) != 1:
    summary = []
    for digest, (path, obj) in sorted(source_workplans.items()):
        summary.append(
            {
                "sha256": digest,
                "path": str(path),
                "search_config_fingerprint": obj.get("search_config_fingerprint"),
                "model_state_fingerprint": obj.get("model_state_fingerprint"),
                "source_policy_value_provider_audit_sha256": obj.get(
                    "source_policy_value_provider_audit_sha256"
                ),
            }
        )
    raise RuntimeError(
        "AUTHORITATIVE_PARENT_FRESH8_WORKPLAN_NOT_UNIQUE:"
        + json.dumps(summary, sort_keys=True)
    )

source_workplan_sha, (source_workplan_path, source_workplan) = next(
    iter(source_workplans.items())
)

config = ProductionSearchConfig(**dict(source_workplan["search_config"]))
config.validate()
search_config_fingerprint = config.fingerprint
if search_config_fingerprint != source_workplan["search_config_fingerprint"]:
    raise RuntimeError("SOURCE_SEARCH_CONFIG_FINGERPRINT_RECOMPUTE_DIFFERS")

# ---------------------------------------------------------------------------
# Recompute all candidate-bound task identities using the exact formula from
# src/foldbindrl/mcts/production_workplan.py:155-165.
# ---------------------------------------------------------------------------
new_tasks: list[dict[str, Any]] = []
old_task_ids: set[str] = set()
new_task_ids: set[str] = set()

for source_task in source_workplan["tasks"]:
    root_id = str(source_task["root_id"])
    context_id = str(source_task["context_id"])
    identity = {
        "contract": "production-mcts-search-task-identity-v1",
        "target_id": str(source_workplan["target_id"]),
        "root_id": root_id,
        "context_id": context_id,
        "checkpoint_sha256": CANDIDATE_SHA,
        "search_config_fingerprint": search_config_fingerprint,
    }
    task = dict(source_task)
    old_task_id = str(task["task_id"])
    new_task_id = production_sha(identity)
    task["task_id"] = new_task_id

    # No non-identity task field is permitted to drift.
    source_without_id = dict(source_task)
    source_without_id.pop("task_id", None)
    candidate_without_id = dict(task)
    candidate_without_id.pop("task_id", None)
    if source_without_id != candidate_without_id:
        raise RuntimeError(f"TASK_NON_IDENTITY_FIELD_DRIFT:{root_id}")

    old_task_ids.add(old_task_id)
    new_task_ids.add(new_task_id)
    new_tasks.append(task)

if len(new_tasks) != 8 or {str(v["root_id"]) for v in new_tasks} != FRESH8_SET:
    raise RuntimeError("CANDIDATE_TASK_INVENTORY_DIFFERS_FROM_FRESH8")
if len(new_task_ids) != 8:
    raise RuntimeError("CANDIDATE_TASK_IDENTITY_COLLISION")
if old_task_ids & new_task_ids:
    raise RuntimeError("OLD_TASK_ID_REUSED_AFTER_CHECKPOINT_REBIND")

# ---------------------------------------------------------------------------
# Candidate-bound search-only workplan.
#
# The runner currently requires PRODUCTION_MCTS_WORKPLAN_CONTRACT at its parser
# boundary.  We therefore preserve that structural contract, but explicitly
# bind provenance to the search-only candidate authority and keep both
# production eligibility flags false.  No promotion is asserted.
# ---------------------------------------------------------------------------
core = dict(source_workplan)
core.pop("workplan_fingerprint", None)

core["source_bootstrap_provider_audit_sha256"] = None
core["source_policy_value_provider_audit_sha256"] = authority_sha
core["policy_value_provider_audit_contract"] = authority_contract
core["checkpoint_sha256"] = CANDIDATE_SHA
core["model_state_fingerprint"] = candidate_model_state_fingerprint
core["search_config"] = dict(source_workplan["search_config"])
core["search_config_fingerprint"] = search_config_fingerprint
core["tasks"] = new_tasks

# Frozen fail-closed semantics remain explicit.
core["workplan_status"] = "READY"
core["execution_status"] = "PENDING"
core["native_terminal_tree_backup_count"] = 0
core["policy_supervision_record_count"] = 0
core["rl_replay_record_count"] = 0
core["production_mcts_eligible"] = False
core["production_rl_training_eligible"] = False

# Dedicated search-only provenance fields.  These do not claim promotion.
core["search_only_candidate_authority_sha256"] = authority_sha
core["search_only_candidate_authority_contract"] = authority_contract
core["search_only_candidate_behavioral_closure_only"] = True
core["checkpoint_promotion_status"] = "NOT_PROMOTED"

# Exact workplan fingerprint authority: _sha(core).
document = {**core, "workplan_fingerprint": production_sha(core)}

if document["checkpoint_sha256"] != CANDIDATE_SHA:
    raise RuntimeError("CANDIDATE_WORKPLAN_CHECKPOINT_BINDING_DIFFERS")
if document["search_config_fingerprint"] != source_workplan["search_config_fingerprint"]:
    raise RuntimeError("SEARCH_CONFIG_FINGERPRINT_WAS_NOT_PRESERVED")
if document["source_packing_root_artifact_sha256"] != PACKING_ROOT_SHA:
    raise RuntimeError("PACKING_ROOT_PROVENANCE_DRIFT")
if document["production_mcts_eligible"] is not False:
    raise RuntimeError("SEARCH_ONLY_WORKPLAN_FALSELY_CLAIMS_PRODUCTION_MCTS_ELIGIBILITY")
if document["production_rl_training_eligible"] is not False:
    raise RuntimeError("SEARCH_ONLY_WORKPLAN_FALSELY_CLAIMS_RL_TRAINING_ELIGIBILITY")
if document["checkpoint_promotion_status"] != "NOT_PROMOTED":
    raise RuntimeError("SEARCH_ONLY_WORKPLAN_FALSELY_CLAIMS_PROMOTION")

# Ensure the only source-task change is task_id, and the only source-workplan
# dynamic changes are the explicitly audited candidate-binding fields.
allowed_top_level_changes = {
    "source_bootstrap_provider_audit_sha256",
    "source_policy_value_provider_audit_sha256",
    "policy_value_provider_audit_contract",
    "checkpoint_sha256",
    "model_state_fingerprint",
    "tasks",
    "search_only_candidate_authority_sha256",
    "search_only_candidate_authority_contract",
    "search_only_candidate_behavioral_closure_only",
    "checkpoint_promotion_status",
}
source_core_compare = dict(source_workplan)
source_core_compare.pop("workplan_fingerprint", None)
candidate_core_compare = dict(core)

all_keys = set(source_core_compare) | set(candidate_core_compare)
unexpected_drift = []
for key in sorted(all_keys):
    if key in allowed_top_level_changes:
        continue
    if source_core_compare.get(key) != candidate_core_compare.get(key):
        unexpected_drift.append(key)
if unexpected_drift:
    raise RuntimeError(
        "UNEXPECTED_NON_IDENTITY_WORKPLAN_DRIFT:" + ",".join(unexpected_drift)
    )

# Content-addressed write in a dedicated search-only namespace.
cache_root = PROJECT / "cache" / "search_only_candidate_mcts_workplans"
cache_root.mkdir(parents=True, exist_ok=True)
artifact_bytes = canonical_bytes(document)
artifact_sha = hashlib.sha256(artifact_bytes).hexdigest()
artifact_path = cache_root / f"{artifact_sha}.json"

if artifact_path.exists():
    if sha256_file(artifact_path) != artifact_sha:
        raise RuntimeError("EXISTING_CANDIDATE_WORKPLAN_CONTENT_ADDRESS_COLLISION")
    existing = load_json(artifact_path)
    if existing != document:
        raise RuntimeError("EXISTING_CANDIDATE_WORKPLAN_DOCUMENT_DIFFERS")
else:
    tmp = cache_root / f".{artifact_sha}.tmp.{os.getpid()}"
    tmp.write_bytes(artifact_bytes)
    if sha256_file(tmp) != artifact_sha:
        tmp.unlink(missing_ok=True)
        raise RuntimeError("CANDIDATE_WORKPLAN_PRECOMMIT_HASH_DIFFERS")
    os.replace(tmp, artifact_path)

if sha256_file(artifact_path) != artifact_sha:
    raise RuntimeError("CANDIDATE_WORKPLAN_ROUNDTRIP_SHA_DIFFERS")
roundtrip = load_json(artifact_path)
if roundtrip != document:
    raise RuntimeError("CANDIDATE_WORKPLAN_ROUNDTRIP_DOCUMENT_DIFFERS")

# Postconditions: registry/checkpoints remain byte-identical.
registry_sha_after = sha256_file(REGISTRY)
if registry_sha_after != registry_sha_before:
    raise RuntimeError("REGISTRY_MODIFIED_DURING_WORKPLAN_BUILD")
require_file_sha(CANDIDATE, CANDIDATE_SHA, "CANDIDATE_CHECKPOINT_POST")
require_file_sha(PARENT, PARENT_SHA, "PARENT_CHECKPOINT_POST")

report = {
    "stage": "120F30E_R9F_C3_R8C3B",
    "status": "PASS",
    "classification": (
        "CONTENT_ADDRESSED_SEARCH_ONLY_CANDIDATE_BOUND_FRESH8_WORKPLAN_BUILT_"
        "WITH_EXACT_DYNAMIC_IDENTITY_RECOMPUTATION"
    ),
    "target_id": TARGET_ID,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "candidate_checkpoint_path": str(CANDIDATE),
    "candidate_parent_checkpoint_sha256": PARENT_SHA,
    "candidate_authority_sha256": authority_sha,
    "candidate_authority_path": str(authority_path),
    "candidate_authority_contract": authority_contract,
    "candidate_model_state_fingerprint": candidate_model_state_fingerprint,
    "model_state_fingerprint_authority": (
        "SEARCH_ONLY_PROVIDER_CPU_LOADER_VALIDATED_AUTHORITY"
    ),
    "production_workplan_authority_source": str(PRODUCTION_WORKPLAN_SOURCE),
    "production_workplan_authority_source_sha256": sha256_file(
        PRODUCTION_WORKPLAN_SOURCE
    ),
    "source_parent_fresh8_workplan_sha256": source_workplan_sha,
    "source_parent_fresh8_workplan_path": str(source_workplan_path),
    "search_config_fingerprint": search_config_fingerprint,
    "search_config": dict(source_workplan["search_config"]),
    "fresh_root_ids": list(FRESH8),
    "fresh_root_count": 8,
    "task_identity_formula": {
        "contract": "production-mcts-search-task-identity-v1",
        "fields": [
            "target_id",
            "root_id",
            "context_id",
            "checkpoint_sha256",
            "search_config_fingerprint",
        ],
        "hash": "foldbindrl.mcts.production_workplan._sha(identity)",
    },
    "task_id_recomputed_count": 8,
    "old_task_id_reused_count": 0,
    "workplan_fingerprint_formula": (
        "foldbindrl.mcts.production_workplan._sha(core)"
    ),
    "workplan_fingerprint": document["workplan_fingerprint"],
    "candidate_workplan_sha256": artifact_sha,
    "candidate_workplan_path": str(artifact_path),
    "candidate_workplan_contract": document["contract"],
    "candidate_workplan_build_allowed": True,
    "candidate_workplan_ready_for_independent_preflight_audit": True,
    "fresh_mcts_execution_allowed_yet": False,
    "checkpoint_promotion_status": "NOT_PROMOTED",
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "source_modified": False,
    "runner_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "packing_cache_modified": False,
    "search_workplan_cache_written": True,
    "gpu_used": False,
    "provider_loader_validation_called": True,
    "provider_inference_called": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "next": (
        "120F30E_R9F_C3_R8C3C_AUDIT_CANDIDATE_BOUND_FRESH8_WORKPLAN_"
        "AND_SEARCH_ONLY_PREFLIGHT"
    ),
}
REPORT.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

details_lines = [
    f"CLASSIFICATION={report['classification']}",
    "CANDIDATE_WORKPLAN_BUILD_ALLOWED=true",
    "CANDIDATE_WORKPLAN_READY_FOR_INDEPENDENT_PREFLIGHT_AUDIT=true",
    "FRESH_MCTS_EXECUTION_ALLOWED_YET=false",
    f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
    f"CANDIDATE_PARENT_CHECKPOINT_SHA256={PARENT_SHA}",
    f"CANDIDATE_AUTHORITY_SHA256={authority_sha}",
    f"CANDIDATE_AUTHORITY_CONTRACT={authority_contract}",
    f"MODEL_STATE_FINGERPRINT={candidate_model_state_fingerprint}",
    "MODEL_STATE_FINGERPRINT_EXACT=true",
    f"SOURCE_FRESH8_WORKPLAN_SHA256={source_workplan_sha}",
    f"SEARCH_CONFIG_FINGERPRINT={search_config_fingerprint}",
    "SEARCH_CONFIG_FINGERPRINT_RECOMPUTED=true",
    "FRESH_ROOT_COUNT=8",
    "TASK_ID_RECOMPUTED_COUNT=8",
    "OLD_TASK_ID_REUSED_COUNT=0",
    "WORKPLAN_FINGERPRINT_RECOMPUTED=true",
    f"WORKPLAN_FINGERPRINT={document['workplan_fingerprint']}",
    f"CANDIDATE_WORKPLAN_SHA256={artifact_sha}",
    f"CANDIDATE_WORKPLAN={artifact_path}",
    "ROUNDTRIP_VERIFIED=true",
    "CHECKPOINT_PROMOTION_STATUS=NOT_PROMOTED",
    "PRODUCTION_MCTS_ELIGIBLE=false",
    "PRODUCTION_RL_TRAINING_ELIGIBLE=false",
    "SOURCE_MODIFIED=false",
    "RUNNER_MODIFIED=false",
    "CHECKPOINT_MODIFIED=false",
    "REGISTRY_MODIFIED=false",
    "REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false",
    "WAVE2_MODIFIED=false",
    "PACKING_CACHE_MODIFIED=false",
    "SEARCH_WORKPLAN_CACHE_WRITTEN=true",
    "GPU_USED=false",
    "PROVIDER_LOADER_VALIDATION_CALLED=true",
    "PROVIDER_INFERENCE_CALLED=false",
    "MCTS_USED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    f"NEXT={report['next']}",
]
DETAILS.write_text("\n".join(details_lines) + "\n", encoding="utf-8")
print("\n".join(details_lines))

PY

rc=$?

if [[ ${rc} -ne 0 ]]; then
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=C3_R8C3B_CANDIDATE_BOUND_FRESH8_WORKPLAN_BUILD_FAILED"
  echo "RC=${rc}"
  if grep -q '^RuntimeError:' "${LOG}" 2>/dev/null; then
    grep '^RuntimeError:' "${LOG}" | tail -1 | sed 's/^RuntimeError: /ERROR=/'
  fi
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  exit "${rc}"
fi

grep -E \
'^(CLASSIFICATION|CANDIDATE_WORKPLAN_BUILD_ALLOWED|CANDIDATE_WORKPLAN_READY_FOR_INDEPENDENT_PREFLIGHT_AUDIT|FRESH_MCTS_EXECUTION_ALLOWED_YET|CANDIDATE_CHECKPOINT_SHA256|CANDIDATE_AUTHORITY_SHA256|MODEL_STATE_FINGERPRINT|SOURCE_FRESH8_WORKPLAN_SHA256|SEARCH_CONFIG_FINGERPRINT|FRESH_ROOT_COUNT|TASK_ID_RECOMPUTED_COUNT|OLD_TASK_ID_REUSED_COUNT|WORKPLAN_FINGERPRINT_RECOMPUTED|CANDIDATE_WORKPLAN_SHA256|CANDIDATE_WORKPLAN|ROUNDTRIP_VERIFIED|CHECKPOINT_PROMOTION_STATUS|PRODUCTION_MCTS_ELIGIBLE|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|PACKING_CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|NEXT)=' \
"${DETAILS}"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
