#!/usr/bin/env bash
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local target="$project/scripts/admin/121R2X_build_and_launch_wave0_esmfold_workplan.sh"
    local log=/tmp/a_x/121R2X_R1_repair_generation4_portfolio_identity_and_resume.log
    local summary=/tmp/a_x/121R2X_R1_LAUNCH_SUMMARY.txt
    local backup=/tmp/a_x/121R2X_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$
    local patch_rc=0 resume_rc=0

    mkdir -p "$backup"
    : > "$log"
    if [ ! -x "$python_bin" ] || [ ! -f "$target" ]; then
        printf 'STAGE_121R2X_R1_LAUNCH_STATUS=FAIL\nRC=1431\nREASON=PREREQUISITE_MISSING\nTARGET=%s\n' "$target" | tee "$summary"
        return 143
    fi
    cp -a "$target" "$backup/"

    "$python_bin" - "$target" <<'PY' >> "$log" 2>&1 || patch_rc=$?
import pathlib, sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
old = '''if hashlib.sha256(source_path.read_bytes()).hexdigest() != source_sha:
    raise SystemExit("Generation4 source portfolio SHA256 differs")
source = json.loads(source_path.read_text(encoding="utf-8"))
if source.get("contract") != "stage121r2w-generation4-wave0-terminal-candidate-portfolio-v1":
    raise SystemExit("unsupported Generation4 terminal portfolio contract")'''
new = '''source = json.loads(source_path.read_text(encoding="utf-8"))
# Stage 121R2W uses a semantic/content identity embedded in the document and
# filename.  The document also records its own path, so its raw byte digest is
# intentionally not required to equal that identity.
if source.get("contract") != "stage121r2w-generation4-wave0-terminal-candidate-portfolio-v1":
    raise SystemExit("unsupported Generation4 terminal portfolio contract")
if source.get("portfolio_fingerprint") != source_sha:
    raise SystemExit("Generation4 embedded portfolio identity differs")
if pathlib.Path(str(source.get("portfolio_path", ""))).resolve() != source_path:
    raise SystemExit("Generation4 portfolio path binding differs")'''
if old not in text:
    if new in text:
        print("R2X_GENERATION4_PORTFOLIO_IDENTITY_PATCH=ALREADY_PRESENT")
    else:
        raise SystemExit("R2X portfolio identity patch anchor absent")
else:
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
    print("R2X_GENERATION4_PORTFOLIO_IDENTITY_PATCH=PASS")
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
            echo 'STAGE_121R2X_R1_LAUNCH_STATUS=FAIL'
            echo 'RC=1431'
            echo "PATCH_RC=$patch_rc"
            echo "RESUME_RC=$resume_rc"
            echo 'MODEL_AND_CHECKPOINT_CHANGED=false'
            echo 'TRAINING_RESUMED=false'
            echo "BACKUP=$backup"
            echo "LOG=$log"
        } | tee "$summary"
        return 143
    fi

    {
        echo 'STAGE_121R2X_R1_LAUNCH_STATUS=PASS'
        echo 'GENERATION4_SEMANTIC_PORTFOLIO_IDENTITY_REPAIRED=true'
        echo 'RAW_BYTE_SHA_ASSUMPTION_REMOVED=true'
        echo 'EMBEDDED_FINGERPRINT_AND_PATH_BINDING_VERIFIED=true'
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
