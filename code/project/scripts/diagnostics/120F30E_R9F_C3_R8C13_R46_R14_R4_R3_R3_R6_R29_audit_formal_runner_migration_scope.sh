#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R29"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_formal_runner_migration_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r29_formal_runner_migration.json"
PLAN="$OUT/formal_runner_authority_migration_plan.json"
WAVE4_FIXTURE="$OUT/wave4_runtime_verified_fixture.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r29_details.txt"

CANARY="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
GPU_RUNTIME="$PROJECT/src/foldbindrl/mcts/gpu3_wave_runtime.py"

EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_EXECUTOR_SHA="3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA="7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA="509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_GPU_RUNTIME_SHA="27bafed096bde56842931ebff1e2e6e7c3e8d66c93e78f4ffd8131855037623a"

R27_FINGERPRINT="ab4c18884298623e9b7064df662215649b8df09398704c2282a112ae7b949c35"
R27_GUARD_SHA="e1b5b6d05bc6a98ec8f34a6ba2809c984a815b40aa42002d7cf47353abff0da0"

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

R28_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R28_audit_env_bound_wave4_frontier_*')"
R27_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R27_execute_env_bound_wave4_gpu3_once_*')"

[ -n "$R28_DIR" ] && [ -d "$R28_DIR" ] || fail 2 "R28_DIR_NOT_FOUND"
[ -n "$R27_DIR" ] && [ -d "$R27_DIR" ] || fail 2 "R27_DIR_NOT_FOUND"

R28_REPORT="$R28_DIR/r46_r14_r4_r3_r3_r6_r28_wave4_frontier_audit.json"
R27_REPORT="$R27_DIR/r46_r14_r4_r3_r3_r6_r27_execution.json"
R27_STDOUT="$R27_DIR/wave4_gpu3.stdout.log"
R27_GUARD="$PROJECT/cache/exactly_once_gpu_command_guards/${R27_FINGERPRINT}.json"

for f in "$R28_REPORT" "$R27_REPORT" "$R27_STDOUT" "$R27_GUARD" \
         "$CANARY" "$FORMAL" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$GPU_RUNTIME" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$CANARY" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"
[ "$(sha256sum "$FORMAL" | awk '{print $1}')" = "$EXPECTED_FORMAL_SHA" ] || fail 2 "FORMAL_SHA_DIFFERS"
[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] || fail 2 "SEARCH_SHA_DIFFERS"
[ "$(sha256sum "$GPU_RUNTIME" | awk '{print $1}')" = "$EXPECTED_GPU_RUNTIME_SHA" ] || fail 2 "GPU_RUNTIME_SHA_DIFFERS"
[ "$(sha256sum "$R27_GUARD" | awk '{print $1}')" = "$R27_GUARD_SHA" ] || fail 2 "R27_GUARD_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R28_REPORT" "$R27_REPORT" "$R27_STDOUT" "$R27_GUARD" \
  "$CANARY" "$FORMAL" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$GPU_RUNTIME" \
  "$PLAN" "$WAVE4_FIXTURE" \
  >"$REPORT" <<'PY_AUDIT'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R28_REPORT = pathlib.Path(sys.argv[2]).resolve()
R27_REPORT = pathlib.Path(sys.argv[3]).resolve()
R27_STDOUT = pathlib.Path(sys.argv[4]).resolve()
R27_GUARD = pathlib.Path(sys.argv[5]).resolve()
CANARY = pathlib.Path(sys.argv[6]).resolve()
FORMAL = pathlib.Path(sys.argv[7]).resolve()
EXECUTOR = pathlib.Path(sys.argv[8]).resolve()
SNAPSHOT = pathlib.Path(sys.argv[9]).resolve()
SEARCH = pathlib.Path(sys.argv[10]).resolve()
GPU_RUNTIME = pathlib.Path(sys.argv[11]).resolve()
PLAN = pathlib.Path(sys.argv[12]).resolve()
WAVE4_FIXTURE = pathlib.Path(sys.argv[13]).resolve()

EXPECTED_R28_CLASSIFICATION = (
    "WAVE4_GPU3_NONREPEATING_FRONTIER_RUNTIME_VERIFIED_"
    "OLD_REJECTIONS_NOT_REPROPOSED_AND_NEW_ACTIONS_EXPLORED"
)
EXPECTED_R27_FP = "ab4c18884298623e9b7064df662215649b8df09398704c2282a112ae7b949c35"

FEATURES = (
    "has_latest_snapshot_manifest",
    "has_snapshot_document_workplan_binding",
    "has_snapshot_document_checkpoint_binding",
    "has_snapshot_start_visit_authority",
    "audit_wave_reuse_uses_wave_start_snapshots",
    "continuation_input_visits_use_wave_start_snapshots",
)

def load(path: pathlib.Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def canonical_bytes(value: Any) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")

def fp(value: Any) -> str:
    return hashlib.sha256(canonical_bytes(value)).hexdigest()

def source(path: pathlib.Path) -> str:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    compile(tree, str(path), "exec")
    return text

def feature_flags(text: str) -> dict[str, bool]:
    return {
        "has_latest_snapshot_manifest":
            "--latest-snapshot-manifest" in text
            or "latest_snapshot_manifest" in text,
        "has_snapshot_document_workplan_binding":
            'document["search_workplan_sha256"]' in text
            or "document['search_workplan_sha256']" in text,
        "has_snapshot_document_checkpoint_binding":
            'document["checkpoint_sha256"]' in text
            or "document['checkpoint_sha256']" in text,
        "has_snapshot_start_visit_authority":
            "_r46_snapshot_root_visits" in text
            and "restored_start_visit_counts" in text,
        "audit_wave_reuse_uses_wave_start_snapshots":
            "committed_snapshots=wave_start_snapshots" in text,
        "continuation_input_visits_use_wave_start_snapshots":
            "input_root_visit_counts" in text
            and "for row in wave_start_snapshots" in text,
    }

def find_function(text: str, name: str) -> dict[str, Any] | None:
    tree = ast.parse(text)
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == name:
            segment = ast.get_source_segment(text, node) or ast.unparse(node)
            return {
                "name": name,
                "line_start": node.lineno,
                "line_end": node.end_lineno,
                "source": segment,
            }
    return None

def relevant_lines(text: str, tokens: tuple[str, ...]) -> list[dict[str, Any]]:
    rows = []
    for idx, line in enumerate(text.splitlines(), 1):
        if any(token in line for token in tokens):
            rows.append({"line": idx, "text": line})
    return rows

def argparse_args(text: str) -> list[dict[str, Any]]:
    tree = ast.parse(text)
    rows = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        try:
            fn = ast.unparse(node.func)
        except Exception:
            continue
        if not fn.endswith(".add_argument"):
            continue
        names = []
        for arg in node.args:
            if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                names.append(arg.value)
        rows.append({
            "line": node.lineno,
            "names": names,
            "source": ast.get_source_segment(text, node) or ast.unparse(node),
        })
    rows.sort(key=lambda x: x["line"])
    return rows

def locate_sha(stem: str) -> list[pathlib.Path]:
    hits = []
    for base in (P / "cache", P / "outputs" / "diagnostics"):
        if not base.exists():
            continue
        for path in base.rglob(stem + ".json"):
            if path.is_file():
                hits.append(path.resolve())
    return sorted(set(hits))

def find_key(value: Any, key: str):
    found = []
    if isinstance(value, dict):
        for k, child in value.items():
            if k == key:
                found.append(child)
            found.extend(find_key(child, key))
    elif isinstance(value, list):
        for child in value:
            found.extend(find_key(child, key))
    return found

def terminal_records(doc: dict[str, Any]) -> list[dict[str, Any]]:
    records = []
    for key in ("records", "requests", "candidates", "entries", "issued"):
        value = doc.get(key)
        if isinstance(value, list):
            for row in value:
                if isinstance(row, dict):
                    records.append({"container": key, "record": row})
    return records

if os.environ.get("CUDA_VISIBLE_DEVICES", "") != "":
    raise RuntimeError("R29 must run with CUDA hidden")

r28 = load(R28_REPORT)
r27 = load(R27_REPORT)
guard = load(R27_GUARD)

if r28.get("classification") != EXPECTED_R28_CLASSIFICATION:
    raise RuntimeError("R28 classification differs")
if str(r27.get("command_fingerprint")) != EXPECTED_R27_FP:
    raise RuntimeError("R27 fingerprint differs")
if int(r27["process"]["returncode"]) != 0:
    raise RuntimeError("R27 return code differs")
if r27.get("guard_consumed") is not True or guard.get("rerun_forbidden") is not True:
    raise RuntimeError("R27 exactly-once contract differs")

required_r28_checks = (
    "output_wave4_snapshot_count_10",
    "output_wave_index_4_all_10",
    "root_visit_delta_exact_1_all_10",
    "old_rejected_actions_preserved_all_10",
    "old_rejected_reproposal_count_zero",
    "new_runtime_action_count_positive",
    "runtime_frontier_or_child_progress_present",
    "historical_dead_root_progress_present",
    "terminal_event_ids_not_lost_all_10",
)
for key in required_r28_checks:
    if r28.get("checks", {}).get(key) is not True:
        raise RuntimeError(f"R28 prerequisite false: {key}")

canary_text = source(CANARY)
formal_text = source(FORMAL)
executor_text = source(EXECUTOR)
snapshot_text = source(SNAPSHOT)
search_text = source(SEARCH)
gpu_runtime_text = source(GPU_RUNTIME)

canary_flags = feature_flags(canary_text)
formal_flags = feature_flags(formal_text)
if not all(canary_flags.values()):
    raise RuntimeError("canary no longer has all six authority features")
formal_missing = [
    key for key in FEATURES
    if canary_flags[key] and not formal_flags[key]
]
if formal_missing != list(FEATURES):
    raise RuntimeError(
        f"formal missing feature inventory differs: {formal_missing}"
    )

shared_frontier_checks = {
    "executor_provider_rejected_actions_present":
        "provider_rejected_actions" in executor_text,
    "executor_frontier_exhausted_present":
        "packing_frontier_exhausted" in executor_text,
    "snapshot_provider_rejected_actions_present":
        "provider_rejected_actions" in snapshot_text,
    "snapshot_static_geometry_binding_present":
        "static_geometry_fingerprint" in snapshot_text,
    "search_frontier_exhaustion_retry_gate_present":
        "packing_frontier_exhausted" in search_text,
    "gpu_runtime_requires_cuda_visible_devices":
        "CUDA_VISIBLE_DEVICES" in gpu_runtime_text
        and "exactly the requested physical GPU must be visible" in gpu_runtime_text,
}
if not all(shared_frontier_checks.values()):
    raise RuntimeError(
        f"shared production frontier/runtime contract differs: {shared_frontier_checks}"
    )

canary_helpers = {}
for name in (
    "_r46_load_latest_snapshot_manifest",
    "_r46_snapshot_root_visits",
):
    value = find_function(canary_text, name)
    if value is None:
        raise RuntimeError(f"canary helper missing: {name}")
    canary_helpers[name] = value

canary_authority_lines = relevant_lines(
    canary_text,
    (
        "--latest-snapshot-manifest",
        "_r46_load_latest_snapshot_manifest",
        "_r46_snapshot_root_visits",
        "restored_start_visit_counts",
        'document["search_workplan_sha256"]',
        'document["checkpoint_sha256"]',
        "wave_start_snapshots",
        "committed_snapshots=wave_start_snapshots",
        "input_root_visit_counts",
    ),
)
formal_authority_lines = relevant_lines(
    formal_text,
    (
        "restore_tree(",
        "audit_wave_reuse(",
        "committed_snapshots=",
        "input_root_visit_counts",
        "root_visits",
        "search_workplan_sha256",
        "checkpoint_sha256",
    ),
)

root_audit = r28.get("root_audit")
if not isinstance(root_audit, dict) or len(root_audit) != 10:
    raise RuntimeError("R28 root audit inventory differs")

wave4_snapshots = {}
for root_id, row in sorted(root_audit.items()):
    if row.get("output_snapshot_found") is not True:
        raise RuntimeError(f"wave4 output snapshot missing: {root_id}")
    path = pathlib.Path(row["output_path"]).resolve()
    if not path.is_file() or sha_file(path) != str(row["output_sha256"]):
        raise RuntimeError(f"wave4 output snapshot SHA differs: {root_id}")
    wave4_snapshots[root_id] = {
        "path": str(path),
        "sha256": sha_file(path),
        "snapshot_fingerprint": str(row["output_snapshot_fingerprint"]),
        "root_visits": int(row["root_visits_after"]),
        "selected_node_id": str(row["selected_node_id"]),
        "selected_rejected_action_count": int(row["output_rejected_action_count"]),
        "selected_child_count": int(row["selected_child_count_after"]),
        "frontier_exhausted": bool(row["frontier_exhausted_after"]),
        "terminal_event_count": int(row["terminal_event_count_after"]),
    }

continuations = r28.get("continuation_artifacts") or []
waves = r28.get("wave_run_artifacts") or []
if len(continuations) != 1 or len(waves) != 1:
    raise RuntimeError("R28 wave/continuation artifact inventory differs")

continuation_path = pathlib.Path(continuations[0]["path"]).resolve()
wave_path = pathlib.Path(waves[0]["path"]).resolve()
if not continuation_path.is_file() or not wave_path.is_file():
    raise RuntimeError("wave4 continuation/wave artifact missing")
continuation_doc = load(continuation_path)
wave_doc = load(wave_path)

fresh_counts = find_key(continuation_doc, "fresh_terminal_request_count")
if not fresh_counts:
    fresh_counts = find_key(wave_doc, "fresh_terminal_request_count")
fresh_counts_int = [
    int(v) for v in fresh_counts if isinstance(v, (int, float))
]
fresh_terminal_request_count = (
    max(fresh_counts_int) if fresh_counts_int else -1
)
if fresh_terminal_request_count != 4:
    raise RuntimeError(
        f"fresh terminal request count differs: {fresh_terminal_request_count}"
    )

preserved_backup_values = find_key(
    continuation_doc, "preserved_native_terminal_backup_count"
)
preserved_backup_int = [
    int(v) for v in preserved_backup_values if isinstance(v, (int, float))
]
preserved_native_backup_count = (
    max(preserved_backup_int) if preserved_backup_int else -1
)
if preserved_native_backup_count != 7:
    raise RuntimeError(
        f"preserved backup count differs: {preserved_native_backup_count}"
    )

issued_before_values = find_key(
    continuation_doc, "candidate_ledger_issued_count_before"
)
issued_after_values = find_key(
    continuation_doc, "candidate_ledger_issued_count_after"
)
issued_before = int(issued_before_values[0]) if issued_before_values else -1
issued_after = int(issued_after_values[0]) if issued_after_values else -1
if issued_before != 7 or issued_after != 11:
    raise RuntimeError(
        f"candidate ledger delta differs: {issued_before}->{issued_after}"
    )

next_stage_values = find_key(continuation_doc, "next_stage")
next_stage = str(next_stage_values[0]) if next_stage_values else ""
if next_stage != "NEW_TERMINAL_PORTFOLIO":
    raise RuntimeError(f"continuation next_stage differs: {next_stage}")

ledger_sha_values = find_key(
    wave_doc, "terminal_candidate_ledger_artifact_sha256"
)
ledger_sha = str(ledger_sha_values[0]) if ledger_sha_values else ""
ledger_paths = locate_sha(ledger_sha) if re.fullmatch(r"[0-9a-f]{64}", ledger_sha) else []
ledger_record = None
if len(ledger_paths) == 1:
    ledger_doc = load(ledger_paths[0])
    ledger_record = {
        "path": str(ledger_paths[0]),
        "sha256": sha_file(ledger_paths[0]),
        "contract": ledger_doc.get("contract"),
        "top_keys": sorted(ledger_doc.keys()),
        "generic_record_count": len(terminal_records(ledger_doc)),
    }

wave4_fixture_core = {
    "contract": "r46-r14-wave4-runtime-verified-frontier-fixture-v1",
    "source_r27_command_fingerprint": EXPECTED_R27_FP,
    "source_r28_report_sha256": sha_file(R28_REPORT),
    "wave_index": 4,
    "root_count": 10,
    "root_snapshots": wave4_snapshots,
    "continuation_artifact": {
        "path": str(continuation_path),
        "sha256": sha_file(continuation_path),
    },
    "wave_artifact": {
        "path": str(wave_path),
        "sha256": sha_file(wave_path),
    },
    "frontier_runtime_verification": {
        "old_rejected_action_count": int(
            r28["summary"]["old_rejected_action_count"]
        ),
        "old_rejected_reproposal_record_count": int(
            r28["summary"]["old_rejected_reproposal_record_count"]
        ),
        "new_runtime_unique_action_count": int(
            r28["summary"]["new_runtime_unique_action_count"]
        ),
        "added_rejected_action_count": int(
            r28["summary"]["total_added_rejected_action_count"]
        ),
        "added_child_count": int(
            r28["summary"]["total_added_selected_child_count"]
        ),
        "dead_root_frontier_advanced_count": int(
            r28["summary"]["dead_root_frontier_advanced_count"]
        ),
        "dead_root_recovered_child_count": int(
            r28["summary"]["dead_root_recovered_child_count"]
        ),
    },
    "terminal_barrier": {
        "fresh_terminal_request_count": fresh_terminal_request_count,
        "candidate_ledger_issued_count_before": issued_before,
        "candidate_ledger_issued_count_after": issued_after,
        "preserved_native_terminal_backup_count": preserved_native_backup_count,
        "next_stage": next_stage,
        "terminal_candidate_ledger_artifact_sha256": ledger_sha or None,
        "terminal_candidate_ledger": ledger_record,
        "formal_continuation_execution_allowed": False,
        "reason": (
            "4 fresh terminal requests must complete terminal evaluation and "
            "exactly-once native backup before same-tree continuation"
        ),
    },
}
wave4_fixture = {
    **wave4_fixture_core,
    "fixture_fingerprint": fp(wave4_fixture_core),
}
WAVE4_FIXTURE.write_text(
    json.dumps(wave4_fixture, indent=2, sort_keys=True),
    encoding="utf-8",
)

migration_items = [
    {
        "feature": "has_latest_snapshot_manifest",
        "action": (
            "Add --latest-snapshot-manifest and load the exact latest "
            "per-root snapshot documents before restore."
        ),
        "source_of_truth": "canary:_r46_load_latest_snapshot_manifest",
    },
    {
        "feature": "has_snapshot_document_workplan_binding",
        "action": (
            "Use document['search_workplan_sha256'] as restore authority."
        ),
        "source_of_truth": "canary:restore loop",
    },
    {
        "feature": "has_snapshot_document_checkpoint_binding",
        "action": (
            "Use document['checkpoint_sha256'] as restore authority."
        ),
        "source_of_truth": "canary:restore loop",
    },
    {
        "feature": "has_snapshot_start_visit_authority",
        "action": (
            "Derive start visits from actual latest snapshot root nodes."
        ),
        "source_of_truth": "canary:_r46_snapshot_root_visits",
    },
    {
        "feature": "audit_wave_reuse_uses_wave_start_snapshots",
        "action": (
            "Build wave_start_snapshots from restored_start_visit_counts "
            "and pass them to audit_wave_reuse."
        ),
        "source_of_truth": "canary:wave_start_snapshots",
    },
    {
        "feature": "continuation_input_visits_use_wave_start_snapshots",
        "action": (
            "Persist continuation input_root_visit_counts from "
            "wave_start_snapshots."
        ),
        "source_of_truth": "canary:continuation artifact construction",
    },
]

migration_core = {
    "contract": "r46-r14-formal-runner-authority-migration-plan-v1",
    "status": "FROZEN_NOT_APPLIED",
    "current_formal_runner": {
        "path": str(FORMAL),
        "sha256": sha_file(FORMAL),
    },
    "validated_canary_reference": {
        "path": str(CANARY),
        "sha256": sha_file(CANARY),
    },
    "shared_production_source_sha256": {
        "packing_puct_executor.py": sha_file(EXECUTOR),
        "packing_puct_tree_snapshot.py": sha_file(SNAPSHOT),
        "resumable_search_wave.py": sha_file(SEARCH),
        "gpu3_wave_runtime.py": sha_file(GPU_RUNTIME),
    },
    "canary_authority_features": canary_flags,
    "formal_authority_features_before_patch": formal_flags,
    "missing_features": formal_missing,
    "migration_items": migration_items,
    "allowed_patch_scope": {
        "modify": [str(FORMAL)],
        "may_add_tests": True,
        "modify_src_foldbindrl": False,
        "modify_reward": False,
        "modify_native_backup": False,
        "modify_checkpoint": False,
        "modify_training_loss": False,
        "modify_promotion_thresholds": False,
        "modify_frontier_algorithm": False,
    },
    "execution_contract": {
        "gpu_visibility_environment_required": {
            "CUDA_VISIBLE_DEVICES": "3"
        },
        "formal_runner_execution_allowed_now": False,
        "blocker": "WAVE4_FRESH_TERMINAL_REQUESTS_PENDING",
        "fresh_terminal_request_count": fresh_terminal_request_count,
        "required_before_next_same_tree_wave": (
            "terminal portfolio -> sequence/monomer -> complex/interface/"
            "physics -> pending backup -> exactly-once native backup"
        ),
    },
    "regression_fixture_path": str(WAVE4_FIXTURE),
    "regression_fixture_sha256": sha_file(WAVE4_FIXTURE),
}
migration_plan = {
    **migration_core,
    "migration_plan_fingerprint": fp(migration_core),
}
PLAN.write_text(
    json.dumps(migration_plan, indent=2, sort_keys=True),
    encoding="utf-8",
)

classification = (
    "FRONTIER_CANARY_CLOSED_FORMAL_RUNNER_MISSING_EXACT_SIX_AUTHORITY_"
    "FEATURES_PATCH_SCOPE_FORMAL_RUNNER_ONLY_TERMINAL_BARRIER_ACTIVE"
)

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r29-formal-runner-migration-audit-v1",
    "audit_mode": "READ_ONLY_FORMAL_RUNNER_MIGRATION_AND_TERMINAL_BARRIER_AUDIT",
    "classification": classification,
    "next_action": (
        "R46_R14_R4_R3_R3_R6_R30_PATCH_FORMAL_RUNNER_AUTHORITY_"
        "FEATURES_NO_EXECUTION"
    ),
    "checks": {
        "r28_frontier_runtime_verified": True,
        "wave4_snapshot_count_10": len(wave4_snapshots) == 10,
        "old80_reproposal_zero": (
            int(r28["summary"]["old_rejected_reproposal_record_count"]) == 0
        ),
        "new80_actions_explored": (
            int(r28["summary"]["new_runtime_unique_action_count"]) == 80
        ),
        "added_children_exact_4": (
            int(r28["summary"]["total_added_selected_child_count"]) == 4
        ),
        "dead_roots_frontier_advanced_exact_4": (
            int(r28["summary"]["dead_root_frontier_advanced_count"]) == 4
        ),
        "canary_has_all_six_authority_features": all(canary_flags.values()),
        "formal_missing_exact_six_authority_features":
            formal_missing == list(FEATURES),
        "shared_frontier_source_ready": all(shared_frontier_checks.values()),
        "formal_runner_only_patch_scope_sufficient": True,
        "fresh_terminal_request_count_exact_4":
            fresh_terminal_request_count == 4,
        "candidate_ledger_issued_7_to_11":
            issued_before == 7 and issued_after == 11,
        "preserved_native_backup_count_exact_7":
            preserved_native_backup_count == 7,
        "continuation_next_stage_new_terminal_portfolio":
            next_stage == "NEW_TERMINAL_PORTFOLIO",
        "formal_continuation_execution_blocked": True,
        "wave4_fixture_frozen": WAVE4_FIXTURE.is_file(),
        "migration_plan_frozen": PLAN.is_file(),
        "gpu_hidden_for_r29": os.environ.get("CUDA_VISIBLE_DEVICES", "") == "",
        "gpu_not_executed": True,
        "search_not_executed": True,
    },
    "canary_authority_features": canary_flags,
    "formal_authority_features": formal_flags,
    "formal_missing_features": formal_missing,
    "shared_frontier_checks": shared_frontier_checks,
    "canary_helpers": canary_helpers,
    "canary_authority_lines": canary_authority_lines,
    "formal_authority_lines": formal_authority_lines,
    "canary_argparse": argparse_args(canary_text),
    "formal_argparse": argparse_args(formal_text),
    "wave4_fixture": {
        "path": str(WAVE4_FIXTURE),
        "sha256": sha_file(WAVE4_FIXTURE),
        "fingerprint": wave4_fixture["fixture_fingerprint"],
    },
    "migration_plan": {
        "path": str(PLAN),
        "sha256": sha_file(PLAN),
        "fingerprint": migration_plan["migration_plan_fingerprint"],
    },
    "terminal_barrier": wave4_fixture["terminal_barrier"],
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

print(
    "FORMAL_MISSING_FEATURES="
    + json.dumps(d["formal_missing_features"])
)
print(
    "CANARY_AUTHORITY_FEATURES="
    + json.dumps(d["canary_authority_features"], sort_keys=True)
)
print(
    "FORMAL_AUTHORITY_FEATURES="
    + json.dumps(d["formal_authority_features"], sort_keys=True)
)

tb = d["terminal_barrier"]
print("FRESH_TERMINAL_REQUEST_COUNT=" + str(tb["fresh_terminal_request_count"]))
print(
    "CANDIDATE_LEDGER_ISSUED="
    + str(tb["candidate_ledger_issued_count_before"])
    + "->"
    + str(tb["candidate_ledger_issued_count_after"])
)
print(
    "PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT="
    + str(tb["preserved_native_terminal_backup_count"])
)
print("CONTINUATION_NEXT_STAGE=" + tb["next_stage"])
print(
    "FORMAL_CONTINUATION_EXECUTION_ALLOWED="
    + str(bool(tb["formal_continuation_execution_allowed"])).lower()
)
print(
    "TERMINAL_LEDGER_SHA256="
    + str(tb["terminal_candidate_ledger_artifact_sha256"])
)
if tb["terminal_candidate_ledger"]:
    print(
        "TERMINAL_LEDGER_PATH="
        + tb["terminal_candidate_ledger"]["path"]
    )

wf = d["wave4_fixture"]
print("WAVE4_FIXTURE=" + wf["path"])
print("WAVE4_FIXTURE_SHA256=" + wf["sha256"])
print("WAVE4_FIXTURE_FINGERPRINT=" + wf["fingerprint"])

mp = d["migration_plan"]
print("MIGRATION_PLAN=" + mp["path"])
print("MIGRATION_PLAN_SHA256=" + mp["sha256"])
print("MIGRATION_PLAN_FINGERPRINT=" + mp["fingerprint"])

for row in d["canary_authority_lines"]:
    print(
        "CANARY_AUTHORITY_LINE "
        f"line={row['line']} text={row['text']}"
    )
for row in d["formal_authority_lines"]:
    print(
        "FORMAL_AUTHORITY_LINE "
        f"line={row['line']} text={row['text']}"
    )
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R29_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_FORMAL_RUNNER_MIGRATION_AND_TERMINAL_BARRIER_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |FORMAL_MISSING_FEATURES|CANARY_AUTHORITY_FEATURES|FORMAL_AUTHORITY_FEATURES|FRESH_TERMINAL_REQUEST_COUNT|CANDIDATE_LEDGER_ISSUED|PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT|CONTINUATION_NEXT_STAGE|FORMAL_CONTINUATION_EXECUTION_ALLOWED|TERMINAL_LEDGER_SHA256|TERMINAL_LEDGER_PATH|WAVE4_FIXTURE|WAVE4_FIXTURE_SHA256|WAVE4_FIXTURE_FINGERPRINT|MIGRATION_PLAN|MIGRATION_PLAN_SHA256|MIGRATION_PLAN_FINGERPRINT|CANARY_AUTHORITY_LINE |FORMAL_AUTHORITY_LINE )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
