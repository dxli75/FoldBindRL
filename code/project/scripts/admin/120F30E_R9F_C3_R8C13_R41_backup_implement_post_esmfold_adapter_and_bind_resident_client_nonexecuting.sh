#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R41"
TMP_ROOT="/tmp/a_x"

R40R1_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R40_R1_runtime_binding_repair.json"
R40R1_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R40_R1_repair_false_downstream_binding_detector_and_audit_exact_safe_post_esmfold_primitives.sh"
R40R1_SCRIPT_SHA="fdcc0c37586b3297d62b6fb2a3b8590dc5c7887d6e0927545d6cb3d1b19b828a"

RUNTIME_BINDING_AUTHORITY_SHA="9c2970f078266cf4fce38cb1353b36dc01cb29ea98122b131c856d4074c44ab4"
RUNTIME_BINDING_AUTHORITY="$PROJECT/cache/controlled_terminal_only_runtime_binding_authorities/${RUNTIME_BINDING_AUTHORITY_SHA}.json"

ENTRYPOINT_AUTHORITY_SHA="ac2bba2e60ec0e61370e51f78ebf3c2ff4e69fdf3f99cbebd129bd95ecbf7b5f"
ENTRYPOINT_AUTHORITY="$PROJECT/cache/controlled_terminal_only_entrypoint_contract_authorities/${ENTRYPOINT_AUTHORITY_SHA}.json"

CORRECTED_BINDING_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_BINDING_SHA}.json"

ESMFOLD_AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTHORITY_SHA}.json"

REAL_WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
REAL_WORKPLAN="$PROJECT/cache/terminal_workplans/${REAL_WORKPLAN_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

BRIDGE_REL="src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE="$PROJECT/$BRIDGE_REL"
BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"
BRIDGE_TEST_REL="tests/unit/runtime/test_terminal_esmfold_resident_bridge.py"
BRIDGE_TEST="$PROJECT/$BRIDGE_TEST_REL"
BRIDGE_TEST_SHA="9b954f55daa04583d8884c0327f343431c476c8b1775e8b3f3d6390651c38a43"

ADAPTER_REL="src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER="$PROJECT/$ADAPTER_REL"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"

CLIENT_REL="src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT="$PROJECT/$CLIENT_REL"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"

WORKER_REL="scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER="$PROJECT/$WORKER_REL"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"

ENTRYPOINT_REL="scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRYPOINT="$PROJECT/$ENTRYPOINT_REL"
ENTRYPOINT_PRE_SHA="80df6ebac758504642c90b6e8e3437b0672c09030b6be6a5b4891e9329cd146d"

ENTRYPOINT_TEST_REL="tests/unit/run/test_controlled_terminal_only_evaluation.py"
ENTRYPOINT_TEST="$PROJECT/$ENTRYPOINT_TEST_REL"
ENTRYPOINT_TEST_PRE_SHA="3520bcfbda62635ba78741706c9e2d5cddd4690e0ce05edc720692786e3360d1"

POST_ADAPTER_REL="src/foldbindrl/runtime/terminal_post_esmfold_downstream_adapter.py"
POST_ADAPTER="$PROJECT/$POST_ADAPTER_REL"
POST_ADAPTER_TEST_REL="tests/unit/runtime/test_terminal_post_esmfold_downstream_adapter.py"
POST_ADAPTER_TEST="$PROJECT/$POST_ADAPTER_TEST_REL"

PRIMARY_DOWNSTREAM_REL="scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
PRIMARY_DOWNSTREAM="$PROJECT/$PRIMARY_DOWNSTREAM_REL"
PRIMARY_DOWNSTREAM_SHA="8ec703d5197fcfe3ea270d8d3dd7be9f6567c616cea7ddf204fa00630377b2fc"

PRODUCTION_RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py"
PRODUCTION_RUNNER_SHA="d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f"

BACKUP_ROOT="${TMP_ROOT}/${STAGE}_source_backup"
BACKUP_MANIFEST="$BACKUP_ROOT/manifest.json"
STAGE_ROOT="${TMP_ROOT}/${STAGE}_staging"

PROBE_ROOT="${TMP_ROOT}/${STAGE}_nonexecuting_real_workplan_probe"
PROBE_REPORT="${TMP_ROOT}/${STAGE}_nonexecuting_real_workplan_probe.json"

REPORT="${TMP_ROOT}/${STAGE}_binding_install.json"
DETAILS="${TMP_ROOT}/${STAGE}_binding_install.txt"
LOG="${TMP_ROOT}/${STAGE}_binding_install.log"

rm -rf "$STAGE_ROOT" "$PROBE_ROOT"
mkdir -p "$STAGE_ROOT" "$PROBE_ROOT" "$TMP_ROOT"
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
  "$R40R1_REPORT" "$R40R1_SCRIPT" \
  "$RUNTIME_BINDING_AUTHORITY" "$ENTRYPOINT_AUTHORITY" \
  "$CORRECTED_BINDING" "$ESMFOLD_AUTHORITY" "$REAL_WORKPLAN" \
  "$PREEXEC" "$MINCFG" \
  "$BRIDGE" "$BRIDGE_TEST" "$ADAPTER" "$CLIENT" "$WORKER" \
  "$ENTRYPOINT" "$ENTRYPOINT_TEST" \
  "$PRIMARY_DOWNSTREAM" "$PRODUCTION_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R40R1_SCRIPT" | grep -q "^${R40R1_SCRIPT_SHA}  " \
  || fail 120 "R40_R1_SCRIPT_SHA_DIFFERS"
sha256sum "$RUNTIME_BINDING_AUTHORITY" | grep -q "^${RUNTIME_BINDING_AUTHORITY_SHA}  " \
  || fail 120 "RUNTIME_BINDING_AUTHORITY_SHA_DIFFERS"
sha256sum "$ENTRYPOINT_AUTHORITY" | grep -q "^${ENTRYPOINT_AUTHORITY_SHA}  " \
  || fail 120 "ENTRYPOINT_AUTHORITY_SHA_DIFFERS"
sha256sum "$CORRECTED_BINDING" | grep -q "^${CORRECTED_BINDING_SHA}  " \
  || fail 120 "CORRECTED_BINDING_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTHORITY" | grep -q "^${ESMFOLD_AUTHORITY_SHA}  " \
  || fail 120 "ESMFOLD_AUTHORITY_SHA_DIFFERS"
sha256sum "$REAL_WORKPLAN" | grep -q "^${REAL_WORKPLAN_SHA}  " \
  || fail 120 "REAL_WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " \
  || fail 120 "PREEXEC_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " \
  || fail 120 "MINCFG_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " \
  || fail 120 "BRIDGE_SHA_DIFFERS"
sha256sum "$BRIDGE_TEST" | grep -q "^${BRIDGE_TEST_SHA}  " \
  || fail 120 "BRIDGE_TEST_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "ADAPTER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"
sha256sum "$ENTRYPOINT" | grep -q "^${ENTRYPOINT_PRE_SHA}  " \
  || fail 120 "ENTRYPOINT_PRE_SHA_DIFFERS"
sha256sum "$ENTRYPOINT_TEST" | grep -q "^${ENTRYPOINT_TEST_PRE_SHA}  " \
  || fail 120 "ENTRYPOINT_TEST_PRE_SHA_DIFFERS"
sha256sum "$PRIMARY_DOWNSTREAM" | grep -q "^${PRIMARY_DOWNSTREAM_SHA}  " \
  || fail 120 "PRIMARY_DOWNSTREAM_SHA_DIFFERS"
sha256sum "$PRODUCTION_RUNNER" | grep -q "^${PRODUCTION_RUNNER_SHA}  " \
  || fail 120 "PRODUCTION_RUNNER_SHA_DIFFERS"

# ---------------------------------------------------------------------------
# Phase A. Exact authority/source preflight + byte-identical backup.
# ---------------------------------------------------------------------------
rc=0
PROJECT="$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R40R1_REPORT" \
  "$RUNTIME_BINDING_AUTHORITY" "$RUNTIME_BINDING_AUTHORITY_SHA" \
  "$ENTRYPOINT_AUTHORITY" "$ENTRYPOINT_AUTHORITY_SHA" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_PRE_SHA" "$ENTRYPOINT_TEST" "$ENTRYPOINT_TEST_PRE_SHA" \
  "$PRIMARY_DOWNSTREAM" "$PRIMARY_DOWNSTREAM_SHA" \
  "$PRODUCTION_RUNNER" "$PRODUCTION_RUNNER_SHA" \
  "$POST_ADAPTER_REL" "$POST_ADAPTER_TEST_REL" \
  "$BACKUP_ROOT" "$BACKUP_MANIFEST" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import shutil
import sys
from pathlib import Path

(
    _,
    project_s, r40r1_s,
    runtime_auth_s, runtime_auth_sha,
    entry_auth_s, entry_auth_sha,
    corrected_s, corrected_sha,
    esmfold_auth_s, esmfold_auth_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    entrypoint_s, entrypoint_sha, entrypoint_test_s, entrypoint_test_sha,
    primary_s, primary_sha,
    production_runner_s, production_runner_sha,
    post_adapter_rel, post_adapter_test_rel,
    backup_root_s, manifest_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R40R1 = Path(r40r1_s).resolve()
RUNTIME_AUTH = Path(runtime_auth_s).resolve()
ENTRY_AUTH = Path(entry_auth_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD_AUTH = Path(esmfold_auth_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
ENTRYPOINT_TEST = Path(entrypoint_test_s).resolve()
PRIMARY = Path(primary_s).resolve()
PRODUCTION_RUNNER = Path(production_runner_s).resolve()
BACKUP_ROOT = Path(backup_root_s).resolve()
MANIFEST = Path(manifest_s).resolve()

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise SystemExit(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

r40 = load(R40R1)
runtime_auth = load(RUNTIME_AUTH)
entry_auth = load(ENTRY_AUTH)
corrected = load(CORRECTED)
esmfold_auth = load(ESMFOLD_AUTH)
mincfg = load(MINCFG)
workplan = load(WORKPLAN)

if r40.get("status") != "PASS":
    raise SystemExit("R40_R1_NOT_PASS")
for key in (
    "r40_downstream_binding_false_positive",
    "resident_client_factory_binding_ready",
    "primary_downstream_main_safe",
    "file_artifact_contract_ready",
    "thin_downstream_adapter_required",
    "thin_downstream_adapter_binding_ready",
    "runtime_binding_audit_ready",
):
    if r40.get(key) is not True:
        raise SystemExit(f"R40_R1_REQUIRED_PROOF_FALSE:{key}")
if r40.get("blockers") != []:
    raise SystemExit("R40_R1_BLOCKERS_PRESENT")
if r40.get("thin_downstream_adapter_binding_mode") != "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER":
    raise SystemExit("R40_R1_BINDING_MODE_DIFFERS")
if r40.get("single_existing_downstream_runner_ready") is not False:
    raise SystemExit("R40_R1_SINGLE_RUNNER_UNEXPECTEDLY_READY")
if r40.get("primary_downstream_main_import_forbidden") is not True:
    raise SystemExit("R40_R1_MAIN_IMPORT_NOT_FORBIDDEN")
if r40.get("real_terminal_execution_allowed") is not False:
    raise SystemExit("R40_R1_REAL_EXECUTION_ALLOWED")
if r40.get("first_real_smoke_allowed") is not False:
    raise SystemExit("R40_R1_REAL_SMOKE_ALLOWED")
if r40.get("runtime_binding_authority_sha256") != runtime_auth_sha:
    raise SystemExit("R40_R1_RUNTIME_AUTHORITY_SHA_DIFFERS")

for path, expected, label in (
    (RUNTIME_AUTH, runtime_auth_sha, "RUNTIME_AUTH"),
    (ENTRY_AUTH, entry_auth_sha, "ENTRY_AUTH"),
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD_AUTH, esmfold_auth_sha, "ESMFOLD_AUTHORITY"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (BRIDGE_TEST, bridge_test_sha, "BRIDGE_TEST"),
    (ADAPTER, adapter_sha, "RUN_SCOPED_ADAPTER"),
    (CLIENT, client_sha, "RESIDENT_CLIENT"),
    (WORKER, worker_sha, "RESIDENT_WORKER"),
    (ENTRYPOINT, entrypoint_sha, "ENTRYPOINT"),
    (ENTRYPOINT_TEST, entrypoint_test_sha, "ENTRYPOINT_TEST"),
    (PRIMARY, primary_sha, "PRIMARY_DOWNSTREAM"),
    (PRODUCTION_RUNNER, production_runner_sha, "PRODUCTION_RUNNER"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_SHA_DIFFERS")

if runtime_auth.get("contract") != "controlled-terminal-only-runtime-binding-contract-v1":
    raise SystemExit("RUNTIME_AUTH_CONTRACT_DIFFERS")
if runtime_auth.get("thin_downstream_adapter_required") is not True:
    raise SystemExit("RUNTIME_AUTH_THIN_ADAPTER_NOT_REQUIRED")
if runtime_auth.get("thin_downstream_adapter_binding_mode") != "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER":
    raise SystemExit("RUNTIME_AUTH_BINDING_MODE_DIFFERS")
if runtime_auth.get("thin_downstream_adapter_target") != post_adapter_rel:
    raise SystemExit("RUNTIME_AUTH_ADAPTER_TARGET_DIFFERS")
if runtime_auth.get("thin_downstream_adapter_test_target") != post_adapter_test_rel:
    raise SystemExit("RUNTIME_AUTH_ADAPTER_TEST_TARGET_DIFFERS")
if runtime_auth.get("primary_downstream_source") != str(PRIMARY.relative_to(PROJECT)):
    raise SystemExit("RUNTIME_AUTH_PRIMARY_SOURCE_DIFFERS")
if runtime_auth.get("primary_downstream_source_sha256") != primary_sha:
    raise SystemExit("RUNTIME_AUTH_PRIMARY_SHA_DIFFERS")
if runtime_auth.get("primary_downstream_main_import_forbidden") is not True:
    raise SystemExit("RUNTIME_AUTH_MAIN_IMPORT_NOT_FORBIDDEN")
if runtime_auth.get("real_terminal_execution_allowed_yet") is not False:
    raise SystemExit("RUNTIME_AUTH_REAL_EXECUTION_ALLOWED")
if runtime_auth.get("first_real_smoke_allowed_yet") is not False:
    raise SystemExit("RUNTIME_AUTH_REAL_SMOKE_ALLOWED")

if entry_auth.get("contract") != "controlled-terminal-only-entrypoint-contract-v1":
    raise SystemExit("ENTRY_AUTH_CONTRACT_DIFFERS")
if entry_auth.get("production_execution_allowed_yet") is not False:
    raise SystemExit("ENTRY_AUTH_ALREADY_EXECUTING")
if corrected.get("contract") != "terminal-esmfold-resident-binding-authority-v2":
    raise SystemExit("CORRECTED_BINDING_CONTRACT_DIFFERS")
if corrected.get("execution_allowed_yet") is not False:
    raise SystemExit("CORRECTED_BINDING_ALREADY_EXECUTING")
if esmfold_auth.get("contract") != "esmfold-resident-worker-authority-v3":
    raise SystemExit("ESMFOLD_AUTHORITY_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise SystemExit("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if mincfg.get("whole_learning_cycle_config_required") is not False:
    raise SystemExit("MINCFG_WHOLE_CONFIG_REQUIRED")
if mincfg.get("implicit_config_inheritance_allowed") is not False:
    raise SystemExit("MINCFG_IMPLICIT_CONFIG_ALLOWED")
if not isinstance(workplan.get("candidates"), list) or len(workplan["candidates"]) != 41:
    raise SystemExit("REAL_WORKPLAN_RECORD_COUNT_DIFFERS")

BACKUP_ROOT.mkdir(parents=True, exist_ok=True)

target_paths = [
    ENTRYPOINT,
    ENTRYPOINT_TEST,
    PROJECT / post_adapter_rel,
    PROJECT / post_adapter_test_rel,
]
targets = []
for target in target_paths:
    rel = str(target.relative_to(PROJECT))
    existed = target.is_file()
    rec = {
        "path": rel,
        "existed": existed,
        "sha256": sha(target) if existed else None,
        "backup_path": None,
    }
    if existed:
        backup = BACKUP_ROOT / rel
        backup.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(target, backup)
        if sha(backup) != rec["sha256"]:
            raise SystemExit(f"BACKUP_SHA_DIFFERS:{rel}")
        rec["backup_path"] = str(backup)
    targets.append(rec)

readonly = [
    {"path": str(path), "sha256": sha(path)}
    for path in (
        RUNTIME_AUTH,
        ENTRY_AUTH,
        CORRECTED,
        ESMFOLD_AUTH,
        WORKPLAN,
        PREEXEC,
        MINCFG,
        BRIDGE,
        BRIDGE_TEST,
        ADAPTER,
        CLIENT,
        WORKER,
        PRIMARY,
        PRODUCTION_RUNNER,
    )
]

MANIFEST.write_text(
    json.dumps(
        {
            "stage": "120F30E_R9F_C3_R8C13_R41",
            "targets": targets,
            "readonly_dependencies": readonly,
        },
        indent=2,
        sort_keys=True,
    ) + "\n",
    encoding="utf-8",
)

print("R41_PREFLIGHT_READY=true")
print(f"BACKUP_MANIFEST={MANIFEST}")
PY

[ "$rc" -eq 0 ] || fail "$rc" "R41_PREFLIGHT_OR_BACKUP_FAILED"

# ---------------------------------------------------------------------------
# Phase B. Stage the authority-bound nonexecuting downstream adapter.
# ---------------------------------------------------------------------------
mkdir -p \
  "$STAGE_ROOT/src/foldbindrl/runtime" \
  "$STAGE_ROOT/tests/unit/runtime" \
  "$STAGE_ROOT/scripts/run" \
  "$STAGE_ROOT/tests/unit/run"

cat >"$STAGE_ROOT/$POST_ADAPTER_REL" <<'PY'
"""Authority-bound post-ESMFold terminal handoff adapter.

R41 binds the *boundary* between resident ESMFold PDB artifacts and the frozen
historical post-ESMFold file/artifact chain.  It intentionally does not execute
the historical script yet.

The R40_R1 runtime-binding authority proved:

* no safe single monolithic downstream callable exists;
* ``cache_interleaved_zero_pass_terminal_evaluations.py::main`` must not be
  imported/called as a runtime primitive;
* the correct compatibility mode is
  ``EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER``;
* resident PDB artifacts can enter the existing frozen downstream chain without
  re-running ESMFold.

This module therefore validates resident artifacts, preserves provenance, and
builds a deterministic nonexecuting handoff plan.  A later stage must bind the
exact legacy file/artifact invocation before the first real terminal smoke.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.runtime.terminal_esmfold_resident_bridge import (
    TerminalESMFoldResidentArtifact,
)


RUNTIME_BINDING_CONTRACT = "controlled-terminal-only-runtime-binding-contract-v1"
BINDING_MODE = "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER"
HANDOFF_PLAN_CONTRACT = "terminal-post-esmfold-nonexecuting-handoff-plan-v1"


class TerminalPostESMFoldDownstreamError(RuntimeError):
    pass


@dataclass(frozen=True)
class TerminalPostESMFoldRuntimeBinding:
    authority_sha256: str
    primary_downstream_source: str
    primary_downstream_source_sha256: str
    binding_mode: str
    primary_downstream_main_import_forbidden: bool
    real_terminal_execution_allowed_yet: bool
    first_real_smoke_allowed_yet: bool


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _sha256_text(value: str) -> str:
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def _validate_sha256(value: str, *, field: str) -> str:
    if not isinstance(value, str) or len(value) != 64:
        raise TerminalPostESMFoldDownstreamError(
            f"{field} must be a SHA256 hex string"
        )
    try:
        int(value, 16)
    except ValueError as exc:
        raise TerminalPostESMFoldDownstreamError(
            f"{field} must be a SHA256 hex string"
        ) from exc
    return value


def load_terminal_post_esmfold_runtime_binding_authority(
    path: Path,
    *,
    expected_sha256: str,
    project_root: Path,
) -> TerminalPostESMFoldRuntimeBinding:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="runtime_binding_authority_sha256",
    )
    path = Path(path)
    project_root = Path(project_root).resolve()

    if not path.is_file():
        raise TerminalPostESMFoldDownstreamError(
            f"runtime binding authority does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority SHA256 mismatch"
        )

    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority JSON is invalid"
        ) from exc

    if not isinstance(document, Mapping):
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority root must be a mapping"
        )
    if document.get("contract") != RUNTIME_BINDING_CONTRACT:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority contract mismatch"
        )
    if document.get("thin_downstream_adapter_required") is not True:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority does not require the thin adapter"
        )
    if document.get("thin_downstream_adapter_binding_mode") != BINDING_MODE:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding mode mismatch"
        )
    if document.get("single_existing_downstream_runner_ready") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "authority unexpectedly claims a monolithic downstream runner"
        )
    if document.get("primary_downstream_main_import_forbidden") is not True:
        raise TerminalPostESMFoldDownstreamError(
            "authority does not forbid importing/calling the historical main()"
        )
    if document.get("real_terminal_execution_allowed_yet") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority already allows real execution"
        )
    if document.get("first_real_smoke_allowed_yet") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority already allows the real smoke"
        )

    source_rel = document.get("primary_downstream_source")
    source_sha = document.get("primary_downstream_source_sha256")
    if not isinstance(source_rel, str) or not source_rel:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source path is invalid"
        )
    _validate_sha256(
        source_sha,
        field="primary_downstream_source_sha256",
    )

    source_path = (project_root / source_rel).resolve()
    try:
        source_path.relative_to(project_root)
    except ValueError as exc:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source escapes project root"
        ) from exc

    if not source_path.is_file():
        raise TerminalPostESMFoldDownstreamError(
            f"primary downstream source does not exist: {source_path}"
        )
    if _sha256_file(source_path) != source_sha:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source SHA256 mismatch"
        )

    return TerminalPostESMFoldRuntimeBinding(
        authority_sha256=expected_sha256,
        primary_downstream_source=source_rel,
        primary_downstream_source_sha256=source_sha,
        binding_mode=BINDING_MODE,
        primary_downstream_main_import_forbidden=True,
        real_terminal_execution_allowed_yet=False,
        first_real_smoke_allowed_yet=False,
    )


class TerminalPostESMFoldDownstreamAdapter:
    """Validate resident PDB artifacts and build a no-execution handoff plan."""

    def __init__(
        self,
        *,
        project_root: Path,
        runtime_binding_authority_path: Path,
        runtime_binding_authority_sha256: str,
    ) -> None:
        self._project_root = Path(project_root).resolve()
        self._binding = load_terminal_post_esmfold_runtime_binding_authority(
            runtime_binding_authority_path,
            expected_sha256=runtime_binding_authority_sha256,
            project_root=self._project_root,
        )

    @property
    def binding(self) -> TerminalPostESMFoldRuntimeBinding:
        return self._binding

    def build_nonexecuting_handoff_plan(
        self,
        artifacts: Sequence[TerminalESMFoldResidentArtifact],
        workplan: Mapping[str, Any],
        *,
        expected_external_output_root: Path,
    ) -> dict[str, Any]:
        artifacts = list(artifacts)
        if not artifacts:
            raise TerminalPostESMFoldDownstreamError(
                "post-ESMFold handoff requires at least one resident artifact"
            )
        if not isinstance(workplan, Mapping):
            raise TerminalPostESMFoldDownstreamError(
                "terminal workplan must be a mapping"
            )

        raw_candidates = workplan.get("candidates")
        if not isinstance(raw_candidates, list) or not raw_candidates:
            raise TerminalPostESMFoldDownstreamError(
                "terminal workplan candidates must be a non-empty list"
            )

        candidates: dict[str, str] = {}
        for index, raw in enumerate(raw_candidates):
            if not isinstance(raw, Mapping):
                raise TerminalPostESMFoldDownstreamError(
                    f"candidate[{index}] must be a mapping"
                )
            terminal_key = raw.get("terminal_key")
            sequence = raw.get("sequence")
            if not isinstance(terminal_key, str) or not terminal_key:
                raise TerminalPostESMFoldDownstreamError(
                    f"candidate[{index}] terminal_key invalid"
                )
            if not isinstance(sequence, str) or not sequence:
                raise TerminalPostESMFoldDownstreamError(
                    f"candidate[{index}] sequence invalid"
                )
            sequence = sequence.strip().upper()
            if terminal_key in candidates:
                raise TerminalPostESMFoldDownstreamError(
                    f"duplicate terminal_key in workplan: {terminal_key}"
                )
            candidates[terminal_key] = sequence

        expected_root = Path(expected_external_output_root).resolve()
        seen_ids = set()
        composition_shas = set()
        records = []

        for artifact in artifacts:
            record_id = artifact.record_id
            if record_id in seen_ids:
                raise TerminalPostESMFoldDownstreamError(
                    f"duplicate resident artifact record_id: {record_id}"
                )
            seen_ids.add(record_id)

            sequence = candidates.get(record_id)
            if sequence is None:
                raise TerminalPostESMFoldDownstreamError(
                    f"resident artifact not present in workplan: {record_id}"
                )

            expected_sequence_sha = _sha256_text(sequence)
            if artifact.sequence_sha256 != expected_sequence_sha:
                raise TerminalPostESMFoldDownstreamError(
                    f"sequence SHA mismatch for {record_id}"
                )

            _validate_sha256(
                artifact.microbatch_composition_sha256,
                field=f"{record_id}.microbatch_composition_sha256",
            )
            composition_shas.add(
                artifact.microbatch_composition_sha256
            )

            pdb_path = Path(artifact.pdb_path).resolve()
            try:
                pdb_path.relative_to(expected_root)
            except ValueError as exc:
                raise TerminalPostESMFoldDownstreamError(
                    f"PDB path escapes expected external output root: {pdb_path}"
                ) from exc

            if not pdb_path.is_file():
                raise TerminalPostESMFoldDownstreamError(
                    f"resident PDB does not exist: {pdb_path}"
                )
            if _sha256_file(pdb_path) != artifact.pdb_sha256:
                raise TerminalPostESMFoldDownstreamError(
                    f"resident PDB SHA mismatch: {pdb_path}"
                )
            if pdb_path.stat().st_size != artifact.pdb_size_bytes:
                raise TerminalPostESMFoldDownstreamError(
                    f"resident PDB size mismatch: {pdb_path}"
                )

            records.append({
                "terminal_key": record_id,
                "sequence_sha256": artifact.sequence_sha256,
                "microbatch_composition_sha256":
                    artifact.microbatch_composition_sha256,
                "pdb_path": str(pdb_path),
                "pdb_sha256": artifact.pdb_sha256,
                "pdb_size_bytes": artifact.pdb_size_bytes,
            })

        if len(composition_shas) != 1:
            raise TerminalPostESMFoldDownstreamError(
                "all artifacts in one handoff must share one microbatch "
                "composition fingerprint"
            )

        return {
            "contract": HANDOFF_PLAN_CONTRACT,
            "status": "PASS",
            "mode": "NONEXECUTING_FILE_ARTIFACT_HANDOFF",
            "runtime_binding_authority_sha256":
                self._binding.authority_sha256,
            "binding_mode": self._binding.binding_mode,
            "primary_downstream_source":
                self._binding.primary_downstream_source,
            "primary_downstream_source_sha256":
                self._binding.primary_downstream_source_sha256,
            "primary_downstream_main_import_forbidden": True,
            "record_count": len(records),
            "record_ids": [record["terminal_key"] for record in records],
            "microbatch_composition_sha256":
                next(iter(composition_shas)),
            "expected_external_output_root": str(expected_root),
            "records": records,
            "legacy_file_artifact_invocation_bound": False,
            "real_terminal_execution_allowed": False,
            "first_real_smoke_allowed": False,
            "next_required_binding":
                "exact legacy file/artifact invocation and static terminal "
                "dependencies before first controlled real smoke",
        }
PY

cat >"$STAGE_ROOT/$POST_ADAPTER_TEST_REL" <<'PY'
from __future__ import annotations

import hashlib
import json
from pathlib import Path

import pytest

from foldbindrl.runtime.terminal_esmfold_resident_bridge import (
    TerminalESMFoldResidentArtifact,
)
from foldbindrl.runtime.terminal_post_esmfold_downstream_adapter import (
    HANDOFF_PLAN_CONTRACT,
    TerminalPostESMFoldDownstreamAdapter,
    TerminalPostESMFoldDownstreamError,
    load_terminal_post_esmfold_runtime_binding_authority,
)


def _sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _write_json(path: Path, payload: dict) -> str:
    path.write_text(
        json.dumps(payload, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    return _sha(path)


def _fixture_runtime(tmp_path):
    project = tmp_path / "project"
    project.mkdir()

    downstream = project / "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
    downstream.parent.mkdir(parents=True)
    downstream.write_text(
        "def main():\n    raise RuntimeError('must not be imported/called by adapter')\n",
        encoding="utf-8",
    )
    downstream_sha = _sha(downstream)

    authority = tmp_path / "runtime_authority.json"
    authority_sha = _write_json(
        authority,
        {
            "contract": "controlled-terminal-only-runtime-binding-contract-v1",
            "thin_downstream_adapter_required": True,
            "thin_downstream_adapter_binding_mode":
                "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER",
            "single_existing_downstream_runner_ready": False,
            "primary_downstream_source":
                "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py",
            "primary_downstream_source_sha256": downstream_sha,
            "primary_downstream_main_import_forbidden": True,
            "real_terminal_execution_allowed_yet": False,
            "first_real_smoke_allowed_yet": False,
        },
    )

    return project, downstream, authority, authority_sha


def _artifact(root: Path, record_id: str, sequence: str, composition: str):
    pdb = root / f"{record_id}.pdb"
    pdb.parent.mkdir(parents=True, exist_ok=True)
    pdb.write_text(f"PDB::{record_id}::{sequence}", encoding="utf-8")
    return TerminalESMFoldResidentArtifact(
        record_id=record_id,
        sequence_sha256=hashlib.sha256(sequence.encode()).hexdigest(),
        microbatch_composition_sha256=composition,
        pdb_path=pdb,
        pdb_sha256=_sha(pdb),
        pdb_size_bytes=pdb.stat().st_size,
    )


def test_runtime_binding_loader_validates_primary_source_sha(tmp_path):
    project, _, authority, authority_sha = _fixture_runtime(tmp_path)

    binding = load_terminal_post_esmfold_runtime_binding_authority(
        authority,
        expected_sha256=authority_sha,
        project_root=project,
    )

    assert binding.binding_mode == "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER"
    assert binding.primary_downstream_main_import_forbidden is True
    assert binding.real_terminal_execution_allowed_yet is False


def test_runtime_binding_loader_rejects_authority_sha_mismatch(tmp_path):
    project, _, authority, _ = _fixture_runtime(tmp_path)

    with pytest.raises(TerminalPostESMFoldDownstreamError):
        load_terminal_post_esmfold_runtime_binding_authority(
            authority,
            expected_sha256="0" * 64,
            project_root=project,
        )


def test_runtime_binding_loader_rejects_changed_primary_source(tmp_path):
    project, downstream, authority, authority_sha = _fixture_runtime(tmp_path)
    downstream.write_text("changed\n", encoding="utf-8")

    with pytest.raises(TerminalPostESMFoldDownstreamError):
        load_terminal_post_esmfold_runtime_binding_authority(
            authority,
            expected_sha256=authority_sha,
            project_root=project,
        )


def test_nonexecuting_handoff_validates_resident_pdb_integrity(tmp_path):
    project, _, authority, authority_sha = _fixture_runtime(tmp_path)
    adapter = TerminalPostESMFoldDownstreamAdapter(
        project_root=project,
        runtime_binding_authority_path=authority,
        runtime_binding_authority_sha256=authority_sha,
    )

    pdb_root = tmp_path / "pdb"
    composition = hashlib.sha256(b"composition").hexdigest()
    a = _artifact(pdb_root, "t1", "ACDE", composition)
    b = _artifact(pdb_root, "t2", "FGHI", composition)

    plan = adapter.build_nonexecuting_handoff_plan(
        [a, b],
        {
            "candidates": [
                {"terminal_key": "t1", "sequence": "ACDE"},
                {"terminal_key": "t2", "sequence": "FGHI"},
            ]
        },
        expected_external_output_root=pdb_root,
    )

    assert plan["contract"] == HANDOFF_PLAN_CONTRACT
    assert plan["status"] == "PASS"
    assert plan["mode"] == "NONEXECUTING_FILE_ARTIFACT_HANDOFF"
    assert plan["record_count"] == 2
    assert plan["record_ids"] == ["t1", "t2"]
    assert plan["primary_downstream_main_import_forbidden"] is True
    assert plan["legacy_file_artifact_invocation_bound"] is False
    assert plan["real_terminal_execution_allowed"] is False
    assert plan["first_real_smoke_allowed"] is False


def test_handoff_rejects_sequence_sha_mismatch(tmp_path):
    project, _, authority, authority_sha = _fixture_runtime(tmp_path)
    adapter = TerminalPostESMFoldDownstreamAdapter(
        project_root=project,
        runtime_binding_authority_path=authority,
        runtime_binding_authority_sha256=authority_sha,
    )

    pdb_root = tmp_path / "pdb"
    composition = hashlib.sha256(b"composition").hexdigest()
    artifact = _artifact(pdb_root, "t1", "ACDE", composition)

    with pytest.raises(TerminalPostESMFoldDownstreamError):
        adapter.build_nonexecuting_handoff_plan(
            [artifact],
            {
                "candidates": [
                    {"terminal_key": "t1", "sequence": "FGHI"},
                ]
            },
            expected_external_output_root=pdb_root,
        )


def test_handoff_rejects_mixed_microbatch_composition(tmp_path):
    project, _, authority, authority_sha = _fixture_runtime(tmp_path)
    adapter = TerminalPostESMFoldDownstreamAdapter(
        project_root=project,
        runtime_binding_authority_path=authority,
        runtime_binding_authority_sha256=authority_sha,
    )
    pdb_root = tmp_path / "pdb"

    a = _artifact(
        pdb_root,
        "t1",
        "ACDE",
        hashlib.sha256(b"a").hexdigest(),
    )
    b = _artifact(
        pdb_root,
        "t2",
        "FGHI",
        hashlib.sha256(b"b").hexdigest(),
    )

    with pytest.raises(TerminalPostESMFoldDownstreamError):
        adapter.build_nonexecuting_handoff_plan(
            [a, b],
            {
                "candidates": [
                    {"terminal_key": "t1", "sequence": "ACDE"},
                    {"terminal_key": "t2", "sequence": "FGHI"},
                ]
            },
            expected_external_output_root=pdb_root,
        )


def test_handoff_rejects_pdb_outside_expected_root(tmp_path):
    project, _, authority, authority_sha = _fixture_runtime(tmp_path)
    adapter = TerminalPostESMFoldDownstreamAdapter(
        project_root=project,
        runtime_binding_authority_path=authority,
        runtime_binding_authority_sha256=authority_sha,
    )

    artifact = _artifact(
        tmp_path / "outside",
        "t1",
        "ACDE",
        hashlib.sha256(b"composition").hexdigest(),
    )

    with pytest.raises(TerminalPostESMFoldDownstreamError):
        adapter.build_nonexecuting_handoff_plan(
            [artifact],
            {
                "candidates": [
                    {"terminal_key": "t1", "sequence": "ACDE"},
                ]
            },
            expected_external_output_root=tmp_path / "expected",
        )


def test_source_does_not_import_or_execute_historical_main():
    import foldbindrl.runtime.terminal_post_esmfold_downstream_adapter as mod

    text = Path(mod.__file__).read_text(encoding="utf-8")
    assert (
        "from scripts.data.cache_interleaved_zero_pass_terminal_evaluations import"
        not in text
    )
    assert "subprocess." not in text
    assert "run_production_learning_cycle" not in text
    assert "native_terminal_backup" not in text
    assert "optimizer.step" not in text
    assert ".backward(" not in text
    assert "model_registry" not in text
PY

# ---------------------------------------------------------------------------
# Phase C. Stage the R41-bound entrypoint.
# ---------------------------------------------------------------------------
cat >"$STAGE_ROOT/$ENTRYPOINT_REL" <<'PY'
#!/usr/bin/env python3
"""Controlled terminal-only evaluation entrypoint.

R41 binds two runtime boundaries while keeping production execution disabled:

* a real run-scoped resident ESMFold client factory;
* an authority-bound post-ESMFold file/artifact handoff adapter.

The CLI remains ``--contract-probe-only``.  R41 does not start the resident
worker, does not run ESMFold, does not invoke the legacy post-ESMFold script, and
does not begin terminal evaluation.  A later audit must bind the exact legacy
file/artifact invocation before the first controlled real terminal-only smoke.

This module contains no MCTS, native backup, training, promotion, registry,
replay, or learning-cycle orchestration.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Mapping, Sequence

from foldbindrl.runtime.esmfold_resident_worker_client import (
    ESMFoldResidentWorkerClient,
    ESMFoldResidentWorkerConfig,
)
from foldbindrl.runtime.esmfold_run_scoped_adapter import (
    RunScopedESMFoldAdapter,
)
from foldbindrl.runtime.terminal_esmfold_resident_bridge import (
    TerminalESMFoldResidentArtifact,
    TerminalESMFoldResidentBridge,
    load_terminal_esmfold_resident_binding_authority,
    normalize_workplan_records,
)
from foldbindrl.runtime.terminal_post_esmfold_downstream_adapter import (
    TerminalPostESMFoldDownstreamAdapter,
    load_terminal_post_esmfold_runtime_binding_authority,
)


ENTRYPOINT_CONTRACT = "controlled-terminal-only-entrypoint-contract-v1"


class ControlledTerminalOnlyError(RuntimeError):
    pass


@dataclass(frozen=True)
class ControlledTerminalOnlyProbeConfig:
    project: Path
    terminal_workplan_path: Path
    terminal_workplan_sha256: str
    binding_authority_path: Path
    binding_authority_sha256: str
    entrypoint_contract_authority_path: Path
    entrypoint_contract_authority_sha256: str
    runtime_binding_authority_path: Path
    runtime_binding_authority_sha256: str
    esmfold_resident_worker_authority_path: Path
    esmfold_resident_worker_authority_sha256: str
    external_output_root: Path


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _validate_sha256(value: str, *, field: str) -> str:
    if not isinstance(value, str) or len(value) != 64:
        raise ControlledTerminalOnlyError(
            f"{field} must be a SHA256 hex string"
        )
    try:
        int(value, 16)
    except ValueError as exc:
        raise ControlledTerminalOnlyError(
            f"{field} must be a SHA256 hex string"
        ) from exc
    return value


def _load_json_object(path: Path, *, field: str) -> dict[str, Any]:
    if not path.is_file():
        raise ControlledTerminalOnlyError(
            f"{field} does not exist: {path}"
        )
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise ControlledTerminalOnlyError(
            f"{field} is not valid JSON: {path}"
        ) from exc
    if not isinstance(value, dict):
        raise ControlledTerminalOnlyError(
            f"{field} root must be a JSON object"
        )
    return value


def load_controlled_terminal_only_entrypoint_contract_authority(
    path: Path,
    *,
    expected_sha256: str,
) -> dict[str, Any]:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="entrypoint_contract_authority_sha256",
    )
    path = Path(path)
    if not path.is_file():
        raise ControlledTerminalOnlyError(
            f"entrypoint contract authority does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise ControlledTerminalOnlyError(
            "entrypoint contract authority SHA256 mismatch"
        )

    document = _load_json_object(
        path,
        field="entrypoint contract authority",
    )

    if document.get("contract") != ENTRYPOINT_CONTRACT:
        raise ControlledTerminalOnlyError(
            "entrypoint contract authority contract mismatch"
        )
    if document.get("production_execution_allowed_yet") is not False:
        raise ControlledTerminalOnlyError(
            "R41 requires a non-executing entrypoint authority"
        )
    if document.get(
        "dedicated_r39_tests_required_before_execution"
    ) is not True:
        raise ControlledTerminalOnlyError(
            "entrypoint authority does not preserve dedicated entrypoint tests"
        )
    if document.get("learning_cycle_config_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows learning-cycle config"
        )
    if document.get("whole_learning_cycle_config_required") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly requires whole-cycle config"
        )
    if document.get("implicit_config_inheritance_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows implicit config"
        )
    if document.get("checkpoint_change_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows checkpoint changes"
        )
    if document.get("native_backup_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows native backup"
        )
    if document.get("training_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows training"
        )
    if document.get("promotion_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows promotion"
        )

    return document


def _validate_worker_authority(
    path: Path,
    *,
    expected_sha256: str,
) -> dict[str, Any]:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="esmfold_resident_worker_authority_sha256",
    )
    path = Path(path)
    if not path.is_file():
        raise ControlledTerminalOnlyError(
            f"ESMFold worker authority does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise ControlledTerminalOnlyError(
            "ESMFold worker authority SHA256 mismatch"
        )
    document = _load_json_object(
        path,
        field="ESMFold worker authority",
    )
    if document.get("contract") != "esmfold-resident-worker-authority-v3":
        raise ControlledTerminalOnlyError(
            "ESMFold worker authority contract mismatch"
        )
    if document.get("protocol") != "ESMFOLD_RESIDENT_JSONL_V1":
        raise ControlledTerminalOnlyError(
            "ESMFold worker protocol mismatch"
        )
    return document


def _load_terminal_workplan(
    path: Path,
    *,
    expected_sha256: str,
) -> dict[str, Any]:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="terminal_workplan_sha256",
    )
    path = Path(path)
    if not path.is_file():
        raise ControlledTerminalOnlyError(
            f"terminal workplan does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise ControlledTerminalOnlyError(
            "terminal workplan SHA256 mismatch"
        )
    return _load_json_object(
        path,
        field="terminal workplan",
    )


def build_run_scoped_resident_esmfold_adapter(
    worker_config: ESMFoldResidentWorkerConfig,
) -> RunScopedESMFoldAdapter:
    """Bind the exact owned resident client without starting it yet."""

    return RunScopedESMFoldAdapter(
        backend_factory=lambda: ESMFoldResidentWorkerClient(
            worker_config
        ).start(),
        predictor=lambda client, records: client.predict_records(records),
        cleanup=lambda client: client.close(),
        healthcheck=lambda client: client.health(),
    )


def build_post_esmfold_downstream_adapter(
    *,
    project: Path,
    runtime_binding_authority_path: Path,
    runtime_binding_authority_sha256: str,
) -> TerminalPostESMFoldDownstreamAdapter:
    """Bind the R40_R1 nonexecuting post-ESMFold compatibility boundary."""

    return TerminalPostESMFoldDownstreamAdapter(
        project_root=project,
        runtime_binding_authority_path=runtime_binding_authority_path,
        runtime_binding_authority_sha256=runtime_binding_authority_sha256,
    )


def build_nonexecuting_terminal_only_plan(
    config: ControlledTerminalOnlyProbeConfig,
) -> dict[str, Any]:
    """Validate frozen authorities and build a no-write, no-model plan."""

    project = config.project.resolve()

    entrypoint_authority = (
        load_controlled_terminal_only_entrypoint_contract_authority(
            config.entrypoint_contract_authority_path,
            expected_sha256=config.entrypoint_contract_authority_sha256,
        )
    )

    binding = load_terminal_esmfold_resident_binding_authority(
        config.binding_authority_path,
        expected_sha256=config.binding_authority_sha256,
    )

    runtime_binding = load_terminal_post_esmfold_runtime_binding_authority(
        config.runtime_binding_authority_path,
        expected_sha256=config.runtime_binding_authority_sha256,
        project_root=project,
    )

    _validate_worker_authority(
        config.esmfold_resident_worker_authority_path,
        expected_sha256=config.esmfold_resident_worker_authority_sha256,
    )

    if (
        entrypoint_authority.get(
            "corrected_binding_authority_sha256"
        )
        != config.binding_authority_sha256
    ):
        raise ControlledTerminalOnlyError(
            "entrypoint authority and binding authority SHA disagree"
        )
    if (
        entrypoint_authority.get(
            "esmfold_resident_worker_authority_sha256"
        )
        != config.esmfold_resident_worker_authority_sha256
    ):
        raise ControlledTerminalOnlyError(
            "entrypoint authority and ESMFold worker authority SHA disagree"
        )

    workplan = _load_terminal_workplan(
        config.terminal_workplan_path,
        expected_sha256=config.terminal_workplan_sha256,
    )

    records = normalize_workplan_records(
        workplan,
        binding=binding,
        project_root=project,
        external_output_root=config.external_output_root,
    )

    if not records:
        raise ControlledTerminalOnlyError(
            "terminal workplan normalized to zero records"
        )

    return {
        "status": "PASS",
        "mode": "NONEXECUTING_CONTRACT_PROBE",
        "production_execution_allowed": False,
        "record_count": len(records),
        "record_ids": [record.record_id for record in records],
        "sequence_sha256": [
            hashlib.sha256(record.sequence.encode("utf-8")).hexdigest()
            for record in records
        ],
        "pdb_paths": [str(record.pdb_path) for record in records],
        "external_output_root": str(config.external_output_root),
        "binding_authority_sha256": config.binding_authority_sha256,
        "entrypoint_contract_authority_sha256":
            config.entrypoint_contract_authority_sha256,
        "runtime_binding_authority_sha256":
            config.runtime_binding_authority_sha256,
        "runtime_binding_mode": runtime_binding.binding_mode,
        "primary_downstream_source":
            runtime_binding.primary_downstream_source,
        "primary_downstream_main_import_forbidden":
            runtime_binding.primary_downstream_main_import_forbidden,
        "esmfold_resident_worker_authority_sha256":
            config.esmfold_resident_worker_authority_sha256,
        "resident_client_factory_bound": True,
        "post_esmfold_downstream_adapter_bound": True,
        "legacy_file_artifact_invocation_bound": False,
        "gpu_used": False,
        "esmfold_model_loaded": False,
        "esmfold_inference_executed": False,
        "terminal_evaluation_started": False,
    }


def _run_injected_nonproduction_contract_test(
    *,
    config: ControlledTerminalOnlyProbeConfig,
    adapter: Any,
    downstream_runner: Callable[
        [Sequence[TerminalESMFoldResidentArtifact], Mapping[str, Any]],
        Any,
    ],
    nonproduction_test_only: bool,
) -> dict[str, Any]:
    """Exercise resident bridge ordering with injected fakes only."""

    if nonproduction_test_only is not True:
        raise ControlledTerminalOnlyError(
            "injected orchestration is restricted to nonproduction tests"
        )

    plan = build_nonexecuting_terminal_only_plan(config)

    binding = load_terminal_esmfold_resident_binding_authority(
        config.binding_authority_path,
        expected_sha256=config.binding_authority_sha256,
    )
    workplan = _load_terminal_workplan(
        config.terminal_workplan_path,
        expected_sha256=config.terminal_workplan_sha256,
    )

    bridge = TerminalESMFoldResidentBridge(
        adapter=adapter,
        authority_sha256=config.esmfold_resident_worker_authority_sha256,
    )
    artifacts = bridge.evaluate_workplan(
        workplan,
        binding=binding,
        project_root=config.project,
        external_output_root=config.external_output_root,
    )

    downstream_result = downstream_runner(
        artifacts,
        workplan,
    )

    return {
        "status": "PASS",
        "mode": "INJECTED_NONPRODUCTION_TEST_ONLY",
        "record_count": plan["record_count"],
        "artifact_count": len(artifacts),
        "record_ids": [artifact.record_id for artifact in artifacts],
        "downstream_result": downstream_result,
        "production_execution_allowed": False,
    }


def _run_bound_nonproduction_handoff_contract_test(
    *,
    config: ControlledTerminalOnlyProbeConfig,
    adapter: Any,
    nonproduction_test_only: bool,
) -> dict[str, Any]:
    """Exercise the real R41 downstream adapter with a fake resident backend."""

    if nonproduction_test_only is not True:
        raise ControlledTerminalOnlyError(
            "bound handoff orchestration is restricted to nonproduction tests"
        )

    binding = load_terminal_esmfold_resident_binding_authority(
        config.binding_authority_path,
        expected_sha256=config.binding_authority_sha256,
    )
    workplan = _load_terminal_workplan(
        config.terminal_workplan_path,
        expected_sha256=config.terminal_workplan_sha256,
    )

    bridge = TerminalESMFoldResidentBridge(
        adapter=adapter,
        authority_sha256=config.esmfold_resident_worker_authority_sha256,
    )
    artifacts = bridge.evaluate_workplan(
        workplan,
        binding=binding,
        project_root=config.project,
        external_output_root=config.external_output_root,
    )

    downstream_adapter = build_post_esmfold_downstream_adapter(
        project=config.project,
        runtime_binding_authority_path=
            config.runtime_binding_authority_path,
        runtime_binding_authority_sha256=
            config.runtime_binding_authority_sha256,
    )
    handoff = downstream_adapter.build_nonexecuting_handoff_plan(
        artifacts,
        workplan,
        expected_external_output_root=config.external_output_root,
    )

    return {
        "status": "PASS",
        "mode": "BOUND_NONPRODUCTION_HANDOFF_TEST_ONLY",
        "record_count": len(artifacts),
        "handoff": handoff,
        "production_execution_allowed": False,
    }


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Controlled terminal-only evaluation entrypoint. "
            "R41 binds resident-client/downstream-adapter boundaries but "
            "production execution remains disabled."
        )
    )
    parser.add_argument("--project", required=True)
    parser.add_argument("--terminal-workplan", required=True)
    parser.add_argument("--terminal-workplan-sha256", required=True)
    parser.add_argument("--binding-authority", required=True)
    parser.add_argument("--binding-authority-sha256", required=True)
    parser.add_argument("--entrypoint-contract-authority", required=True)
    parser.add_argument("--entrypoint-contract-authority-sha256", required=True)
    parser.add_argument("--runtime-binding-authority", required=True)
    parser.add_argument("--runtime-binding-authority-sha256", required=True)
    parser.add_argument("--esmfold-resident-worker-authority", required=True)
    parser.add_argument("--esmfold-resident-worker-authority-sha256", required=True)
    parser.add_argument("--external-output-root", required=True)
    parser.add_argument(
        "--contract-probe-only",
        action="store_true",
        help="Validate and print the nonexecuting terminal-only plan.",
    )
    parser.add_argument(
        "--output-json",
        required=False,
        help="Optional path for the nonexecuting probe JSON.",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)

    if args.contract_probe_only is not True:
        parser.error(
            "R41 production execution is disabled; use --contract-probe-only"
        )

    config = ControlledTerminalOnlyProbeConfig(
        project=Path(args.project),
        terminal_workplan_path=Path(args.terminal_workplan),
        terminal_workplan_sha256=args.terminal_workplan_sha256,
        binding_authority_path=Path(args.binding_authority),
        binding_authority_sha256=args.binding_authority_sha256,
        entrypoint_contract_authority_path=Path(
            args.entrypoint_contract_authority
        ),
        entrypoint_contract_authority_sha256=(
            args.entrypoint_contract_authority_sha256
        ),
        runtime_binding_authority_path=Path(
            args.runtime_binding_authority
        ),
        runtime_binding_authority_sha256=(
            args.runtime_binding_authority_sha256
        ),
        esmfold_resident_worker_authority_path=Path(
            args.esmfold_resident_worker_authority
        ),
        esmfold_resident_worker_authority_sha256=(
            args.esmfold_resident_worker_authority_sha256
        ),
        external_output_root=Path(args.external_output_root),
    )

    result = build_nonexecuting_terminal_only_plan(config)
    rendered = json.dumps(
        result,
        indent=2,
        sort_keys=True,
    ) + "\n"

    if args.output_json:
        output = Path(args.output_json)
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(rendered, encoding="utf-8")
    else:
        print(rendered, end="")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
PY

cat >"$STAGE_ROOT/$ENTRYPOINT_TEST_REL" <<'PY'
from __future__ import annotations

import hashlib
import json
from pathlib import Path

import pytest

from foldbindrl.runtime.terminal_esmfold_resident_bridge import PROTOCOL
from scripts.run import run_controlled_terminal_only_evaluation as entry
from scripts.run.run_controlled_terminal_only_evaluation import (
    ControlledTerminalOnlyError,
    ControlledTerminalOnlyProbeConfig,
    _run_bound_nonproduction_handoff_contract_test,
    _run_injected_nonproduction_contract_test,
    build_nonexecuting_terminal_only_plan,
    build_post_esmfold_downstream_adapter,
    build_run_scoped_resident_esmfold_adapter,
    load_controlled_terminal_only_entrypoint_contract_authority,
    main,
)


def _sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _write_json(path: Path, payload: dict) -> str:
    path.write_text(
        json.dumps(payload, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    return _sha(path)


def _fixture_contracts(tmp_path):
    project = tmp_path / "project"
    project.mkdir()

    primary = project / "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
    primary.parent.mkdir(parents=True)
    primary.write_text(
        "def main():\n    raise RuntimeError('historical main is not a runtime primitive')\n",
        encoding="utf-8",
    )
    primary_sha = _sha(primary)

    binding_path = tmp_path / "binding.json"
    binding_sha = _write_json(
        binding_path,
        {
            "contract": "terminal-esmfold-resident-binding-authority-v2",
            "superseded_v1_not_for_production_use": True,
            "execution_allowed_yet": False,
            "destination_mode": "EXTERNAL_OUTPUT_ROOT",
            "bridge_external_output_root_extension_required": True,
            "binding": {
                "records_key": "candidates",
                "identity_key": "terminal_key",
                "sequence_key": "sequence",
                "pdb_path_key": None,
                "pdb_root_key": None,
                "external_output_root_required": True,
                "external_output_root_argument_name": "external_output_root",
                "pdb_suffix": ".pdb",
                "pdb_filename_identity_source": "terminal_key",
            },
        },
    )

    worker_path = tmp_path / "worker_authority.json"
    worker_sha = _write_json(
        worker_path,
        {
            "contract": "esmfold-resident-worker-authority-v3",
            "protocol": "ESMFOLD_RESIDENT_JSONL_V1",
        },
    )

    runtime_path = tmp_path / "runtime_authority.json"
    runtime_sha = _write_json(
        runtime_path,
        {
            "contract": "controlled-terminal-only-runtime-binding-contract-v1",
            "thin_downstream_adapter_required": True,
            "thin_downstream_adapter_binding_mode":
                "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER",
            "single_existing_downstream_runner_ready": False,
            "primary_downstream_source":
                "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py",
            "primary_downstream_source_sha256": primary_sha,
            "primary_downstream_main_import_forbidden": True,
            "real_terminal_execution_allowed_yet": False,
            "first_real_smoke_allowed_yet": False,
        },
    )

    entry_path = tmp_path / "entrypoint_authority.json"
    entry_sha = _write_json(
        entry_path,
        {
            "contract": "controlled-terminal-only-entrypoint-contract-v1",
            "production_execution_allowed_yet": False,
            "dedicated_r39_tests_required_before_execution": True,
            "learning_cycle_config_allowed": False,
            "whole_learning_cycle_config_required": False,
            "implicit_config_inheritance_allowed": False,
            "checkpoint_change_allowed": False,
            "native_backup_allowed": False,
            "training_allowed": False,
            "promotion_allowed": False,
            "corrected_binding_authority_sha256": binding_sha,
            "esmfold_resident_worker_authority_sha256": worker_sha,
        },
    )

    workplan_path = tmp_path / "workplan.json"
    workplan_sha = _write_json(
        workplan_path,
        {
            "candidates": [
                {"terminal_key": "t1", "sequence": "ACDE"},
                {"terminal_key": "t2", "sequence": "FGHI"},
            ]
        },
    )

    return {
        "project": project,
        "primary": primary,
        "binding_path": binding_path,
        "binding_sha": binding_sha,
        "worker_path": worker_path,
        "worker_sha": worker_sha,
        "runtime_path": runtime_path,
        "runtime_sha": runtime_sha,
        "entry_path": entry_path,
        "entry_sha": entry_sha,
        "workplan_path": workplan_path,
        "workplan_sha": workplan_sha,
    }


def _config(tmp_path, contracts):
    return ControlledTerminalOnlyProbeConfig(
        project=contracts["project"],
        terminal_workplan_path=contracts["workplan_path"],
        terminal_workplan_sha256=contracts["workplan_sha"],
        binding_authority_path=contracts["binding_path"],
        binding_authority_sha256=contracts["binding_sha"],
        entrypoint_contract_authority_path=contracts["entry_path"],
        entrypoint_contract_authority_sha256=contracts["entry_sha"],
        runtime_binding_authority_path=contracts["runtime_path"],
        runtime_binding_authority_sha256=contracts["runtime_sha"],
        esmfold_resident_worker_authority_path=contracts["worker_path"],
        esmfold_resident_worker_authority_sha256=contracts["worker_sha"],
        external_output_root=tmp_path / "pdb",
    )


def test_nonexecuting_plan_binds_runtime_authority_without_writes(tmp_path):
    contracts = _fixture_contracts(tmp_path)
    config = _config(tmp_path, contracts)

    plan = build_nonexecuting_terminal_only_plan(config)

    assert plan["status"] == "PASS"
    assert plan["mode"] == "NONEXECUTING_CONTRACT_PROBE"
    assert plan["record_count"] == 2
    assert plan["record_ids"] == ["t1", "t2"]
    assert plan["runtime_binding_mode"] == "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER"
    assert plan["primary_downstream_main_import_forbidden"] is True
    assert plan["resident_client_factory_bound"] is True
    assert plan["post_esmfold_downstream_adapter_bound"] is True
    assert plan["legacy_file_artifact_invocation_bound"] is False
    assert plan["production_execution_allowed"] is False
    assert plan["esmfold_inference_executed"] is False
    assert not (tmp_path / "pdb").exists()


def test_entrypoint_authority_loader_rejects_execution_permission(tmp_path):
    contracts = _fixture_contracts(tmp_path)
    payload = json.loads(contracts["entry_path"].read_text())
    payload["production_execution_allowed_yet"] = True
    bad_sha = _write_json(contracts["entry_path"], payload)

    with pytest.raises(ControlledTerminalOnlyError):
        load_controlled_terminal_only_entrypoint_contract_authority(
            contracts["entry_path"],
            expected_sha256=bad_sha,
        )


class _FakeAdapter:
    def __init__(self):
        self.calls = []

    def health_or_ready(self):
        return True

    def predict_many_or_request(self, request):
        self.calls.append(request)
        return {
            "protocol": PROTOCOL,
            "op": "predict_result",
            "request_id": "r41-test",
            "status": "PASS",
            "results": [
                {
                    "record_id": row["record_id"],
                    "pdb_text": f"PDB::{row['record_id']}::{row['sequence']}",
                }
                for row in request
            ],
            "errors": [],
        }


def test_bound_nonproduction_handoff_uses_real_downstream_adapter(tmp_path):
    contracts = _fixture_contracts(tmp_path)
    config = _config(tmp_path, contracts)
    adapter = _FakeAdapter()

    result = _run_bound_nonproduction_handoff_contract_test(
        config=config,
        adapter=adapter,
        nonproduction_test_only=True,
    )

    assert result["status"] == "PASS"
    assert result["mode"] == "BOUND_NONPRODUCTION_HANDOFF_TEST_ONLY"
    assert result["record_count"] == 2
    handoff = result["handoff"]
    assert handoff["record_count"] == 2
    assert handoff["record_ids"] == ["t1", "t2"]
    assert handoff["primary_downstream_main_import_forbidden"] is True
    assert handoff["legacy_file_artifact_invocation_bound"] is False
    assert handoff["real_terminal_execution_allowed"] is False
    assert len(adapter.calls) == 1


def test_generic_injected_nonproduction_path_remains_test_only(tmp_path):
    contracts = _fixture_contracts(tmp_path)
    config = _config(tmp_path, contracts)
    adapter = _FakeAdapter()

    result = _run_injected_nonproduction_contract_test(
        config=config,
        adapter=adapter,
        downstream_runner=lambda artifacts, workplan: {
            "status": "PASS",
            "count": len(artifacts),
        },
        nonproduction_test_only=True,
    )

    assert result["production_execution_allowed"] is False
    assert result["artifact_count"] == 2


def test_injected_orchestration_requires_nonproduction_flag(tmp_path):
    contracts = _fixture_contracts(tmp_path)
    config = _config(tmp_path, contracts)

    with pytest.raises(ControlledTerminalOnlyError):
        _run_injected_nonproduction_contract_test(
            config=config,
            adapter=_FakeAdapter(),
            downstream_runner=lambda artifacts, workplan: {},
            nonproduction_test_only=False,
        )

    with pytest.raises(ControlledTerminalOnlyError):
        _run_bound_nonproduction_handoff_contract_test(
            config=config,
            adapter=_FakeAdapter(),
            nonproduction_test_only=False,
        )


def test_downstream_adapter_factory_binds_runtime_authority(tmp_path):
    contracts = _fixture_contracts(tmp_path)
    adapter = build_post_esmfold_downstream_adapter(
        project=contracts["project"],
        runtime_binding_authority_path=contracts["runtime_path"],
        runtime_binding_authority_sha256=contracts["runtime_sha"],
    )
    assert adapter.binding.binding_mode == "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER"
    assert adapter.binding.primary_downstream_main_import_forbidden is True


def test_resident_client_factory_is_bound_but_not_started(monkeypatch):
    events = []

    class FakeClient:
        def __init__(self, config):
            events.append(("init", config))

        def start(self):
            events.append(("start",))
            return self

        def health(self):
            events.append(("health",))
            return True

        def predict_records(self, records):
            events.append(("predict", list(records)))
            return {
                "protocol": PROTOCOL,
                "op": "predict_result",
                "status": "PASS",
                "results": [],
                "errors": [],
            }

        def close(self):
            events.append(("close",))

    monkeypatch.setattr(entry, "ESMFoldResidentWorkerClient", FakeClient)

    marker_config = object()
    adapter = build_run_scoped_resident_esmfold_adapter(marker_config)

    # Constructing the adapter must not start a process.
    assert events == []

    adapter.start_once()
    assert events[0] == ("init", marker_config)
    assert events[1] == ("start",)
    assert adapter.health_or_ready() is True
    adapter.close_owned_worker()
    assert ("close",) in events


def _cli_argv(tmp_path, contracts):
    return [
        "--project", str(contracts["project"]),
        "--terminal-workplan", str(contracts["workplan_path"]),
        "--terminal-workplan-sha256", contracts["workplan_sha"],
        "--binding-authority", str(contracts["binding_path"]),
        "--binding-authority-sha256", contracts["binding_sha"],
        "--entrypoint-contract-authority", str(contracts["entry_path"]),
        "--entrypoint-contract-authority-sha256", contracts["entry_sha"],
        "--runtime-binding-authority", str(contracts["runtime_path"]),
        "--runtime-binding-authority-sha256", contracts["runtime_sha"],
        "--esmfold-resident-worker-authority", str(contracts["worker_path"]),
        "--esmfold-resident-worker-authority-sha256", contracts["worker_sha"],
        "--external-output-root", str(tmp_path / "pdb"),
    ]


def test_cli_requires_contract_probe_only(tmp_path):
    contracts = _fixture_contracts(tmp_path)

    with pytest.raises(SystemExit) as exc:
        main(_cli_argv(tmp_path, contracts))

    assert exc.value.code == 2


def test_cli_contract_probe_writes_plan_only(tmp_path):
    contracts = _fixture_contracts(tmp_path)
    output = tmp_path / "plan.json"

    rc = main(
        _cli_argv(tmp_path, contracts)
        + [
            "--contract-probe-only",
            "--output-json", str(output),
        ]
    )

    assert rc == 0
    plan = json.loads(output.read_text())
    assert plan["record_count"] == 2
    assert plan["resident_client_factory_bound"] is True
    assert plan["post_esmfold_downstream_adapter_bound"] is True
    assert plan["legacy_file_artifact_invocation_bound"] is False
    assert plan["production_execution_allowed"] is False
    assert plan["esmfold_inference_executed"] is False
    assert not (tmp_path / "pdb").exists()


def test_entrypoint_source_binds_runtime_classes_without_enabling_execution():
    text = Path(entry.__file__).read_text(encoding="utf-8")

    required = (
        "ESMFoldResidentWorkerClient",
        "ESMFoldResidentWorkerConfig",
        "RunScopedESMFoldAdapter",
        "TerminalPostESMFoldDownstreamAdapter",
        "build_run_scoped_resident_esmfold_adapter",
        "build_post_esmfold_downstream_adapter",
        "--runtime-binding-authority",
        "--contract-probe-only",
    )
    for token in required:
        assert token in text

    forbidden = (
        "run_production_learning_cycle",
        "optimizer.step",
        ".backward(",
        "model_registry",
        "pkill",
        "killall",
        "fuser -k",
        "from scripts.data.cache_interleaved_zero_pass_terminal_evaluations import",
    )
    for token in forbidden:
        assert token not in text
PY

chmod 640 \
  "$STAGE_ROOT/$POST_ADAPTER_REL" \
  "$STAGE_ROOT/$POST_ADAPTER_TEST_REL" \
  "$STAGE_ROOT/$ENTRYPOINT_TEST_REL"
chmod 750 "$STAGE_ROOT/$ENTRYPOINT_REL"

for p in \
  "$STAGE_ROOT/$POST_ADAPTER_REL" \
  "$STAGE_ROOT/$POST_ADAPTER_TEST_REL" \
  "$STAGE_ROOT/$ENTRYPOINT_REL" \
  "$STAGE_ROOT/$ENTRYPOINT_TEST_REL"
do
  "$PYTHON" -m py_compile "$p" >>"$LOG" 2>&1 \
    || fail 121 "STAGED_PYTHON_COMPILE_FAILED:$p"
done

# ---------------------------------------------------------------------------
# Phase D. Atomic source install with exact rollback.
# ---------------------------------------------------------------------------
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
  local dst="$PROJECT/$rel"
  mkdir -p "$(dirname "$dst")"
  local tmp="${dst}.r41tmp.$$"
  cp "$src" "$tmp" || return 1
  mv -f "$tmp" "$dst" || return 1
}

for rel in \
  "$POST_ADAPTER_REL" \
  "$POST_ADAPTER_TEST_REL" \
  "$ENTRYPOINT_REL" \
  "$ENTRYPOINT_TEST_REL"
do
  if ! install_one "$rel"; then
    rollback
    fail 122 "SOURCE_INSTALL_FAILED_ROLLED_BACK:$rel"
  fi
done

chmod 640 "$POST_ADAPTER" "$POST_ADAPTER_TEST" "$ENTRYPOINT_TEST"
chmod 750 "$ENTRYPOINT"

# ---------------------------------------------------------------------------
# Phase E. Unit/regression tests. CUDA hidden; no model process.
# ---------------------------------------------------------------------------
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" -m pytest -q \
  "$POST_ADAPTER_TEST" \
  "$ENTRYPOINT_TEST" \
  "$BRIDGE_TEST" >>"$LOG" 2>&1 || rc=$?

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R41_UNIT_OR_REGRESSION_TESTS_FAILED_ROLLED_BACK"
fi

# ---------------------------------------------------------------------------
# Phase F. Real 41-record nonexecuting CLI probe with the R40_R1 authority.
# ---------------------------------------------------------------------------
rm -rf "$PROBE_ROOT"
mkdir -p "$PROBE_ROOT"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" "$ENTRYPOINT" \
  --project "$PROJECT" \
  --terminal-workplan "$REAL_WORKPLAN" \
  --terminal-workplan-sha256 "$REAL_WORKPLAN_SHA" \
  --binding-authority "$CORRECTED_BINDING" \
  --binding-authority-sha256 "$CORRECTED_BINDING_SHA" \
  --entrypoint-contract-authority "$ENTRYPOINT_AUTHORITY" \
  --entrypoint-contract-authority-sha256 "$ENTRYPOINT_AUTHORITY_SHA" \
  --runtime-binding-authority "$RUNTIME_BINDING_AUTHORITY" \
  --runtime-binding-authority-sha256 "$RUNTIME_BINDING_AUTHORITY_SHA" \
  --esmfold-resident-worker-authority "$ESMFOLD_AUTHORITY" \
  --esmfold-resident-worker-authority-sha256 "$ESMFOLD_AUTHORITY_SHA" \
  --external-output-root "$PROBE_ROOT/pdb" \
  --contract-probe-only \
  --output-json "$PROBE_REPORT" >>"$LOG" 2>&1 || rc=$?

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R41_REAL_WORKPLAN_NONEXECUTING_PROBE_FAILED_ROLLED_BACK"
fi

# ---------------------------------------------------------------------------
# Phase G. Postinstall immutable-state and source-safety audit.
# ---------------------------------------------------------------------------
rc=0
PROJECT="$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R40R1_REPORT" \
  "$RUNTIME_BINDING_AUTHORITY" "$RUNTIME_BINDING_AUTHORITY_SHA" \
  "$ENTRYPOINT_AUTHORITY" "$ENTRYPOINT_AUTHORITY_SHA" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$PRIMARY_DOWNSTREAM" "$PRIMARY_DOWNSTREAM_SHA" \
  "$PRODUCTION_RUNNER" "$PRODUCTION_RUNNER_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_TEST" "$POST_ADAPTER" "$POST_ADAPTER_TEST" \
  "$BACKUP_MANIFEST" "$PROBE_REPORT" \
  "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import sys
from pathlib import Path

(
    _,
    project_s, r40_s,
    runtime_auth_s, runtime_auth_sha,
    entry_auth_s, entry_auth_sha,
    corrected_s, corrected_sha,
    esmfold_auth_s, esmfold_auth_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    primary_s, primary_sha,
    production_runner_s, production_runner_sha,
    entrypoint_s, entrypoint_test_s, post_adapter_s, post_adapter_test_s,
    manifest_s, probe_s,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R40 = Path(r40_s).resolve()
RUNTIME_AUTH = Path(runtime_auth_s).resolve()
ENTRY_AUTH = Path(entry_auth_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD_AUTH = Path(esmfold_auth_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
PRIMARY = Path(primary_s).resolve()
PRODUCTION_RUNNER = Path(production_runner_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
ENTRYPOINT_TEST = Path(entrypoint_test_s).resolve()
POST_ADAPTER = Path(post_adapter_s).resolve()
POST_ADAPTER_TEST = Path(post_adapter_test_s).resolve()
MANIFEST = Path(manifest_s).resolve()
PROBE = Path(probe_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

probe = json.loads(PROBE.read_text(encoding="utf-8"))
manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
r40 = json.loads(R40.read_text(encoding="utf-8"))

for path, expected, label in (
    (RUNTIME_AUTH, runtime_auth_sha, "RUNTIME_AUTH"),
    (ENTRY_AUTH, entry_auth_sha, "ENTRY_AUTH"),
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD_AUTH, esmfold_auth_sha, "ESMFOLD_AUTHORITY"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (BRIDGE_TEST, bridge_test_sha, "BRIDGE_TEST"),
    (ADAPTER, adapter_sha, "RUN_SCOPED_ADAPTER"),
    (CLIENT, client_sha, "RESIDENT_CLIENT"),
    (WORKER, worker_sha, "RESIDENT_WORKER"),
    (PRIMARY, primary_sha, "PRIMARY_DOWNSTREAM"),
    (PRODUCTION_RUNNER, production_runner_sha, "PRODUCTION_RUNNER"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_CHANGED")

if probe.get("status") != "PASS":
    raise SystemExit("R41_PROBE_NOT_PASS")
if probe.get("mode") != "NONEXECUTING_CONTRACT_PROBE":
    raise SystemExit("R41_PROBE_MODE_DIFFERS")
if probe.get("record_count") != 41:
    raise SystemExit("R41_PROBE_RECORD_COUNT_DIFFERS")
if probe.get("resident_client_factory_bound") is not True:
    raise SystemExit("R41_PROBE_RESIDENT_FACTORY_NOT_BOUND")
if probe.get("post_esmfold_downstream_adapter_bound") is not True:
    raise SystemExit("R41_PROBE_DOWNSTREAM_ADAPTER_NOT_BOUND")
if probe.get("legacy_file_artifact_invocation_bound") is not False:
    raise SystemExit("R41_PROBE_LEGACY_INVOCATION_UNEXPECTEDLY_BOUND")
if probe.get("production_execution_allowed") is not False:
    raise SystemExit("R41_PROBE_EXECUTION_ALLOWED")
if probe.get("gpu_used") is not False:
    raise SystemExit("R41_PROBE_GPU_USED")
if probe.get("esmfold_model_loaded") is not False:
    raise SystemExit("R41_PROBE_MODEL_LOADED")
if probe.get("esmfold_inference_executed") is not False:
    raise SystemExit("R41_PROBE_INFERENCE_EXECUTED")
if probe.get("terminal_evaluation_started") is not False:
    raise SystemExit("R41_PROBE_TERMINAL_EVALUATION_STARTED")

pdb_paths = [Path(value) for value in probe.get("pdb_paths", [])]
if len(pdb_paths) != 41:
    raise SystemExit("R41_PROBE_PDB_PATH_COUNT_DIFFERS")
if any(path.exists() for path in pdb_paths):
    raise SystemExit("R41_NONEXECUTING_PROBE_WROTE_PDB")

entry_text = ENTRYPOINT.read_text(encoding="utf-8")
post_text = POST_ADAPTER.read_text(encoding="utf-8")

required_entry = (
    "ESMFoldResidentWorkerClient",
    "ESMFoldResidentWorkerConfig",
    "RunScopedESMFoldAdapter",
    "TerminalPostESMFoldDownstreamAdapter",
    "build_run_scoped_resident_esmfold_adapter",
    "build_post_esmfold_downstream_adapter",
    "--runtime-binding-authority",
    "--contract-probe-only",
)
for token in required_entry:
    if token not in entry_text:
        raise SystemExit(f"ENTRYPOINT_REQUIRED_TOKEN_MISSING:{token}")

required_post = (
    "RUNTIME_BINDING_CONTRACT",
    "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER",
    "load_terminal_post_esmfold_runtime_binding_authority",
    "build_nonexecuting_handoff_plan",
    "legacy_file_artifact_invocation_bound",
    "primary_downstream_main_import_forbidden",
)
for token in required_post:
    if token not in post_text:
        raise SystemExit(f"POST_ADAPTER_REQUIRED_TOKEN_MISSING:{token}")

for text_name, text in (
    ("ENTRYPOINT", entry_text),
    ("POST_ADAPTER", post_text),
):
    for forbidden in (
        "run_production_learning_cycle",
        "optimizer.step",
        ".backward(",
        "model_registry",
        "pkill",
        "killall",
        "fuser -k",
        "from scripts.data.cache_interleaved_zero_pass_terminal_evaluations import",
    ):
        if forbidden in text:
            raise SystemExit(f"{text_name}_FORBIDDEN_TOKEN:{forbidden}")

if "subprocess." in post_text:
    raise SystemExit("POST_ADAPTER_SUBPROCESS_PRESENT")

# Verify the entrypoint imports the client classes, but has no call site that
# starts a real worker from main()/CLI.  Only the factory function may call
# .start() through its backend_factory lambda.
tree = ast.parse(entry_text)
main_node = next(
    (
        node
        for node in tree.body
        if isinstance(node, ast.FunctionDef) and node.name == "main"
    ),
    None,
)
if main_node is None:
    raise SystemExit("ENTRYPOINT_MAIN_MISSING")
main_text = ast.get_source_segment(entry_text, main_node) or ""
for forbidden_runtime_call in (
    "start_once(",
    "predict_many_or_request(",
    "ESMFoldResidentWorkerClient(",
    "TerminalPostESMFoldDownstreamAdapter(",
):
    if forbidden_runtime_call in main_text:
        raise SystemExit(
            f"ENTRYPOINT_MAIN_RUNTIME_CALL_PRESENT:{forbidden_runtime_call}"
        )

entry_sha = sha(ENTRYPOINT)
entry_test_sha = sha(ENTRYPOINT_TEST)
post_sha = sha(POST_ADAPTER)
post_test_sha = sha(POST_ADAPTER_TEST)
manifest_sha = sha(MANIFEST)
probe_sha = sha(PROBE)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R41",
    "status": "PASS",
    "classification": (
        "R40_R1_RUNTIME_AUTHORITY_BOUND_THIN_POST_ESMFOLD_NONEXECUTING_"
        "FILE_ARTIFACT_HANDOFF_ADAPTER_IMPLEMENTED_AND_REAL_RUN_SCOPED_"
        "RESIDENT_CLIENT_FACTORY_BOUND_R39_ENTRYPOINT_UPDATED_DEDICATED_"
        "TESTS_AND_REAL_41_RECORD_NONEXECUTING_PROBE_PASS_REAL_EXECUTION_"
        "STILL_DISABLED_READY_FOR_EXACT_LEGACY_INVOCATION_AND_STATIC_"
        "TERMINAL_DEPENDENCY_AUDIT"
    ),
    "runtime_binding_authority_sha256": runtime_auth_sha,
    "entrypoint_contract_authority_sha256": entry_auth_sha,
    "corrected_binding_authority_sha256": corrected_sha,
    "esmfold_resident_worker_authority_sha256": esmfold_auth_sha,
    "real_workplan_sha256": workplan_sha,
    "entrypoint": str(ENTRYPOINT.relative_to(PROJECT)),
    "entrypoint_pre_sha256": next(
        rec["sha256"]
        for rec in manifest["targets"]
        if rec["path"] == str(ENTRYPOINT.relative_to(PROJECT))
    ),
    "entrypoint_post_sha256": entry_sha,
    "entrypoint_test": str(ENTRYPOINT_TEST.relative_to(PROJECT)),
    "entrypoint_test_pre_sha256": next(
        rec["sha256"]
        for rec in manifest["targets"]
        if rec["path"] == str(ENTRYPOINT_TEST.relative_to(PROJECT))
    ),
    "entrypoint_test_post_sha256": entry_test_sha,
    "post_esmfold_adapter": str(POST_ADAPTER.relative_to(PROJECT)),
    "post_esmfold_adapter_sha256": post_sha,
    "post_esmfold_adapter_test": str(POST_ADAPTER_TEST.relative_to(PROJECT)),
    "post_esmfold_adapter_test_sha256": post_test_sha,
    "backup_manifest": str(MANIFEST),
    "backup_manifest_sha256": manifest_sha,
    "nonexecuting_probe_report": str(PROBE),
    "nonexecuting_probe_report_sha256": probe_sha,
    "real_workplan_record_count": 41,
    "resident_client_factory_bound": True,
    "resident_client_started": False,
    "post_esmfold_downstream_adapter_bound": True,
    "post_esmfold_adapter_binding_mode":
        "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER",
    "primary_downstream_main_import_forbidden": True,
    "legacy_file_artifact_invocation_bound": False,
    "static_terminal_dependencies_bound": False,
    "real_terminal_execution_allowed": False,
    "first_real_smoke_allowed": False,
    "source_modified": True,
    "cache_modified": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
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
        "120F30E_R9F_C3_R8C13_R42_AUDIT_EXACT_LEGACY_FILE_ARTIFACT_"
        "INVOCATION_AND_STATIC_TERMINAL_DEPENDENCIES_BEFORE_FIRST_"
        "CONTROLLED_REAL_TERMINAL_ONLY_SMOKE"
    ),
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={result['classification']}",
        f"RUNTIME_BINDING_AUTHORITY_SHA256={runtime_auth_sha}",
        f"ENTRYPOINT_CONTRACT_AUTHORITY_SHA256={entry_auth_sha}",
        f"CORRECTED_BINDING_AUTHORITY_SHA256={corrected_sha}",
        f"ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256={esmfold_auth_sha}",
        f"REAL_WORKPLAN_SHA256={workplan_sha}",
        f"ENTRYPOINT={result['entrypoint']}",
        f"ENTRYPOINT_PRE_SHA256={result['entrypoint_pre_sha256']}",
        f"ENTRYPOINT_POST_SHA256={entry_sha}",
        f"ENTRYPOINT_TEST={result['entrypoint_test']}",
        f"ENTRYPOINT_TEST_PRE_SHA256={result['entrypoint_test_pre_sha256']}",
        f"ENTRYPOINT_TEST_POST_SHA256={entry_test_sha}",
        f"POST_ESMFOLD_ADAPTER={result['post_esmfold_adapter']}",
        f"POST_ESMFOLD_ADAPTER_SHA256={post_sha}",
        f"POST_ESMFOLD_ADAPTER_TEST={result['post_esmfold_adapter_test']}",
        f"POST_ESMFOLD_ADAPTER_TEST_SHA256={post_test_sha}",
        f"BACKUP_MANIFEST={MANIFEST}",
        f"BACKUP_MANIFEST_SHA256={manifest_sha}",
        f"NONEXECUTING_PROBE_REPORT={PROBE}",
        f"NONEXECUTING_PROBE_REPORT_SHA256={probe_sha}",
        "REAL_WORKPLAN_RECORD_COUNT=41",
        "RESIDENT_CLIENT_FACTORY_BOUND=true",
        "RESIDENT_CLIENT_STARTED=false",
        "POST_ESMFOLD_DOWNSTREAM_ADAPTER_BOUND=true",
        "POST_ESMFOLD_ADAPTER_BINDING_MODE=EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER",
        "PRIMARY_DOWNSTREAM_MAIN_IMPORT_FORBIDDEN=true",
        "LEGACY_FILE_ARTIFACT_INVOCATION_BOUND=false",
        "STATIC_TERMINAL_DEPENDENCIES_BOUND=false",
        "REAL_TERMINAL_EXECUTION_ALLOWED=false",
        "FIRST_REAL_SMOKE_ALLOWED=false",
        "SOURCE_MODIFIED=true",
        "CACHE_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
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
  fail "$rc" "R41_POSTINSTALL_VALIDATION_FAILED_ROLLED_BACK"
fi

grep -E \
'^(CLASSIFICATION|RUNTIME_BINDING_AUTHORITY_SHA256|ENTRYPOINT_CONTRACT_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY_SHA256|ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256|REAL_WORKPLAN_SHA256|ENTRYPOINT|ENTRYPOINT_PRE_SHA256|ENTRYPOINT_POST_SHA256|ENTRYPOINT_TEST|ENTRYPOINT_TEST_PRE_SHA256|ENTRYPOINT_TEST_POST_SHA256|POST_ESMFOLD_ADAPTER|POST_ESMFOLD_ADAPTER_SHA256|POST_ESMFOLD_ADAPTER_TEST|POST_ESMFOLD_ADAPTER_TEST_SHA256|BACKUP_MANIFEST|BACKUP_MANIFEST_SHA256|NONEXECUTING_PROBE_REPORT|NONEXECUTING_PROBE_REPORT_SHA256|REAL_WORKPLAN_RECORD_COUNT|RESIDENT_CLIENT_FACTORY_BOUND|RESIDENT_CLIENT_STARTED|POST_ESMFOLD_DOWNSTREAM_ADAPTER_BOUND|POST_ESMFOLD_ADAPTER_BINDING_MODE|PRIMARY_DOWNSTREAM_MAIN_IMPORT_FORBIDDEN|LEGACY_FILE_ARTIFACT_INVOCATION_BOUND|STATIC_TERMINAL_DEPENDENCIES_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|SOURCE_MODIFIED|CACHE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "PROBE_REPORT=${PROBE_REPORT}"
echo "LOG=${LOG}"
