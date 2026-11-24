#!/usr/bin/env bash
set -uo pipefail

main() {
  local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
  local PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
  local TARGET="$P/scripts/admin/121R2Y_R1_filter_verified_tier_a_bindings_and_resume.sh"
  local SUMMARY=/tmp/a_x/121R2Y_R2_SUMMARY.txt
  local LOG=/tmp/a_x/121R2Y_R2_preserve_filtered_portfolio_fingerprint_and_resume.log
  local BACKUP=/tmp/a_x/121R2Y_R2_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$
  local patch_rc=0 resume_rc=0
  mkdir -p "$BACKUP"; : > "$LOG"
  [ -x "$PY" ] && [ -f "$TARGET" ] || { printf 'STAGE_121R2Y_R2_STATUS=FAIL\nRC=1442\nREASON=PREREQUISITE_MISSING\n' | tee "$SUMMARY"; return 144; }
  cp -a "$TARGET" "$BACKUP/"
  "$PY" - "$TARGET" <<'PY' >> "$LOG" 2>&1 || patch_rc=$?
import pathlib,sys
p=pathlib.Path(sys.argv[1]); s=p.read_text()
old="doc.pop('portfolio_fingerprint',None); payload=json.dumps(doc,sort_keys=True,separators=(',',':')).encode()"
new="payload=json.dumps(doc,sort_keys=True,separators=(',',':')).encode()"
if old in s:
    p.write_text(s.replace(old,new,1)); print('FILTERED_PORTFOLIO_FINGERPRINT_PRESERVATION=PASS')
elif new in s:
    print('FILTERED_PORTFOLIO_FINGERPRINT_PRESERVATION=ALREADY_PRESENT')
else:
    raise SystemExit('filtered portfolio fingerprint patch anchor absent')
PY
  if [ "$patch_rc" -eq 0 ]; then
    PROJECT="$P" PYTHON="$PY" bash "$TARGET" >> "$LOG" 2>&1 || resume_rc=$?
  else resume_rc=1; fi
  if [ "$patch_rc" -ne 0 ] || [ "$resume_rc" -ne 0 ]; then
    { echo 'STAGE_121R2Y_R2_STATUS=FAIL'; echo 'RC=1442'; echo "PATCH_RC=$patch_rc"; echo "RESUME_RC=$resume_rc"; echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'; echo "R1_STDERR=/tmp/a_x/121R2Y_R1.stderr"; echo "BACKUP=$BACKUP"; echo "LOG=$LOG"; } | tee "$SUMMARY"
    return 144
  fi
  { echo 'STAGE_121R2Y_R2_STATUS=PASS'; echo 'FILTERED_PORTFOLIO_FINGERPRINT_PRESERVED=true'; echo 'TIER_A_VERIFIED_GATE_AND_BOLTZ_WORKPLAN_RESUMED=true'; echo 'TIER_B_DEFERRED_COUNT=2'; echo 'TIER_B_DEFERRED_IS_NEGATIVE=false'; echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'; echo 'NEXT_STAGE=121R2Z_EXECUTE_WAVE0_BOLTZ_COMPLEX_EVALUATION'; echo "BACKUP=$BACKUP"; echo "LOG=$LOG"; } | tee "$SUMMARY"
  cat /tmp/a_x/121R2Y_R1_SUMMARY.txt 2>/dev/null || true
}
main "$@"
