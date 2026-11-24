#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R22_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_latest_snapshot_manifest_schema_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r22_r3_manifest_schema.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r22_r3_details.txt"

CANARY_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"

EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_EXECUTOR_SHA="3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA="7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA="509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_R20_MANIFEST_SHA="064a1b8dbace5d686934bb5b3fb90e1c8fdefc5add0d7d40640fc3f86384d8dc"
EXPECTED_R21_PLAN_SHA="73bf55878968f24e8118c1bebbea375c6d89b22f037990e9a948749a1582abe1"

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
R21_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R21_audit_wave4_frontier_canary_*')"

[ -n "$R20_DIR" ] && [ -d "$R20_DIR" ] || fail 2 "R20_DIR_NOT_FOUND"
[ -n "$R21_DIR" ] && [ -d "$R21_DIR" ] || fail 2 "R21_DIR_NOT_FOUND"

R20_MANIFEST="$R20_DIR/wave3_frontier_migrated_snapshot_manifest.json"
R21_PLAN="$R21_DIR/wave4_nonrepeating_frontier_canary_plan.json"

for f in "$R20_MANIFEST" "$R21_PLAN" "$CANARY_WRAPPER" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$CANARY_WRAPPER" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"
[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] || fail 2 "SEARCH_SHA_DIFFERS"
[ "$(sha256sum "$R20_MANIFEST" | awk '{print $1}')" = "$EXPECTED_R20_MANIFEST_SHA" ] || fail 2 "R20_MANIFEST_SHA_DIFFERS"
[ "$(sha256sum "$R21_PLAN" | awk '{print $1}')" = "$EXPECTED_R21_PLAN_SHA" ] || fail 2 "R21_PLAN_SHA_DIFFERS"

if ! CUDA_VISIBLE_DEVICES="" \
     PYTHONPATH="$PROJECT/src:$PROJECT" \
     "$PYTHON" - \
       "$PROJECT" "$R20_MANIFEST" "$R21_PLAN" "$CANARY_WRAPPER" \
       >"$REPORT" <<'PY_AUDIT'
from __future__ import annotations

import ast
import hashlib
import importlib.util
import inspect
import json
import os
import pathlib
import re
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R20_MANIFEST = pathlib.Path(sys.argv[2]).resolve()
R21_PLAN = pathlib.Path(sys.argv[3]).resolve()
CANARY_WRAPPER = pathlib.Path(sys.argv[4]).resolve()

TARGET_ROOT = "04cb2ca80b2a71d7c02d173baf65dc7b597115b61c20be0408ab8864dde0235f"

def sha_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: pathlib.Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def walk(value: Any, path=()):
    yield path, value
    if isinstance(value, dict):
        for key, child in value.items():
            yield from walk(child, path + (str(key),))
    elif isinstance(value, list):
        for idx, child in enumerate(value):
            yield from walk(child, path + (str(idx),))

def shape(value: Any, depth=0, max_depth=5):
    if depth >= max_depth:
        return type(value).__name__
    if isinstance(value, dict):
        return {
            str(key): shape(child, depth + 1, max_depth)
            for key, child in list(value.items())[:80]
        }
    if isinstance(value, list):
        return {
            "type": "list",
            "length": len(value),
            "sample": [
                shape(child, depth + 1, max_depth)
                for child in value[:3]
            ],
        }
    return type(value).__name__

def candidate_paths():
    seen = set()
    patterns = (
        "*latest*snapshot*manifest*.json",
        "*snapshot*manifest*.json",
        "*latest*manifest*.json",
    )
    for base in (P / "outputs" / "diagnostics", P / "cache"):
        if not base.exists():
            continue
        for pattern in patterns:
            for path in base.rglob(pattern):
                path = path.resolve()
                if path in seen:
                    continue
                seen.add(path)
                yield path
    scanned = 0
    for base in (P / "outputs" / "diagnostics",):
        if not base.exists():
            continue
        for path in base.rglob("*.json"):
            path = path.resolve()
            if path in seen:
                continue
            try:
                if path.stat().st_size > 5_000_000:
                    continue
            except OSError:
                continue
            seen.add(path)
            yield path
            scanned += 1
            if scanned >= 5000:
                return

if os.environ.get("CUDA_VISIBLE_DEVICES", "") != "":
    raise RuntimeError("CUDA must be hidden")

r20 = load(R20_MANIFEST)
r21 = load(R21_PLAN)
root_snapshots = r20.get("root_snapshots")
if not isinstance(root_snapshots, dict) or len(root_snapshots) != 10:
    raise RuntimeError("R20 root snapshot inventory differs")
root_ids = set(root_snapshots)
if TARGET_ROOT not in root_ids:
    raise RuntimeError("target diagnostic root absent")

spec = importlib.util.spec_from_file_location(
    "_r46_canary_wrapper_schema_forensic", CANARY_WRAPPER
)
if spec is None or spec.loader is None:
    raise RuntimeError("cannot import canary wrapper")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

loader = getattr(module, "_r46_load_latest_snapshot_manifest", None)
if loader is None:
    raise RuntimeError("latest snapshot loader missing")

loader_source = inspect.getsource(loader)
loader_source_lines = [
    {"line": lineno, "text": line}
    for lineno, line in enumerate(loader_source.splitlines(), 1)
]

loader_tree = ast.parse(loader_source)
literal_keys = []
subscript_sites = []
for node in ast.walk(loader_tree):
    if isinstance(node, ast.Subscript):
        try:
            key = ast.literal_eval(node.slice)
        except Exception:
            key = None
        if isinstance(key, str):
            literal_keys.append(key)
            subscript_sites.append({
                "line": getattr(node, "lineno", None),
                "key": key,
                "text": ast.get_source_segment(loader_source, node)
                    or ast.unparse(node),
            })
literal_keys = sorted(set(literal_keys))

successful = []
failures = []
for path in candidate_paths():
    try:
        docs, wave, reported_sha = loader(path)
    except Exception as error:
        if len(failures) < 120:
            failures.append({
                "path": str(path),
                "error": f"{type(error).__name__}:{error}",
            })
        continue
    roots = set(str(key) for key in docs)
    successful.append({
        "path": str(path),
        "sha256": sha_file(path),
        "wave_index": int(wave),
        "loader_reported_sha256": str(reported_sha),
        "root_count": len(roots),
        "same_root_inventory": roots == root_ids,
    })

same_root = [
    row for row in successful
    if row["same_root_inventory"] and row["root_count"] == 10
]
if not same_root:
    raise RuntimeError("no same-root wrapper-compatible manifest found")

def score(row):
    path = pathlib.Path(row["path"])
    wave = int(row["wave_index"])
    try:
        mtime = path.stat().st_mtime
    except OSError:
        mtime = 0.0
    return (wave if wave <= 3 else -1000 - wave, mtime)

same_root.sort(key=score, reverse=True)
chosen = same_root[0]
chosen_path = pathlib.Path(chosen["path"]).resolve()
chosen_doc = load(chosen_path)
chosen_docs, chosen_wave, _ = loader(chosen_path)

target_meta = root_snapshots[TARGET_ROOT]
target_old_doc = chosen_docs[TARGET_ROOT]

# All locations in the manifest structurally associated with TARGET_ROOT.
target_locations = []
for path, value in walk(chosen_doc):
    path_text = ".".join(path)
    contains_target_in_path = TARGET_ROOT in path
    contains_target_in_value = (
        isinstance(value, str) and TARGET_ROOT in value
    )
    is_interesting_scalar = isinstance(value, (str, int, float, bool)) or value is None
    if (contains_target_in_path or contains_target_in_value) and is_interesting_scalar:
        target_locations.append({
            "path": path_text,
            "value": value,
            "value_type": type(value).__name__,
        })

# Records/dicts that contain root_id == TARGET_ROOT.
target_records = []
for path, value in walk(chosen_doc):
    if isinstance(value, dict) and str(value.get("root_id", "")) == TARGET_ROOT:
        target_records.append({
            "path": ".".join(path),
            "keys": sorted(str(key) for key in value.keys()),
            "record": value,
        })

# Root-keyed maps at any depth.
root_keyed_maps = []
for path, value in walk(chosen_doc):
    if not isinstance(value, dict):
        continue
    keys = set(str(key) for key in value)
    if keys == root_ids:
        sample = value[TARGET_ROOT]
        root_keyed_maps.append({
            "path": ".".join(path),
            "sample_type": type(sample).__name__,
            "sample_value": sample,
        })

# Compare the old loaded snapshot to the new migrated snapshot.
new_snapshot_path = pathlib.Path(target_meta["path"]).resolve()
new_snapshot_doc = load(new_snapshot_path)

old_snapshot_summary = {
    "path_unknown_from_loader_doc": True,
    "root_id": str(target_old_doc.get("root_id")),
    "wave_index": int(target_old_doc.get("wave_index", -1)),
    "snapshot_fingerprint": str(target_old_doc.get("snapshot_fingerprint")),
    "static_geometry_fingerprint":
        target_old_doc.get("static_geometry_fingerprint"),
}
new_snapshot_summary = {
    "path": str(new_snapshot_path),
    "sha256": sha_file(new_snapshot_path),
    "root_id": str(new_snapshot_doc.get("root_id")),
    "wave_index": int(new_snapshot_doc.get("wave_index", -1)),
    "snapshot_fingerprint": str(new_snapshot_doc.get("snapshot_fingerprint")),
    "static_geometry_fingerprint":
        str(new_snapshot_doc.get("static_geometry_fingerprint")),
}

# Extract loader lines around SHA validation.
sha_lines = []
for idx, line in enumerate(loader_source.splitlines(), 1):
    if any(token in line.lower() for token in (
        "sha", "snapshot", "root_id", "cache_path", "path"
    )):
        sha_lines.append({
            "line": idx,
            "text": line,
        })

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r22-r3-manifest-schema-forensic-v1",
    "audit_mode": "READ_ONLY_WRAPPER_MANIFEST_SCHEMA_FORENSIC_NO_GPU_NO_GUARD",
    "classification": "LATEST_SNAPSHOT_MANIFEST_SCHEMA_AND_SHA_VALIDATION_PATH_DISCOVERED",
    "next_action": "R46_R14_R4_R3_R3_R6_R22_R4_BUILD_COMMAND_FROM_EXACT_MANIFEST_SCHEMA",
    "checks": {
        "cuda_hidden": True,
        "gpu_not_executed": True,
        "search_not_executed": True,
        "guard_not_consumed": True,
        "wrapper_loader_found": True,
        "same_root_wrapper_manifest_found": True,
        "chosen_manifest_loader_accepts": True,
        "chosen_manifest_root_count_10": len(chosen_docs) == 10,
        "target_root_present": TARGET_ROOT in chosen_docs,
        "new_migrated_snapshot_exists": new_snapshot_path.is_file(),
        "new_migrated_snapshot_sha_exact":
            sha_file(new_snapshot_path) == str(target_meta["sha256"]),
    },
    "loader_source": loader_source,
    "loader_source_lines": loader_source_lines,
    "loader_literal_subscript_keys": literal_keys,
    "loader_subscript_sites": subscript_sites,
    "loader_sha_related_lines": sha_lines,
    "successful_manifest_count": len(successful),
    "same_root_manifest_count": len(same_root),
    "successful_manifests": successful[:100],
    "manifest_failures_sample": failures,
    "chosen_manifest": chosen,
    "chosen_manifest_top_level_keys":
        sorted(str(key) for key in chosen_doc.keys()),
    "chosen_manifest_shape": shape(chosen_doc),
    "target_root_manifest_locations": target_locations,
    "target_root_records": target_records,
    "root_keyed_maps": root_keyed_maps,
    "target_old_loaded_snapshot_summary": old_snapshot_summary,
    "target_new_migrated_snapshot_summary": new_snapshot_summary,
    "target_new_meta": target_meta,
    "source_modified": False,
    "production_cache_modified": False,
    "gpu_used": False,
    "search_executed": False,
    "guard_consumed": False,
    "replay_modified": False,
    "training_started": False,
}
print(json.dumps(report, indent=2, sort_keys=True))
PY_AUDIT
then
  fail 30 "R22_R3_SCHEMA_FORENSIC_FAILED"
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

print("SUCCESSFUL_MANIFEST_COUNT=" + str(d["successful_manifest_count"]))
print("SAME_ROOT_MANIFEST_COUNT=" + str(d["same_root_manifest_count"]))

c = d["chosen_manifest"]
print(
    "CHOSEN_MANIFEST "
    f"path={c['path']} sha={c['sha256']} wave={c['wave_index']} "
    f"root_count={c['root_count']}"
)
print(
    "CHOSEN_TOP_LEVEL_KEYS="
    + json.dumps(d["chosen_manifest_top_level_keys"])
)
print(
    "LOADER_LITERAL_KEYS="
    + json.dumps(d["loader_literal_subscript_keys"])
)

for row in d["loader_sha_related_lines"]:
    print(
        "LOADER_SHA_LINE "
        f"line={row['line']} text={row['text']}"
    )

for row in d["root_keyed_maps"]:
    print(
        "ROOT_KEYED_MAP "
        f"path={row['path']} sample_type={row['sample_type']} "
        f"sample_value={json.dumps(row['sample_value'], sort_keys=True)}"
    )

for row in d["target_root_records"]:
    print(
        "TARGET_ROOT_RECORD "
        f"path={row['path']} keys={json.dumps(row['keys'])} "
        f"record={json.dumps(row['record'], sort_keys=True)}"
    )

for row in d["target_root_manifest_locations"]:
    print(
        "TARGET_LOCATION "
        f"path={row['path']} type={row['value_type']} "
        f"value={json.dumps(row['value'])}"
    )

print(
    "OLD_LOADED_SNAPSHOT="
    + json.dumps(d["target_old_loaded_snapshot_summary"], sort_keys=True)
)
print(
    "NEW_MIGRATED_SNAPSHOT="
    + json.dumps(d["target_new_migrated_snapshot_summary"], sort_keys=True)
)
print(
    "NEW_MIGRATED_META="
    + json.dumps(d["target_new_meta"], sort_keys=True)
)
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R22_R3_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_WRAPPER_MANIFEST_SCHEMA_FORENSIC_NO_GPU_NO_GUARD"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "GUARD_CONSUMED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |SUCCESSFUL_MANIFEST_COUNT|SAME_ROOT_MANIFEST_COUNT|CHOSEN_MANIFEST |CHOSEN_TOP_LEVEL_KEYS|LOADER_LITERAL_KEYS|LOADER_SHA_LINE |ROOT_KEYED_MAP |TARGET_ROOT_RECORD |TARGET_LOCATION |OLD_LOADED_SNAPSHOT|NEW_MIGRATED_SNAPSHOT|NEW_MIGRATED_META)' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
