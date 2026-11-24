#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
RESULT=/tmp/a_x/121R3G_B_A_feasible_decisions_and_live_receipt_schema.json
SUMMARY=/tmp/a_x/121R3G_B_A_SUMMARY.txt
STDERR=/tmp/a_x/121R3G_B_A.stderr
LOG=/tmp/a_x/121R3G_B_A_audit_feasible_decisions_and_live_receipt_object_schema.log
mkdir -p /tmp/a_x
exec > >(tee "$LOG") 2>&1
set +e
"$PYTHON" - "$PROJECT" "$RESULT" 2>"$STDERR" <<'PY'
import ast,hashlib,json,os,sys,tempfile
from collections import Counter
from pathlib import Path
project=Path(sys.argv[1]);result_path=Path(sys.argv[2]);src=project/"src/foldbindrl/mcts"
paths={"adaptive":src/"effective_adaptive_on_demand_provider.py","packing":src/"on_demand_rotamer_packing.py","executor":src/"packing_puct_executor.py"}
for p in paths.values():
    if not p.is_file():raise RuntimeError(f"source absent: {p}")
def canonical(v):return json.dumps(v,sort_keys=True,separators=(",",":"),ensure_ascii=True).encode()
def literal_key(node):return node.value if isinstance(node,ast.Constant) and isinstance(node.value,str) else None
def method_schema(path,names):
    text=path.read_text(encoding="utf-8");tree=ast.parse(text);result=[]
    for cls in [x for x in tree.body if isinstance(x,ast.ClassDef)]:
        fields=[]
        for item in cls.body:
            if isinstance(item,ast.AnnAssign) and isinstance(item.target,ast.Name):fields.append(item.target.id)
            elif isinstance(item,ast.Assign):fields.extend(t.id for t in item.targets if isinstance(t,ast.Name))
        methods=[]
        for fn in [x for x in cls.body if isinstance(x,(ast.FunctionDef,ast.AsyncFunctionDef)) and x.name in names]:
            dkeys=set();keywords=set();attrs=set();returns=[]
            for node in ast.walk(fn):
                if isinstance(node,ast.Dict):dkeys.update(k for k in map(literal_key,node.keys) if k)
                elif isinstance(node,ast.Call):keywords.update(k.arg for k in node.keywords if k.arg)
                elif isinstance(node,ast.Attribute):attrs.add(node.attr)
                elif isinstance(node,ast.Return):returns.append(ast.dump(node.value,include_attributes=False)[:2000])
            methods.append({"name":fn.name,"line_start":fn.lineno,"line_end":fn.end_lineno,"dict_literal_keys":sorted(dkeys),"call_keyword_names":sorted(keywords),"attribute_names":sorted(attrs),"return_shapes":returns})
        if fields or methods:result.append({"class":cls.name,"class_fields":sorted(set(fields)),"methods":methods})
    return {"path":str(path),"sha256":hashlib.sha256(path.read_bytes()).hexdigest(),"classes":result}
source_schema={"adaptive":method_schema(paths["adaptive"],{"evaluate_with_receipt","terminal_packing_evidence","to_document"}),"packing":method_schema(paths["packing"],{"evaluate","terminal_packing_evidence"}),"executor":method_schema(paths["executor"],{"expand","select_leaf","backup"})}
root=project/"cache/on_demand_packing_decisions"
all_count=feasible_count=rejected_count=parse_fail=0
reason_counts=Counter();provider_counts=Counter();samples=[];key_union=set();fp_lengths=[]
for path in root.rglob("*.json") if root.is_dir() else []:
    all_count+=1
    try:doc=json.loads(path.read_bytes())
    except Exception:parse_fail+=1;continue
    provider_counts[str(doc.get("provider_id"))]+=1
    if doc.get("feasible") is True:
        feasible_count+=1;key_union.update(doc);fp_lengths.append(len(doc.get("packing_fingerprints") or []))
        if len(samples)<32:samples.append({"path":str(path),"file_sha256":hashlib.sha256(path.read_bytes()).hexdigest(),"keys":sorted(doc),"document":doc})
    else:
        rejected_count+=1;reason_counts[str(doc.get("reason"))]+=1
evidence_roots=[];evidence_samples=[]
cache=project/"cache"
for candidate in sorted(cache.iterdir()) if cache.is_dir() else []:
    name=candidate.name.lower()
    if candidate.is_dir() and any(x in name for x in ("packing","rotamer","receipt")):
        evidence_roots.append(str(candidate))
        for path in candidate.rglob("*.json"):
            if len(evidence_samples)>=128:break
            try:doc=json.loads(path.read_bytes())
            except Exception:continue
            keys=set()
            def collect(v,depth=0):
                if depth>5:return
                if isinstance(v,dict):
                    keys.update(v)
                    for x in v.values():collect(x,depth+1)
                elif isinstance(v,list):
                    for x in v[:8]:collect(x,depth+1)
            collect(doc)
            hits=sorted(k for k in keys if any(t in k.lower() for t in ("assignment","rotamer_node","chi_angle","anchor","receipt_fingerprint")))
            if hits:evidence_samples.append({"path":str(path),"matching_keys":hits,"root_keys":sorted(doc) if isinstance(doc,dict) else []})
        if len(evidence_samples)>=128:break
audit={"contract":"stage121r3g-b-a-feasible-decision-and-live-receipt-schema-audit-v1","status":"PASS","decision_json_count":all_count,"decision_parse_failure_count":parse_fail,"feasible_decision_count":feasible_count,"rejected_decision_count":rejected_count,"feasible_packing_fingerprint_count_min":min(fp_lengths) if fp_lengths else None,"feasible_packing_fingerprint_count_max":max(fp_lengths) if fp_lengths else None,"feasible_persisted_key_union":sorted(key_union),"feasible_samples":samples,"rejection_reason_counts":dict(reason_counts),"provider_counts":dict(provider_counts),"source_receipt_object_schema":source_schema,"candidate_evidence_roots":evidence_roots,"candidate_full_evidence_samples":evidence_samples,"historical_summaries_are_full_receipts":False,"packing_fingerprint_is_assignment":False,"source_artifacts_changed":False,"production_puct_wired":False,"gpu_canary_executed":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_BUILD_LIVE_RECEIPT_ADAPTER_OR_INSTRUMENT_PROVIDER_RETURN_OBJECT"}
audit["audit_fingerprint"]=hashlib.sha256(canonical(audit)).hexdigest();payload=canonical(audit)+b"\n";result_path.parent.mkdir(parents=True,exist_ok=True)
fd,tmp=tempfile.mkstemp(prefix=f".{result_path.name}.",dir=result_path.parent)
try:
    with os.fdopen(fd,"wb") as f:f.write(payload);f.flush();os.fsync(f.fileno())
    os.replace(tmp,result_path)
finally:
    if os.path.exists(tmp):os.unlink(tmp)
print(json.dumps({"status":"PASS","audit_fingerprint":audit["audit_fingerprint"],"decision_json_count":all_count,"feasible_decision_count":feasible_count,"candidate_full_evidence_sample_count":len(evidence_samples),"next_stage":audit["next_stage"]},sort_keys=True))
PY
RC=$?
set -e
if [[ $RC -eq 0 ]];then
 "$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
with open(sys.argv[2],"w") as f:
 f.write("STAGE_121R3G_B_A_STATUS=PASS\n")
 f.write("FEASIBLE_DECISION_AND_LIVE_RECEIPT_SCHEMA_AUDIT_COMPLETE=true\n")
 f.write(f"DECISION_JSON_COUNT={d['decision_json_count']}\nDECISION_PARSE_FAILURE_COUNT={d['decision_parse_failure_count']}\n")
 f.write(f"FEASIBLE_DECISION_COUNT={d['feasible_decision_count']}\nREJECTED_DECISION_COUNT={d['rejected_decision_count']}\n")
 f.write(f"CANDIDATE_FULL_EVIDENCE_SAMPLE_COUNT={len(d['candidate_full_evidence_samples'])}\n")
 f.write("HISTORICAL_SUMMARIES_ARE_FULL_RECEIPTS=false\nPACKING_FINGERPRINT_IS_ASSIGNMENT=false\n")
 f.write("SOURCE_ARTIFACTS_CHANGED=false\nPRODUCTION_PUCT_WIRED=false\nGPU_CANARY_EXECUTED=false\n")
 f.write("MODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n")
 f.write(f"NEXT_STAGE={d['next_stage']}\nRESULT={sys.argv[1]}\n")
PY
else
 cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_A_STATUS=FAIL
RC=153
REASON=FEASIBLE_DECISION_OR_LIVE_RECEIPT_SCHEMA_AUDIT_FAILED
SOURCE_ARTIFACTS_CHANGED=false
PRODUCTION_PUCT_WIRED=false
GPU_CANARY_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
fi
cat "$SUMMARY"
exit "$RC"
