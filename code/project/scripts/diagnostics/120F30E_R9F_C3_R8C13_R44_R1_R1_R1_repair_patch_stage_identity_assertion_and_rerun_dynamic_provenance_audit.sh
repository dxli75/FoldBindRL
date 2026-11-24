#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R44_R1_R1_R1"
TMP_ROOT="/tmp/a_x"

BASE_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R44_R1_repair_role_semantics_and_audit_exact_dynamic_artifact_provenance_chain.sh"
BASE_SCRIPT_SHA="5cbb9ca9bd8f8b68687480de2da90c9dd35d772f9dc07fbb129e7c2073bd9861"

FAILED_WRAPPER="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R44_R1_R1_repair_filename_too_long_path_guard_and_rerun_focused_dynamic_provenance_audit.sh"
FAILED_WRAPPER_SHA="430d5a58255be86d80c0b4ad7720e26e04586210b8abc0394a5bff4d454f5aae"

R44_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_dynamic_artifact_producer_chain.json"
R43_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R43_legacy_binding_install.json"

PATCHED_SCRIPT="${TMP_ROOT}/${STAGE}_patched_base.sh"
PATCH_META="${TMP_ROOT}/${STAGE}_patch_meta.json"
WRAPPER_LOG="${TMP_ROOT}/${STAGE}_wrapper.log"

PATCHED_REPORT="${TMP_ROOT}/${STAGE}_focused_dynamic_provenance.json"
PATCHED_DETAILS="${TMP_ROOT}/${STAGE}_focused_dynamic_provenance.txt"
PATCHED_LOG="${TMP_ROOT}/${STAGE}_focused_dynamic_provenance.log"
PATCHED_EXCERPTS="${TMP_ROOT}/${STAGE}_focused_dynamic_provenance_excerpts.txt"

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

[ -f "$BASE_SCRIPT" ] || fail 120 "BASE_R44_R1_SCRIPT_MISSING"
[ -f "$FAILED_WRAPPER" ] || fail 120 "FAILED_R44_R1_R1_WRAPPER_MISSING"
[ -f "$R44_REPORT" ] || fail 120 "R44_REPORT_MISSING"
[ -f "$R43_REPORT" ] || fail 120 "R43_REPORT_MISSING"
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

sha256sum "$BASE_SCRIPT" | grep -q "^${BASE_SCRIPT_SHA}  " \
  || fail 120 "BASE_R44_R1_SCRIPT_SHA_DIFFERS"

sha256sum "$FAILED_WRAPPER" | grep -q "^${FAILED_WRAPPER_SHA}  " \
  || fail 120 "FAILED_R44_R1_R1_WRAPPER_SHA_DIFFERS"

rm -f \
  "$PATCHED_SCRIPT" \
  "$PATCH_META" \
  "$PATCHED_REPORT" \
  "$PATCHED_DETAILS" \
  "$PATCHED_LOG" \
  "$PATCHED_EXCERPTS"

# ---------------------------------------------------------------------------
# Build a temporary repaired copy of R44_R1.
#
# Two script-level defects are repaired:
#   A) R44_R1's path resolver can stat a huge diagnostic payload as a path.
#   B) R44_R1_R1's patcher asserted OLD_STAGE not in patched text even though
#      NEW_STAGE extends OLD_STAGE (e.g. R44_R1_R1 contains R44_R1), which makes
#      the assertion self-failing.
#
# No installed audit script or project source is modified.
# ---------------------------------------------------------------------------
rc=0
"$PYTHON" - \
  "$BASE_SCRIPT" "$BASE_SCRIPT_SHA" \
  "$PATCHED_SCRIPT" "$PATCH_META" >>"$WRAPPER_LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from pathlib import Path

_, base_s, base_sha, patched_s, meta_s = sys.argv
BASE = Path(base_s).resolve()
PATCHED = Path(patched_s).resolve()
META = Path(meta_s).resolve()

OLD_STAGE = "120F30E_R9F_C3_R8C13_R44_R1"
NEW_STAGE = "120F30E_R9F_C3_R8C13_R44_R1_R1_R1"

def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

if sha(BASE) != base_sha:
    raise SystemExit("BASE_SCRIPT_SHA_DIFFERS_INSIDE_PATCHER")

text = BASE.read_text(encoding="utf-8")

start_marker = "def find_upstream_portfolio_artifact("
end_marker = (
    "\n\n# ------------------------------------------------------------------\n"
    "# Preconditions and correction of R44 role semantics."
)

start = text.find(start_marker)
if start < 0:
    raise SystemExit("PATCH_TARGET_FUNCTION_START_NOT_FOUND")

end = text.find(end_marker, start)
if end < 0:
    raise SystemExit("PATCH_TARGET_FUNCTION_END_NOT_FOUND")

old_function = text[start:end]

safe_function = r'''def find_upstream_portfolio_artifact(
    documents: list[
        tuple[str, dict[str, Any]]
    ],
) -> list[dict[str, Any]]:
    # Resolve only bounded, syntactically plausible path values.
    # Long diagnostic payload strings are provenance text, not file paths.

    def candidate_paths(value: str) -> list[Path]:
        value = value.strip()

        if (
            not value
            or len(value) > 1024
            or "\n" in value
            or "\r" in value
            or "\x00" in value
        ):
            return []

        # Reject serialized payloads and shell-style aggregate assignments.
        if any(
            token in value
            for token in (
                "[{",
                "}]",
                "{\"",
                "\":",
                "=[{",
            )
        ):
            return []

        if value.startswith("/"):
            return [Path(value)]

        if value.startswith(
            (
                "http://",
                "https://",
                "sha256:",
            )
        ):
            return []

        if "/" not in value:
            return []

        # Conservative FoldBindRL project-relative path character surface.
        if (
            re.fullmatch(
                r"[A-Za-z0-9._@+\-=/]+",
                value,
            )
            is None
        ):
            return []

        return [PROJECT / value]

    rows = []

    for label, document in documents:
        for record in recursive_string_records(
            document
        ):
            json_path = record["json_path"]
            value = record["value"]

            low_path = json_path.lower()
            low_value = value.lower()
            if (
                "portfolio" not in low_path
                and "portfolio" not in low_value
            ):
                continue

            for candidate in candidate_paths(
                value
            ):
                try:
                    if not candidate.is_file():
                        continue
                    observed_sha = sha(
                        candidate
                    )
                    resolved = str(
                        candidate.resolve()
                    )
                except (
                    OSError,
                    RuntimeError,
                    ValueError,
                ):
                    # Invalid/overlong evidence is skipped, not fatal.
                    continue

                rows.append(
                    {
                        "source": label,
                        "json_path": json_path,
                        "path": resolved,
                        "sha256": observed_sha,
                    }
                )

    unique = {}
    for row in rows:
        unique[
            (
                row["source"],
                row["json_path"],
                row["path"],
            )
        ] = row

    return list(unique.values())'''

patched = (
    text[:start]
    + safe_function
    + text[end:]
)

# One-pass stage identity replacement is valid; the replacement naturally
# contains OLD_STAGE as a prefix.  Validate standalone OLD_STAGE tokens with
# identifier boundaries instead of substring membership.
patched = patched.replace(
    OLD_STAGE,
    NEW_STAGE,
)

standalone_old_stage = re.compile(
    r"(?<![A-Za-z0-9_])"
    + re.escape(OLD_STAGE)
    + r"(?![A-Za-z0-9_])"
)

if standalone_old_stage.search(
    patched
):
    raise SystemExit(
        "STANDALONE_OLD_STAGE_TOKEN_REMAINS_AFTER_PATCH"
    )

if (
    f'STAGE="{NEW_STAGE}"'
    not in patched
):
    raise SystemExit(
        "NEW_STAGE_SHELL_IDENTITY_MISSING"
    )

# The embedded Python report should also carry the new stage.
if (
    f'"{NEW_STAGE}"'
    not in patched
):
    raise SystemExit(
        "NEW_STAGE_PYTHON_IDENTITY_MISSING"
    )

if (
    patched.count(
        "def find_upstream_portfolio_artifact("
    )
    != 1
):
    raise SystemExit(
        "PATCHED_FUNCTION_COUNT_DIFFERS"
    )

for required in (
    "len(value) > 1024",
    "except (",
    "OSError,",
    "re.fullmatch(",
):
    if required not in patched:
        raise SystemExit(
            "PATH_GUARD_TOKEN_MISSING:"
            + required
        )

PATCHED.write_text(
    patched,
    encoding="utf-8",
)
PATCHED.chmod(0o750)

# Validate embedded Python blocks in the patched audit script.
# Build the heredoc marker dynamically so this validator source is not itself
# mistaken for a shell heredoc by external validators.
heredoc_marker = "<<" + "'PY'"

lines = patched.splitlines()
blocks = []
i = 0
while i < len(lines):
    if heredoc_marker in lines[i]:
        j = i + 1
        while (
            j < len(lines)
            and lines[j] != "PY"
        ):
            j += 1
        if j >= len(lines):
            raise SystemExit(
                "PATCHED_SCRIPT_UNTERMINATED_PY_HEREDOC_AT_LINE:"
                + str(i + 1)
            )
        blocks.append(
            "\n".join(
                lines[i + 1:j]
            )
            + "\n"
        )
        i = j
    i += 1

ast_rows = []
for index, block in enumerate(
    blocks,
    1,
):
    ast.parse(block)
    ast_rows.append(
        {
            "block": index,
            "status": "PASS",
        }
    )

META.write_text(
    json.dumps(
        {
            "status": "PASS",
            "repair":
                "R44_R1_PATH_GUARD_AND_R44_R1_R1_STAGE_ASSERTION",
            "original_r44_r1_failure":
                "OSError_Errno_36_FILE_NAME_TOO_LONG",
            "r44_r1_r1_patch_build_failure":
                "OLD_STAGE_SUBSTRING_ASSERTION_SELF_MATCHED_NEW_STAGE_PREFIX",
            "base_script":
                str(BASE),
            "base_script_sha256":
                base_sha,
            "patched_script":
                str(PATCHED),
            "patched_script_sha256":
                sha(PATCHED),
            "old_function_sha256":
                hashlib.sha256(
                    old_function.encode(
                        "utf-8"
                    )
                ).hexdigest(),
            "new_function_sha256":
                hashlib.sha256(
                    safe_function.encode(
                        "utf-8"
                    )
                ).hexdigest(),
            "path_length_guard":
                True,
            "serialized_payload_rejection":
                True,
            "relative_path_syntax_guard":
                True,
            "path_oserror_caught":
                True,
            "stage_identity_assertion_repaired":
                True,
            "standalone_old_stage_token_absent":
                True,
            "project_source_modified":
                False,
            "installed_base_script_modified":
                False,
            "embedded_python_blocks":
                len(blocks),
            "embedded_python_ast":
                ast_rows,
        },
        indent=2,
        sort_keys=True,
    )
    + "\n",
    encoding="utf-8",
)
PY

[ "$rc" -eq 0 ] \
  || fail "$rc" "PATCH_BUILD_FAILED"

bash -n "$PATCHED_SCRIPT" \
  >>"$WRAPPER_LOG" 2>&1 \
  || fail 121 "PATCHED_BASE_BASH_N_FAILED"

# The installed base audit remains immutable.
sha256sum "$BASE_SCRIPT" \
  | grep -q "^${BASE_SCRIPT_SHA}  " \
  || fail 122 "INSTALLED_BASE_SCRIPT_MUTATED_DURING_PATCH"

# ---------------------------------------------------------------------------
# Execute the repaired temporary audit copy.
# ---------------------------------------------------------------------------
rc=0
PROJECT="$PROJECT" \
PYTHON="$PYTHON" \
bash "$PATCHED_SCRIPT" \
  || rc=$?

if [ "$rc" -ne 0 ]; then
  echo "R44_R1_PATH_GUARD_REPAIRED=true"
  echo "R44_R1_R1_PATCH_BUILD_LOGIC_REPAIRED=true"
  echo "PATCH_META=${PATCH_META}"
  echo "PATCHED_BASE_SCRIPT=${PATCHED_SCRIPT}"
  echo "PATCHED_BASE_SCRIPT_SHA256=$(sha256sum "$PATCHED_SCRIPT" | awk '{print $1}')"
  fail "$rc" "REPAIRED_FOCUSED_DYNAMIC_PROVENANCE_AUDIT_FAILED"
fi

[ -f "$PATCHED_REPORT" ] \
  || fail 123 "PATCHED_REPORT_MISSING"
[ -f "$PATCHED_DETAILS" ] \
  || fail 123 "PATCHED_DETAILS_MISSING"

# ---------------------------------------------------------------------------
# Validate rerun report and frozen invariants.
# ---------------------------------------------------------------------------
rc=0
"$PYTHON" - \
  "$PATCHED_REPORT" \
  "$PATCH_META" >>"$WRAPPER_LOG" 2>&1 <<'PY' || rc=$?
import json
import sys
from pathlib import Path

_, report_s, meta_s = sys.argv
report = json.loads(
    Path(report_s).read_text(
        encoding="utf-8"
    )
)
meta = json.loads(
    Path(meta_s).read_text(
        encoding="utf-8"
    )
)

if (
    report.get("stage")
    != "120F30E_R9F_C3_R8C13_R44_R1_R1_R1"
):
    raise SystemExit(
        "REPAIRED_REPORT_STAGE_DIFFERS"
    )

if report.get("status") != "PASS":
    raise SystemExit(
        "REPAIRED_REPORT_NOT_PASS"
    )

for key in (
    "path_length_guard",
    "path_oserror_caught",
    "stage_identity_assertion_repaired",
    "standalone_old_stage_token_absent",
):
    if meta.get(key) is not True:
        raise SystemExit(
            "PATCH_META_REQUIRED_FALSE:"
            + key
        )

if (
    meta.get(
        "project_source_modified"
    )
    is not False
):
    raise SystemExit(
        "PATCH_META_SOURCE_MODIFIED"
    )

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
            "REPAIRED_REPORT_EXPECTED_FALSE:"
            + key
        )
PY

[ "$rc" -eq 0 ] \
  || fail "$rc" "REPAIRED_REPORT_INVARIANT_VALIDATION_FAILED"

sha256sum "$BASE_SCRIPT" \
  | grep -q "^${BASE_SCRIPT_SHA}  " \
  || fail 124 "INSTALLED_BASE_SCRIPT_CHANGED"

echo "R44_R1_PATH_GUARD_REPAIRED=true"
echo "R44_R1_R1_PATCH_BUILD_LOGIC_REPAIRED=true"
echo "R44_R1_R1_ROOT_CAUSE=OLD_STAGE_SUBSTRING_ASSERTION_SELF_MATCHED_NEW_STAGE_PREFIX"
echo "INSTALLED_BASE_SCRIPT_MODIFIED=false"
echo "PROJECT_SOURCE_MODIFIED=false"
echo "PATCH_META=${PATCH_META}"
echo "PATCH_META_SHA256=$(sha256sum "$PATCH_META" | awk '{print $1}')"
echo "PATCHED_BASE_SCRIPT=${PATCHED_SCRIPT}"
echo "PATCHED_BASE_SCRIPT_SHA256=$(sha256sum "$PATCHED_SCRIPT" | awk '{print $1}')"

grep -E \
'^(CLASSIFICATION|R44_ROLE_SEMANTICS_REPAIRED|R44_ORIGINAL_BLOCKERS|PORTFOLIO_ROLE_MODE|PORTFOLIO_UPSTREAM_BASE_READY|PORTFOLIO_UPSTREAM_BASE_EVIDENCE_COUNT|MONOMER_GATE_PRODUCER|MONOMER_GATE_PRODUCER_SHA256|VALIDITY_GATE_PRODUCER|VALIDITY_GATE_PRODUCER_SHA256|INTERFACE_EVIDENCE_PRODUCER|INTERFACE_EVIDENCE_PRODUCER_SHA256|MONOMER_RESIDENT_PDB_COMPATIBILITY_MANIFEST_REQUIRED|MONOMER_UNRESOLVED_AFTER_COMPATIBILITY_COUNT|CORRECTED_GRAPH_REACHABLE_NODES|DYNAMIC_PROVENANCE_CHAIN_READY|BLOCKERS|DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT|DYNAMIC_PROVENANCE_FINGERPRINT|DYNAMIC_PROVENANCE_AUTHORITY_SHA256|DYNAMIC_PROVENANCE_AUTHORITY|DYNAMIC_PROVENANCE_AUTHORITY_CREATED|DYNAMIC_ARTIFACT_PRODUCERS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$PATCHED_DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${PATCHED_REPORT}"
echo "DETAILS=${PATCHED_DETAILS}"
echo "LOG=${PATCHED_LOG}"
echo "EXCERPTS=${PATCHED_EXCERPTS}"
echo "WRAPPER_LOG=${WRAPPER_LOG}"
