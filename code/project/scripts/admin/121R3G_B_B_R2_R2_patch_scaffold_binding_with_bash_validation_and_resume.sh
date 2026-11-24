#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R2_R2"
TARGET="$PROJECT/scripts/admin/121R3G_B_B_R2_run_real_provider_raw_evidence_persistence_canary.sh"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
LOG="$TMP_ROOT/${STAGE}_patch_scaffold_binding_with_bash_validation_and_resume.log"
BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
SCAFFOLD_ROOT="${SCAFFOLD_ROOT:-$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds}"

mkdir -p "$TMP_ROOT" "$BACKUP"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R2_R2_STATUS=FAIL\n'
    printf 'RC=15122\n'
    printf 'REASON=%s\n' "$reason"
    printf 'REAL_PROVIDER_CALLED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'BACKUP=%s\n' "$BACKUP"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

[[ -f "$TARGET" ]] || fail "MISSING_R2_SCRIPT"
[[ -d "$SCAFFOLD_ROOT" ]] || fail "AUTHORITATIVE_SCAFFOLD_ROOT_ABSENT:${SCAFFOLD_ROOT}"
find "$SCAFFOLD_ROOT" -type f -print -quit | grep -q . \
  || fail "AUTHORITATIVE_SCAFFOLD_ROOT_EMPTY"
cp -a "$TARGET" "$BACKUP/"

"$PYTHON" - "$TARGET" "$SCAFFOLD_ROOT" <<'PY' || fail "R2_SCAFFOLD_TEXT_PATCH_FAILED"
from pathlib import Path
import sys

path = Path(sys.argv[1])
scaffold_root = sys.argv[2]
source = path.read_text()
start_marker = "scaffold_ids = {\n"
end_marker = "index_path = None\n"
start = source.find(start_marker)
end = source.find(end_marker, start)
if start < 0 or end < 0:
    if "authoritative scaffold root is absent" in source:
        raise RuntimeError("R2 already contains a scaffold patch with unknown state")
    raise RuntimeError("R2 scaffold discovery block is absent")

replacement = f'''scaffold_root = Path({scaffold_root!r}).resolve()\nif not scaffold_root.is_dir():\n    raise RuntimeError(f"authoritative scaffold root is absent: {{scaffold_root}}")\nrelative_paths = [\n    str(x.get("relative_path", ""))\n    for x in contexts.get("scaffolds", [])\n    if isinstance(x, dict) and x.get("relative_path")\n]\nif relative_paths and not any((scaffold_root / value).is_file() for value in relative_paths[:64]):\n    raise RuntimeError("authoritative scaffold root does not contain context scaffold paths")\n\n'''
path.write_text(source[:start] + replacement + source[end:])
PY

if ! bash -n "$TARGET"; then
  cp -a "$BACKUP/$(basename "$TARGET")" "$TARGET"
  fail "PATCHED_R2_BASH_SYNTAX_FAILED_ROLLBACK_APPLIED"
fi
chmod 750 "$TARGET"

set +e
PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$TARGET"
R2_RC=$?
set -e
[[ "$R2_RC" -eq 0 ]] || fail "RESUMED_R2_FAILED"

R2_RESULT="$TMP_ROOT/121R3G_B_B_R2_real_provider_raw_evidence_canary.json"
[[ -f "$R2_RESULT" ]] || fail "RESUMED_R2_RESULT_ABSENT"

REAL_CALLED="$($PYTHON -c 'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["real_provider_called"])).lower())' "$R2_RESULT")"
ROUNDTRIP="$($PYTHON -c 'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["assignments_and_nodes_roundtrip_verified"])).lower())' "$R2_RESULT")"
[[ "$REAL_CALLED" == true && "$ROUNDTRIP" == true ]] \
  || fail "RESUMED_R2_RESULT_CONTRACT_FAILED"

{
  printf 'STAGE_121R3G_B_B_R2_R2_STATUS=PASS\n'
  printf 'BASH_AWARE_SCAFFOLD_BINDING_PATCH=true\n'
  printf 'AUTHORITATIVE_SCAFFOLD_ROOT_BOUND=true\n'
  printf 'SCAFFOLD_ROOT=%s\n' "$SCAFFOLD_ROOT"
  printf 'RESUMED_R2_STATUS=PASS\n'
  printf 'REAL_PROVIDER_CALLED=true\n'
  printf 'RAW_PACKING_EVIDENCE_ROUNDTRIP_VERIFIED=true\n'
  printf 'HISTORICAL_PACKING_EVIDENCE_RECOVERED=false\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'NEXT_STAGE=121R3G_B_B_R3_NORMALIZE_LIVE_RAW_EVIDENCE_INTO_MANDATORY_RECEIPTS\n'
  printf 'BACKUP=%s\n' "$BACKUP"
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"

cat "$R2_RESULT"
