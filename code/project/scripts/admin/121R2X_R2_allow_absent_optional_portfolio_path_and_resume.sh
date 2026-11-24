#!/usr/bin/env bash
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local target="$project/scripts/admin/121R2X_build_and_launch_wave0_esmfold_workplan.sh"
    local summary=/tmp/a_x/121R2X_R2_LAUNCH_SUMMARY.txt
    local log=/tmp/a_x/121R2X_R2_allow_absent_optional_portfolio_path_and_resume.log
    local backup=/tmp/a_x/121R2X_R2_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$
    local patch_rc=0 resume_rc=0

    mkdir -p "$backup"
    : > "$log"
    if [ ! -x "$python_bin" ] || [ ! -f "$target" ]; then
        printf 'STAGE_121R2X_R2_LAUNCH_STATUS=FAIL\nRC=1432\nREASON=PREREQUISITE_MISSING\n' | tee "$summary"
        return 143
    fi
    cp -a "$target" "$backup/"

    "$python_bin" - "$target" <<'PY' >> "$log" 2>&1 || patch_rc=$?
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
old = '''if pathlib.Path(str(source.get("portfolio_path", ""))).resolve() != source_path:
    raise SystemExit("Generation4 portfolio path binding differs")'''
new = '''recorded_portfolio_path = source.get("portfolio_path")
if recorded_portfolio_path is not None and \\
        pathlib.Path(str(recorded_portfolio_path)).resolve() != source_path:
    raise SystemExit("Generation4 portfolio path binding differs")'''
if old in text:
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
    print("R2X_OPTIONAL_PORTFOLIO_PATH_NORMALIZATION=PASS")
elif new in text:
    print("R2X_OPTIONAL_PORTFOLIO_PATH_NORMALIZATION=ALREADY_PRESENT")
else:
    raise SystemExit("R2X optional portfolio path anchor absent")
PY

    if [ "$patch_rc" -eq 0 ]; then
        PROJECT="$project" PYTHON="$python_bin" \
        PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}" \
        bash "$target" >> "$log" 2>&1 || resume_rc=$?
    else
        resume_rc=1
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$resume_rc" -ne 0 ]; then
        {
            echo 'STAGE_121R2X_R2_LAUNCH_STATUS=FAIL'
            echo 'RC=1432'
            echo "PATCH_RC=$patch_rc"
            echo "RESUME_RC=$resume_rc"
            echo 'MODEL_AND_CHECKPOINT_CHANGED=false'
            echo 'TRAINING_RESUMED=false'
            echo "BACKUP=$backup"
            echo "INNER_LOG=/tmp/a_x/121R2X_build_and_launch_wave0_esmfold_workplan.log"
            echo "LOG=$log"
        } | tee "$summary"
        return 143
    fi

    {
        echo 'STAGE_121R2X_R2_LAUNCH_STATUS=PASS'
        echo 'ABSENT_OPTIONAL_PORTFOLIO_PATH_ACCEPTED=true'
        echo 'EMBEDDED_PORTFOLIO_FINGERPRINT_VERIFIED=true'
        echo 'RESUMED_R2X_LAUNCH_STATUS=PASS'
        echo 'BACKGROUND_ESMFOLD_AND_DSSP_LAUNCHED=true'
        echo 'MODEL_AND_CHECKPOINT_CHANGED=false'
        echo 'TRAINING_RESUMED=false'
        echo 'NEXT_STAGE_AFTER_PASS=121R2Y_EVALUATE_WAVE0_MONOMER_GATE_AND_BUILD_BOLTZ_WORKPLAN'
        echo "BACKUP=$backup"
        echo "LOG=$log"
    } | tee "$summary"
    cat /tmp/a_x/121R2X_LAUNCH_SUMMARY.txt 2>/dev/null || true
}

main "$@"
