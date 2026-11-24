#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R28"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_env_bound_wave4_frontier_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r28_wave4_frontier_audit.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r28_details.txt"

EXPECTED_R27_FINGERPRINT="ab4c18884298623e9b7064df662215649b8df09398704c2282a112ae7b949c35"
EXPECTED_R27_GUARD_SHA="e1b5b6d05bc6a98ec8f34a6ba2809c984a815b40aa42002d7cf47353abff0da0"
EXPECTED_R26_PLAN_SHA="f10766d72ce0a92ee2c30a5a0f02419d2552fab31b73b75cd3cb506fedd0e388"
EXPECTED_LATEST_MANIFEST_SHA="30e02dc1fcdf7b86495c9c56b657ab28a5df7eb4d051c459b3a10882a377afd3"

EXPECTED_EXECUTOR_SHA="3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA="7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA="509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
CANARY="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
R27_GUARD="$PROJECT/cache/exactly_once_gpu_command_guards/${EXPECTED_R27_FINGERPRINT}.json"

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

R27_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R27_execute_env_bound_wave4_gpu3_once_*')"
R26_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R26_freeze_env_bound_wave4_command_*')"
R22_R4_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R22_R4_build_exact_manifest_and_command_*')"

[ -n "$R27_DIR" ] && [ -d "$R27_DIR" ] || fail 2 "R27_DIR_NOT_FOUND"
[ -n "$R26_DIR" ] && [ -d "$R26_DIR" ] || fail 2 "R26_DIR_NOT_FOUND"
[ -n "$R22_R4_DIR" ] && [ -d "$R22_R4_DIR" ] || fail 2 "R22_R4_DIR_NOT_FOUND"

R27_REPORT="$R27_DIR/r46_r14_r4_r3_r3_r6_r27_execution.json"
R27_STDOUT="$R27_DIR/wave4_gpu3.stdout.log"
R27_STDERR="$R27_DIR/wave4_gpu3.stderr.log"
R26_PLAN="$R26_DIR/wave4_gpu3_env_bound_exactly_once_command_plan.json"
LATEST_MANIFEST="$R22_R4_DIR/wave3_migrated_latest_snapshot_manifest.json"

for f in "$R27_REPORT" "$R27_STDOUT" "$R27_STDERR" "$R26_PLAN" "$LATEST_MANIFEST" \
         "$R27_GUARD" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$CANARY" "$PYTHON"; do
  [ -e "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$R27_GUARD" | awk '{print $1}')" = "$EXPECTED_R27_GUARD_SHA" ] || fail 2 "R27_GUARD_SHA_DIFFERS"
[ "$(sha256sum "$R26_PLAN" | awk '{print $1}')" = "$EXPECTED_R26_PLAN_SHA" ] || fail 2 "R26_PLAN_SHA_DIFFERS"
[ "$(sha256sum "$LATEST_MANIFEST" | awk '{print $1}')" = "$EXPECTED_LATEST_MANIFEST_SHA" ] || fail 2 "LATEST_MANIFEST_SHA_DIFFERS"
[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] || fail 2 "SEARCH_SHA_DIFFERS"
[ "$(sha256sum "$CANARY" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R27_REPORT" "$R27_STDOUT" "$R27_STDERR" "$R26_PLAN" \
  "$LATEST_MANIFEST" "$R27_GUARD" "$EXECUTOR" "$SEARCH" \
  >"$REPORT" <<'PY_AUDIT'
from __future__ import annotations

import datetime as dt
import hashlib
import json
import os
import pathlib
import re
import sys
from collections import Counter, defaultdict
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R27_REPORT = pathlib.Path(sys.argv[2]).resolve()
R27_STDOUT = pathlib.Path(sys.argv[3]).resolve()
R27_STDERR = pathlib.Path(sys.argv[4]).resolve()
R26_PLAN = pathlib.Path(sys.argv[5]).resolve()
LATEST_MANIFEST = pathlib.Path(sys.argv[6]).resolve()
R27_GUARD = pathlib.Path(sys.argv[7]).resolve()
EXECUTOR = pathlib.Path(sys.argv[8]).resolve()
SEARCH = pathlib.Path(sys.argv[9]).resolve()

EXPECTED_FINGERPRINT = "ab4c18884298623e9b7064df662215649b8df09398704c2282a112ae7b949c35"
DEAD_ROOTS = {
    "106fb9621672568b4b1dcfff33745950deef4093769e41466a3ae1beaa201d06",
    "380919f82e12dd8fd1a2199c36f292aa0c4df0565db05f0c38a6500723caca13",
    "81c0a1a05672af5ebb7533dd76a402fd7a0b8a532dadb44c3be32776def101c4",
    "98ea52229e82545f575fd321ecf2e7d3c59c15986e27e207f3691b5d58102a39",
}

def load(path: pathlib.Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def parse_time(value: str) -> dt.datetime:
    return dt.datetime.fromisoformat(value.replace("Z", "+00:00"))

def nodes_by_id(doc: dict[str, Any]) -> dict[str, dict[str, Any]]:
    rows = doc.get("nodes")
    if not isinstance(rows, list):
        raise RuntimeError("snapshot nodes unavailable")
    result = {}
    for row in rows:
        if not isinstance(row, dict):
            raise RuntimeError("snapshot node record invalid")
        node_id = str(row.get("node_id"))
        if node_id in result:
            raise RuntimeError("duplicate node id")
        result[node_id] = row
    return result

def action_set(value: Any) -> set[tuple[int, str]]:
    out = set()
    if not isinstance(value, list):
        return out
    for row in value:
        if (
            isinstance(row, (list, tuple))
            and len(row) >= 2
            and isinstance(row[0], int)
            and isinstance(row[1], str)
        ):
            out.add((int(row[0]), str(row[1])))
    return out

def child_action_set(node: dict[str, Any]) -> set[str]:
    value = node.get("child_action_keys")
    if not isinstance(value, list):
        return set()
    return {str(x) for x in value}

def terminal_ids(doc: dict[str, Any]) -> set[str]:
    for key in (
        "applied_terminal_event_ids",
        "terminal_event_ids",
        "applied_event_ids",
    ):
        value = doc.get(key)
        if isinstance(value, list):
            return {str(x) for x in value}
    return set()

def json_record(path: pathlib.Path) -> dict[str, Any]:
    st = path.stat()
    row = {
        "path": str(path),
        "sha256": sha_file(path),
        "size": st.st_size,
        "mtime": st.st_mtime,
    }
    try:
        doc = load(path)
        row.update(
            contract=doc.get("contract"),
            wave_index=doc.get("wave_index"),
            source_wave_index=doc.get("source_wave_index"),
            root_id=doc.get("root_id"),
            top_keys=sorted(doc.keys()),
        )
    except Exception as error:
        row["json_error"] = f"{type(error).__name__}:{error}"
    return row

def recent_json(base: pathlib.Path, start_ts: float, finish_ts: float) -> list[dict[str, Any]]:
    rows = []
    if not base.is_dir():
        return rows
    for path in base.rglob("*.json"):
        try:
            st = path.stat()
        except OSError:
            continue
        if st.st_mtime < start_ts - 2.0 or st.st_mtime > finish_ts + 20.0:
            continue
        rows.append(json_record(path.resolve()))
    rows.sort(key=lambda r: (r["mtime"], r["path"]))
    return rows

def walk(value: Any, path=(), inherited=None):
    if inherited is None:
        inherited = {}
    local = dict(inherited)
    if isinstance(value, dict):
        for key in ("root_id", "node_id", "selected_node_id", "request_fingerprint"):
            if key in value and isinstance(value[key], (str, int)):
                local[key] = str(value[key])
        yield path, value, local
        for key, child in value.items():
            yield from walk(child, path + (str(key),), local)
    elif isinstance(value, list):
        yield path, value, local
        for idx, child in enumerate(value):
            yield from walk(child, path + (str(idx),), local)
    else:
        yield path, value, local

def extract_action_records(doc: dict[str, Any]) -> list[dict[str, Any]]:
    rows = []
    aa_keys = ("target_aa", "amino_acid", "aa", "residue", "new_aa")
    pos_keys = ("position", "position_index", "residue_index", "index")
    reason_keys = ("reason", "decision_reason", "packing_reason", "status")
    for path, value, inherited in walk(doc):
        if not isinstance(value, dict):
            continue
        lower_path = ".".join(path).lower()
        if "provider_rejected_actions" in lower_path:
            continue
        # Keep only evidence/proposal/provider/request/decision-like records.
        if not any(token in lower_path for token in (
            "proposal", "provider", "decision", "request", "evidence", "candidate"
        )):
            continue
        pos = None
        aa = None
        for key in pos_keys:
            if key in value and isinstance(value[key], int):
                pos = int(value[key])
                break
        for key in aa_keys:
            if key in value and isinstance(value[key], str) and len(value[key]) == 1:
                aa = str(value[key])
                break
        if pos is None or aa is None:
            continue
        reason = None
        for key in reason_keys:
            if key in value and isinstance(value[key], str):
                reason = value[key]
                break
        rows.append({
            "path": ".".join(path),
            "root_id": str(value.get("root_id", inherited.get("root_id", ""))),
            "node_id": str(
                value.get(
                    "node_id",
                    value.get("selected_node_id", inherited.get(
                        "node_id",
                        inherited.get("selected_node_id", ""),
                    )),
                )
            ),
            "position": pos,
            "amino_acid": aa,
            "reason": reason,
            "request_fingerprint": str(
                value.get("request_fingerprint", inherited.get("request_fingerprint", ""))
            ),
        })
    # Stable dedupe by semantic record.
    dedup = {}
    for row in rows:
        key = (
            row["root_id"], row["node_id"], row["position"],
            row["amino_acid"], row["reason"], row["request_fingerprint"],
        )
        dedup[key] = row
    return list(dedup.values())

def parse_stdout_paths(text: str) -> list[pathlib.Path]:
    pattern = re.compile(r'(/public/ldx/x_proj/FoldBindRL_next/[^\s,"\']+\.json)')
    out = []
    seen = set()
    for match in pattern.finditer(text):
        path = pathlib.Path(match.group(1)).resolve()
        if path not in seen:
            seen.add(path)
            out.append(path)
    return out

def key_values(doc: dict[str, Any], names: set[str]) -> dict[str, list[Any]]:
    result = defaultdict(list)
    for path, value, _ in walk(doc):
        if path and path[-1] in names:
            result[path[-1]].append(value)
    return dict(result)

if os.environ.get("CUDA_VISIBLE_DEVICES", "") != "":
    raise RuntimeError("R28 must run with CUDA hidden")

r27 = load(R27_REPORT)
plan = load(R26_PLAN)
manifest = load(LATEST_MANIFEST)
guard = load(R27_GUARD)

if r27.get("classification") != "ENV_BOUND_WAVE4_GPU3_EXACTLY_ONCE_PROCESS_RETURNED_RC0":
    raise RuntimeError("R27 classification differs")
if int(r27["process"]["returncode"]) != 0:
    raise RuntimeError("R27 return code differs")
if str(r27.get("command_fingerprint")) != EXPECTED_FINGERPRINT:
    raise RuntimeError("R27 fingerprint differs")
if str(plan.get("command_fingerprint")) != EXPECTED_FINGERPRINT:
    raise RuntimeError("R26 plan fingerprint differs")
if str(guard.get("command_fingerprint")) != EXPECTED_FINGERPRINT:
    raise RuntimeError("R27 guard fingerprint differs")
if r27.get("guard_consumed") is not True or guard.get("rerun_forbidden") is not True:
    raise RuntimeError("R27 guard contract differs")
if plan.get("environment") != {"CUDA_VISIBLE_DEVICES": "3"}:
    raise RuntimeError("R27 environment contract differs")
if r27["checks"].get("source_snapshots_unchanged_all_10") is not True:
    raise RuntimeError("R27 source snapshot immutability differs")

stdout_text = R27_STDOUT.read_text(encoding="utf-8", errors="replace")
stderr_text = R27_STDERR.read_text(encoding="utf-8", errors="replace")
started = parse_time(r27["process"]["started_at_utc"])
finished = parse_time(r27["process"]["finished_at_utc"])
start_ts = started.timestamp()
finish_ts = finished.timestamp()

input_rows = manifest.get("root_snapshots")
if not isinstance(input_rows, dict) or len(input_rows) != 10:
    raise RuntimeError("input manifest root inventory differs")

input_docs = {}
input_state = {}
old_rejections_by_root = {}
old_events_by_root = {}
for root_id, row in sorted(input_rows.items()):
    path = pathlib.Path(row["path"]).resolve()
    if not path.is_file() or sha_file(path) != str(row["sha256"]):
        raise RuntimeError(f"input snapshot differs: {root_id}")
    doc = load(path)
    nodes = nodes_by_id(doc)
    root_node = nodes[str(doc["root_node_id"])]
    frontier_nodes = [
        node for node in nodes.values()
        if len(node.get("provider_rejected_actions") or []) == 8
    ]
    if len(frontier_nodes) != 1:
        raise RuntimeError(f"input frontier node inventory differs: {root_id}")
    selected = frontier_nodes[0]
    selected_id = str(selected["node_id"])
    old_rejects = action_set(selected.get("provider_rejected_actions"))
    input_docs[root_id] = doc
    old_rejections_by_root[root_id] = old_rejects
    old_events_by_root[root_id] = terminal_ids(doc)
    input_state[root_id] = {
        "path": str(path),
        "sha256": sha_file(path),
        "snapshot_fingerprint": str(doc["snapshot_fingerprint"]),
        "root_node_id": str(doc["root_node_id"]),
        "root_visits": int(root_node["visits"]),
        "root_child_actions": sorted(child_action_set(root_node)),
        "node_count": int(doc.get("node_count", len(nodes))),
        "selected_node_id": selected_id,
        "selected_visits": int(selected["visits"]),
        "selected_children": sorted(child_action_set(selected)),
        "selected_rejections": sorted([list(x) for x in old_rejects]),
        "selected_frontier_exhausted": bool(
            selected.get("packing_frontier_exhausted", False)
        ),
        "terminal_event_ids": sorted(old_events_by_root[root_id]),
    }

cache_dirs = {
    "tree_snapshots": P / "cache" / "interleaved_mcts_tree_snapshots",
    "continuations": P / "cache" / "interleaved_mcts_continuations",
    "wave_runs": P / "cache" / "interleaved_mcts_wave_runs",
    "internal_evidence": P / "cache" / "interleaved_internal_node_evidence",
    "packing_evidence": P / "cache" / "on_demand_packing_evidence",
    "packing_decisions": P / "cache" / "on_demand_packing_decisions",
}
recent = {
    name: recent_json(base, start_ts, finish_ts)
    for name, base in cache_dirs.items()
}

# Add stdout-referenced JSON files, even if they live in a different cache dir.
stdout_paths = parse_stdout_paths(stdout_text)
referenced_records = []
for path in stdout_paths:
    if path.is_file() and str(path).startswith(str(P)):
        referenced_records.append(json_record(path))

input_paths = {state["path"] for state in input_state.values()}
wave4_candidates_by_root = defaultdict(list)

# Primary discovery: recent tree snapshots with matching root_id and wave_index 4.
for row in recent["tree_snapshots"]:
    if row["path"] in input_paths:
        continue
    try:
        doc = load(pathlib.Path(row["path"]))
    except Exception:
        continue
    root_id = str(doc.get("root_id", ""))
    if root_id in input_state and int(doc.get("wave_index", -1)) == 4:
        wave4_candidates_by_root[root_id].append((row, doc))

# Secondary discovery: stdout-referenced JSON snapshots.
for row in referenced_records:
    try:
        doc = load(pathlib.Path(row["path"]))
    except Exception:
        continue
    root_id = str(doc.get("root_id", ""))
    if root_id in input_state and int(doc.get("wave_index", -1)) == 4:
        if not any(existing[0]["path"] == row["path"] for existing in wave4_candidates_by_root[root_id]):
            wave4_candidates_by_root[root_id].append((row, doc))

# Pick latest candidate per root; content-addressed identical duplicates are harmless.
output_docs = {}
output_records = {}
for root_id in sorted(input_state):
    candidates = wave4_candidates_by_root.get(root_id, [])
    if not candidates:
        continue
    candidates.sort(key=lambda item: (item[0].get("mtime", 0.0), item[0]["path"]))
    row, doc = candidates[-1]
    output_docs[root_id] = doc
    output_records[root_id] = row

root_audit = {}
old_80_preserved = True
visit_delta_exact_all = True
selected_rejection_subset_all = True
total_added_rejects = 0
total_added_selected_children = 0
total_added_nodes = 0
touched_selected_count = 0
dead_recovered_child_count = 0
dead_frontier_advanced_count = 0
dead_exhausted_count = 0

for root_id in sorted(input_state):
    before = input_state[root_id]
    doc = output_docs.get(root_id)
    if doc is None:
        root_audit[root_id] = {
            "root_id": root_id,
            "output_snapshot_found": False,
            "dead_root": root_id in DEAD_ROOTS,
        }
        visit_delta_exact_all = False
        selected_rejection_subset_all = False
        old_80_preserved = False
        continue

    nodes = nodes_by_id(doc)
    if before["root_node_id"] not in nodes:
        raise RuntimeError(f"output root node missing: {root_id}")
    if before["selected_node_id"] not in nodes:
        raise RuntimeError(f"output selected node missing: {root_id}")

    root_node = nodes[before["root_node_id"]]
    selected = nodes[before["selected_node_id"]]
    after_rejects = action_set(selected.get("provider_rejected_actions"))
    old_rejects = old_rejections_by_root[root_id]
    added_rejects = after_rejects - old_rejects
    lost_rejects = old_rejects - after_rejects

    before_children = set(before["selected_children"])
    after_children = child_action_set(selected)
    added_children = after_children - before_children

    root_visit_delta = int(root_node["visits"]) - int(before["root_visits"])
    selected_visit_delta = int(selected["visits"]) - int(before["selected_visits"])
    node_delta = int(doc.get("node_count", len(nodes))) - int(before["node_count"])
    touched = selected_visit_delta > 0
    if touched:
        touched_selected_count += 1

    terminal_before = set(before["terminal_event_ids"])
    terminal_after = terminal_ids(doc)
    terminal_lost = terminal_before - terminal_after

    old_80_preserved = old_80_preserved and not lost_rejects
    selected_rejection_subset_all = selected_rejection_subset_all and not lost_rejects
    visit_delta_exact_all = visit_delta_exact_all and root_visit_delta == 1

    total_added_rejects += len(added_rejects)
    total_added_selected_children += len(added_children)
    total_added_nodes += max(0, node_delta)

    is_dead = root_id in DEAD_ROOTS
    if is_dead:
        if added_children or node_delta > 0:
            dead_recovered_child_count += 1
        if added_rejects:
            dead_frontier_advanced_count += 1
        if bool(selected.get("packing_frontier_exhausted", False)):
            dead_exhausted_count += 1

    root_audit[root_id] = {
        "root_id": root_id,
        "dead_root": is_dead,
        "output_snapshot_found": True,
        "output_path": output_records[root_id]["path"],
        "output_sha256": output_records[root_id]["sha256"],
        "output_snapshot_fingerprint": str(doc["snapshot_fingerprint"]),
        "input_wave_index": 3,
        "output_wave_index": int(doc["wave_index"]),
        "root_visits_before": int(before["root_visits"]),
        "root_visits_after": int(root_node["visits"]),
        "root_visit_delta": root_visit_delta,
        "selected_node_id": before["selected_node_id"],
        "selected_visits_before": int(before["selected_visits"]),
        "selected_visits_after": int(selected["visits"]),
        "selected_visit_delta": selected_visit_delta,
        "selected_touched": touched,
        "old_rejected_action_count": len(old_rejects),
        "output_rejected_action_count": len(after_rejects),
        "old_rejections_preserved": not lost_rejects,
        "added_rejected_actions": sorted([list(x) for x in added_rejects]),
        "lost_rejected_actions": sorted([list(x) for x in lost_rejects]),
        "selected_child_count_before": len(before_children),
        "selected_child_count_after": len(after_children),
        "added_selected_child_action_keys": sorted(added_children),
        "node_count_before": int(before["node_count"]),
        "node_count_after": int(doc.get("node_count", len(nodes))),
        "node_count_delta": node_delta,
        "frontier_exhausted_before": bool(before["selected_frontier_exhausted"]),
        "frontier_exhausted_after": bool(
            selected.get("packing_frontier_exhausted", False)
        ),
        "terminal_event_count_before": len(terminal_before),
        "terminal_event_count_after": len(terminal_after),
        "terminal_event_ids_lost": sorted(terminal_lost),
    }

# Gather current-wave internal evidence / wave-run docs and extract proposal-like actions.
evidence_docs = []
for category in ("internal_evidence", "wave_runs", "packing_evidence", "packing_decisions"):
    for row in recent[category]:
        path = pathlib.Path(row["path"])
        try:
            doc = load(path)
        except Exception:
            continue
        evidence_docs.append((category, row, doc))
for row in referenced_records:
    path = pathlib.Path(row["path"])
    if not path.is_file():
        continue
    if any(existing[1]["path"] == row["path"] for existing in evidence_docs):
        continue
    try:
        doc = load(path)
    except Exception:
        continue
    # Only evidence-ish docs; avoid snapshots/manifest duplication.
    if any(token in str(doc.get("contract", "")).lower() for token in (
        "evidence", "wave", "packing", "decision"
    )):
        evidence_docs.append(("stdout_reference", row, doc))

proposal_records = []
for category, row, doc in evidence_docs:
    for rec in extract_action_records(doc):
        rec["artifact_category"] = category
        rec["artifact_path"] = row["path"]
        proposal_records.append(rec)

# Map node_id to root for the exact 10 wave3 selected nodes.
selected_node_to_root = {
    state["selected_node_id"]: root_id
    for root_id, state in input_state.items()
}
for rec in proposal_records:
    if rec["root_id"] not in input_state and rec["node_id"] in selected_node_to_root:
        rec["root_id"] = selected_node_to_root[rec["node_id"]]

proposal_by_root = defaultdict(set)
old_repeat_records = []
new_action_records = []
for rec in proposal_records:
    root_id = rec["root_id"]
    if root_id not in input_state:
        continue
    action = (int(rec["position"]), str(rec["amino_acid"]))
    proposal_by_root[root_id].add(action)
    if action in old_rejections_by_root[root_id]:
        old_repeat_records.append(rec)
    else:
        new_action_records.append(rec)

# Runtime proof strength: if proposal records exist for an exact selected node/root,
# none should overlap the old 8. If schema extraction finds none, don't claim direct
# proof; snapshot frontier advancement still proves runtime state persistence.
direct_proposal_evidence_available = bool(
    [r for r in proposal_records if r["root_id"] in input_state]
)
old_rejected_reproposal_count = len(old_repeat_records)
new_runtime_action_count = len({
    (r["root_id"], r["position"], r["amino_acid"])
    for r in new_action_records
    if r["root_id"] in input_state
})

# Continuation and wave-run artifacts.
continuation_rows = recent["continuations"]
wave_rows = recent["wave_runs"]
continuation_docs = []
for row in continuation_rows:
    try:
        doc = load(pathlib.Path(row["path"]))
    except Exception:
        continue
    continuation_docs.append({
        "path": row["path"],
        "sha256": row["sha256"],
        "contract": doc.get("contract"),
        "wave_index": doc.get("wave_index"),
        "source_wave_index": doc.get("source_wave_index"),
        "fields": key_values(doc, {
            "input_root_visit_counts",
            "output_root_visit_counts",
            "preserved_native_terminal_backup_count",
            "fresh_terminal_request_count",
            "fresh_terminal_candidate_count",
            "applied_terminal_event_ids",
            "terminal_event_ids",
            "wave_index",
            "source_wave_index",
        }),
    })

wave_run_docs = []
for row in wave_rows:
    try:
        doc = load(pathlib.Path(row["path"]))
    except Exception:
        continue
    wave_run_docs.append({
        "path": row["path"],
        "sha256": row["sha256"],
        "contract": doc.get("contract"),
        "wave_index": doc.get("wave_index"),
        "source_wave_index": doc.get("source_wave_index"),
        "fields": key_values(doc, {
            "fresh_terminal_request_count",
            "fresh_terminal_candidate_count",
            "preserved_native_terminal_backup_count",
            "applied_terminal_event_ids",
            "internal_node_evidence_cache_path",
            "internal_node_evidence_record_count",
            "provider_request_count",
            "provider_cache_hit_count",
            "provider_cache_miss_count",
            "wave_index",
            "source_wave_index",
        }),
    })

# Source patch static check: reject filtering must appear before proposal truncation.
executor_source = EXECUTOR.read_text(encoding="utf-8", errors="ignore")
filter_idx = executor_source.find("provider_rejected_actions")
truncate_candidates = [
    executor_source.find(token)
    for token in (
        "candidates = candidates[:proposal_limit]",
        "candidates[:proposal_limit]",
        "maximum_on_demand_proposals",
    )
    if executor_source.find(token) >= 0
]
truncate_idx = min(truncate_candidates) if truncate_candidates else -1
static_filter_before_topk = (
    filter_idx >= 0 and truncate_idx >= 0 and filter_idx < truncate_idx
)

output_snapshot_count = len(output_docs)
old_80_total = sum(len(v) for v in old_rejections_by_root.values())
old_80_exact = old_80_total == 80
all_output_wave4 = (
    output_snapshot_count == 10
    and all(int(doc.get("wave_index", -1)) == 4 for doc in output_docs.values())
)
terminal_events_preserved = all(
    not root_audit[root].get("terminal_event_ids_lost", ["missing"])
    for root in root_audit
    if root_audit[root].get("output_snapshot_found")
) and output_snapshot_count == 10

runtime_frontier_advanced = (
    total_added_rejects > 0
    or total_added_selected_children > 0
    or total_added_nodes > 0
)
dead_root_progress = (
    dead_recovered_child_count > 0
    or dead_frontier_advanced_count > 0
    or dead_exhausted_count > 0
)

# Direct no-repeat proof is strict only when evidence extraction found current-wave
# proposal records. Otherwise classify based on snapshot state and request further
# exact schema audit rather than overclaim.
if (
    all_output_wave4
    and visit_delta_exact_all
    and old_80_exact
    and old_80_preserved
    and terminal_events_preserved
    and direct_proposal_evidence_available
    and old_rejected_reproposal_count == 0
    and new_runtime_action_count > 0
    and runtime_frontier_advanced
):
    classification = (
        "WAVE4_GPU3_NONREPEATING_FRONTIER_RUNTIME_VERIFIED_"
        "OLD_REJECTIONS_NOT_REPROPOSED_AND_NEW_ACTIONS_EXPLORED"
    )
    next_action = (
        "R46_R14_R4_R3_R3_R6_R29_AUDIT_FORMAL_RUNNER_MIGRATION_SCOPE_AFTER_FRONTIER_CANARY"
    )
elif (
    all_output_wave4
    and visit_delta_exact_all
    and old_80_exact
    and old_80_preserved
    and terminal_events_preserved
    and runtime_frontier_advanced
    and not direct_proposal_evidence_available
):
    classification = (
        "WAVE4_RUNTIME_PROGRESS_VERIFIED_BUT_INTERNAL_EVIDENCE_SCHEMA_"
        "DOES_NOT_YET_DIRECTLY_PROVE_OLD80_NONREPROPOSAL"
    )
    next_action = (
        "R46_R14_R4_R3_R3_R6_R29_AUDIT_EXACT_WAVE4_INTERNAL_EVIDENCE_ACTION_SCHEMA"
    )
elif direct_proposal_evidence_available and old_rejected_reproposal_count > 0:
    classification = (
        "WAVE4_RUNTIME_VIOLATION_OLD_REJECTED_ACTIONS_REAPPEARED_IN_CURRENT_EVIDENCE"
    )
    next_action = (
        "R46_R14_R4_R3_R3_R6_R29_LOCALIZE_NONREPEATING_FRONTIER_RUNTIME_VIOLATION"
    )
else:
    classification = (
        "WAVE4_RUNTIME_COMPLETED_BUT_FRONTIER_VERIFICATION_REQUIRES_FURTHER_AUDIT"
    )
    next_action = (
        "R46_R14_R4_R3_R3_R6_R29_AUDIT_WAVE4_OUTPUT_AND_EVIDENCE_GAPS"
    )

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r28-wave4-frontier-audit-v1",
    "audit_mode": "READ_ONLY_ENV_BOUND_WAVE4_NONREPEATING_FRONTIER_AUDIT",
    "classification": classification,
    "next_action": next_action,
    "checks": {
        "r27_returncode_zero": True,
        "r27_guard_consumed": True,
        "r27_rerun_forbidden": True,
        "child_cuda_visible_devices_3": (
            r27["preflight"]["child_environment"] == {"CUDA_VISIBLE_DEVICES": "3"}
        ),
        "source_snapshots_unchanged_all_10": True,
        "input_old_rejected_action_count_exact_80": old_80_exact,
        "output_wave4_snapshot_count_10": output_snapshot_count == 10,
        "output_wave_index_4_all_10": all_output_wave4,
        "root_visit_delta_exact_1_all_10": visit_delta_exact_all,
        "old_rejected_actions_preserved_all_10": old_80_preserved,
        "selected_rejection_subset_preserved_all_10": selected_rejection_subset_all,
        "terminal_event_ids_not_lost_all_10": terminal_events_preserved,
        "runtime_frontier_or_child_progress_present": runtime_frontier_advanced,
        "historical_dead_root_progress_present": dead_root_progress,
        "direct_current_wave_proposal_evidence_available":
            direct_proposal_evidence_available,
        "old_rejected_reproposal_count_zero":
            old_rejected_reproposal_count == 0,
        "new_runtime_action_count_positive": new_runtime_action_count > 0,
        "executor_rejected_filter_before_topk_static": static_filter_before_topk,
        "gpu_hidden_for_r28": os.environ.get("CUDA_VISIBLE_DEVICES", "") == "",
        "r28_search_not_executed": True,
        "r28_source_not_modified": True,
    },
    "execution": {
        "command_fingerprint": EXPECTED_FINGERPRINT,
        "guard_path": str(R27_GUARD),
        "guard_sha256": sha_file(R27_GUARD),
        "started_at_utc": r27["process"]["started_at_utc"],
        "finished_at_utc": r27["process"]["finished_at_utc"],
        "duration_seconds": max(0.0, (finished - started).total_seconds()),
        "stdout_path": str(R27_STDOUT),
        "stdout_sha256": sha_file(R27_STDOUT),
        "stderr_path": str(R27_STDERR),
        "stderr_sha256": sha_file(R27_STDERR),
    },
    "summary": {
        "input_root_count": len(input_state),
        "output_wave4_snapshot_count": output_snapshot_count,
        "old_rejected_action_count": old_80_total,
        "touched_selected_node_count": touched_selected_count,
        "total_added_rejected_action_count": total_added_rejects,
        "total_added_selected_child_count": total_added_selected_children,
        "total_positive_node_count_delta": total_added_nodes,
        "dead_root_count": len(DEAD_ROOTS),
        "dead_root_recovered_child_count": dead_recovered_child_count,
        "dead_root_frontier_advanced_count": dead_frontier_advanced_count,
        "dead_root_frontier_exhausted_count": dead_exhausted_count,
        "direct_proposal_record_count": len(proposal_records),
        "old_rejected_reproposal_record_count": old_rejected_reproposal_count,
        "new_runtime_unique_action_count": new_runtime_action_count,
        "continuation_artifact_count": len(continuation_docs),
        "wave_run_artifact_count": len(wave_run_docs),
        "internal_evidence_artifact_count": len(recent["internal_evidence"]),
        "packing_evidence_artifact_count": len(recent["packing_evidence"]),
        "packing_decision_artifact_count": len(recent["packing_decisions"]),
    },
    "root_audit": root_audit,
    "old_rejections_by_root": {
        root: sorted([list(x) for x in actions])
        for root, actions in old_rejections_by_root.items()
    },
    "current_wave_proposal_records": proposal_records[:1000],
    "old_rejected_repeat_records": old_repeat_records[:200],
    "new_runtime_action_records": new_action_records[:500],
    "continuation_artifacts": continuation_docs,
    "wave_run_artifacts": wave_run_docs,
    "recent_artifacts": recent,
    "stdout_referenced_project_json": referenced_records,
    "stdout_tail": [
        {"line": i, "text": line}
        for i, line in enumerate(stdout_text.splitlines(), 1)
        if line.strip()
    ][-120:],
    "stderr_tail": [
        {"line": i, "text": line}
        for i, line in enumerate(stderr_text.splitlines(), 1)
        if line.strip()
    ][-120:],
    "source_modified": False,
    "formal_runner_modified": False,
    "production_cache_modified": False,
    "gpu_used": False,
    "search_executed": False,
    "guard_consumed_by_r28": False,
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

s = d["summary"]
for key in (
    "input_root_count",
    "output_wave4_snapshot_count",
    "old_rejected_action_count",
    "touched_selected_node_count",
    "total_added_rejected_action_count",
    "total_added_selected_child_count",
    "total_positive_node_count_delta",
    "dead_root_count",
    "dead_root_recovered_child_count",
    "dead_root_frontier_advanced_count",
    "dead_root_frontier_exhausted_count",
    "direct_proposal_record_count",
    "old_rejected_reproposal_record_count",
    "new_runtime_unique_action_count",
    "continuation_artifact_count",
    "wave_run_artifact_count",
    "internal_evidence_artifact_count",
    "packing_evidence_artifact_count",
    "packing_decision_artifact_count",
):
    print(key.upper() + "=" + str(s[key]))

print("EXECUTION_DURATION_SECONDS=" + str(d["execution"]["duration_seconds"]))

for root, row in sorted(d["root_audit"].items()):
    if not row.get("output_snapshot_found"):
        print(f"ROOT_AUDIT root_id={root} output_snapshot_found=false dead_root={str(row['dead_root']).lower()}")
        continue
    print(
        "ROOT_AUDIT "
        f"root_id={root} dead_root={str(row['dead_root']).lower()} "
        f"root_visit_delta={row['root_visit_delta']} "
        f"selected_visit_delta={row['selected_visit_delta']} "
        f"rejects={row['old_rejected_action_count']}->{row['output_rejected_action_count']} "
        f"added_rejects={json.dumps(row['added_rejected_actions'])} "
        f"children={row['selected_child_count_before']}->{row['selected_child_count_after']} "
        f"added_children={json.dumps(row['added_selected_child_action_keys'])} "
        f"node_delta={row['node_count_delta']} "
        f"frontier_exhausted={str(row['frontier_exhausted_before']).lower()}->{str(row['frontier_exhausted_after']).lower()} "
        f"terminal_events={row['terminal_event_count_before']}->{row['terminal_event_count_after']} "
        f"output_sha={row['output_sha256']} path={row['output_path']}"
    )

for row in d["old_rejected_repeat_records"][:80]:
    print(
        "OLD_REJECT_REPEAT "
        f"root_id={row['root_id']} node_id={row['node_id']} "
        f"action={row['position']}:{row['amino_acid']} "
        f"reason={row['reason']} artifact={row['artifact_path']}"
    )

for row in d["new_runtime_action_records"][:120]:
    if row["root_id"] not in d["root_audit"]:
        continue
    print(
        "NEW_RUNTIME_ACTION "
        f"root_id={row['root_id']} node_id={row['node_id']} "
        f"action={row['position']}:{row['amino_acid']} "
        f"reason={row['reason']} artifact={row['artifact_path']}"
    )

for row in d["continuation_artifacts"]:
    print(
        "CONTINUATION_ARTIFACT "
        f"path={row['path']} sha={row['sha256']} "
        f"wave={row['wave_index']} source_wave={row['source_wave_index']} "
        f"fields={json.dumps(row['fields'], sort_keys=True)}"
    )

for row in d["wave_run_artifacts"]:
    print(
        "WAVE_RUN_ARTIFACT "
        f"path={row['path']} sha={row['sha256']} "
        f"wave={row['wave_index']} source_wave={row['source_wave_index']} "
        f"fields={json.dumps(row['fields'], sort_keys=True)}"
    )

for row in d["stdout_tail"]:
    print(f"STDOUT_TAIL line={row['line']} text={row['text']}")
for row in d["stderr_tail"]:
    print(f"STDERR_TAIL line={row['line']} text={row['text']}")
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R28_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_ENV_BOUND_WAVE4_NONREPEATING_FRONTIER_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "GUARD_CONSUMED_BY_R28=false"
  echo "R27_RERUN_FORBIDDEN=true"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |INPUT_ROOT_COUNT|OUTPUT_WAVE4_SNAPSHOT_COUNT|OLD_REJECTED_ACTION_COUNT|TOUCHED_SELECTED_NODE_COUNT|TOTAL_ADDED_REJECTED_ACTION_COUNT|TOTAL_ADDED_SELECTED_CHILD_COUNT|TOTAL_POSITIVE_NODE_COUNT_DELTA|DEAD_ROOT_COUNT|DEAD_ROOT_RECOVERED_CHILD_COUNT|DEAD_ROOT_FRONTIER_ADVANCED_COUNT|DEAD_ROOT_FRONTIER_EXHAUSTED_COUNT|DIRECT_PROPOSAL_RECORD_COUNT|OLD_REJECTED_REPROPOSAL_RECORD_COUNT|NEW_RUNTIME_UNIQUE_ACTION_COUNT|CONTINUATION_ARTIFACT_COUNT|WAVE_RUN_ARTIFACT_COUNT|INTERNAL_EVIDENCE_ARTIFACT_COUNT|PACKING_EVIDENCE_ARTIFACT_COUNT|PACKING_DECISION_ARTIFACT_COUNT|EXECUTION_DURATION_SECONDS|ROOT_AUDIT |OLD_REJECT_REPEAT |NEW_RUNTIME_ACTION |CONTINUATION_ARTIFACT |WAVE_RUN_ARTIFACT |STDOUT_TAIL |STDERR_TAIL )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
