#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R22_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_build_wave4_exactly_once_command_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r22_command_build.json"
LATEST_MANIFEST="$OUT/wave3_migrated_latest_snapshot_manifest.json"
COMMAND_PLAN="$OUT/wave4_gpu3_exactly_once_command_plan.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r22_details.txt"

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
R10_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R10_execute_visit_authority_gpu3_canary_*')"

[ -n "$R20_DIR" ] && [ -d "$R20_DIR" ] || fail 2 "R20_DIR_NOT_FOUND"
[ -n "$R21_DIR" ] && [ -d "$R21_DIR" ] || fail 2 "R21_DIR_NOT_FOUND"
[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"

R20_MANIFEST="$R20_DIR/wave3_frontier_migrated_snapshot_manifest.json"
R21_REPORT="$R21_DIR/r46_r14_r4_r3_r3_r6_r21_wave4_canary_audit.json"
R21_PLAN="$R21_DIR/wave4_nonrepeating_frontier_canary_plan.json"
R10_PRE="$R10_DIR/pre_execution_state.json"
R10_POST="$R10_DIR/post_execution_audit.json"
R10_LOG="$R10_DIR/visit_authority_gpu3_canary.log"

for f in "$R20_MANIFEST" "$R21_REPORT" "$R21_PLAN" "$R10_PRE" "$R10_POST" \
         "$CANARY_WRAPPER" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$CANARY_WRAPPER" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"
[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] || fail 2 "SEARCH_SHA_DIFFERS"
[ "$(sha256sum "$R20_MANIFEST" | awk '{print $1}')" = "$EXPECTED_R20_MANIFEST_SHA" ] || fail 2 "R20_MANIFEST_SHA_DIFFERS"
[ "$(sha256sum "$R21_PLAN" | awk '{print $1}')" = "$EXPECTED_R21_PLAN_SHA" ] || fail 2 "R21_PLAN_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R20_MANIFEST" "$R21_REPORT" "$R21_PLAN" \
  "$R10_PRE" "$R10_POST" "$R10_LOG" "$CANARY_WRAPPER" \
  "$LATEST_MANIFEST" "$COMMAND_PLAN" \
  >"$REPORT" <<'PY_BUILD'
from __future__ import annotations

import ast
import copy
import hashlib
import importlib.util
import inspect
import json
import os
import pathlib
import re
import shlex
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R20_MANIFEST = pathlib.Path(sys.argv[2]).resolve()
R21_REPORT = pathlib.Path(sys.argv[3]).resolve()
R21_PLAN = pathlib.Path(sys.argv[4]).resolve()
R10_PRE = pathlib.Path(sys.argv[5]).resolve()
R10_POST = pathlib.Path(sys.argv[6]).resolve()
R10_LOG = pathlib.Path(sys.argv[7]).resolve()
CANARY_WRAPPER = pathlib.Path(sys.argv[8]).resolve()
LATEST_MANIFEST = pathlib.Path(sys.argv[9]).resolve()
COMMAND_PLAN = pathlib.Path(sys.argv[10]).resolve()

EXPECTED_CANARY_SHA = "0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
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

def walk_values(value: Any, path=()):
    if isinstance(value, dict):
        for key, child in value.items():
            yield path + (str(key),), child
            yield from walk_values(child, path + (str(key),))
    elif isinstance(value, list):
        for idx, child in enumerate(value):
            yield path + (str(idx),), child
            yield from walk_values(child, path + (str(idx),))

def normalize_key(key: str) -> str:
    return key.lower().replace("-", "_")

def extract_key_candidates(documents, arg: str):
    wanted = normalize_key(arg.lstrip("-"))
    hits = []
    for label, doc in documents:
        for path, value in walk_values(doc):
            if not path:
                continue
            if normalize_key(path[-1]) == wanted and isinstance(
                value, (str, int, float, pathlib.Path)
            ):
                hits.append((label, ".".join(path), str(value)))
    return hits

def _expand_shell_value(value: str, variables: dict[str, str]) -> str:
    result = value
    for _ in range(12):
        before = result
        result = re.sub(
            r"\\$\\{([A-Za-z_][A-Za-z0-9_]*)\\}",
            lambda m: variables.get(m.group(1), m.group(0)),
            result,
        )
        result = re.sub(
            r"\\$([A-Za-z_][A-Za-z0-9_]*)",
            lambda m: variables.get(m.group(1), m.group(0)),
            result,
        )
        if result == before:
            break
    return result


def shell_variables(text: str) -> dict[str, str]:
    variables = {
        "PROJECT": str(P),
        "PROJECT_ROOT": str(P),
        "PWD": str(P),
    }
    assignment = re.compile(
        r"(?m)^\\s*(?:export\\s+)?([A-Za-z_][A-Za-z0-9_]*)="
        r"([^\\n#]+?)\\s*$"
    )
    raw = {}
    for match in assignment.finditer(text):
        name = match.group(1)
        value = match.group(2).strip()
        try:
            parsed = shlex.split(value, comments=False, posix=True)
            if len(parsed) == 1:
                value = parsed[0]
        except Exception:
            value = value.strip("'\\\"")
        raw[name] = value
    for _ in range(12):
        changed = False
        for name, value in raw.items():
            expanded = _expand_shell_value(value, variables)
            if variables.get(name) != expanded:
                variables[name] = expanded
                changed = True
        if not changed:
            break
    return variables


def command_candidates_from_text(text: str):
    variables = shell_variables(text)
    joined = text.replace("\\\n", " ")
    candidates = []
    wrapper_name = CANARY_WRAPPER.name
    for match in re.finditer(re.escape(wrapper_name), joined):
        start = max(0, joined.rfind("\n", 0, match.start()) + 1)
        end = joined.find("\n", match.end())
        if end < 0:
            end = len(joined)
        chunk = joined[start:end]
        try:
            tokens = shlex.split(chunk, comments=False, posix=True)
        except Exception:
            continue
        tokens = [_expand_shell_value(token, variables) for token in tokens]
        if wrapper_name in " ".join(tokens):
            candidates.append(tokens)
    return candidates

def argv_to_map(tokens):
    result = {}
    for i, token in enumerate(tokens):
        if not token.startswith("--"):
            continue
        if token == "--write":
            result[token] = True
            continue
        if i + 1 < len(tokens) and not tokens[i + 1].startswith("--"):
            result[token] = tokens[i + 1]
    return result

if os.environ.get("CUDA_VISIBLE_DEVICES", "") != "":
    raise RuntimeError("CUDA must be hidden for R22")

r20 = load(R20_MANIFEST)
r21 = load(R21_REPORT)
plan = load(R21_PLAN)
r10_pre = load(R10_PRE)
r10_post = load(R10_POST)

if sha_file(CANARY_WRAPPER) != EXPECTED_CANARY_SHA:
    raise RuntimeError("canary wrapper SHA differs")
if sha_file(R20_MANIFEST) != EXPECTED_R20_MANIFEST_SHA:
    raise RuntimeError("R20 manifest SHA differs")
if sha_file(R21_PLAN) != EXPECTED_R21_PLAN_SHA:
    raise RuntimeError("R21 plan SHA differs")
if str(plan.get("plan_fingerprint")) != EXPECTED_R21_PLAN_FP:
    raise RuntimeError("R21 plan fingerprint differs")
if str((r21.get("canary_plan") or {}).get(
    "execution_identity_fingerprint"
)) != EXPECTED_R21_EXEC_ID_FP:
    raise RuntimeError("R21 execution identity fingerprint differs")
if plan.get("execution_status") != "FROZEN_NOT_EXECUTED":
    raise RuntimeError("R21 plan execution status differs")
if int(plan.get("source_wave_index", -1)) != 3:
    raise RuntimeError("R21 source wave differs")
if int(plan.get("expected_output_wave_index", -1)) != 4:
    raise RuntimeError("R21 output wave differs")
if int(plan.get("simulations_per_root", -1)) != 1:
    raise RuntimeError("R21 simulation count differs")

# ------------------------------------------------------------------
# Discover the previous successful R10 invocation values.
# ------------------------------------------------------------------
documents = (
    ("r10_pre", r10_pre),
    ("r10_post", r10_post),
)
texts = [
    ("r10_pre", R10_PRE.read_text(encoding="utf-8", errors="ignore")),
    ("r10_post", R10_POST.read_text(encoding="utf-8", errors="ignore")),
]
if R10_LOG.is_file():
    texts.append(
        ("r10_log", R10_LOG.read_text(encoding="utf-8", errors="ignore"))
    )

# Also inspect installed diagnostic scripts that mention the exact wrapper.
for path in (P / "scripts" / "diagnostics").glob("*.sh"):
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        continue
    if CANARY_WRAPPER.name in text:
        texts.append((str(path), text))

token_candidates = []
for label, text in texts:
    for tokens in command_candidates_from_text(text):
        amap = argv_to_map(tokens)
        coverage = sum(
            1 for arg in REQUIRED_ARGS + OPTIONAL_ARGS if arg in amap
        )
        token_candidates.append((coverage, label, tokens, amap))
token_candidates.sort(key=lambda row: (-row[0], row[1]))

best_map = {}
best_source = None
if token_candidates:
    _, best_source, _, best_map = token_candidates[0]

resolved = {}
resolution_source = {}

# Prefer exact argv from prior successful command if available.
for arg in REQUIRED_ARGS + OPTIONAL_ARGS:
    if arg in best_map and best_map[arg] is not True:
        resolved[arg] = str(best_map[arg])
        resolution_source[arg] = f"argv:{best_source}"

# Fill missing values from exact JSON key names.
for arg in REQUIRED_ARGS + OPTIONAL_ARGS:
    if arg in resolved or arg == "--latest-snapshot-manifest":
        continue
    hits = extract_key_candidates(documents, arg)
    values = sorted(set(value for _, _, value in hits))
    if len(values) == 1:
        resolved[arg] = values[0]
        resolution_source[arg] = "json-key:" + ",".join(
            sorted(set(label for label, _, _ in hits))
        )

# Static values that are safe to resolve from the frozen plan.
resolved["--project-root"] = str(P)
resolution_source["--project-root"] = "frozen-project-root"
resolved["--target-id"] = str(plan.get("target_id", "pdl1_generic_v1"))
resolution_source["--target-id"] = "frozen-plan/default"

# ------------------------------------------------------------------
# Build a wrapper-compatible latest-snapshot manifest.
# R22_R2 does not require R10 to have persisted the old CLI path.
# Instead, the actual wrapper loader validates historical manifests and acts
# as the schema oracle.
# ------------------------------------------------------------------
root_snapshots = r20.get("root_snapshots")
if not isinstance(root_snapshots, dict) or len(root_snapshots) != 10:
    raise RuntimeError("R20 root snapshot inventory differs")
root_ids = set(root_snapshots)

spec = importlib.util.spec_from_file_location(
    "_r46_canary_wrapper_for_manifest_validation", CANARY_WRAPPER
)
if spec is None or spec.loader is None:
    raise RuntimeError("cannot import canary wrapper for manifest validation")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
loader = getattr(module, "_r46_load_latest_snapshot_manifest", None)
if loader is None:
    raise RuntimeError("canary wrapper latest snapshot loader is unavailable")
loader_source = inspect.getsource(loader)

def _manifest_candidate_paths():
    seen = set()
    preferred_roots = [
        R10_PRE.parent,
        R10_POST.parent,
        P / "outputs" / "diagnostics",
        P / "cache",
    ]
    patterns = (
        "*latest*snapshot*manifest*.json",
        "*snapshot*manifest*.json",
        "*latest*manifest*.json",
    )
    for base in preferred_roots:
        if not base.exists():
            continue
        for pattern in patterns:
            for path in base.rglob(pattern):
                path = path.resolve()
                if path in seen or path == LATEST_MANIFEST:
                    continue
                seen.add(path)
                yield path
    # Fallback: inspect bounded small JSON files in prior R10 directories and
    # diagnostic outputs. The wrapper loader is the final authority.
    scanned = 0
    for base in (R10_PRE.parent, P / "outputs" / "diagnostics"):
        if not base.exists():
            continue
        for path in base.rglob("*.json"):
            path = path.resolve()
            if path in seen or path == LATEST_MANIFEST:
                continue
            try:
                if path.stat().st_size > 5_000_000:
                    continue
            except OSError:
                continue
            seen.add(path)
            yield path
            scanned += 1
            if scanned >= 4000:
                return

template_candidates = []
template_failures = []
for candidate_path in _manifest_candidate_paths():
    try:
        docs, wave, loader_sha = loader(candidate_path)
    except Exception as error:
        if len(template_failures) < 80:
            template_failures.append({
                "path": str(candidate_path),
                "error": f"{type(error).__name__}:{error}",
            })
        continue
    candidate_roots = set(str(key) for key in docs)
    same_roots = candidate_roots == root_ids
    template_candidates.append({
        "path": str(candidate_path),
        "sha256": sha_file(candidate_path),
        "wave_index": int(wave),
        "loader_sha256": str(loader_sha),
        "root_count": len(candidate_roots),
        "same_root_inventory": same_roots,
    })

same_root_templates = [
    row for row in template_candidates
    if row["same_root_inventory"] and row["root_count"] == 10
]
if not same_root_templates:
    raise RuntimeError(
        "no wrapper-compatible historical snapshot manifest with the "
        "same 10-root inventory was found; loader_source="
        + loader_source.replace("\\n", " ")[:4000]
    )

# Prefer the highest historical wave <=3, then the newest file mtime.
def _template_score(row):
    path = pathlib.Path(row["path"])
    wave = int(row["wave_index"])
    preferred_wave = wave if wave <= 3 else -1000 - wave
    try:
        mtime = path.stat().st_mtime
    except OSError:
        mtime = 0.0
    return (preferred_wave, mtime)

same_root_templates.sort(key=_template_score, reverse=True)
chosen_template = same_root_templates[0]
previous_latest_path = pathlib.Path(chosen_template["path"]).resolve()
template = load(previous_latest_path)

def patch_root_entry(entry: dict[str, Any], root_id: str):
    meta = root_snapshots[root_id]
    out = copy.deepcopy(entry)
    for key, value in list(out.items()):
        low = str(key).lower()
        if isinstance(value, str):
            if (
                "path" in low
                and "snapshot" in low
                and value.endswith(".json")
            ):
                out[key] = str(meta["path"])
            elif (
                ("sha" in low or "artifact" in low)
                and re.fullmatch(r"[0-9a-f]{64}", value)
            ):
                out[key] = str(meta["sha256"])
            elif (
                "fingerprint" in low
                and re.fullmatch(r"[0-9a-f]{64}", value)
                and "snapshot" in low
            ):
                out[key] = str(meta["snapshot_fingerprint"])
    if "root_id" in out:
        out["root_id"] = root_id
    return out

def transform(value: Any):
    if isinstance(value, dict):
        if str(value.get("root_id", "")) in root_ids:
            root_id = str(value["root_id"])
            value = patch_root_entry(value, root_id)
        result = {}
        for key, child in value.items():
            if key == "wave_index" and isinstance(child, int):
                result[key] = 3
            else:
                result[key] = transform(child)
        return result
    if isinstance(value, list):
        return [transform(child) for child in value]
    return value

candidate_manifest = transform(template)

# Handle manifests represented as root-id -> record/scalar maps.
# IMPORTANT: scalar maps can separately store snapshot paths, content SHA256,
# or snapshot fingerprints. R22_R1 incorrectly treated every scalar map as a
# path map, which caused the wrapper loader to report "latest-snapshot SHA
# differs". Resolve each scalar map by its field semantics and by the original
# scalar shape.
root_map_patch_audit = []

def _root_scalar_value(top_key: str, old_value: str, root_id: str) -> str:
    meta = root_snapshots[root_id]
    low = top_key.lower().replace("-", "_")

    if "fingerprint" in low:
        return str(meta["snapshot_fingerprint"])
    if any(token in low for token in ("sha256", "_sha", "hash")):
        return str(meta["sha256"])
    if any(token in low for token in ("path", "file", "location")):
        return str(meta["path"])

    # Infer from the prior scalar when the map name is generic.
    if old_value.endswith(".json") or "/" in old_value:
        return str(meta["path"])
    if re.fullmatch(r"[0-9a-f]{64}", old_value):
        # For an ambiguous 64-hex root map, default to the content SHA because
        # the wrapper's manifest loader independently verifies the snapshot
        # file SHA. Snapshot fingerprints normally live in explicitly named
        # fingerprint fields/maps and are handled above.
        return str(meta["sha256"])

    raise RuntimeError(
        f"cannot classify root scalar map semantics: "
        f"top_key={top_key} root={root_id} value={old_value}"
    )

for top_key, top_value in list(candidate_manifest.items()):
    if not (
        isinstance(top_value, dict)
        and set(str(k) for k in top_value) == root_ids
    ):
        continue

    patched = {}
    map_kinds = set()
    for root_id, entry in top_value.items():
        root_id = str(root_id)
        if isinstance(entry, dict):
            patched[root_id] = patch_root_entry(entry, root_id)
            map_kinds.add("record")
        elif isinstance(entry, str):
            new_value = _root_scalar_value(top_key, entry, root_id)
            patched[root_id] = new_value
            if new_value == str(root_snapshots[root_id]["path"]):
                map_kinds.add("path")
            elif new_value == str(root_snapshots[root_id]["snapshot_fingerprint"]):
                map_kinds.add("snapshot_fingerprint")
            elif new_value == str(root_snapshots[root_id]["sha256"]):
                map_kinds.add("sha256")
            else:
                map_kinds.add("other")
        else:
            patched[root_id] = entry
            map_kinds.add(type(entry).__name__)

    candidate_manifest[top_key] = patched
    root_map_patch_audit.append({
        "top_key": top_key,
        "map_kinds": sorted(map_kinds),
        "root_count": len(patched),
    })

LATEST_MANIFEST.write_text(
    json.dumps(candidate_manifest, indent=2, sort_keys=True),
    encoding="utf-8",
)

# The actual wrapper loader is the final schema validator.
docs_by_root, manifest_wave_index, manifest_sha = loader(LATEST_MANIFEST)
if int(manifest_wave_index) != 3:
    raise RuntimeError(
        f"wrapper-compatible manifest wave differs: {manifest_wave_index}"
    )
if set(str(key) for key in docs_by_root) != root_ids:
    raise RuntimeError("wrapper-compatible manifest root inventory differs")

for root_id in sorted(root_ids):
    doc = docs_by_root[root_id]
    meta = root_snapshots[root_id]
    if str(doc.get("root_id")) != root_id:
        raise RuntimeError(f"wrapper-loaded root id differs: {root_id}")
    if int(doc.get("wave_index", -1)) != 3:
        raise RuntimeError(f"wrapper-loaded wave differs: {root_id}")
    if str(doc.get("static_geometry_fingerprint")) != str(
        meta["static_geometry_fingerprint"]
    ):
        raise RuntimeError(f"wrapper-loaded geometry differs: {root_id}")
    nodes = doc.get("nodes")
    if not isinstance(nodes, list):
        raise RuntimeError(f"wrapper-loaded nodes differ: {root_id}")
    selected = [
        row for row in nodes
        if isinstance(row, dict)
        and str(row.get("node_id")) == str(meta["selected_node_id"])
    ]
    if len(selected) != 1:
        raise RuntimeError(f"wrapper-loaded selected node differs: {root_id}")
    if len(selected[0].get("provider_rejected_actions") or []) != 8:
        raise RuntimeError(
            f"wrapper-loaded rejected frontier differs: {root_id}"
        )

resolved["--latest-snapshot-manifest"] = str(LATEST_MANIFEST)
resolution_source["--latest-snapshot-manifest"] = (
    f"wrapper-loader-template:{previous_latest_path}"
)

# Required values must now be unambiguous.
missing = [arg for arg in REQUIRED_ARGS if arg not in resolved]
if missing:
    raise RuntimeError(
        "required canary CLI values unresolved: " + ",".join(missing)
    )

# Optional historical values are kept only if they resolve to existing paths.
for arg in OPTIONAL_ARGS:
    if arg in resolved:
        path = pathlib.Path(resolved[arg])
        if not path.is_absolute():
            path = (P / path).resolve()
        if path.exists():
            resolved[arg] = str(path)
        else:
            resolved.pop(arg, None)
            resolution_source.pop(arg, None)

# Resolve and validate path-valued required inputs.
PATH_ARGS = {
    "--project-root",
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
}
for arg in PATH_ARGS:
    raw = resolved[arg]
    path = pathlib.Path(raw)
    if not path.is_absolute():
        path = (P / path).resolve()
    if not path.exists():
        raise RuntimeError(f"resolved CLI path does not exist: {arg}={path}")
    resolved[arg] = str(path)

# Build the exact future argv. Do NOT execute it here.
argv = [
    str(pathlib.Path(sys.executable).resolve()),
    str(CANARY_WRAPPER),
]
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
for arg in ordered_args:
    if arg in resolved:
        argv += [arg, resolved[arg]]

for arg, value in OVERRIDE_ARGS.items():
    argv += [arg, value]

argv += ["--write"]
argv += ["--latest-snapshot-manifest", resolved["--latest-snapshot-manifest"]]

# Freeze the exact command identity.
command_core = {
    "contract": "r46-r14-wave4-gpu3-exactly-once-command-v1",
    "execution_status": "FROZEN_NOT_EXECUTED",
    "r21_plan_sha256": sha_file(R21_PLAN),
    "r21_plan_fingerprint": EXPECTED_R21_PLAN_FP,
    "r21_execution_identity_fingerprint": EXPECTED_R21_EXEC_ID_FP,
    "canary_wrapper_sha256": sha_file(CANARY_WRAPPER),
    "latest_snapshot_manifest_path": str(LATEST_MANIFEST),
    "latest_snapshot_manifest_sha256": sha_file(LATEST_MANIFEST),
    "wrapper_manifest_loader_sha256": str(manifest_sha),
    "source_wave_index": 3,
    "expected_output_wave_index": 4,
    "physical_gpu_index": 3,
    "expected_gpu_uuid": str(plan["expected_gpu_uuid"]),
    "simulations_per_root": 1,
    "argv": argv,
}
command_fingerprint = fp(command_core)
command_plan = {
    **command_core,
    "command_fingerprint": command_fingerprint,
    "guard_contract": {
        "guard_not_consumed_by_r22_r2": True,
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

# Check there is no pre-existing guard for this new fingerprint.
guard_candidates = [
    P / "cache" / "exactly_once_gpu_command_guards" / f"{command_fingerprint}.json",
    P / "outputs" / "diagnostics" / "exactly_once_gpu_command_guards" / f"{command_fingerprint}.json",
]
preexisting_guards = [str(path) for path in guard_candidates if path.exists()]
if preexisting_guards:
    raise RuntimeError(
        "new wave4 command fingerprint already guarded: "
        + ",".join(preexisting_guards)
    )

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r22-r2-command-build-v1",
    "audit_mode": (
        "READ_ONLY_COMMAND_FREEZE_WRAPPER_MANIFEST_VALIDATE_NO_GPU_NO_GUARD"
    ),
    "classification": (
        "WAVE4_GPU3_EXACTLY_ONCE_COMMAND_FROZEN_NOT_EXECUTED"
    ),
    "next_action": (
        "R46_R14_R4_R3_R3_R6_R23_EXECUTE_FROZEN_WAVE4_GPU3_COMMAND_ONCE"
    ),
    "checks": {
        "r21_plan_sha_exact": True,
        "r21_plan_fingerprint_exact": True,
        "r21_execution_identity_fingerprint_exact": True,
        "canary_wrapper_sha_exact": True,
        "previous_successful_cli_discovery_completed": True,
        "wrapper_template_manifest_discovered": bool(same_root_templates),
        "root_scalar_maps_patched_by_semantics": bool(root_map_patch_audit),
        "all_required_cli_values_resolved": not missing,
        "all_required_cli_paths_exist": True,
        "wrapper_compatible_latest_snapshot_manifest_built": True,
        "wrapper_manifest_loader_accepts_wave3": int(manifest_wave_index) == 3,
        "wrapper_manifest_root_count_10": len(docs_by_root) == 10,
        "wrapper_loaded_frontier_exact_8_all_10": True,
        "command_simulations_per_root_exact_1": (
            "--simulations-per-root" in argv
            and argv[argv.index("--simulations-per-root") + 1] == "1"
        ),
        "command_physical_gpu_exact_3": (
            "--physical-gpu-id" in argv
            and argv[argv.index("--physical-gpu-id") + 1] == "3"
        ),
        "command_write_enabled": "--write" in argv,
        "command_latest_manifest_is_r22_manifest": (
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
    "previous_latest_snapshot_manifest": {
        "path": str(previous_latest_path),
        "sha256": sha_file(previous_latest_path),
        "candidate_count": len(template_candidates),
        "same_root_candidate_count": len(same_root_templates),
        "wave_index": int(chosen_template["wave_index"]),
    },
    "manifest_template_candidates": template_candidates,
    "manifest_template_failures_sample": template_failures,
    "manifest_loader_source": loader_source,
    "root_map_patch_audit": root_map_patch_audit,
    "chosen_template_top_level_keys": sorted(template.keys()),
    "new_latest_snapshot_manifest": {
        "path": str(LATEST_MANIFEST),
        "sha256": sha_file(LATEST_MANIFEST),
        "loader_reported_sha256": str(manifest_sha),
        "wave_index": int(manifest_wave_index),
        "root_count": len(docs_by_root),
    },
    "command_plan": {
        "path": str(COMMAND_PLAN),
        "sha256": sha_file(COMMAND_PLAN),
        "command_fingerprint": command_fingerprint,
        "argv": argv,
    },
    "resolved_argument_sources": resolution_source,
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

m = d["new_latest_snapshot_manifest"]
print("LATEST_SNAPSHOT_MANIFEST=" + m["path"])
print("LATEST_SNAPSHOT_MANIFEST_SHA256=" + m["sha256"])
print("LATEST_SNAPSHOT_MANIFEST_LOADER_SHA256=" + m["loader_reported_sha256"])
print("LATEST_SNAPSHOT_MANIFEST_WAVE=" + str(m["wave_index"]))
print("LATEST_SNAPSHOT_MANIFEST_ROOT_COUNT=" + str(m["root_count"]))

c = d["command_plan"]
print("COMMAND_PLAN=" + c["path"])
print("COMMAND_PLAN_SHA256=" + c["sha256"])
print("COMMAND_FINGERPRINT=" + c["command_fingerprint"])
print("COMMAND_ARGV=" + shlex.join(c["argv"]))

print(
    "PREVIOUS_LATEST_SNAPSHOT_MANIFEST="
    + d["previous_latest_snapshot_manifest"]["path"]
)
print(
    "PREVIOUS_LATEST_SNAPSHOT_MANIFEST_SHA256="
    + d["previous_latest_snapshot_manifest"]["sha256"]
)
print(
    "TEMPLATE_MANIFEST_CANDIDATE_COUNT="
    + str(d["previous_latest_snapshot_manifest"]["candidate_count"])
)
print(
    "TEMPLATE_MANIFEST_SAME_ROOT_COUNT="
    + str(d["previous_latest_snapshot_manifest"]["same_root_candidate_count"])
)
print(
    "TEMPLATE_MANIFEST_WAVE="
    + str(d["previous_latest_snapshot_manifest"]["wave_index"])
)
print(
    "TEMPLATE_MANIFEST_TOP_LEVEL_KEYS="
    + json.dumps(d["chosen_template_top_level_keys"])
)
print(
    "ROOT_MAP_PATCH_AUDIT="
    + json.dumps(d["root_map_patch_audit"], sort_keys=True)
)

for arg, source in sorted(d["resolved_argument_sources"].items()):
    print(f"ARG_SOURCE arg={arg} source={source}")
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R22_R2_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_COMMAND_FREEZE_WRAPPER_MANIFEST_VALIDATE_NO_GPU_NO_GUARD"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "GUARD_CONSUMED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |LATEST_SNAPSHOT_MANIFEST|LATEST_SNAPSHOT_MANIFEST_SHA256|LATEST_SNAPSHOT_MANIFEST_LOADER_SHA256|LATEST_SNAPSHOT_MANIFEST_WAVE|LATEST_SNAPSHOT_MANIFEST_ROOT_COUNT|COMMAND_PLAN|COMMAND_PLAN_SHA256|COMMAND_FINGERPRINT|COMMAND_ARGV|PREVIOUS_LATEST_SNAPSHOT_MANIFEST|PREVIOUS_LATEST_SNAPSHOT_MANIFEST_SHA256|TEMPLATE_MANIFEST_CANDIDATE_COUNT|TEMPLATE_MANIFEST_SAME_ROOT_COUNT|TEMPLATE_MANIFEST_WAVE|TEMPLATE_MANIFEST_TOP_LEVEL_KEYS|ROOT_MAP_PATCH_AUDIT|ARG_SOURCE )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
