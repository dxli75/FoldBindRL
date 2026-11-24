#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30A"
REPORT="/tmp/a_x/${STAGE}_internal_node_provider_persistence_contract.json"
LOG="/tmp/a_x/${STAGE}_internal_node_provider_persistence_contract.log"

WAVE_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
BACKUP_SHA="adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c"
LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
CHECKPOINT_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

mkdir -p /tmp/a_x
cd "$PROJECT"

fail() {
    echo "STAGE_${STAGE}_STATUS=FAIL"
    echo "REASON=$1"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
    exit 1
}

for p in \
  src/foldbindrl/mcts/on_demand_packing_contract.py \
  src/foldbindrl/mcts/persistent_on_demand_packing_cache.py \
  src/foldbindrl/mcts/packing_puct_executor.py \
  src/foldbindrl/mcts/packing_puct_tree_snapshot.py \
  src/foldbindrl/mcts/resumable_search_wave.py \
  src/foldbindrl/mcts/gpu3_wave_runtime.py
do
    [ -f "$p" ] || fail "MISSING_SOURCE:$p"
done

[ "$(sha256sum "cache/interleaved_mcts_wave_runs/${WAVE_SHA}.json" | awk '{print $1}')" = "$WAVE_SHA" ] \
    || fail "WAVE2_SHA_MISMATCH"
[ "$(sha256sum "cache/interleaved_native_terminal_backup_commits/${BACKUP_SHA}.json" | awk '{print $1}')" = "$BACKUP_SHA" ] \
    || fail "F27_BACKUP_SHA_MISMATCH"
[ "$(sha256sum "cache/interleaved_terminal_candidate_ledgers/${LEDGER_SHA}.json" | awk '{print $1}')" = "$LEDGER_SHA" ] \
    || fail "LEDGER_SHA_MISMATCH"
[ "$(sha256sum "checkpoints/mcts_policy_value/${CHECKPOINT_SHA}.pt" | awk '{print $1}')" = "$CHECKPOINT_SHA" ] \
    || fail "CHECKPOINT_SHA_MISMATCH"

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$REPORT" >"$LOG" 2>&1 <<'PY'
import ast
import inspect
import json
import sys
from collections import Counter
from pathlib import Path

project = Path(sys.argv[1])
report_path = Path(sys.argv[2])

from foldbindrl.mcts import on_demand_packing_contract as packing_contract
from foldbindrl.mcts import persistent_on_demand_packing_cache as persistent_cache
from foldbindrl.mcts import packing_puct_executor as executor
from foldbindrl.mcts import packing_puct_tree_snapshot as snapshot
from foldbindrl.mcts import resumable_search_wave as wave
from foldbindrl.mcts import gpu3_wave_runtime as gpu3


def getsource(obj):
    try:
        return inspect.getsource(obj)
    except Exception as exc:
        return f"<SOURCE_UNAVAILABLE:{type(exc).__name__}:{exc}>"


def source_flags(text: str, terms):
    low = text.lower()
    return {term: term.lower() in low for term in terms}


# Exact source definitions central to F30.
definitions = {}
for module_name, module, names in (
    ("on_demand_packing_contract", packing_contract, [
        "OnDemandPackingRequest",
        "OnDemandPackingDecision",
        "OnDemandPackingDecisionCache",
    ]),
    ("persistent_on_demand_packing_cache", persistent_cache, [
        "PersistentOnDemandPackingProvider",
    ]),
    ("packing_puct_executor", executor, [
        "SearchNode",
        "PackingPUCTTree",
        "DynamicPackingSampleEncoder",
    ]),
):
    definitions[module_name] = {}
    for name in names:
        obj = getattr(module, name, None)
        if obj is not None:
            definitions[module_name][name] = getsource(obj)

for name in (
    "serialize_tree_snapshot",
    "restore_tree_snapshot",
    "build_tree_snapshot",
    "load_tree_snapshot",
):
    obj = getattr(snapshot, name, None)
    if obj is not None:
        definitions.setdefault("packing_puct_tree_snapshot", {})[name] = getsource(obj)

for name in (
    "run_resumable_search_wave",
    "build_terminal_candidate_requests",
    "collect_terminal_candidate_requests",
):
    obj = getattr(wave, name, None)
    if obj is not None:
        definitions.setdefault("resumable_search_wave", {})[name] = getsource(obj)

for name in dir(gpu3):
    if "wave" in name.lower() and callable(getattr(gpu3, name)):
        definitions.setdefault("gpu3_wave_runtime", {})[name] = getsource(getattr(gpu3, name))


# Current cache records.
cache_root = project / "cache/on_demand_packing_decisions"
cache_files = sorted(cache_root.rglob("*.json")) if cache_root.is_dir() else []
cache_field_counts = Counter()
cache_reason_counts = Counter()
cache_records = []
for path in cache_files:
    try:
        doc = json.loads(path.read_text())
    except Exception:
        continue
    if doc.get("contract") != "persistent-on-demand-packing-decision-v1":
        continue
    cache_records.append(doc)
    cache_field_counts.update(doc.keys())
    cache_reason_counts[str(doc.get("reason", "MISSING"))] += 1

# Snapshot records from Wave2.
wave_path = project / "cache/interleaved_mcts_wave_runs" / (
    "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"
)
wave_doc = json.loads(wave_path.read_text())
snapshots = []
for ref in wave_doc.get("tree_snapshot_artifacts", []):
    path = Path(ref["cache_path"])
    if not path.is_file():
        continue
    doc = json.loads(path.read_text())
    if doc.get("contract") == "packing-puct-tree-snapshot-v1":
        snapshots.append(doc)

node_rows = []
for doc in snapshots:
    for row in doc.get("nodes", []):
        node_rows.append(row)

node_field_counts = Counter()
for row in node_rows:
    node_field_counts.update(row.keys())

# Important semantic checks.
cache_source = (project / "src/foldbindrl/mcts/persistent_on_demand_packing_cache.py").read_text()
contract_source = (project / "src/foldbindrl/mcts/on_demand_packing_contract.py").read_text()
executor_source = (project / "src/foldbindrl/mcts/packing_puct_executor.py").read_text()
snapshot_source = (project / "src/foldbindrl/mcts/packing_puct_tree_snapshot.py").read_text()
wave_source = (project / "src/foldbindrl/mcts/resumable_search_wave.py").read_text()
gpu3_source = (project / "src/foldbindrl/mcts/gpu3_wave_runtime.py").read_text()

flags = {
    "cache": source_flags(cache_source, [
        "query_identity",
        "request_fingerprint",
        "source_decision_fingerprint",
        "packing_fingerprints",
        "evaluated_candidate_count",
        "current_sequence",
        "position",
        "target_amino_acid",
        "packing_score",
        "rotamer_assignments",
    ]),
    "contract": source_flags(contract_source, [
        "request_fingerprint",
        "decision_fingerprint",
        "current_sequence",
        "position",
        "target_amino_acid",
        "packing_fingerprints",
        "reason",
    ]),
    "executor": source_flags(executor_source, [
        "provider.evaluate",
        "decision.reason",
        "decision.packing_fingerprints",
        "node.children",
        "child.visits",
        "policy_probability",
        "packing_features_current",
        "policy_action_view_fingerprint",
    ]),
    "snapshot": source_flags(snapshot_source, [
        "parent_node_id",
        "child_action_keys",
        "visits",
        "value_sum",
        "prior",
        "mutation_history",
        "remaining_budget",
        "rotamer_assignments",
        "viable_packing_fingerprints",
        "terminal_compatible_packing_fingerprints",
        "policy_action_view_fingerprint",
        "packing_features_current",
    ]),
    "wave": source_flags(wave_source, [
        "policy_target",
        "visit_probability",
        "search_path_node_ids",
        "node_visit_count",
        "terminal_compatible_packing_fingerprints",
    ]),
    "gpu3": source_flags(gpu3_source, [
        "tree_snapshot",
        "cache_path",
        "artifact_sha256",
        "persistent_packing",
    ]),
}

# Test inventory.
tests = []
for root in (project / "tests/unit/mcts", project / "tests/unit/training"):
    if root.is_dir():
        for path in sorted(root.glob("test_*.py")):
            text = path.read_text()
            if any(token in text for token in (
                "PersistentOnDemandPacking",
                "packing-puct-tree-snapshot-v1",
                "serialize_tree",
                "restore_tree",
                "resumable_search_wave",
                "on_demand_packing",
            )):
                tests.append(str(path.relative_to(project)))

# Classify what must be added before a new corrected search can be trusted for
# future node-level replay.  This is intentionally conservative.
cache_has_action_identity = all(
    key in cache_field_counts for key in (
        "query_identity",
        "query_key",
        "source_decision_fingerprint",
        "reason",
        "packing_fingerprints",
    )
)
cache_has_direct_request_fields = all(
    key in cache_field_counts for key in (
        "current_sequence", "position", "target_amino_acid",
    )
)
cache_has_dynamic_quality = any(
    key in cache_field_counts for key in (
        "packing_score", "rotamer_assignments", "solution_count",
        "minimum_inter_sidechain_distance_angstrom",
    )
)

snapshot_has_state = all(
    key in node_field_counts for key in (
        "node_id", "parent_node_id", "sequence", "mutation_history",
        "remaining_budget", "visits", "value_sum", "prior",
        "rotamer_assignments", "viable_packing_fingerprints",
        "child_action_keys",
    )
)
snapshot_has_inference_identity = (
    "policy_action_view_fingerprint" in node_field_counts
    or "packing_feature_fingerprint" in node_field_counts
)
snapshot_has_policy_distribution = any(
    key in node_field_counts for key in (
        "policy_probability", "policy_prior_distribution",
        "inference_policy",
    )
)

requirements = []
if not cache_has_direct_request_fields:
    requirements.append("PERSIST_PROVIDER_REQUEST_ACTION_IDENTITY")
if not cache_has_dynamic_quality:
    requirements.append("PERSIST_PROVIDER_DYNAMIC_QUALITY_OR_EVIDENCE_SUMMARY")
if not snapshot_has_inference_identity:
    requirements.append("PERSIST_NODE_INFERENCE_INPUT_IDENTITY")
if not snapshot_has_policy_distribution:
    requirements.append("PERSIST_NODE_INFERENCE_POLICY_OR_ACCEPTED_ACTION_PRIORS")
if not snapshot_has_state:
    requirements.append("PERSIST_COMPLETE_NODE_STATE")

classification = (
    "F30_PERSISTENCE_REPAIR_REQUIRED"
    if requirements
    else "EXISTING_PERSISTENCE_CONTRACT_SUFFICIENT"
)

report = {
    "contract": "stage120F30A-internal-node-provider-persistence-audit-v1",
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "required_repairs": requirements,
    "persistent_cache_record_count": len(cache_records),
    "persistent_cache_field_counts": dict(sorted(cache_field_counts.items())),
    "persistent_cache_reason_counts": dict(sorted(cache_reason_counts.items())),
    "cache_has_query_identity": cache_has_action_identity,
    "cache_has_direct_request_action_fields": cache_has_direct_request_fields,
    "cache_has_dynamic_quality_evidence": cache_has_dynamic_quality,
    "snapshot_count": len(snapshots),
    "snapshot_node_count": len(node_rows),
    "snapshot_node_field_counts": dict(sorted(node_field_counts.items())),
    "snapshot_has_complete_state": snapshot_has_state,
    "snapshot_has_inference_identity": snapshot_has_inference_identity,
    "snapshot_has_policy_distribution": snapshot_has_policy_distribution,
    "source_flags": flags,
    "relevant_tests": tests,
    "exact_sources": definitions,
    "production_code_modified": False,
    "gpu_used": False,
    "training_started": False,
}
report_path.write_text(json.dumps(report, sort_keys=True, indent=2) + "\n")

print("STAGE_120F30A_STATUS=PASS")
print("AUDIT_MODE=READ_ONLY")
print(f"CLASSIFICATION={classification}")
print(f"PERSISTENT_CACHE_RECORD_COUNT={len(cache_records)}")
print(f"CACHE_HAS_DIRECT_REQUEST_ACTION_FIELDS={str(cache_has_direct_request_fields).lower()}")
print(f"CACHE_HAS_DYNAMIC_QUALITY_EVIDENCE={str(cache_has_dynamic_quality).lower()}")
print(f"SNAPSHOT_COUNT={len(snapshots)}")
print(f"SNAPSHOT_NODE_COUNT={len(node_rows)}")
print(f"SNAPSHOT_HAS_COMPLETE_STATE={str(snapshot_has_state).lower()}")
print(f"SNAPSHOT_HAS_INFERENCE_IDENTITY={str(snapshot_has_inference_identity).lower()}")
print(f"SNAPSHOT_HAS_POLICY_DISTRIBUTION={str(snapshot_has_policy_distribution).lower()}")
print("REQUIRED_REPAIRS=" + json.dumps(requirements, separators=(",", ":")))
print("PRODUCTION_CODE_MODIFIED=false")
print("GPU_USED=false")
print("TRAINING_STARTED=false")
print(f"REPORT={report_path}")
PY

"$PYTHON" - "$REPORT" <<'PY' >>"$LOG" 2>&1
import json, sys
from pathlib import Path
doc = json.loads(Path(sys.argv[1]).read_text())
if doc.get("status") != "PASS" or doc.get("audit_mode") != "READ_ONLY":
    raise SystemExit("F30A_REPORT_CONTRACT_FAIL")
if not doc.get("classification"):
    raise SystemExit("F30A_CLASSIFICATION_MISSING")
PY

echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
echo "TERMINAL_REWARD_UNCHANGED=true"
echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
echo "CANDIDATE_LEDGER_UNCHANGED=true"
echo "TRAINING_LOSS_UNCHANGED=true"
echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
echo "REPORT=$REPORT"
echo "LOG=$LOG"
echo "NEXT=120F30B_PERSISTENCE_CONTRACT_REPAIR_DESIGN"
