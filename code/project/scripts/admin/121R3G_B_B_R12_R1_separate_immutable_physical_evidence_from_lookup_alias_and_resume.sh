#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R12_R1"
PERSISTENCE="$PROJECT/src/foldbindrl/mcts/raw_packing_evidence_persistence.py";R12="$PROJECT/scripts/admin/121R3G_B_B_R12_launch_bounded_two_wave_production_canary.sh";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";STDERR="$TMP_ROOT/${STAGE}.stderr";LOG="$TMP_ROOT/${STAGE}_separate_immutable_physical_evidence_from_lookup_alias_and_resume.log";BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R12_R1_LAUNCH_STATUS=FAIL\nRC=15241\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
[[ -f "$PERSISTENCE" && -f "$R12" ]]||fail MISSING_REQUIRED_RUNTIME
cp -a "$PERSISTENCE" "$BACKUP/"
"$PYTHON" - "$PERSISTENCE" <<'PY' 2>"$STDERR"||fail IMMUTABLE_EVIDENCE_SEMANTIC_PATCH_FAILED
import ast,sys
from pathlib import Path
p=Path(sys.argv[1]);s=p.read_text()
old='''    if destination.exists():
        existing = destination.read_bytes()
        if existing != encoded:
            raise RawPackingEvidencePersistenceError(
                "immutable packing evidence already exists with different content"
            )
        return destination
'''
new='''    if destination.exists():
        existing = destination.read_bytes()
        if existing != encoded:
            try:
                existing_document = json.loads(existing)
            except Exception as exc:
                raise RawPackingEvidencePersistenceError(
                    "immutable packing evidence is not readable"
                ) from exc
            same_physical_evidence = (
                str(existing_document.get("packing_fingerprint", "")) == declared
                and str(existing_document.get("raw_evidence_sha256", "")) == raw_sha
            )
            if not same_physical_evidence:
                raise RawPackingEvidencePersistenceError(
                    "immutable physical packing evidence already exists with different content"
                )
            # provider_evidence_key is a runtime lookup alias.  It may differ
            # between waves without changing the immutable physical evidence.
            return destination
        return destination
'''
if s.count(old)!=1:raise RuntimeError(f'immutable evidence anchor count differs:{s.count(old)}')
s=s.replace(old,new,1);ast.parse(s);p.write_text(s)
PY
"$PYTHON" -m py_compile "$PERSISTENCE" 2>>"$STDERR"||fail PATCHED_RUNTIME_COMPILE_FAILED
PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - <<'PY' 2>>"$STDERR"||fail LOOKUP_ALIAS_IDEMPOTENCE_CANARY_FAILED
import hashlib,json,tempfile
from pathlib import Path
from foldbindrl.mcts.raw_packing_evidence_persistence import persist_runtime_packing_evidence,RawPackingEvidencePersistenceError
fp=hashlib.sha256(b'physical-evidence').hexdigest();ev={'packing_fingerprint':fp,'assignments':[{'residue_index_zero_based':1,'amino_acid':'A'}],'nodes':[{'node_id':'n1','residue_index_zero_based':1}]}
with tempfile.TemporaryDirectory() as d:
 a=persist_runtime_packing_evidence(ev,declared_packing_fingerprint=fp,provider_evidence_key=(fp,'wave0'),cache_root=d)
 b=persist_runtime_packing_evidence(ev,declared_packing_fingerprint=fp,provider_evidence_key=(fp,'wave1'),cache_root=d)
 assert a==b and json.loads(a.read_text())['raw_evidence_sha256']
 bad=dict(ev);bad['assignments']=[{'residue_index_zero_based':1,'amino_acid':'V'}]
 try:persist_runtime_packing_evidence(bad,declared_packing_fingerprint=fp,provider_evidence_key=(fp,'bad'),cache_root=d)
 except RawPackingEvidencePersistenceError:pass
 else:raise RuntimeError('different physical evidence did not fail closed')
PY
set +e
PROJECT="$PROJECT" PYTHON="$PYTHON" PHYSICAL_GPU_ID="$PHYSICAL_GPU_ID" bash "$R12"
rc=$?
set -e
[[ "$rc" -eq 0 ]]||fail RESUMED_R12_LAUNCH_FAILED
printf 'STAGE_121R3G_B_B_R12_R1_LAUNCH_STATUS=PASS\nIMMUTABLE_PHYSICAL_EVIDENCE_PRESERVED=true\nPROVIDER_LOOKUP_ALIAS_MAY_VARY_ACROSS_WAVES=true\nDIFFERENT_PHYSICAL_EVIDENCE_FAILS_CLOSED=true\nRESUMED_R12_LAUNCH_STATUS=PASS\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nBACKUP=%s\nLOG=%s\n' "$BACKUP" "$LOG"|tee "$SUMMARY"
