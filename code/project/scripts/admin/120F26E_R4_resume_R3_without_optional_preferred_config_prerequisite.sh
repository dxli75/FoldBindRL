#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R4
#
# Repair target:
#   120F26E_R3 failed BEFORE Anchor Realization because it treated the optional
#   preferred config:
#     configs/learning_cycles/pdl1_generic_v1_interleaved.json
#   as a hard prerequisite.
#
# This wrapper performs a surgical runtime-only repair:
#   - verifies the exact installed R3 script SHA256;
#   - patches ONLY the R3 prerequisite loop in a /tmp copy so the optional
#     preferred config is not required;
#   - leaves R3's downstream resolver/execution logic unchanged;
#   - syntax-checks the patched copy before execution;
#   - does not modify project source/config/checkpoint/reward/backup state.
#
# The production resolver contract already permits:
#   preferred config if present -> otherwise scan installed configs.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26E_R4_resume_R3_without_optional_preferred_config_prerequisite.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local r3="$project/scripts/admin/120F26E_R3_resume_anchor_with_exact_interaction_field_authority.sh"
    local expected_r3_sha="1c8a265aecee7eb532ddf2989a3f7d9db25c80f9a61eaa2a601e27df5694879f"
    local preferred="$project/configs/learning_cycles/pdl1_generic_v1_interleaved.json"

    local patched="$tmp/120F26E_R4_patched_R3_runtime.sh"
    local patch_report="$tmp/120F26E_R4_patch_report.json"
    local wrapper_log="$tmp/120F26E_R4_resume_anchor.log"
    local summary="$tmp/120F26E_R4_SUMMARY.txt"
    local r3_summary="$tmp/120F26E_R3_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$wrapper_log"

    local rc=0

    for p in "$python_bin" "$r3"; do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$wrapper_log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R4_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$wrapper_log"
        } | tee "$summary"
        return 126
    fi

    local r3_sha
    r3_sha="$(sha256sum "$r3" | awk '{print $1}')"
    if [ "$r3_sha" != "$expected_r3_sha" ]; then
        {
            echo "STAGE_120F26E_R4_STATUS=FAIL"
            echo "REASON=INSTALLED_R3_SHA_DIFFERS"
            echo "EXPECTED_R3_SHA256=$expected_r3_sha"
            echo "ACTUAL_R3_SHA256=$r3_sha"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$wrapper_log"
        } | tee "$summary"
        return 126
    fi

    # If the preferred config now exists, no patch is needed; execute the exact
    # installed R3 unchanged.
    if [ -e "$preferred" ]; then
        echo "R4_MODE=R3_UNCHANGED_PREFERRED_CONFIG_NOW_PRESENT" >> "$wrapper_log"
        PROJECT="$project" PYTHON="$python_bin" LOG_ROOT="$tmp" \
            bash "$r3" | tee -a "$wrapper_log"
        rc="${PIPESTATUS[0]}"
    else
        "$python_bin" - \
            "$r3" "$patched" "$patch_report" \
            >> "$wrapper_log" 2>&1 <<'PY' || rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

src = Path(sys.argv[1]).resolve()
dst = Path(sys.argv[2]).resolve()
report = Path(sys.argv[3]).resolve()

text = src.read_text(encoding="utf-8", errors="strict")
literal = "configs/learning_cycles/pdl1_generic_v1_interleaved.json"

if literal not in text:
    raise SystemExit("F26E_R4_R3_PREFERRED_CONFIG_LITERAL_NOT_FOUND")

# Resolve the shell variable bound to the optional preferred config.
assignment_patterns = [
    re.compile(
        r'(?m)^\s*(?:local\s+)?(?P<var>[A-Za-z_][A-Za-z0-9_]*)='
        r'(?P<q>["\']?)\$project/' + re.escape(literal) + r'(?P=q)\s*$'
    ),
    re.compile(
        r'(?m)^\s*(?:local\s+)?(?P<var>[A-Za-z_][A-Za-z0-9_]*)='
        r'(?P<q>["\']?)\$\{project\}/' + re.escape(literal) + r'(?P=q)\s*$'
    ),
]

var = None
for pat in assignment_patterns:
    m = pat.search(text)
    if m:
        var = m.group("var")
        break

if var is None:
    raise SystemExit("F26E_R4_PREFERRED_CONFIG_VARIABLE_NOT_FOUND")

# Identify prerequisite for-loop(s). We only accept a loop that:
#   - contains the preferred-config variable in the iteration list, and
#   - records MISSING=... inside the loop body.
loop_re = re.compile(
    r'(?ms)(?P<head>^\s*for\s+[A-Za-z_][A-Za-z0-9_]*\s+in\b)'
    r'(?P<items>.*?)'
    r'(?P<do>^\s*do\s*$)'
    r'(?P<body>.*?)'
    r'(?P<done>^\s*done\s*$)'
)

matches = []
for m in loop_re.finditer(text):
    items = m.group("items")
    body = m.group("body")
    var_tokens = (
        f'"${var}"',
        f"'${var}'",
        f"${var}",
        f'"${{{var}}}"',
        f"'${{{var}}}'",
        f"${{{var}}}",
    )
    if any(tok in items for tok in var_tokens) and "MISSING=" in body:
        matches.append(m)

if len(matches) != 1:
    raise SystemExit(
        "F26E_R4_PREREQUISITE_LOOP_COUNT_DIFFERS:"
        + str(len(matches))
        + ":preferred_var="
        + var
    )

m = matches[0]
items = m.group("items")
before_items = items

# Remove ONLY the optional preferred-config token from the prerequisite list.
token_patterns = [
    re.compile(r'"?\$\{' + re.escape(var) + r'\}"?'),
    re.compile(r"'?\$\{" + re.escape(var) + r"\}'?"),  # defensive; normally no match
    re.compile(r'"?\$' + re.escape(var) + r'"?'),
    re.compile(r"'?\$" + re.escape(var) + r"'?"),
]

patched_items = items
for pat in token_patterns:
    patched_items = pat.sub("", patched_items)

if patched_items == before_items:
    raise SystemExit("F26E_R4_PREFERRED_CONFIG_TOKEN_NOT_REMOVED")

replacement = (
    m.group("head")
    + patched_items
    + m.group("do")
    + m.group("body")
    + m.group("done")
)

patched = text[:m.start()] + replacement + text[m.end():]

# Guardrails: assignment/downstream resolver remain intact; only one loop span changes.
if literal not in patched:
    raise SystemExit("F26E_R4_DOWNSTREAM_PREFERRED_CONFIG_REFERENCE_WAS_REMOVED")
if patched.count(literal) != text.count(literal):
    raise SystemExit("F26E_R4_PREFERRED_LITERAL_COUNT_CHANGED")
if len(patched) >= len(text):
    raise SystemExit("F26E_R4_PATCH_DID_NOT_SHRINK_PREREQUISITE_TOKEN")

dst.write_text(patched, encoding="utf-8")
dst.chmod(0o750)

def sha256(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()

payload = {
    "status": "PASS",
    "repair_scope": "RUNTIME_ONLY_OPTIONAL_PREFERRED_CONFIG_PREREQUISITE_REMOVAL",
    "installed_r3": str(src),
    "installed_r3_sha256": sha256(src),
    "patched_runtime_copy": str(dst),
    "patched_runtime_sha256": sha256(dst),
    "preferred_config_variable": var,
    "preferred_config_literal": literal,
    "prerequisite_loop_count": len(matches),
    "project_source_modified": False,
    "project_config_modified": False,
    "terminal_reward_mapping_started_by_wrapper": False,
    "mcts_backup_started_by_wrapper": False,
}
report.write_text(
    json.dumps(payload, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F26E_R4_RUNTIME_PATCH=PASS")
print("PREFERRED_CONFIG_VARIABLE=" + var)
print("PATCHED_RUNTIME_COPY=" + str(dst))
print("PATCHED_RUNTIME_SHA256=" + sha256(dst))
PY

        if [ "$rc" -ne 0 ]; then
            {
                echo "STAGE_120F26E_R4_STATUS=FAIL"
                echo "REASON=R3_RUNTIME_PATCH_FAILED"
                echo "ANCHOR_REALIZATION_STARTED=false"
                echo "TERMINAL_REWARD_MAPPING_STARTED=false"
                echo "MCTS_BACKUP_STARTED=false"
                echo "GPU_REQUIRED=false"
                echo "PATCH_REPORT=$patch_report"
                echo "LOG=$wrapper_log"
            } | tee "$summary"
            return 126
        fi

        if ! bash -n "$patched"; then
            {
                echo "STAGE_120F26E_R4_STATUS=FAIL"
                echo "REASON=PATCHED_R3_BASH_SYNTAX_FAILED"
                echo "ANCHOR_REALIZATION_STARTED=false"
                echo "TERMINAL_REWARD_MAPPING_STARTED=false"
                echo "MCTS_BACKUP_STARTED=false"
                echo "GPU_REQUIRED=false"
                echo "PATCHED_RUNTIME_COPY=$patched"
                echo "PATCH_REPORT=$patch_report"
                echo "LOG=$wrapper_log"
            } | tee "$summary"
            return 126
        fi

        echo "F26E_R4_PATCHED_R3_EXECUTION_START=true" >> "$wrapper_log"

        PROJECT="$project" PYTHON="$python_bin" LOG_ROOT="$tmp" \
            bash "$patched" | tee -a "$wrapper_log"
        rc="${PIPESTATUS[0]}"
    fi

    local r3_sha_after
    r3_sha_after="$(sha256sum "$r3" | awk '{print $1}')"
    if [ "$r3_sha_after" != "$expected_r3_sha" ]; then
        {
            echo "STAGE_120F26E_R4_STATUS=FAIL"
            echo "REASON=INSTALLED_R3_CHANGED_DURING_R4"
            echo "ANCHOR_REALIZATION_STARTED=unknown"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$wrapper_log"
        } | tee "$summary"
        return 126
    fi

    if [ "$rc" -ne 0 ]; then
        local upstream_reason="R3_EXECUTION_FAILED"
        local anchor_started="unknown"
        if [ -f "$r3_summary" ]; then
            upstream_reason="$(awk -F= '$1=="REASON"{print substr($0,index($0,"=")+1); exit}' "$r3_summary")"
            anchor_started="$(awk -F= '$1=="ANCHOR_REALIZATION_STARTED"{print substr($0,index($0,"=")+1); exit}' "$r3_summary")"
            [ -n "$upstream_reason" ] || upstream_reason="R3_EXECUTION_FAILED"
            [ -n "$anchor_started" ] || anchor_started="unknown"
        fi
        {
            echo "STAGE_120F26E_R4_STATUS=FAIL"
            echo "REASON=$upstream_reason"
            echo "ANCHOR_REALIZATION_STARTED=$anchor_started"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "R3_SUMMARY=$r3_summary"
            echo "PATCH_REPORT=$patch_report"
            echo "LOG=$wrapper_log"
        } | tee "$summary"
        return 126
    fi

    # R3's own PASS is authoritative. Do not infer PASS from exit code alone.
    if [ ! -f "$r3_summary" ] || ! grep -q '^STAGE_120F26E_R3_STATUS=PASS$' "$r3_summary"; then
        {
            echo "STAGE_120F26E_R4_STATUS=FAIL"
            echo "REASON=R3_PASS_SUMMARY_NOT_CONFIRMED"
            echo "ANCHOR_REALIZATION_STARTED=unknown"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "R3_SUMMARY=$r3_summary"
            echo "PATCH_REPORT=$patch_report"
            echo "LOG=$wrapper_log"
        } | tee "$summary"
        return 126
    fi

    local anchor_sha anchor_path
    anchor_sha="$(awk -F= '$1=="ANCHOR_REALIZATION_SHA256"{print substr($0,index($0,"=")+1); exit}' "$r3_summary")"
    anchor_path="$(awk -F= '$1=="ANCHOR_REALIZATION_PATH"{print substr($0,index($0,"=")+1); exit}' "$r3_summary")"

    {
        echo "STAGE_120F26E_R4_STATUS=PASS"
        echo "R3_OPTIONAL_PREFERRED_CONFIG_PREREQUISITE_REPAIRED=true"
        echo "INSTALLED_R3_UNCHANGED=true"
        echo "PROJECT_SOURCE_MODIFIED=false"
        echo "PROJECT_CONFIG_MODIFIED=false"
        echo "TERMINAL_REWARD_MAPPING_STARTED=false"
        echo "MCTS_BACKUP_STARTED=false"
        echo "GPU_REQUIRED=false"
        [ -n "$anchor_sha" ] && echo "ANCHOR_REALIZATION_SHA256=$anchor_sha"
        [ -n "$anchor_path" ] && echo "ANCHOR_REALIZATION_PATH=$anchor_path"
        echo "PATCH_REPORT=$patch_report"
        echo "R3_SUMMARY=$r3_summary"
        echo "LOG=$wrapper_log"
        echo "NEXT=120F26F_BUILD_FROZEN_TERMINAL_MAPPING_FOR_ALL_5_CANDIDATES"
    } | tee "$summary"

    return 0
}

main "$@"
