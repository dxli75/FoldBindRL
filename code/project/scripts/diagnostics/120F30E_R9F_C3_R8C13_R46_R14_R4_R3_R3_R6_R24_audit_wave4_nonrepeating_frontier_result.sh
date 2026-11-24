#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R24"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_wave4_nonrepeating_frontier_result_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r24_wave4_forensic.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r24_details.txt"

EXPECTED_FINGERPRINT="0a7efa72525a661909b0a76c2c3fbd36960bf65bcce8ddde9a53edce69941a57"
EXPECTED_GUARD_SHA="35ca96d10cf1d0fd736ad0b869407ba36a8fcf6b8cee5de68466ed7b3ffdace3"
EXPECTED_EXECUTOR_SHA="3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA="7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA="509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
CANARY="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"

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

R23_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R23_execute_wave4_gpu3_once_*')"
R22_R4_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R22_R4_build_exact_manifest_and_command_*')"

[ -n "$R23_DIR" ] && [ -d "$R23_DIR" ] || fail 2 "R23_DIR_NOT_FOUND"
[ -n "$R22_R4_DIR" ] && [ -d "$R22_R4_DIR" ] || fail 2 "R22_R4_DIR_NOT_FOUND"

R23_REPORT="$R23_DIR/r46_r14_r4_r3_r3_r6_r23_execution.json"
STDOUT_LOG="$R23_DIR/wave4_gpu3.stdout.log"
STDERR_LOG="$R23_DIR/wave4_gpu3.stderr.log"
COMMAND_PLAN="$R22_R4_DIR/wave4_gpu3_exactly_once_command_plan.json"
LATEST_MANIFEST="$R22_R4_DIR/wave3_migrated_latest_snapshot_manifest.json"
GUARD="$PROJECT/cache/exactly_once_gpu_command_guards/${EXPECTED_FINGERPRINT}.json"

for f in "$R23_REPORT" "$STDOUT_LOG" "$STDERR_LOG" "$COMMAND_PLAN" "$LATEST_MANIFEST" \
         "$GUARD" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$CANARY" "$PYTHON"; do
  [ -e "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$GUARD" | awk '{print $1}')" = "$EXPECTED_GUARD_SHA" ] || fail 2 "GUARD_SHA_DIFFERS"
[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] || fail 2 "SEARCH_SHA_DIFFERS"
[ "$(sha256sum "$CANARY" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R23_REPORT" "$STDOUT_LOG" "$STDERR_LOG" "$COMMAND_PLAN" \
  "$LATEST_MANIFEST" "$GUARD" "$CANARY" \
  >"$REPORT" <<'PY_AUDIT'
from __future__ import annotations

import ast
import datetime as dt
import hashlib
import json
import os
import pathlib
import re
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R23_REPORT = pathlib.Path(sys.argv[2]).resolve()
STDOUT_LOG = pathlib.Path(sys.argv[3]).resolve()
STDERR_LOG = pathlib.Path(sys.argv[4]).resolve()
COMMAND_PLAN = pathlib.Path(sys.argv[5]).resolve()
LATEST_MANIFEST = pathlib.Path(sys.argv[6]).resolve()
GUARD = pathlib.Path(sys.argv[7]).resolve()
CANARY = pathlib.Path(sys.argv[8]).resolve()

EXPECTED_FINGERPRINT = "0a7efa72525a661909b0a76c2c3fbd36960bf65bcce8ddde9a53edce69941a57"

def load(path: pathlib.Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def parse_time(value: str) -> dt.datetime:
    return dt.datetime.fromisoformat(value.replace("Z", "+00:00"))

def record(path: pathlib.Path) -> dict[str, Any]:
    row: dict[str, Any] = {"path": str(path), "exists": path.is_file()}
    if not path.is_file():
        return row
    st = path.stat()
    row.update(size=st.st_size, mtime=st.st_mtime, sha256=sha_file(path))
    if path.suffix == ".json" and st.st_size <= 50_000_000:
        try:
            doc = load(path)
            row.update(
                contract=doc.get("contract"),
                classification=doc.get("classification"),
                wave_index=doc.get("wave_index"),
                source_wave_index=doc.get("source_wave_index"),
                root_id=doc.get("root_id"),
                top_keys=sorted(doc.keys()),
            )
        except Exception as error:
            row["json_error"] = f"{type(error).__name__}:{error}"
    return row

def recent_json(base: pathlib.Path, start_ts: float) -> list[dict[str, Any]]:
    rows = []
    if not base.is_dir():
        return rows
    for path in base.rglob("*.json"):
        try:
            st = path.stat()
        except OSError:
            continue
        if st.st_mtime < start_ts - 2.0:
            continue
        rows.append(record(path.resolve()))
    rows.sort(key=lambda x: (x.get("mtime", 0.0), x["path"]))
    return rows

def signals(text: str) -> list[dict[str, Any]]:
    tokens = (
        "error", "runtimeerror", "traceback", "classification=", "status=",
        "wave", "continuation", "snapshot", "terminal", "backup", "packing",
        "provider", "frontier", "gpu", "cuda", "differs", "missing", "requires",
        "invalid", "fail",
    )
    return [
        {"line": i, "text": line[:12000]}
        for i, line in enumerate(text.splitlines(), 1)
        if any(token in line.lower() for token in tokens)
    ]

def exception_sites() -> list[dict[str, Any]]:
    source = CANARY.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(source)
    rows = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Raise):
            text = ast.get_source_segment(source, node) or ast.unparse(node)
            rows.append({"line": node.lineno, "text": text[:10000]})
    return rows

if os.environ.get("CUDA_VISIBLE_DEVICES", "") != "":
    raise RuntimeError("CUDA must be hidden for R24")

r23 = load(R23_REPORT)
plan = load(COMMAND_PLAN)
latest = load(LATEST_MANIFEST)
guard = load(GUARD)

if str(r23.get("command_fingerprint")) != EXPECTED_FINGERPRINT:
    raise RuntimeError("R23 fingerprint differs")
if str(plan.get("command_fingerprint")) != EXPECTED_FINGERPRINT:
    raise RuntimeError("command plan fingerprint differs")
if str(guard.get("command_fingerprint")) != EXPECTED_FINGERPRINT:
    raise RuntimeError("guard fingerprint differs")
if int(r23["process"]["returncode"]) != 1:
    raise RuntimeError("R23 return code differs")
if r23.get("guard_consumed") is not True or guard.get("rerun_forbidden") is not True:
    raise RuntimeError("R23 exactly-once guard contract differs")

stdout_text = STDOUT_LOG.read_text(encoding="utf-8", errors="replace")
stderr_text = STDERR_LOG.read_text(encoding="utf-8", errors="replace")
started = parse_time(r23["process"]["started_at_utc"])
finished = parse_time(r23["process"]["finished_at_utc"])
start_ts = started.timestamp()

bases = {
    "wave_runs": P / "cache" / "interleaved_mcts_wave_runs",
    "continuations": P / "cache" / "interleaved_mcts_continuations",
    "internal_evidence": P / "cache" / "interleaved_internal_node_evidence",
    "tree_snapshots": P / "cache" / "interleaved_mcts_tree_snapshots",
    "packing_evidence": P / "cache" / "on_demand_packing_evidence",
    "packing_decisions": P / "cache" / "on_demand_packing_decisions",
}
recent = {name: recent_json(base, start_ts) for name, base in bases.items()}

input_paths = {
    str(pathlib.Path(row["path"]).resolve())
    for row in latest["root_snapshots"].values()
}
new_tree = [
    row for row in recent["tree_snapshots"]
    if row["path"] not in input_paths
]

wave_docs = []
for row in recent["wave_runs"]:
    try:
        doc = load(pathlib.Path(row["path"]))
    except Exception:
        continue
    wave_docs.append({
        "path": row["path"],
        "sha256": row.get("sha256"),
        "contract": doc.get("contract"),
        "wave_index": doc.get("wave_index"),
        "source_wave_index": doc.get("source_wave_index"),
        "root_count": doc.get("root_count"),
        "internal_node_evidence_record_count":
            doc.get("internal_node_evidence_record_count"),
        "internal_node_evidence_cache_path":
            doc.get("internal_node_evidence_cache_path"),
        "fresh_terminal_request_count":
            doc.get("fresh_terminal_request_count"),
        "top_keys": sorted(doc.keys()),
    })

stdout_lines = [
    {"line": i, "text": line}
    for i, line in enumerate(stdout_text.splitlines(), 1)
    if line.strip()
]
stderr_lines = [
    {"line": i, "text": line}
    for i, line in enumerate(stderr_text.splitlines(), 1)
    if line.strip()
]

failure_lines = [
    row for row in stdout_lines + stderr_lines
    if any(token in row["text"].lower() for token in (
        "runtimeerror", "traceback", "error", "failed", "fail", "differs",
        "missing", "requires", "invalid",
    ))
]

wave4_persisted = any(row.get("wave_index") == 4 for row in wave_docs)
search_side_effects = bool(
    wave_docs
    or recent["continuations"]
    or recent["internal_evidence"]
    or new_tree
    or recent["packing_evidence"]
    or recent["packing_decisions"]
)

if wave4_persisted:
    classification = (
        "GPU_SEARCH_PRODUCED_WAVE4_ARTIFACT_RC1_IS_POST_SEARCH_OR_POST_PERSISTENCE_FAILURE"
    )
    next_action = (
        "R46_R14_R4_R3_R3_R6_R25_AUDIT_WAVE4_ARTIFACT_FRONTIER_AND_POSTCHECK_FAILURE"
    )
elif search_side_effects:
    classification = (
        "GPU_SEARCH_OR_PACKING_SIDE_EFFECTS_EXIST_BUT_WAVE4_ARTIFACT_NOT_PERSISTED_PARTIAL_EXECUTION"
    )
    next_action = (
        "R46_R14_R4_R3_R3_R6_R25_AUDIT_PARTIAL_SEARCH_SIDE_EFFECTS_AND_FAILURE_SITE"
    )
else:
    classification = (
        "GPU_PROCESS_RETURNED_BEFORE_PERSISTED_SEARCH_ARTIFACTS_FAILURE_IS_PRE_SEARCH_OR_EARLY_RUNTIME"
    )
    next_action = (
        "R46_R14_R4_R3_R3_R6_R25_LOCALIZE_EARLY_RUNTIME_FAILURE_AND_FREEZE_NEW_FINGERPRINT"
    )

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r24-wave4-forensic-v1",
    "audit_mode": "READ_ONLY_POST_GUARD_WAVE4_FORENSIC_NO_RERUN",
    "classification": classification,
    "next_action": next_action,
    "checks": {
        "command_fingerprint_exact": True,
        "guard_consumed": True,
        "guard_rerun_forbidden": True,
        "r23_returncode_exact_1": True,
        "stderr_empty": len(stderr_text) == 0,
        "source_snapshots_unchanged_all_10":
            r23["checks"].get("source_snapshots_unchanged_all_10") is True,
        "gpu_hidden_for_r24": os.environ.get("CUDA_VISIBLE_DEVICES", "") == "",
        "r24_search_not_executed": True,
        "r24_source_not_modified": True,
    },
    "execution": {
        "started_at_utc": r23["process"]["started_at_utc"],
        "finished_at_utc": r23["process"]["finished_at_utc"],
        "duration_seconds": max(0.0, (finished - started).total_seconds()),
        "returncode": 1,
        "guard_path": str(GUARD),
        "guard_sha256": sha_file(GUARD),
    },
    "stdout": {
        "line_count": len(stdout_text.splitlines()),
        "sha256": sha_file(STDOUT_LOG),
        "tail": stdout_lines[-120:],
        "signals": signals(stdout_text)[-160:],
    },
    "stderr": {
        "line_count": len(stderr_text.splitlines()),
        "sha256": sha_file(STDERR_LOG),
        "tail": stderr_lines[-120:],
        "signals": signals(stderr_text)[-160:],
    },
    "failure_lines": failure_lines[-120:],
    "artifact_summary": {
        "wave_artifact_count": len(recent["wave_runs"]),
        "wave4_persisted": wave4_persisted,
        "continuation_artifact_count": len(recent["continuations"]),
        "internal_evidence_artifact_count": len(recent["internal_evidence"]),
        "new_tree_snapshot_count": len(new_tree),
        "packing_evidence_artifact_count": len(recent["packing_evidence"]),
        "packing_decision_artifact_count": len(recent["packing_decisions"]),
        "search_crossed_persistence_boundary": search_side_effects,
    },
    "wave_artifacts": wave_docs,
    "continuation_artifacts": recent["continuations"],
    "internal_evidence_artifacts": recent["internal_evidence"],
    "new_tree_snapshots": new_tree,
    "packing_evidence_artifacts": recent["packing_evidence"][:250],
    "packing_decision_artifacts": recent["packing_decisions"][:250],
    "canary_exception_sites": exception_sites(),
    "source_modified": False,
    "formal_runner_modified": False,
    "production_cache_modified": False,
    "gpu_used": False,
    "search_executed": False,
    "guard_consumed_by_r24": False,
    "rerun_r23_forbidden": True,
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

a = d["artifact_summary"]
print("WAVE_ARTIFACT_COUNT=" + str(a["wave_artifact_count"]))
print("WAVE4_PERSISTED=" + str(bool(a["wave4_persisted"])).lower())
print("CONTINUATION_ARTIFACT_COUNT=" + str(a["continuation_artifact_count"]))
print("INTERNAL_EVIDENCE_ARTIFACT_COUNT=" + str(a["internal_evidence_artifact_count"]))
print("NEW_TREE_SNAPSHOT_COUNT=" + str(a["new_tree_snapshot_count"]))
print("PACKING_EVIDENCE_ARTIFACT_COUNT=" + str(a["packing_evidence_artifact_count"]))
print("PACKING_DECISION_ARTIFACT_COUNT=" + str(a["packing_decision_artifact_count"]))
print(
    "SEARCH_CROSSED_PERSISTENCE_BOUNDARY="
    + str(bool(a["search_crossed_persistence_boundary"])).lower()
)
print("EXECUTION_DURATION_SECONDS=" + str(d["execution"]["duration_seconds"]))

for row in d["stdout"]["tail"]:
    print(f"STDOUT_TAIL line={row['line']} text={row['text']}")
for row in d["failure_lines"]:
    print(f"FAILURE_LINE line={row['line']} text={row['text']}")

for row in d["wave_artifacts"]:
    print(
        "WAVE_ARTIFACT "
        f"path={row['path']} sha={row['sha256']} "
        f"wave={row['wave_index']} source_wave={row['source_wave_index']} "
        f"root_count={row['root_count']} "
        f"internal_evidence_count={row['internal_node_evidence_record_count']} "
        f"internal_evidence={row['internal_node_evidence_cache_path']}"
    )

for row in d["continuation_artifacts"]:
    print(
        "CONTINUATION_ARTIFACT "
        f"path={row['path']} sha={row.get('sha256')} "
        f"wave={row.get('wave_index')} contract={row.get('contract')}"
    )

for row in d["internal_evidence_artifacts"]:
    print(
        "INTERNAL_EVIDENCE_ARTIFACT "
        f"path={row['path']} sha={row.get('sha256')} "
        f"contract={row.get('contract')}"
    )

for row in d["new_tree_snapshots"][:30]:
    print(
        "NEW_TREE_SNAPSHOT "
        f"path={row['path']} sha={row.get('sha256')} "
        f"wave={row.get('wave_index')} root_id={row.get('root_id')}"
    )

for row in d["packing_evidence_artifacts"][:80]:
    print(
        "PACKING_EVIDENCE "
        f"path={row['path']} sha={row.get('sha256')} "
        f"contract={row.get('contract')}"
    )

for row in d["packing_decision_artifacts"][:80]:
    print(
        "PACKING_DECISION "
        f"path={row['path']} sha={row.get('sha256')} "
        f"contract={row.get('contract')}"
    )

for row in d["canary_exception_sites"]:
    print(
        "CANARY_EXCEPTION_SITE "
        f"line={row['line']} text={row['text'].replace(chr(10), ' ')[:8000]}"
    )
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R24_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_POST_GUARD_WAVE4_FORENSIC_NO_RERUN"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "GUARD_CONSUMED_BY_R24=false"
  echo "R23_RERUN_FORBIDDEN=true"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |WAVE_ARTIFACT_COUNT|WAVE4_PERSISTED|CONTINUATION_ARTIFACT_COUNT|INTERNAL_EVIDENCE_ARTIFACT_COUNT|NEW_TREE_SNAPSHOT_COUNT|PACKING_EVIDENCE_ARTIFACT_COUNT|PACKING_DECISION_ARTIFACT_COUNT|SEARCH_CROSSED_PERSISTENCE_BOUNDARY|EXECUTION_DURATION_SECONDS|STDOUT_TAIL |FAILURE_LINE |WAVE_ARTIFACT |CONTINUATION_ARTIFACT |INTERNAL_EVIDENCE_ARTIFACT |NEW_TREE_SNAPSHOT |PACKING_EVIDENCE |PACKING_DECISION |CANARY_EXCEPTION_SITE )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
