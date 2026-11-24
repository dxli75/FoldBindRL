#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R2"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_real_provider_raw_evidence_canary.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_run_real_provider_raw_evidence_persistence_canary.log"

mkdir -p "$TMP_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R2_STATUS=FAIL\n'
    printf 'RC=1512\n'
    printf 'REASON=%s\n' "$reason"
    printf 'REAL_PROVIDER_CALLED=false\n'
    printf 'PRODUCTION_PUCT_WIRED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'STDERR=%s\n' "$STDERR"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

for required in \
  "$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py" \
  "$PROJECT/src/foldbindrl/mcts/raw_packing_evidence_persistence.py" \
  "$PROJECT/src/foldbindrl/mcts/on_demand_packing_positive_control.py"; do
  [[ -f "$required" ]] || fail "MISSING_REQUIRED_RUNTIME:${required}"
done

PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$RESULT" <<'PY' 2>"$STDERR" || fail "REAL_PROVIDER_RAW_EVIDENCE_CANARY_FAILED"
from __future__ import annotations

import hashlib
import json
import os
import sys
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
result_path = Path(sys.argv[2])
cache = project / "cache"

from foldbindrl.context.generalized_multi_scaffold import sha256_file
from foldbindrl.mcts.on_demand_packing_positive_control import (
    build_known_packing_positive_controls,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.rotamer_library.bbdep_candidate import BBDepCandidateProvider
from foldbindrl.rotamer_library.coordinate_expander import (
    BiopythonRotamerCoordinateExpander,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def load(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text())
    if not isinstance(value, dict):
        raise RuntimeError(f"artifact root is not an object: {path}")
    return value


def content_addressed(path: Path) -> bool:
    return path.is_file() and len(path.stem) == 64 and sha256_file(path) == path.stem


def json_artifacts() -> list[Path]:
    return [p for p in cache.rglob("*.json") if len(p.stem) == 64]


artifacts = json_artifacts()
docs: dict[Path, dict[str, Any]] = {}
for path in artifacts:
    try:
        doc = load(path)
    except Exception:
        continue
    docs[path] = doc

verified_candidates = [
    p for p, d in docs.items()
    if d.get("contract") == "rotamer-verified-mcts-context-collection-v1"
    and isinstance(d.get("contexts"), list)
    and any(x.get("packing_alternatives") for x in d["contexts"] if isinstance(x, dict))
    and content_addressed(p)
]
preferred_verified = cache / "rotamer_verified_contexts" / (
    "9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
)
if preferred_verified in verified_candidates:
    verified_path = preferred_verified
elif verified_candidates:
    verified_path = max(verified_candidates, key=lambda p: p.stat().st_mtime_ns)
else:
    raise RuntimeError("no content-addressed verified context with packing alternatives")

verified = docs[verified_path]
source_sha = str(verified.get("source_context_artifact_sha256", ""))
context_candidates = [
    p for p, d in docs.items()
    if p.stem == source_sha
    and d.get("contract") == "generalized-multi-scaffold-pose-context-collection-v1"
    and content_addressed(p)
]
if len(context_candidates) != 1:
    raise RuntimeError(f"expected one source context artifact, found {len(context_candidates)}")
context_path = context_candidates[0]
contexts = docs[context_path]


def sha_references(value: Any):
    if isinstance(value, dict):
        for nested in value.values():
            yield from sha_references(nested)
    elif isinstance(value, list):
        for nested in value:
            yield from sha_references(nested)
    elif isinstance(value, str) and len(value) == 64:
        try:
            int(value, 16)
        except ValueError:
            return
        yield value


referenced = set(sha_references(contexts)) | set(sha_references(verified))
field_candidates = [
    p for p, d in docs.items()
    if p.stem in referenced
    and (
        "interaction_field" in str(d.get("contract", "")).lower()
        or ("receptor_sha256" in d and "field" in p.parent.name.lower())
    )
]
if not field_candidates:
    field_candidates = [
        p for p, d in docs.items()
        if d.get("receptor_sha256") == contexts.get("receptor_sha256")
        and "field" in p.parent.name.lower()
    ]
if not field_candidates:
    raise RuntimeError("interaction-field artifact cannot be resolved")
field_path = max(field_candidates, key=lambda p: p.stat().st_mtime_ns)


def existing_path_values(value: Any):
    if isinstance(value, dict):
        for nested in value.values():
            yield from existing_path_values(nested)
    elif isinstance(value, list):
        for nested in value:
            yield from existing_path_values(nested)
    elif isinstance(value, str) and value.startswith("/"):
        path = Path(value)
        if path.exists():
            yield path


path_values = list(existing_path_values(contexts)) + list(existing_path_values(docs[field_path]))
receptor_sha = str(contexts.get("receptor_sha256", docs[field_path].get("receptor_sha256", "")))
receptor_candidates = [
    p for p in path_values if p.is_file() and hashlib.sha256(p.read_bytes()).hexdigest() == receptor_sha
]
if not receptor_candidates:
    raise RuntimeError("authoritative receptor path cannot be resolved")
receptor_path = receptor_candidates[0]

scaffold_root = Path('/public/ldx/x_proj/FoldBindRL_next/resources/scaffold_library/raw/cao_2021/scaffolds').resolve()
if not scaffold_root.is_dir():
    raise RuntimeError(f"authoritative scaffold root is absent: {scaffold_root}")
relative_paths = [
    str(x.get("relative_path", ""))
    for x in contexts.get("scaffolds", [])
    if isinstance(x, dict) and x.get("relative_path")
]
if relative_paths and not any((scaffold_root / value).is_file() for value in relative_paths[:64]):
    raise RuntimeError("authoritative scaffold root does not contain context scaffold paths")

index_path = None
for path in artifacts:
    try:
        provider = BBDepCandidateProvider(project_root=project, index_artifact=path)
    except Exception:
        continue
    else:
        provider.close()
        index_path = path
        break
if index_path is None:
    raise RuntimeError("BBDep index artifact cannot be resolved")

geometry_path = None
for path in artifacts:
    try:
        BiopythonRotamerCoordinateExpander(project_root=project, geometry_audit_artifact=path)
    except Exception:
        continue
    else:
        geometry_path = path
        break
if geometry_path is None:
    raise RuntimeError("geometry audit artifact cannot be resolved")

controls = build_known_packing_positive_controls(
    generalized_contexts=contexts,
    verified_contexts=verified,
    request_limit=32,
)
if not controls:
    raise RuntimeError("no known-packing positive control was built")

resolver = StaticGeometryResolver(
    project_root=project,
    context_artifact=context_path,
    verified_context_artifact=verified_path,
    field_artifact=field_path,
    scaffold_root=scaffold_root,
    receptor_path=receptor_path,
)
config = OnDemandRotamerPackingConfig(
    maximum_candidates_per_amino_acid=32,
    cumulative_probability=0.995,
)
raw_root = project / "cache" / "on_demand_raw_packing_evidence"
raw_root.mkdir(parents=True, exist_ok=True)

evaluated = 0
feasible = None
provider_id = None
with BBDepOnDemandPackingProvider(
    project_root=project,
    resolver=resolver,
    context_artifact=context_path,
    verified_context_artifact=verified_path,
    index_artifact=index_path,
    geometry_audit_artifact=geometry_path,
    config=config,
) as provider:
    provider_id = provider.provider_id
    for control in controls:
        evaluated += 1
        geometry = resolver.resolve(control.request.context_id)
        decision = provider.evaluate(control.request, geometry)
        if decision.feasible and decision.packing_fingerprints:
            feasible = (control, decision)
            break

if feasible is None:
    raise RuntimeError(f"no feasible real positive control among {evaluated} requests")

control, decision = feasible
verified_files = []
for fingerprint in decision.packing_fingerprints:
    path = raw_root / f"{fingerprint}.json"
    if not path.is_file():
        raise RuntimeError(f"raw evidence was not persisted: {fingerprint}")
    doc = load(path)
    raw = doc.get("raw_evidence")
    if not isinstance(raw, dict):
        raise RuntimeError("persisted raw evidence is absent")
    if doc.get("packing_fingerprint") != fingerprint or raw.get("packing_fingerprint") != fingerprint:
        raise RuntimeError("persisted packing fingerprint identity differs")
    if not raw.get("assignments") or not raw.get("nodes"):
        raise RuntimeError("persisted assignments/nodes are incomplete")
    verified_files.append(str(path))

payload = {
    "status": "PASS",
    "contract": "stage121r3g-b-b-r2-real-provider-raw-evidence-canary-v1",
    "real_provider_called": True,
    "real_bbdep_and_geometry_chain_called": True,
    "evaluated_request_count": evaluated,
    "feasible_request_count": 1,
    "provider_id": provider_id,
    "context_id": control.request.context_id,
    "decision_fingerprint": decision.decision_fingerprint,
    "persisted_packing_fingerprint_count": len(decision.packing_fingerprints),
    "persisted_packing_fingerprints": list(decision.packing_fingerprints),
    "persisted_raw_evidence_files": verified_files,
    "assignments_and_nodes_roundtrip_verified": True,
    "context_artifact": str(context_path),
    "verified_context_artifact": str(verified_path),
    "field_artifact": str(field_path),
    "index_artifact": str(index_path),
    "geometry_audit_artifact": str(geometry_path),
    "historical_packing_evidence_recovered": False,
    "production_puct_wired": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3G_B_B_R3_NORMALIZE_LIVE_RAW_EVIDENCE_INTO_MANDATORY_RECEIPTS",
}
result_path.write_text(json.dumps(payload, sort_keys=True) + "\n")
PY

PERSISTED_COUNT="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["persisted_packing_fingerprint_count"])' "$RESULT")"
EVALUATED_COUNT="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["evaluated_request_count"])' "$RESULT")"

{
  printf 'STAGE_121R3G_B_B_R2_STATUS=PASS\n'
  printf 'REAL_PROVIDER_CALLED=true\n'
  printf 'REAL_BBDEP_AND_GEOMETRY_CHAIN_CALLED=true\n'
  printf 'EVALUATED_REQUEST_COUNT=%s\n' "$EVALUATED_COUNT"
  printf 'FEASIBLE_REQUEST_COUNT=1\n'
  printf 'PERSISTED_PACKING_FINGERPRINT_COUNT=%s\n' "$PERSISTED_COUNT"
  printf 'ASSIGNMENTS_AND_NODES_ROUNDTRIP_VERIFIED=true\n'
  printf 'HISTORICAL_PACKING_EVIDENCE_RECOVERED=false\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'RESULT=%s\n' "$RESULT"
  printf 'NEXT_STAGE=121R3G_B_B_R3_NORMALIZE_LIVE_RAW_EVIDENCE_INTO_MANDATORY_RECEIPTS\n'
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"

cat "$RESULT"
