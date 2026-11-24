#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R12_R2"
PERSISTENCE="$PROJECT/src/foldbindrl/mcts/raw_packing_evidence_persistence.py";R12="$PROJECT/scripts/admin/121R3G_B_B_R12_launch_bounded_two_wave_production_canary.sh";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";STDERR="$TMP_ROOT/${STAGE}.stderr";LOG="$TMP_ROOT/${STAGE}_canonicalize_physical_packing_evidence_and_resume.log";BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R12_R2_LAUNCH_STATUS=FAIL\nRC=15242\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
[[ -f "$PERSISTENCE" && -f "$R12" ]]||fail MISSING_REQUIRED_RUNTIME
cp -a "$PERSISTENCE" "$BACKUP/"
"$PYTHON" - "$PERSISTENCE" <<'PY' 2>"$STDERR"||fail PHYSICAL_PROJECTION_PATCH_FAILED
import ast,sys
from pathlib import Path
p=Path(sys.argv[1]);s=p.read_text()
old='''            same_physical_evidence = (
                str(existing_document.get("packing_fingerprint", "")) == declared
                and str(existing_document.get("raw_evidence_sha256", "")) == raw_sha
            )
            if not same_physical_evidence:
                raise RawPackingEvidencePersistenceError(
                    "immutable physical packing evidence already exists with different content"
                )
'''
new='''            existing_raw = existing_document.get("raw_evidence", {})
            existing_projection = {
                "packing_fingerprint": str(existing_document.get("packing_fingerprint", "")),
                "assignments": existing_raw.get("assignments"),
                "nodes": existing_raw.get("nodes"),
            }
            current_projection = {
                "packing_fingerprint": declared,
                "assignments": raw.get("assignments"),
                "nodes": raw.get("nodes"),
            }
            same_physical_evidence = _canonical_bytes(existing_projection) == _canonical_bytes(current_projection)
            if not same_physical_evidence:
                raise RawPackingEvidencePersistenceError(
                    "immutable physical packing assignments or rotamer nodes differ"
                )
'''
if s.count(old)!=1:raise RuntimeError(f'R12_R1 semantic comparison anchor differs:{s.count(old)}')
s=s.replace(old,new,1);ast.parse(s);p.write_text(s)
PY
"$PYTHON" -m py_compile "$PERSISTENCE" 2>>"$STDERR"||fail PATCHED_RUNTIME_COMPILE_FAILED
PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - <<'PY' 2>>"$STDERR"||fail PHYSICAL_PROJECTION_IDEMPOTENCE_CANARY_FAILED
import hashlib,json,tempfile
from foldbindrl.mcts.raw_packing_evidence_persistence import persist_runtime_packing_evidence,RawPackingEvidencePersistenceError
fp=hashlib.sha256(b'packing-projection').hexdigest();core={'packing_fingerprint':fp,'assignments':[{'residue_index_zero_based':2,'amino_acid':'D'}],'nodes':[{'node_id':'n2','residue_index_zero_based':2}]}
with tempfile.TemporaryDirectory() as d:
 a=persist_runtime_packing_evidence(dict(core,runtime_status='wave0'),declared_packing_fingerprint=fp,provider_evidence_key=(fp,'w0'),cache_root=d)
 b=persist_runtime_packing_evidence(dict(core,runtime_status='wave1'),declared_packing_fingerprint=fp,provider_evidence_key=(fp,'w1'),cache_root=d)
 assert a==b
 bad=dict(core);bad['nodes']=[{'node_id':'different','residue_index_zero_based':2}]
 try:persist_runtime_packing_evidence(bad,declared_packing_fingerprint=fp,provider_evidence_key=(fp,'bad'),cache_root=d)
 except RawPackingEvidencePersistenceError:pass
 else:raise RuntimeError('changed rotamer nodes did not fail closed')
PY
set +e
PROJECT="$PROJECT" PYTHON="$PYTHON" PHYSICAL_GPU_ID="$PHYSICAL_GPU_ID" bash "$R12"
rc=$?
set -e
[[ "$rc" -eq 0 ]]||fail RESUMED_R12_LAUNCH_FAILED
printf 'STAGE_121R3G_B_B_R12_R2_LAUNCH_STATUS=PASS\nPHYSICAL_EVIDENCE_PROJECTION_CANONICALIZED=true\nASSIGNMENTS_AND_ROTAMER_NODES_IMMUTABLE=true\nAUXILIARY_RUNTIME_FIELDS_EXCLUDED_FROM_PHYSICAL_EQUALITY=true\nDIFFERENT_PHYSICAL_EVIDENCE_FAILS_CLOSED=true\nRESUMED_R12_LAUNCH_STATUS=PASS\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nBACKUP=%s\nLOG=%s\n' "$BACKUP" "$LOG"|tee "$SUMMARY"
