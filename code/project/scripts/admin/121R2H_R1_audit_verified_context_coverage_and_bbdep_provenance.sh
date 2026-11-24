#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
WORKPLAN="$PROJECT/cache/generation4_context_rescreen_workplans/3d575d0f0b71827b6acab7dd1a17fcf4aa200e7b1149e52a63fe47258f1dadbf.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
INDEX="$PROJECT/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
RESULT="$TMP_ROOT/121R2H_R1_verified_context_coverage_and_bbdep_provenance.json"
SUMMARY="$TMP_ROOT/121R2H_R1_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2H_R1_verified_context_coverage_and_bbdep_provenance.stderr"
LOG="$TMP_ROOT/121R2H_R1_audit_verified_context_coverage_and_bbdep_provenance.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2H_R1_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "SOURCE_PROCESSING=READ_ONLY"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$WORKPLAN" "$VERIFIED" "$INDEX"; do
  test -f "$path" || fail 129 "REQUIRED_INPUT_MISSING:$path"
done

"$PYTHON" - "$WORKPLAN" "$VERIFIED" "$INDEX" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import hashlib,json,sys
from collections import Counter
from pathlib import Path

work_path,verified_path,index_path,result_path=map(Path,sys.argv[1:])
def load(path):
    raw=path.read_bytes(); value=json.loads(raw)
    if not isinstance(value,dict): raise RuntimeError(f"JSON object required:{path}")
    return raw,value
def pick(d,*names):
    for name in names:
        if name in d and d[name] not in (None,"",[],{}): return d[name]
    return None

work_raw,work=load(work_path); verified_raw,verified=load(verified_path); index_raw,index=load(index_path)
source_ids={str(x["context_id"]) for x in work.get("contexts",[])}
verified_records=verified.get("contexts")
if not isinstance(verified_records,list): raise RuntimeError("verified context inventory absent")

direct_ids={str(x.get("context_id")) for x in verified_records if x.get("context_id") is not None}
source_links={str(x.get("source_context_id")) for x in verified_records if x.get("source_context_id") is not None}
covered=source_ids & (direct_ids|source_links); missing=sorted(source_ids-covered)
link_counts=Counter("SOURCE_LINK" if str(x.get("source_context_id","")) in source_ids else
                    "DIRECT" if str(x.get("context_id","")) in source_ids else "UNBOUND"
                    for x in verified_records)

provenance={
 "contract":index.get("contract"),
 "source":pick(index,"source","data_source","dataset_source","rotamer_source"),
 "dataset_name":pick(index,"dataset_name","name","library_name"),
 "version":pick(index,"version","dataset_version","library_version","release"),
 "citation":pick(index,"citation","reference","doi","publication"),
 "license":pick(index,"license","license_id"),
 "created_utc":pick(index,"created_utc","generated_utc","build_utc"),
 "record_count":pick(index,"record_count","row_count","entry_count","rotamer_count"),
 "source_sha256":pick(index,"source_sha256","dataset_sha256","input_sha256"),
 "top_level_keys":sorted(index.keys()),
}
document={"contract":"stage121r2h-r1-verified-context-coverage-and-bbdep-provenance-v1",
 "status":"PASS","source_processing":"READ_ONLY","workplan_context_count":len(source_ids),
 "verified_context_record_count":len(verified_records),"covered_source_context_count":len(covered),
 "missing_source_context_count":len(missing),"verified_binding_counts":dict(sorted(link_counts.items())),
 "all_workplan_contexts_verified":not missing,"missing_source_context_ids":missing,
 "bbdep_index_file_sha256":hashlib.sha256(index_raw).hexdigest(),
 "bbdep_provenance":provenance,
 "bbdep_source_declared":provenance["source"] is not None,
 "bbdep_version_declared":provenance["version"] is not None,
 "bbdep_citation_declared":provenance["citation"] is not None,
 "circular_dependency_confirmed":bool(missing),
 "failed_r2h_outputs_are_training_eligible":False,
 "model_and_checkpoint_changed":False,"training_resumed":False,
 "next_stage":"121R2H_R2_REBUILD_GENERATION4_ROTAMER_VERIFIED_CONTEXTS" if missing else
              "121R2H_R2_REBIND_WORKPLAN_TO_VERIFIED_CONTEXT_IDENTITIES"}
result_path.write_text(json.dumps(document,sort_keys=True,separators=(",",":"))+"\n",encoding="utf-8")
print(json.dumps({k:document[k] for k in ("status","workplan_context_count","verified_context_record_count",
 "covered_source_context_count","missing_source_context_count","all_workplan_contexts_verified",
 "bbdep_source_declared","bbdep_version_declared","bbdep_citation_declared","next_stage")},sort_keys=True))
PY
RUN_RC=$?
test "$RUN_RC" -eq 0 || fail 129 "AUDIT_RUN_FAILED"

"$PYTHON" - "$RESULT" >"$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding="utf-8"))
if v.get("status")!="PASS" or v.get("workplan_context_count")!=512: raise RuntimeError("audit coverage differs")
print("STAGE_121R2H_R1_STATUS=PASS")
print("SOURCE_PROCESSING=READ_ONLY")
print("WORKPLAN_CONTEXT_COUNT=512")
print("VERIFIED_CONTEXT_RECORD_COUNT="+str(v["verified_context_record_count"]))
print("COVERED_SOURCE_CONTEXT_COUNT="+str(v["covered_source_context_count"]))
print("MISSING_SOURCE_CONTEXT_COUNT="+str(v["missing_source_context_count"]))
print("ALL_WORKPLAN_CONTEXTS_VERIFIED="+str(v["all_workplan_contexts_verified"]).lower())
print("CIRCULAR_DEPENDENCY_CONFIRMED="+str(v["circular_dependency_confirmed"]).lower())
print("BBDEP_INDEX_SHA256="+v["bbdep_index_file_sha256"])
print("BBDEP_SOURCE_DECLARED="+str(v["bbdep_source_declared"]).lower())
print("BBDEP_VERSION_DECLARED="+str(v["bbdep_version_declared"]).lower())
print("BBDEP_CITATION_DECLARED="+str(v["bbdep_citation_declared"]).lower())
print("FAILED_R2H_OUTPUTS_TRAINING_ELIGIBLE=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("NEXT_STAGE="+v["next_stage"])
print("RESULT=/tmp/a_x/121R2H_R1_verified_context_coverage_and_bbdep_provenance.json")
print("LOG=/tmp/a_x/121R2H_R1_audit_verified_context_coverage_and_bbdep_provenance.log")
PY
AUDIT_RC=$?
test "$AUDIT_RC" -eq 0 || fail 129 "RESULT_AUDIT_FAILED"
cat "$SUMMARY"
