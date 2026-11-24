#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"
RECEPTOR="$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"
MASK_ROOT="$PROJECT/cache/geometry_bound_design_position_masks"
OUTPUT_ROOT="$PROJECT/cache/generation4_context_rescreen_workplans"
DATA_ROOT="$PROJECT/runs/data_processing/pdl1_generic_v1/generation4"
RESULT="$TMP_ROOT/121R2G_generation4_full_context_rescreen_workplan.json"
SUMMARY="$TMP_ROOT/121R2G_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2G_generation4_full_context_rescreen_workplan.stderr"
LOG="$TMP_ROOT/121R2G_build_generation4_full_context_rescreen_workplan.log"

mkdir -p "$TMP_ROOT" "$OUTPUT_ROOT" "$DATA_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2G_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "SOURCE_ARTIFACTS_CHANGED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$CONTEXT" "$FIELD" "$RECEPTOR"; do
  test -e "$path" || fail 128 "REQUIRED_INPUT_MISSING:$path"
done
test -d "$SCAFFOLD_ROOT" || fail 128 "SCAFFOLD_ROOT_MISSING"

MASK=$(find "$MASK_ROOT" -maxdepth 1 -type f -name '*.json' -printf '%T@ %p\n' \
  | sort -nr | head -n1 | cut -d' ' -f2-)
test -n "$MASK" && test -f "$MASK" || fail 128 "GEOMETRY_MASK_MISSING"

PYTHONPATH="$PROJECT/src" "$PYTHON" - \
  "$PROJECT" "$CONTEXT" "$FIELD" "$SCAFFOLD_ROOT" "$RECEPTOR" "$MASK" \
  "$OUTPUT_ROOT" "$DATA_ROOT" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import csv,hashlib,json,sys
from pathlib import Path

from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

project,context_path,field_path,scaffold_root,receptor_path,mask_path,output_root,data_root,result_path=map(Path,sys.argv[1:])

def canonical(value):
    return json.dumps(value,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()
def sha(value): return hashlib.sha256(canonical(value)).hexdigest()

context_doc=json.loads(context_path.read_text(encoding="utf-8"))
mask=json.loads(mask_path.read_text(encoding="utf-8"))
if mask.get("status")!="PASS" or mask.get("terminal_information_used") is not False:
    raise RuntimeError("geometry mask authority differs")
records=mask.get("records")
if not isinstance(records,list) or len(records)!=512:
    raise RuntimeError(f"expected 512 mask contexts, observed={len(records) if isinstance(records,list) else None}")

resolver=StaticGeometryResolver(project_root=project,context_artifact=context_path,
    field_artifact=field_path,scaffold_root=scaffold_root,receptor_path=receptor_path)
source_contexts=context_doc.get("contexts")
if not isinstance(source_contexts,list) or len(source_contexts)!=512:
    raise RuntimeError("source context inventory differs")
source_by_id={str(value["context_id"]):value for value in source_contexts}
alphabet="ACDEFGHIKLMNPQRSTVWY"
contexts=[]; actions=[]
for ordinal,item in enumerate(sorted(records,key=lambda x:str(x["context_id"])),1):
    context_id=str(item["context_id"])
    bundle=resolver.resolve_bundle(context_id)
    source=source_by_id.get(context_id)
    if not isinstance(source,dict):
        raise RuntimeError(f"source context absent:{context_id}")
    static_id=str(source.get("scaffold_static_id",""))
    static=resolver._scaffolds.get(static_id)
    if not isinstance(static,dict):
        raise RuntimeError(f"scaffold static authority absent:{context_id}:{static_id}")
    sequence=str(static.get("sequence","")).upper()
    if len(sequence)!=int(item["sequence_length"]):
        raise RuntimeError(f"authoritative scaffold sequence length differs:{context_id}")
    if any(value not in alphabet for value in sequence):
        raise RuntimeError(f"authoritative scaffold sequence is noncanonical:{context_id}")
    positions=tuple(sorted(map(int,item["designable_interface_positions"])))
    context_record={"ordinal":ordinal,"context_id":context_id,
        "scaffold_id":str(bundle.context.scaffold_id),"pose_id":str(bundle.context.pose_id),
        "initial_sequence":sequence,"sequence_length":len(sequence),
        "designable_interface_positions":positions,"mask_fingerprint":str(item["mask_fingerprint"])}
    context_record["context_rescreen_identity"]=sha(context_record)
    contexts.append(context_record)
    for position in positions:
        current=sequence[position]
        for amino_acid in alphabet:
            if amino_acid==current: continue
            body={"context_id":context_id,"scaffold_id":context_record["scaffold_id"],
                "pose_id":context_record["pose_id"],"current_sequence":sequence,
                "position":position,"current_amino_acid":current,
                "target_amino_acid":amino_acid,"remaining_budget":3,
                "mutation_history":[],"geometry_mask_sha256":mask_path.stem,
                "first_tier_candidate_limit":16,"first_tier_cumulative_probability":0.99,
                "second_tier_candidate_limit":32,"second_tier_cumulative_probability":0.995}
            body["action_identity"]=sha(body); actions.append(body)

document={"contract":"generation4-full-context-effective-adaptive-rescreen-workplan-v1",
    "status":"PASS","target_id":"pdl1_generic_v1","generation":4,
    "source_context_artifact_sha256":context_path.stem,
    "geometry_design_mask_sha256":mask_path.stem,
    "context_count":len(contexts),"designable_position_count":sum(len(x["designable_interface_positions"]) for x in contexts),
    "action_count":len(actions),"amino_acid_alphabet":alphabet,
    "effective_adaptive_provider_required":True,"first_tier":"16_BY_0.99",
    "second_tier":"32_BY_0.995","terminal_information_used":False,
    "execution_status":"PENDING_RESUMABLE_BACKGROUND_EXECUTION",
    "contexts":contexts,"actions":actions}
fingerprint=sha(document); document["workplan_fingerprint"]=fingerprint
artifact=output_root/f"{fingerprint}.json"
payload=canonical(document)+b"\n"; artifact.write_bytes(payload)
if hashlib.sha256(artifact.read_bytes()).hexdigest()!=hashlib.sha256(payload).hexdigest():
    raise RuntimeError("workplan roundtrip differs")

csv_path=data_root/"generation4_context_rescreen_actions.csv"
with csv_path.open("w",newline="",encoding="utf-8") as handle:
    fields=["action_identity","context_id","scaffold_id","pose_id","position","current_amino_acid","target_amino_acid","first_tier_candidate_limit","first_tier_cumulative_probability","second_tier_candidate_limit","second_tier_cumulative_probability"]
    writer=csv.DictWriter(handle,fieldnames=fields); writer.writeheader()
    for action in actions: writer.writerow({key:action[key] for key in fields})

result={"status":"PASS","contract":document["contract"],"context_count":len(contexts),
    "designable_position_count":document["designable_position_count"],"action_count":len(actions),
    "workplan_path":str(artifact),"workplan_fingerprint":fingerprint,
    "csv_path":str(csv_path),"execution_status":document["execution_status"],
    "next_stage":"121R2H_EXECUTE_RESUMABLE_GENERATION4_CONTEXT_RESCREEN",
    "model_and_checkpoint_changed":False,"training_resumed":False}
result_path.write_text(json.dumps(result,sort_keys=True,separators=(",",":"))+"\n",encoding="utf-8")
print(json.dumps(result,sort_keys=True))
PY
RUN_RC=$?
test "$RUN_RC" -eq 0 || fail 128 "WORKPLAN_BUILD_FAILED"

"$PYTHON" - "$RESULT" >"$SUMMARY" <<'PY'
import json,sys
value=json.load(open(sys.argv[1],encoding="utf-8"))
if value.get("status")!="PASS" or value.get("context_count")!=512: raise RuntimeError("workplan coverage differs")
if value.get("action_count",0)<=0 or value.get("designable_position_count",0)<=0: raise RuntimeError("empty rescreen inventory")
print("STAGE_121R2G_STATUS=PASS")
print("GENERATION4_FULL_CONTEXT_RESCREEN_WORKPLAN_READY=true")
print("CONTEXT_COUNT=512")
print("DESIGNABLE_POSITION_COUNT="+str(value["designable_position_count"]))
print("ACTION_COUNT="+str(value["action_count"]))
print("EFFECTIVE_ADAPTIVE_PROVIDER_REQUIRED=true")
print("FIRST_TIER_CONFIG=16_BY_0.99")
print("SECOND_TIER_CONFIG=32_BY_0.995")
print("EXECUTION_STARTED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("WORKPLAN="+value["workplan_path"])
print("CSV="+value["csv_path"])
print("NEXT_STAGE="+value["next_stage"])
print("RESULT=/tmp/a_x/121R2G_generation4_full_context_rescreen_workplan.json")
print("LOG=/tmp/a_x/121R2G_build_generation4_full_context_rescreen_workplan.log")
PY
AUDIT_RC=$?
test "$AUDIT_RC" -eq 0 || fail 128 "WORKPLAN_AUDIT_FAILED"
cat "$SUMMARY"
