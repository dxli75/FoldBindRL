#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R43"
TMP_ROOT="/tmp/a_x"

R42_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R42_legacy_invocation_static_dependencies.json"
R42_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R42_audit_exact_legacy_file_artifact_invocation_and_static_terminal_dependencies.sh"
R42_SCRIPT_SHA="74a42441afb3be1eb145b5338ddfaf557e91b632751d13f2b784f32f6c32366b"

LEGACY_AUTH_SHA="cc8c9c2950979c0074efb6d23391c7de6be6ff3bcbccea222e0bc40c86c5ed72"
LEGACY_AUTH="$PROJECT/cache/controlled_terminal_only_legacy_invocation_authorities/${LEGACY_AUTH_SHA}.json"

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

ENTRYPOINT_REL="scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRYPOINT="$PROJECT/$ENTRYPOINT_REL"
ENTRYPOINT_PRE_SHA="b264a7ce76d31aa43da32a02736a3348d24affd75e1ad875d0c9bbb2bf51628e"

ENTRYPOINT_TEST_REL="tests/unit/run/test_controlled_terminal_only_evaluation.py"
ENTRYPOINT_TEST="$PROJECT/$ENTRYPOINT_TEST_REL"
ENTRYPOINT_TEST_PRE_SHA="d77e457df7018d765e920c35c117837fcfc77335115346fc7196aeecfc6deb97"

POST_ADAPTER_REL="src/foldbindrl/runtime/terminal_post_esmfold_downstream_adapter.py"
POST_ADAPTER="$PROJECT/$POST_ADAPTER_REL"
POST_ADAPTER_PRE_SHA="1f484c54b58de39726afc131c9f197de9f67dba0ae82b5c7692804403f71747e"

POST_ADAPTER_TEST_REL="tests/unit/runtime/test_terminal_post_esmfold_downstream_adapter.py"
POST_ADAPTER_TEST="$PROJECT/$POST_ADAPTER_TEST_REL"
POST_ADAPTER_TEST_PRE_SHA="21531bedb73e0d5748d75be283fcb47774f644755550f1cb68366b6c57cd0af4"

BRIDGE="$PROJECT/src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"
ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"
CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"
WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"

PRIMARY_REL="scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
PRIMARY="$PROJECT/$PRIMARY_REL"
PRIMARY_SHA="8ec703d5197fcfe3ea270d8d3dd7be9f6567c616cea7ddf204fa00630377b2fc"

BACKUP_ROOT="${TMP_ROOT}/${STAGE}_source_backup"
BACKUP_MANIFEST="$BACKUP_ROOT/manifest.json"
STAGE_ROOT="${TMP_ROOT}/${STAGE}_staging"

PROBE_ROOT="${TMP_ROOT}/${STAGE}_nonexecuting_legacy_invocation_probe"
PROBE_REPORT="${TMP_ROOT}/${STAGE}_nonexecuting_legacy_invocation_probe.json"

REPORT="${TMP_ROOT}/${STAGE}_legacy_binding_install.json"
DETAILS="${TMP_ROOT}/${STAGE}_legacy_binding_install.txt"
LOG="${TMP_ROOT}/${STAGE}_legacy_binding_install.log"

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
  "$R42_REPORT" "$R42_SCRIPT" "$LEGACY_AUTH" \
  "$RUNTIME_BINDING_AUTHORITY" "$ENTRYPOINT_AUTHORITY" \
  "$CORRECTED_BINDING" "$ESMFOLD_AUTHORITY" "$REAL_WORKPLAN" \
  "$ENTRYPOINT" "$ENTRYPOINT_TEST" "$POST_ADAPTER" "$POST_ADAPTER_TEST" \
  "$BRIDGE" "$ADAPTER" "$CLIENT" "$WORKER" "$PRIMARY"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R42_SCRIPT" | grep -q "^${R42_SCRIPT_SHA}  " \
  || fail 120 "R42_SCRIPT_SHA_DIFFERS"
sha256sum "$LEGACY_AUTH" | grep -q "^${LEGACY_AUTH_SHA}  " \
  || fail 120 "LEGACY_AUTH_SHA_DIFFERS"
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
sha256sum "$ENTRYPOINT" | grep -q "^${ENTRYPOINT_PRE_SHA}  " \
  || fail 120 "ENTRYPOINT_PRE_SHA_DIFFERS"
sha256sum "$ENTRYPOINT_TEST" | grep -q "^${ENTRYPOINT_TEST_PRE_SHA}  " \
  || fail 120 "ENTRYPOINT_TEST_PRE_SHA_DIFFERS"
sha256sum "$POST_ADAPTER" | grep -q "^${POST_ADAPTER_PRE_SHA}  " \
  || fail 120 "POST_ADAPTER_PRE_SHA_DIFFERS"
sha256sum "$POST_ADAPTER_TEST" | grep -q "^${POST_ADAPTER_TEST_PRE_SHA}  " \
  || fail 120 "POST_ADAPTER_TEST_PRE_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " \
  || fail 120 "BRIDGE_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "RUN_SCOPED_ADAPTER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "RESIDENT_CLIENT_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "RESIDENT_WORKER_SHA_DIFFERS"
sha256sum "$PRIMARY" | grep -q "^${PRIMARY_SHA}  " \
  || fail 120 "PRIMARY_DOWNSTREAM_SHA_DIFFERS"

# ---------------------------------------------------------------------------
# Phase A. Exact authority/source preflight and byte-identical backup.
# ---------------------------------------------------------------------------
rc=0
PROJECT="$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R42_REPORT" \
  "$LEGACY_AUTH" "$LEGACY_AUTH_SHA" \
  "$RUNTIME_BINDING_AUTHORITY" "$RUNTIME_BINDING_AUTHORITY_SHA" \
  "$ENTRYPOINT_AUTHORITY" "$ENTRYPOINT_AUTHORITY_SHA" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_PRE_SHA" "$ENTRYPOINT_TEST" "$ENTRYPOINT_TEST_PRE_SHA" \
  "$POST_ADAPTER" "$POST_ADAPTER_PRE_SHA" "$POST_ADAPTER_TEST" "$POST_ADAPTER_TEST_PRE_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$ADAPTER" "$ADAPTER_SHA" \
  "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$PRIMARY" "$PRIMARY_SHA" \
  "$BACKUP_ROOT" "$BACKUP_MANIFEST" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import shutil
import sys
from pathlib import Path

(
    _,
    project_s, r42_s,
    legacy_s, legacy_sha,
    runtime_s, runtime_sha,
    entry_auth_s, entry_auth_sha,
    corrected_s, corrected_sha,
    esmfold_s, esmfold_sha,
    workplan_s, workplan_sha,
    entrypoint_s, entrypoint_sha, entrypoint_test_s, entrypoint_test_sha,
    post_s, post_sha, post_test_s, post_test_sha,
    bridge_s, bridge_sha, run_adapter_s, run_adapter_sha,
    client_s, client_sha, worker_s, worker_sha,
    primary_s, primary_sha,
    backup_root_s, manifest_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R42 = Path(r42_s).resolve()
LEGACY = Path(legacy_s).resolve()
RUNTIME = Path(runtime_s).resolve()
ENTRY_AUTH = Path(entry_auth_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD = Path(esmfold_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
ENTRYPOINT_TEST = Path(entrypoint_test_s).resolve()
POST = Path(post_s).resolve()
POST_TEST = Path(post_test_s).resolve()
BRIDGE = Path(bridge_s).resolve()
RUN_ADAPTER = Path(run_adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
PRIMARY = Path(primary_s).resolve()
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

r42 = load(R42)
legacy = load(LEGACY)
runtime = load(RUNTIME)
entry_auth = load(ENTRY_AUTH)
corrected = load(CORRECTED)
esmfold = load(ESMFOLD)
workplan = load(WORKPLAN)

if r42.get("status") != "PASS":
    raise SystemExit("R42_NOT_PASS")
for key in (
    "legacy_invocation_schema_ready",
    "static_terminal_dependencies_ready",
    "exact_legacy_invocation_ready",
    "r41_post_adapter_strictly_nonexecuting",
    "authority_ready",
):
    if r42.get(key) is not True:
        raise SystemExit(f"R42_REQUIRED_PROOF_FALSE:{key}")
if r42.get("blockers") != []:
    raise SystemExit("R42_BLOCKERS_PRESENT")
if r42.get("unresolved_required_argument_count") != 0:
    raise SystemExit("R42_UNRESOLVED_REQUIRED_ARGUMENTS")
if r42.get("focused_required_argument_count") != 0:
    raise SystemExit("R42_FOCUSED_REQUIRED_ARGUMENTS")
if r42.get("static_dependency_unresolved_count") != 0:
    raise SystemExit("R42_STATIC_DEPENDENCY_UNRESOLVED")
if r42.get("legacy_invocation_authority_sha256") != legacy_sha:
    raise SystemExit("R42_LEGACY_AUTHORITY_SHA_DIFFERS")

for path, expected, label in (
    (LEGACY, legacy_sha, "LEGACY_AUTH"),
    (RUNTIME, runtime_sha, "RUNTIME_AUTH"),
    (ENTRY_AUTH, entry_auth_sha, "ENTRY_AUTH"),
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD, esmfold_sha, "ESMFOLD_AUTH"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (ENTRYPOINT, entrypoint_sha, "ENTRYPOINT"),
    (ENTRYPOINT_TEST, entrypoint_test_sha, "ENTRYPOINT_TEST"),
    (POST, post_sha, "POST_ADAPTER"),
    (POST_TEST, post_test_sha, "POST_ADAPTER_TEST"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (RUN_ADAPTER, run_adapter_sha, "RUN_SCOPED_ADAPTER"),
    (CLIENT, client_sha, "RESIDENT_CLIENT"),
    (WORKER, worker_sha, "RESIDENT_WORKER"),
    (PRIMARY, primary_sha, "PRIMARY_DOWNSTREAM"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_SHA_DIFFERS")

if legacy.get("contract") != "controlled-terminal-only-legacy-file-artifact-invocation-authority-v1":
    raise SystemExit("LEGACY_AUTH_CONTRACT_DIFFERS")
if legacy.get("runtime_binding_authority_sha256") != runtime_sha:
    raise SystemExit("LEGACY_AUTH_RUNTIME_SHA_DIFFERS")
if legacy.get("entrypoint_contract_authority_sha256") != entry_auth_sha:
    raise SystemExit("LEGACY_AUTH_ENTRY_SHA_DIFFERS")
if legacy.get("corrected_binding_authority_sha256") != corrected_sha:
    raise SystemExit("LEGACY_AUTH_BINDING_SHA_DIFFERS")
if legacy.get("esmfold_resident_worker_authority_sha256") != esmfold_sha:
    raise SystemExit("LEGACY_AUTH_ESMFOLD_SHA_DIFFERS")
if legacy.get("primary_downstream_source_sha256") != primary_sha:
    raise SystemExit("LEGACY_AUTH_PRIMARY_SHA_DIFFERS")
if legacy.get("static_terminal_dependencies_ready") is not True:
    raise SystemExit("LEGACY_AUTH_STATIC_DEPENDENCIES_NOT_READY")
if legacy.get("legacy_file_artifact_invocation_bound_yet") is not False:
    raise SystemExit("LEGACY_AUTH_ALREADY_BOUND")
if legacy.get("real_terminal_execution_allowed_yet") is not False:
    raise SystemExit("LEGACY_AUTH_REAL_EXECUTION_ALLOWED")
if legacy.get("first_real_smoke_allowed_yet") is not False:
    raise SystemExit("LEGACY_AUTH_REAL_SMOKE_ALLOWED")

expected_required = {
    "--expected-candidate-count",
    "--interface-evidence-artifact",
    "--monomer-gate-artifact",
    "--portfolio-artifact",
    "--project-root",
    "--validity-gate-artifact",
}
if set(legacy.get("required_options", [])) != expected_required:
    raise SystemExit(
        "LEGACY_AUTH_REQUIRED_OPTIONS_DIFFER:"
        + json.dumps(legacy.get("required_options"), sort_keys=True)
    )

if runtime.get("contract") != "controlled-terminal-only-runtime-binding-contract-v1":
    raise SystemExit("RUNTIME_AUTH_CONTRACT_DIFFERS")
if entry_auth.get("production_execution_allowed_yet") is not False:
    raise SystemExit("ENTRY_AUTH_PRODUCTION_ALLOWED")
if corrected.get("execution_allowed_yet") is not False:
    raise SystemExit("CORRECTED_BINDING_EXECUTION_ALLOWED")
if esmfold.get("contract") != "esmfold-resident-worker-authority-v3":
    raise SystemExit("ESMFOLD_AUTH_CONTRACT_DIFFERS")
if not isinstance(workplan.get("candidates"), list) or len(workplan["candidates"]) != 41:
    raise SystemExit("REAL_WORKPLAN_RECORD_COUNT_DIFFERS")

BACKUP_ROOT.mkdir(parents=True, exist_ok=True)
targets = []
for path in (ENTRYPOINT, ENTRYPOINT_TEST, POST, POST_TEST):
    rel = str(path.relative_to(PROJECT))
    backup = BACKUP_ROOT / rel
    backup.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, backup)
    observed = sha(path)
    if sha(backup) != observed:
        raise SystemExit(f"BACKUP_SHA_DIFFERS:{rel}")
    targets.append({
        "path": rel,
        "existed": True,
        "sha256": observed,
        "backup_path": str(backup),
    })

readonly = [
    {"path": str(path), "sha256": sha(path)}
    for path in (
        LEGACY, RUNTIME, ENTRY_AUTH, CORRECTED, ESMFOLD, WORKPLAN,
        BRIDGE, RUN_ADAPTER, CLIENT, WORKER, PRIMARY,
    )
]

MANIFEST.write_text(
    json.dumps(
        {
            "stage": "120F30E_R9F_C3_R8C13_R43",
            "targets": targets,
            "readonly_dependencies": readonly,
        },
        indent=2,
        sort_keys=True,
    ) + "\n",
    encoding="utf-8",
)

print("R43_PREFLIGHT_READY=true")
print(f"BACKUP_MANIFEST={MANIFEST}")
PY

[ "$rc" -eq 0 ] || fail "$rc" "R43_PREFLIGHT_OR_BACKUP_FAILED"

# ---------------------------------------------------------------------------
# Phase B. Stage source copies, then append/patch only the new R43 contracts.
# ---------------------------------------------------------------------------
mkdir -p \
  "$STAGE_ROOT/src/foldbindrl/runtime" \
  "$STAGE_ROOT/tests/unit/runtime" \
  "$STAGE_ROOT/scripts/run" \
  "$STAGE_ROOT/tests/unit/run"

cp "$POST_ADAPTER" "$STAGE_ROOT/$POST_ADAPTER_REL"
cp "$POST_ADAPTER_TEST" "$STAGE_ROOT/$POST_ADAPTER_TEST_REL"
cp "$ENTRYPOINT" "$STAGE_ROOT/$ENTRYPOINT_REL"
cp "$ENTRYPOINT_TEST" "$STAGE_ROOT/$ENTRYPOINT_TEST_REL"

cat >>"$STAGE_ROOT/$POST_ADAPTER_REL" <<'PY'


# ---------------------------------------------------------------------------
# R43: exact legacy file/artifact invocation planning.  This remains
# nonexecuting; no subprocess call is introduced here.
# ---------------------------------------------------------------------------

LEGACY_INVOCATION_CONTRACT = (
    "controlled-terminal-only-legacy-file-artifact-invocation-authority-v1"
)
LEGACY_INVOCATION_PLAN_CONTRACT = (
    "terminal-post-esmfold-legacy-invocation-plan-v1"
)
_EXPECTED_REQUIRED_LEGACY_OPTIONS = frozenset(
    {
        "--expected-candidate-count",
        "--interface-evidence-artifact",
        "--monomer-gate-artifact",
        "--portfolio-artifact",
        "--project-root",
        "--validity-gate-artifact",
    }
)


@dataclass(frozen=True)
class TerminalLegacyInvocationBinding:
    authority_sha256: str
    primary_downstream_source: str
    primary_downstream_source_sha256: str
    required_options: tuple[str, ...]
    all_options: tuple[str, ...]
    cli_contract: tuple[Mapping[str, Any], ...]
    static_terminal_dependencies_ready: bool
    real_terminal_execution_allowed_yet: bool
    first_real_smoke_allowed_yet: bool


def load_terminal_legacy_invocation_authority(
    path: Path,
    *,
    expected_sha256: str,
    project_root: Path,
) -> TerminalLegacyInvocationBinding:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="legacy_invocation_authority_sha256",
    )
    path = Path(path)
    project_root = Path(project_root).resolve()

    if not path.is_file():
        raise TerminalPostESMFoldDownstreamError(
            f"legacy invocation authority does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise TerminalPostESMFoldDownstreamError(
            "legacy invocation authority SHA256 mismatch"
        )

    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise TerminalPostESMFoldDownstreamError(
            "legacy invocation authority JSON is invalid"
        ) from exc

    if not isinstance(document, Mapping):
        raise TerminalPostESMFoldDownstreamError(
            "legacy invocation authority root must be a mapping"
        )
    if document.get("contract") != LEGACY_INVOCATION_CONTRACT:
        raise TerminalPostESMFoldDownstreamError(
            "legacy invocation authority contract mismatch"
        )
    if document.get("legacy_invocation_mode") != (
        "EXACT_SCRIPT_FILE_ARTIFACT_CONTRACT"
    ):
        raise TerminalPostESMFoldDownstreamError(
            "legacy invocation authority mode mismatch"
        )
    if document.get("primary_downstream_main_import_forbidden") is not True:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority does not forbid importing historical main()"
        )
    if document.get("static_terminal_dependencies_ready") is not True:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority static dependencies are not ready"
        )
    if document.get("legacy_file_artifact_invocation_bound_yet") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority unexpectedly claims invocation is already bound"
        )
    if document.get("real_terminal_execution_allowed_yet") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority already allows real terminal execution"
        )
    if document.get("first_real_smoke_allowed_yet") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority already allows first real smoke"
        )
    if document.get("post_esmfold_direct_esmfold_rerun_count") != 0:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority would re-run ESMFold downstream"
        )

    required_options = tuple(document.get("required_options") or ())
    if set(required_options) != _EXPECTED_REQUIRED_LEGACY_OPTIONS:
        raise TerminalPostESMFoldDownstreamError(
            "legacy required option set differs from frozen R42 contract"
        )

    cli_contract = document.get("cli_contract")
    if not isinstance(cli_contract, list) or not cli_contract:
        raise TerminalPostESMFoldDownstreamError(
            "legacy CLI contract is missing"
        )

    argument_resolution = document.get("argument_resolution")
    if not isinstance(argument_resolution, list):
        raise TerminalPostESMFoldDownstreamError(
            "legacy argument resolution is missing"
        )

    unresolved_required = [
        record
        for record in argument_resolution
        if isinstance(record, Mapping)
        and record.get("required") is True
        and record.get("resolved") is not True
    ]
    if unresolved_required:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority contains unresolved required arguments"
        )

    source_rel = document.get("primary_downstream_source")
    source_sha = document.get("primary_downstream_source_sha256")
    if not isinstance(source_rel, str) or not source_rel:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source path invalid"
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
            f"primary downstream source missing: {source_path}"
        )
    if _sha256_file(source_path) != source_sha:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source SHA256 mismatch"
        )

    return TerminalLegacyInvocationBinding(
        authority_sha256=expected_sha256,
        primary_downstream_source=source_rel,
        primary_downstream_source_sha256=source_sha,
        required_options=required_options,
        all_options=tuple(document.get("all_options") or ()),
        cli_contract=tuple(
            record
            for record in cli_contract
            if isinstance(record, Mapping)
        ),
        static_terminal_dependencies_ready=True,
        real_terminal_execution_allowed_yet=False,
        first_real_smoke_allowed_yet=False,
    )


class TerminalLegacyInvocationPlanner:
    """Build the exact historical evaluator argv without executing it."""

    def __init__(
        self,
        *,
        project_root: Path,
        legacy_invocation_authority_path: Path,
        legacy_invocation_authority_sha256: str,
        python_executable: Path,
    ) -> None:
        self._project_root = Path(project_root).resolve()
        self._python_executable = Path(python_executable).resolve()

        if not self._python_executable.is_file():
            raise TerminalPostESMFoldDownstreamError(
                f"python executable does not exist: {self._python_executable}"
            )

        self._binding = load_terminal_legacy_invocation_authority(
            legacy_invocation_authority_path,
            expected_sha256=legacy_invocation_authority_sha256,
            project_root=self._project_root,
        )

    @property
    def binding(self) -> TerminalLegacyInvocationBinding:
        return self._binding

    def build_nonexecuting_invocation_plan(
        self,
        handoff_plan: Mapping[str, Any],
        *,
        portfolio_artifact: Path,
        monomer_gate_artifact: Path,
        validity_gate_artifact: Path,
        interface_evidence_artifact: Path,
        optional_argument_values: Mapping[str, str] | None = None,
    ) -> dict[str, Any]:
        if not isinstance(handoff_plan, Mapping):
            raise TerminalPostESMFoldDownstreamError(
                "handoff_plan must be a mapping"
            )
        if handoff_plan.get("status") != "PASS":
            raise TerminalPostESMFoldDownstreamError(
                "handoff_plan must have PASS status"
            )
        if handoff_plan.get("mode") != "NONEXECUTING_FILE_ARTIFACT_HANDOFF":
            raise TerminalPostESMFoldDownstreamError(
                "legacy invocation requires the R41 nonexecuting handoff mode"
            )
        if handoff_plan.get("legacy_file_artifact_invocation_bound") is not False:
            raise TerminalPostESMFoldDownstreamError(
                "handoff plan unexpectedly claims legacy invocation already bound"
            )
        if handoff_plan.get("real_terminal_execution_allowed") is not False:
            raise TerminalPostESMFoldDownstreamError(
                "handoff plan unexpectedly allows real execution"
            )

        record_count = handoff_plan.get("record_count")
        if not isinstance(record_count, int) or record_count <= 0:
            raise TerminalPostESMFoldDownstreamError(
                "handoff record_count must be a positive integer"
            )

        dynamic_paths = {
            "--portfolio-artifact": Path(portfolio_artifact).resolve(),
            "--monomer-gate-artifact": Path(monomer_gate_artifact).resolve(),
            "--validity-gate-artifact": Path(validity_gate_artifact).resolve(),
            "--interface-evidence-artifact":
                Path(interface_evidence_artifact).resolve(),
        }
        for option, path in dynamic_paths.items():
            if not path.is_file():
                raise TerminalPostESMFoldDownstreamError(
                    f"{option} file does not exist: {path}"
                )

        values: dict[str, str] = {
            "--project-root": str(self._project_root),
            "--expected-candidate-count": str(record_count),
            **{
                option: str(path)
                for option, path in dynamic_paths.items()
            },
        }

        optional_argument_values = dict(
            optional_argument_values or {}
        )
        unknown_optional = set(optional_argument_values) - set(
            self._binding.all_options
        )
        if unknown_optional:
            raise TerminalPostESMFoldDownstreamError(
                "unknown optional legacy arguments: "
                + repr(sorted(unknown_optional))
            )
        forbidden_optional_override = set(optional_argument_values).intersection(
            self._binding.required_options
        )
        if forbidden_optional_override:
            raise TerminalPostESMFoldDownstreamError(
                "required legacy arguments cannot be overridden through "
                "optional_argument_values"
            )

        values.update(
            {
                option: str(value)
                for option, value in optional_argument_values.items()
            }
        )

        primary_source = (
            self._project_root
            / self._binding.primary_downstream_source
        ).resolve()

        argv = [
            str(self._python_executable),
            str(primary_source),
        ]
        emitted_options = []

        for record in self._binding.cli_contract:
            options = record.get("options")
            if not isinstance(options, list) or not options:
                continue
            long_options = [
                option
                for option in options
                if isinstance(option, str)
                and option.startswith("--")
            ]
            option = long_options[0] if long_options else options[0]
            if option not in values:
                continue

            argv.extend([option, values[option]])
            emitted_options.append(option)

        missing_required = set(self._binding.required_options) - set(
            emitted_options
        )
        if missing_required:
            raise TerminalPostESMFoldDownstreamError(
                "failed to emit required legacy arguments: "
                + repr(sorted(missing_required))
            )

        return {
            "contract": LEGACY_INVOCATION_PLAN_CONTRACT,
            "status": "PASS",
            "mode": "NONEXECUTING_EXACT_LEGACY_ARGV_PLAN",
            "legacy_invocation_authority_sha256":
                self._binding.authority_sha256,
            "primary_downstream_source":
                self._binding.primary_downstream_source,
            "primary_downstream_source_sha256":
                self._binding.primary_downstream_source_sha256,
            "python_executable": str(self._python_executable),
            "record_count": record_count,
            "required_options": list(self._binding.required_options),
            "emitted_options": emitted_options,
            "argv": argv,
            "static_terminal_dependencies_bound": True,
            "legacy_file_artifact_invocation_contract_bound": True,
            "legacy_file_artifact_invocation_executed": False,
            "dynamic_artifact_producers_bound": False,
            "real_terminal_execution_allowed": False,
            "first_real_smoke_allowed": False,
        }
PY

# Patch the entrypoint by inserting one authority-bound factory before parser creation.
STAGED_ENTRYPOINT="$STAGE_ROOT/$ENTRYPOINT_REL" \
"$PYTHON" - <<'PY'
from pathlib import Path
import os

path = Path(os.environ["STAGED_ENTRYPOINT"])
text = path.read_text(encoding="utf-8")

needle = "\ndef _build_parser() -> argparse.ArgumentParser:\n"
if needle not in text:
    raise SystemExit("R43_ENTRYPOINT_PATCH_ANCHOR_MISSING")

addition = r'''

def build_legacy_file_artifact_invocation_planner(
    *,
    project: Path,
    legacy_invocation_authority_path: Path,
    legacy_invocation_authority_sha256: str,
    python_executable: Path,
):
    # Bind R42's exact legacy argv/static-dependency contract without executing it.
    from foldbindrl.runtime.terminal_post_esmfold_downstream_adapter import (
        TerminalLegacyInvocationPlanner,
    )

    return TerminalLegacyInvocationPlanner(
        project_root=project,
        legacy_invocation_authority_path=legacy_invocation_authority_path,
        legacy_invocation_authority_sha256=legacy_invocation_authority_sha256,
        python_executable=python_executable,
    )
'''

text = text.replace(
    needle,
    addition + needle,
    1,
)
path.write_text(text, encoding="utf-8")
PY

cat >>"$STAGE_ROOT/$POST_ADAPTER_TEST_REL" <<'PY'


def _fixture_legacy_invocation_authority(
    tmp_path: Path,
    *,
    project: Path,
    primary_rel: str,
    primary_sha: str,
):
    authority = tmp_path / "legacy_invocation_authority.json"
    payload = {
        "contract":
            "controlled-terminal-only-legacy-file-artifact-invocation-authority-v1",
        "legacy_invocation_mode":
            "EXACT_SCRIPT_FILE_ARTIFACT_CONTRACT",
        "primary_downstream_source":
            primary_rel,
        "primary_downstream_source_sha256":
            primary_sha,
        "primary_downstream_main_import_forbidden":
            True,
        "static_terminal_dependencies_ready":
            True,
        "legacy_file_artifact_invocation_bound_yet":
            False,
        "real_terminal_execution_allowed_yet":
            False,
        "first_real_smoke_allowed_yet":
            False,
        "post_esmfold_direct_esmfold_rerun_count":
            0,
        "required_options": [
            "--expected-candidate-count",
            "--interface-evidence-artifact",
            "--monomer-gate-artifact",
            "--portfolio-artifact",
            "--project-root",
            "--validity-gate-artifact",
        ],
        "all_options": [
            "--project-root",
            "--portfolio-artifact",
            "--monomer-gate-artifact",
            "--validity-gate-artifact",
            "--interface-evidence-artifact",
            "--expected-candidate-count",
            "--output",
        ],
        "cli_contract": [
            {"options": ["--project-root"], "required": True},
            {"options": ["--portfolio-artifact"], "required": True},
            {"options": ["--monomer-gate-artifact"], "required": True},
            {"options": ["--validity-gate-artifact"], "required": True},
            {"options": ["--interface-evidence-artifact"], "required": True},
            {"options": ["--expected-candidate-count"], "required": True},
            {"options": ["--output"], "required": False},
        ],
        "argument_resolution": [
            {"options": ["--project-root"], "required": True, "resolved": True},
            {"options": ["--portfolio-artifact"], "required": True, "resolved": True},
            {"options": ["--monomer-gate-artifact"], "required": True, "resolved": True},
            {"options": ["--validity-gate-artifact"], "required": True, "resolved": True},
            {"options": ["--interface-evidence-artifact"], "required": True, "resolved": True},
            {"options": ["--expected-candidate-count"], "required": True, "resolved": True},
        ],
    }
    digest = _write_json(authority, payload)
    return authority, digest


def test_legacy_invocation_planner_builds_exact_required_argv_without_execution(
    tmp_path,
):
    from foldbindrl.runtime.terminal_post_esmfold_downstream_adapter import (
        LEGACY_INVOCATION_PLAN_CONTRACT,
        TerminalLegacyInvocationPlanner,
    )

    project, downstream, _, _ = _fixture_runtime(tmp_path)
    primary_rel = str(downstream.relative_to(project))
    primary_sha = _sha(downstream)

    legacy_authority, legacy_sha = _fixture_legacy_invocation_authority(
        tmp_path,
        project=project,
        primary_rel=primary_rel,
        primary_sha=primary_sha,
    )

    python_executable = tmp_path / "python"
    python_executable.write_text("#!/bin/sh\n", encoding="utf-8")

    dynamic = {}
    for name in ("portfolio", "monomer", "validity", "interface"):
        path = tmp_path / f"{name}.json"
        path.write_text("{}\n", encoding="utf-8")
        dynamic[name] = path

    planner = TerminalLegacyInvocationPlanner(
        project_root=project,
        legacy_invocation_authority_path=legacy_authority,
        legacy_invocation_authority_sha256=legacy_sha,
        python_executable=python_executable,
    )

    handoff = {
        "status": "PASS",
        "mode": "NONEXECUTING_FILE_ARTIFACT_HANDOFF",
        "record_count": 2,
        "legacy_file_artifact_invocation_bound": False,
        "real_terminal_execution_allowed": False,
    }

    plan = planner.build_nonexecuting_invocation_plan(
        handoff,
        portfolio_artifact=dynamic["portfolio"],
        monomer_gate_artifact=dynamic["monomer"],
        validity_gate_artifact=dynamic["validity"],
        interface_evidence_artifact=dynamic["interface"],
    )

    assert plan["contract"] == LEGACY_INVOCATION_PLAN_CONTRACT
    assert plan["mode"] == "NONEXECUTING_EXACT_LEGACY_ARGV_PLAN"
    assert plan["record_count"] == 2
    assert set(plan["required_options"]) == {
        "--expected-candidate-count",
        "--interface-evidence-artifact",
        "--monomer-gate-artifact",
        "--portfolio-artifact",
        "--project-root",
        "--validity-gate-artifact",
    }
    assert set(plan["emitted_options"]) == set(plan["required_options"])
    count_index = plan["argv"].index("--expected-candidate-count")
    assert plan["argv"][count_index + 1] == "2"
    assert plan["static_terminal_dependencies_bound"] is True
    assert plan["legacy_file_artifact_invocation_contract_bound"] is True
    assert plan["legacy_file_artifact_invocation_executed"] is False
    assert plan["dynamic_artifact_producers_bound"] is False
    assert plan["real_terminal_execution_allowed"] is False


def test_legacy_invocation_planner_rejects_missing_dynamic_artifact(tmp_path):
    from foldbindrl.runtime.terminal_post_esmfold_downstream_adapter import (
        TerminalLegacyInvocationPlanner,
        TerminalPostESMFoldDownstreamError,
    )

    project, downstream, _, _ = _fixture_runtime(tmp_path)
    legacy_authority, legacy_sha = _fixture_legacy_invocation_authority(
        tmp_path,
        project=project,
        primary_rel=str(downstream.relative_to(project)),
        primary_sha=_sha(downstream),
    )
    python_executable = tmp_path / "python"
    python_executable.write_text("#!/bin/sh\n", encoding="utf-8")

    planner = TerminalLegacyInvocationPlanner(
        project_root=project,
        legacy_invocation_authority_path=legacy_authority,
        legacy_invocation_authority_sha256=legacy_sha,
        python_executable=python_executable,
    )

    existing = tmp_path / "existing.json"
    existing.write_text("{}\n", encoding="utf-8")

    with pytest.raises(TerminalPostESMFoldDownstreamError):
        planner.build_nonexecuting_invocation_plan(
            {
                "status": "PASS",
                "mode": "NONEXECUTING_FILE_ARTIFACT_HANDOFF",
                "record_count": 1,
                "legacy_file_artifact_invocation_bound": False,
                "real_terminal_execution_allowed": False,
            },
            portfolio_artifact=existing,
            monomer_gate_artifact=existing,
            validity_gate_artifact=existing,
            interface_evidence_artifact=tmp_path / "missing.json",
        )


def test_r43_source_still_has_no_subprocess_or_historical_main_import():
    import foldbindrl.runtime.terminal_post_esmfold_downstream_adapter as mod

    text = Path(mod.__file__).read_text(encoding="utf-8")
    assert "subprocess." not in text
    assert (
        "from scripts.data.cache_interleaved_zero_pass_terminal_evaluations import"
        not in text
    )
    assert "LEGACY_INVOCATION_CONTRACT" in text
    assert "TerminalLegacyInvocationPlanner" in text
PY

cat >>"$STAGE_ROOT/$ENTRYPOINT_TEST_REL" <<'PY'


def test_r43_entrypoint_exposes_legacy_invocation_planner_factory_without_calling_it_from_main():
    import ast
    from pathlib import Path
    from scripts.run import run_controlled_terminal_only_evaluation as mod

    text = Path(mod.__file__).read_text(encoding="utf-8")
    tree = ast.parse(text)

    assert "build_legacy_file_artifact_invocation_planner" in text
    factory = next(
        node
        for node in tree.body
        if isinstance(node, ast.FunctionDef)
        and node.name == "build_legacy_file_artifact_invocation_planner"
    )
    factory_text = ast.get_source_segment(text, factory) or ""
    assert "TerminalLegacyInvocationPlanner" in factory_text

    main = next(
        node
        for node in tree.body
        if isinstance(node, ast.FunctionDef)
        and node.name == "main"
    )
    main_text = ast.get_source_segment(text, main) or ""
    assert "build_legacy_file_artifact_invocation_planner(" not in main_text
    assert "subprocess." not in main_text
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
    backup = Path(rec["backup_path"])
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(backup, target)
PY
}

install_one() {
  local rel="$1"
  local src="$STAGE_ROOT/$rel"
  local dst="$PROJECT/$rel"
  mkdir -p "$(dirname "$dst")"
  local tmp="${dst}.r43tmp.$$"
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

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" -m pytest -q \
  "$POST_ADAPTER_TEST" \
  "$ENTRYPOINT_TEST" >>"$LOG" 2>&1 || rc=$?

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R43_UNIT_TESTS_FAILED_ROLLED_BACK"
fi

rm -rf "$PROBE_ROOT"
mkdir -p "$PROBE_ROOT/dynamic_artifacts"
for name in portfolio monomer validity interface; do
  printf '{}\n' >"$PROBE_ROOT/dynamic_artifacts/${name}.json"
done

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$PYTHON" \
  "$LEGACY_AUTH" "$LEGACY_AUTH_SHA" \
  "$RUNTIME_BINDING_AUTHORITY" "$RUNTIME_BINDING_AUTHORITY_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$PROBE_ROOT" "$PROBE_REPORT" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations
import hashlib
import json
import sys
from pathlib import Path
from foldbindrl.runtime.terminal_post_esmfold_downstream_adapter import (
    TerminalLegacyInvocationPlanner,
)

(
    _,
    project_s, python_s,
    legacy_s, legacy_sha,
    runtime_s, runtime_sha,
    workplan_s, workplan_sha,
    probe_root_s, probe_report_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
PYTHON = Path(python_s).resolve()
LEGACY = Path(legacy_s).resolve()
RUNTIME = Path(runtime_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PROBE_ROOT = Path(probe_root_s).resolve()
PROBE_REPORT = Path(probe_report_s).resolve()

def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

if sha(LEGACY) != legacy_sha:
    raise SystemExit("R43_PROBE_LEGACY_AUTH_SHA_DIFFERS")
if sha(RUNTIME) != runtime_sha:
    raise SystemExit("R43_PROBE_RUNTIME_AUTH_SHA_DIFFERS")
if sha(WORKPLAN) != workplan_sha:
    raise SystemExit("R43_PROBE_WORKPLAN_SHA_DIFFERS")

workplan = json.loads(WORKPLAN.read_text(encoding="utf-8"))
records = workplan.get("candidates")
if not isinstance(records, list) or len(records) != 41:
    raise SystemExit("R43_PROBE_WORKPLAN_COUNT_DIFFERS")

handoff = {
    "status": "PASS",
    "mode": "NONEXECUTING_FILE_ARTIFACT_HANDOFF",
    "record_count": len(records),
    "legacy_file_artifact_invocation_bound": False,
    "real_terminal_execution_allowed": False,
}

planner = TerminalLegacyInvocationPlanner(
    project_root=PROJECT,
    legacy_invocation_authority_path=LEGACY,
    legacy_invocation_authority_sha256=legacy_sha,
    python_executable=PYTHON,
)

dynamic_root = PROBE_ROOT / "dynamic_artifacts"
plan = planner.build_nonexecuting_invocation_plan(
    handoff,
    portfolio_artifact=dynamic_root / "portfolio.json",
    monomer_gate_artifact=dynamic_root / "monomer.json",
    validity_gate_artifact=dynamic_root / "validity.json",
    interface_evidence_artifact=dynamic_root / "interface.json",
)

expected_options = {
    "--expected-candidate-count",
    "--interface-evidence-artifact",
    "--monomer-gate-artifact",
    "--portfolio-artifact",
    "--project-root",
    "--validity-gate-artifact",
}
if set(plan["required_options"]) != expected_options:
    raise SystemExit("R43_PROBE_REQUIRED_OPTIONS_DIFFER")
if set(plan["emitted_options"]) != expected_options:
    raise SystemExit("R43_PROBE_EMITTED_OPTIONS_DIFFER")
if plan["record_count"] != 41:
    raise SystemExit("R43_PROBE_RECORD_COUNT_DIFFERS")
if plan["static_terminal_dependencies_bound"] is not True:
    raise SystemExit("R43_PROBE_STATIC_DEPENDENCIES_NOT_BOUND")
if plan["legacy_file_artifact_invocation_contract_bound"] is not True:
    raise SystemExit("R43_PROBE_LEGACY_CONTRACT_NOT_BOUND")
if plan["legacy_file_artifact_invocation_executed"] is not False:
    raise SystemExit("R43_PROBE_LEGACY_INVOCATION_EXECUTED")
if plan["dynamic_artifact_producers_bound"] is not False:
    raise SystemExit("R43_PROBE_DYNAMIC_PRODUCERS_UNEXPECTEDLY_BOUND")
if plan["real_terminal_execution_allowed"] is not False:
    raise SystemExit("R43_PROBE_REAL_EXECUTION_ALLOWED")

count_index = plan["argv"].index("--expected-candidate-count")
if plan["argv"][count_index + 1] != "41":
    raise SystemExit("R43_PROBE_EXPECTED_COUNT_ARG_DIFFERS")

report = {
    "status": "PASS",
    "mode": plan["mode"],
    "record_count": plan["record_count"],
    "required_options": plan["required_options"],
    "emitted_options": plan["emitted_options"],
    "argv": plan["argv"],
    "legacy_invocation_authority_sha256": legacy_sha,
    "runtime_binding_authority_sha256": runtime_sha,
    "real_workplan_sha256": workplan_sha,
    "static_terminal_dependencies_bound": True,
    "legacy_file_artifact_invocation_contract_bound": True,
    "legacy_file_artifact_invocation_executed": False,
    "dynamic_artifact_producers_bound": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
    "terminal_evaluation_started": False,
}
PROBE_REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R43_REAL_WORKPLAN_NONEXECUTING_INVOCATION_PROBE_FAILED_ROLLED_BACK"
fi

rc=0
PROJECT="$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R42_REPORT" \
  "$LEGACY_AUTH" "$LEGACY_AUTH_SHA" \
  "$RUNTIME_BINDING_AUTHORITY" "$RUNTIME_BINDING_AUTHORITY_SHA" \
  "$ENTRYPOINT_AUTHORITY" "$ENTRYPOINT_AUTHORITY_SHA" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$ADAPTER" "$ADAPTER_SHA" \
  "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$PRIMARY" "$PRIMARY_SHA" \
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
    project_s, r42_s,
    legacy_s, legacy_sha,
    runtime_s, runtime_sha,
    entry_auth_s, entry_auth_sha,
    corrected_s, corrected_sha,
    esmfold_s, esmfold_sha,
    workplan_s, workplan_sha,
    bridge_s, bridge_sha, run_adapter_s, run_adapter_sha,
    client_s, client_sha, worker_s, worker_sha,
    primary_s, primary_sha,
    entrypoint_s, entrypoint_test_s, post_s, post_test_s,
    manifest_s, probe_s,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
LEGACY = Path(legacy_s).resolve()
RUNTIME = Path(runtime_s).resolve()
ENTRY_AUTH = Path(entry_auth_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD = Path(esmfold_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
BRIDGE = Path(bridge_s).resolve()
RUN_ADAPTER = Path(run_adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
PRIMARY = Path(primary_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
ENTRYPOINT_TEST = Path(entrypoint_test_s).resolve()
POST = Path(post_s).resolve()
POST_TEST = Path(post_test_s).resolve()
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

probe = json.loads(PROBE.read_text(encoding="utf-8"))
manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))

for path, expected, label in (
    (LEGACY, legacy_sha, "LEGACY_AUTH"),
    (RUNTIME, runtime_sha, "RUNTIME_AUTH"),
    (ENTRY_AUTH, entry_auth_sha, "ENTRY_AUTH"),
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD, esmfold_sha, "ESMFOLD_AUTH"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (RUN_ADAPTER, run_adapter_sha, "RUN_SCOPED_ADAPTER"),
    (CLIENT, client_sha, "RESIDENT_CLIENT"),
    (WORKER, worker_sha, "RESIDENT_WORKER"),
    (PRIMARY, primary_sha, "PRIMARY_DOWNSTREAM"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_CHANGED")

for key, expected in (
    ("status", "PASS"),
    ("record_count", 41),
    ("static_terminal_dependencies_bound", True),
    ("legacy_file_artifact_invocation_contract_bound", True),
    ("legacy_file_artifact_invocation_executed", False),
    ("dynamic_artifact_producers_bound", False),
    ("gpu_used", False),
    ("esmfold_model_loaded", False),
    ("esmfold_inference_executed", False),
    ("terminal_evaluation_started", False),
):
    if probe.get(key) != expected:
        raise SystemExit(f"R43_PROBE_FIELD_DIFFERS:{key}:{probe.get(key)!r}")

post_text = POST.read_text(encoding="utf-8")
entry_text = ENTRYPOINT.read_text(encoding="utf-8")

for token in (
    "LEGACY_INVOCATION_CONTRACT",
    "TerminalLegacyInvocationPlanner",
    "build_nonexecuting_invocation_plan",
    "legacy_file_artifact_invocation_contract_bound",
    "dynamic_artifact_producers_bound",
):
    if token not in post_text:
        raise SystemExit(f"R43_POST_ADAPTER_REQUIRED_TOKEN_MISSING:{token}")

for token in (
    "build_legacy_file_artifact_invocation_planner",
    "TerminalLegacyInvocationPlanner",
):
    if token not in entry_text:
        raise SystemExit(f"R43_ENTRYPOINT_REQUIRED_TOKEN_MISSING:{token}")

for text_name, text in (("POST_ADAPTER", post_text), ("ENTRYPOINT", entry_text)):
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
    raise SystemExit("R43_POST_ADAPTER_SUBPROCESS_PRESENT")

tree = ast.parse(entry_text)
main = next(
    node
    for node in tree.body
    if isinstance(node, ast.FunctionDef)
    and node.name == "main"
)
main_text = ast.get_source_segment(entry_text, main) or ""
if "build_legacy_file_artifact_invocation_planner(" in main_text:
    raise SystemExit("R43_MAIN_EXECUTION_BINDING_PRESENT")

entry_sha = sha(ENTRYPOINT)
entry_test_sha = sha(ENTRYPOINT_TEST)
post_sha = sha(POST)
post_test_sha = sha(POST_TEST)
manifest_sha = sha(MANIFEST)
probe_sha = sha(PROBE)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R43",
    "status": "PASS",
    "classification": (
        "R42_LEGACY_INVOCATION_AUTHORITY_BOUND_IN_POST_ESMFOLD_ADAPTER_"
        "EXACT_REQUIRED_ARGV_AND_STATIC_PROJECT_DEPENDENCY_PLANNING_"
        "IMPLEMENTED_R41_ENTRYPOINT_EXPOSES_NONEXECUTING_PLANNER_FACTORY_"
        "DEDICATED_TESTS_AND_REAL_41_RECORD_ARGV_PROBE_PASS_DYNAMIC_"
        "ARTIFACT_PRODUCERS_STILL_UNBOUND_REAL_EXECUTION_DISABLED"
    ),
    "legacy_invocation_authority_sha256": legacy_sha,
    "runtime_binding_authority_sha256": runtime_sha,
    "entrypoint_contract_authority_sha256": entry_auth_sha,
    "corrected_binding_authority_sha256": corrected_sha,
    "esmfold_resident_worker_authority_sha256": esmfold_sha,
    "real_workplan_sha256": workplan_sha,
    "primary_downstream_source_sha256": primary_sha,
    "entrypoint": str(ENTRYPOINT.relative_to(PROJECT)),
    "entrypoint_pre_sha256": next(
        rec["sha256"] for rec in manifest["targets"]
        if rec["path"] == str(ENTRYPOINT.relative_to(PROJECT))
    ),
    "entrypoint_post_sha256": entry_sha,
    "entrypoint_test_post_sha256": entry_test_sha,
    "post_esmfold_adapter": str(POST.relative_to(PROJECT)),
    "post_esmfold_adapter_pre_sha256": next(
        rec["sha256"] for rec in manifest["targets"]
        if rec["path"] == str(POST.relative_to(PROJECT))
    ),
    "post_esmfold_adapter_post_sha256": post_sha,
    "post_esmfold_adapter_test_post_sha256": post_test_sha,
    "backup_manifest": str(MANIFEST),
    "backup_manifest_sha256": manifest_sha,
    "nonexecuting_probe_report": str(PROBE),
    "nonexecuting_probe_report_sha256": probe_sha,
    "real_workplan_record_count": 41,
    "legacy_required_argument_count": 6,
    "legacy_required_options": probe["required_options"],
    "legacy_emitted_options": probe["emitted_options"],
    "legacy_file_artifact_invocation_contract_bound": True,
    "legacy_file_artifact_invocation_executed": False,
    "static_terminal_dependencies_bound": True,
    "dynamic_artifact_producers_bound": False,
    "resident_client_factory_bound": True,
    "resident_client_started": False,
    "post_esmfold_downstream_adapter_bound": True,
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
        "120F30E_R9F_C3_R8C13_R44_AUDIT_EXACT_DYNAMIC_ARTIFACT_PRODUCER_"
        "CHAIN_FROM_RESIDENT_PDB_TO_PORTFOLIO_MONOMER_VALIDITY_AND_"
        "INTERFACE_EVIDENCE_BEFORE_FIRST_REAL_TERMINAL_SMOKE"
    ),
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={result['classification']}",
        f"LEGACY_INVOCATION_AUTHORITY_SHA256={legacy_sha}",
        f"RUNTIME_BINDING_AUTHORITY_SHA256={runtime_sha}",
        f"ENTRYPOINT_CONTRACT_AUTHORITY_SHA256={entry_auth_sha}",
        f"CORRECTED_BINDING_AUTHORITY_SHA256={corrected_sha}",
        f"ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256={esmfold_sha}",
        f"REAL_WORKPLAN_SHA256={workplan_sha}",
        f"PRIMARY_DOWNSTREAM_SOURCE_SHA256={primary_sha}",
        f"ENTRYPOINT={result['entrypoint']}",
        f"ENTRYPOINT_PRE_SHA256={result['entrypoint_pre_sha256']}",
        f"ENTRYPOINT_POST_SHA256={entry_sha}",
        f"ENTRYPOINT_TEST_POST_SHA256={entry_test_sha}",
        f"POST_ESMFOLD_ADAPTER={result['post_esmfold_adapter']}",
        f"POST_ESMFOLD_ADAPTER_PRE_SHA256={result['post_esmfold_adapter_pre_sha256']}",
        f"POST_ESMFOLD_ADAPTER_POST_SHA256={post_sha}",
        f"POST_ESMFOLD_ADAPTER_TEST_POST_SHA256={post_test_sha}",
        f"BACKUP_MANIFEST={MANIFEST}",
        f"BACKUP_MANIFEST_SHA256={manifest_sha}",
        f"NONEXECUTING_PROBE_REPORT={PROBE}",
        f"NONEXECUTING_PROBE_REPORT_SHA256={probe_sha}",
        "REAL_WORKPLAN_RECORD_COUNT=41",
        "LEGACY_REQUIRED_ARGUMENT_COUNT=6",
        "LEGACY_REQUIRED_OPTIONS="
        + json.dumps(probe["required_options"], separators=(",", ":")),
        "LEGACY_EMITTED_OPTIONS="
        + json.dumps(probe["emitted_options"], separators=(",", ":")),
        "LEGACY_FILE_ARTIFACT_INVOCATION_CONTRACT_BOUND=true",
        "LEGACY_FILE_ARTIFACT_INVOCATION_EXECUTED=false",
        "STATIC_TERMINAL_DEPENDENCIES_BOUND=true",
        "DYNAMIC_ARTIFACT_PRODUCERS_BOUND=false",
        "RESIDENT_CLIENT_FACTORY_BOUND=true",
        "RESIDENT_CLIENT_STARTED=false",
        "POST_ESMFOLD_DOWNSTREAM_ADAPTER_BOUND=true",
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
  fail "$rc" "R43_POSTINSTALL_VALIDATION_FAILED_ROLLED_BACK"
fi

grep -E \
'^(CLASSIFICATION|LEGACY_INVOCATION_AUTHORITY_SHA256|RUNTIME_BINDING_AUTHORITY_SHA256|ENTRYPOINT_CONTRACT_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY_SHA256|ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256|REAL_WORKPLAN_SHA256|PRIMARY_DOWNSTREAM_SOURCE_SHA256|ENTRYPOINT|ENTRYPOINT_PRE_SHA256|ENTRYPOINT_POST_SHA256|ENTRYPOINT_TEST_POST_SHA256|POST_ESMFOLD_ADAPTER|POST_ESMFOLD_ADAPTER_PRE_SHA256|POST_ESMFOLD_ADAPTER_POST_SHA256|POST_ESMFOLD_ADAPTER_TEST_POST_SHA256|BACKUP_MANIFEST|BACKUP_MANIFEST_SHA256|NONEXECUTING_PROBE_REPORT|NONEXECUTING_PROBE_REPORT_SHA256|REAL_WORKPLAN_RECORD_COUNT|LEGACY_REQUIRED_ARGUMENT_COUNT|LEGACY_REQUIRED_OPTIONS|LEGACY_EMITTED_OPTIONS|LEGACY_FILE_ARTIFACT_INVOCATION_CONTRACT_BOUND|LEGACY_FILE_ARTIFACT_INVOCATION_EXECUTED|STATIC_TERMINAL_DEPENDENCIES_BOUND|DYNAMIC_ARTIFACT_PRODUCERS_BOUND|RESIDENT_CLIENT_FACTORY_BOUND|RESIDENT_CLIENT_STARTED|POST_ESMFOLD_DOWNSTREAM_ADAPTER_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|SOURCE_MODIFIED|CACHE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "PROBE_REPORT=${PROBE_REPORT}"
echo "LOG=${LOG}"
