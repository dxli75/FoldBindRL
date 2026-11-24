#!/usr/bin/env bash
set -uo pipefail

main() {
  local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
  local PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
  local TARGET="$P/scripts/admin/121R2Y_R3_audit_tier_b_packing_receipts_for_verified_promotion.sh"
  local SUMMARY=/tmp/a_x/121R2Y_R3_R1_SUMMARY.txt
  local LOG=/tmp/a_x/121R2Y_R3_R1_repair_nested_receipt_fingerprint_resolution_and_resume.log
  local BACKUP=/tmp/a_x/121R2Y_R3_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$
  local patch_rc=0 resume_rc=0
  mkdir -p "$BACKUP"; : > "$LOG"
  [ -x "$PY" ] && [ -f "$TARGET" ] || { printf 'STAGE_121R2Y_R3_R1_STATUS=FAIL\nRC=14431\nREASON=PREREQUISITE_MISSING\n' | tee "$SUMMARY"; return 144; }
  cp -a "$TARGET" "$BACKUP/"
  "$PY" - "$TARGET" <<'PY' >> "$LOG" 2>&1 || patch_rc=$?
import pathlib,sys
p=pathlib.Path(sys.argv[1]);s=p.read_text()
old='''    elif isinstance(obj,list):
        for v in obj: yield from strings(v)'''
new='''    elif isinstance(obj,list):
        for v in obj: yield from strings(v)
    elif isinstance(obj,str) and len(obj)==64:
        # Alternative/receipt fingerprints are commonly stored as bare list
        # elements.  The caller intersects them with an authoritative wanted
        # set, so collecting all 64-character strings is fail-closed.
        yield obj'''
if old in s:
    p.write_text(s.replace(old,new,1));print('NESTED_RECEIPT_FINGERPRINT_RESOLUTION_PATCH=PASS')
elif new in s: print('NESTED_RECEIPT_FINGERPRINT_RESOLUTION_PATCH=ALREADY_PRESENT')
else: raise SystemExit('nested fingerprint patch anchor absent')
PY
  if [ "$patch_rc" -eq 0 ]; then PROJECT="$P" PYTHON="$PY" bash "$TARGET" >> "$LOG" 2>&1 || resume_rc=$?; else resume_rc=1; fi
  if [ "$patch_rc" -ne 0 ] || [ "$resume_rc" -ne 0 ]; then
    { echo 'STAGE_121R2Y_R3_R1_STATUS=FAIL'; echo 'RC=14431'; echo "PATCH_RC=$patch_rc"; echo "RESUME_RC=$resume_rc"; echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'; echo "RESULT=/tmp/a_x/121R2Y_R3_tier_b_packing_receipt_promotion_audit.json"; echo "BACKUP=$BACKUP"; echo "LOG=$LOG"; } | tee "$SUMMARY"; return 144
  fi
  { echo 'STAGE_121R2Y_R3_R1_STATUS=PASS'; echo 'NESTED_PACKING_RECEIPT_FINGERPRINT_RESOLUTION_READY=true'; echo 'TIER_B_RECEIPT_AUDIT_RESUMED=true'; echo 'PHYSICAL_LABELS_FABRICATED=false'; echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'; echo 'NEXT_STAGE=121R2Y_R4_MATERIALIZE_TIER_B_VERIFIED_CONTEXT_BINDINGS'; echo "BACKUP=$BACKUP"; echo "LOG=$LOG"; } | tee "$SUMMARY"
  cat /tmp/a_x/121R2Y_R3_SUMMARY.txt 2>/dev/null || true
}
main "$@"
