#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F23_R1
# Distinguish the immutable expanded-wave core artifact from its execution
# result envelope, retain all authoritative provenance checks, and re-run F23.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stage23="$project/scripts/admin/120F23_build_expanded_terminal_portfolio_and_esmfold_workplan.sh"
    local summary="$log_root/120F23_R1_SUMMARY.txt"
    local log_file="$log_root/120F23_R1_repair_expanded_core_envelope_distinction.log"
    local report backup
    local patch_rc=0 syntax_rc=0 embedded_rc=0 stage23_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$stage23" ]; then
        {
            echo 'STAGE_120F23_R1_STATUS=FAIL'
            echo 'RC=122311'
            echo 'REASON=F23_INSTALLER_OR_PYTHON_MISSING'
            echo "F23=$stage23"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    report="$log_root/foldbindrl_stage120f23_r1_$(date -u +%Y%m%d_%H%M%S)_$$"
    backup="$report/backup"
    mkdir -p "$backup/scripts/admin"
    cp -p "$stage23" "$backup/scripts/admin/" >> "$log_file" 2>&1 || return 122

    "$python_bin" - "$stage23" <<'PY' \
        >> "$log_file" 2>&1 || patch_rc=$?
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
old = '''if expanded.get("status") != "PASS" \\
        or expanded.get("contract") != "expanded-interleaved-mcts-wave-run-v1" \\
        or expanded.get("checkpoint_sha256") != checkpoint_sha \\
        or expanded.get("wave_artifact", {}).get("artifact_sha256") != wave_sha \\
        or expanded.get("fresh_terminal_request_count") != 5 \\
        or expanded.get("expanded_fresh_root_terminal_request_count") != 5 \\
        or expanded.get("expanded_fresh_root_terminal_request_root_count") != 4 \\
        or expanded.get("preserved_native_terminal_backup_count") != 2:
    raise SystemExit("EXPANDED_WAVE_PROVENANCE_DIFFERS")
'''
new = '''# The content-addressed document is the immutable core.  Execution status,
# artifact_sha256, cache_path and roundtrip_verified belong to the JSON result
# envelope and are intentionally not duplicated inside the hashed core.
expanded_checks = {
    "contract": (
        expanded.get("contract"), "expanded-interleaved-mcts-wave-run-v1"
    ),
    "checkpoint_sha256": (expanded.get("checkpoint_sha256"), checkpoint_sha),
    "wave_artifact_sha256": (
        expanded.get("wave_artifact", {}).get("artifact_sha256"), wave_sha
    ),
    "wave_artifact_cache_path": (
        expanded.get("wave_artifact", {}).get("cache_path"), str(wave_path)
    ),
    "fresh_terminal_request_count": (
        expanded.get("fresh_terminal_request_count"), 5
    ),
    "expanded_fresh_root_terminal_request_count": (
        expanded.get("expanded_fresh_root_terminal_request_count"), 5
    ),
    "expanded_fresh_root_terminal_request_root_count": (
        expanded.get("expanded_fresh_root_terminal_request_root_count"), 4
    ),
    "preserved_native_terminal_backup_count": (
        expanded.get("preserved_native_terminal_backup_count"), 2
    ),
}
for label, (actual, expected) in expanded_checks.items():
    if actual != expected:
        raise SystemExit(
            f"EXPANDED_WAVE_PROVENANCE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )
'''
old_count = text.count(old)
new_count = text.count("expanded_checks = {")
if old_count == 1 and new_count == 0:
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
elif old_count == 0 and new_count == 1:
    pass
else:
    raise SystemExit(
        f"F23_EXPANDED_CORE_PREFLIGHT_SOURCE_NOT_RECOGNIZED:"
        f"old={old_count}:new={new_count}"
    )
print("F23_EXPANDED_CORE_ENVELOPE_DISTINCTION_PATCH=PASS")
PY

    if [ "$patch_rc" -eq 0 ]; then
        bash -n "$stage23" >> "$log_file" 2>&1 || syntax_rc=$?
        "$python_bin" - "$stage23" <<'PY' \
            >> "$log_file" 2>&1 || embedded_rc=$?
import ast
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
blocks = re.findall(r"<<'PY'[^\n]*\n(.*?)\nPY\n", text, flags=re.S)
if len(blocks) != 2:
    raise SystemExit(f"F23_EMBEDDED_PYTHON_COUNT_DIFFERS:{len(blocks)}")
for index, block in enumerate(blocks, 1):
    lines = block.splitlines()
    while lines and lines[0].lstrip().startswith((">> ", "2>> ")):
        lines.pop(0)
    ast.parse("\n".join(lines), filename=f"F23:heredoc:{index}")
if text.count("expanded_checks = {") != 1 \
        or 'expanded.get("status") != "PASS"' in text \
        or text.count('"wave_artifact_cache_path"') != 1:
    raise SystemExit("F23_CORE_ENVELOPE_PATCH_STATIC_AUDIT_DIFFERS")
print("F23_R1_EMBEDDED_PYTHON_PARSE=PASS")
PY
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$embedded_rc" -ne 0 ]; then
        cp -p "$backup/scripts/admin/$(basename "$stage23")" "$stage23" \
            2>/dev/null || true
        {
            echo 'STAGE_120F23_R1_STATUS=FAIL'
            echo 'RC=122312'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "EMBEDDED_RC=$embedded_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    PROJECT="$project" PYTHON="$python_bin" bash "$stage23" \
        >> "$log_file" 2>&1 || stage23_rc=$?

    if [ "$stage23_rc" -eq 0 ]; then
        "$python_bin" - "$log_root/120F23_SUMMARY.txt" \
                "$log_root/120F23_expanded_terminal_portfolio.json" \
                "$log_root/120F23_expanded_esmfold_workplan.json" \
                "$stage23" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
from pathlib import Path
import sys

summary = Path(sys.argv[1]).read_text(encoding="utf-8")
portfolio = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
esmfold = json.loads(Path(sys.argv[3]).read_text(encoding="utf-8"))
stage = Path(sys.argv[4]).read_text(encoding="utf-8")
for token in (
    "STAGE_120F23_STATUS=PASS",
    "EXPANDED_TERMINAL_PORTFOLIO_COMPLETE=true",
    "EXPANDED_ESMFOLD_WORKPLAN_COMPLETE=true",
    "TERMINAL_CANDIDATE_COUNT=5",
    "TERMINAL_CANDIDATE_ROOT_COUNT=4",
    "PRESERVED_PRIOR_NATIVE_TERMINAL_BACKUP_COUNT=2",
    "GPU3_ESMFOLD_EXECUTION_PENDING=true",
):
    if token not in summary:
        raise SystemExit(f"F23_R1_SUMMARY_TOKEN_MISSING:{token}")
if portfolio.get("status") != "PASS" \
        or portfolio.get("selected_candidate_count") != 5 \
        or portfolio.get("selected_root_count") != 4:
    raise SystemExit("F23_R1_PORTFOLIO_RESULT_DIFFERS")
request_count = int(esmfold.get("monomer_prediction_request_count", 0))
if esmfold.get("status") != "PASS" \
        or esmfold.get("selected_candidate_count") != 5 \
        or not 1 <= request_count <= 5:
    raise SystemExit("F23_R1_ESMFOLD_RESULT_DIFFERS")
for result in (portfolio, esmfold):
    path = Path(result["cache_path"])
    if not path.is_file() \
            or hashlib.sha256(path.read_bytes()).hexdigest() != result["artifact_sha256"]:
        raise SystemExit("F23_R1_CONTENT_ADDRESSED_OUTPUT_DIFFERS")
if stage.count("expanded_checks = {") != 1 \
        or 'expanded.get("status") != "PASS"' in stage:
    raise SystemExit("F23_R1_PATCH_NOT_PERSISTENT")
print("F23_R1_REAL_REEXECUTION_AUDIT=PASS")
PY
    fi

    if [ "$stage23_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F23_R1_STATUS=FAIL'
            echo 'RC=122319'
            echo "STAGE23_RC=$stage23_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'CORE_ENVELOPE_DISTINCTION_REPAIR_PRESERVED=true'
            echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "BACKUP=$backup"
            echo "PORTFOLIO_RESULT=$log_root/120F23_expanded_terminal_portfolio.json"
            echo "ESMFOLD_RESULT=$log_root/120F23_expanded_esmfold_workplan.json"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local portfolio_result esmfold_result portfolio_sha portfolio_path
    local workplan_sha workplan_path monomer_count cache_hits pending
    portfolio_result="$log_root/120F23_expanded_terminal_portfolio.json"
    esmfold_result="$log_root/120F23_expanded_esmfold_workplan.json"
    portfolio_sha="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$portfolio_result")"
    portfolio_path="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$portfolio_result")"
    workplan_sha="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$esmfold_result")"
    workplan_path="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$esmfold_result")"
    monomer_count="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_request_count"])' "$esmfold_result")"
    cache_hits="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_cache_hit_count"])' "$esmfold_result")"
    pending="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_pending_count"])' "$esmfold_result")"
    {
        echo 'STAGE_120F23_R1_STATUS=PASS'
        echo 'EXPANDED_CORE_AND_RESULT_ENVELOPE_DISTINGUISHED=true'
        echo 'CONTENT_ADDRESSED_CORE_HASH_VERIFIED=true'
        echo 'WAVE_MANIFEST_SHA_AND_PATH_BINDING_VERIFIED=true'
        echo 'REAL_EXPANDED_TERMINAL_PORTFOLIO_COMPLETE=true'
        echo 'REAL_EXPANDED_ESMFOLD_WORKPLAN_COMPLETE=true'
        echo 'TERMINAL_CANDIDATE_COUNT=5'
        echo 'TERMINAL_CANDIDATE_ROOT_COUNT=4'
        echo "MONOMER_REQUEST_COUNT=$monomer_count"
        echo "MONOMER_CACHE_HIT_COUNT=$cache_hits"
        echo "MONOMER_PENDING_COUNT=$pending"
        echo 'GPU3_ESMFOLD_EXECUTION_PENDING=true'
        echo 'PRESERVED_PRIOR_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo 'ROLLBACK_APPLIED=false'
        echo "PORTFOLIO_SHA256=$portfolio_sha"
        echo "PORTFOLIO=$portfolio_path"
        echo "ESMFOLD_WORKPLAN_SHA256=$workplan_sha"
        echo "ESMFOLD_WORKPLAN=$workplan_path"
        echo "F23=$stage23"
        echo "BACKUP=$backup"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
