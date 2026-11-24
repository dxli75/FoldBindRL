#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R39"
TMP_ROOT="/tmp/a_x"

R38R1_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R38_R1_pdb_injection_test_audit.json"
R38R1_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R38_R1_repair_precomputed_pdb_injection_and_test_evidence_audit.sh"
R38R1_SCRIPT_SHA="0b97d68d7d61fcc60d4b46130d5b8d20de01b05ab07b0ad086ade1b208063d4f"

ENTRYPOINT_AUTHORITY_SHA="ac2bba2e60ec0e61370e51f78ebf3c2ff4e69fdf3f99cbebd129bd95ecbf7b5f"
ENTRYPOINT_AUTHORITY="$PROJECT/cache/controlled_terminal_only_entrypoint_contract_authorities/${ENTRYPOINT_AUTHORITY_SHA}.json"

CORRECTED_BINDING_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_BINDING_SHA}.json"

ESMFOLD_AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTHORITY_SHA}.json"

BRIDGE="$PROJECT/src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"
BRIDGE_TEST="$PROJECT/tests/unit/runtime/test_terminal_esmfold_resident_bridge.py"
BRIDGE_TEST_SHA="9b954f55daa04583d8884c0327f343431c476c8b1775e8b3f3d6390651c38a43"

REAL_WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
REAL_WORKPLAN="$PROJECT/cache/terminal_workplans/${REAL_WORKPLAN_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"
CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"
WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"

PRODUCTION_RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py"
PRODUCTION_RUNNER_SHA="d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f"

ENTRYPOINT_REL="scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRYPOINT_TEST_REL="tests/unit/run/test_controlled_terminal_only_evaluation.py"
ENTRYPOINT="$PROJECT/$ENTRYPOINT_REL"
ENTRYPOINT_TEST="$PROJECT/$ENTRYPOINT_TEST_REL"

BACKUP_ROOT="${TMP_ROOT}/${STAGE}_source_backup"
BACKUP_MANIFEST="$BACKUP_ROOT/manifest.json"
STAGE_ROOT="${TMP_ROOT}/${STAGE}_staging"

PROBE_ROOT="${TMP_ROOT}/${STAGE}_nonexecuting_real_workplan_probe"
PROBE_REPORT="${TMP_ROOT}/${STAGE}_nonexecuting_real_workplan_probe.json"

REPORT="${TMP_ROOT}/${STAGE}_entrypoint_install.json"
DETAILS="${TMP_ROOT}/${STAGE}_entrypoint_install.txt"
LOG="${TMP_ROOT}/${STAGE}_entrypoint_install.log"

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
  "$R38R1_REPORT" "$R38R1_SCRIPT" \
  "$ENTRYPOINT_AUTHORITY" "$CORRECTED_BINDING" "$ESMFOLD_AUTHORITY" \
  "$BRIDGE" "$BRIDGE_TEST" "$REAL_WORKPLAN" "$PREEXEC" "$MINCFG" \
  "$ADAPTER" "$CLIENT" "$WORKER" "$PRODUCTION_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R38R1_SCRIPT" | grep -q "^${R38R1_SCRIPT_SHA}  " \
  || fail 120 "R38_R1_SCRIPT_SHA_DIFFERS"
sha256sum "$ENTRYPOINT_AUTHORITY" | grep -q "^${ENTRYPOINT_AUTHORITY_SHA}  " \
  || fail 120 "ENTRYPOINT_AUTHORITY_SHA_DIFFERS"
sha256sum "$CORRECTED_BINDING" | grep -q "^${CORRECTED_BINDING_SHA}  " \
  || fail 120 "CORRECTED_BINDING_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTHORITY" | grep -q "^${ESMFOLD_AUTHORITY_SHA}  " \
  || fail 120 "ESMFOLD_AUTHORITY_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " \
  || fail 120 "BRIDGE_SHA_DIFFERS"
sha256sum "$BRIDGE_TEST" | grep -q "^${BRIDGE_TEST_SHA}  " \
  || fail 120 "BRIDGE_TEST_SHA_DIFFERS"
sha256sum "$REAL_WORKPLAN" | grep -q "^${REAL_WORKPLAN_SHA}  " \
  || fail 120 "REAL_WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " \
  || fail 120 "PREEXEC_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " \
  || fail 120 "MINCFG_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "ADAPTER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"
sha256sum "$PRODUCTION_RUNNER" | grep -q "^${PRODUCTION_RUNNER_SHA}  " \
  || fail 120 "PRODUCTION_RUNNER_SHA_DIFFERS"

# ---------------------------------------------------------------------------
# Phase A. Exact preflight + target backup before source write.
# ---------------------------------------------------------------------------
rc=0
PROJECT="$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R38R1_REPORT" \
  "$ENTRYPOINT_AUTHORITY" "$ENTRYPOINT_AUTHORITY_SHA" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$PRODUCTION_RUNNER" "$PRODUCTION_RUNNER_SHA" \
  "$ENTRYPOINT_REL" "$ENTRYPOINT_TEST_REL" \
  "$BACKUP_ROOT" "$BACKUP_MANIFEST" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import shutil
import sys
from pathlib import Path

(
    _,
    project_s, r38r1_s,
    entry_auth_s, entry_auth_sha,
    corrected_s, corrected_sha,
    esmfold_auth_s, esmfold_auth_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    production_runner_s, production_runner_sha,
    entrypoint_rel, test_rel,
    backup_root_s, manifest_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R38R1 = Path(r38r1_s).resolve()
ENTRY_AUTH = Path(entry_auth_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD_AUTH = Path(esmfold_auth_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
PRODUCTION_RUNNER = Path(production_runner_s).resolve()
BACKUP_ROOT = Path(backup_root_s).resolve()
MANIFEST = Path(manifest_s).resolve()

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

r38 = json.loads(R38R1.read_text(encoding="utf-8"))
entry_auth = json.loads(ENTRY_AUTH.read_text(encoding="utf-8"))
corrected = json.loads(CORRECTED.read_text(encoding="utf-8"))
mincfg = json.loads(MINCFG.read_text(encoding="utf-8"))

if r38.get("status") != "PASS":
    raise SystemExit("R38_R1_NOT_PASS")
for key in (
    "precomputed_pdb_injection_ready",
    "test_contract_ready",
    "preexec_contract_ready",
    "production_runner_excluded",
    "contract_ready",
):
    if r38.get(key) is not True:
        raise SystemExit(f"R38_R1_REQUIRED_PROOF_FALSE:{key}")
if r38.get("blockers") != []:
    raise SystemExit("R38_R1_BLOCKERS_PRESENT")
if r38.get("post_esmfold_direct_esmfold_rerun_count") != 0:
    raise SystemExit("R38_R1_POST_ESMFOLD_RERUN_NOT_ZERO")
if r38.get("dedicated_r39_tests_required_before_execution") is not True:
    raise SystemExit("R38_R1_R39_TEST_REQUIREMENT_MISSING")
if r38.get("production_execution_allowed") is not False:
    raise SystemExit("R38_R1_PRODUCTION_EXECUTION_ALLOWED")

for path, expected, label in (
    (ENTRY_AUTH, entry_auth_sha, "ENTRY_AUTH"),
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD_AUTH, esmfold_auth_sha, "ESMFOLD_AUTHORITY"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (BRIDGE_TEST, bridge_test_sha, "BRIDGE_TEST"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
    (ADAPTER, adapter_sha, "ADAPTER"),
    (CLIENT, client_sha, "CLIENT"),
    (WORKER, worker_sha, "WORKER"),
    (PRODUCTION_RUNNER, production_runner_sha, "PRODUCTION_RUNNER"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_SHA_DIFFERS")

if entry_auth.get("contract") != "controlled-terminal-only-entrypoint-contract-v1":
    raise SystemExit("ENTRYPOINT_AUTHORITY_CONTRACT_DIFFERS")
if entry_auth.get("production_execution_allowed_yet") is not False:
    raise SystemExit("ENTRYPOINT_AUTHORITY_ALREADY_ALLOWS_EXECUTION")
if entry_auth.get("dedicated_r39_tests_required_before_execution") is not True:
    raise SystemExit("ENTRYPOINT_AUTHORITY_R39_TEST_REQUIREMENT_MISSING")
if entry_auth.get("entrypoint_target") != entrypoint_rel:
    raise SystemExit("ENTRYPOINT_AUTHORITY_TARGET_DIFFERS")
if entry_auth.get("entrypoint_test_target") != test_rel:
    raise SystemExit("ENTRYPOINT_AUTHORITY_TEST_TARGET_DIFFERS")
if entry_auth.get("corrected_binding_authority_sha256") != corrected_sha:
    raise SystemExit("ENTRYPOINT_AUTHORITY_BINDING_SHA_DIFFERS")
if entry_auth.get("esmfold_resident_worker_authority_sha256") != esmfold_auth_sha:
    raise SystemExit("ENTRYPOINT_AUTHORITY_ESMFOLD_SHA_DIFFERS")
if entry_auth.get("resident_bridge_sha256") != bridge_sha:
    raise SystemExit("ENTRYPOINT_AUTHORITY_BRIDGE_SHA_DIFFERS")
if entry_auth.get("terminal_subchain_preexecution_authority_sha256") != preexec_sha:
    raise SystemExit("ENTRYPOINT_AUTHORITY_PREEXEC_SHA_DIFFERS")
if entry_auth.get("minimal_terminal_config_authority_sha256") != mincfg_sha:
    raise SystemExit("ENTRYPOINT_AUTHORITY_MINCFG_SHA_DIFFERS")

if corrected.get("contract") != "terminal-esmfold-resident-binding-authority-v2":
    raise SystemExit("CORRECTED_BINDING_CONTRACT_DIFFERS")
if corrected.get("execution_allowed_yet") is not False:
    raise SystemExit("CORRECTED_BINDING_ALREADY_EXECUTING")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise SystemExit("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if mincfg.get("whole_learning_cycle_config_required") is not False:
    raise SystemExit("MINCFG_WHOLE_CONFIG_REQUIRED")
if mincfg.get("implicit_config_inheritance_allowed") is not False:
    raise SystemExit("MINCFG_IMPLICIT_CONFIG_ALLOWED")

BACKUP_ROOT.mkdir(parents=True, exist_ok=True)

targets = []
for rel in (entrypoint_rel, test_rel):
    target = PROJECT / rel
    rec = {
        "path": rel,
        "existed": target.is_file(),
        "sha256": sha(target) if target.is_file() else None,
        "backup_path": None,
    }
    if target.is_file():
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
        ENTRY_AUTH,
        CORRECTED,
        ESMFOLD_AUTH,
        BRIDGE,
        BRIDGE_TEST,
        WORKPLAN,
        PREEXEC,
        MINCFG,
        ADAPTER,
        CLIENT,
        WORKER,
        PRODUCTION_RUNNER,
    )
]

MANIFEST.write_text(
    json.dumps(
        {
            "stage": "120F30E_R9F_C3_R8C13_R39",
            "targets": targets,
            "readonly_dependencies": readonly,
        },
        indent=2,
        sort_keys=True,
    ) + "\n",
    encoding="utf-8",
)

print("R39_PREFLIGHT_READY=true")
print(f"BACKUP_MANIFEST={MANIFEST}")
PY

[ "$rc" -eq 0 ] || fail "$rc" "R39_PREFLIGHT_OR_BACKUP_FAILED"

# ---------------------------------------------------------------------------
# Phase B. Stage minimal nonproduction terminal-only entrypoint + tests.
# ---------------------------------------------------------------------------
mkdir -p \
  "$STAGE_ROOT/scripts/run" \
  "$STAGE_ROOT/tests/unit/run"

cat >"$STAGE_ROOT/$ENTRYPOINT_REL" <<'PY'
#!/usr/bin/env python3
"""Controlled terminal-only evaluation entrypoint.

R39 establishes the orchestration boundary but intentionally does not enable
production execution.  The CLI is contract-probe-only until a later stage binds
the exact downstream post-ESMFold runner and explicitly promotes the entrypoint
contract from ``production_execution_allowed_yet=false``.

The production path is therefore split:

1. R39: authority validation, real-workplan normalization, destination planning,
   and injected nonproduction orchestration tests;
2. later stage: bind the exact precomputed-PDB downstream evaluator and perform a
   controlled real terminal smoke.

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

from foldbindrl.runtime.terminal_esmfold_resident_bridge import (
    TerminalESMFoldResidentArtifact,
    TerminalESMFoldResidentBridge,
    TerminalESMFoldWorkplanBinding,
    load_terminal_esmfold_resident_binding_authority,
    normalize_workplan_records,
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
            "R39 requires a non-executing entrypoint authority"
        )
    if document.get(
        "dedicated_r39_tests_required_before_execution"
    ) is not True:
        raise ControlledTerminalOnlyError(
            "entrypoint authority does not require dedicated R39 tests"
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


def build_nonexecuting_terminal_only_plan(
    config: ControlledTerminalOnlyProbeConfig,
) -> dict[str, Any]:
    """Validate all frozen authorities and build a no-write, no-model plan."""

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
        "esmfold_resident_worker_authority_sha256":
            config.esmfold_resident_worker_authority_sha256,
        "terminal_workplan_sha256": config.terminal_workplan_sha256,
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
    """Exercise orchestration with injected fakes only.

    This private helper intentionally has no resident-client factory and no
    downstream production binding.  It exists solely so R39 unit tests can prove
    ordering and handoff semantics before any real execution is enabled.
    """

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


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Controlled terminal-only evaluation entrypoint. "
            "R39 supports contract probe only; production execution remains disabled."
        )
    )
    parser.add_argument("--project", required=True)
    parser.add_argument("--terminal-workplan", required=True)
    parser.add_argument("--terminal-workplan-sha256", required=True)
    parser.add_argument("--binding-authority", required=True)
    parser.add_argument("--binding-authority-sha256", required=True)
    parser.add_argument("--entrypoint-contract-authority", required=True)
    parser.add_argument("--entrypoint-contract-authority-sha256", required=True)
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
            "R39 production execution is disabled; use --contract-probe-only"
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
from scripts.run.run_controlled_terminal_only_evaluation import (
    ControlledTerminalOnlyError,
    ControlledTerminalOnlyProbeConfig,
    _run_injected_nonproduction_contract_test,
    build_nonexecuting_terminal_only_plan,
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
        "binding_path": binding_path,
        "binding_sha": binding_sha,
        "worker_path": worker_path,
        "worker_sha": worker_sha,
        "entry_path": entry_path,
        "entry_sha": entry_sha,
        "workplan_path": workplan_path,
        "workplan_sha": workplan_sha,
    }


def _config(tmp_path, contracts):
    return ControlledTerminalOnlyProbeConfig(
        project=tmp_path,
        terminal_workplan_path=contracts["workplan_path"],
        terminal_workplan_sha256=contracts["workplan_sha"],
        binding_authority_path=contracts["binding_path"],
        binding_authority_sha256=contracts["binding_sha"],
        entrypoint_contract_authority_path=contracts["entry_path"],
        entrypoint_contract_authority_sha256=contracts["entry_sha"],
        esmfold_resident_worker_authority_path=contracts["worker_path"],
        esmfold_resident_worker_authority_sha256=contracts["worker_sha"],
        external_output_root=tmp_path / "pdb",
    )


def test_nonexecuting_plan_maps_external_root_without_writes(tmp_path):
    contracts = _fixture_contracts(tmp_path)
    config = _config(tmp_path, contracts)

    plan = build_nonexecuting_terminal_only_plan(config)

    assert plan["status"] == "PASS"
    assert plan["mode"] == "NONEXECUTING_CONTRACT_PROBE"
    assert plan["record_count"] == 2
    assert plan["record_ids"] == ["t1", "t2"]
    assert plan["pdb_paths"] == [
        str(tmp_path / "pdb/t1.pdb"),
        str(tmp_path / "pdb/t2.pdb"),
    ]
    assert plan["production_execution_allowed"] is False
    assert plan["gpu_used"] is False
    assert plan["esmfold_model_loaded"] is False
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
            "request_id": "r39-test",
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


def test_injected_nonproduction_orchestration_hands_pdb_artifacts_downstream(tmp_path):
    contracts = _fixture_contracts(tmp_path)
    config = _config(tmp_path, contracts)
    adapter = _FakeAdapter()
    seen = {}

    def downstream_runner(artifacts, workplan):
        seen["ids"] = [artifact.record_id for artifact in artifacts]
        seen["paths"] = [artifact.pdb_path for artifact in artifacts]
        seen["workplan"] = workplan
        assert all(path.is_file() for path in seen["paths"])
        return {"status": "PASS", "received": len(artifacts)}

    result = _run_injected_nonproduction_contract_test(
        config=config,
        adapter=adapter,
        downstream_runner=downstream_runner,
        nonproduction_test_only=True,
    )

    assert result["status"] == "PASS"
    assert result["mode"] == "INJECTED_NONPRODUCTION_TEST_ONLY"
    assert result["record_count"] == 2
    assert result["artifact_count"] == 2
    assert result["record_ids"] == ["t1", "t2"]
    assert result["production_execution_allowed"] is False
    assert len(adapter.calls) == 1
    assert adapter.calls[0] == [
        {"record_id": "t1", "sequence": "ACDE"},
        {"record_id": "t2", "sequence": "FGHI"},
    ]
    assert seen["ids"] == ["t1", "t2"]
    assert seen["paths"] == [
        tmp_path / "pdb/t1.pdb",
        tmp_path / "pdb/t2.pdb",
    ]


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


def test_cli_requires_contract_probe_only(tmp_path):
    contracts = _fixture_contracts(tmp_path)

    argv = [
        "--project", str(tmp_path),
        "--terminal-workplan", str(contracts["workplan_path"]),
        "--terminal-workplan-sha256", contracts["workplan_sha"],
        "--binding-authority", str(contracts["binding_path"]),
        "--binding-authority-sha256", contracts["binding_sha"],
        "--entrypoint-contract-authority", str(contracts["entry_path"]),
        "--entrypoint-contract-authority-sha256", contracts["entry_sha"],
        "--esmfold-resident-worker-authority", str(contracts["worker_path"]),
        "--esmfold-resident-worker-authority-sha256", contracts["worker_sha"],
        "--external-output-root", str(tmp_path / "pdb"),
    ]

    with pytest.raises(SystemExit) as exc:
        main(argv)

    assert exc.value.code == 2


def test_cli_contract_probe_writes_plan_only(tmp_path):
    contracts = _fixture_contracts(tmp_path)
    output = tmp_path / "plan.json"

    rc = main([
        "--project", str(tmp_path),
        "--terminal-workplan", str(contracts["workplan_path"]),
        "--terminal-workplan-sha256", contracts["workplan_sha"],
        "--binding-authority", str(contracts["binding_path"]),
        "--binding-authority-sha256", contracts["binding_sha"],
        "--entrypoint-contract-authority", str(contracts["entry_path"]),
        "--entrypoint-contract-authority-sha256", contracts["entry_sha"],
        "--esmfold-resident-worker-authority", str(contracts["worker_path"]),
        "--esmfold-resident-worker-authority-sha256", contracts["worker_sha"],
        "--external-output-root", str(tmp_path / "pdb"),
        "--contract-probe-only",
        "--output-json", str(output),
    ])

    assert rc == 0
    plan = json.loads(output.read_text())
    assert plan["record_count"] == 2
    assert plan["production_execution_allowed"] is False
    assert plan["esmfold_inference_executed"] is False
    assert not (tmp_path / "pdb").exists()


def test_source_has_no_production_side_effects():
    import scripts.run.run_controlled_terminal_only_evaluation as mod

    text = Path(mod.__file__).read_text(encoding="utf-8")
    forbidden = (
        "run_production_learning_cycle",
        "optimizer.step",
        ".backward(",
        "model_registry",
        "subprocess.",
        "pkill",
        "killall",
        "fuser -k",
    )
    for token in forbidden:
        assert token not in text

    # These words may appear in the explanatory docstring/error contracts, but
    # no import/call surface may bind the prohibited systems.
    tree = __import__("ast").parse(text)
    names = {
        node.id
        for node in __import__("ast").walk(tree)
        if isinstance(node, __import__("ast").Name)
    }
    assert "train" not in names
    assert "promote" not in names
    assert "backup" not in names
PY

chmod 750 "$STAGE_ROOT/$ENTRYPOINT_REL"
chmod 640 "$STAGE_ROOT/$ENTRYPOINT_TEST_REL"

for p in "$STAGE_ROOT/$ENTRYPOINT_REL" "$STAGE_ROOT/$ENTRYPOINT_TEST_REL"; do
  "$PYTHON" -m py_compile "$p" >>"$LOG" 2>&1 \
    || fail 121 "STAGED_PYTHON_COMPILE_FAILED:$p"
done

# ---------------------------------------------------------------------------
# Phase C. Atomic install + rollback.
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
  local tmp="${dst}.r39tmp.$$"
  cp "$src" "$tmp" || return 1
  mv -f "$tmp" "$dst" || return 1
}

if ! install_one "$ENTRYPOINT_REL"; then
  rollback
  fail 122 "ENTRYPOINT_INSTALL_FAILED_ROLLED_BACK"
fi
if ! install_one "$ENTRYPOINT_TEST_REL"; then
  rollback
  fail 122 "ENTRYPOINT_TEST_INSTALL_FAILED_ROLLED_BACK"
fi

chmod 750 "$ENTRYPOINT"
chmod 640 "$ENTRYPOINT_TEST"

# ---------------------------------------------------------------------------
# Phase D. Dedicated R39 unit tests, CUDA hidden.
# ---------------------------------------------------------------------------
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" -m pytest -q "$ENTRYPOINT_TEST" >>"$LOG" 2>&1 || rc=$?

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R39_ENTRYPOINT_UNIT_TESTS_FAILED_ROLLED_BACK"
fi

# ---------------------------------------------------------------------------
# Phase E. Real 41-record nonexecuting CLI contract probe.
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
  --esmfold-resident-worker-authority "$ESMFOLD_AUTHORITY" \
  --esmfold-resident-worker-authority-sha256 "$ESMFOLD_AUTHORITY_SHA" \
  --external-output-root "$PROBE_ROOT/pdb" \
  --contract-probe-only \
  --output-json "$PROBE_REPORT" >>"$LOG" 2>&1 || rc=$?

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R39_REAL_WORKPLAN_CLI_PROBE_FAILED_ROLLED_BACK"
fi

# ---------------------------------------------------------------------------
# Phase F. Postinstall static/immutable validation and final report.
# ---------------------------------------------------------------------------
rc=0
PROJECT="$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R38R1_REPORT" \
  "$ENTRYPOINT_AUTHORITY" "$ENTRYPOINT_AUTHORITY_SHA" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$PRODUCTION_RUNNER" "$PRODUCTION_RUNNER_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_TEST" \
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
    project_s, r38_s,
    entry_auth_s, entry_auth_sha,
    corrected_s, corrected_sha,
    esmfold_auth_s, esmfold_auth_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    production_runner_s, production_runner_sha,
    entrypoint_s, entrypoint_test_s,
    manifest_s, probe_s,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R38 = Path(r38_s).resolve()
ENTRY_AUTH = Path(entry_auth_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD_AUTH = Path(esmfold_auth_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
PRODUCTION_RUNNER = Path(production_runner_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
ENTRYPOINT_TEST = Path(entrypoint_test_s).resolve()
MANIFEST = Path(manifest_s).resolve()
PROBE = Path(probe_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

r38 = json.loads(R38.read_text(encoding="utf-8"))
probe = json.loads(PROBE.read_text(encoding="utf-8"))
manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))

for path, expected, label in (
    (ENTRY_AUTH, entry_auth_sha, "ENTRY_AUTH"),
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD_AUTH, esmfold_auth_sha, "ESMFOLD_AUTHORITY"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (BRIDGE_TEST, bridge_test_sha, "BRIDGE_TEST"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
    (ADAPTER, adapter_sha, "ADAPTER"),
    (CLIENT, client_sha, "CLIENT"),
    (WORKER, worker_sha, "WORKER"),
    (PRODUCTION_RUNNER, production_runner_sha, "PRODUCTION_RUNNER"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_CHANGED")

if probe.get("status") != "PASS":
    raise SystemExit("R39_PROBE_NOT_PASS")
if probe.get("mode") != "NONEXECUTING_CONTRACT_PROBE":
    raise SystemExit("R39_PROBE_MODE_DIFFERS")
if probe.get("record_count") != 41:
    raise SystemExit("R39_PROBE_RECORD_COUNT_DIFFERS")
if probe.get("production_execution_allowed") is not False:
    raise SystemExit("R39_PROBE_EXECUTION_ALLOWED")
if probe.get("gpu_used") is not False:
    raise SystemExit("R39_PROBE_GPU_USED")
if probe.get("esmfold_model_loaded") is not False:
    raise SystemExit("R39_PROBE_MODEL_LOADED")
if probe.get("esmfold_inference_executed") is not False:
    raise SystemExit("R39_PROBE_INFERENCE_EXECUTED")
if probe.get("terminal_evaluation_started") is not False:
    raise SystemExit("R39_PROBE_TERMINAL_EVALUATION_STARTED")

pdb_paths = [Path(value) for value in probe.get("pdb_paths", [])]
if len(pdb_paths) != 41:
    raise SystemExit("R39_PROBE_PDB_PATH_COUNT_DIFFERS")
if any(path.exists() for path in pdb_paths):
    raise SystemExit("R39_NONEXECUTING_PROBE_WROTE_PDB")

entry_text = ENTRYPOINT.read_text(encoding="utf-8")
tree = ast.parse(entry_text)

for forbidden in (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "model_registry",
    "subprocess.",
    "pkill",
    "killall",
    "fuser -k",
):
    if forbidden in entry_text:
        raise SystemExit(f"ENTRYPOINT_FORBIDDEN_TOKEN:{forbidden}")

imports = []
for node in ast.walk(tree):
    if isinstance(node, ast.Import):
        imports.extend(alias.name for alias in node.names)
    elif isinstance(node, ast.ImportFrom):
        if node.module:
            imports.append(node.module)

for forbidden_import in (
    "foldbindrl.training",
    "foldbindrl.mcts.native_terminal_backup",
    "foldbindrl.releases",
):
    if any(name.startswith(forbidden_import) for name in imports):
        raise SystemExit(f"ENTRYPOINT_FORBIDDEN_IMPORT:{forbidden_import}")

required_tokens = (
    "ControlledTerminalOnlyProbeConfig",
    "build_nonexecuting_terminal_only_plan",
    "load_controlled_terminal_only_entrypoint_contract_authority",
    "_run_injected_nonproduction_contract_test",
    "--contract-probe-only",
    "production_execution_allowed",
)
for token in required_tokens:
    if token not in entry_text:
        raise SystemExit(f"ENTRYPOINT_REQUIRED_TOKEN_MISSING:{token}")

test_text = ENTRYPOINT_TEST.read_text(encoding="utf-8")
required_tests = (
    "test_nonexecuting_plan_maps_external_root_without_writes",
    "test_injected_nonproduction_orchestration_hands_pdb_artifacts_downstream",
    "test_cli_requires_contract_probe_only",
    "test_cli_contract_probe_writes_plan_only",
    "test_source_has_no_production_side_effects",
)
for token in required_tests:
    if token not in test_text:
        raise SystemExit(f"ENTRYPOINT_TEST_MISSING:{token}")

entry_sha = sha(ENTRYPOINT)
test_sha = sha(ENTRYPOINT_TEST)
manifest_sha = sha(MANIFEST)
probe_sha = sha(PROBE)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R39",
    "status": "PASS",
    "classification": (
        "MINIMAL_CONTROLLED_TERMINAL_ONLY_ENTRYPOINT_IMPLEMENTED_AUTHORITY_"
        "BOUND_AND_DEDICATED_R39_UNIT_TESTED_REAL_41_RECORD_WORKPLAN_"
        "NONEXECUTING_CLI_PROBE_PASS_PRODUCTION_EXECUTION_STILL_DISABLED_"
        "READY_FOR_EXACT_DOWNSTREAM_RUNNER_BINDING_AUDIT"
    ),
    "entrypoint_contract_authority_sha256": entry_auth_sha,
    "corrected_binding_authority_sha256": corrected_sha,
    "esmfold_resident_worker_authority_sha256": esmfold_auth_sha,
    "resident_bridge_sha256": bridge_sha,
    "real_workplan_sha256": workplan_sha,
    "entrypoint": str(ENTRYPOINT.relative_to(PROJECT)),
    "entrypoint_sha256": entry_sha,
    "entrypoint_test": str(ENTRYPOINT_TEST.relative_to(PROJECT)),
    "entrypoint_test_sha256": test_sha,
    "backup_manifest": str(MANIFEST),
    "backup_manifest_sha256": manifest_sha,
    "nonexecuting_probe_report": str(PROBE),
    "nonexecuting_probe_report_sha256": probe_sha,
    "dedicated_r39_tests_pass": True,
    "real_workplan_nonexecuting_probe_pass": True,
    "real_workplan_record_count": 41,
    "real_workplan_destination_count": 41,
    "entrypoint_created": True,
    "entrypoint_contract_probe_only": True,
    "production_downstream_runner_bound": False,
    "resident_client_factory_bound": False,
    "production_execution_allowed": False,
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
        "120F30E_R9F_C3_R8C13_R40_AUDIT_EXACT_POST_ESMFOLD_DOWNSTREAM_"
        "RUNNER_BINDING_AND_RUN_SCOPED_RESIDENT_CLIENT_FACTORY_BEFORE_"
        "FIRST_CONTROLLED_REAL_TERMINAL_ONLY_SMOKE"
    ),
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={result['classification']}",
        f"ENTRYPOINT_CONTRACT_AUTHORITY_SHA256={entry_auth_sha}",
        f"CORRECTED_BINDING_AUTHORITY_SHA256={corrected_sha}",
        f"ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256={esmfold_auth_sha}",
        f"RESIDENT_BRIDGE_SHA256={bridge_sha}",
        f"REAL_WORKPLAN_SHA256={workplan_sha}",
        f"ENTRYPOINT={result['entrypoint']}",
        f"ENTRYPOINT_SHA256={entry_sha}",
        f"ENTRYPOINT_TEST={result['entrypoint_test']}",
        f"ENTRYPOINT_TEST_SHA256={test_sha}",
        f"BACKUP_MANIFEST={MANIFEST}",
        f"BACKUP_MANIFEST_SHA256={manifest_sha}",
        f"NONEXECUTING_PROBE_REPORT={PROBE}",
        f"NONEXECUTING_PROBE_REPORT_SHA256={probe_sha}",
        "DEDICATED_R39_TESTS_PASS=true",
        "REAL_WORKPLAN_NONEXECUTING_PROBE_PASS=true",
        "REAL_WORKPLAN_RECORD_COUNT=41",
        "REAL_WORKPLAN_DESTINATION_COUNT=41",
        "ENTRYPOINT_CREATED=true",
        "ENTRYPOINT_CONTRACT_PROBE_ONLY=true",
        "PRODUCTION_DOWNSTREAM_RUNNER_BOUND=false",
        "RESIDENT_CLIENT_FACTORY_BOUND=false",
        "PRODUCTION_EXECUTION_ALLOWED=false",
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
  fail "$rc" "R39_POSTINSTALL_VALIDATION_FAILED_ROLLED_BACK"
fi

grep -E \
'^(CLASSIFICATION|ENTRYPOINT_CONTRACT_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY_SHA256|ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256|RESIDENT_BRIDGE_SHA256|REAL_WORKPLAN_SHA256|ENTRYPOINT|ENTRYPOINT_SHA256|ENTRYPOINT_TEST|ENTRYPOINT_TEST_SHA256|BACKUP_MANIFEST|BACKUP_MANIFEST_SHA256|NONEXECUTING_PROBE_REPORT|NONEXECUTING_PROBE_REPORT_SHA256|DEDICATED_R39_TESTS_PASS|REAL_WORKPLAN_NONEXECUTING_PROBE_PASS|REAL_WORKPLAN_RECORD_COUNT|REAL_WORKPLAN_DESTINATION_COUNT|ENTRYPOINT_CREATED|ENTRYPOINT_CONTRACT_PROBE_ONLY|PRODUCTION_DOWNSTREAM_RUNNER_BOUND|RESIDENT_CLIENT_FACTORY_BOUND|PRODUCTION_EXECUTION_ALLOWED|SOURCE_MODIFIED|CACHE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "PROBE_REPORT=${PROBE_REPORT}"
echo "LOG=${LOG}"
