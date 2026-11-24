#!/usr/bin/env bash
# Stage 120F30E_R9F_C3_R8C3B_R1
# Read-only audit of the exact Fresh8 source-authority boundary after R8C3B
# failed with AUTHORITATIVE_PARENT_FRESH8_WORKPLAN_NOT_UNIQUE:[].
#
# Purpose:
#   Determine whether Fresh8 authority is represented by:
#     (A) a production-mcts-workplan-v* artifact,
#     (B) a fresh-corrected-canary authority artifact,
#     (C) another exact contract.
#   Identify the exact field/config mismatch that caused R8C3B to find zero
#   authoritative parent workplans.
#
# No project artifact is modified. No GPU/provider inference/MCTS/training.

set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C3B_R1"
TMP_ROOT="/tmp/a_x"
REPORT="${TMP_ROOT}/${STAGE}_fresh8_source_authority_boundary.json"
DETAILS="${TMP_ROOT}/${STAGE}_fresh8_source_authority_boundary.txt"
LOG="${TMP_ROOT}/${STAGE}_fresh8_source_authority_boundary.log"

mkdir -p "${TMP_ROOT}"

if [[ ! -x "${PYTHON}" ]]; then
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=PYTHON_NOT_EXECUTABLE"
  exit 121
fi
if [[ ! -d "${PROJECT}" ]]; then
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=PROJECT_NOT_FOUND"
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
from collections import Counter
from pathlib import Path
from typing import Any, Mapping

PROJECT = Path(sys.argv[1]).resolve()
REPORT = Path(sys.argv[2]).resolve()
DETAILS = Path(sys.argv[3]).resolve()

TARGET_ID = "pdl1_generic_v1"
PARENT_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
PACKING_ROOT_SHA = "30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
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

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

def iter_json(root: Path):
    if not root.exists():
        return
    for base, dirs, files in os.walk(root):
        dirs[:] = [
            d for d in dirs
            if d not in {".git", "__pycache__", "node_modules", "outputs", "logs"}
        ]
        for name in files:
            if name.endswith(".json"):
                yield Path(base) / name

def content_addressed(path: Path) -> bool:
    return (
        path.is_file()
        and HEX64.fullmatch(path.stem) is not None
        and sha256_file(path) == path.stem
    )

def task_root_ids(obj: Mapping[str, Any]) -> set[str]:
    tasks = obj.get("tasks")
    if not isinstance(tasks, list):
        return set()
    return {
        str(v.get("root_id"))
        for v in tasks
        if isinstance(v, Mapping) and v.get("root_id") is not None
    }

def explicit_root_ids(obj: Mapping[str, Any]) -> set[str]:
    values = obj.get("fresh_root_ids")
    if isinstance(values, list):
        return {str(v) for v in values}
    return set()

def exact_fresh8(obj: Mapping[str, Any]) -> bool:
    roots = task_root_ids(obj)
    if roots == FRESH8_SET and len(obj.get("tasks", [])) == 8:
        return True
    roots = explicit_root_ids(obj)
    return roots == FRESH8_SET and len(roots) == 8

def get_config(obj: Mapping[str, Any]) -> Mapping[str, Any] | None:
    config = obj.get("search_config")
    return config if isinstance(config, Mapping) else None

def config_snapshot(config: Mapping[str, Any] | None) -> dict[str, Any]:
    if config is None:
        return {}
    keys = (
        "simulations_per_root",
        "maximum_branching",
        "c_puct",
        "root_dirichlet_enabled",
        "root_dirichlet_alpha",
        "root_dirichlet_epsilon",
        "root_dirichlet_seed",
        "inference_batch_size",
        "maximum_pending_terminal_requests_per_root",
        "terminal_candidate_budget",
        "maximum_candidates_per_root",
        "physical_gpu_id",
    )
    return {k: config.get(k) for k in keys if k in config}

def frozen_compare(config: Mapping[str, Any] | None) -> dict[str, Any]:
    expected = {
        "simulations_per_root": 32,
        "maximum_branching": 4,
        "c_puct": 2.5,
        "root_dirichlet_enabled": True,
        "root_dirichlet_alpha": 0.3,
        "root_dirichlet_epsilon": 0.25,
        "root_dirichlet_seed": 20260812,
        "inference_batch_size": 8,
        "physical_gpu_id": 3,
    }
    if config is None:
        return {"config_present": False, "mismatches": {"search_config": "ABSENT"}}
    mismatches = {}
    for key, wanted in expected.items():
        if key not in config:
            mismatches[key] = {"expected": wanted, "observed": "ABSENT"}
            continue
        observed = config[key]
        if isinstance(wanted, float):
            try:
                equal = abs(float(observed) - wanted) <= 1e-12
            except Exception:
                equal = False
        elif isinstance(wanted, bool):
            equal = observed is wanted
        else:
            try:
                equal = int(observed) == wanted
            except Exception:
                equal = False
        if not equal:
            mismatches[key] = {"expected": wanted, "observed": observed}
    return {"config_present": True, "mismatches": mismatches}

# Runtime source authorities.
import foldbindrl.mcts.production_workplan as production  # noqa
import foldbindrl.mcts.fresh_corrected_canary_authority as fresh  # noqa

production_source = Path(production.__file__).resolve()
fresh_source = Path(fresh.__file__).resolve()

expected_source_shas = {
    str(production_source): "0533c8369a741e67ef9c7cb02d017d1ac37be97220c61cd7dd047f5f3870257a",
    str(fresh_source): "d29234f9997be35edc4d3ec148a4a76cf0bc94154ecd1a51a361053202bc1dc8",
}
for path_text, expected_sha in expected_source_shas.items():
    path = Path(path_text)
    observed = sha256_file(path)
    if observed != expected_sha:
        raise RuntimeError(
            f"AUTHORITY_SOURCE_SHA_DIFFERS:{path}:{observed}:{expected_sha}"
        )

production_contract = str(
    getattr(production, "PRODUCTION_MCTS_WORKPLAN_CONTRACT")
)
fresh_contract = str(
    getattr(fresh, "FRESH_CORRECTED_CANARY_AUTHORITY_CONTRACT")
)
production_sha = getattr(production, "_sha")
fresh_sha = getattr(fresh, "_sha")

records = []
contract_counts = Counter()
fresh8_records = []

# Search cache first; /tmp/a_x is diagnostic fallback only.
roots = (PROJECT / "cache", Path("/tmp/a_x"))
seen = set()
for root in roots:
    for path in iter_json(root):
        try:
            rp = path.resolve()
            if rp in seen:
                continue
            seen.add(rp)
            if path.stat().st_size > 32 * 1024 * 1024:
                continue
            obj = load_json(path)
            if not isinstance(obj, Mapping):
                continue
            contract = str(obj.get("contract", ""))
            contract_counts[contract] += 1

            root_ids = task_root_ids(obj)
            explicit_ids = explicit_root_ids(obj)
            row = {
                "path": str(rp),
                "sha256": sha256_file(path),
                "filename_stem": path.stem,
                "content_addressed": content_addressed(path),
                "contract": contract,
                "target_id": obj.get("target_id"),
                "checkpoint_sha256": obj.get("checkpoint_sha256"),
                "source_packing_root_artifact_sha256": obj.get(
                    "source_packing_root_artifact_sha256"
                ),
                "source_packing_roots_sha256": obj.get(
                    "source_packing_roots_sha256"
                ),
                "task_count_field": obj.get("task_count"),
                "root_count_field": obj.get("root_count"),
                "task_root_count": len(root_ids),
                "fresh_root_id_count": len(explicit_ids),
                "task_roots_exact_fresh8": root_ids == FRESH8_SET and len(root_ids) == 8,
                "explicit_fresh_roots_exact_fresh8": explicit_ids == FRESH8_SET and len(explicit_ids) == 8,
                "search_config": config_snapshot(get_config(obj)),
                "search_config_fingerprint": obj.get("search_config_fingerprint"),
                "workplan_fingerprint": obj.get("workplan_fingerprint"),
                "authority_fingerprint": obj.get("authority_fingerprint"),
                "frozen_config_compare": frozen_compare(get_config(obj)),
            }

            if exact_fresh8(obj):
                # Validate exact semantic fingerprint according to the artifact contract.
                if contract == production_contract:
                    core = dict(obj)
                    observed = str(core.pop("workplan_fingerprint", ""))
                    row["semantic_fingerprint_verified"] = (
                        production_sha(core) == observed
                    )
                    try:
                        cfg = production.ProductionSearchConfig(
                            **dict(obj["search_config"])
                        )
                        cfg.validate()
                        row["runtime_search_config_fingerprint"] = cfg.fingerprint
                        row["runtime_search_config_fingerprint_verified"] = (
                            cfg.fingerprint
                            == str(obj.get("search_config_fingerprint"))
                        )
                    except Exception as e:
                        row["runtime_search_config_error"] = repr(e)
                elif contract == fresh_contract:
                    core = dict(obj)
                    observed = str(core.pop("authority_fingerprint", ""))
                    row["semantic_fingerprint_verified"] = (
                        fresh_sha(core) == observed
                    )
                    try:
                        cfg = fresh.FreshCorrectedCanaryConfig(
                            **dict(obj["search_config"])
                        )
                        cfg.validate()
                        row["runtime_search_config_fingerprint"] = cfg.fingerprint
                        row["runtime_search_config_fingerprint_verified"] = (
                            cfg.fingerprint
                            == str(obj.get("search_config_fingerprint"))
                        )
                    except Exception as e:
                        row["runtime_search_config_error"] = repr(e)
                else:
                    row["semantic_fingerprint_verified"] = None

                fresh8_records.append(row)

            # Keep production records relevant to progressive filter diagnosis.
            if (
                contract == production_contract
                or exact_fresh8(obj)
                or (
                    str(obj.get("checkpoint_sha256", "")) == PARENT_SHA
                    and str(obj.get("target_id", "")) == TARGET_ID
                )
            ):
                records.append(row)
        except Exception:
            continue

# Progressive production filter counts matching the failed R8C3B logic.
production_rows = [r for r in records if r["contract"] == production_contract]

def count_where(rows, pred):
    return sum(1 for r in rows if pred(r))

progressive = {}
stage_rows = production_rows
progressive["production_contract"] = len(stage_rows)

stage_rows = [r for r in stage_rows if r["target_id"] == TARGET_ID]
progressive["target"] = len(stage_rows)

stage_rows = [r for r in stage_rows if r["checkpoint_sha256"] == PARENT_SHA]
progressive["parent_checkpoint"] = len(stage_rows)

stage_rows = [
    r for r in stage_rows
    if r["source_packing_root_artifact_sha256"] == PACKING_ROOT_SHA
]
progressive["packing_root"] = len(stage_rows)

stage_rows = [
    r for r in stage_rows
    if r["task_roots_exact_fresh8"] is True
]
progressive["exact_fresh8_tasks"] = len(stage_rows)

stage_rows = [
    r for r in stage_rows
    if not r["frozen_config_compare"]["mismatches"]
]
progressive["frozen_config"] = len(stage_rows)

stage_rows = [
    r for r in stage_rows
    if r.get("semantic_fingerprint_verified") is True
    and r.get("runtime_search_config_fingerprint_verified") is True
]
progressive["semantic_roundtrip"] = len(stage_rows)

fresh_authorities = [
    r for r in fresh8_records
    if r["contract"] == fresh_contract
]
production_fresh8 = [
    r for r in fresh8_records
    if r["contract"] == production_contract
]

exact_parent_fresh_authorities = [
    r for r in fresh_authorities
    if r["target_id"] == TARGET_ID
    and r["checkpoint_sha256"] == PARENT_SHA
    and (
        r["source_packing_roots_sha256"] == PACKING_ROOT_SHA
        or r["source_packing_root_artifact_sha256"] == PACKING_ROOT_SHA
    )
    and r.get("semantic_fingerprint_verified") is True
    and r.get("runtime_search_config_fingerprint_verified") is True
]

if (
    not stage_rows
    and len(exact_parent_fresh_authorities) == 1
):
    classification = (
        "FRESH8_SOURCE_AUTHORITY_IS_FRESH_CORRECTED_CANARY_AUTHORITY_"
        "NOT_PRODUCTION_WORKPLAN_R8C3B_PARENT_WORKPLAN_ASSUMPTION_WAS_FALSE"
    )
    repair_allowed = True
    next_stage = (
        "120F30E_R9F_C3_R8C3B_R2_BUILD_CANDIDATE_WORKPLAN_"
        "FROM_EXACT_FRESH_CORRECTED_AUTHORITY"
    )
elif len(stage_rows) == 1:
    classification = (
        "EXACT_PARENT_FRESH8_PRODUCTION_WORKPLAN_EXISTS_"
        "R8C3B_SCAN_OR_FILTER_IMPLEMENTATION_REQUIRES_REPAIR"
    )
    repair_allowed = True
    next_stage = (
        "120F30E_R9F_C3_R8C3B_R2_REPAIR_PARENT_WORKPLAN_RESOLUTION"
    )
elif len(stage_rows) > 1:
    classification = (
        "MULTIPLE_EXACT_PARENT_FRESH8_PRODUCTION_WORKPLANS_"
        "REQUIRE_PROVENANCE_DISAMBIGUATION"
    )
    repair_allowed = False
    next_stage = (
        "120F30E_R9F_C3_R8C3B_R2_AUDIT_PARENT_WORKPLAN_PROVENANCE_DISAMBIGUATION"
    )
else:
    classification = (
        "NO_UNIQUE_EXACT_FRESH8_SOURCE_AUTHORITY_RESOLVED_"
        "REQUIRES_FURTHER_READ_ONLY_PROVENANCE_AUDIT"
    )
    repair_allowed = False
    next_stage = (
        "120F30E_R9F_C3_R8C3B_R2_AUDIT_FRESH8_PROVENANCE"
    )

report = {
    "stage": "120F30E_R9F_C3_R8C3B_R1",
    "status": "PASS",
    "classification": classification,
    "target_id": TARGET_ID,
    "parent_checkpoint_sha256": PARENT_SHA,
    "packing_root_sha256": PACKING_ROOT_SHA,
    "fresh8_root_ids": list(FRESH8),
    "production_workplan_contract": production_contract,
    "fresh_corrected_authority_contract": fresh_contract,
    "production_workplan_source": str(production_source),
    "production_workplan_source_sha256": sha256_file(production_source),
    "fresh_corrected_authority_source": str(fresh_source),
    "fresh_corrected_authority_source_sha256": sha256_file(fresh_source),
    "progressive_failed_r8c3b_filter_counts": progressive,
    "production_fresh8_record_count": len(production_fresh8),
    "fresh_corrected_fresh8_authority_count": len(fresh_authorities),
    "exact_parent_fresh_corrected_authority_count": len(
        exact_parent_fresh_authorities
    ),
    "exact_parent_production_workplan_count": len(stage_rows),
    "fresh8_records": fresh8_records,
    "relevant_records": records,
    "contract_counts": dict(sorted(contract_counts.items())),
    "dedicated_builder_repair_allowed": repair_allowed,
    "candidate_workplan_build_allowed_yet": False,
    "source_modified": False,
    "runner_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "provider_inference_called": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "next": next_stage,
}
REPORT.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

lines = [
    f"CLASSIFICATION={classification}",
    f"PRODUCTION_WORKPLAN_CONTRACT={production_contract}",
    f"FRESH_CORRECTED_AUTHORITY_CONTRACT={fresh_contract}",
    "PROGRESSIVE_FILTER_COUNTS="
    + json.dumps(progressive, sort_keys=True, separators=(",", ":")),
    f"PRODUCTION_FRESH8_RECORD_COUNT={len(production_fresh8)}",
    f"FRESH_CORRECTED_FRESH8_AUTHORITY_COUNT={len(fresh_authorities)}",
    "EXACT_PARENT_FRESH_CORRECTED_AUTHORITY_COUNT="
    + str(len(exact_parent_fresh_authorities)),
    f"EXACT_PARENT_PRODUCTION_WORKPLAN_COUNT={len(stage_rows)}",
    f"DEDICATED_BUILDER_REPAIR_ALLOWED={str(repair_allowed).lower()}",
    "CANDIDATE_WORKPLAN_BUILD_ALLOWED_YET=false",
]
if len(exact_parent_fresh_authorities) == 1:
    row = exact_parent_fresh_authorities[0]
    lines.extend(
        [
            f"EXACT_FRESH8_AUTHORITY_PATH={row['path']}",
            f"EXACT_FRESH8_AUTHORITY_SHA256={row['sha256']}",
            f"EXACT_FRESH8_AUTHORITY_CHECKPOINT={row['checkpoint_sha256']}",
            "EXACT_FRESH8_AUTHORITY_SEARCH_CONFIG="
            + json.dumps(
                row["search_config"],
                sort_keys=True,
                separators=(",", ":"),
            ),
            f"EXACT_FRESH8_AUTHORITY_SEARCH_CONFIG_FINGERPRINT={row.get('search_config_fingerprint')}",
            f"EXACT_FRESH8_AUTHORITY_SEMANTIC_FINGERPRINT_VERIFIED={str(bool(row.get('semantic_fingerprint_verified'))).lower()}",
        ]
    )
if len(stage_rows) == 1:
    row = stage_rows[0]
    lines.extend(
        [
            f"EXACT_PARENT_PRODUCTION_WORKPLAN_PATH={row['path']}",
            f"EXACT_PARENT_PRODUCTION_WORKPLAN_SHA256={row['sha256']}",
        ]
    )

lines.extend(
    [
        "SOURCE_MODIFIED=false",
        "RUNNER_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "CACHE_MODIFIED=false",
        "GPU_USED=false",
        "PROVIDER_INFERENCE_CALLED=false",
        "MCTS_USED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        f"NEXT={next_stage}",
    ]
)
DETAILS.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("\n".join(lines))
PY

rc=$?

if [[ ${rc} -ne 0 ]]; then
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=R8C3B_R1_FRESH8_SOURCE_AUTHORITY_AUDIT_FAILED"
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
'^(CLASSIFICATION|PRODUCTION_WORKPLAN_CONTRACT|FRESH_CORRECTED_AUTHORITY_CONTRACT|PROGRESSIVE_FILTER_COUNTS|PRODUCTION_FRESH8_RECORD_COUNT|FRESH_CORRECTED_FRESH8_AUTHORITY_COUNT|EXACT_PARENT_FRESH_CORRECTED_AUTHORITY_COUNT|EXACT_PARENT_PRODUCTION_WORKPLAN_COUNT|DEDICATED_BUILDER_REPAIR_ALLOWED|CANDIDATE_WORKPLAN_BUILD_ALLOWED_YET|EXACT_FRESH8_AUTHORITY_PATH|EXACT_FRESH8_AUTHORITY_SHA256|EXACT_FRESH8_AUTHORITY_CHECKPOINT|EXACT_FRESH8_AUTHORITY_SEARCH_CONFIG|EXACT_FRESH8_AUTHORITY_SEARCH_CONFIG_FINGERPRINT|EXACT_FRESH8_AUTHORITY_SEMANTIC_FINGERPRINT_VERIFIED|EXACT_PARENT_PRODUCTION_WORKPLAN_PATH|EXACT_PARENT_PRODUCTION_WORKPLAN_SHA256|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|NEXT)=' \
"${DETAILS}"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
