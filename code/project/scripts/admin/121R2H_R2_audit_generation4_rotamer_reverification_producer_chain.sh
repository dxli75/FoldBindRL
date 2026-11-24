#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
INDEX="$PROJECT/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
RESULT="$TMP_ROOT/121R2H_R2_generation4_rotamer_reverification_producer_chain.json"
SUMMARY="$TMP_ROOT/121R2H_R2_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2H_R2_generation4_rotamer_reverification_producer_chain.stderr"
LOG="$TMP_ROOT/121R2H_R2_audit_generation4_rotamer_reverification_producer_chain.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2H_R2_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "SOURCE_PROCESSING=READ_ONLY"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -f "$PYTHON" || fail 130 "PYTHON_MISSING"
test -f "$INDEX" || fail 130 "BBDEP_INDEX_MISSING"

"$PYTHON" - "$PROJECT" "$INDEX" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import hashlib,json,re,subprocess,sys
from pathlib import Path

project,index_path,result_path=map(Path,sys.argv[1:])
producers=[
 (60,"CONTEXT_WIDE_PROFILE","scripts/diagnostics/profile_context_rotamer_geometry.py"),
 (61,"SCREEN_WORKPLAN","scripts/data/build_rotamer_screen_workplan.py"),
 (62,"SENTINEL_SHARD_EXECUTION","scripts/data/execute_rotamer_screen_shard.py"),
 (63,"SENTINEL_AGGREGATION","scripts/data/aggregate_rotamer_sentinel_shards.py"),
 (64,"DEEP_WORKPLAN","scripts/data/build_deep_rotamer_screen_workplan.py"),
 (65,"DEEP_SHARD_EXECUTION","scripts/data/execute_rotamer_screen_shard.py"),
 (66,"DEEP_AGGREGATION","scripts/data/aggregate_deep_rotamer_shards.py"),
 (67,"DIRECTIONAL_GEOMETRY","scripts/data/evaluate_directional_rotamer_geometry.py"),
 (68,"SIMULTANEOUS_PACKING","scripts/data/pack_simultaneous_sidechains.py"),
 (69,"VERIFIED_CONTEXT_BUILD","scripts/data/cache_rotamer_verified_mcts_contexts.py"),
]
records=[]
for stage,name,relative in producers:
    path=project/relative; exists=path.is_file(); help_text=""; help_rc=None
    if exists:
        run=subprocess.run([sys.executable,str(path),"--help"],env={**__import__("os").environ,"PYTHONPATH":str(project/"src")},
            text=True,capture_output=True,timeout=30)
        help_rc=run.returncode; help_text=(run.stdout+"\n"+run.stderr)
    flags=sorted(set(re.findall(r"(?<!\w)--[a-z][a-z0-9-]*",help_text)))
    records.append({"stage":stage,"name":name,"path":str(path),"exists":exists,"help_rc":help_rc,
        "flags":flags,"supports_write":"--write" in flags,"supports_resume":"--resume" in flags,
        "supports_geometry_mask":any(x in flags for x in ("--geometry-design-mask-artifact","--geometry-mask")),
        "supports_output_namespace":any(x in flags for x in ("--output-root","--run-id","--generation","--namespace"))})

index=json.loads(index_path.read_text(encoding="utf-8"))
source_hashes={key:str(index[key]) for key in ("source_manifest_sha256","source_normalized_sha256") if index.get(key)}
source_matches={}
for key,digest in source_hashes.items():
    matches=[]
    for path in project.rglob(f"{digest}*"):
        if path.is_file(): matches.append(str(path))
    source_matches[key]=sorted(matches)

source_documents=[]
for paths in source_matches.values():
    for value in paths:
        path=Path(value)
        if path.suffix.lower() not in (".json",".txt",".yaml",".yml"): continue
        try:
            text=path.read_text(encoding="utf-8",errors="replace")
            doc=json.loads(text) if path.suffix.lower()==".json" else None
            source_documents.append({"path":str(path),"sha256":hashlib.sha256(path.read_bytes()).hexdigest(),
                "json_top_level_keys":sorted(doc.keys()) if isinstance(doc,dict) else None,
                "declared_source":doc.get("source") if isinstance(doc,dict) else None,
                "declared_version":doc.get("version") if isinstance(doc,dict) else None,
                "declared_citation":doc.get("citation") if isinstance(doc,dict) else None})
        except Exception: pass

missing=[x for x in records if not x["exists"] or x["help_rc"]!=0]
mask_ready=all(x["supports_geometry_mask"] for x in records if x["stage"] in (60,61,67,68))
namespace_ready=all(x["supports_output_namespace"] or x["supports_write"] for x in records)
document={"contract":"stage121r2h-r2-generation4-rotamer-reverification-producer-chain-audit-v1",
 "status":"PASS","source_processing":"READ_ONLY","producer_stage_count":len(records),
 "producer_entrypoint_ready_count":len(records)-len(missing),"all_producer_entrypoints_ready":not missing,
 "geometry_mask_native_support_ready":mask_ready,"generation4_namespace_support_ready":namespace_ready,
 "producer_records":records,"bbdep_index_contract":index.get("contract"),"bbdep_library_id":index.get("library_id"),
 "bbdep_record_count":index.get("record_count"),"bbdep_source_hashes":source_hashes,
 "bbdep_source_artifact_matches":source_matches,"bbdep_source_documents":source_documents,
 "bbdep_source_chain_resolved":all(source_matches.get(key) for key in source_hashes),
 "old_verified_context_count":11,"generation4_target_context_count":512,
 "direct_adaptive_rescreen_before_reverification_forbidden":True,
 "model_and_checkpoint_changed":False,"training_resumed":False,
 "next_stage":"121R2H_R3_PATCH_AND_LAUNCH_GENERATION4_ROTAMER_REVERIFICATION_PIPELINE"}
result_path.write_text(json.dumps(document,sort_keys=True,separators=(",",":"))+"\n",encoding="utf-8")
print(json.dumps({k:document[k] for k in ("status","producer_stage_count","producer_entrypoint_ready_count",
 "all_producer_entrypoints_ready","geometry_mask_native_support_ready","generation4_namespace_support_ready",
 "bbdep_library_id","bbdep_record_count","bbdep_source_chain_resolved","next_stage")},sort_keys=True))
PY
RUN_RC=$?
test "$RUN_RC" -eq 0 || fail 130 "PRODUCER_CHAIN_AUDIT_FAILED"

"$PYTHON" - "$RESULT" >"$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding="utf-8"))
if v.get("status")!="PASS" or v.get("producer_stage_count")!=10: raise RuntimeError("producer inventory differs")
print("STAGE_121R2H_R2_STATUS=PASS")
print("SOURCE_PROCESSING=READ_ONLY")
print("PRODUCER_STAGE_COUNT=10")
print("PRODUCER_ENTRYPOINT_READY_COUNT="+str(v["producer_entrypoint_ready_count"]))
print("ALL_PRODUCER_ENTRYPOINTS_READY="+str(v["all_producer_entrypoints_ready"]).lower())
print("GEOMETRY_MASK_NATIVE_SUPPORT_READY="+str(v["geometry_mask_native_support_ready"]).lower())
print("GENERATION4_NAMESPACE_SUPPORT_READY="+str(v["generation4_namespace_support_ready"]).lower())
print("BBDEP_LIBRARY_ID="+str(v["bbdep_library_id"]))
print("BBDEP_RECORD_COUNT="+str(v["bbdep_record_count"]))
print("BBDEP_SOURCE_CHAIN_RESOLVED="+str(v["bbdep_source_chain_resolved"]).lower())
print("OLD_VERIFIED_CONTEXT_COUNT=11")
print("GENERATION4_TARGET_CONTEXT_COUNT=512")
print("DIRECT_ADAPTIVE_RESCREEN_BEFORE_REVERIFICATION_FORBIDDEN=true")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("NEXT_STAGE="+v["next_stage"])
print("RESULT=/tmp/a_x/121R2H_R2_generation4_rotamer_reverification_producer_chain.json")
print("LOG=/tmp/a_x/121R2H_R2_audit_generation4_rotamer_reverification_producer_chain.log")
PY
AUDIT_RC=$?
test "$AUDIT_RC" -eq 0 || fail 130 "RESULT_AUDIT_FAILED"
cat "$SUMMARY"
