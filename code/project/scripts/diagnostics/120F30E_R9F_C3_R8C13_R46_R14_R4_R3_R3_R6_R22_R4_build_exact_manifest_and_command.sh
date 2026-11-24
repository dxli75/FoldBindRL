#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R22_R4"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_build_exact_manifest_and_command_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r22_r4_command_build.json"
LATEST_MANIFEST="$OUT/wave3_migrated_latest_snapshot_manifest.json"
COMMAND_PLAN="$OUT/wave4_gpu3_exactly_once_command_plan.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r22_r4_details.txt"

CANARY_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"

EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_EXECUTOR_SHA="3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA="7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA="509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_R20_MANIFEST_SHA="064a1b8dbace5d686934bb5b3fb90e1c8fdefc5add0d7d40640fc3f86384d8dc"
EXPECTED_R21_PLAN_SHA="73bf55878968f24e8118c1bebbea375c6d89b22f037990e9a948749a1582abe1"
EXPECTED_R21_PLAN_FP="a07e9c49e66bb8291e7770749a529fd96c41edb2e93914eba3e6cc7484d41702"
EXPECTED_R21_EXEC_ID_FP="ae63fb9328dd24c81de6311e0ca35346121dd0f83e746a18ff5ae7f4cc543b56"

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
R22_R3_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R22_R3_audit_latest_snapshot_manifest_schema_*')"
R10_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R10_execute_visit_authority_gpu3_canary_*')"

[ -n "$R20_DIR" ] && [ -d "$R20_DIR" ] || fail 2 "R20_DIR_NOT_FOUND"
[ -n "$R21_DIR" ] && [ -d "$R21_DIR" ] || fail 2 "R21_DIR_NOT_FOUND"
[ -n "$R22_R3_DIR" ] && [ -d "$R22_R3_DIR" ] || fail 2 "R22_R3_DIR_NOT_FOUND"
[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"

R20_MANIFEST="$R20_DIR/wave3_frontier_migrated_snapshot_manifest.json"
R21_REPORT="$R21_DIR/r46_r14_r4_r3_r3_r6_r21_wave4_canary_audit.json"
R21_PLAN="$R21_DIR/wave4_nonrepeating_frontier_canary_plan.json"
R22_R3_REPORT="$R22_R3_DIR/r46_r14_r4_r3_r3_r6_r22_r3_manifest_schema.json"
R10_PRE="$R10_DIR/pre_execution_state.json"
R10_POST="$R10_DIR/post_execution_audit.json"
R10_LOG="$R10_DIR/visit_authority_gpu3_canary.log"

for f in "$R20_MANIFEST" "$R21_REPORT" "$R21_PLAN" "$R22_R3_REPORT" \
         "$R10_PRE" "$R10_POST" "$CANARY_WRAPPER" "$FORMAL_RUNNER" \
         "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$CANARY_WRAPPER" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"
[ "$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')" = "$EXPECTED_FORMAL_SHA" ] || fail 2 "FORMAL_SHA_DIFFERS"
[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] || fail 2 "SEARCH_SHA_DIFFERS"
[ "$(sha256sum "$R20_MANIFEST" | awk '{print $1}')" = "$EXPECTED_R20_MANIFEST_SHA" ] || fail 2 "R20_MANIFEST_SHA_DIFFERS"
[ "$(sha256sum "$R21_PLAN" | awk '{print $1}')" = "$EXPECTED_R21_PLAN_SHA" ] || fail 2 "R21_PLAN_SHA_DIFFERS"

if ! CUDA_VISIBLE_DEVICES="" \
     PYTHONPATH="$PROJECT/src:$PROJECT" \
     "$PYTHON" - \
       "$PROJECT" "$R20_MANIFEST" "$R21_REPORT" "$R21_PLAN" "$R22_R3_REPORT" \
       "$R10_PRE" "$R10_POST" "$R10_LOG" "$CANARY_WRAPPER" "$FORMAL_RUNNER" \
       "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$LATEST_MANIFEST" "$COMMAND_PLAN" \
       >"$REPORT" <<'PY_BUILD'
from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import pathlib
import re
import shlex
import sys
from collections import defaultdict
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R20_MANIFEST = pathlib.Path(sys.argv[2]).resolve()
R21_REPORT = pathlib.Path(sys.argv[3]).resolve()
R21_PLAN = pathlib.Path(sys.argv[4]).resolve()
R22_R3_REPORT = pathlib.Path(sys.argv[5]).resolve()
R10_PRE = pathlib.Path(sys.argv[6]).resolve()
R10_POST = pathlib.Path(sys.argv[7]).resolve()
R10_LOG = pathlib.Path(sys.argv[8]).resolve()
CANARY_WRAPPER = pathlib.Path(sys.argv[9]).resolve()
FORMAL_RUNNER = pathlib.Path(sys.argv[10]).resolve()
EXECUTOR = pathlib.Path(sys.argv[11]).resolve()
SNAPSHOT = pathlib.Path(sys.argv[12]).resolve()
SEARCH = pathlib.Path(sys.argv[13]).resolve()
LATEST_MANIFEST = pathlib.Path(sys.argv[14]).resolve()
COMMAND_PLAN = pathlib.Path(sys.argv[15]).resolve()

EXPECTED_CANARY_SHA = "0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA = "f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_EXECUTOR_SHA = "3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA = "7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA = "509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_R20_MANIFEST_SHA = "064a1b8dbace5d686934bb5b3fb90e1c8fdefc5add0d7d40640fc3f86384d8dc"
EXPECTED_R21_PLAN_SHA = "73bf55878968f24e8118c1bebbea375c6d89b22f037990e9a948749a1582abe1"
EXPECTED_R21_PLAN_FP = "a07e9c49e66bb8291e7770749a529fd96c41edb2e93914eba3e6cc7484d41702"
EXPECTED_R21_EXEC_ID_FP = "ae63fb9328dd24c81de6311e0ca35346121dd0f83e746a18ff5ae7f4cc543b56"

REQUIRED_ARGS = (
    "--project-root",
    "--target-id",
    "--backup-commit",
    "--source-wave-manifest",
    "--search-workplan",
    "--packing-root-artifact",
    "--context-artifact",
    "--verified-context-artifact",
    "--packing-feature-artifact",
    "--field-artifact",
    "--rotamer-index-artifact",
    "--geometry-audit",
    "--scaffold-root",
    "--receptor",
    "--latest-snapshot-manifest",
)
OPTIONAL_ARGS = (
    "--historical-task-workplan",
    "--historical-backup-commit",
)
PATH_ARGS = {
    "--project-root",
    "--backup-commit",
    "--source-wave-manifest",
    "--search-workplan",
    "--historical-task-workplan",
    "--historical-backup-commit",
    "--packing-root-artifact",
    "--context-artifact",
    "--verified-context-artifact",
    "--packing-feature-artifact",
    "--field-artifact",
    "--rotamer-index-artifact",
    "--geometry-audit",
    "--scaffold-root",
    "--receptor",
    "--latest-snapshot-manifest",
}
OVERRIDE_ARGS = {
    "--physical-gpu-id": "3",
    "--simulations-per-root": "1",
    "--inference-batch-size": "16",
    "--terminal-candidate-budget": "16",
    "--maximum-candidates-per-root": "2",
    "--on-demand-candidate-limit": "8",
    "--on-demand-cumulative-probability": "0.95",
}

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

def fp(value: Any) -> str:
    return hashlib.sha256(canonical_bytes(value)).hexdigest()

def walk(value: Any, path=()):
    if isinstance(value, dict):
        for key, child in value.items():
            yield path + (str(key),), child
            yield from walk(child, path + (str(key),))
    elif isinstance(value, list):
        for idx, child in enumerate(value):
            yield path + (str(idx),), child
            yield from walk(child, path + (str(idx),))

def norm_key(value: str) -> str:
    return value.lower().replace("-", "_")

def shell_variables(text: str) -> dict[str, str]:
    variables = {
        "PROJECT": str(P),
        "PROJECT_ROOT": str(P),
        "PWD": str(P),
    }
    assignments = re.compile(
        r'(?m)^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)='
        r'([^\n#]+?)\s*$'
    )
    raw = {}
    for match in assignments.finditer(text):
        name = match.group(1)
        value = match.group(2).strip()
        try:
            parsed = shlex.split(value, comments=False, posix=True)
            if len(parsed) == 1:
                value = parsed[0]
        except Exception:
            value = value.strip("'\"")
        raw[name] = value

    def expand(value: str) -> str:
        result = value
        for _ in range(12):
            before = result
            result = re.sub(
                r'\$\{([A-Za-z_][A-Za-z0-9_]*)\}',
                lambda m: variables.get(m.group(1), m.group(0)),
                result,
            )
            result = re.sub(
                r'\$([A-Za-z_][A-Za-z0-9_]*)',
                lambda m: variables.get(m.group(1), m.group(0)),
                result,
            )
            if result == before:
                break
        return result

    for _ in range(12):
        changed = False
        for name, value in raw.items():
            expanded = expand(value)
            if variables.get(name) != expanded:
                variables[name] = expanded
                changed = True
        if not changed:
            break
    return variables

def expand_token(value: str, variables: dict[str, str]) -> str:
    result = value
    for _ in range(12):
        before = result
        result = re.sub(
            r'\$\{([A-Za-z_][A-Za-z0-9_]*)\}',
            lambda m: variables.get(m.group(1), m.group(0)),
            result,
        )
        result = re.sub(
            r'\$([A-Za-z_][A-Za-z0-9_]*)',
            lambda m: variables.get(m.group(1), m.group(0)),
            result,
        )
        if result == before:
            break
    return result

def invocation_maps(text: str):
    variables = shell_variables(text)
    joined = text.replace("\\\n", " ")
    maps = []
    wrapper_name = CANARY_WRAPPER.name

    # Parse full command lines containing the wrapper after continuation join.
    for line in joined.splitlines():
        if wrapper_name not in line:
            continue
        try:
            tokens = shlex.split(line, comments=False, posix=True)
        except Exception:
            continue
        tokens = [expand_token(token, variables) for token in tokens]
        amap = {}
        for idx, token in enumerate(tokens):
            if not token.startswith("--"):
                continue
            if token == "--write":
                amap[token] = True
                continue
            if idx + 1 < len(tokens):
                amap[token] = tokens[idx + 1]
        if amap:
            maps.append(amap)

    # Independently extract per-argument assignments from the whole script.
    amap = {}
    for arg in REQUIRED_ARGS + OPTIONAL_ARGS:
        pattern = re.compile(
            re.escape(arg) + r'\s+([^\s\\]+)'
        )
        matches = pattern.findall(joined)
        if matches:
            value = matches[-1].strip("'\"")
            amap[arg] = expand_token(value, variables)
    if amap:
        maps.append(amap)
    return maps

def candidate_text_sources():
    seen = set()

    direct = [R10_LOG, R10_PRE, R10_POST]
    for path in direct:
        if path.is_file() and path not in seen:
            seen.add(path)
            yield path

    for base in (
        P / "scripts" / "diagnostics",
        P / "outputs" / "diagnostics",
    ):
        if not base.exists():
            continue
        for pattern in ("*.sh", "*.py", "*.txt", "*.log"):
            for path in base.rglob(pattern):
                try:
                    if path.stat().st_size > 5_000_000:
                        continue
                    text = path.read_text(encoding="utf-8", errors="ignore")
                except Exception:
                    continue
                if CANARY_WRAPPER.name not in text:
                    continue
                path = path.resolve()
                if path in seen:
                    continue
                seen.add(path)
                yield path

def json_arg_candidates(documents, arg: str):
    wanted = norm_key(arg.lstrip("-"))
    hits = []
    for label, doc in documents:
        for path, value in walk(doc):
            if not path:
                continue
            if norm_key(path[-1]) != wanted:
                continue
            if isinstance(value, (str, int, float)):
                hits.append((label, ".".join(path), str(value)))
    return hits

if os.environ.get("CUDA_VISIBLE_DEVICES", "") != "":
    raise RuntimeError("CUDA must be hidden for R22_R4")

for path, expected, label in (
    (CANARY_WRAPPER, EXPECTED_CANARY_SHA, "canary wrapper"),
    (FORMAL_RUNNER, EXPECTED_FORMAL_SHA, "formal runner"),
    (EXECUTOR, EXPECTED_EXECUTOR_SHA, "executor"),
    (SNAPSHOT, EXPECTED_SNAPSHOT_SHA, "snapshot"),
    (SEARCH, EXPECTED_SEARCH_SHA, "search"),
    (R20_MANIFEST, EXPECTED_R20_MANIFEST_SHA, "R20 manifest"),
    (R21_PLAN, EXPECTED_R21_PLAN_SHA, "R21 plan"),
):
    if sha_file(path) != expected:
        raise RuntimeError(f"{label} SHA differs")

r20 = load(R20_MANIFEST)
r21_report = load(R21_REPORT)
r21_plan = load(R21_PLAN)
r22r3 = load(R22_R3_REPORT)
r10_pre = load(R10_PRE)
r10_post = load(R10_POST)

if r22r3.get("classification") != (
    "LATEST_SNAPSHOT_MANIFEST_SCHEMA_AND_SHA_VALIDATION_PATH_DISCOVERED"
):
    raise RuntimeError("R22_R3 classification differs")
if str(r21_plan.get("plan_fingerprint")) != EXPECTED_R21_PLAN_FP:
    raise RuntimeError("R21 plan fingerprint differs")
if str((r21_report.get("canary_plan") or {}).get(
    "execution_identity_fingerprint"
)) != EXPECTED_R21_EXEC_ID_FP:
    raise RuntimeError("R21 execution identity fingerprint differs")

root_snapshots = r20.get("root_snapshots")
if not isinstance(root_snapshots, dict) or len(root_snapshots) != 10:
    raise RuntimeError("R20 root snapshot inventory differs")

# ------------------------------------------------------------------
# Exact latest-snapshot manifest: built from scratch from the schema that
# R22_R3 proved the wrapper loader actually reads.
# ------------------------------------------------------------------
root_records = {}
for root_id, meta in sorted(root_snapshots.items()):
    path = pathlib.Path(meta["path"]).resolve()
    if not path.is_file():
        raise RuntimeError(f"migrated snapshot missing: {root_id}")
    observed_sha = sha_file(path)
    if observed_sha != str(meta["sha256"]):
        raise RuntimeError(f"migrated snapshot SHA differs: {root_id}")

    snapshot_doc = load(path)
    if int(snapshot_doc.get("wave_index", -1)) != 3:
        raise RuntimeError(f"migrated snapshot wave differs: {root_id}")

    root_records[str(root_id)] = {
        "path": str(path),
        "sha256": observed_sha,
        "snapshot_fingerprint": str(snapshot_doc["snapshot_fingerprint"]),
        "wave_index": 3,
        "checkpoint_sha256": str(snapshot_doc["checkpoint_sha256"]),
        "search_workplan_sha256": str(
            snapshot_doc["search_workplan_sha256"]
        ),
    }

old_manifest_path = pathlib.Path(
    r22r3["chosen_manifest"]["path"]
).resolve()
old_manifest = load(old_manifest_path)

exact_manifest = {
    "contract": "r46-r14-latest-snapshot-canary-manifest-v1",
    "source_wave_index": 3,
    "expected_next_wave_index": 4,
    "root_count": 10,
    "root_snapshots": root_records,
    "original_continuation_runner_sha256": str(
        old_manifest.get(
            "original_continuation_runner_sha256",
            sha_file(FORMAL_RUNNER),
        )
    ),
    "patched_resumable_search_wave_sha256": sha_file(SEARCH),
}
LATEST_MANIFEST.write_text(
    json.dumps(exact_manifest, indent=2, sort_keys=True),
    encoding="utf-8",
)

# The actual production canary wrapper loader validates the exact manifest.
spec = importlib.util.spec_from_file_location(
    "_r46_canary_wrapper_exact_manifest_validation",
    CANARY_WRAPPER,
)
if spec is None or spec.loader is None:
    raise RuntimeError("cannot import canary wrapper")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
loader = getattr(module, "_r46_load_latest_snapshot_manifest", None)
if loader is None:
    raise RuntimeError("canary wrapper manifest loader unavailable")

docs_by_root, manifest_wave_index, loader_manifest_sha = loader(
    LATEST_MANIFEST
)
if int(manifest_wave_index) != 3:
    raise RuntimeError("exact latest manifest source wave differs")
if set(str(key) for key in docs_by_root) != set(root_records):
    raise RuntimeError("exact latest manifest root inventory differs")

for root_id, doc in sorted(docs_by_root.items()):
    meta = root_snapshots[root_id]
    if int(doc["wave_index"]) != 3:
        raise RuntimeError(f"wrapper-loaded wave differs: {root_id}")
    if str(doc.get("static_geometry_fingerprint")) != str(
        meta["static_geometry_fingerprint"]
    ):
        raise RuntimeError(f"wrapper-loaded geometry differs: {root_id}")
    selected = [
        row for row in doc["nodes"]
        if str(row.get("node_id")) == str(meta["selected_node_id"])
    ]
    if len(selected) != 1:
        raise RuntimeError(f"selected node missing: {root_id}")
    if len(selected[0].get("provider_rejected_actions") or []) != 8:
        raise RuntimeError(f"selected rejected frontier differs: {root_id}")

# ------------------------------------------------------------------
# Recover the remaining CLI values from prior successful canary execution.
# ------------------------------------------------------------------
resolved = {
    "--project-root": str(P),
    "--target-id": "pdl1_generic_v1",
    "--latest-snapshot-manifest": str(LATEST_MANIFEST),
}
resolution_source = {
    "--project-root": "frozen-project-root",
    "--target-id": "frozen-target",
    "--latest-snapshot-manifest": "R22_R4-exact-schema",
}
candidate_maps = []
for source_path in candidate_text_sources():
    try:
        text = source_path.read_text(
            encoding="utf-8", errors="ignore"
        )
    except Exception:
        continue
    for amap in invocation_maps(text):
        coverage = sum(
            arg in amap for arg in REQUIRED_ARGS + OPTIONAL_ARGS
        )
        candidate_maps.append({
            "source": str(source_path),
            "coverage": coverage,
            "args": amap,
        })

candidate_maps.sort(
    key=lambda row: (-row["coverage"], row["source"])
)

# Highest-coverage historical invocation wins, but only for unresolved args.
for row in candidate_maps:
    for arg, value in row["args"].items():
        if arg in resolved or arg not in REQUIRED_ARGS + OPTIONAL_ARGS:
            continue
        if value is True:
            continue
        resolved[arg] = str(value)
        resolution_source[arg] = "historical-cli:" + row["source"]

# Fallback to exact JSON keys in R10 evidence.
documents = (
    ("r10_pre", r10_pre),
    ("r10_post", r10_post),
)
for arg in REQUIRED_ARGS + OPTIONAL_ARGS:
    if arg in resolved:
        continue
    hits = json_arg_candidates(documents, arg)
    values = sorted(set(value for _, _, value in hits))
    if len(values) == 1:
        resolved[arg] = values[0]
        resolution_source[arg] = "r10-json:" + ",".join(
            sorted(set(label for label, _, _ in hits))
        )

# A final targeted text scan may recover args from scripts written as arrays.
for arg in REQUIRED_ARGS + OPTIONAL_ARGS:
    if arg in resolved:
        continue
    values = []
    for row in candidate_maps:
        value = row["args"].get(arg)
        if isinstance(value, str):
            values.append((row["source"], value))
    unique = {}
    for source, value in values:
        unique.setdefault(value, []).append(source)
    if len(unique) == 1:
        value, sources = next(iter(unique.items()))
        resolved[arg] = value
        resolution_source[arg] = (
            "unique-historical-cli:" + ",".join(sources[:5])
        )

missing = [arg for arg in REQUIRED_ARGS if arg not in resolved]
if missing:
    raise RuntimeError(
        "required canary CLI values unresolved: " + ",".join(missing)
    )

# Resolve and verify path-valued args.
for arg in list(resolved):
    if arg not in PATH_ARGS:
        continue
    path = pathlib.Path(resolved[arg])
    if not path.is_absolute():
        path = (P / path).resolve()
    if not path.exists():
        raise RuntimeError(
            f"resolved CLI path does not exist: {arg}={path}"
        )
    resolved[arg] = str(path)

# Drop optional historical inputs only if invalid; required values may not drop.
for arg in OPTIONAL_ARGS:
    if arg not in resolved:
        continue
    path = pathlib.Path(resolved[arg])
    if not path.exists():
        resolved.pop(arg, None)
        resolution_source.pop(arg, None)

ordered_args = [
    "--project-root",
    "--target-id",
    "--backup-commit",
    "--source-wave-manifest",
    "--search-workplan",
    "--historical-task-workplan",
    "--historical-backup-commit",
    "--packing-root-artifact",
    "--context-artifact",
    "--verified-context-artifact",
    "--packing-feature-artifact",
    "--field-artifact",
    "--rotamer-index-artifact",
    "--geometry-audit",
    "--scaffold-root",
    "--receptor",
]

argv = [
    str(pathlib.Path(sys.executable).resolve()),
    str(CANARY_WRAPPER),
]
for arg in ordered_args:
    if arg in resolved:
        argv.extend([arg, resolved[arg]])
for arg, value in OVERRIDE_ARGS.items():
    argv.extend([arg, value])
argv.append("--write")
argv.extend([
    "--latest-snapshot-manifest",
    str(LATEST_MANIFEST),
])

command_core = {
    "contract": "r46-r14-wave4-gpu3-exactly-once-command-v1",
    "execution_status": "FROZEN_NOT_EXECUTED",
    "r21_plan_sha256": sha_file(R21_PLAN),
    "r21_plan_fingerprint": EXPECTED_R21_PLAN_FP,
    "r21_execution_identity_fingerprint": EXPECTED_R21_EXEC_ID_FP,
    "canary_wrapper_sha256": sha_file(CANARY_WRAPPER),
    "latest_snapshot_manifest_path": str(LATEST_MANIFEST),
    "latest_snapshot_manifest_sha256": sha_file(LATEST_MANIFEST),
    "wrapper_manifest_loader_sha256": str(loader_manifest_sha),
    "source_wave_index": 3,
    "expected_output_wave_index": 4,
    "physical_gpu_index": 3,
    "expected_gpu_uuid": str(r21_plan["expected_gpu_uuid"]),
    "simulations_per_root": 1,
    "argv": argv,
}
command_fingerprint = fp(command_core)

command_plan = {
    **command_core,
    "command_fingerprint": command_fingerprint,
    "guard_contract": {
        "guard_not_consumed_by_r22_r4": True,
        "r23_must_atomically_create_guard_before_process_launch": True,
        "guard_fingerprint": command_fingerprint,
        "rerun_after_guard_creation_forbidden": True,
    },
    "resolved_argument_sources": resolution_source,
}
COMMAND_PLAN.write_text(
    json.dumps(command_plan, indent=2, sort_keys=True),
    encoding="utf-8",
)

guard_candidates = [
    P / "cache" / "exactly_once_gpu_command_guards"
      / f"{command_fingerprint}.json",
    P / "outputs" / "diagnostics"
      / "exactly_once_gpu_command_guards"
      / f"{command_fingerprint}.json",
]
preexisting_guards = [
    str(path) for path in guard_candidates if path.exists()
]
if preexisting_guards:
    raise RuntimeError(
        "new command fingerprint already guarded: "
        + ",".join(preexisting_guards)
    )

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r22-r4-command-build-v1",
    "audit_mode": (
        "READ_ONLY_EXACT_MANIFEST_COMMAND_FREEZE_NO_GPU_NO_GUARD"
    ),
    "classification": (
        "WAVE4_GPU3_EXACTLY_ONCE_COMMAND_FROZEN_FROM_EXACT_MANIFEST_SCHEMA"
    ),
    "next_action": (
        "R46_R14_R4_R3_R3_R6_R23_EXECUTE_FROZEN_WAVE4_GPU3_COMMAND_ONCE"
    ),
    "checks": {
        "r22_r3_schema_used_exactly": True,
        "exact_manifest_contract_correct": (
            exact_manifest["contract"]
            == "r46-r14-latest-snapshot-canary-manifest-v1"
        ),
        "exact_manifest_root_count_10": len(root_records) == 10,
        "exact_manifest_source_wave_3": (
            exact_manifest["source_wave_index"] == 3
        ),
        "exact_manifest_expected_next_wave_4": (
            exact_manifest["expected_next_wave_index"] == 4
        ),
        "exact_manifest_rows_path_sha_wave_explicit": all(
            set(("path", "sha256", "wave_index")).issubset(row)
            for row in root_records.values()
        ),
        "wrapper_loader_accepts_exact_manifest": True,
        "wrapper_loaded_root_count_10": len(docs_by_root) == 10,
        "wrapper_loaded_frontier_exact_8_all_10": True,
        "all_required_cli_values_resolved": not missing,
        "all_required_cli_paths_exist": True,
        "command_simulations_per_root_exact_1": (
            argv[argv.index("--simulations-per-root") + 1] == "1"
        ),
        "command_physical_gpu_exact_3": (
            argv[argv.index("--physical-gpu-id") + 1] == "3"
        ),
        "command_write_enabled": "--write" in argv,
        "command_latest_manifest_exact": (
            argv[argv.index("--latest-snapshot-manifest") + 1]
            == str(LATEST_MANIFEST)
        ),
        "command_fingerprint_frozen": len(command_fingerprint) == 64,
        "command_guard_not_preexisting": not preexisting_guards,
        "guard_not_consumed": True,
        "gpu_hidden": os.environ.get("CUDA_VISIBLE_DEVICES", "") == "",
        "gpu_not_executed": True,
        "search_not_executed": True,
    },
    "exact_latest_snapshot_manifest": {
        "path": str(LATEST_MANIFEST),
        "sha256": sha_file(LATEST_MANIFEST),
        "loader_reported_sha256": str(loader_manifest_sha),
        "source_wave_index": int(manifest_wave_index),
        "root_count": len(docs_by_root),
    },
    "historical_cli_candidates": candidate_maps[:30],
    "resolved_argument_sources": resolution_source,
    "command_plan": {
        "path": str(COMMAND_PLAN),
        "sha256": sha_file(COMMAND_PLAN),
        "command_fingerprint": command_fingerprint,
        "argv": argv,
    },
    "preexisting_guard_paths": preexisting_guards,
    "source_modified": False,
    "formal_runner_modified": False,
    "production_cache_modified": False,
    "gpu_used": False,
    "search_executed": False,
    "guard_consumed": False,
    "replay_modified": False,
    "training_started": False,
}
print(json.dumps(report, indent=2, sort_keys=True))
PY_BUILD
then
  fail 30 "R22_R4_EXACT_MANIFEST_OR_COMMAND_FREEZE_FAILED"
fi

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY_SUMMARY'
import json
import shlex
import sys

d = json.load(open(sys.argv[1]))

print("CLASSIFICATION=" + d["classification"])
print("NEXT_ACTION=" + d["next_action"])
for key, value in sorted(d["checks"].items()):
    print("CHECK %s=%s" % (key, str(bool(value)).lower()))

m = d["exact_latest_snapshot_manifest"]
print("LATEST_SNAPSHOT_MANIFEST=" + m["path"])
print("LATEST_SNAPSHOT_MANIFEST_SHA256=" + m["sha256"])
print(
    "LATEST_SNAPSHOT_MANIFEST_LOADER_SHA256="
    + m["loader_reported_sha256"]
)
print(
    "LATEST_SNAPSHOT_MANIFEST_WAVE="
    + str(m["source_wave_index"])
)
print(
    "LATEST_SNAPSHOT_MANIFEST_ROOT_COUNT="
    + str(m["root_count"])
)

c = d["command_plan"]
print("COMMAND_PLAN=" + c["path"])
print("COMMAND_PLAN_SHA256=" + c["sha256"])
print("COMMAND_FINGERPRINT=" + c["command_fingerprint"])
print("COMMAND_ARGV=" + shlex.join(c["argv"]))

for arg, source in sorted(d["resolved_argument_sources"].items()):
    print(f"ARG_SOURCE arg={arg} source={source}")

for row in d["historical_cli_candidates"][:10]:
    print(
        "CLI_CANDIDATE "
        f"coverage={row['coverage']} source={row['source']} "
        f"args={json.dumps(row['args'], sort_keys=True)}"
    )
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R22_R4_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_EXACT_MANIFEST_COMMAND_FREEZE_NO_GPU_NO_GUARD"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "GUARD_CONSUMED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |LATEST_SNAPSHOT_MANIFEST|LATEST_SNAPSHOT_MANIFEST_SHA256|LATEST_SNAPSHOT_MANIFEST_LOADER_SHA256|LATEST_SNAPSHOT_MANIFEST_WAVE|LATEST_SNAPSHOT_MANIFEST_ROOT_COUNT|COMMAND_PLAN|COMMAND_PLAN_SHA256|COMMAND_FINGERPRINT|COMMAND_ARGV|ARG_SOURCE |CLI_CANDIDATE )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
