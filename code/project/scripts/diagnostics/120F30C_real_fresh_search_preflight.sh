#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30C"
REPORT="/tmp/a_x/${STAGE}_real_fresh_search_preflight.json"
LOG="/tmp/a_x/${STAGE}_real_fresh_search_preflight.log"

EVIDENCE="$PROJECT/src/foldbindrl/mcts/internal_node_evidence.py"
PERSISTENT="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
WAVE_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
GPU_RUNTIME="$PROJECT/src/foldbindrl/mcts/gpu3_wave_runtime.py"

EXPECTED_EVIDENCE_SHA="5c7fa18a239d4c03dc7105bb126612c405a3f76dada8fc3c53ad5da67924fd7f"
EXPECTED_PERSISTENT_SHA="0eea0209fc5c81485abcde645bc19440f793391121b4e490be46880e654dff48"
EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_WAVE_SOURCE_SHA="2c451012a7a7401a4c777c5b4dca6075a5c7d1a731554809c4cc0f9279dbdc2b"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
PROMOTION="$PROJECT/scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py"
EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_AUTHORITY_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="8fba0487f21313af731ed683d4b96826000031ff78195f30737cd9ce922becd7"
EXPECTED_PROMOTION_SHA="c49ce056978c28cf9892b41f4932572bb67c43415a5adc979f893aad7f011803"

ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"
BACKUP_COMMIT="$PROJECT/cache/interleaved_native_terminal_backup_commits/adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c.json"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
CHECKPOINT="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"

FRESH_ROOTS=(
"1c746f"
"205e78"
"23087c"
"613a73"
"7db9cd"
"ebf649"
"ec51e5"
"f46bea"
)

mkdir -p /tmp/a_x
: > "$LOG"

sha_of() { sha256sum "$1" | awk '{print $1}'; }

fail() {
    echo "STAGE_${STAGE}_STATUS=FAIL"
    echo "REASON=$1"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
    exit 1
}

require_sha() {
    local path="$1"
    local expected="$2"
    [ -f "$path" ] || fail "MISSING_FILE:$path"
    local observed
    observed="$(sha_of "$path")"
    [ "$observed" = "$expected" ] || fail "SHA_MISMATCH:$path:$observed"
}

cd "$PROJECT" || fail "PROJECT_NOT_FOUND"

require_sha "$EVIDENCE" "$EXPECTED_EVIDENCE_SHA"
require_sha "$PERSISTENT" "$EXPECTED_PERSISTENT_SHA"
require_sha "$EXECUTOR" "$EXPECTED_EXECUTOR_SHA"
require_sha "$WAVE_SOURCE" "$EXPECTED_WAVE_SOURCE_SHA"
require_sha "$MODEL" "$EXPECTED_MODEL_SHA"
require_sha "$AUTHORITY" "$EXPECTED_AUTHORITY_SHA"
require_sha "$TRAINER" "$EXPECTED_TRAINER_SHA"
require_sha "$PROMOTION" "$EXPECTED_PROMOTION_SHA"

for path in "$GPU_RUNTIME" "$ROOTS" "$WAVE2" "$BACKUP_COMMIT" "$LEDGER" "$CHECKPOINT"; do
    [ -f "$path" ] || fail "MISSING_PREFLIGHT_INPUT:$path"
done

[ "$(sha_of "$WAVE2")" = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99" ] \
    || fail "WAVE2_AUTHORITY_CHANGED"
[ "$(sha_of "$BACKUP_COMMIT")" = "adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c" ] \
    || fail "F27_BACKUP_AUTHORITY_CHANGED"
[ "$(sha_of "$LEDGER")" = "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d" ] \
    || fail "OLD_LEDGER_AUTHORITY_CHANGED"
[ "$(sha_of "$CHECKPOINT")" = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a" ] \
    || fail "GEN3_CHECKPOINT_CHANGED"

PYTHONPATH="$PROJECT/src" "$PYTHON" - \
    "$PROJECT" "$ROOTS" "$WAVE2" "$LEDGER" "$REPORT" \
    "${FRESH_ROOTS[@]}" >"$LOG" 2>&1 <<'PY'
import ast
import inspect
import json
import re
import sys
from collections import Counter
from pathlib import Path

project = Path(sys.argv[1])
roots_path = Path(sys.argv[2])
wave2_path = Path(sys.argv[3])
ledger_path = Path(sys.argv[4])
report_path = Path(sys.argv[5])
fresh_prefixes = list(sys.argv[6:])

from foldbindrl.mcts.internal_node_evidence import (
    INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT,
    PROVIDER_DECISION_EVIDENCE_CONTRACT,
)
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.mcts.resumable_search_wave import execute_resumable_search_wave


def walk(value):
    if isinstance(value, dict):
        yield value
        for child in value.values():
            yield from walk(child)
    elif isinstance(value, list):
        for child in value:
            yield from walk(child)


def collect_root_ids(document):
    values = []
    for row in walk(document):
        for key in ("root_id", "packing_root_id", "seed_root_id"):
            value = row.get(key)
            if isinstance(value, str) and len(value) >= 6:
                values.append(value)
    return sorted(set(values))


def resolve_prefix(prefix, universe):
    matches = [value for value in universe if value.startswith(prefix)]
    if len(matches) != 1:
        raise RuntimeError(
            f"fresh-root prefix {prefix!r} resolves to {len(matches)} roots"
        )
    return matches[0]


roots_doc = json.loads(roots_path.read_text())
wave2_doc = json.loads(wave2_path.read_text())
ledger_doc = json.loads(ledger_path.read_text())

all_root_ids = collect_root_ids(roots_doc)
wave2_root_ids = collect_root_ids(wave2_doc)
ledger_root_ids = collect_root_ids(ledger_doc)

fresh_root_ids = [resolve_prefix(prefix, all_root_ids) for prefix in fresh_prefixes]
if len(set(fresh_root_ids)) != len(fresh_root_ids):
    raise RuntimeError("fresh root selection contains duplicate identities")

fresh_in_wave2 = sorted(set(fresh_root_ids) & set(wave2_root_ids))
fresh_in_old_ledger = sorted(set(fresh_root_ids) & set(ledger_root_ids))

executor_source = inspect.getsource(PackingPUCTTree.expand)
persistent_source = inspect.getsource(PersistentOnDemandPackingProvider)
wave_source = inspect.getsource(execute_resumable_search_wave)

evidence_checks = {
    "internal_node_contract":
        INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT
        == "internal-node-inference-evidence-v1",
    "provider_decision_contract":
        PROVIDER_DECISION_EVIDENCE_CONTRACT
        == "on-demand-provider-decision-evidence-v1",
    "executor_accepts_inference_sample":
        "inference_sample" in executor_source
        and "build_internal_node_inference_evidence" in executor_source,
    "executor_bounded_proposals":
        "maximum_proposals=proposal_limit" in executor_source
        and "maximum_branching=self.maximum_branching" in executor_source,
    "wave_collects_node_evidence":
        "internal_node_evidence_records" in wave_source,
    "wave_persists_node_evidence":
        "interleaved-internal-node-evidence-collection-v1" in wave_source,
    "provider_persists_sidecar":
        "_persist_evidence" in persistent_source
        and "on_demand_packing_evidence" in persistent_source,
}
if not all(evidence_checks.values()):
    raise RuntimeError(
        "F30B evidence wiring is incomplete: "
        + json.dumps(evidence_checks, sort_keys=True)
    )

# Find real production entrypoints. We do not assume one script name.
search_hits = []
for root in (
    project / "scripts/run",
    project / "scripts/data",
    project / "scripts/admin",
):
    if not root.is_dir():
        continue
    for path in sorted(root.glob("*.py")):
        text = path.read_text(errors="replace")
        if (
            "execute_resumable_search_wave" in text
            or "PackingPUCTTree(" in text
            or "restore_tree(" in text
        ):
            search_hits.append({
                "path": str(path.relative_to(project)),
                "calls_execute_resumable_search_wave":
                    "execute_resumable_search_wave" in text,
                "constructs_packing_puct_tree":
                    "PackingPUCTTree(" in text,
                "restores_tree":
                    "restore_tree(" in text,
                "mentions_terminal_candidate_ledger":
                    "TerminalCandidateLedger" in text
                    or "terminal_candidate_ledger" in text,
                "mentions_checkpoint":
                    "checkpoint" in text.lower(),
                "mentions_cuda_visible_devices":
                    "CUDA_VISIBLE_DEVICES" in text,
            })

# Broader source inventory for run authority and fresh-start semantics.
source_hits = []
for root in (project / "src/foldbindrl", project / "scripts"):
    if not root.is_dir():
        continue
    for path in sorted(root.rglob("*.py")):
        text = path.read_text(errors="replace")
        if "execute_resumable_search_wave" not in text:
            continue
        source_hits.append(str(path.relative_to(project)))

# A fresh run must not reuse the historical terminal ledger identity.
# Preflight only records this requirement; it does not create any ledger.
fresh_authority_requirements = {
    "new_run_id_required": True,
    "new_terminal_candidate_ledger_required": True,
    "old_wave_snapshot_restore_forbidden": True,
    "old_wave2_root_ids_forbidden": True,
    "checkpoint_must_remain_generation3_frozen": True,
    "maximum_on_demand_proposals_must_remain_8": True,
    "maximum_branching_must_not_exceed_4": True,
}

root_ready = (
    len(fresh_root_ids) == 8
    and not fresh_in_wave2
    and not fresh_in_old_ledger
)
runner_found = any(
    item["calls_execute_resumable_search_wave"]
    for item in search_hits
)
classification = (
    "READY_TO_BUILD_FRESH_CORRECTED_CANARY_RUN_AUTHORITY"
    if root_ready and runner_found
    else "FRESH_CANARY_ENTRYPOINT_OR_ROOT_AUTHORITY_REQUIRES_REPAIR"
)

report = {
    "contract": "stage120F30C-real-fresh-search-preflight-v1",
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "fresh_root_ids": fresh_root_ids,
    "fresh_root_count": len(fresh_root_ids),
    "fresh_root_ids_present_in_wave2": fresh_in_wave2,
    "fresh_root_ids_present_in_old_ledger": fresh_in_old_ledger,
    "old_wave2_root_count": len(wave2_root_ids),
    "old_ledger_root_count": len(ledger_root_ids),
    "evidence_wiring_checks": evidence_checks,
    "production_entrypoint_candidates": search_hits,
    "execute_resumable_search_wave_references": source_hits,
    "fresh_authority_requirements": fresh_authority_requirements,
    "production_code_modified": False,
    "gpu_used": False,
    "training_started": False,
    "terminal_evaluation_started": False,
}
report_path.write_text(json.dumps(report, sort_keys=True, indent=2) + "\n")

print("STAGE_120F30C_STATUS=PASS")
print("AUDIT_MODE=READ_ONLY")
print(f"CLASSIFICATION={classification}")
print(f"FRESH_ROOT_COUNT={len(fresh_root_ids)}")
print("FRESH_ROOT_IDS=" + json.dumps(fresh_root_ids, separators=(",", ":")))
print(
    "FRESH_ROOT_IDS_PRESENT_IN_WAVE2="
    + json.dumps(fresh_in_wave2, separators=(",", ":"))
)
print(
    "FRESH_ROOT_IDS_PRESENT_IN_OLD_LEDGER="
    + json.dumps(fresh_in_old_ledger, separators=(",", ":"))
)
print(f"PRODUCTION_ENTRYPOINT_CANDIDATE_COUNT={len(search_hits)}")
for item in search_hits:
    print(
        "ENTRYPOINT="
        + item["path"]
        + " EXECUTE_WAVE="
        + str(item["calls_execute_resumable_search_wave"]).lower()
        + " CONSTRUCT_TREE="
        + str(item["constructs_packing_puct_tree"]).lower()
        + " RESTORE_TREE="
        + str(item["restores_tree"]).lower()
    )
print("NEW_RUN_ID_REQUIRED=true")
print("NEW_TERMINAL_CANDIDATE_LEDGER_REQUIRED=true")
print("OLD_WAVE_SNAPSHOT_RESTORE_FORBIDDEN=true")
print("CHECKPOINT_MUST_REMAIN_GENERATION3_FROZEN=true")
print("MAXIMUM_ON_DEMAND_PROPOSALS_MUST_REMAIN_8=true")
print("MAXIMUM_BRANCHING_MUST_NOT_EXCEED_4=true")
print("PRODUCTION_CODE_MODIFIED=false")
print("GPU_USED=false")
print("TRAINING_STARTED=false")
print("TERMINAL_EVALUATION_STARTED=false")
print(f"REPORT={report_path}")
PY

"$PYTHON" - "$REPORT" <<'PY' >>"$LOG" 2>&1
import json
import sys
from pathlib import Path

doc = json.loads(Path(sys.argv[1]).read_text())
if doc.get("status") != "PASS":
    raise SystemExit("F30C_REPORT_NOT_PASS")
if doc.get("fresh_root_count") != 8:
    raise SystemExit("F30C_FRESH_ROOT_COUNT_DIFFERS")
if doc.get("fresh_root_ids_present_in_wave2"):
    raise SystemExit("F30C_FRESH_ROOTS_ALREADY_IN_WAVE2")
if doc.get("fresh_root_ids_present_in_old_ledger"):
    raise SystemExit("F30C_FRESH_ROOTS_ALREADY_IN_OLD_LEDGER")
PY

cat "$LOG"

echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
echo "TERMINAL_REWARD_UNCHANGED=true"
echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
echo "OLD_CANDIDATE_LEDGER_UNCHANGED=true"
echo "TRAINING_LOSS_UNCHANGED=true"
echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
echo "REPORT=$REPORT"
echo "LOG=$LOG"
echo "NEXT=120F30D_BUILD_FRESH_CORRECTED_CANARY_RUN_AUTHORITY"
