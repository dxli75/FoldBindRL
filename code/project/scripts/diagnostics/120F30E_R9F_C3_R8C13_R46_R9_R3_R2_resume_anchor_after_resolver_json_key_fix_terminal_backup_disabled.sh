#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R9_R3_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_resume_anchor_with_on_demand_replay_${STAMP}"

RESOLVER="$OUT/on_demand_replay_resolver.json"
PREFLIGHT="$OUT/on_demand_replay_preflight.json"
ANCHOR_STDOUT="$OUT/portfolio_anchor.stdout.json"
ANCHOR_STDERR="$OUT/portfolio_anchor.stderr.log"
TERMINAL_STDOUT="$OUT/portfolio_terminal.stdout.json"
TERMINAL_STDERR="$OUT/portfolio_terminal.stderr.log"
FINAL_AUDIT="$OUT/final_audit.json"

ANCHOR_CLI="$PROJECT/scripts/data/cache_mcts_portfolio_anchor_realization.py"
TERMINAL_CLI="$PROJECT/scripts/data/cache_mcts_portfolio_terminal_evaluations.py"
REPLAY_SRC="$PROJECT/src/foldbindrl/mcts/on_demand_terminal_replay.py"
PROVIDER_SRC="$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"

# This authority was previously proven by Stage 120F26E_R7D and matches the
# search-time on-demand configuration used by the current production search.
EXPECTED_PROVIDER_ID="bbdep2010-on-demand-packing-provider-v1:dea025ce2dc74fd5cb8486d8b5f7265106cc5e7856f4ccb728a9f4493f62e2b1"
EXPECTED_CANDIDATE_LIMIT="8"
EXPECTED_CUMULATIVE_PROBABILITY="0.95"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

sha() {
    sha256sum "$1" | awk '{print $1}'
}

###############################################################################
# Preflight: previous R46_R9_R1 must have reached chemistry and failed only
# at anchor; R46_R9_R2 must classify the failure as candidate inventory.
###############################################################################

[ -d "$PROJECT" ] || fail 2 "PROJECT_NOT_FOUND"
[ -x "$PYTHON" ] || fail 2 "PYTHON_NOT_EXECUTABLE"

for f in "$ANCHOR_CLI" "$TERMINAL_CLI" "$REPLAY_SRC" "$PROVIDER_SRC"; do
    [ -s "$f" ] || fail 3 "REQUIRED_SOURCE_MISSING:$f"
done

LATEST_R9_R1="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
      -name '120F30E_R9F_C3_R8C13_R46_R9_R1_first_real_mcts_portfolio_terminal_evaluation_*' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9_R2_SUMMARY="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
      -path '*/120F30E_R9F_C3_R8C13_R46_R9_R2_portfolio_anchor_failure_audit_*/summary.txt' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R9_R1:-}" ] && [ -d "$LATEST_R9_R1" ] \
    || fail 4 "R46_R9_R1_RUN_NOT_FOUND"
[ -n "${LATEST_R9_R2_SUMMARY:-}" ] && [ -s "$LATEST_R9_R2_SUMMARY" ] \
    || fail 4 "R46_R9_R2_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R9_R2_STATUS=PASS$' \
    "$LATEST_R9_R2_SUMMARY" || fail 4 "R46_R9_R2_NOT_PASS"
grep -q '^FAILURE_CLASS=ANCHOR_CANDIDATE_INVENTORY_MISMATCH$' \
    "$LATEST_R9_R2_SUMMARY" || fail 4 "R46_R9_R2_FAILURE_CLASS_DIFFERS"

LINEAGE="$LATEST_R9_R1/lineage.json"
INTERFACE_STDOUT="$LATEST_R9_R1/portfolio_interface.stdout.json"
VALIDITY_STDOUT="$LATEST_R9_R1/portfolio_validity.stdout.json"
CHEMISTRY_STDOUT="$LATEST_R9_R1/portfolio_chemistry.stdout.json"

for f in "$LINEAGE" "$INTERFACE_STDOUT" "$VALIDITY_STDOUT" "$CHEMISTRY_STDOUT"; do
    [ -s "$f" ] || fail 4 "R46_R9_R1_REQUIRED_ARTIFACT_MISSING:$f"
done

CHEMISTRY_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' \
      "$CHEMISTRY_STDOUT"
)"
VALIDITY_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' \
      "$VALIDITY_STDOUT"
)"
INTERFACE_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' \
      "$INTERFACE_STDOUT"
)"
VALIDITY_PASS_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["validity_pass_count"])' \
      "$VALIDITY_STDOUT"
)"

[ "$VALIDITY_PASS_COUNT" -gt 0 ] || fail 4 "VALIDITY_PASS_COUNT_NOT_POSITIVE"
[ -s "$CHEMISTRY_ARTIFACT" ] || fail 4 "CHEMISTRY_ARTIFACT_MISSING"
[ -s "$VALIDITY_ARTIFACT" ] || fail 4 "VALIDITY_ARTIFACT_MISSING"
[ -s "$INTERFACE_ARTIFACT" ] || fail 4 "INTERFACE_ARTIFACT_MISSING"

###############################################################################
# Freeze source/registry hashes before any write.
###############################################################################

ANCHOR_SHA_BEFORE="$(sha "$ANCHOR_CLI")"
TERMINAL_SHA_BEFORE="$(sha "$TERMINAL_CLI")"
REPLAY_SHA_BEFORE="$(sha "$REPLAY_SRC")"
PROVIDER_SHA_BEFORE="$(sha "$PROVIDER_SRC")"

REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
REGISTRY_PRESENT=false
REGISTRY_SHA_BEFORE=""
if [ -s "$REGISTRY" ]; then
    REGISTRY_PRESENT=true
    REGISTRY_SHA_BEFORE="$(sha "$REGISTRY")"
fi

###############################################################################
# Resolve exact current packing replay assets and select the historical
# search-time authority by actually replaying every passing chemistry row.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$LINEAGE" \
  "$CHEMISTRY_ARTIFACT" \
  "$VALIDITY_ARTIFACT" \
  "$EXPECTED_PROVIDER_ID" \
  "$EXPECTED_CANDIDATE_LIMIT" \
  "$EXPECTED_CUMULATIVE_PROBABILITY" \
  >"$RESOLVER" <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
LINEAGE = pathlib.Path(sys.argv[2]).resolve()
CHEMISTRY_ARG = pathlib.Path(sys.argv[3]).resolve()
VALIDITY_ARG = pathlib.Path(sys.argv[4]).resolve()
EXPECTED_PROVIDER = sys.argv[5]
HISTORICAL_LIMIT = int(sys.argv[6])
HISTORICAL_CUMULATIVE = float(sys.argv[7])

sys.path.insert(0, str(P / "src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.mcts.on_demand_terminal_replay import (
    OnDemandTerminalPackingReplayer,
)

def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for block in iter(lambda: fh.read(8 * 1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

def load_dynamic(path: pathlib.Path):
    raw = json.loads(path.read_text(encoding="utf-8"))
    contract = raw.get("contract")
    if not isinstance(contract, str) or not contract:
        raise RuntimeError(f"artifact contract missing: {path}")
    return load_content_addressed(path, contract)

def locate_sha(sha: str, preferred: pathlib.Path | None = None):
    if len(sha) != 64:
        raise RuntimeError(f"invalid artifact sha: {sha!r}")
    if preferred is not None:
        candidate = preferred / f"{sha}.json"
        if candidate.is_file():
            return candidate.resolve()
    matches = sorted({
        p.resolve()
        for p in (P / "cache").rglob(f"{sha}.json")
        if p.is_file()
    })
    if len(matches) != 1:
        raise RuntimeError(
            f"artifact sha {sha} match count={len(matches)}: "
            + " | ".join(map(str, matches[:20]))
        )
    return matches[0]

def normalize_file(value: Any) -> pathlib.Path | None:
    if not isinstance(value, (str, pathlib.Path)):
        return None
    path = pathlib.Path(str(value))
    if not path.is_absolute():
        path = P / path
    path = path.resolve()
    return path if path.is_file() else None

def normalize_dir(value: Any) -> pathlib.Path | None:
    if not isinstance(value, (str, pathlib.Path)):
        return None
    path = pathlib.Path(str(value))
    if not path.is_absolute():
        path = P / path
    path = path.resolve()
    return path if path.is_dir() else None

def walk(obj: Any):
    if isinstance(obj, dict):
        yield obj
        for value in obj.values():
            yield from walk(value)
    elif isinstance(obj, list):
        for value in obj:
            yield from walk(value)

def recursive_values_for_key(obj: Any, key: str):
    if isinstance(obj, dict):
        for k, value in obj.items():
            if k == key:
                yield value
            yield from recursive_values_for_key(value, key)
    elif isinstance(obj, list):
        for value in obj:
            yield from recursive_values_for_key(value, key)

lineage = json.loads(LINEAGE.read_text(encoding="utf-8"))
chemistry_path, chemistry = load_dynamic(CHEMISTRY_ARG)
validity_path, validity = load_dynamic(VALIDITY_ARG)
verified_path, verified = load_dynamic(
    pathlib.Path(lineage["verified_context_artifact"]).resolve()
)
packing_root_path, packing_root = load_dynamic(
    pathlib.Path(lineage["packing_root_artifact"]).resolve()
)
simultaneous_path, simultaneous = load_dynamic(
    pathlib.Path(lineage["simultaneous_packing_artifact"]).resolve()
)
portfolio_path, portfolio = load_dynamic(
    pathlib.Path(lineage["portfolio_artifact"]).resolve()
)

if chemistry.get("source_validity_gate_sha256") != validity_path.stem:
    raise RuntimeError("chemistry/validity provenance differs")

chemistry_rows = chemistry.get("results")
if not isinstance(chemistry_rows, list) or not chemistry_rows:
    raise RuntimeError("chemistry result inventory missing")

passing_ids = {
    str(row["candidate_id"])
    for row in validity.get("decisions", [])
    if row.get("validity_status") == "PASS"
}
chemistry_ids = {
    str(row["candidate_id"])
    for row in chemistry_rows
}
if passing_ids != chemistry_ids:
    raise RuntimeError("chemistry/validity candidate identities differ")

# Resolve the exact candidate records from the portfolio. These carry the
# historical terminal-compatible packing fingerprint inventory that the
# historical replay must reproduce exactly.
portfolio_candidates: dict[str, dict[str, Any]] = {}
for node in walk(portfolio):
    candidate_id = str(node.get("candidate_id", ""))
    if candidate_id not in passing_ids:
        continue
    if not isinstance(node.get("mutation_history"), list):
        continue
    fps = node.get("terminal_compatible_packing_fingerprints")
    if not isinstance(fps, list) or not fps:
        continue

    incumbent = portfolio_candidates.get(candidate_id)
    if incumbent is not None:
        keys = (
            "root_id",
            "context_id",
            "scaffold_id",
            "pose_id",
            "sequence",
            "mutation_history",
            "terminal_compatible_packing_fingerprints",
        )
        if any(incumbent.get(k) != node.get(k) for k in keys):
            raise RuntimeError(
                f"candidate record ambiguous: {candidate_id}"
            )
    portfolio_candidates[candidate_id] = node

if set(portfolio_candidates) != passing_ids:
    raise RuntimeError(
        "portfolio candidate resolution differs: "
        + json.dumps(sorted(portfolio_candidates))
    )

root_by_id = {
    str(row["root_id"]): row
    for row in packing_root.get("roots", [])
}
if not root_by_id:
    raise RuntimeError("packing seed-root inventory missing")

context_sha = str(verified.get("source_context_artifact_sha256", ""))
context_path = locate_sha(
    context_sha,
    P / "cache" / "generalized_scaffold_pose_contexts",
)
context_path, context = load_dynamic(context_path)

# Interaction-field authority is part of the exact current context lineage.
source_artifacts = context.get("source_artifacts", {})
field_sha = str(
    source_artifacts.get("interaction_field_sha256")
    or context.get("interaction_field_artifact_sha256")
    or simultaneous.get("interaction_field_sha256")
    or ""
)
field_path = locate_sha(
    field_sha,
    P / "cache" / "interaction_fields",
)

# The critical R46_R9_R3 bug was requiring a config file whose *selection
# parameters* were 8 / 0.95. Stage 120F26E_R7D explicitly says current cycle
# configs remain 16 / 0.99; only the compatibility replay uses historical
# 8 / 0.95. Therefore current configs are used ONLY to recover immutable
# runtime assets (rotamer index / geometry / receptor / scaffold root).
configs_root = P / "configs"
config_paths = sorted(configs_root.rglob("*.json")) if configs_root.exists() else []

expected_receptor_sha = str(simultaneous.get("receptor_sha256", ""))
if len(expected_receptor_sha) != 64:
    raise RuntimeError("simultaneous packing receptor SHA missing")

geometry_sha_refs = set()
for node in walk(simultaneous):
    value = node.get("geometry_audit_sha256")
    if isinstance(value, str) and len(value) == 64:
        geometry_sha_refs.add(value)

runtime_rows = []
target_rows = []
for cfg_path in config_paths:
    try:
        cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
    except Exception:
        continue

    od = cfg.get("on_demand_packing")
    if isinstance(od, dict) and od.get("enabled") is True:
        rotamer = normalize_file(od.get("rotamer_index_artifact"))
        geometry = normalize_file(od.get("geometry_audit"))
        receptor = normalize_file(od.get("receptor"))
        if rotamer and geometry and receptor:
            receptor_sha = sha256_file(receptor)
            geometry_sha = sha256_file(geometry)
            if receptor_sha == expected_receptor_sha:
                if not geometry_sha_refs or geometry_sha in geometry_sha_refs:
                    runtime_rows.append({
                        "config": cfg_path.resolve(),
                        "config_sha256": sha256_file(cfg_path),
                        "rotamer": rotamer,
                        "rotamer_sha256": sha256_file(rotamer),
                        "geometry": geometry,
                        "geometry_sha256": geometry_sha,
                        "receptor": receptor,
                        "receptor_sha256": receptor_sha,
                        "current_config_candidate_limit":
                            od.get("candidate_limit"),
                        "current_config_cumulative_probability":
                            od.get("cumulative_probability"),
                    })

    # Scaffold-root authority can live elsewhere in the target-bound config
    # family. Collect all existing roots and resolve uniqueness below.
    roots = []
    for value in recursive_values_for_key(cfg, "scaffold_root"):
        root = normalize_dir(value)
        if root is not None:
            roots.append(root)
    if roots:
        target_rows.append({
            "config": cfg_path.resolve(),
            "roots": roots,
        })

if not runtime_rows:
    raise RuntimeError(
        "no current production config matches simultaneous receptor/geometry "
        "runtime assets"
    )

# Runtime authority identity ignores the current 16 / 0.99 selection values.
# Stage R7D proved those selection values must be overridden historically.
runtime_groups: dict[tuple[str, ...], list[dict[str, Any]]] = {}
for row in runtime_rows:
    key = (
        str(row["rotamer"]),
        row["rotamer_sha256"],
        str(row["geometry"]),
        row["geometry_sha256"],
        str(row["receptor"]),
        row["receptor_sha256"],
    )
    runtime_groups.setdefault(key, []).append(row)

if len(runtime_groups) != 1:
    raise RuntimeError(
        f"runtime asset authority ambiguous: {len(runtime_groups)}"
    )

runtime_group = next(iter(runtime_groups.values()))
selected_runtime = sorted(
    runtime_group,
    key=lambda row: str(row["config"]),
)[0]

# Resolve scaffold root. Prefer canonical Cao-2021 root when present; otherwise
# require one unique configured root.
canonical_scaffold_root = (
    P / "resources" / "scaffold_library"
    / "raw" / "cao_2021" / "scaffolds"
).resolve()
scaffold_candidates = set()
if canonical_scaffold_root.is_dir():
    scaffold_candidates.add(canonical_scaffold_root)

for row in target_rows:
    for root in row["roots"]:
        scaffold_candidates.add(root)

# Keep only roots that contain every scaffold ID used by the passing candidate
# set. This mirrors the Stage R5 authority resolution intent.
candidate_scaffolds = {
    str(row.get("scaffold_id", ""))
    for row in portfolio_candidates.values()
    if row.get("scaffold_id")
}
usable_roots = []
for root in sorted(scaffold_candidates):
    ok = True
    for scaffold_id in candidate_scaffolds:
        matches = list(root.rglob(f"*{scaffold_id}*"))
        if not matches:
            ok = False
            break
    if ok:
        usable_roots.append(root)

if len(usable_roots) != 1:
    raise RuntimeError(
        f"scaffold-root authority count differs: {len(usable_roots)}"
    )
scaffold_root = usable_roots[0]

# Historical compatibility replay: current immutable assets, historical
# candidate-selection parameters.
replayer = OnDemandTerminalPackingReplayer(
    project_root=P,
    context_artifact=context_path,
    verified_context_artifact=verified_path,
    field_artifact=field_path,
    rotamer_index_artifact=selected_runtime["rotamer"],
    geometry_audit=selected_runtime["geometry"],
    scaffold_root=scaffold_root,
    receptor=selected_runtime["receptor"],
    candidate_limit=HISTORICAL_LIMIT,
    cumulative_probability=HISTORICAL_CUMULATIVE,
)

candidate_results = {}
try:
    provider_id = str(replayer.provider.provider_id)
    if provider_id != EXPECTED_PROVIDER:
        raise RuntimeError(
            "historical provider ID differs: "
            f"{provider_id} expected={EXPECTED_PROVIDER}"
        )

    for candidate_id in sorted(passing_ids):
        candidate = portfolio_candidates[candidate_id]
        root_id = str(candidate.get("root_id", ""))
        seed_root = root_by_id.get(root_id)
        if seed_root is None:
            raise RuntimeError(
                f"seed root missing for candidate {candidate_id}: {root_id}"
            )

        expected = tuple(sorted(
            str(x)
            for x in candidate.get(
                "terminal_compatible_packing_fingerprints", []
            )
        ))
        if not expected:
            raise RuntimeError(
                f"expected terminal packing fingerprints missing: {candidate_id}"
            )

        replay = replayer.replay(
            candidate,
            seed_root=seed_root,
        )
        observed = tuple(sorted(
            str(x)
            for x in replay["root"].get(
                "compatible_packing_fingerprints", []
            )
        ))

        if observed != expected:
            raise RuntimeError(
                f"historical replay packing fingerprints differ: {candidate_id}"
            )

        replay_sequence = str(replay["root"].get("sequence", ""))
        if replay_sequence != str(candidate.get("sequence", "")):
            raise RuntimeError(
                f"historical replay sequence differs: {candidate_id}"
            )

        replay_fp = str(replay.get("replay_fingerprint", ""))
        if len(replay_fp) != 64:
            raise RuntimeError(
                f"replay fingerprint invalid: {candidate_id}"
            )

        candidate_results[candidate_id] = {
            "root_id": root_id,
            "context_id": str(candidate.get("context_id", "")),
            "expected_packing_fingerprints": list(expected),
            "observed_packing_fingerprints": list(observed),
            "replay_fingerprint": replay_fp,
            "match": True,
        }
finally:
    replayer.close()

if len(candidate_results) != len(passing_ids):
    raise RuntimeError("historical replay candidate count differs")

result = {
    "contract":
        "r46-r9-r3-r1-historical-search-provider-runtime-resolution-v1",
    "resolution_semantics":
        "CURRENT_RUNTIME_ASSETS_PLUS_HISTORICAL_SELECTION_PARAMETERS",
    "historical_search_provider_id": EXPECTED_PROVIDER,
    "historical_candidate_limit": HISTORICAL_LIMIT,
    "historical_cumulative_probability": HISTORICAL_CUMULATIVE,
    "current_runtime_config_paths": [
        str(row["config"])
        for row in sorted(
            runtime_group,
            key=lambda row: str(row["config"]),
        )
    ],
    "selected_runtime_config": str(selected_runtime["config"]),
    "selected_runtime_config_sha256":
        selected_runtime["config_sha256"],
    "current_config_candidate_limit":
        selected_runtime["current_config_candidate_limit"],
    "current_config_cumulative_probability":
        selected_runtime["current_config_cumulative_probability"],
    "rotamer_index_artifact": str(selected_runtime["rotamer"]),
    "rotamer_index_sha256": selected_runtime["rotamer_sha256"],
    "geometry_audit": str(selected_runtime["geometry"]),
    "geometry_audit_sha256": selected_runtime["geometry_sha256"],
    "receptor": str(selected_runtime["receptor"]),
    "receptor_sha256": selected_runtime["receptor_sha256"],
    "scaffold_root": str(scaffold_root),
    "context_artifact": str(context_path),
    "context_sha256": context_path.stem,
    "verified_context_artifact": str(verified_path),
    "verified_context_sha256": verified_path.stem,
    "field_artifact": str(field_path),
    "field_sha256": field_path.stem,
    "provider_id": provider_id,
    "preflight_replay_count": len(candidate_results),
    "candidate_results": candidate_results,
    "all_candidate_replay_ready":
        len(candidate_results) == len(passing_ids)
        and all(row["match"] for row in candidate_results.values()),
    "current_config_selection_values_intentionally_not_used_for_historical_replay":
        True,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

PROVIDER_ID="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["provider_id"])' \
      "$RESOLVER"
)"
REPLAY_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["preflight_replay_count"])' \
      "$RESOLVER"
)"
REPLAY_READY="$(
    "$PYTHON" -c \
      'import json,sys; print(str(json.load(open(sys.argv[1]))["all_candidate_replay_ready"]).lower())' \
      "$RESOLVER"
)"

[ "$PROVIDER_ID" = "$EXPECTED_PROVIDER_ID" ] \
    || fail 5 "HISTORICAL_PROVIDER_ID_NOT_REPRODUCED"
[ "$REPLAY_COUNT" -eq "$VALIDITY_PASS_COUNT" ] \
    || fail 5 "PREFLIGHT_REPLAY_COUNT_DIFFERS"
[ "$REPLAY_READY" = "true" ] \
    || fail 5 "ON_DEMAND_REPLAY_PREFLIGHT_NOT_READY"

CONTEXT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["context_artifact"])' \
      "$RESOLVER"
)"
FIELD="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["field_artifact"])' \
      "$RESOLVER"
)"
ROTAMER="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["rotamer_index_artifact"])' \
      "$RESOLVER"
)"
GEOMETRY="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["geometry_audit"])' \
      "$RESOLVER"
)"
SCAFFOLD_ROOT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["scaffold_root"])' \
      "$RESOLVER"
)"
RECEPTOR="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["receptor"])' \
      "$RESOLVER"
)"
CANDIDATE_LIMIT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["historical_candidate_limit"])' \
      "$RESOLVER"
)"
CUMULATIVE="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["historical_cumulative_probability"])' \
      "$RESOLVER"
)"

VERIFIED_CONTEXT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["verified_context_artifact"])' \
      "$LINEAGE"
)"
PACKING_ROOT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["packing_root_artifact"])' \
      "$LINEAGE"
)"
SIMULTANEOUS_PACKING="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["simultaneous_packing_artifact"])' \
      "$LINEAGE"
)"
PORTFOLIO_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["portfolio_artifact"])' \
      "$LINEAGE"
)"
MONOMER_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["monomer_gate_artifact"])' \
      "$LINEAGE"
)"
PORTFOLIO_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["portfolio_candidate_count"])' \
      "$LINEAGE"
)"

###############################################################################
# Execute ONLY the failed anchor stage, now with exact search-time on-demand
# deterministic packing replay.
###############################################################################

ANCHOR_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$ANCHOR_CLI" \
    --project-root "$PROJECT" \
    --chemistry-artifact "$CHEMISTRY_ARTIFACT" \
    --validity-gate-artifact "$VALIDITY_ARTIFACT" \
    --packing-root-artifact "$PACKING_ROOT" \
    --verified-context-artifact "$VERIFIED_CONTEXT" \
    --simultaneous-packing-artifact "$SIMULTANEOUS_PACKING" \
    --on-demand-packing \
    --context-artifact "$CONTEXT" \
    --field-artifact "$FIELD" \
    --rotamer-index-artifact "$ROTAMER" \
    --geometry-audit "$GEOMETRY" \
    --scaffold-root "$SCAFFOLD_ROOT" \
    --receptor "$RECEPTOR" \
    --on-demand-candidate-limit "$CANDIDATE_LIMIT" \
    --on-demand-cumulative-probability "$CUMULATIVE" \
    --expected-candidate-count "$VALIDITY_PASS_COUNT" \
    --write \
    >"$ANCHOR_STDOUT" \
    2>"$ANCHOR_STDERR" \
    || ANCHOR_RC=$?

if [ "$ANCHOR_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_R3_R2_ON_DEMAND_PORTFOLIO_ANCHOR_FAILED"
        echo "ANCHOR_RC=$ANCHOR_RC"
        echo "HISTORICAL_PROVIDER_ID=$PROVIDER_ID"
        echo "PREFLIGHT_REPLAY_COUNT=$REPLAY_COUNT"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "ANCHOR_STDOUT=$ANCHOR_STDOUT"
        echo "ANCHOR_STDERR=$ANCHOR_STDERR"
        echo "NEXT=R46_R9_R4_AUDIT_ON_DEMAND_ANCHOR_FAILURE_AFTER_HISTORICAL_RUNTIME_ASSET_RESOLUTION"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R3_R2_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 20
fi

ANCHOR_STATUS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' \
      "$ANCHOR_STDOUT"
)"
ANCHOR_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("cache_path") or "")' \
      "$ANCHOR_STDOUT"
)"
ANCHOR_ARTIFACT_SHA="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' \
      "$ANCHOR_STDOUT"
)"
ANCHOR_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("candidate_count",0))' \
      "$ANCHOR_STDOUT"
)"

[ "$ANCHOR_STATUS" = "PASS" ] || fail 21 "ANCHOR_STATUS_NOT_PASS"
[ -s "$ANCHOR_ARTIFACT" ] || fail 21 "ANCHOR_ARTIFACT_MISSING"
[ "$ANCHOR_COUNT" -eq "$VALIDITY_PASS_COUNT" ] \
    || fail 21 "ANCHOR_CANDIDATE_COUNT_DIFFERS"

###############################################################################
# Audit on-demand anchor semantics before terminal evaluation.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$ANCHOR_ARTIFACT" \
  "$EXPECTED_PROVIDER_ID" \
  "$VALIDITY_PASS_COUNT" \
  "$CHEMISTRY_ARTIFACT" \
  "$VALIDITY_ARTIFACT" \
  >"$PREFLIGHT" <<'PY'
from __future__ import annotations
import json
import pathlib
import sys

anchor_path = pathlib.Path(sys.argv[1]).resolve()
expected_provider = sys.argv[2]
expected_count = int(sys.argv[3])
chemistry_path = pathlib.Path(sys.argv[4]).resolve()
validity_path = pathlib.Path(sys.argv[5]).resolve()

sys.path.insert(0, str(anchor_path.parents[2] / "src"))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

raw = json.loads(anchor_path.read_text(encoding="utf-8"))
anchor_path, anchor = load_content_addressed(anchor_path, raw["contract"])

ready = (
    int(anchor.get("candidate_count", -1)) == expected_count
    and anchor.get("source_chemistry_artifact_sha256") == chemistry_path.stem
    and anchor.get("source_validity_gate_sha256") == validity_path.stem
    and anchor.get("anchor_realization_status") == "COMPLETE"
    and anchor.get("dynamic_sequence_packing_compatibility_status") == "VERIFIED"
    and int(anchor.get("native_terminal_tree_backup_count", -1)) == 0
    and int(anchor.get("rl_replay_record_count", -1)) == 0
)

mode = anchor.get("terminal_packing_evidence_mode")
if mode is not None:
    ready = ready and mode == "ON_DEMAND_DETERMINISTIC_REPLAY"

replay_count = anchor.get("on_demand_terminal_replay_count")
if replay_count is not None:
    ready = ready and int(replay_count) == expected_count

blob = json.dumps(anchor, ensure_ascii=False, sort_keys=True)
provider_bound = expected_provider in blob
# Historical R7D froze provider authority into replay/anchor provenance.
if "provider_id" in blob:
    ready = ready and provider_bound

results = anchor.get("results")
if not isinstance(results, list) or len(results) != expected_count:
    ready = False

result_modes = []
replay_fps = []
if isinstance(results, list):
    for row in results:
        result_modes.append(row.get("terminal_packing_evidence_mode"))
        fp = row.get("terminal_packing_replay_fingerprint")
        if fp is not None:
            replay_fps.append(str(fp))

if any(x is not None for x in result_modes):
    ready = ready and all(
        x == "ON_DEMAND_DETERMINISTIC_REPLAY"
        for x in result_modes
    )
if replay_fps:
    ready = ready and len(replay_fps) == expected_count and all(
        len(x) == 64 for x in replay_fps
    )

print(json.dumps({
    "anchor_sha256": anchor_path.stem,
    "candidate_count": anchor.get("candidate_count"),
    "terminal_packing_evidence_mode": mode,
    "on_demand_terminal_replay_count": replay_count,
    "result_terminal_packing_modes": result_modes,
    "terminal_packing_replay_fingerprints": replay_fps,
    "historical_provider_bound": provider_bound,
    "dynamic_sequence_packing_compatibility_status":
        anchor.get("dynamic_sequence_packing_compatibility_status"),
    "anchor_realization_status": anchor.get("anchor_realization_status"),
    "on_demand_anchor_ready": ready,
}, indent=2, sort_keys=True))
PY

grep -q '"on_demand_anchor_ready": true' "$PREFLIGHT" \
    || fail 22 "ON_DEMAND_ANCHOR_POST_AUDIT_FAILED"

###############################################################################
# Resume ONLY the terminal evaluator with the corrected anchor. Native backup
# remains disabled by the terminal artifact contract.
###############################################################################

TERMINAL_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$TERMINAL_CLI" \
    --project-root "$PROJECT" \
    --portfolio-artifact "$PORTFOLIO_ARTIFACT" \
    --monomer-gate-artifact "$MONOMER_ARTIFACT" \
    --interface-evidence-artifact "$INTERFACE_ARTIFACT" \
    --validity-gate-artifact "$VALIDITY_ARTIFACT" \
    --chemistry-artifact "$CHEMISTRY_ARTIFACT" \
    --anchor-realization-artifact "$ANCHOR_ARTIFACT" \
    --expected-candidate-count "$PORTFOLIO_COUNT" \
    --write \
    >"$TERMINAL_STDOUT" \
    2>"$TERMINAL_STDERR" \
    || TERMINAL_RC=$?

if [ "$TERMINAL_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_R3_R2_TERMINAL_EVALUATION_FAILED_AFTER_ON_DEMAND_ANCHOR_PASS"
        echo "ANCHOR_RC=0"
        echo "TERMINAL_RC=$TERMINAL_RC"
        echo "ANCHOR_ARTIFACT=$ANCHOR_ARTIFACT"
        echo "TERMINAL_EVALUATION_STARTED=true"
        echo "TERMINAL_EVALUATION_WRITTEN=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "TERMINAL_STDOUT=$TERMINAL_STDOUT"
        echo "TERMINAL_STDERR=$TERMINAL_STDERR"
        echo "NEXT=R46_R9_R4_AUDIT_TERMINAL_FAILURE_AFTER_HISTORICAL_ANCHOR_REPAIR"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R3_R2_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 23
fi

TERMINAL_STATUS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' \
      "$TERMINAL_STDOUT"
)"
TERMINAL_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("cache_path") or "")' \
      "$TERMINAL_STDOUT"
)"
TERMINAL_ARTIFACT_SHA="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' \
      "$TERMINAL_STDOUT"
)"

[ "$TERMINAL_STATUS" = "PASS" ] || fail 24 "TERMINAL_STATUS_NOT_PASS"
[ -s "$TERMINAL_ARTIFACT" ] || fail 24 "TERMINAL_ARTIFACT_MISSING"

###############################################################################
# Final terminal audit: exact pending backup payload, zero applied backup.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$TERMINAL_ARTIFACT" \
  "$PORTFOLIO_COUNT" \
  "$ANCHOR_ARTIFACT" \
  >"$FINAL_AUDIT" <<'PY'
from __future__ import annotations

import json
import pathlib
import sys

terminal_arg = pathlib.Path(sys.argv[1]).resolve()
expected_count = int(sys.argv[2])
anchor_path = pathlib.Path(sys.argv[3]).resolve()

sys.path.insert(0, str(terminal_arg.parents[2] / "src"))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

raw = json.loads(terminal_arg.read_text(encoding="utf-8"))
terminal_path, terminal = load_content_addressed(
    terminal_arg, raw["contract"]
)

decisions = terminal.get("decisions")
if not isinstance(decisions, list):
    decisions = []

backup_ready = (
    len(decisions) == expected_count
    and all(x.get("backup_ready") is True for x in decisions)
)
backup_unapplied = (
    len(decisions) == expected_count
    and all(x.get("backup_applied") is False for x in decisions)
    and all(
        int(x.get("native_terminal_tree_backup_count", -1)) == 0
        for x in decisions
    )
    and all(
        int(x.get("rl_replay_record_count", -1)) == 0
        for x in decisions
    )
)
payload_ready = (
    len(decisions) == expected_count
    and all(
        isinstance(x.get("pending_backup_payload"), dict)
        and x["pending_backup_payload"].get("candidate_id")
            == x.get("candidate_id")
        and x["pending_backup_payload"].get("root_id")
            == x.get("root_id")
        and x["pending_backup_payload"].get("task_id")
            == x.get("task_id")
        and x["pending_backup_payload"].get("terminal_node_id")
            == x.get("search_path_node_ids", [])[-1]
        and x["pending_backup_payload"].get("search_path_node_ids")
            == x.get("search_path_node_ids")
        and x["pending_backup_payload"].get("path_fingerprint")
            == x.get("path_fingerprint")
        and float(x["pending_backup_payload"].get("target_value"))
            == float(x.get("backup_value"))
        and x["pending_backup_payload"].get(
            "source_terminal_decision_fingerprint"
        ) == x.get("decision_fingerprint")
        for x in decisions
    )
)

ready = (
    int(terminal.get("candidate_count", -1)) == expected_count
    and int(terminal.get("rewarded_candidate_count", -1)) > 0
    and int(terminal.get("backup_ready_count", -1)) == expected_count
    and terminal.get("source_anchor_realization_sha256")
        == anchor_path.stem
    and terminal.get("terminal_metric_mapping_status") == "FROZEN"
    and terminal.get("production_terminal_evaluator_status") == "COMPLETE"
    and terminal.get("exactly_once_backup_status")
        == "PENDING_LEDGER_COMMIT"
    and int(terminal.get("native_terminal_tree_backup_count", -1)) == 0
    and int(terminal.get("rl_replay_record_count", -1)) == 0
    and terminal.get("production_mcts_eligible") is False
    and terminal.get("production_rl_training_eligible") is False
    and backup_ready
    and backup_unapplied
    and payload_ready
)

print(json.dumps({
    "terminal_artifact_sha256": terminal_path.stem,
    "candidate_count": terminal.get("candidate_count"),
    "terminal_status_counts": terminal.get("terminal_status_counts"),
    "rewarded_candidate_count":
        terminal.get("rewarded_candidate_count"),
    "backup_ready_count": terminal.get("backup_ready_count"),
    "terminal_reward_minimum":
        terminal.get("terminal_reward_minimum"),
    "terminal_reward_median":
        terminal.get("terminal_reward_median"),
    "terminal_reward_maximum":
        terminal.get("terminal_reward_maximum"),
    "metric_config_fingerprint":
        terminal.get("metric_config_fingerprint"),
    "backup_ready_all": backup_ready,
    "backup_applied_none": backup_unapplied,
    "pending_backup_payload_ready": payload_ready,
    "first_controlled_real_terminal_evaluation_ready": ready,
}, indent=2, sort_keys=True))
PY

grep -q '"first_controlled_real_terminal_evaluation_ready": true' \
    "$FINAL_AUDIT" || fail 25 "FINAL_TERMINAL_AUDIT_FAILED"

###############################################################################
# Source / active-registry immutability.
###############################################################################

ANCHOR_SHA_AFTER="$(sha "$ANCHOR_CLI")"
TERMINAL_SHA_AFTER="$(sha "$TERMINAL_CLI")"
REPLAY_SHA_AFTER="$(sha "$REPLAY_SRC")"
PROVIDER_SHA_AFTER="$(sha "$PROVIDER_SRC")"

SOURCES_UNCHANGED=true
for pair in \
    "$ANCHOR_SHA_BEFORE:$ANCHOR_SHA_AFTER" \
    "$TERMINAL_SHA_BEFORE:$TERMINAL_SHA_AFTER" \
    "$REPLAY_SHA_BEFORE:$REPLAY_SHA_AFTER" \
    "$PROVIDER_SHA_BEFORE:$PROVIDER_SHA_AFTER"
do
    before="${pair%%:*}"
    after="${pair##*:}"
    [ "$before" = "$after" ] || SOURCES_UNCHANGED=false
done

REGISTRY_UNCHANGED=true
if [ "$REGISTRY_PRESENT" = true ]; then
    REGISTRY_SHA_AFTER="$(sha "$REGISTRY")"
    [ "$REGISTRY_SHA_BEFORE" = "$REGISTRY_SHA_AFTER" ] \
        || REGISTRY_UNCHANGED=false
fi

[ "$SOURCES_UNCHANGED" = true ] \
    || fail 26 "TERMINAL_SOURCE_CHANGED_DURING_R46_R9_R3"
[ "$REGISTRY_UNCHANGED" = true ] \
    || fail 26 "MODEL_REGISTRY_CHANGED_DURING_R46_R9_R3"

STATUS_COUNTS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["terminal_status_counts"],separators=(",",":")))' \
      "$FINAL_AUDIT"
)"
REWARDED_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["rewarded_candidate_count"])' \
      "$FINAL_AUDIT"
)"
BACKUP_READY_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["backup_ready_count"])' \
      "$FINAL_AUDIT"
)"
REWARD_MIN="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["terminal_reward_minimum"])' \
      "$FINAL_AUDIT"
)"
REWARD_MED="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["terminal_reward_median"])' \
      "$FINAL_AUDIT"
)"
REWARD_MAX="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["terminal_reward_maximum"])' \
      "$FINAL_AUDIT"
)"
METRIC_FP="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["metric_config_fingerprint"])' \
      "$FINAL_AUDIT"
)"
ANCHOR_MODE="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("terminal_packing_evidence_mode"))' \
      "$PREFLIGHT"
)"
ANCHOR_REPLAY_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("on_demand_terminal_replay_count"))' \
      "$PREFLIGHT"
)"

{
    echo "CLASSIFICATION=R46_R9_R3_R2_FIRST_CONTROLLED_REAL_MCTS_PORTFOLIO_TERMINAL_EVALUATION_PROVEN_WITH_HISTORICAL_ON_DEMAND_PACKING_REPLAY_AND_NATIVE_BACKUP_DISABLED"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=true"
    echo "GPU_USED=false"
    echo "ESMFOLD_INFERENCE_EXECUTED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"

    echo "ANCHOR_FAILURE_ROOT_CAUSE=PRECOMPUTED_PACKING_INVENTORY_STALE_FOR_DYNAMIC_MCTS_SEQUENCE"
    echo "ON_DEMAND_TERMINAL_PACKING_REPLAY_USED=true"
    echo "R46_R9_R3_RESOLVER_BUG_FIXED=true"
    echo "R46_R9_R3_R1_JSON_FIELD_BINDING_BUG_FIXED=true"
    echo "RESOLVER_HISTORICAL_PARAMETER_KEYS_READY=true"
    echo "CURRENT_CONFIG_SELECTION_VALUES_USED_FOR_HISTORICAL_REPLAY=false"
    echo "HISTORICAL_SELECTION_PARAMETERS_APPLIED_AT_REPLAYER_CONSTRUCTION=true"
    echo "HISTORICAL_SEARCH_PROVIDER_AUTHORITY_RESTORED=true"
    echo "HISTORICAL_PROVIDER_ID=$PROVIDER_ID"
    echo "HISTORICAL_CANDIDATE_LIMIT=$CANDIDATE_LIMIT"
    echo "HISTORICAL_CUMULATIVE_PROBABILITY=$CUMULATIVE"
    echo "PREFLIGHT_REPLAY_COUNT=$REPLAY_COUNT"

    echo "ANCHOR_REALIZATION_EXECUTED=true"
    echo "ANCHOR_REALIZATION_ARTIFACT=$ANCHOR_ARTIFACT"
    echo "ANCHOR_REALIZATION_ARTIFACT_SHA256=$ANCHOR_ARTIFACT_SHA"
    echo "ANCHOR_CANDIDATE_COUNT=$ANCHOR_COUNT"
    echo "TERMINAL_PACKING_EVIDENCE_MODE=$ANCHOR_MODE"
    echo "ON_DEMAND_TERMINAL_REPLAY_COUNT=$ANCHOR_REPLAY_COUNT"
    echo "DYNAMIC_SEQUENCE_PACKING_COMPATIBILITY_STATUS=VERIFIED"

    echo "TERMINAL_EVALUATION_STARTED=true"
    echo "TERMINAL_EVALUATION_WRITTEN=true"
    echo "TERMINAL_EVALUATION_ARTIFACT=$TERMINAL_ARTIFACT"
    echo "TERMINAL_EVALUATION_ARTIFACT_SHA256=$TERMINAL_ARTIFACT_SHA"
    echo "TERMINAL_CANDIDATE_COUNT=$PORTFOLIO_COUNT"
    echo "TERMINAL_STATUS_COUNTS=$STATUS_COUNTS"
    echo "REWARDED_CANDIDATE_COUNT=$REWARDED_COUNT"
    echo "BACKUP_READY_COUNT=$BACKUP_READY_COUNT"
    echo "TERMINAL_REWARD_MINIMUM=$REWARD_MIN"
    echo "TERMINAL_REWARD_MEDIAN=$REWARD_MED"
    echo "TERMINAL_REWARD_MAXIMUM=$REWARD_MAX"
    echo "TERMINAL_METRIC_CONFIG_FINGERPRINT=$METRIC_FP"

    echo "TERMINAL_METRIC_MAPPING_STATUS=FROZEN"
    echo "PRODUCTION_TERMINAL_EVALUATOR_STATUS=COMPLETE"
    echo "EXACTLY_ONCE_BACKUP_STATUS=PENDING_LEDGER_COMMIT"
    echo "PENDING_BACKUP_PAYLOAD_READY=true"

    echo "NATIVE_BACKUP_STARTED=false"
    echo "NATIVE_BACKUP_APPLIED=false"
    echo "MCTS_USED=false"
    echo "SAME_TREE_CONTINUATION_STARTED=false"
    echo "REPLAY_MODIFIED=false"
    echo "TRAINING_STARTED=false"
    echo "PROMOTION_STARTED=false"
    echo "CHECKPOINT_MODIFIED=false"
    echo "REGISTRY_MODIFIED=false"

    echo "TERMINAL_SOURCES_UNCHANGED=true"
    echo "MODEL_REGISTRY_UNCHANGED=true"
    echo "FIRST_CONTROLLED_REAL_TERMINAL_EVALUATION_READY=true"
    echo "R46_R10_EXACTLY_ONCE_NATIVE_BACKUP_PRECHECK_INPUT_READY=true"

    echo "NEXT=120F30E_R9F_C3_R8C13_R46_R10_AUDIT_PENDING_BACKUP_PAYLOAD_AND_EXACTLY_ONCE_NATIVE_TREE_COMMIT_BOUNDARY_BEFORE_ANY_BACKUP"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R3_R2_STATUS=PASS"

    echo "RESOLVER=$RESOLVER"
    echo "ANCHOR_PREFLIGHT=$PREFLIGHT"
    echo "ANCHOR_STDOUT=$ANCHOR_STDOUT"
    echo "ANCHOR_STDERR=$ANCHOR_STDERR"
    echo "TERMINAL_STDOUT=$TERMINAL_STDOUT"
    echo "TERMINAL_STDERR=$TERMINAL_STDERR"
    echo "FINAL_AUDIT=$FINAL_AUDIT"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
