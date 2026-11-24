#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R8C5
#
# Execute the exact candidate-bound Fresh8 SEARCH-ONLY MCTS behavioral closure
# on physical GPU3. This stage performs only neural policy/value inference +
# packing-aware PUCT + real on-demand BBDep packing.
#
# Forbidden in this stage:
#   - ESMFold / DSSP / Boltz2 / PyRosetta terminal evaluation
#   - native terminal backup
#   - replay construction / Stage17 training
#   - checkpoint promotion / registry modification
#   - old Wave2 resume / reward transfer
#
# The existing search runner is used byte-for-byte. The wrapper verifies exact
# content-addressed inputs before execution, invokes the runner with the frozen
# R8C3B_R3/R8C4_R1 constraints, then audits the resulting search artifact.
#
# Intended server path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/
#   120F30E_R9F_C3_R8C5_run_fresh_search_only_mcts_behavioral_closure_gpu3.sh

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C5"
TMP_ROOT="/tmp/a_x"

REPORT="${TMP_ROOT}/${STAGE}_fresh_search_only_mcts_behavioral_closure.json"
DETAILS="${TMP_ROOT}/${STAGE}_fresh_search_only_mcts_behavioral_closure.txt"
LOG="${TMP_ROOT}/${STAGE}_fresh_search_only_mcts_behavioral_closure.log"
RUNNER_STDOUT="${TMP_ROOT}/${STAGE}_runner.stdout"
RUNNER_STDERR="${TMP_ROOT}/${STAGE}_runner.stderr"
GPU_SNAPSHOT_BEFORE="${TMP_ROOT}/${STAGE}_gpu_before.txt"
GPU_SNAPSHOT_AFTER="${TMP_ROOT}/${STAGE}_gpu_after.txt"

mkdir -p "$TMP_ROOT"
: >"$LOG"
: >"$RUNNER_STDOUT"
: >"$RUNNER_STDERR"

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
    echo "RUNNER_STDOUT=${RUNNER_STDOUT}"
    echo "RUNNER_STDERR=${RUNNER_STDERR}"
  }
  exit "$rc"
}

[ -d "$PROJECT" ] || fail 120 "PROJECT_ROOT_MISSING"
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

# Snapshot only. Never terminate or alter external processes.
if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi -i 3 \
    --query-gpu=index,name,memory.total,memory.used,memory.free,utilization.gpu \
    --format=csv,noheader,nounits >"$GPU_SNAPSHOT_BEFORE" 2>>"$LOG" || true
  {
    echo "=== GPU3 COMPUTE PROCESSES BEFORE ==="
    nvidia-smi -i 3 \
      --query-compute-apps=pid,process_name,used_memory \
      --format=csv,noheader,nounits 2>/dev/null || true
  } >>"$GPU_SNAPSHOT_BEFORE"
fi

# ---------------------------------------------------------------------------
# Preflight: exact immutable authorities and runner interface.
# ---------------------------------------------------------------------------
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path
from typing import Any

PROJECT = Path(sys.argv[1]).resolve()
REPORT = Path(sys.argv[2]).resolve()
DETAILS = Path(sys.argv[3]).resolve()

TARGET_ID = "pdl1_generic_v1"

CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE_STATE_FP = "683cec72070ff5d521ca4d23178d6f7e08c8f2796dd2df6a22a6fe3a4dce068b"
CANDIDATE_AUTHORITY_SHA = "a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
PARENT_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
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
LEDGER_SHA = "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
WAVE2_SHA = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

RUNNER_SHA = "c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"
PROVIDER_SOURCE_SHA = "b63db172210490fa764e128ed8fb735dd97396d03096dd74e94190dedddf7796"
PRODUCTION_WORKPLAN_SOURCE_SHA = "0533c8369a741e67ef9c7cb02d017d1ac37be97220c61cd7dd047f5f3870257a"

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

def require_file(path: Path, label: str, expected_sha: str | None = None) -> Path:
    if not path.is_file():
        raise BoundaryError(f"{label}_MISSING:{path}")
    path = path.resolve()
    if expected_sha is not None:
        observed = sha256_file(path)
        if observed != expected_sha:
            raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected_sha}")
    return path

candidate = require_file(
    PROJECT / "checkpoints/packing_action_warmup_candidates" / f"{CANDIDATE_SHA}.pt",
    "CANDIDATE_CHECKPOINT", CANDIDATE_SHA,
)
parent = require_file(
    PROJECT / "checkpoints/mcts_policy_value" / f"{PARENT_SHA}.pt",
    "PARENT_ACTIVE_CHECKPOINT", PARENT_SHA,
)
registry = require_file(
    PROJECT / "releases/model_registry" / TARGET_ID / "CURRENT.json",
    "ACTIVE_REGISTRY", REGISTRY_SHA,
)
candidate_authority = require_file(
    PROJECT / "cache/search_only_candidate_authorities" / f"{CANDIDATE_AUTHORITY_SHA}.json",
    "SEARCH_ONLY_CANDIDATE_AUTHORITY", CANDIDATE_AUTHORITY_SHA,
)
fresh_authority = require_file(
    PROJECT / "cache/fresh_corrected_canary_authorities" / f"{FRESH_AUTHORITY_SHA}.json",
    "FRESH8_AUTHORITY", FRESH_AUTHORITY_SHA,
)
workplan = require_file(
    PROJECT / "cache/search_only_candidate_mcts_workplans" / f"{WORKPLAN_SHA}.json",
    "CANDIDATE_FRESH8_WORKPLAN", WORKPLAN_SHA,
)
runner = require_file(
    PROJECT / "scripts/run/run_gpu3_packing_puct_search.py",
    "GPU3_SEARCH_RUNNER", RUNNER_SHA,
)
provider_source = require_file(
    PROJECT / "src/foldbindrl/model/search_only_candidate_policy_value_provider.py",
    "SEARCH_ONLY_PROVIDER_SOURCE", PROVIDER_SOURCE_SHA,
)
production_workplan_source = require_file(
    PROJECT / "src/foldbindrl/mcts/production_workplan.py",
    "PRODUCTION_WORKPLAN_SOURCE", PRODUCTION_WORKPLAN_SOURCE_SHA,
)

roots = require_file(
    PROJECT / "cache/packing_bound_seed_roots" / f"{PACKING_ROOT_SHA}.json",
    "PACKING_ROOTS", PACKING_ROOT_SHA,
)
contexts = require_file(
    PROJECT / "cache/generalized_scaffold_pose_contexts" / f"{CONTEXT_SHA}.json",
    "GENERALIZED_CONTEXTS",
)
verified = require_file(
    PROJECT / "cache/rotamer_verified_contexts" / f"{VERIFIED_SHA}.json",
    "VERIFIED_CONTEXTS", VERIFIED_SHA,
)
packing_features = require_file(
    PROJECT / "cache/packing_policy_features" / f"{PACKING_FEATURE_SHA}.json",
    "PACKING_POLICY_FEATURES", PACKING_FEATURE_SHA,
)
field = require_file(
    PROJECT / "cache/interaction_fields" / f"{FIELD_SHA}.json",
    "INTERACTION_FIELD",
)
rotamer = require_file(
    PROJECT / "cache/rotamer_index_manifests" / f"{ROTAMER_SHA}.json",
    "ROTAMER_INDEX", ROTAMER_SHA,
)
geometry = require_file(
    PROJECT / "cache/sidechain_geometry_source_audits" / f"{GEOMETRY_SHA}.json",
    "SIDECHAIN_GEOMETRY_AUDIT", GEOMETRY_SHA,
)
ledger = require_file(
    PROJECT / "cache/interleaved_terminal_candidate_ledgers" / f"{LEDGER_SHA}.json",
    "FROZEN_TERMINAL_CANDIDATE_LEDGER", LEDGER_SHA,
)
wave2 = require_file(
    PROJECT / "cache/interleaved_mcts_wave_runs" / f"{WAVE2_SHA}.json",
    "FROZEN_WAVE2", WAVE2_SHA,
)
scaffold_root = PROJECT / "resources/scaffold_library/raw/cao_2021/scaffolds"
if not scaffold_root.is_dir():
    raise BoundaryError(f"CAO_SCAFFOLD_ROOT_MISSING:{scaffold_root}")
receptor = require_file(
    PROJECT / "resources/targets" / TARGET_ID / "normalized" / f"clean_{TARGET_ID}.pdb",
    "NORMALIZED_RECEPTOR",
)

workplan_doc = read_json(workplan)
authority_doc = read_json(candidate_authority)
registry_doc = read_json(registry)

if workplan_doc.get("contract") != "production-mcts-workplan-v1":
    raise BoundaryError(f"WORKPLAN_CONTRACT_DIFFERS:{workplan_doc.get('contract')}")
if workplan_doc.get("workplan_fingerprint") != WORKPLAN_FP:
    raise BoundaryError(
        f"WORKPLAN_FINGERPRINT_DIFFERS:{workplan_doc.get('workplan_fingerprint')}"
    )
if workplan_doc.get("checkpoint_sha256") != CANDIDATE_SHA:
    raise BoundaryError("WORKPLAN_CHECKPOINT_DIFFERS")
if workplan_doc.get("candidate_model_state_fingerprint") != CANDIDATE_STATE_FP:
    raise BoundaryError("WORKPLAN_CANDIDATE_MODEL_STATE_FINGERPRINT_DIFFERS")
if workplan_doc.get("source_policy_value_provider_audit_sha256") != CANDIDATE_AUTHORITY_SHA:
    raise BoundaryError("WORKPLAN_CANDIDATE_AUTHORITY_DIFFERS")
if workplan_doc.get("source_fresh_corrected_authority_sha256") != FRESH_AUTHORITY_SHA:
    raise BoundaryError("WORKPLAN_FRESH_AUTHORITY_DIFFERS")
if workplan_doc.get("source_packing_root_artifact_sha256") != PACKING_ROOT_SHA:
    raise BoundaryError("WORKPLAN_PACKING_ROOT_DIFFERS")
for key in (
    "search_only_candidate_workplan",
    "search_only_behavioral_closure_only",
    "checkpoint_frozen_for_run",
    "fresh_tree_only",
):
    if workplan_doc.get(key) is not True:
        raise BoundaryError(f"WORKPLAN_REQUIRED_TRUE_DIFFERS:{key}")
for key in (
    "old_wave2_resume_allowed",
    "reward_transfer_from_prior_run",
    "production_mcts_eligible",
    "production_rl_training_eligible",
    "promotion_eligible",
    "candidate_checkpoint_is_promoted",
):
    if workplan_doc.get(key) is not False:
        raise BoundaryError(f"WORKPLAN_REQUIRED_FALSE_DIFFERS:{key}")

config = workplan_doc.get("search_config")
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
if not isinstance(config, dict):
    raise BoundaryError("WORKPLAN_SEARCH_CONFIG_MISSING")
for key, expected in expected_config.items():
    observed = config.get(key)
    if isinstance(expected, float):
        if float(observed) != expected:
            raise BoundaryError(f"WORKPLAN_SEARCH_CONFIG_DIFFERS:{key}:{observed}:{expected}")
    elif observed != expected:
        raise BoundaryError(f"WORKPLAN_SEARCH_CONFIG_DIFFERS:{key}:{observed}:{expected}")

tasks = workplan_doc.get("tasks")
if not isinstance(tasks, list) or len(tasks) != 8:
    raise BoundaryError("WORKPLAN_TASK_COUNT_DIFFERS")
root_ids = [str(row.get("root_id")) for row in tasks]
if tuple(root_ids) != FRESH8:
    raise BoundaryError(f"WORKPLAN_FRESH8_ORDER_DIFFERS:{root_ids}")
if any(row.get("execution_status") != "PENDING" for row in tasks):
    raise BoundaryError("WORKPLAN_TASK_ALREADY_EXECUTED")
if int(workplan_doc.get("native_terminal_tree_backup_count", -1)) != 0:
    raise BoundaryError("WORKPLAN_ALREADY_CONTAINS_NATIVE_BACKUP")
if int(workplan_doc.get("policy_supervision_record_count", -1)) != 0:
    raise BoundaryError("WORKPLAN_ALREADY_CONTAINS_POLICY_SUPERVISION")
if int(workplan_doc.get("rl_replay_record_count", -1)) != 0:
    raise BoundaryError("WORKPLAN_ALREADY_CONTAINS_RL_REPLAY")

if authority_doc.get("candidate_checkpoint_sha256") != CANDIDATE_SHA:
    raise BoundaryError("CANDIDATE_AUTHORITY_CHECKPOINT_DIFFERS")
if authority_doc.get("candidate_model_state_fingerprint") != CANDIDATE_STATE_FP:
    raise BoundaryError("CANDIDATE_AUTHORITY_STATE_FINGERPRINT_DIFFERS")
if authority_doc.get("search_only") is not True:
    raise BoundaryError("CANDIDATE_AUTHORITY_NOT_SEARCH_ONLY")
for key in ("production_mcts_eligible", "production_rl_training_eligible", "promotion_eligible"):
    if authority_doc.get(key) is not False:
        raise BoundaryError(f"CANDIDATE_AUTHORITY_REQUIRED_FALSE_DIFFERS:{key}")

if registry_doc.get("checkpoint_sha256") != PARENT_SHA:
    raise BoundaryError("ACTIVE_REGISTRY_POINTER_CHANGED_BEFORE_R8C5")

runner_text = runner.read_text(encoding="utf-8")
required_runner_tokens = (
    "--search-only-candidate-authority",
    "load_search_only_candidate_policy_value_provider",
    "provider.predict(batch)",
    "--on-demand-candidate-limit",
    "--on-demand-cumulative-probability",
    "--on-demand-proposal-multiplier",
    "native_terminal_tree_backup_count",
)
missing = [token for token in required_runner_tokens if token not in runner_text]
if missing:
    raise BoundaryError(f"RUNNER_INTERFACE_TOKENS_MISSING:{missing}")

pre = {
    "stage": "120F30E_R9F_C3_R8C5",
    "status": "PREFLIGHT_PASS",
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "candidate_model_state_fingerprint": CANDIDATE_STATE_FP,
    "candidate_authority_sha256": CANDIDATE_AUTHORITY_SHA,
    "fresh_authority_sha256": FRESH_AUTHORITY_SHA,
    "workplan_sha256": WORKPLAN_SHA,
    "workplan_fingerprint": WORKPLAN_FP,
    "fresh8_root_ids": list(FRESH8),
    "search_config": config,
    "frozen_on_demand_candidate_limit": 8,
    "frozen_on_demand_cumulative_probability": 0.95,
    "frozen_on_demand_proposal_multiplier": 2,
    "frozen_maximum_on_demand_proposals": 8,
    "paths": {
        "candidate": str(candidate),
        "candidate_authority": str(candidate_authority),
        "workplan": str(workplan),
        "roots": str(roots),
        "contexts": str(contexts),
        "verified": str(verified),
        "packing_features": str(packing_features),
        "field": str(field),
        "rotamer": str(rotamer),
        "geometry": str(geometry),
        "scaffold_root": str(scaffold_root.resolve()),
        "receptor": str(receptor),
        "runner": str(runner),
    },
    "immutable_sha256_before": {
        "candidate_checkpoint": sha256_file(candidate),
        "parent_active_checkpoint": sha256_file(parent),
        "registry": sha256_file(registry),
        "candidate_authority": sha256_file(candidate_authority),
        "fresh_authority": sha256_file(fresh_authority),
        "workplan": sha256_file(workplan),
        "runner": sha256_file(runner),
        "provider_source": sha256_file(provider_source),
        "production_workplan_source": sha256_file(production_workplan_source),
        "packing_roots": sha256_file(roots),
        "verified_contexts": sha256_file(verified),
        "packing_features": sha256_file(packing_features),
        "rotamer": sha256_file(rotamer),
        "geometry": sha256_file(geometry),
        "ledger": sha256_file(ledger),
        "wave2": sha256_file(wave2),
    },
    "source_modified": False,
    "runner_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
}
REPORT.write_text(json.dumps(pre, indent=2, sort_keys=True) + "\n", encoding="utf-8")
DETAILS.write_text(
    "\n".join(
        (
            "PREFLIGHT_STATUS=PASS",
            f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
            f"CANDIDATE_AUTHORITY_SHA256={CANDIDATE_AUTHORITY_SHA}",
            f"CANDIDATE_WORKPLAN_SHA256={WORKPLAN_SHA}",
            f"CANDIDATE_WORKPLAN_FINGERPRINT={WORKPLAN_FP}",
            "FRESH8_ROOT_COUNT=8",
            "FROZEN_SIMULATIONS_PER_ROOT=32",
            "FROZEN_MAXIMUM_BRANCHING=4",
            "FROZEN_MAXIMUM_ON_DEMAND_PROPOSALS=8",
            "FROZEN_ON_DEMAND_CANDIDATE_LIMIT=8",
            "FROZEN_ON_DEMAND_CUMULATIVE_PROBABILITY=0.95",
            "FROZEN_ON_DEMAND_PROPOSAL_MULTIPLIER=2",
            "FROZEN_C_PUCT=2.5",
            "FROZEN_ROOT_DIRICHLET_ALPHA=0.3",
            "FROZEN_ROOT_DIRICHLET_EPSILON=0.25",
            "FROZEN_ROOT_DIRICHLET_SEED=20260812",
        )
    )
    + "\n",
    encoding="utf-8",
)
PY

[ "$rc" -eq 0 ] || fail "$rc" "C3_R8C5_PREFLIGHT_FAILED"

# ---------------------------------------------------------------------------
# Exact GPU3 SEARCH-ONLY run.
# ---------------------------------------------------------------------------
WORKPLAN="$PROJECT/cache/search_only_candidate_mcts_workplans/11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632.json"
CHECKPOINT="$PROJECT/checkpoints/packing_action_warmup_candidates/5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd.pt"
CANDIDATE_AUTHORITY="$PROJECT/cache/search_only_candidate_authorities/a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e.json"
CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"
ROTAMER="$PROJECT/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
GEOMETRY="$PROJECT/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json"
RECEPTOR="$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"
PACKING_CACHE="$PROJECT/cache/on_demand_packing_decisions"

runner_rc=0
CUDA_VISIBLE_DEVICES=3 \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" \
  "$PROJECT/scripts/run/run_gpu3_packing_puct_search.py" \
  --project-root "$PROJECT" \
  --workplan "$WORKPLAN" \
  --checkpoint "$CHECKPOINT" \
  --search-only-candidate-authority "$CANDIDATE_AUTHORITY" \
  --context-artifact "$CONTEXT" \
  --verified-context-artifact "$VERIFIED" \
  --packing-root-artifact "$PACKING_ROOTS" \
  --packing-feature-artifact "$PACKING_FEATURES" \
  --field-artifact "$FIELD" \
  --scaffold-root "$SCAFFOLD_ROOT" \
  --physical-gpu-id 3 \
  --on-demand-packing \
  --rotamer-index-artifact "$ROTAMER" \
  --geometry-audit "$GEOMETRY" \
  --receptor "$RECEPTOR" \
  --on-demand-candidate-limit 8 \
  --on-demand-cumulative-probability 0.95 \
  --on-demand-proposal-multiplier 2 \
  --persistent-packing-cache-root "$PACKING_CACHE" \
  --write \
  >"$RUNNER_STDOUT" 2>"$RUNNER_STDERR" || runner_rc=$?

{
  echo "=== GPU SEARCH RUNNER RC ==="
  echo "$runner_rc"
  echo "=== GPU SEARCH RUNNER STDOUT ==="
  cat "$RUNNER_STDOUT"
  echo "=== GPU SEARCH RUNNER STDERR ==="
  cat "$RUNNER_STDERR"
} >>"$LOG"

if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi -i 3 \
    --query-gpu=index,name,memory.total,memory.used,memory.free,utilization.gpu \
    --format=csv,noheader,nounits >"$GPU_SNAPSHOT_AFTER" 2>>"$LOG" || true
  {
    echo "=== GPU3 COMPUTE PROCESSES AFTER ==="
    nvidia-smi -i 3 \
      --query-compute-apps=pid,process_name,used_memory \
      --format=csv,noheader,nounits 2>/dev/null || true
  } >>"$GPU_SNAPSHOT_AFTER"
fi

[ "$runner_rc" -eq 0 ] || fail "$runner_rc" "C3_R8C5_GPU3_SEARCH_RUNNER_FAILED"

# ---------------------------------------------------------------------------
# Post-run audit. Fail closed if the exact behavioral trace is not observable.
# ---------------------------------------------------------------------------
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$REPORT" "$DETAILS" "$RUNNER_STDOUT" "$RUNNER_STDERR" \
  "$GPU_SNAPSHOT_BEFORE" "$GPU_SNAPSHOT_AFTER" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import json
import math
import re
import sys
from pathlib import Path
from typing import Any, Iterable

PROJECT = Path(sys.argv[1]).resolve()
REPORT = Path(sys.argv[2]).resolve()
DETAILS = Path(sys.argv[3]).resolve()
RUNNER_STDOUT = Path(sys.argv[4]).resolve()
RUNNER_STDERR = Path(sys.argv[5]).resolve()
GPU_BEFORE = Path(sys.argv[6]).resolve()
GPU_AFTER = Path(sys.argv[7]).resolve()

TARGET_ID = "pdl1_generic_v1"
CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE_AUTHORITY_SHA = "a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
PARENT_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
REGISTRY_SHA = "564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
FRESH_AUTHORITY_SHA = "bf5f0c9fee84f4b6a89994f660a005719c13fb82cb3eeb65e3e97ef20518c48e"
WORKPLAN_SHA = "11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
RUNNER_SHA = "c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"
PROVIDER_SOURCE_SHA = "b63db172210490fa764e128ed8fb735dd97396d03096dd74e94190dedddf7796"
PRODUCTION_WORKPLAN_SOURCE_SHA = "0533c8369a741e67ef9c7cb02d017d1ac37be97220c61cd7dd047f5f3870257a"
PACKING_ROOT_SHA = "30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
VERIFIED_SHA = "8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
PACKING_FEATURE_SHA = "5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
ROTAMER_SHA = "090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9"
GEOMETRY_SHA = "2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9"
LEDGER_SHA = "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
WAVE2_SHA = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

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
CONTRAST_ROOTS = FRESH8[:4]
ROOT1 = FRESH8[0]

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

def find_last_json_object(text: str) -> dict[str, Any]:
    for line in reversed(text.splitlines()):
        line = line.strip()
        if not line:
            continue
        try:
            value = json.loads(line)
        except Exception:
            continue
        if isinstance(value, dict) and "status" in value:
            return value
    raise BoundaryError("RUNNER_JSON_RESULT_NOT_FOUND")

def finite_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(float(value))

runner_result = find_last_json_object(RUNNER_STDOUT.read_text(encoding="utf-8", errors="replace"))
if runner_result.get("status") != "PASS":
    raise BoundaryError(f"RUNNER_STATUS_NOT_PASS:{runner_result}")

artifact_sha = str(runner_result.get("artifact_sha256") or "")
cache_path_raw = runner_result.get("cache_path")
if not re.fullmatch(r"[0-9a-f]{64}", artifact_sha):
    raise BoundaryError(f"SEARCH_ARTIFACT_SHA_INVALID:{artifact_sha}")
if not isinstance(cache_path_raw, str) or not cache_path_raw:
    raise BoundaryError("SEARCH_CACHE_PATH_MISSING")
cache_path = Path(cache_path_raw).resolve()
if not cache_path.is_file():
    raise BoundaryError(f"SEARCH_CACHE_ARTIFACT_MISSING:{cache_path}")
if cache_path.stem != artifact_sha or sha256_file(cache_path) != artifact_sha:
    raise BoundaryError("SEARCH_CACHE_CONTENT_ADDRESSING_DIFFERS")

run = read_json(cache_path)

# Exact top-level search-only invariants.
expected_scalars = {
    "target_id": TARGET_ID,
    "source_workplan_sha256": WORKPLAN_SHA,
    "checkpoint_sha256": CANDIDATE_SHA,
    "physical_gpu_id": 3,
    "search_count": 8,
    "simulation_count_per_root": 32,
    "total_simulation_count": 256,
    "total_bootstrap_leaf_backup_count": 256,
    "native_terminal_tree_backup_count": 0,
    "packing_runtime_mode": "ON_DEMAND",
    "root_dirichlet_enabled": True,
    "root_dirichlet_alpha": 0.3,
    "root_dirichlet_epsilon": 0.25,
    "root_dirichlet_seed": 20260812,
    "policy_supervision_record_count": 0,
    "rl_replay_record_count": 0,
    "search_execution_status": "COMPLETE",
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
}
for key, expected in expected_scalars.items():
    observed = run.get(key)
    if isinstance(expected, float):
        if not finite_number(observed) or float(observed) != expected:
            raise BoundaryError(f"SEARCH_RUN_FIELD_DIFFERS:{key}:{observed}:{expected}")
    elif observed != expected:
        raise BoundaryError(f"SEARCH_RUN_FIELD_DIFFERS:{key}:{observed}:{expected}")

neural = int(run.get("neural_forward_leaf_backup_count", -1))
fallback = int(run.get("inherited_terminal_fallback_backup_count", -1))
if neural < 0 or fallback < 0 or neural + fallback != 256:
    raise BoundaryError(f"BOOTSTRAP_BACKUP_DECOMPOSITION_DIFFERS:{neural}:{fallback}")
if int(run.get("root_dirichlet_applied_count", -1)) != 8:
    raise BoundaryError(
        f"ROOT_DIRICHLET_APPLICATION_COUNT_DIFFERS:{run.get('root_dirichlet_applied_count')}"
    )

provider_id = str(run.get("on_demand_packing_provider_id") or "")
if not provider_id.startswith("bbdep2010-on-demand-packing-provider-v1:"):
    raise BoundaryError(f"ON_DEMAND_PROVIDER_ID_DIFFERS:{provider_id}")

total_requests = int(run.get("on_demand_packing_request_count", 0))
total_feasible = int(run.get("on_demand_packing_feasible_count", 0))
total_rejected = int(run.get("on_demand_packing_rejection_count", 0))
if total_requests < 1 or total_feasible < 1 or total_rejected < 1:
    raise BoundaryError(
        f"ON_DEMAND_BEHAVIOR_INCOMPLETE:{total_requests}:{total_feasible}:{total_rejected}"
    )

results = run.get("results")
if not isinstance(results, list) or len(results) != 8:
    raise BoundaryError("PER_ROOT_RESULT_INVENTORY_DIFFERS")

# Map per-root result records. Accept root_id directly or derive it from task/root fields.
result_by_root: dict[str, dict[str, Any]] = {}
for row in results:
    if not isinstance(row, dict):
        raise BoundaryError("PER_ROOT_RESULT_NOT_OBJECT")
    root_id = str(row.get("root_id") or row.get("search_root_id") or row.get("task_root_id") or "")
    if not root_id and isinstance(row.get("task"), dict):
        root_id = str(row["task"].get("root_id") or "")
    if root_id not in FRESH8:
        # Recursive exact-hex root-id recovery.
        candidates: list[str] = []
        def recover(x: Any) -> None:
            if isinstance(x, dict):
                for k, v in x.items():
                    if "root" in str(k).lower() and isinstance(v, str) and v in FRESH8:
                        candidates.append(v)
                    recover(v)
            elif isinstance(x, list):
                for item in x:
                    recover(item)
        recover(row)
        unique = sorted(set(candidates))
        if len(unique) == 1:
            root_id = unique[0]
    if root_id not in FRESH8 or root_id in result_by_root:
        raise BoundaryError(f"PER_ROOT_RESULT_IDENTITY_UNRESOLVED_OR_DUPLICATED:{root_id}")
    result_by_root[root_id] = row

if set(result_by_root) != set(FRESH8):
    raise BoundaryError("PER_ROOT_RESULT_ROOT_SET_DIFFERS")

# Root visit and per-root provider activity checks.
per_root_summary: dict[str, dict[str, int]] = {}
for root_id in FRESH8:
    row = result_by_root[root_id]

    def first_int(keys: Iterable[str], default: int = -1) -> int:
        for key in keys:
            value = row.get(key)
            if isinstance(value, int) and not isinstance(value, bool):
                return value
        return default

    visits = first_int(("root_visit_count", "root_visits", "visit_count"))
    requests = first_int(("on_demand_packing_request_count", "on_demand_request_count"), 0)
    feasible = first_int(("on_demand_packing_feasible_count", "on_demand_feasible_count"), 0)
    rejected = first_int(("on_demand_packing_rejection_count", "on_demand_rejection_count"), 0)

    if visits != 32:
        raise BoundaryError(f"ROOT_VISIT_COUNT_DIFFERS:{root_id}:{visits}")
    if requests < 1:
        raise BoundaryError(f"ROOT_ON_DEMAND_REQUEST_ABSENT:{root_id}")
    if feasible < 0 or rejected < 0:
        raise BoundaryError(f"ROOT_ON_DEMAND_COUNTER_INVALID:{root_id}:{feasible}:{rejected}")

    per_root_summary[root_id] = {
        "root_visit_count": visits,
        "on_demand_request_count": requests,
        "on_demand_feasible_count": feasible,
        "on_demand_rejection_count": rejected,
    }

contrast_feasible_roots = [
    root_id for root_id in CONTRAST_ROOTS
    if per_root_summary[root_id]["on_demand_feasible_count"] >= 1
]
if len(contrast_feasible_roots) < 4:
    raise BoundaryError(
        "FOUR_GEOMETRY_CONTRAST_ROOTS_DID_NOT_ALL_REACH_FEASIBLE_CHILD:"
        + json.dumps(
            {root: per_root_summary[root] for root in CONTRAST_ROOTS},
            sort_keys=True,
            separators=(",", ":"),
        )
    )

# ------------------------------------------------------------------
# Request/action trace extraction.
#
# R8B/R8C4 established that proposal/provider/rank/feasible/geometry/child
# observability is present in the search result surface. We deliberately use a
# permissive recursive extractor here, but fail closed unless the exact root1
# 2:Q proof can be reconstructed.
# ------------------------------------------------------------------
trace_rows: list[dict[str, Any]] = []

def normalize_action_dict(d: dict[str, Any]) -> tuple[int | None, str | None]:
    pos = None
    aa = None
    for key in ("position", "mutation_position", "residue_position", "site"):
        value = d.get(key)
        if isinstance(value, int) and not isinstance(value, bool):
            pos = int(value)
            break
    for key in ("amino_acid", "target_amino_acid", "target_aa", "aa", "residue"):
        value = d.get(key)
        if isinstance(value, str) and len(value.strip()) == 1:
            aa = value.strip().upper()
            break
    return pos, aa

def walk(x: Any, inherited_root: str | None = None, path: str = "$") -> None:
    if isinstance(x, dict):
        root = inherited_root
        for key, value in x.items():
            if "root" in str(key).lower() and isinstance(value, str) and value in FRESH8:
                root = value
                break

        pos, aa = normalize_action_dict(x)
        action_texts: list[str] = []
        for key, value in x.items():
            lk = str(key).lower()
            if any(token in lk for token in ("action", "proposal", "mutation", "decision", "reason", "status")):
                if isinstance(value, (str, int, float, bool)):
                    action_texts.append(f"{key}={value}")
        blob = " | ".join(action_texts)

        if pos is None or aa is None:
            # Recover exact "2:Q" style action from observable strings.
            m = re.search(r"(?<![0-9A-Za-z])([0-9]{1,3})\s*:\s*([A-Z])(?![A-Za-z])", blob.upper())
            if m:
                pos = int(m.group(1))
                aa = m.group(2)

        if root in FRESH8 and pos is not None and aa is not None:
            ranks: list[tuple[str, int]] = []
            for key, value in x.items():
                if "rank" in str(key).lower() and isinstance(value, int) and not isinstance(value, bool):
                    ranks.append((str(key), int(value)))
            statuses = [
                str(value)
                for key, value in x.items()
                if any(token in str(key).lower() for token in ("status", "reason", "decision"))
                and isinstance(value, (str, bool))
            ]
            feasible_values = [
                bool(value)
                for key, value in x.items()
                if "feasible" in str(key).lower() and isinstance(value, bool)
            ]
            child_values = [
                value
                for key, value in x.items()
                if "child" in str(key).lower()
            ]
            trace_rows.append(
                {
                    "root_id": root,
                    "position": pos,
                    "amino_acid": aa,
                    "path": path,
                    "ranks": ranks,
                    "statuses": statuses,
                    "feasible_values": feasible_values,
                    "child_values": child_values,
                    "text": blob,
                }
            )

        for key, value in x.items():
            walk(value, root, f"{path}.{key}")
    elif isinstance(x, list):
        for i, value in enumerate(x):
            walk(value, inherited_root, f"{path}[{i}]")

walk(run.get("results"))

root1_2q = [
    row for row in trace_rows
    if row["root_id"] == ROOT1 and row["position"] == 2 and row["amino_acid"] == "Q"
]
if not root1_2q:
    # Surface schema/key inventory for a focused follow-up rather than weaken the gate.
    keys: set[str] = set()
    def collect_keys(x: Any) -> None:
        if isinstance(x, dict):
            keys.update(str(k) for k in x)
            for v in x.values():
                collect_keys(v)
        elif isinstance(x, list):
            for v in x:
                collect_keys(v)
    collect_keys(run.get("results"))
    raise BoundaryError(
        "ROOT1_EXACT_2Q_TRACE_NOT_OBSERVED_OR_NOT_EXPORTED:"
        + json.dumps(sorted(keys), separators=(",", ":"))
    )

def row_is_feasible(row: dict[str, Any]) -> bool:
    text = (" ".join(row["statuses"]) + " " + row["text"]).upper()
    if any(v is True for v in row["feasible_values"]):
        return True
    return (
        "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING" in text
        or re.search(r"\bPASS\b", text) is not None
        or "FEASIBLE" in text
    ) and "REJECT" not in text and "INFEASIBLE" not in text

def row_has_child(row: dict[str, Any]) -> bool:
    for value in row["child_values"]:
        if isinstance(value, bool) and value:
            return True
        if isinstance(value, (str, int)) and str(value) not in ("", "0", "False", "None"):
            return True
        if isinstance(value, (dict, list)) and len(value) > 0:
            return True
    text = row["text"].upper()
    return "CHILD_CREATED" in text or "ADDED_CHILD" in text or "FEASIBLE_CHILD" in text

def bounded_rank(row: dict[str, Any]) -> bool:
    if not row["ranks"]:
        return False
    # Accept zero- or one-based ranks but keep the proposal/provider bound <=8.
    return any(0 <= rank <= 8 for _, rank in row["ranks"])

root1_2q_proof = [
    row for row in root1_2q
    if row_is_feasible(row) and row_has_child(row) and bounded_rank(row)
]
if not root1_2q_proof:
    raise BoundaryError(
        "ROOT1_2Q_NOT_PROVEN_FEASIBLE_CHILD_WITHIN_BOUNDED_TOP8:"
        + json.dumps(root1_2q, sort_keys=True, default=str, separators=(",", ":"))
    )

root1_6r = [
    row for row in trace_rows
    if row["root_id"] == ROOT1 and row["position"] == 6 and row["amino_acid"] == "R"
]
for row in root1_6r:
    text = (" ".join(row["statuses"]) + " " + row["text"]).upper()
    if "REJECT_PROPOSED_ROTAMER_GEOMETRY" not in text:
        raise BoundaryError(
            "ROOT1_6R_CALLED_BUT_NOT_GEOMETRY_REJECT:"
            + json.dumps(row, sort_keys=True, default=str, separators=(",", ":"))
        )
    if row_has_child(row):
        raise BoundaryError(
            "ROOT1_6R_GEOMETRY_REJECT_CREATED_CHILD:"
            + json.dumps(row, sort_keys=True, default=str, separators=(",", ":"))
        )

# ------------------------------------------------------------------
# Immutable post-state audit.
# ------------------------------------------------------------------
locked = {
    "candidate_checkpoint": (
        PROJECT / "checkpoints/packing_action_warmup_candidates" / f"{CANDIDATE_SHA}.pt",
        CANDIDATE_SHA,
    ),
    "parent_active_checkpoint": (
        PROJECT / "checkpoints/mcts_policy_value" / f"{PARENT_SHA}.pt",
        PARENT_SHA,
    ),
    "registry": (
        PROJECT / "releases/model_registry" / TARGET_ID / "CURRENT.json",
        REGISTRY_SHA,
    ),
    "candidate_authority": (
        PROJECT / "cache/search_only_candidate_authorities" / f"{CANDIDATE_AUTHORITY_SHA}.json",
        CANDIDATE_AUTHORITY_SHA,
    ),
    "fresh_authority": (
        PROJECT / "cache/fresh_corrected_canary_authorities" / f"{FRESH_AUTHORITY_SHA}.json",
        FRESH_AUTHORITY_SHA,
    ),
    "workplan": (
        PROJECT / "cache/search_only_candidate_mcts_workplans" / f"{WORKPLAN_SHA}.json",
        WORKPLAN_SHA,
    ),
    "runner": (
        PROJECT / "scripts/run/run_gpu3_packing_puct_search.py",
        RUNNER_SHA,
    ),
    "provider_source": (
        PROJECT / "src/foldbindrl/model/search_only_candidate_policy_value_provider.py",
        PROVIDER_SOURCE_SHA,
    ),
    "production_workplan_source": (
        PROJECT / "src/foldbindrl/mcts/production_workplan.py",
        PRODUCTION_WORKPLAN_SOURCE_SHA,
    ),
    "packing_roots": (
        PROJECT / "cache/packing_bound_seed_roots" / f"{PACKING_ROOT_SHA}.json",
        PACKING_ROOT_SHA,
    ),
    "verified_contexts": (
        PROJECT / "cache/rotamer_verified_contexts" / f"{VERIFIED_SHA}.json",
        VERIFIED_SHA,
    ),
    "packing_features": (
        PROJECT / "cache/packing_policy_features" / f"{PACKING_FEATURE_SHA}.json",
        PACKING_FEATURE_SHA,
    ),
    "rotamer": (
        PROJECT / "cache/rotamer_index_manifests" / f"{ROTAMER_SHA}.json",
        ROTAMER_SHA,
    ),
    "geometry": (
        PROJECT / "cache/sidechain_geometry_source_audits" / f"{GEOMETRY_SHA}.json",
        GEOMETRY_SHA,
    ),
    "ledger": (
        PROJECT / "cache/interleaved_terminal_candidate_ledgers" / f"{LEDGER_SHA}.json",
        LEDGER_SHA,
    ),
    "wave2": (
        PROJECT / "cache/interleaved_mcts_wave_runs" / f"{WAVE2_SHA}.json",
        WAVE2_SHA,
    ),
}
immutable_after: dict[str, str] = {}
for label, (path, expected_sha) in locked.items():
    if not path.is_file():
        raise BoundaryError(f"LOCKED_ARTIFACT_MISSING_AFTER_RUN:{label}:{path}")
    observed = sha256_file(path)
    immutable_after[label] = observed
    if observed != expected_sha:
        raise BoundaryError(
            f"LOCKED_ARTIFACT_CHANGED_AFTER_RUN:{label}:{observed}:{expected_sha}"
        )

registry_doc = read_json(locked["registry"][0])
if registry_doc.get("checkpoint_sha256") != PARENT_SHA:
    raise BoundaryError("ACTIVE_REGISTRY_POINTER_CHANGED_AFTER_R8C5")

# No downstream executable is invoked by this wrapper. A search may emit terminal
# requests, but they remain unevaluated pending requests.
terminal_requests = run.get("terminal_requests")
if not isinstance(terminal_requests, list):
    raise BoundaryError("TERMINAL_REQUEST_LIST_MISSING")
if int(run.get("novel_terminal_request_count", -1)) != len(terminal_requests):
    raise BoundaryError("TERMINAL_REQUEST_COUNT_DIFFERS")

classification = (
    "FRESH8_SEARCH_ONLY_CANDIDATE_GPU3_MCTS_BEHAVIORAL_CLOSURE_CONFIRMED_"
    "MODEL_POLICY_PACKING_PROBLEM_CLOSED_READY_TO_FREEZE_VALIDATED_REPAIRED_"
    "CHECKPOINT_AUTHORITY_BEFORE_MULTI_ROUND_NATIVE_BACKUP_ENGINEERING"
)

report = {
    "stage": "120F30E_R9F_C3_R8C5",
    "status": "PASS",
    "classification": classification,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "source_workplan_sha256": WORKPLAN_SHA,
    "search_run_artifact_sha256": artifact_sha,
    "search_run_path": str(cache_path),
    "search_run_fingerprint": run.get("search_run_fingerprint"),
    "fresh8_root_ids": list(FRESH8),
    "geometry_contrast_root_ids": list(CONTRAST_ROOTS),
    "root1_exact_control": {
        "root_id": ROOT1,
        "feasible_action": "2:Q",
        "feasible_action_trace_count": len(root1_2q),
        "feasible_action_bounded_top8_child_proof_count": len(root1_2q_proof),
        "geometry_reject_control_action": "6:R",
        "geometry_reject_control_called": bool(root1_6r),
        "geometry_reject_control_trace_count": len(root1_6r),
    },
    "per_root_summary": per_root_summary,
    "contrast_feasible_root_count": len(contrast_feasible_roots),
    "contrast_feasible_root_ids": contrast_feasible_roots,
    "on_demand_packing_provider_id": provider_id,
    "on_demand_packing_request_count": total_requests,
    "on_demand_packing_feasible_count": total_feasible,
    "on_demand_packing_rejection_count": total_rejected,
    "root_dirichlet_applied_count": int(run["root_dirichlet_applied_count"]),
    "novel_terminal_request_count": len(terminal_requests),
    "terminal_requests_evaluated": False,
    "native_terminal_tree_backup_count": 0,
    "policy_supervision_record_count": 0,
    "rl_replay_record_count": 0,
    "model_problem_closed": True,
    "candidate_checkpoint_promoted": False,
    "production_mcts_eligible": False,
    "production_rl_training_eligible": False,
    "promotion_eligible": False,
    "fresh_tree_only": True,
    "old_wave2_resume_allowed": False,
    "immutable_sha256_after": immutable_after,
    "gpu_snapshot_before": (
        GPU_BEFORE.read_text(encoding="utf-8", errors="replace")
        if GPU_BEFORE.is_file() else ""
    ),
    "gpu_snapshot_after": (
        GPU_AFTER.read_text(encoding="utf-8", errors="replace")
        if GPU_AFTER.is_file() else ""
    ),
    "source_modified": False,
    "runner_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": True,
    "gpu_used": True,
    "provider_inference_called": True,
    "mcts_used": True,
    "on_demand_packing_provider_called": True,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": (
        "120F30E_R9F_C3_R8C6_FREEZE_VALIDATED_REPAIRED_CHECKPOINT_"
        "SEARCH_CLOSURE_AUTHORITY_BEFORE_MULTI_ROUND_NATIVE_BACKUP"
    ),
}
REPORT.write_text(json.dumps(report, indent=2, sort_keys=True, default=str) + "\n", encoding="utf-8")

details = [
    f"CLASSIFICATION={classification}",
    f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
    f"SEARCH_RUN_ARTIFACT_SHA256={artifact_sha}",
    f"SEARCH_RUN={cache_path}",
    "FRESH8_ROOT_COUNT=8",
    "SIMULATIONS_PER_ROOT=32",
    "TOTAL_SIMULATION_COUNT=256",
    "MAXIMUM_BRANCHING=4",
    "MAXIMUM_ON_DEMAND_PROPOSALS=8",
    "ON_DEMAND_CANDIDATE_LIMIT=8",
    "ON_DEMAND_CUMULATIVE_PROBABILITY=0.95",
    "ON_DEMAND_PROPOSAL_MULTIPLIER=2",
    "C_PUCT=2.5",
    "ROOT_DIRICHLET_ALPHA=0.3",
    "ROOT_DIRICHLET_EPSILON=0.25",
    "ROOT_DIRICHLET_SEED=20260812",
    f"ROOT_DIRICHLET_APPLIED_COUNT={run['root_dirichlet_applied_count']}",
    f"ON_DEMAND_PACKING_PROVIDER_ID={provider_id}",
    f"ON_DEMAND_PACKING_REQUEST_COUNT={total_requests}",
    f"ON_DEMAND_PACKING_FEASIBLE_COUNT={total_feasible}",
    f"ON_DEMAND_PACKING_REJECTION_COUNT={total_rejected}",
    f"CONTRAST_FEASIBLE_ROOT_COUNT={len(contrast_feasible_roots)}",
    "CONTRAST_FEASIBLE_ROOT_IDS="
    + json.dumps(contrast_feasible_roots, separators=(",", ":")),
    f"ROOT1_2Q_TRACE_COUNT={len(root1_2q)}",
    f"ROOT1_2Q_BOUNDED_TOP8_FEASIBLE_CHILD_PROOF_COUNT={len(root1_2q_proof)}",
    f"ROOT1_6R_CALLED={'true' if root1_6r else 'false'}",
    f"ROOT1_6R_TRACE_COUNT={len(root1_6r)}",
    f"NOVEL_TERMINAL_REQUEST_COUNT={len(terminal_requests)}",
    "TERMINAL_REQUESTS_EVALUATED=false",
    "NATIVE_TERMINAL_TREE_BACKUP_COUNT=0",
    "POLICY_SUPERVISION_RECORD_COUNT=0",
    "RL_REPLAY_RECORD_COUNT=0",
    "MODEL_PROBLEM_CLOSED=true",
    "CANDIDATE_CHECKPOINT_PROMOTED=false",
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
    "CACHE_MODIFIED=true",
    "GPU_USED=true",
    "PROVIDER_INFERENCE_CALLED=true",
    "MCTS_USED=true",
    "ON_DEMAND_PACKING_PROVIDER_CALLED=true",
    "TERMINAL_EVALUATION_STARTED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    "PROMOTION_STARTED=false",
    "NEXT=120F30E_R9F_C3_R8C6_FREEZE_VALIDATED_REPAIRED_CHECKPOINT_SEARCH_CLOSURE_AUTHORITY_BEFORE_MULTI_ROUND_NATIVE_BACKUP",
]
DETAILS.write_text("\n".join(details) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C5 POST-RUN AUDIT FAILURE ====="
  tail -80 "$LOG"
  fail "$rc" "C3_R8C5_GPU3_FRESH_MCTS_BEHAVIORAL_CLOSURE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|CANDIDATE_CHECKPOINT_SHA256|SEARCH_RUN_ARTIFACT_SHA256|FRESH8_ROOT_COUNT|SIMULATIONS_PER_ROOT|TOTAL_SIMULATION_COUNT|MAXIMUM_BRANCHING|MAXIMUM_ON_DEMAND_PROPOSALS|ON_DEMAND_PACKING_REQUEST_COUNT|ON_DEMAND_PACKING_FEASIBLE_COUNT|ON_DEMAND_PACKING_REJECTION_COUNT|CONTRAST_FEASIBLE_ROOT_COUNT|ROOT1_2Q_TRACE_COUNT|ROOT1_2Q_BOUNDED_TOP8_FEASIBLE_CHILD_PROOF_COUNT|ROOT1_6R_CALLED|NOVEL_TERMINAL_REQUEST_COUNT|MODEL_PROBLEM_CLOSED|CANDIDATE_CHECKPOINT_PROMOTED|PRODUCTION_MCTS_ELIGIBLE|PRODUCTION_RL_TRAINING_ELIGIBLE|PROMOTION_ELIGIBLE|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|ON_DEMAND_PACKING_PROVIDER_CALLED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "RUNNER_STDOUT=${RUNNER_STDOUT}"
echo "RUNNER_STDERR=${RUNNER_STDERR}"
