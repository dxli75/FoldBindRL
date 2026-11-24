#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R45"
TMP_ROOT="/tmp/a_x"

R44R5_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_R5_context_lineage.json"
R44R5_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R44_R5_audit_exact_context_artifact_consumer_producer_lineage_and_sha_resolution.sh"
R44R5_SCRIPT_SHA="2687a6759583ee0d643c2946df4328401f88e835b1c0afd23a842c74512893f2"

DYNAMIC_AUTH_SHA="0f1144cf4bce0d8264c6901de3589ccfc30a8c08adc74e93239e7438a3c9fe47"
DYNAMIC_AUTH="$PROJECT/cache/controlled_terminal_only_dynamic_artifact_provenance_authorities/${DYNAMIC_AUTH_SHA}.json"

LEGACY_AUTH_SHA="cc8c9c2950979c0074efb6d23391c7de6be6ff3bcbccea222e0bc40c86c5ed72"
LEGACY_AUTH="$PROJECT/cache/controlled_terminal_only_legacy_invocation_authorities/${LEGACY_AUTH_SHA}.json"

RUNTIME_AUTH_SHA="9c2970f078266cf4fce38cb1353b36dc01cb29ea98122b131c856d4074c44ab4"
RUNTIME_AUTH="$PROJECT/cache/controlled_terminal_only_runtime_binding_authorities/${RUNTIME_AUTH_SHA}.json"

ENTRY_AUTH_SHA="ac2bba2e60ec0e61370e51f78ebf3c2ff4e69fdf3f99cbebd129bd95ecbf7b5f"
ENTRY_AUTH="$PROJECT/cache/controlled_terminal_only_entrypoint_contract_authorities/${ENTRY_AUTH_SHA}.json"

CORRECTED_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_SHA}.json"

ESMFOLD_AUTH_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTH="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTH_SHA}.json"

WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
WORKPLAN="$PROJECT/cache/terminal_workplans/${WORKPLAN_SHA}.json"

ENTRYPOINT_REL="scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRYPOINT="$PROJECT/$ENTRYPOINT_REL"
ENTRYPOINT_PRE_SHA="b64db4fe6ee6acf599fd1023c300074cd192454d1ff4d3efaee0b09d750fe082"

ENTRYPOINT_TEST_REL="tests/unit/run/test_controlled_terminal_only_evaluation.py"
ENTRYPOINT_TEST="$PROJECT/$ENTRYPOINT_TEST_REL"
ENTRYPOINT_TEST_PRE_SHA="044f6ce672ff16748d04dc3909eece130ee11a4df8ef94d77215333ce1226586"

POST_ADAPTER="$PROJECT/src/foldbindrl/runtime/terminal_post_esmfold_downstream_adapter.py"
POST_ADAPTER_SHA="b7473cd64fa3dcf8f749973ad0635b1af13c3ff9359b62cc3ccf330bcb067acd"

DYNAMIC_MODULE_REL="src/foldbindrl/runtime/terminal_dynamic_artifact_provenance.py"
DYNAMIC_MODULE="$PROJECT/$DYNAMIC_MODULE_REL"
DYNAMIC_TEST_REL="tests/unit/runtime/test_terminal_dynamic_artifact_provenance.py"
DYNAMIC_TEST="$PROJECT/$DYNAMIC_TEST_REL"

MONOMER_REL="scripts/data/evaluate_production_monomer_gate.py"
MONOMER="$PROJECT/$MONOMER_REL"
MONOMER_SHA="37aed20ece2fae1a9c32587fce1993bc4b1021dc5222e16f59ed902d5d7be3da"

VALIDITY_REL="scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
VALIDITY="$PROJECT/$VALIDITY_REL"
VALIDITY_SHA="684afe90a42ba1d2a60f33e016cab7d201962c0cb85cfd5e9012fcb0d3f1c9a2"

INTERFACE_REL="scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE="$PROJECT/$INTERFACE_REL"
INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
CONTEXT_SHA="3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218"

SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"
SCAFFOLD_COUNT="66808"
SCAFFOLD_MANIFEST_SHA="25eb047c1a085e338b77fb83172d62fc73577adc80e8dfb269de595391f0d7c4"

BACKUP_ROOT="${TMP_ROOT}/${STAGE}_source_backup"
BACKUP_MANIFEST="$BACKUP_ROOT/manifest.json"
STAGE_ROOT="${TMP_ROOT}/${STAGE}_staging"

PROBE_REPORT="${TMP_ROOT}/${STAGE}_nonexecuting_dynamic_binding_probe.json"
REPORT="${TMP_ROOT}/${STAGE}_dynamic_binding_install.json"
DETAILS="${TMP_ROOT}/${STAGE}_dynamic_binding_install.txt"
LOG="${TMP_ROOT}/${STAGE}_dynamic_binding_install.log"

rm -rf "$STAGE_ROOT"
mkdir -p "$STAGE_ROOT" "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "BACKUP_MANIFEST=${BACKUP_MANIFEST}"
  echo "PROBE_REPORT=${PROBE_REPORT}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  exit "$rc"
}

for p in \
  "$R44R5_REPORT" "$R44R5_SCRIPT" "$DYNAMIC_AUTH" \
  "$LEGACY_AUTH" "$RUNTIME_AUTH" "$ENTRY_AUTH" "$CORRECTED" "$ESMFOLD_AUTH" \
  "$WORKPLAN" "$ENTRYPOINT" "$ENTRYPOINT_TEST" "$POST_ADAPTER" \
  "$MONOMER" "$VALIDITY" "$INTERFACE" "$CONTEXT"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -d "$SCAFFOLD_ROOT" ] || fail 120 "SCAFFOLD_ROOT_MISSING"
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

sha256sum "$R44R5_SCRIPT" | grep -q "^${R44R5_SCRIPT_SHA}  " || fail 120 "R44_R5_SCRIPT_SHA_DIFFERS"
sha256sum "$DYNAMIC_AUTH" | grep -q "^${DYNAMIC_AUTH_SHA}  " || fail 120 "DYNAMIC_AUTH_SHA_DIFFERS"
sha256sum "$LEGACY_AUTH" | grep -q "^${LEGACY_AUTH_SHA}  " || fail 120 "LEGACY_AUTH_SHA_DIFFERS"
sha256sum "$RUNTIME_AUTH" | grep -q "^${RUNTIME_AUTH_SHA}  " || fail 120 "RUNTIME_AUTH_SHA_DIFFERS"
sha256sum "$ENTRY_AUTH" | grep -q "^${ENTRY_AUTH_SHA}  " || fail 120 "ENTRY_AUTH_SHA_DIFFERS"
sha256sum "$CORRECTED" | grep -q "^${CORRECTED_SHA}  " || fail 120 "CORRECTED_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTH" | grep -q "^${ESMFOLD_AUTH_SHA}  " || fail 120 "ESMFOLD_AUTH_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$ENTRYPOINT" | grep -q "^${ENTRYPOINT_PRE_SHA}  " || fail 120 "ENTRYPOINT_PRE_SHA_DIFFERS"
sha256sum "$ENTRYPOINT_TEST" | grep -q "^${ENTRYPOINT_TEST_PRE_SHA}  " || fail 120 "ENTRYPOINT_TEST_PRE_SHA_DIFFERS"
sha256sum "$POST_ADAPTER" | grep -q "^${POST_ADAPTER_SHA}  " || fail 120 "POST_ADAPTER_SHA_DIFFERS"
sha256sum "$MONOMER" | grep -q "^${MONOMER_SHA}  " || fail 120 "MONOMER_SHA_DIFFERS"
sha256sum "$VALIDITY" | grep -q "^${VALIDITY_SHA}  " || fail 120 "VALIDITY_SHA_DIFFERS"
sha256sum "$INTERFACE" | grep -q "^${INTERFACE_SHA}  " || fail 120 "INTERFACE_SHA_DIFFERS"
sha256sum "$CONTEXT" | grep -q "^${CONTEXT_SHA}  " || fail 120 "CONTEXT_SHA_DIFFERS"

# ---------------------------------------------------------------------------
# A. Authority/source preflight + byte-identical backup.
# ---------------------------------------------------------------------------
rc=0
"$PYTHON" - \
  "$PROJECT" "$R44R5_REPORT" \
  "$DYNAMIC_AUTH" "$DYNAMIC_AUTH_SHA" \
  "$LEGACY_AUTH" "$LEGACY_AUTH_SHA" \
  "$RUNTIME_AUTH" "$RUNTIME_AUTH_SHA" \
  "$ENTRY_AUTH" "$ENTRY_AUTH_SHA" \
  "$CORRECTED" "$CORRECTED_SHA" \
  "$ESMFOLD_AUTH" "$ESMFOLD_AUTH_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_PRE_SHA" \
  "$ENTRYPOINT_TEST" "$ENTRYPOINT_TEST_PRE_SHA" \
  "$POST_ADAPTER" "$POST_ADAPTER_SHA" \
  "$MONOMER" "$MONOMER_REL" "$MONOMER_SHA" \
  "$VALIDITY" "$VALIDITY_REL" "$VALIDITY_SHA" \
  "$INTERFACE" "$INTERFACE_REL" "$INTERFACE_SHA" \
  "$CONTEXT" "$CONTEXT_SHA" \
  "$SCAFFOLD_ROOT" "$SCAFFOLD_COUNT" "$SCAFFOLD_MANIFEST_SHA" \
  "$DYNAMIC_MODULE_REL" "$DYNAMIC_TEST_REL" \
  "$BACKUP_ROOT" "$BACKUP_MANIFEST" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations
import hashlib, json, shutil, sys
from pathlib import Path

(
    _,
    project_s, r44_s,
    dyn_s, dyn_sha,
    legacy_s, legacy_sha,
    runtime_s, runtime_sha,
    entry_auth_s, entry_auth_sha,
    corrected_s, corrected_sha,
    esmfold_s, esmfold_sha,
    workplan_s, workplan_sha,
    entrypoint_s, entrypoint_sha,
    entrypoint_test_s, entrypoint_test_sha,
    post_s, post_sha,
    monomer_s, monomer_rel, monomer_sha,
    validity_s, validity_rel, validity_sha,
    interface_s, interface_rel, interface_sha,
    context_s, context_sha,
    scaffold_root_s, scaffold_count_s, scaffold_manifest_sha,
    dynamic_module_rel, dynamic_test_rel,
    backup_root_s, manifest_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R44 = Path(r44_s).resolve()
DYN = Path(dyn_s).resolve()
LEGACY = Path(legacy_s).resolve()
RUNTIME = Path(runtime_s).resolve()
ENTRY_AUTH = Path(entry_auth_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD = Path(esmfold_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
ENTRYPOINT_TEST = Path(entrypoint_test_s).resolve()
POST = Path(post_s).resolve()
MONOMER = Path(monomer_s).resolve()
VALIDITY = Path(validity_s).resolve()
INTERFACE = Path(interface_s).resolve()
CONTEXT = Path(context_s).resolve()
SCAFFOLD_ROOT = Path(scaffold_root_s).resolve()
SCAFFOLD_COUNT = int(scaffold_count_s)
BACKUP_ROOT = Path(backup_root_s).resolve()
MANIFEST = Path(manifest_s).resolve()

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise SystemExit(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def scaffold_manifest(root: Path) -> tuple[int, str]:
    rows = []
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        if path.suffix.lower() not in {".pdb", ".cif", ".mmcif", ".ent"}:
            continue
        rows.append([str(path.relative_to(root)), sha(path), path.stat().st_size])
    rows.sort()
    raw = (json.dumps(rows, ensure_ascii=False, separators=(",", ":")) + "\n").encode()
    return len(rows), hashlib.sha256(raw).hexdigest()

r44 = load(R44)
dyn = load(DYN)
entry_auth = load(ENTRY_AUTH)
corrected = load(CORRECTED)

if r44.get("status") != "PASS":
    raise SystemExit("R44_R5_NOT_PASS")
if r44.get("dynamic_provenance_chain_ready") is not True:
    raise SystemExit("R44_R5_DYNAMIC_PROVENANCE_NOT_READY")
if r44.get("blockers") != []:
    raise SystemExit("R44_R5_BLOCKERS_PRESENT")
if r44.get("context_resolution_mode") != "EXISTING_CURRENT_CONTEXT_ARTIFACT":
    raise SystemExit("R44_R5_CONTEXT_MODE_DIFFERS")
if r44.get("existing_context_selected", {}).get("path") != str(CONTEXT):
    raise SystemExit("R44_R5_CONTEXT_PATH_DIFFERS")
if r44.get("existing_context_selected", {}).get("sha256") != context_sha:
    raise SystemExit("R44_R5_CONTEXT_SHA_DIFFERS")
if r44.get("dynamic_provenance_authority_sha256") != dyn_sha:
    raise SystemExit("R44_R5_DYNAMIC_AUTH_SHA_DIFFERS")

for path, expected, label in (
    (DYN, dyn_sha, "DYNAMIC_AUTH"),
    (LEGACY, legacy_sha, "LEGACY_AUTH"),
    (RUNTIME, runtime_sha, "RUNTIME_AUTH"),
    (ENTRY_AUTH, entry_auth_sha, "ENTRY_AUTH"),
    (CORRECTED, corrected_sha, "CORRECTED"),
    (ESMFOLD, esmfold_sha, "ESMFOLD_AUTH"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (ENTRYPOINT, entrypoint_sha, "ENTRYPOINT"),
    (ENTRYPOINT_TEST, entrypoint_test_sha, "ENTRYPOINT_TEST"),
    (POST, post_sha, "POST_ADAPTER"),
    (MONOMER, monomer_sha, "MONOMER"),
    (VALIDITY, validity_sha, "VALIDITY"),
    (INTERFACE, interface_sha, "INTERFACE"),
    (CONTEXT, context_sha, "CONTEXT"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_SHA_DIFFERS")

if dyn.get("contract") != "controlled-terminal-only-dynamic-artifact-provenance-authority-v2":
    raise SystemExit("DYNAMIC_AUTH_CONTRACT_DIFFERS")
if dyn.get("dynamic_artifact_provenance_chain_ready") is not True:
    raise SystemExit("DYNAMIC_AUTH_CHAIN_NOT_READY")
if dyn.get("dynamic_artifact_producers_bound_yet") is not False:
    raise SystemExit("DYNAMIC_AUTH_ALREADY_BOUND")
if dyn.get("real_terminal_execution_allowed_yet") is not False:
    raise SystemExit("DYNAMIC_AUTH_EXECUTION_ALLOWED")
if dyn.get("first_real_smoke_allowed_yet") is not False:
    raise SystemExit("DYNAMIC_AUTH_SMOKE_ALLOWED")

selected = dyn.get("selected_producers")
if not isinstance(selected, dict):
    raise SystemExit("DYNAMIC_AUTH_SELECTED_PRODUCERS_MISSING")
for role, rel, digest in (
    ("monomer_gate", monomer_rel, monomer_sha),
    ("validity_gate", validity_rel, validity_sha),
    ("interface_evidence", interface_rel, interface_sha),
):
    rec = selected.get(role)
    if not isinstance(rec, dict):
        raise SystemExit(f"DYNAMIC_AUTH_{role.upper()}_MISSING")
    if rec.get("path") != rel or rec.get("source_sha256") != digest:
        raise SystemExit(f"DYNAMIC_AUTH_{role.upper()}_SOURCE_DIFFERS")

context = dyn.get("monomer_context_resolution", {}).get("existing_context")
if not isinstance(context, dict):
    raise SystemExit("DYNAMIC_AUTH_EXISTING_CONTEXT_MISSING")
if context.get("path") != str(CONTEXT) or context.get("sha256") != context_sha:
    raise SystemExit("DYNAMIC_AUTH_EXISTING_CONTEXT_DIFFERS")

scaffold = dyn.get("monomer_scaffold_root")
if not isinstance(scaffold, dict):
    raise SystemExit("DYNAMIC_AUTH_SCAFFOLD_MISSING")
if scaffold.get("path") != str(SCAFFOLD_ROOT):
    raise SystemExit("DYNAMIC_AUTH_SCAFFOLD_PATH_DIFFERS")
if scaffold.get("structure_count") != SCAFFOLD_COUNT:
    raise SystemExit("DYNAMIC_AUTH_SCAFFOLD_COUNT_DIFFERS")
if scaffold.get("manifest_sha256") != scaffold_manifest_sha:
    raise SystemExit("DYNAMIC_AUTH_SCAFFOLD_MANIFEST_DIFFERS")

actual_count, actual_manifest = scaffold_manifest(SCAFFOLD_ROOT)
if actual_count != SCAFFOLD_COUNT:
    raise SystemExit("CURRENT_SCAFFOLD_COUNT_CHANGED")
if actual_manifest != scaffold_manifest_sha:
    raise SystemExit("CURRENT_SCAFFOLD_MANIFEST_CHANGED")

if entry_auth.get("production_execution_allowed_yet") is not False:
    raise SystemExit("ENTRY_AUTH_EXECUTION_ALLOWED")
if corrected.get("execution_allowed_yet") is not False:
    raise SystemExit("CORRECTED_BINDING_EXECUTION_ALLOWED")

# Fail closed if a static-looking resolution is incorrectly used for current-run
# ESMFold or Boltz result artifacts. These must remain explicit runtime roles.
resolution = dyn.get("producer_required_input_resolution")
if not isinstance(resolution, dict):
    raise SystemExit("DYNAMIC_AUTH_REQUIRED_INPUT_RESOLUTION_MISSING")

def resolution_for(role: str, option: str) -> str | None:
    record = resolution.get(role)
    if not isinstance(record, dict):
        return None
    for item in record.get("required_inputs", []):
        if isinstance(item, dict) and item.get("option") == option:
            return item.get("resolution")
    return None

esmfold_resolution = resolution_for("monomer_gate", "--esmfold-run-artifact")
boltz_resolution = resolution_for("interface_evidence", "--boltz-run-artifact")

# ESMFold artifact may be expressed by the R41 resident compatibility role.
if esmfold_resolution not in {
    "R41_RESIDENT_PDB_OR_ESMFOLD_COMPATIBILITY",
    "R41_RESIDENT_PDB_HANDOFF",
    "R41_RESIDENT_PDB_OR_COMPATIBILITY_MANIFEST",
}:
    raise SystemExit(
        "CURRENT_RUN_ESMFOLD_ARTIFACT_SEMANTICS_NOT_EXPLICIT:"
        + repr(esmfold_resolution)
    )

# Boltz result must NOT be treated as an immutable/frozen artifact from a past run.
if boltz_resolution in {
    "FROZEN_AUTHORITY_EXISTING_PATH",
    "FROZEN_STATIC_CONFIG_VALUE",
    "HISTORICAL_EXISTING_PATH",
    "HISTORICAL_EXPLICIT_VALUE",
}:
    # Do not modify source. R46 must explicitly bind the current-run Boltz
    # producer before any real execution.
    boltz_current_run_binding_required = True
else:
    boltz_current_run_binding_required = True

BACKUP_ROOT.mkdir(parents=True, exist_ok=True)
targets = []
for path in (
    ENTRYPOINT,
    ENTRYPOINT_TEST,
    PROJECT / dynamic_module_rel,
    PROJECT / dynamic_test_rel,
):
    rel = str(path.relative_to(PROJECT))
    existed = path.is_file()
    rec = {
        "path": rel,
        "existed": existed,
        "sha256": sha(path) if existed else None,
        "backup_path": None,
    }
    if existed:
        backup = BACKUP_ROOT / rel
        backup.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, backup)
        if sha(backup) != rec["sha256"]:
            raise SystemExit(f"BACKUP_SHA_DIFFERS:{rel}")
        rec["backup_path"] = str(backup)
    targets.append(rec)

MANIFEST.write_text(
    json.dumps(
        {
            "stage": "120F30E_R9F_C3_R8C13_R45",
            "targets": targets,
            "readonly_dependencies": [
                {"path": str(DYN), "sha256": dyn_sha},
                {"path": str(WORKPLAN), "sha256": workplan_sha},
                {"path": str(MONOMER), "sha256": monomer_sha},
                {"path": str(VALIDITY), "sha256": validity_sha},
                {"path": str(INTERFACE), "sha256": interface_sha},
                {"path": str(CONTEXT), "sha256": context_sha},
                {
                    "path": str(SCAFFOLD_ROOT),
                    "structure_count": actual_count,
                    "manifest_sha256": actual_manifest,
                },
            ],
            "current_run_boltz_binding_required": boltz_current_run_binding_required,
            "observed_boltz_resolution_in_r44_authority": boltz_resolution,
        },
        indent=2,
        sort_keys=True,
    ) + "\n",
    encoding="utf-8",
)
PY

[ "$rc" -eq 0 ] || fail "$rc" "R45_PREFLIGHT_OR_BACKUP_FAILED"

# ---------------------------------------------------------------------------
# B. Stage the dedicated runtime provenance planner.
# ---------------------------------------------------------------------------
mkdir -p \
  "$STAGE_ROOT/src/foldbindrl/runtime" \
  "$STAGE_ROOT/tests/unit/runtime" \
  "$STAGE_ROOT/scripts/run" \
  "$STAGE_ROOT/tests/unit/run"

cat >"$STAGE_ROOT/$DYNAMIC_MODULE_REL" <<'PY'
"""Nonexecuting runtime binding for the frozen terminal dynamic-artifact provenance.

R45 binds immutable/current provenance and exact producer source contracts.
It deliberately does not execute ESMFold, Boltz, monomer, interface, validity,
or the final terminal evaluator.

Current-run ESMFold and Boltz result artifacts remain explicit runtime roles.
They must be bound by a later execution-contract audit before the first real
terminal-only smoke.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence


DYNAMIC_PROVENANCE_CONTRACT = (
    "controlled-terminal-only-dynamic-artifact-provenance-authority-v2"
)
DYNAMIC_BINDING_PLAN_CONTRACT = (
    "controlled-terminal-only-dynamic-artifact-binding-plan-v1"
)


class TerminalDynamicArtifactProvenanceError(RuntimeError):
    pass


@dataclass(frozen=True)
class TerminalDynamicArtifactProvenanceBinding:
    authority_sha256: str
    workplan_sha256: str
    context_artifact: Path
    context_artifact_sha256: str
    scaffold_root: Path
    scaffold_structure_count: int
    scaffold_manifest_sha256: str
    selected_producers: Mapping[str, Mapping[str, Any]]
    producer_required_input_resolution: Mapping[str, Mapping[str, Any]]


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _validate_sha256(value: str, *, field: str) -> str:
    if not isinstance(value, str) or len(value) != 64:
        raise TerminalDynamicArtifactProvenanceError(
            f"{field} must be a SHA256 hex string"
        )
    try:
        int(value, 16)
    except ValueError as exc:
        raise TerminalDynamicArtifactProvenanceError(
            f"{field} must be a SHA256 hex string"
        ) from exc
    return value


def _scaffold_manifest(root: Path) -> tuple[int, str]:
    rows: list[list[Any]] = []
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        if path.suffix.lower() not in {".pdb", ".cif", ".mmcif", ".ent"}:
            continue
        rows.append(
            [
                str(path.relative_to(root)),
                _sha256_file(path),
                path.stat().st_size,
            ]
        )
    rows.sort()
    raw = (
        json.dumps(
            rows,
            ensure_ascii=False,
            separators=(",", ":"),
        )
        + "\n"
    ).encode("utf-8")
    return len(rows), hashlib.sha256(raw).hexdigest()


def load_terminal_dynamic_artifact_provenance_authority(
    path: Path,
    *,
    expected_sha256: str,
    project_root: Path,
) -> TerminalDynamicArtifactProvenanceBinding:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="dynamic_provenance_authority_sha256",
    )
    path = Path(path)
    project_root = Path(project_root).resolve()

    if not path.is_file():
        raise TerminalDynamicArtifactProvenanceError(
            f"dynamic provenance authority missing: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic provenance authority SHA256 mismatch"
        )

    document = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(document, Mapping):
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic provenance authority root must be a mapping"
        )
    if document.get("contract") != DYNAMIC_PROVENANCE_CONTRACT:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic provenance authority contract mismatch"
        )
    if document.get("dynamic_artifact_provenance_chain_ready") is not True:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic provenance chain is not ready"
        )
    if document.get("dynamic_artifact_producers_bound_yet") is not False:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic authority unexpectedly claims producers are bound"
        )
    if document.get("real_terminal_execution_allowed_yet") is not False:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic authority already allows real terminal execution"
        )
    if document.get("first_real_smoke_allowed_yet") is not False:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic authority already allows first real smoke"
        )

    workplan_sha = _validate_sha256(
        document.get("real_workplan_sha256"),
        field="real_workplan_sha256",
    )

    selected = document.get("selected_producers")
    resolution = document.get("producer_required_input_resolution")
    if not isinstance(selected, Mapping) or not isinstance(resolution, Mapping):
        raise TerminalDynamicArtifactProvenanceError(
            "selected producer or required-input resolution missing"
        )

    for role in (
        "monomer_gate",
        "validity_gate",
        "interface_evidence",
    ):
        record = selected.get(role)
        if not isinstance(record, Mapping):
            raise TerminalDynamicArtifactProvenanceError(
                f"selected producer missing: {role}"
            )

        rel = record.get("path")
        if not isinstance(rel, str) or not rel:
            raise TerminalDynamicArtifactProvenanceError(
                f"selected producer path invalid: {role}"
            )
        expected_source_sha = _validate_sha256(
            record.get("source_sha256"),
            field=f"{role}.source_sha256",
        )

        source = (project_root / rel).resolve()
        try:
            source.relative_to(project_root)
        except ValueError as exc:
            raise TerminalDynamicArtifactProvenanceError(
                f"selected producer escapes project root: {role}"
            ) from exc

        if not source.is_file():
            raise TerminalDynamicArtifactProvenanceError(
                f"selected producer source missing: {role}"
            )
        if _sha256_file(source) != expected_source_sha:
            raise TerminalDynamicArtifactProvenanceError(
                f"selected producer source changed: {role}"
            )

    context_record = (
        document.get("monomer_context_resolution", {})
        .get("existing_context")
    )
    if not isinstance(context_record, Mapping):
        raise TerminalDynamicArtifactProvenanceError(
            "existing current context artifact missing"
        )

    context_path = Path(context_record.get("path", "")).resolve()
    context_sha = _validate_sha256(
        context_record.get("sha256"),
        field="context_artifact_sha256",
    )
    if not context_path.is_file() or _sha256_file(context_path) != context_sha:
        raise TerminalDynamicArtifactProvenanceError(
            "current context artifact changed"
        )

    scaffold = document.get("monomer_scaffold_root")
    if not isinstance(scaffold, Mapping):
        raise TerminalDynamicArtifactProvenanceError(
            "monomer scaffold root contract missing"
        )
    scaffold_root = Path(scaffold.get("path", "")).resolve()
    scaffold_count = scaffold.get("structure_count")
    scaffold_manifest = _validate_sha256(
        scaffold.get("manifest_sha256"),
        field="scaffold_manifest_sha256",
    )
    if not isinstance(scaffold_count, int) or scaffold_count <= 0:
        raise TerminalDynamicArtifactProvenanceError(
            "invalid scaffold structure count"
        )

    actual_count, actual_manifest = _scaffold_manifest(scaffold_root)
    if actual_count != scaffold_count:
        raise TerminalDynamicArtifactProvenanceError(
            "scaffold structure count changed"
        )
    if actual_manifest != scaffold_manifest:
        raise TerminalDynamicArtifactProvenanceError(
            "scaffold manifest changed"
        )

    return TerminalDynamicArtifactProvenanceBinding(
        authority_sha256=expected_sha256,
        workplan_sha256=workplan_sha,
        context_artifact=context_path,
        context_artifact_sha256=context_sha,
        scaffold_root=scaffold_root,
        scaffold_structure_count=scaffold_count,
        scaffold_manifest_sha256=scaffold_manifest,
        selected_producers=selected,
        producer_required_input_resolution=resolution,
    )


class TerminalDynamicArtifactProvenancePlanner:
    """Build a nonexecuting exact producer-binding plan."""

    def __init__(
        self,
        *,
        project_root: Path,
        authority_path: Path,
        authority_sha256: str,
        workplan_path: Path,
        workplan_sha256: str,
    ) -> None:
        self._project_root = Path(project_root).resolve()
        self._workplan_path = Path(workplan_path).resolve()
        self._workplan_sha256 = _validate_sha256(
            workplan_sha256,
            field="workplan_sha256",
        )
        if not self._workplan_path.is_file():
            raise TerminalDynamicArtifactProvenanceError(
                f"workplan missing: {self._workplan_path}"
            )
        if _sha256_file(self._workplan_path) != self._workplan_sha256:
            raise TerminalDynamicArtifactProvenanceError(
                "workplan SHA256 mismatch"
            )

        self._binding = (
            load_terminal_dynamic_artifact_provenance_authority(
                authority_path,
                expected_sha256=authority_sha256,
                project_root=self._project_root,
            )
        )
        if self._binding.workplan_sha256 != self._workplan_sha256:
            raise TerminalDynamicArtifactProvenanceError(
                "dynamic authority and workplan SHA disagree"
            )

    @property
    def binding(self) -> TerminalDynamicArtifactProvenanceBinding:
        return self._binding

    def _required_options(self, role: str) -> list[str]:
        record = self._binding.selected_producers.get(role)
        if not isinstance(record, Mapping):
            raise TerminalDynamicArtifactProvenanceError(
                f"producer missing: {role}"
            )
        options: list[str] = []
        for arg in record.get("cli", []):
            if not isinstance(arg, Mapping) or arg.get("required") is not True:
                continue
            raw = arg.get("options")
            if not isinstance(raw, list) or not raw:
                continue
            long_options = [
                value
                for value in raw
                if isinstance(value, str) and value.startswith("--")
            ]
            option = long_options[0] if long_options else raw[0]
            if isinstance(option, str):
                options.append(option)
        return options

    def _resolution(self, role: str, option: str) -> Mapping[str, Any]:
        role_record = self._binding.producer_required_input_resolution.get(role)
        if not isinstance(role_record, Mapping):
            raise TerminalDynamicArtifactProvenanceError(
                f"required-input resolution missing: {role}"
            )
        for item in role_record.get("required_inputs", []):
            if isinstance(item, Mapping) and item.get("option") == option:
                return item
        raise TerminalDynamicArtifactProvenanceError(
            f"required option lacks authority resolution: {role}:{option}"
        )

    def build_nonexecuting_plan(
        self,
        *,
        expected_candidate_count: int,
    ) -> dict[str, Any]:
        if expected_candidate_count <= 0:
            raise TerminalDynamicArtifactProvenanceError(
                "expected_candidate_count must be positive"
            )

        producer_plans: dict[str, Any] = {}

        for role in (
            "monomer_gate",
            "interface_evidence",
            "validity_gate",
        ):
            selected = self._binding.selected_producers[role]
            required_options = self._required_options(role)
            bindings = []

            for option in required_options:
                authority_resolution = dict(
                    self._resolution(role, option)
                )
                binding_kind = authority_resolution.get("resolution")
                value: str | None = None
                concrete = False

                if option == "--project-root":
                    binding_kind = "PROJECT_ROOT"
                    value = str(self._project_root)
                    concrete = True
                elif role == "monomer_gate" and option == "--terminal-workplan":
                    binding_kind = "CURRENT_TERMINAL_WORKPLAN"
                    value = str(self._workplan_path)
                    concrete = True
                elif role == "monomer_gate" and option == "--context-artifact":
                    binding_kind = "EXISTING_CURRENT_CONTEXT_ARTIFACT"
                    value = str(self._binding.context_artifact)
                    concrete = True
                elif role == "monomer_gate" and option == "--scaffold-root":
                    binding_kind = "CURRENT_SCAFFOLD_ROOT"
                    value = str(self._binding.scaffold_root)
                    concrete = True
                elif role == "monomer_gate" and option == "--esmfold-run-artifact":
                    binding_kind = "CURRENT_RUN_ESMFOLD_COMPATIBILITY_ARTIFACT"
                    value = None
                    concrete = False
                elif role == "interface_evidence" and option == "--boltz-run-artifact":
                    binding_kind = "CURRENT_RUN_BOLTZ_ARTIFACT"
                    value = None
                    concrete = False
                elif role == "validity_gate" and option == "--interface-evidence-artifact":
                    binding_kind = "UPSTREAM_PRODUCER_OUTPUT:interface_evidence"
                    value = None
                    concrete = False
                elif role == "validity_gate" and option == "--expected-candidate-count":
                    binding_kind = "EXPECTED_CANDIDATE_COUNT"
                    value = str(expected_candidate_count)
                    concrete = True

                bindings.append(
                    {
                        "option": option,
                        "binding_kind": binding_kind,
                        "value": value,
                        "concrete_now": concrete,
                        "authority_resolution": authority_resolution,
                    }
                )

            producer_plans[role] = {
                "source": selected["path"],
                "source_sha256": selected["source_sha256"],
                "required_options": required_options,
                "required_bindings": bindings,
                "execution_allowed": False,
            }

        return {
            "contract": DYNAMIC_BINDING_PLAN_CONTRACT,
            "status": "PASS",
            "mode": "NONEXECUTING_DYNAMIC_PROVENANCE_BINDING",
            "authority_sha256": self._binding.authority_sha256,
            "workplan_path": str(self._workplan_path),
            "workplan_sha256": self._workplan_sha256,
            "expected_candidate_count": expected_candidate_count,
            "context_artifact": str(self._binding.context_artifact),
            "context_artifact_sha256":
                self._binding.context_artifact_sha256,
            "scaffold_root": str(self._binding.scaffold_root),
            "scaffold_structure_count":
                self._binding.scaffold_structure_count,
            "scaffold_manifest_sha256":
                self._binding.scaffold_manifest_sha256,
            "producer_plans": producer_plans,
            "selected_producer_contracts_bound": True,
            "immutable_context_bound": True,
            "immutable_scaffold_root_bound": True,
            "current_run_esmfold_artifact_bound": False,
            "current_run_boltz_artifact_bound": False,
            "producer_runtime_outputs_bound": False,
            "dynamic_artifact_provenance_bound": True,
            "dynamic_artifact_producers_executed": False,
            "real_terminal_execution_allowed": False,
            "first_real_smoke_allowed": False,
        }
PY

cat >"$STAGE_ROOT/$DYNAMIC_TEST_REL" <<'PY'
from __future__ import annotations

import hashlib
import json
from pathlib import Path

import pytest

from foldbindrl.runtime.terminal_dynamic_artifact_provenance import (
    DYNAMIC_BINDING_PLAN_CONTRACT,
    TerminalDynamicArtifactProvenanceError,
    TerminalDynamicArtifactProvenancePlanner,
)


def _sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _write_json(path: Path, payload: dict) -> str:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(payload, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    return _sha(path)


def _scaffold_manifest(root: Path):
    rows = []
    for path in root.rglob("*"):
        if path.is_file() and path.suffix.lower() in {".pdb", ".cif", ".mmcif", ".ent"}:
            rows.append([str(path.relative_to(root)), _sha(path), path.stat().st_size])
    rows.sort()
    raw = (json.dumps(rows, separators=(",", ":")) + "\n").encode()
    return len(rows), hashlib.sha256(raw).hexdigest()


def _fixture(tmp_path):
    project = tmp_path / "project"
    project.mkdir()

    sources = {
        "monomer_gate": "scripts/data/evaluate_production_monomer_gate.py",
        "validity_gate": "scripts/data/cache_mcts_portfolio_complex_validity_gate.py",
        "interface_evidence": "scripts/data/cache_boltz2_complex_interface_evidence.py",
    }
    selected = {}

    cli = {
        "monomer_gate": [
            "--project-root",
            "--terminal-workplan",
            "--esmfold-run-artifact",
            "--context-artifact",
            "--scaffold-root",
            "--mkdssp",
        ],
        "interface_evidence": [
            "--project-root",
            "--boltz-run-artifact",
            "--target-manifest",
            "--target-patch",
        ],
        "validity_gate": [
            "--project-root",
            "--interface-evidence-artifact",
            "--expected-candidate-count",
        ],
    }

    for role, rel in sources.items():
        path = project / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"# {role}\n", encoding="utf-8")
        selected[role] = {
            "path": rel,
            "source_sha256": _sha(path),
            "cli": [
                {
                    "options": [option],
                    "required": True,
                }
                for option in cli[role]
            ],
        }

    context = project / "cache/context.json"
    context_sha = _write_json(context, {"context": "fixture"})

    scaffold = project / "resources/scaffold_library/raw/cao_2021/scaffolds"
    scaffold.mkdir(parents=True)
    (scaffold / "s1.pdb").write_text("ATOM\n", encoding="utf-8")
    scaffold_count, scaffold_sha = _scaffold_manifest(scaffold)

    workplan = project / "cache/workplan.json"
    workplan_sha = _write_json(
        workplan,
        {"candidates": [{"terminal_key": "t1"}]},
    )

    resolution = {
        "monomer_gate": {
            "required_inputs": [
                {"option": option, "resolution": "FIXTURE"}
                for option in cli["monomer_gate"]
            ],
            "unresolved_required": [],
        },
        "interface_evidence": {
            "required_inputs": [
                {"option": option, "resolution": "FIXTURE"}
                for option in cli["interface_evidence"]
            ],
            "unresolved_required": [],
        },
        "validity_gate": {
            "required_inputs": [
                {"option": option, "resolution": "FIXTURE"}
                for option in cli["validity_gate"]
            ],
            "unresolved_required": [],
        },
    }

    authority = project / "cache/dynamic_authority.json"
    authority_sha = _write_json(
        authority,
        {
            "contract":
                "controlled-terminal-only-dynamic-artifact-provenance-authority-v2",
            "dynamic_artifact_provenance_chain_ready": True,
            "dynamic_artifact_producers_bound_yet": False,
            "real_terminal_execution_allowed_yet": False,
            "first_real_smoke_allowed_yet": False,
            "real_workplan_sha256": workplan_sha,
            "selected_producers": selected,
            "monomer_context_resolution": {
                "existing_context": {
                    "path": str(context),
                    "sha256": context_sha,
                }
            },
            "monomer_scaffold_root": {
                "path": str(scaffold),
                "structure_count": scaffold_count,
                "manifest_sha256": scaffold_sha,
            },
            "producer_required_input_resolution": resolution,
        },
    )

    return project, authority, authority_sha, workplan, workplan_sha


def test_nonexecuting_plan_binds_immutable_provenance_and_runtime_roles(
    tmp_path,
):
    project, authority, authority_sha, workplan, workplan_sha = _fixture(tmp_path)

    planner = TerminalDynamicArtifactProvenancePlanner(
        project_root=project,
        authority_path=authority,
        authority_sha256=authority_sha,
        workplan_path=workplan,
        workplan_sha256=workplan_sha,
    )
    plan = planner.build_nonexecuting_plan(expected_candidate_count=41)

    assert plan["contract"] == DYNAMIC_BINDING_PLAN_CONTRACT
    assert plan["status"] == "PASS"
    assert plan["selected_producer_contracts_bound"] is True
    assert plan["immutable_context_bound"] is True
    assert plan["immutable_scaffold_root_bound"] is True
    assert plan["current_run_esmfold_artifact_bound"] is False
    assert plan["current_run_boltz_artifact_bound"] is False
    assert plan["dynamic_artifact_producers_executed"] is False
    assert plan["real_terminal_execution_allowed"] is False

    monomer = plan["producer_plans"]["monomer_gate"]["required_bindings"]
    esmfold = next(x for x in monomer if x["option"] == "--esmfold-run-artifact")
    assert esmfold["binding_kind"] == "CURRENT_RUN_ESMFOLD_COMPATIBILITY_ARTIFACT"
    assert esmfold["concrete_now"] is False

    interface = plan["producer_plans"]["interface_evidence"]["required_bindings"]
    boltz = next(x for x in interface if x["option"] == "--boltz-run-artifact")
    assert boltz["binding_kind"] == "CURRENT_RUN_BOLTZ_ARTIFACT"
    assert boltz["concrete_now"] is False


def test_loader_rejects_changed_context(tmp_path):
    project, authority, authority_sha, workplan, workplan_sha = _fixture(tmp_path)
    payload = json.loads(authority.read_text())
    context = Path(payload["monomer_context_resolution"]["existing_context"]["path"])
    context.write_text("changed\n", encoding="utf-8")

    with pytest.raises(TerminalDynamicArtifactProvenanceError):
        TerminalDynamicArtifactProvenancePlanner(
            project_root=project,
            authority_path=authority,
            authority_sha256=authority_sha,
            workplan_path=workplan,
            workplan_sha256=workplan_sha,
        )


def test_loader_rejects_changed_scaffold_manifest(tmp_path):
    project, authority, authority_sha, workplan, workplan_sha = _fixture(tmp_path)
    payload = json.loads(authority.read_text())
    scaffold = Path(payload["monomer_scaffold_root"]["path"])
    (scaffold / "s2.pdb").write_text("ATOM2\n", encoding="utf-8")

    with pytest.raises(TerminalDynamicArtifactProvenanceError):
        TerminalDynamicArtifactProvenancePlanner(
            project_root=project,
            authority_path=authority,
            authority_sha256=authority_sha,
            workplan_path=workplan,
            workplan_sha256=workplan_sha,
        )


def test_source_has_no_execution_surface():
    import foldbindrl.runtime.terminal_dynamic_artifact_provenance as mod

    text = Path(mod.__file__).read_text(encoding="utf-8")
    for token in (
        "subprocess.",
        "run_production_learning_cycle",
        "optimizer.step",
        ".backward(",
        "model_registry",
        "native_terminal_backup",
        "pkill",
        "killall",
    ):
        assert token not in text
PY

# Stage entrypoint/test from exact current sources.
cp "$ENTRYPOINT" "$STAGE_ROOT/$ENTRYPOINT_REL"
cp "$ENTRYPOINT_TEST" "$STAGE_ROOT/$ENTRYPOINT_TEST_REL"

STAGED_ENTRYPOINT="$STAGE_ROOT/$ENTRYPOINT_REL" \
"$PYTHON" - <<'PY'
import os
from pathlib import Path

path = Path(os.environ["STAGED_ENTRYPOINT"])
text = path.read_text(encoding="utf-8")

if "build_dynamic_artifact_provenance_planner" in text:
    raise SystemExit("R45_ENTRYPOINT_FACTORY_ALREADY_PRESENT")

needle = "\ndef _build_parser() -> argparse.ArgumentParser:\n"
if needle not in text:
    raise SystemExit("R45_ENTRYPOINT_PATCH_ANCHOR_MISSING")

addition = (
    "\n"
    "def build_dynamic_artifact_provenance_planner(\n"
    "    *,\n"
    "    project: Path,\n"
    "    authority_path: Path,\n"
    "    authority_sha256: str,\n"
    "    workplan_path: Path,\n"
    "    workplan_sha256: str,\n"
    "):\n"
    "    # Bind R44_R5 immutable/current provenance without executing producers.\n"
    "    from foldbindrl.runtime.terminal_dynamic_artifact_provenance import (\n"
    "        TerminalDynamicArtifactProvenancePlanner,\n"
    "    )\n"
    "\n"
    "    return TerminalDynamicArtifactProvenancePlanner(\n"
    "        project_root=project,\n"
    "        authority_path=authority_path,\n"
    "        authority_sha256=authority_sha256,\n"
    "        workplan_path=workplan_path,\n"
    "        workplan_sha256=workplan_sha256,\n"
    "    )\n"
)

text = text.replace(needle, addition + needle, 1)
path.write_text(text, encoding="utf-8")
PY

cat >>"$STAGE_ROOT/$ENTRYPOINT_TEST_REL" <<'PY'


def test_r45_entrypoint_exposes_dynamic_provenance_factory_but_main_does_not_call_it():
    import ast
    from pathlib import Path
    from scripts.run import run_controlled_terminal_only_evaluation as mod

    text = Path(mod.__file__).read_text(encoding="utf-8")
    tree = ast.parse(text)

    factory = next(
        node
        for node in tree.body
        if isinstance(node, ast.FunctionDef)
        and node.name == "build_dynamic_artifact_provenance_planner"
    )
    factory_text = ast.get_source_segment(text, factory) or ""
    assert "TerminalDynamicArtifactProvenancePlanner" in factory_text

    main = next(
        node
        for node in tree.body
        if isinstance(node, ast.FunctionDef)
        and node.name == "main"
    )
    main_text = ast.get_source_segment(text, main) or ""
    assert "build_dynamic_artifact_provenance_planner(" not in main_text
    assert "subprocess." not in main_text
PY

chmod 640 \
  "$STAGE_ROOT/$DYNAMIC_MODULE_REL" \
  "$STAGE_ROOT/$DYNAMIC_TEST_REL" \
  "$STAGE_ROOT/$ENTRYPOINT_TEST_REL"
chmod 750 "$STAGE_ROOT/$ENTRYPOINT_REL"

for staged in \
  "$STAGE_ROOT/$DYNAMIC_MODULE_REL" \
  "$STAGE_ROOT/$DYNAMIC_TEST_REL" \
  "$STAGE_ROOT/$ENTRYPOINT_REL" \
  "$STAGE_ROOT/$ENTRYPOINT_TEST_REL"
do
  "$PYTHON" -m py_compile "$staged" >>"$LOG" 2>&1 \
    || fail 121 "STAGED_PYTHON_COMPILE_FAILED:$staged"
done

rollback() {
  PROJECT="$PROJECT" "$PYTHON" - \
    "$PROJECT" "$BACKUP_MANIFEST" >>"$LOG" 2>&1 <<'PY'
import json
import shutil
import sys
from pathlib import Path

_, project_s, manifest_s = sys.argv
project = Path(project_s)
manifest = json.loads(Path(manifest_s).read_text(encoding="utf-8"))

for rec in manifest["targets"]:
    target = project / rec["path"]
    if rec["existed"]:
        backup = Path(rec["backup_path"])
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(backup, target)
    else:
        target.unlink(missing_ok=True)
PY
}

install_one() {
  local rel="$1"
  local src="$STAGE_ROOT/$rel"
  local out="$PROJECT/$rel"
  mkdir -p "$(dirname "$out")"
  local tmp="${out}.r45tmp.$$"
  cp "$src" "$tmp" || return 1
  mv -f "$tmp" "$out" || return 1
}

for rel in \
  "$DYNAMIC_MODULE_REL" \
  "$DYNAMIC_TEST_REL" \
  "$ENTRYPOINT_REL" \
  "$ENTRYPOINT_TEST_REL"
do
  if ! install_one "$rel"; then
    rollback
    fail 122 "SOURCE_INSTALL_FAILED_ROLLED_BACK:$rel"
  fi
done

chmod 640 "$DYNAMIC_MODULE" "$DYNAMIC_TEST" "$ENTRYPOINT_TEST"
chmod 750 "$ENTRYPOINT"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" -m pytest -q \
  "$DYNAMIC_TEST" \
  "$ENTRYPOINT_TEST" >>"$LOG" 2>&1 || rc=$?

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R45_TESTS_FAILED_ROLLED_BACK"
fi

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$DYNAMIC_AUTH" "$DYNAMIC_AUTH_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" "$PROBE_REPORT" >>"$LOG" 2>&1 <<'PY' || rc=$?
from pathlib import Path
import json
import sys

from foldbindrl.runtime.terminal_dynamic_artifact_provenance import (
    TerminalDynamicArtifactProvenancePlanner,
)

_, project_s, auth_s, auth_sha, workplan_s, workplan_sha, report_s = sys.argv

planner = TerminalDynamicArtifactProvenancePlanner(
    project_root=Path(project_s),
    authority_path=Path(auth_s),
    authority_sha256=auth_sha,
    workplan_path=Path(workplan_s),
    workplan_sha256=workplan_sha,
)
plan = planner.build_nonexecuting_plan(expected_candidate_count=41)

checks = {
    "selected_producer_contracts_bound": True,
    "immutable_context_bound": True,
    "immutable_scaffold_root_bound": True,
    "current_run_esmfold_artifact_bound": False,
    "current_run_boltz_artifact_bound": False,
    "producer_runtime_outputs_bound": False,
    "dynamic_artifact_producers_executed": False,
    "real_terminal_execution_allowed": False,
    "first_real_smoke_allowed": False,
}
for key, expected in checks.items():
    if plan.get(key) != expected:
        raise SystemExit(f"R45_PROBE_FIELD_DIFFERS:{key}:{plan.get(key)!r}")

Path(report_s).write_text(
    json.dumps(plan, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R45_NONEXECUTING_PROBE_FAILED_ROLLED_BACK"
fi

rc=0
"$PYTHON" - \
  "$PROJECT" "$DYNAMIC_AUTH" "$DYNAMIC_AUTH_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$POST_ADAPTER" "$POST_ADAPTER_SHA" \
  "$MONOMER" "$MONOMER_SHA" "$VALIDITY" "$VALIDITY_SHA" "$INTERFACE" "$INTERFACE_SHA" \
  "$CONTEXT" "$CONTEXT_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_TEST" "$DYNAMIC_MODULE" "$DYNAMIC_TEST" \
  "$BACKUP_MANIFEST" "$PROBE_REPORT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations
import ast
import hashlib
import json
import sys
from pathlib import Path

(
    _,
    project_s, auth_s, auth_sha,
    workplan_s, workplan_sha,
    post_s, post_sha,
    monomer_s, monomer_sha, validity_s, validity_sha, interface_s, interface_sha,
    context_s, context_sha,
    entrypoint_s, entrypoint_test_s, module_s, test_s,
    manifest_s, probe_s, report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
AUTH = Path(auth_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
POST = Path(post_s).resolve()
MONOMER = Path(monomer_s).resolve()
VALIDITY = Path(validity_s).resolve()
INTERFACE = Path(interface_s).resolve()
CONTEXT = Path(context_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
ENTRYPOINT_TEST = Path(entrypoint_test_s).resolve()
MODULE = Path(module_s).resolve()
TEST = Path(test_s).resolve()
MANIFEST = Path(manifest_s).resolve()
PROBE = Path(probe_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()

def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

for path, expected, label in (
    (AUTH, auth_sha, "DYNAMIC_AUTH"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (POST, post_sha, "POST_ADAPTER"),
    (MONOMER, monomer_sha, "MONOMER"),
    (VALIDITY, validity_sha, "VALIDITY"),
    (INTERFACE, interface_sha, "INTERFACE"),
    (CONTEXT, context_sha, "CONTEXT"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_CHANGED")

probe = json.loads(PROBE.read_text(encoding="utf-8"))
manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))

for key, expected in (
    ("status", "PASS"),
    ("expected_candidate_count", 41),
    ("selected_producer_contracts_bound", True),
    ("immutable_context_bound", True),
    ("immutable_scaffold_root_bound", True),
    ("current_run_esmfold_artifact_bound", False),
    ("current_run_boltz_artifact_bound", False),
    ("producer_runtime_outputs_bound", False),
    ("dynamic_artifact_provenance_bound", True),
    ("dynamic_artifact_producers_executed", False),
    ("real_terminal_execution_allowed", False),
    ("first_real_smoke_allowed", False),
):
    if probe.get(key) != expected:
        raise SystemExit(f"R45_PROBE_FIELD_DIFFERS:{key}:{probe.get(key)!r}")

module_text = MODULE.read_text(encoding="utf-8")
entry_text = ENTRYPOINT.read_text(encoding="utf-8")

for forbidden in (
    "subprocess.",
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "model_registry",
    "native_terminal_backup",
    "pkill",
    "killall",
):
    if forbidden in module_text:
        raise SystemExit(f"R45_MODULE_FORBIDDEN_TOKEN:{forbidden}")

tree = ast.parse(entry_text)
main = next(
    node
    for node in tree.body
    if isinstance(node, ast.FunctionDef) and node.name == "main"
)
main_text = ast.get_source_segment(entry_text, main) or ""
if "build_dynamic_artifact_provenance_planner(" in main_text:
    raise SystemExit("R45_ENTRYPOINT_MAIN_BINDS_DYNAMIC_PLANNER")

entry_sha = sha(ENTRYPOINT)
entry_test_sha = sha(ENTRYPOINT_TEST)
module_sha = sha(MODULE)
test_sha = sha(TEST)
manifest_sha = sha(MANIFEST)
probe_sha = sha(PROBE)

pre_entry_sha = next(
    rec["sha256"]
    for rec in manifest["targets"]
    if rec["path"] == str(ENTRYPOINT.relative_to(PROJECT))
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R45",
    "status": "PASS",
    "classification": (
        "R44_R5_DYNAMIC_PROVENANCE_AUTHORITY_BOUND_IN_DEDICATED_RUNTIME_"
        "PLANNER_SELECTED_MONOMER_INTERFACE_VALIDITY_SOURCE_CONTRACTS_"
        "CURRENT_CONTEXT_AND_FULL_COVERAGE_SCAFFOLD_ROOT_BOUND_"
        "NONEXECUTING_TESTS_AND_REAL_41_RECORD_PLAN_PROBE_PASS_CURRENT_RUN_"
        "ESMFOLD_AND_BOLTZ_ARTIFACTS_AND_PRODUCER_OUTPUT_CONTRACTS_REMAIN_"
        "EXPLICITLY_UNBOUND_REAL_EXECUTION_DISABLED"
    ),
    "dynamic_provenance_authority_sha256": auth_sha,
    "real_workplan_sha256": workplan_sha,
    "dynamic_module": str(MODULE.relative_to(PROJECT)),
    "dynamic_module_sha256": module_sha,
    "dynamic_test": str(TEST.relative_to(PROJECT)),
    "dynamic_test_sha256": test_sha,
    "entrypoint": str(ENTRYPOINT.relative_to(PROJECT)),
    "entrypoint_pre_sha256": pre_entry_sha,
    "entrypoint_post_sha256": entry_sha,
    "entrypoint_test_post_sha256": entry_test_sha,
    "backup_manifest": str(MANIFEST),
    "backup_manifest_sha256": manifest_sha,
    "nonexecuting_probe_report": str(PROBE),
    "nonexecuting_probe_report_sha256": probe_sha,
    "selected_producer_contracts_bound": True,
    "immutable_context_bound": True,
    "immutable_scaffold_root_bound": True,
    "dynamic_artifact_provenance_bound": True,
    "current_run_esmfold_artifact_bound": False,
    "current_run_boltz_artifact_bound": False,
    "producer_runtime_outputs_bound": False,
    "dynamic_artifact_producers_executed": False,
    "real_terminal_execution_allowed": False,
    "first_real_smoke_allowed": False,
    "source_modified": True,
    "cache_modified": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
    "boltz_model_loaded": False,
    "boltz_inference_executed": False,
    "terminal_evaluation_started": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "terminal_reward_thresholds_modified": False,
    "promotion_thresholds_modified": False,
    "next": (
        "120F30E_R9F_C3_R8C13_R46_AUDIT_CURRENT_RUN_ESMFOLD_COMPATIBILITY_"
        "ARTIFACT_BOLTZ_RUN_ARTIFACT_AND_EXACT_DYNAMIC_PRODUCER_OUTPUT_"
        "CONTRACTS_BEFORE_FIRST_REAL_TERMINAL_SMOKE"
    ),
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={result['classification']}",
        f"DYNAMIC_PROVENANCE_AUTHORITY_SHA256={auth_sha}",
        f"REAL_WORKPLAN_SHA256={workplan_sha}",
        f"DYNAMIC_MODULE={result['dynamic_module']}",
        f"DYNAMIC_MODULE_SHA256={module_sha}",
        f"DYNAMIC_TEST={result['dynamic_test']}",
        f"DYNAMIC_TEST_SHA256={test_sha}",
        f"ENTRYPOINT={result['entrypoint']}",
        f"ENTRYPOINT_PRE_SHA256={pre_entry_sha}",
        f"ENTRYPOINT_POST_SHA256={entry_sha}",
        f"ENTRYPOINT_TEST_POST_SHA256={entry_test_sha}",
        f"BACKUP_MANIFEST={MANIFEST}",
        f"BACKUP_MANIFEST_SHA256={manifest_sha}",
        f"NONEXECUTING_PROBE_REPORT={PROBE}",
        f"NONEXECUTING_PROBE_REPORT_SHA256={probe_sha}",
        "SELECTED_PRODUCER_CONTRACTS_BOUND=true",
        "IMMUTABLE_CONTEXT_BOUND=true",
        "IMMUTABLE_SCAFFOLD_ROOT_BOUND=true",
        "DYNAMIC_ARTIFACT_PROVENANCE_BOUND=true",
        "CURRENT_RUN_ESMFOLD_ARTIFACT_BOUND=false",
        "CURRENT_RUN_BOLTZ_ARTIFACT_BOUND=false",
        "PRODUCER_RUNTIME_OUTPUTS_BOUND=false",
        "DYNAMIC_ARTIFACT_PRODUCERS_EXECUTED=false",
        "REAL_TERMINAL_EXECUTION_ALLOWED=false",
        "FIRST_REAL_SMOKE_ALLOWED=false",
        "SOURCE_MODIFIED=true",
        "CACHE_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
        "BOLTZ_MODEL_LOADED=false",
        "BOLTZ_INFERENCE_EXECUTED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "MCTS_USED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "TERMINAL_REWARD_THRESHOLDS_MODIFIED=false",
        "PROMOTION_THRESHOLDS_MODIFIED=false",
        f"NEXT={result['next']}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R45_POSTINSTALL_VALIDATION_FAILED_ROLLED_BACK"
fi

grep -E \
'^(CLASSIFICATION|DYNAMIC_PROVENANCE_AUTHORITY_SHA256|REAL_WORKPLAN_SHA256|DYNAMIC_MODULE|DYNAMIC_MODULE_SHA256|DYNAMIC_TEST|DYNAMIC_TEST_SHA256|ENTRYPOINT|ENTRYPOINT_PRE_SHA256|ENTRYPOINT_POST_SHA256|ENTRYPOINT_TEST_POST_SHA256|BACKUP_MANIFEST|BACKUP_MANIFEST_SHA256|NONEXECUTING_PROBE_REPORT|NONEXECUTING_PROBE_REPORT_SHA256|SELECTED_PRODUCER_CONTRACTS_BOUND|IMMUTABLE_CONTEXT_BOUND|IMMUTABLE_SCAFFOLD_ROOT_BOUND|DYNAMIC_ARTIFACT_PROVENANCE_BOUND|CURRENT_RUN_ESMFOLD_ARTIFACT_BOUND|CURRENT_RUN_BOLTZ_ARTIFACT_BOUND|PRODUCER_RUNTIME_OUTPUTS_BOUND|DYNAMIC_ARTIFACT_PRODUCERS_EXECUTED|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|SOURCE_MODIFIED|CACHE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "PROBE_REPORT=${PROBE_REPORT}"
echo "LOG=${LOG}"
