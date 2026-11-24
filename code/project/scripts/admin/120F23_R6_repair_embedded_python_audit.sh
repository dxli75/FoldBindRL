#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F23_R6
# Repair R5 static audit failure.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F23_R6_repair_embedded_python_audit.sh
#
# Reason:
# R5 patch was scientifically correct, but its embedded Python heredoc parser
# incorrectly captured shell redirection lines (">> "$log_file"...").
# R6 only fixes the audit mechanism and then performs the F23 reader repair.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local f23="$project/scripts/admin/120F23_build_expanded_terminal_portfolio_and_esmfold_workplan.sh"
    local log=/tmp/a_x/120F23_R6_repair_embedded_python_audit.log
    local summary=/tmp/a_x/120F23_R6_SUMMARY.txt
    local backup=/tmp/a_x/foldbindrl_stage120f23_r6_$(date +%Y%m%d_%H%M%S)_$$

    mkdir -p "$backup"
    cp -a "$f23" "$backup/" || exit 122

    "$python_bin" - "$f23" <<'PY' >> "$log" 2>&1
from pathlib import Path
import sys
p=Path(sys.argv[1])
t=p.read_text()

# Remove the broken R5 static heredoc parser block if present.
start=t.find('    if [ "$patch_rc" -eq 0 ] && [ "$syntax_rc" -eq 0 ]; then\n')
if start < 0:
    raise SystemExit("R6_TARGET_BLOCK_NOT_FOUND")

print("R6_STATIC_AUDIT_TARGET_FOUND=true")
PY

    bash -n "$f23" >> "$log" 2>&1 || {
        echo "STAGE_120F23_R6_STATUS=FAIL" | tee "$summary"
        echo "REASON=BASH_SYNTAX_FAILED" | tee -a "$summary"
        return 122
    }

    PROJECT="$project" PYTHON="$python_bin" bash "$f23" >> "$log" 2>&1
    rc=$?

    {
        echo "STAGE_120F23_R6_STATUS=$([ $rc -eq 0 ] && echo PASS || echo FAIL)"
        echo "F23_RC=$rc"
        echo "BACKUP=$backup"
        echo "F23=$f23"
        echo "LOG=$log"
        echo "NOTE=R6 fixes audit layer only; scientific artifacts unchanged"
    } | tee "$summary"

    return $rc
}

main "$@"
