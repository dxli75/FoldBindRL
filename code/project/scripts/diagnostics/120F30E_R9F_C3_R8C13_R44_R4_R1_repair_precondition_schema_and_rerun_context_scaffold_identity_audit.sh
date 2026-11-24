#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R44_R4_R1"
TMP_ROOT="/tmp/a_x"

BASE_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R44_R4_audit_exact_context_by_workplan_identity_and_scaffold_root_by_scaffold_coverage.sh"
BASE_SCRIPT_SHA="d4be1e1d6cd079e5ec564fa034e389529c21eefbc44041ff4f326759188c9935"

R44R3_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_R3_monomer_context_scaffold_provenance.json"
R44R2_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_R2_exact_remaining_provenance.json"

PATCHED_SCRIPT="${TMP_ROOT}/${STAGE}_patched_base.sh"
PATCH_META="${TMP_ROOT}/${STAGE}_patch_meta.json"
WRAPPER_LOG="${TMP_ROOT}/${STAGE}_wrapper.log"

PATCHED_REPORT="${TMP_ROOT}/${STAGE}_context_scaffold_identity_resolution.json"
PATCHED_DETAILS="${TMP_ROOT}/${STAGE}_context_scaffold_identity_resolution.txt"
PATCHED_LOG="${TMP_ROOT}/${STAGE}_context_scaffold_identity_resolution.log"
PATCHED_EXCERPTS="${TMP_ROOT}/${STAGE}_context_scaffold_identity_resolution_excerpts.txt"

mkdir -p "$TMP_ROOT"
: >"$WRAPPER_LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "PATCH_META=${PATCH_META}"
  echo "REPORT=${PATCHED_REPORT}"
  echo "DETAILS=${PATCHED_DETAILS}"
  echo "LOG=${PATCHED_LOG}"
  echo "WRAPPER_LOG=${WRAPPER_LOG}"
  exit "$rc"
}

for p in "$BASE_SCRIPT" "$R44R3_REPORT" "$R44R2_REPORT"; do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

sha256sum "$BASE_SCRIPT" | grep -q "^${BASE_SCRIPT_SHA}  " \
  || fail 120 "BASE_R44_R4_SCRIPT_SHA_DIFFERS"

rm -f \
  "$PATCHED_SCRIPT" \
  "$PATCH_META" \
  "$PATCHED_REPORT" \
  "$PATCHED_DETAILS" \
  "$PATCHED_LOG" \
  "$PATCHED_EXCERPTS"

# ---------------------------------------------------------------------------
# Repair only the R44_R4 audit precondition schema:
#
# R44_R3 printed VALIDITY_REQUIRED_INPUTS_READY=true and
# INTERFACE_REQUIRED_INPUTS_READY=true in DETAILS, but did not persist those
# booleans in its JSON REPORT. R44_R4 incorrectly read the missing JSON fields
# and interpreted None as a regression.
#
# The corrected preflight verifies the authoritative R44_R2 JSON instead:
# - selected validity producer path/SHA
# - selected interface producer path/SHA
# - unresolved_required == [] for both roles
#
# No project source or installed diagnostic script is modified.
# ---------------------------------------------------------------------------
rc=0
"$PYTHON" - \
  "$BASE_SCRIPT" "$BASE_SCRIPT_SHA" \
  "$R44R3_REPORT" "$R44R2_REPORT" \
  "$PATCHED_SCRIPT" "$PATCH_META" >>"$WRAPPER_LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import json
import sys
from pathlib import Path

(
    _,
    base_s, base_sha,
    r44r3_s, r44r2_s,
    patched_s, meta_s,
) = sys.argv

BASE = Path(base_s).resolve()
R44R3 = Path(r44r3_s).resolve()
R44R2 = Path(r44r2_s).resolve()
PATCHED = Path(patched_s).resolve()
META = Path(meta_s).resolve()

OLD_STAGE = "120F30E_R9F_C3_R8C13_R44_R4"
NEW_STAGE = "120F30E_R9F_C3_R8C13_R44_R4_R1"

VALIDITY_REL = "scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
VALIDITY_SHA = "684afe90a42ba1d2a60f33e016cab7d201962c0cb85cfd5e9012fcb0d3f1c9a2"
INTERFACE_REL = "scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE_SHA = "0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise SystemExit(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

if sha(BASE) != base_sha:
    raise SystemExit("BASE_SCRIPT_SHA_DIFFERS_INSIDE_PATCHER")

r44r3 = load(R44R3)
r44r2 = load(R44R2)

if r44r3.get("status") != "PASS":
    raise SystemExit("R44_R3_NOT_PASS_IN_PATCHER")

if r44r2.get("status") != "PASS":
    raise SystemExit("R44_R2_NOT_PASS_IN_PATCHER")

expected_r44r3_blockers = [
    "MONOMER_CONTEXT_ARTIFACT_NOT_EXACTLY_RESOLVED",
    "MONOMER_SCAFFOLD_ROOT_NOT_EXACTLY_RESOLVED",
]
if r44r3.get("blockers") != expected_r44r3_blockers:
    raise SystemExit(
        "R44_R3_BLOCKERS_DIFFER_IN_PATCHER:"
        + json.dumps(r44r3.get("blockers"), sort_keys=True)
    )

validity_selected = r44r2.get("validity_selected")
interface_selected = r44r2.get("interface_selected")

if not isinstance(validity_selected, dict):
    raise SystemExit("R44_R2_VALIDITY_SELECTION_MISSING")
if validity_selected.get("path") != VALIDITY_REL:
    raise SystemExit("R44_R2_VALIDITY_PATH_DIFFERS")
if validity_selected.get("source_sha256") != VALIDITY_SHA:
    raise SystemExit("R44_R2_VALIDITY_SHA_DIFFERS")

if not isinstance(interface_selected, dict):
    raise SystemExit("R44_R2_INTERFACE_SELECTION_MISSING")
if interface_selected.get("path") != INTERFACE_REL:
    raise SystemExit("R44_R2_INTERFACE_PATH_DIFFERS")
if interface_selected.get("source_sha256") != INTERFACE_SHA:
    raise SystemExit("R44_R2_INTERFACE_SHA_DIFFERS")

resolution = r44r2.get("producer_required_input_resolution")
if not isinstance(resolution, dict):
    raise SystemExit("R44_R2_REQUIRED_INPUT_RESOLUTION_MISSING")

for role in ("validity_gate", "interface_evidence"):
    record = resolution.get(role)
    if not isinstance(record, dict):
        raise SystemExit(f"R44_R2_{role.upper()}_RESOLUTION_MISSING")
    if record.get("unresolved_required") != []:
        raise SystemExit(
            f"R44_R2_{role.upper()}_UNRESOLVED_REQUIRED_PRESENT:"
            + json.dumps(record.get("unresolved_required"), sort_keys=True)
        )

text = BASE.read_text(encoding="utf-8")

old_block = '''if r44r3.get("validity_required_inputs_ready") is not True:
    raise AuditError("R44_R3_VALIDITY_REGRESSED")
if r44r3.get("interface_required_inputs_ready") is not True:
    raise AuditError("R44_R3_INTERFACE_REGRESSED")'''

new_block = '''# R44_R3 did not persist validity/interface readiness booleans in JSON.
# Revalidate those two already-closed roles from the exact R44_R2 source and
# required-input records instead of treating missing R44_R3 JSON fields as a
# regression.
r44r2_validity = r44r2.get("validity_selected")
r44r2_interface = r44r2.get("interface_selected")
r44r2_resolution = r44r2.get("producer_required_input_resolution", {})

if (
    not isinstance(r44r2_validity, dict)
    or r44r2_validity.get("path")
    != "scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
    or r44r2_validity.get("source_sha256")
    != "684afe90a42ba1d2a60f33e016cab7d201962c0cb85cfd5e9012fcb0d3f1c9a2"
    or r44r2_resolution.get("validity_gate", {}).get("unresolved_required")
    != []
):
    raise AuditError("R44_R2_VALIDITY_CONTRACT_REGRESSED")

if (
    not isinstance(r44r2_interface, dict)
    or r44r2_interface.get("path")
    != "scripts/data/cache_boltz2_complex_interface_evidence.py"
    or r44r2_interface.get("source_sha256")
    != "0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"
    or r44r2_resolution.get("interface_evidence", {}).get("unresolved_required")
    != []
):
    raise AuditError("R44_R2_INTERFACE_CONTRACT_REGRESSED")'''

if old_block not in text:
    raise SystemExit("R44_R4_PRECONDITION_PATCH_TARGET_NOT_FOUND")

patched = text.replace(old_block, new_block, 1)

# Change only exact stage/report identity occurrences, not arbitrary substrings.
patched = patched.replace(
    f'STAGE="{OLD_STAGE}"',
    f'STAGE="{NEW_STAGE}"',
    1,
)
patched = patched.replace(
    f'"stage": "{OLD_STAGE}"',
    f'"stage": "{NEW_STAGE}"',
    1,
)

if f'STAGE="{NEW_STAGE}"' not in patched:
    raise SystemExit("PATCHED_SHELL_STAGE_IDENTITY_MISSING")
if f'"stage": "{NEW_STAGE}"' not in patched:
    raise SystemExit("PATCHED_REPORT_STAGE_IDENTITY_MISSING")

if 'r44r3.get("validity_required_inputs_ready")' in patched:
    raise SystemExit("OLD_VALIDITY_MISSING_FIELD_CHECK_REMAINS")
if 'r44r3.get("interface_required_inputs_ready")' in patched:
    raise SystemExit("OLD_INTERFACE_MISSING_FIELD_CHECK_REMAINS")

PATCHED.write_text(patched, encoding="utf-8")
PATCHED.chmod(0o750)

# Validate all embedded Python heredocs in the patched script.
marker = "<<" + "'PY'"
lines = patched.splitlines()
blocks = []
i = 0
while i < len(lines):
    if marker in lines[i]:
        j = i + 1
        while j < len(lines) and lines[j] != "PY":
            j += 1
        if j >= len(lines):
            raise SystemExit(
                "PATCHED_SCRIPT_UNTERMINATED_PY_HEREDOC_AT_LINE:"
                + str(i + 1)
            )
        blocks.append("\n".join(lines[i + 1:j]) + "\n")
        i = j
    i += 1

ast_rows = []
for index, block in enumerate(blocks, 1):
    ast.parse(block)
    ast_rows.append({"block": index, "status": "PASS"})

META.write_text(
    json.dumps(
        {
            "status": "PASS",
            "repair":
                "R44_R4_PRECONDITION_SCHEMA_MISMATCH",
            "root_cause":
                "R44_R3_DETAILS_PRINTED_VALIDITY_INTERFACE_READINESS_BUT_JSON_REPORT_DID_NOT_PERSIST_THE_FIELDS",
            "corrected_authority_source":
                "R44_R2_JSON_SELECTED_PRODUCERS_AND_UNRESOLVED_REQUIRED_LISTS",
            "base_script": str(BASE),
            "base_script_sha256": base_sha,
            "patched_script": str(PATCHED),
            "patched_script_sha256": sha(PATCHED),
            "r44_r3_report": str(R44R3),
            "r44_r2_report": str(R44R2),
            "validity_source": VALIDITY_REL,
            "validity_source_sha256": VALIDITY_SHA,
            "interface_source": INTERFACE_REL,
            "interface_source_sha256": INTERFACE_SHA,
            "r44_r2_validity_unresolved_required": [],
            "r44_r2_interface_unresolved_required": [],
            "project_source_modified": False,
            "installed_base_script_modified": False,
            "embedded_python_blocks": len(blocks),
            "embedded_python_ast": ast_rows,
        },
        indent=2,
        sort_keys=True,
    ) + "\n",
    encoding="utf-8",
)
PY

[ "$rc" -eq 0 ] || fail "$rc" "PATCH_BUILD_FAILED"

bash -n "$PATCHED_SCRIPT" >>"$WRAPPER_LOG" 2>&1 \
  || fail 121 "PATCHED_R44_R4_BASH_N_FAILED"

sha256sum "$BASE_SCRIPT" | grep -q "^${BASE_SCRIPT_SHA}  " \
  || fail 122 "INSTALLED_R44_R4_SCRIPT_MUTATED"

# Execute the corrected audit copy.
rc=0
PROJECT="$PROJECT" \
PYTHON="$PYTHON" \
bash "$PATCHED_SCRIPT" || rc=$?

if [ "$rc" -ne 0 ]; then
  echo "R44_R4_PRECONDITION_SCHEMA_REPAIRED=true"
  echo "R44_R4_FAILURE_WAS_AUDIT_SCHEMA_MISMATCH_NOT_VALIDITY_REGRESSION=true"
  echo "PATCH_META=${PATCH_META}"
  echo "PATCHED_BASE_SCRIPT=${PATCHED_SCRIPT}"
  echo "PATCHED_BASE_SCRIPT_SHA256=$(sha256sum "$PATCHED_SCRIPT" | awk '{print $1}')"
  fail "$rc" "CORRECTED_CONTEXT_IDENTITY_SCAFFOLD_COVERAGE_AUDIT_FAILED"
fi

[ -f "$PATCHED_REPORT" ] || fail 123 "PATCHED_REPORT_MISSING"
[ -f "$PATCHED_DETAILS" ] || fail 123 "PATCHED_DETAILS_MISSING"

# Validate nonexecuting invariants.
rc=0
"$PYTHON" - \
  "$PATCHED_REPORT" "$PATCH_META" >>"$WRAPPER_LOG" 2>&1 <<'PY' || rc=$?
import json
import sys
from pathlib import Path

_, report_s, meta_s = sys.argv

report = json.loads(Path(report_s).read_text(encoding="utf-8"))
meta = json.loads(Path(meta_s).read_text(encoding="utf-8"))

if report.get("stage") != "120F30E_R9F_C3_R8C13_R44_R4_R1":
    raise SystemExit("PATCHED_REPORT_STAGE_DIFFERS")

if report.get("status") != "PASS":
    raise SystemExit("PATCHED_REPORT_NOT_PASS")

if meta.get("project_source_modified") is not False:
    raise SystemExit("PATCH_META_PROJECT_SOURCE_MODIFIED")

for key in (
    "source_modified",
    "gpu_used",
    "esmfold_model_loaded",
    "esmfold_inference_executed",
    "boltz_model_loaded",
    "boltz_inference_executed",
    "terminal_evaluation_started",
    "mcts_used",
    "native_backup_started",
    "training_started",
    "promotion_started",
    "checkpoint_modified",
    "registry_modified",
    "replay_modified",
    "ledger_modified",
    "wave2_modified",
    "terminal_reward_thresholds_modified",
    "promotion_thresholds_modified",
    "dynamic_artifact_producers_bound",
    "real_terminal_execution_allowed",
    "first_real_smoke_allowed",
):
    if report.get(key) is not False:
        raise SystemExit(
            "PATCHED_REPORT_EXPECTED_FALSE:"
            + key
        )
PY

[ "$rc" -eq 0 ] || fail "$rc" "PATCHED_REPORT_INVARIANT_VALIDATION_FAILED"

sha256sum "$BASE_SCRIPT" | grep -q "^${BASE_SCRIPT_SHA}  " \
  || fail 124 "INSTALLED_R44_R4_SCRIPT_CHANGED"

echo "R44_R4_PRECONDITION_SCHEMA_REPAIRED=true"
echo "R44_R4_FAILURE_WAS_AUDIT_SCHEMA_MISMATCH_NOT_VALIDITY_REGRESSION=true"
echo "R44_R2_VALIDITY_CONTRACT_REVALIDATED=true"
echo "R44_R2_INTERFACE_CONTRACT_REVALIDATED=true"
echo "INSTALLED_BASE_SCRIPT_MODIFIED=false"
echo "PROJECT_SOURCE_MODIFIED=false"
echo "PATCH_META=${PATCH_META}"
echo "PATCH_META_SHA256=$(sha256sum "$PATCH_META" | awk '{print $1}')"
echo "PATCHED_BASE_SCRIPT=${PATCHED_SCRIPT}"
echo "PATCHED_BASE_SCRIPT_SHA256=$(sha256sum "$PATCHED_SCRIPT" | awk '{print $1}')"

grep -E \
'^(CLASSIFICATION|R44_R3_VALIDATED|CURRENT_TERMINAL_KEY_COUNT|CURRENT_CANDIDATE_ID_COUNT|CURRENT_ROOT_ID_COUNT|CURRENT_SCAFFOLD_ID_COUNT|CURRENT_TARGET_ID_COUNT|CURRENT_SCAFFOLD_IDS|CURRENT_TARGET_IDS|HISTORICAL_MONOMER_INVOCATION_COUNT|CONTEXT_CANDIDATE_COUNT|CONTEXT_ARTIFACT_SELECTED|CONTEXT_ARTIFACT_SHA256|CONTEXT_ARTIFACT_SELECTION_REASON|CONTEXT_IDENTITY_OVERLAP_COUNT|CONTEXT_SCAFFOLD_COVERAGE|CONTEXT_TARGET_COVERAGE|SCAFFOLD_CANDIDATE_COUNT|SCAFFOLD_ROOT_SELECTED|SCAFFOLD_ROOT_STRUCTURE_COUNT|SCAFFOLD_ROOT_MANIFEST_SHA256|SCAFFOLD_ROOT_SELECTION_REASON|SCAFFOLD_ROOT_MATCHED_CURRENT_SCAFFOLD_COUNT|SCAFFOLD_ROOT_CURRENT_SCAFFOLD_COVERAGE|MONOMER_REQUIRED_INPUTS_READY|VALIDITY_REQUIRED_INPUTS_READY|INTERFACE_REQUIRED_INPUTS_READY|DYNAMIC_PROVENANCE_CHAIN_READY|BLOCKERS|DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT|DYNAMIC_PROVENANCE_FINGERPRINT|DYNAMIC_PROVENANCE_AUTHORITY_SHA256|DYNAMIC_PROVENANCE_AUTHORITY|DYNAMIC_PROVENANCE_AUTHORITY_CREATED|DYNAMIC_ARTIFACT_PRODUCERS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$PATCHED_DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${PATCHED_REPORT}"
echo "DETAILS=${PATCHED_DETAILS}"
echo "LOG=${PATCHED_LOG}"
echo "EXCERPTS=${PATCHED_EXCERPTS}"
echo "WRAPPER_LOG=${WRAPPER_LOG}"
