#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R21"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_wave4_frontier_canary_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r21_wave4_canary_audit.json"
PLAN="$OUT/wave4_nonrepeating_frontier_canary_plan.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r21_details.txt"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
TEST_FILE="$PROJECT/tests/unit/mcts/test_nonrepeating_packing_frontier_contract.py"
CANARY_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

EXPECTED_EXECUTOR_SHA="3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA="7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA="509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_TEST_SHA="cede4db6502cf56c2952881090226b107677ebad36164dce69c551f499288863"
EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_R20_MANIFEST_SHA="064a1b8dbace5d686934bb5b3fb90e1c8fdefc5add0d7d40640fc3f86384d8dc"

PHYSICAL_GPU_INDEX="${PHYSICAL_GPU_INDEX:-3}"
EXPECTED_GPU_UUID="${EXPECTED_GPU_UUID:-GPU-bda049a1-0fd2-b463-9edf-48532c186cf4}"

mkdir -p "$OUT"

fail() {
  local rc="$1"; shift
  echo "ERROR=$*"
  exit "$rc"
}

latest_dir() {
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$1" -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
}

R20_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R20_build_wave3_frontier_backfill_*')"
[ -n "$R20_DIR" ] && [ -d "$R20_DIR" ] || fail 2 "R20_DIR_NOT_FOUND"

R20_REPORT="$R20_DIR/r46_r14_r4_r3_r3_r6_r20_wave3_backfill.json"
MIGRATED_MANIFEST="$R20_DIR/wave3_frontier_migrated_snapshot_manifest.json"

for f in "$R20_REPORT" "$MIGRATED_MANIFEST" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" \
         "$TEST_FILE" "$CANARY_WRAPPER" "$FORMAL_RUNNER" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] || fail 2 "SEARCH_SHA_DIFFERS"
[ "$(sha256sum "$TEST_FILE" | awk '{print $1}')" = "$EXPECTED_TEST_SHA" ] || fail 2 "TEST_SHA_DIFFERS"
[ "$(sha256sum "$CANARY_WRAPPER" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_WRAPPER_SHA_DIFFERS"
[ "$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')" = "$EXPECTED_FORMAL_SHA" ] || fail 2 "FORMAL_RUNNER_SHA_DIFFERS"
[ "$(sha256sum "$MIGRATED_MANIFEST" | awk '{print $1}')" = "$EXPECTED_R20_MANIFEST_SHA" ] || fail 2 "MIGRATED_MANIFEST_SHA_DIFFERS"

if ! CUDA_VISIBLE_DEVICES="" \
     PYTHONPATH="$PROJECT/src:$PROJECT" \
     "$PYTHON" - \
       "$PROJECT" "$R20_REPORT" "$MIGRATED_MANIFEST" \
       "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$TEST_FILE" \
       "$CANARY_WRAPPER" "$FORMAL_RUNNER" \
       "$PHYSICAL_GPU_INDEX" "$EXPECTED_GPU_UUID" "$PLAN" \
       >"$REPORT" <<'PY_AUDIT'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import sys
from collections import Counter
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R20_REPORT = pathlib.Path(sys.argv[2]).resolve()
MIGRATED_MANIFEST = pathlib.Path(sys.argv[3]).resolve()
EXECUTOR = pathlib.Path(sys.argv[4]).resolve()
SNAPSHOT_SOURCE = pathlib.Path(sys.argv[5]).resolve()
SEARCH = pathlib.Path(sys.argv[6]).resolve()
TEST_FILE = pathlib.Path(sys.argv[7]).resolve()
CANARY_WRAPPER = pathlib.Path(sys.argv[8]).resolve()
FORMAL_RUNNER = pathlib.Path(sys.argv[9]).resolve()
PHYSICAL_GPU_INDEX = int(sys.argv[10])
EXPECTED_GPU_UUID = str(sys.argv[11])
PLAN = pathlib.Path(sys.argv[12]).resolve()

EXPECTED_EXECUTOR_SHA = "3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA = "7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA = "509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_TEST_SHA = "cede4db6502cf56c2952881090226b107677ebad36164dce69c551f499288863"
EXPECTED_CANARY_SHA = "0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA = "f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_R20_MANIFEST_SHA = "064a1b8dbace5d686934bb5b3fb90e1c8fdefc5add0d7d40640fc3f86384d8dc"

def sha_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: pathlib.Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def canonical_bytes(value: Any) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")

def fingerprint(value: Any) -> str:
    return hashlib.sha256(canonical_bytes(value)).hexdigest()

def parse_source(path: pathlib.Path):
    source = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(source)
    compile(tree, str(path), "exec")
    return source, tree

def segment(source: str, node: ast.AST) -> str:
    try:
        return ast.get_source_segment(source, node) or ast.unparse(node)
    except Exception:
        return ""

def nodes_by_id(document: dict[str, Any]) -> dict[str, dict[str, Any]]:
    rows = document.get("nodes")
    if not isinstance(rows, list):
        raise RuntimeError("snapshot node inventory is not a list")
    result = {}
    for row in rows:
        if not isinstance(row, dict):
            raise RuntimeError("snapshot node record is not an object")
        node_id = str(row.get("node_id"))
        if node_id in result:
            raise RuntimeError("snapshot node id is duplicated")
        result[node_id] = row
    return result

def runner_flags(path: pathlib.Path) -> dict[str, bool]:
    source = path.read_text(encoding="utf-8", errors="ignore")
    return {
        "has_latest_snapshot_manifest":
            "latest-snapshot-manifest" in source
            or "latest_snapshot_manifest" in source,
        "has_snapshot_document_workplan_binding":
            'document["search_workplan_sha256"]' in source
            or "document['search_workplan_sha256']" in source,
        "has_snapshot_document_checkpoint_binding":
            'document["checkpoint_sha256"]' in source
            or "document['checkpoint_sha256']" in source,
        "has_snapshot_start_visit_authority":
            "_r46_snapshot_root_visits" in source
            and "restored_start_visit_counts" in source,
        "audit_wave_reuse_uses_wave_start_snapshots":
            "committed_snapshots=wave_start_snapshots" in source,
        "continuation_input_visits_use_wave_start_snapshots":
            "input_root_visit_counts" in source
            and "for row in wave_start_snapshots" in source,
    }

def argparse_contract(path: pathlib.Path) -> dict[str, Any]:
    source, tree = parse_source(path)
    add_arguments = []
    parser_vars = set()

    for node in ast.walk(tree):
        if isinstance(node, ast.Assign):
            value_text = segment(source, node.value)
            if "ArgumentParser(" in value_text:
                for target in node.targets:
                    if isinstance(target, ast.Name):
                        parser_vars.add(target.id)

    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        try:
            func_text = ast.unparse(node.func)
        except Exception:
            continue
        if not func_text.endswith(".add_argument"):
            continue
        names = []
        for arg in node.args:
            if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                names.append(arg.value)
        kwargs = {}
        for kw in node.keywords:
            if kw.arg is None:
                continue
            try:
                kwargs[kw.arg] = ast.literal_eval(kw.value)
            except Exception:
                kwargs[kw.arg] = segment(source, kw.value)
        add_arguments.append({
            "line": node.lineno,
            "names": names,
            "kwargs": kwargs,
            "text": segment(source, node)[:8000],
        })

    env_reads = []
    env_pattern = re.compile(
        r'os\.environ(?:\.get)?\(\s*["\']([^"\']+)["\']'
        r'|os\.environ\[\s*["\']([^"\']+)["\']\s*\]'
    )
    for match in env_pattern.finditer(source):
        value = match.group(1) or match.group(2)
        if value:
            env_reads.append(value)

    restore_calls = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        try:
            tail = ast.unparse(node.func).split(".")[-1]
        except Exception:
            tail = ""
        if tail == "restore_tree":
            restore_calls.append({
                "line": node.lineno,
                "keywords": [kw.arg for kw in node.keywords if kw.arg],
                "text": segment(source, node)[:12000],
            })

    manifest_lines = []
    for idx, line in enumerate(source.splitlines(), 1):
        low = line.lower()
        if any(token in low for token in (
            "latest_snapshot_manifest",
            "latest-snapshot-manifest",
            "wave_start_snapshots",
            "restored_start_visit_counts",
            "input_root_visit_counts",
            "search_workplan_sha256",
            "checkpoint_sha256",
            "cuda_visible_devices",
        )):
            manifest_lines.append({
                "line": idx,
                "text": line.strip()[:6000],
            })

    return {
        "path": str(path),
        "sha256": sha_file(path),
        "parser_variables": sorted(parser_vars),
        "add_arguments": add_arguments,
        "environment_reads": sorted(set(env_reads)),
        "restore_tree_calls": restore_calls,
        "authority_related_lines": manifest_lines,
    }

# Freeze source identity.
for path, expected, label in (
    (EXECUTOR, EXPECTED_EXECUTOR_SHA, "executor"),
    (SNAPSHOT_SOURCE, EXPECTED_SNAPSHOT_SHA, "snapshot"),
    (SEARCH, EXPECTED_SEARCH_SHA, "search"),
    (TEST_FILE, EXPECTED_TEST_SHA, "test"),
    (CANARY_WRAPPER, EXPECTED_CANARY_SHA, "canary wrapper"),
    (FORMAL_RUNNER, EXPECTED_FORMAL_SHA, "formal runner"),
    (MIGRATED_MANIFEST, EXPECTED_R20_MANIFEST_SHA, "R20 manifest"),
):
    if sha_file(path) != expected:
        raise RuntimeError(f"{label} SHA differs")

if os.environ.get("CUDA_VISIBLE_DEVICES", "") != "":
    raise RuntimeError("CUDA must be hidden for R21")

r20 = load(R20_REPORT)
manifest = load(MIGRATED_MANIFEST)

if r20.get("classification") != (
    "WAVE3_FRONTIER_BACKFILL_SNAPSHOTS_BUILT_AND_DOCUMENT_VALIDATED"
):
    raise RuntimeError("R20 classification differs")
if manifest.get("contract") != (
    "r46-r14-wave3-frontier-migrated-snapshot-manifest-v1"
):
    raise RuntimeError("R20 migrated manifest contract differs")
if int(manifest.get("source_wave_index", -1)) != 3:
    raise RuntimeError("migrated source wave differs")
if int(manifest.get("expected_next_wave_index", -1)) != 4:
    raise RuntimeError("migrated next wave differs")
if int(manifest.get("root_count", -1)) != 10:
    raise RuntimeError("migrated root count differs")
if int(manifest.get("provider_rejected_action_count", -1)) != 80:
    raise RuntimeError("migrated rejected action count differs")
if int(manifest.get("packing_frontier_exhausted_count", -1)) != 0:
    raise RuntimeError("migrated frontier exhaustion count differs")

for key in (
    "backfill_root_count_10",
    "backfill_rejected_action_count_80",
    "selected_node_frontier_exact_8_all_10",
    "packing_frontier_exhausted_false_all_10",
    "selected_node_identity_unchanged_all_10",
    "selected_node_nonfrontier_fields_unchanged_all_10",
    "nonselected_nodes_unchanged_all_10",
    "top_level_nonmigration_fields_unchanged_all_10",
    "static_geometry_binding_added_all_10",
    "current_snapshot_validator_accepts_all_10",
    "content_addressed_sha_exact_all_10",
    "source_wave3_snapshots_unchanged_all_10",
):
    if (r20.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"R20 prerequisite false: {key}")

# Current snapshot module validator.
import foldbindrl.mcts.packing_puct_tree_snapshot as snapshot_mod
validated_fn = getattr(snapshot_mod, "_validated_document", None)
if validated_fn is None:
    raise RuntimeError("current snapshot validator unavailable")

root_snapshots = manifest.get("root_snapshots")
if not isinstance(root_snapshots, dict) or len(root_snapshots) != 10:
    raise RuntimeError("migrated root snapshot inventory differs")

root_rows = {}
workplans = Counter()
checkpoints = Counter()
providers = Counter()
geometry_ids = Counter()
root_visit_counts = {}
selected_visit_counts = {}
selected_rejected_actions = {}
root_node_counts = {}
child_counts = {}

for root, meta in sorted(root_snapshots.items()):
    path = pathlib.Path(meta["path"]).resolve()
    if not path.is_file():
        raise RuntimeError(f"migrated snapshot missing: {root}")
    observed_sha = sha_file(path)
    if observed_sha != str(meta["sha256"]):
        raise RuntimeError(f"migrated snapshot SHA differs: {root}")
    if path.stem != observed_sha:
        raise RuntimeError(f"migrated snapshot content address differs: {root}")

    document = load(path)
    validated = validated_fn(document)
    if not isinstance(validated, dict):
        validated = dict(validated)

    if str(document.get("root_id")) != str(root):
        raise RuntimeError(f"migrated root id differs: {root}")
    if int(document.get("wave_index", -1)) != 3:
        raise RuntimeError(f"migrated wave index differs: {root}")
    if str(document.get("packing_runtime_mode")) != "ON_DEMAND":
        raise RuntimeError(f"migrated packing mode differs: {root}")
    if str(document.get("packing_provider_id")) != str(meta["packing_provider_id"]):
        raise RuntimeError(f"migrated provider binding differs: {root}")
    if str(document.get("static_geometry_fingerprint")) != str(
        meta["static_geometry_fingerprint"]
    ):
        raise RuntimeError(f"migrated geometry binding differs: {root}")

    nodes = nodes_by_id(document)
    root_node_id = str(document["root_node_id"])
    selected_node_id = str(meta["selected_node_id"])
    if root_node_id not in nodes or selected_node_id not in nodes:
        raise RuntimeError(f"root/selected node missing: {root}")

    root_node = nodes[root_node_id]
    selected = nodes[selected_node_id]
    rejected = selected.get("provider_rejected_actions")
    if not isinstance(rejected, list) or len(rejected) != 8:
        raise RuntimeError(f"selected rejected action count differs: {root}")
    if bool(selected.get("packing_frontier_exhausted", False)):
        raise RuntimeError(f"selected node unexpectedly exhausted: {root}")

    action_pairs = [
        [int(item[0]), str(item[1])]
        for item in rejected
    ]
    if len({(item[0], item[1]) for item in action_pairs}) != 8:
        raise RuntimeError(f"selected rejected actions are duplicated: {root}")

    workplans[str(document["search_workplan_sha256"])] += 1
    checkpoints[str(document["checkpoint_sha256"])] += 1
    providers[str(document["packing_provider_id"])] += 1
    geometry_ids[str(document["static_geometry_fingerprint"])] += 1

    root_visit_counts[root] = int(root_node["visits"])
    selected_visit_counts[root] = int(selected["visits"])
    selected_rejected_actions[root] = action_pairs
    root_node_counts[root] = int(document["node_count"])
    child_counts[root] = len(root_node.get("child_action_keys", []))

    root_rows[root] = {
        "root_id": root,
        "path": str(path),
        "sha256": observed_sha,
        "snapshot_fingerprint": str(document["snapshot_fingerprint"]),
        "wave_index": int(document["wave_index"]),
        "search_workplan_sha256": str(document["search_workplan_sha256"]),
        "checkpoint_sha256": str(document["checkpoint_sha256"]),
        "packing_provider_id": str(document["packing_provider_id"]),
        "static_geometry_fingerprint": str(
            document["static_geometry_fingerprint"]
        ),
        "root_node_id": root_node_id,
        "root_visits": int(root_node["visits"]),
        "selected_node_id": selected_node_id,
        "selected_node_visits": int(selected["visits"]),
        "selected_remaining_budget": int(selected["remaining_budget"]),
        "provider_rejected_actions": action_pairs,
        "provider_rejected_action_count": 8,
        "packing_frontier_exhausted": False,
        "node_count": int(document["node_count"]),
        "root_child_count": len(root_node.get("child_action_keys", [])),
    }

# The restored continuation authority is snapshot-local, not inferred from old
# committed backup counters. Record exact start visits from migrated snapshots.
if len(root_visit_counts) != 10:
    raise RuntimeError("root start visit count inventory differs")

canary_flags = runner_flags(CANARY_WRAPPER)
formal_flags = runner_flags(FORMAL_RUNNER)
required_authority = tuple(canary_flags)
if not all(canary_flags.values()):
    missing = [key for key, value in canary_flags.items() if not value]
    raise RuntimeError(f"canary authority features missing: {missing}")
formal_missing = [
    key for key, value in canary_flags.items()
    if value is True and formal_flags.get(key) is not True
]
if len(formal_missing) != 6:
    raise RuntimeError(
        f"formal missing authority feature count differs: {formal_missing}"
    )

canary_contract = argparse_contract(CANARY_WRAPPER)

# Static contract that current source contains the non-repeating state and uses
# it before bounded truncation.
executor_source, _ = parse_source(EXECUTOR)
search_source, _ = parse_source(SEARCH)
snapshot_source, _ = parse_source(SNAPSHOT_SOURCE)

if "provider_rejected_actions" not in executor_source:
    raise RuntimeError("executor frontier state missing")
if executor_source.index("provider_rejected_actions") > executor_source.index(
    "candidates = candidates[:proposal_limit]"
):
    raise RuntimeError("executor rejected-action filtering occurs too late")
if "packing_frontier_exhausted" not in search_source:
    raise RuntimeError("search exhaustion retry gate missing")
if "static_geometry_fingerprint" not in snapshot_source:
    raise RuntimeError("snapshot geometry binding missing")

# Freeze a no-execution wave4 canary plan. The eventual R22 execution wrapper
# must consume this exact plan fingerprint and may run only once.
plan_core = {
    "contract": "r46-r14-wave4-nonrepeating-frontier-canary-plan-v1",
    "execution_status": "FROZEN_NOT_EXECUTED",
    "target_physical_gpu_index": PHYSICAL_GPU_INDEX,
    "expected_gpu_uuid": EXPECTED_GPU_UUID,
    "source_wave_index": 3,
    "expected_output_wave_index": 4,
    "simulations_per_root": 1,
    "root_count": 10,
    "source_migrated_manifest_path": str(MIGRATED_MANIFEST),
    "source_migrated_manifest_sha256": sha_file(MIGRATED_MANIFEST),
    "production_source_sha256": {
        "packing_puct_executor.py": sha_file(EXECUTOR),
        "packing_puct_tree_snapshot.py": sha_file(SNAPSHOT_SOURCE),
        "resumable_search_wave.py": sha_file(SEARCH),
        "test_nonrepeating_packing_frontier_contract.py": sha_file(TEST_FILE),
    },
    "canary_wrapper": {
        "path": str(CANARY_WRAPPER),
        "sha256": sha_file(CANARY_WRAPPER),
        "authority_features": canary_flags,
    },
    "formal_runner": {
        "path": str(FORMAL_RUNNER),
        "sha256": sha_file(FORMAL_RUNNER),
        "authority_features": formal_flags,
        "missing_canary_authority_features": formal_missing,
        "must_not_be_modified_or_executed": True,
    },
    "root_snapshots": root_rows,
    "frozen_input_root_visit_counts": root_visit_counts,
    "frozen_selected_node_visit_counts": selected_visit_counts,
    "invariants": {
        "input_wave_index_exact_3_all_roots": True,
        "expected_output_wave_index_exact_4": True,
        "input_rejected_action_count_exact_8_all_roots": True,
        "input_frontier_exhausted_false_all_roots": True,
        "old_rejected_actions_must_not_be_provider_evaluated_again": True,
        "if_same_selected_node_is_reexpanded_new_provider_actions_must_be_disjoint_from_old_8": True,
        "root_visit_delta_expected_exact_1_all_roots": True,
        "terminal_candidate_ledger_must_not_lose_entries": True,
        "native_terminal_backup_count_must_not_decrease": True,
        "applied_terminal_event_ids_must_be_preserved": True,
        "source_migrated_snapshots_must_remain_immutable": True,
        "checkpoint_reward_loss_promotion_contracts_must_remain_unchanged": True,
    },
}
plan = {
    **plan_core,
    "plan_fingerprint": fingerprint(plan_core),
}
PLAN.write_text(
    json.dumps(plan, indent=2, sort_keys=True),
    encoding="utf-8",
)

# Freeze an execution identity distinct from a shell command fingerprint. R22
# must derive its exactly-once command fingerprint from this immutable identity.
execution_identity_core = {
    "contract": "r46-r14-wave4-nonrepeating-frontier-execution-identity-v1",
    "plan_fingerprint": plan["plan_fingerprint"],
    "canary_wrapper_sha256": sha_file(CANARY_WRAPPER),
    "target_physical_gpu_index": PHYSICAL_GPU_INDEX,
    "expected_gpu_uuid": EXPECTED_GPU_UUID,
    "simulations_per_root": 1,
    "expected_output_wave_index": 4,
}
execution_identity_fingerprint = fingerprint(execution_identity_core)

classification = (
    "MIGRATED_WAVE3_SNAPSHOTS_VALIDATED_WAVE4_NONREPEATING_FRONTIER_"
    "CANARY_PLAN_FROZEN"
)

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r21-wave4-canary-audit-v1",
    "audit_mode": (
        "READ_ONLY_MIGRATED_SNAPSHOT_VALIDATE_AUTHORITY_AND_CANARY_PLAN_FREEZE"
    ),
    "classification": classification,
    "next_action": (
        "R46_R14_R4_R3_R3_R6_R22_BUILD_EXACTLY_ONCE_GPU3_WAVE4_"
        "FRONTIER_CANARY_EXECUTOR_FROM_FROZEN_PLAN"
    ),
    "checks": {
        "r20_manifest_sha_exact": True,
        "production_source_sha_exact": True,
        "test_sha_exact": True,
        "canary_wrapper_sha_exact": True,
        "formal_runner_sha_exact": True,
        "migrated_snapshot_count_10": len(root_rows) == 10,
        "migrated_snapshot_validator_pass_all_10": True,
        "migrated_snapshot_content_address_exact_all_10": all(
            pathlib.Path(row["path"]).stem == row["sha256"]
            for row in root_rows.values()
        ),
        "input_wave_index_3_all_10": all(
            row["wave_index"] == 3 for row in root_rows.values()
        ),
        "selected_rejected_action_count_8_all_10": all(
            row["provider_rejected_action_count"] == 8
            for row in root_rows.values()
        ),
        "selected_frontier_exhausted_false_all_10": all(
            row["packing_frontier_exhausted"] is False
            for row in root_rows.values()
        ),
        "snapshot_geometry_binding_present_all_10": all(
            row["static_geometry_fingerprint"]
            for row in root_rows.values()
        ),
        "snapshot_provider_binding_present_all_10": all(
            row["packing_provider_id"] for row in root_rows.values()
        ),
        "snapshot_start_visit_authority_frozen_all_10":
            len(root_visit_counts) == 10,
        "canary_has_all_six_authority_features":
            all(canary_flags.values()),
        "formal_runner_missing_all_six_canary_authority_features":
            len(formal_missing) == 6,
        "executor_rejected_action_filter_before_topk": True,
        "search_frontier_exhaustion_gate_present": True,
        "snapshot_geometry_binding_source_present": True,
        "wave4_plan_frozen": PLAN.is_file(),
        "wave4_plan_fingerprint_valid":
            plan["plan_fingerprint"] == fingerprint(plan_core),
        "gpu_hidden": os.environ.get("CUDA_VISIBLE_DEVICES", "") == "",
        "gpu_not_executed": True,
        "search_not_executed": True,
    },
    "root_snapshots": root_rows,
    "unique_workplans": dict(workplans),
    "unique_checkpoints": dict(checkpoints),
    "unique_providers": dict(providers),
    "unique_geometry_fingerprints": dict(geometry_ids),
    "frozen_input_root_visit_counts": root_visit_counts,
    "frozen_selected_node_visit_counts": selected_visit_counts,
    "root_node_counts": root_node_counts,
    "root_child_counts": child_counts,
    "canary_wrapper_contract": canary_contract,
    "canary_authority_features": canary_flags,
    "formal_authority_features": formal_flags,
    "formal_missing_canary_authority_features": formal_missing,
    "canary_plan": {
        "path": str(PLAN),
        "sha256": sha_file(PLAN),
        "plan_fingerprint": plan["plan_fingerprint"],
        "execution_identity_fingerprint": execution_identity_fingerprint,
    },
    "source_modified": False,
    "formal_runner_modified": False,
    "production_cache_modified": False,
    "gpu_used": False,
    "search_executed": False,
    "replay_modified": False,
    "training_started": False,
}
print(json.dumps(report, indent=2, sort_keys=True))
PY_AUDIT
then
  fail 30 "R21_AUDIT_OR_PLAN_FREEZE_FAILED"
fi

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY_SUMMARY'
import json
import sys

d = json.load(open(sys.argv[1]))

print("CLASSIFICATION=" + d["classification"])
print("NEXT_ACTION=" + d["next_action"])

for key, value in sorted(d["checks"].items()):
    print("CHECK %s=%s" % (key, str(bool(value)).lower()))

print("CANARY_PLAN=" + d["canary_plan"]["path"])
print("CANARY_PLAN_SHA256=" + d["canary_plan"]["sha256"])
print("CANARY_PLAN_FINGERPRINT=" + d["canary_plan"]["plan_fingerprint"])
print(
    "CANARY_EXECUTION_IDENTITY_FINGERPRINT="
    + d["canary_plan"]["execution_identity_fingerprint"]
)
print(
    "FORMAL_MISSING_CANARY_AUTHORITY_FEATURES="
    + json.dumps(d["formal_missing_canary_authority_features"])
)
print("UNIQUE_WORKPLANS=" + json.dumps(d["unique_workplans"], sort_keys=True))
print("UNIQUE_CHECKPOINTS=" + json.dumps(d["unique_checkpoints"], sort_keys=True))
print("UNIQUE_PROVIDERS=" + json.dumps(d["unique_providers"], sort_keys=True))
print(
    "FROZEN_INPUT_ROOT_VISITS="
    + json.dumps(d["frozen_input_root_visit_counts"], sort_keys=True)
)
print(
    "FROZEN_SELECTED_NODE_VISITS="
    + json.dumps(d["frozen_selected_node_visit_counts"], sort_keys=True)
)

for root, row in sorted(d["root_snapshots"].items()):
    print(
        "CANARY_ROOT "
        f"root_id={root} "
        f"wave={row['wave_index']} "
        f"root_visits={row['root_visits']} "
        f"selected_node_id={row['selected_node_id']} "
        f"selected_visits={row['selected_node_visits']} "
        f"remaining_budget={row['selected_remaining_budget']} "
        f"rejected_actions={row['provider_rejected_action_count']} "
        f"frontier_exhausted={str(bool(row['packing_frontier_exhausted'])).lower()} "
        f"workplan={row['search_workplan_sha256']} "
        f"checkpoint={row['checkpoint_sha256']} "
        f"provider={row['packing_provider_id']} "
        f"geometry={row['static_geometry_fingerprint']} "
        f"snapshot_sha={row['sha256']} "
        f"path={row['path']}"
    )

contract = d["canary_wrapper_contract"]
print(
    "CANARY_WRAPPER_ARG_COUNT="
    + str(len(contract["add_arguments"]))
)
for row in contract["add_arguments"]:
    print(
        "CANARY_ARG "
        f"line={row['line']} names={json.dumps(row['names'])} "
        f"kwargs={json.dumps(row['kwargs'], sort_keys=True, default=str)}"
    )
print(
    "CANARY_ENV_READS="
    + json.dumps(contract["environment_reads"])
)
print(
    "CANARY_RESTORE_CALL_COUNT="
    + str(len(contract["restore_tree_calls"]))
)
for row in contract["restore_tree_calls"]:
    print(
        "CANARY_RESTORE_CALL "
        f"line={row['line']} "
        f"keywords={json.dumps(row['keywords'])} "
        f"text={row['text'].replace(chr(10), ' ')[:10000]}"
    )
for row in contract["authority_related_lines"]:
    print(
        "CANARY_AUTHORITY_SOURCE "
        f"line={row['line']} text={row['text']}"
    )
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R21_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_MIGRATED_SNAPSHOT_VALIDATE_AUTHORITY_AND_CANARY_PLAN_FREEZE"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |CANARY_PLAN|CANARY_PLAN_SHA256|CANARY_PLAN_FINGERPRINT|CANARY_EXECUTION_IDENTITY_FINGERPRINT|FORMAL_MISSING_CANARY_AUTHORITY_FEATURES|UNIQUE_WORKPLANS|UNIQUE_CHECKPOINTS|UNIQUE_PROVIDERS|FROZEN_INPUT_ROOT_VISITS|FROZEN_SELECTED_NODE_VISITS|CANARY_ROOT |CANARY_WRAPPER_ARG_COUNT|CANARY_ARG |CANARY_ENV_READS|CANARY_RESTORE_CALL_COUNT|CANARY_RESTORE_CALL |CANARY_AUTHORITY_SOURCE )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
