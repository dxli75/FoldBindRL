#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
RESULT=/tmp/a_x/121R3G_B_B_A_terminal_packing_evidence_resolution.json
SUMMARY=/tmp/a_x/121R3G_B_B_A_SUMMARY.txt
STDERR=/tmp/a_x/121R3G_B_B_A.stderr
LOG=/tmp/a_x/121R3G_B_B_A_audit_terminal_packing_evidence_resolution.log
mkdir -p /tmp/a_x
exec > >(tee "$LOG") 2>&1
set +e
"$PYTHON" - "$PROJECT" "$RESULT" 2>"$STDERR" <<'PY'
import hashlib,json,os,sys,tempfile
from collections import Counter
from pathlib import Path
project=Path(sys.argv[1]);result_path=Path(sys.argv[2])
decision_root=project/"cache/on_demand_packing_decisions"
evidence_root=project/"cache/on_demand_packing_evidence"
def canonical(v):return json.dumps(v,sort_keys=True,separators=(",",":"),ensure_ascii=True).encode()
feasible=[]
for path in decision_root.rglob("*.json") if decision_root.is_dir() else []:
    try:doc=json.loads(path.read_bytes())
    except Exception:continue
    if doc.get("feasible") is True:
        feasible.append({"decision_path":str(path),"query_key":doc.get("query_key"),"provider_id":doc.get("provider_id"),"query_identity":doc.get("query_identity"),"packing_fingerprints":list(doc.get("packing_fingerprints") or [])})
evidence_files=list(evidence_root.rglob("*.json")) if evidence_root.is_dir() else []
by_stem={p.stem:p for p in evidence_files}; parsed_by_fp={}; evidence_parse_fail=[]
for p in evidence_files:
    try:d=json.loads(p.read_bytes())
    except Exception as exc:evidence_parse_fail.append({"path":str(p),"reason":str(exc)});continue
    candidates=[p.stem]
    if isinstance(d,dict):
        candidates += [str(d[k]) for k in ("packing_fingerprint","fingerprint","evidence_fingerprint") if d.get(k)]
    for fp in candidates:parsed_by_fp.setdefault(fp,(p,d))
resolved=[];unresolved=[];schema_keys=set();nested_keys=set();assignment_counts=[];node_counts=[]
for row in feasible:
    matches=[]
    for fp in row["packing_fingerprints"]:
        item=parsed_by_fp.get(fp)
        if item is None:
            unresolved.append({"packing_fingerprint":fp,"query_key":row["query_key"],"decision_path":row["decision_path"]});continue
        p,d=item
        if isinstance(d,dict):
            schema_keys.update(d)
            def collect(v,depth=0):
                if depth>5:return
                if isinstance(v,dict):
                    nested_keys.update(v)
                    for x in v.values():collect(x,depth+1)
                elif isinstance(v,list):
                    for x in v[:16]:collect(x,depth+1)
            collect(d)
            assignments=d.get("assignments") or d.get("packing_assignments") or []
            nodes=d.get("nodes") or d.get("rotamer_nodes") or []
            assignment_counts.append(len(assignments) if isinstance(assignments,list) else -1)
            node_counts.append(len(nodes) if isinstance(nodes,list) else -1)
        matches.append({"packing_fingerprint":fp,"path":str(p),"file_sha256":hashlib.sha256(p.read_bytes()).hexdigest(),"document":d})
    resolved.append({**row,"resolved_evidence":matches})
all_fp=sum(len(x["packing_fingerprints"]) for x in feasible);resolved_fp=sum(len(x["resolved_evidence"]) for x in resolved)
required_hits={k:sorted(x for x in nested_keys if k in x.lower()) for k in ("assignment","node","rotamer","chi","coordinate","anchor","geometry","sequence","provider","context","pose")}
audit={"contract":"stage121r3g-b-b-a-terminal-packing-evidence-resolution-audit-v1","status":"PASS","feasible_decision_count":len(feasible),"declared_packing_fingerprint_count":all_fp,"resolved_packing_fingerprint_count":resolved_fp,"unresolved_packing_fingerprint_count":len(unresolved),"evidence_json_count":len(evidence_files),"evidence_parse_failure_count":len(evidence_parse_fail),"evidence_root_keys":sorted(schema_keys),"evidence_nested_key_groups":required_hits,"assignment_count_min":min(assignment_counts) if assignment_counts else None,"assignment_count_max":max(assignment_counts) if assignment_counts else None,"node_count_min":min(node_counts) if node_counts else None,"node_count_max":max(node_counts) if node_counts else None,"resolved_feasible_decisions":resolved,"unresolved":unresolved,"parse_failures":evidence_parse_fail,"physical_labels_fabricated":False,"source_artifacts_changed":False,"production_puct_wired":False,"gpu_canary_executed":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_BUILD_LIVE_PACKING_RECEIPT_ADAPTER" if resolved_fp==all_fp and all_fp>0 else "121R3G_B_B_R1_INSTRUMENT_PROVIDER_EVIDENCE_PERSISTENCE"}
audit["audit_fingerprint"]=hashlib.sha256(canonical(audit)).hexdigest();payload=canonical(audit)+b"\n";result_path.parent.mkdir(parents=True,exist_ok=True)
fd,tmp=tempfile.mkstemp(prefix=f".{result_path.name}.",dir=result_path.parent)
try:
    with os.fdopen(fd,"wb") as f:f.write(payload);f.flush();os.fsync(f.fileno())
    os.replace(tmp,result_path)
finally:
    if os.path.exists(tmp):os.unlink(tmp)
print(json.dumps({k:audit[k] for k in ("status","audit_fingerprint","feasible_decision_count","declared_packing_fingerprint_count","resolved_packing_fingerprint_count","unresolved_packing_fingerprint_count","assignment_count_min","assignment_count_max","node_count_min","node_count_max","next_stage")},sort_keys=True))
PY
RC=$?
set -e
if [[ $RC -eq 0 ]];then
 "$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
with open(sys.argv[2],"w") as f:
 f.write("STAGE_121R3G_B_B_A_STATUS=PASS\nTERMINAL_PACKING_EVIDENCE_RESOLUTION_AUDIT_COMPLETE=true\n")
 for k in ("feasible_decision_count","declared_packing_fingerprint_count","resolved_packing_fingerprint_count","unresolved_packing_fingerprint_count","evidence_json_count","evidence_parse_failure_count","assignment_count_min","assignment_count_max","node_count_min","node_count_max"):
  f.write(f"{k.upper()}={d[k]}\n")
 f.write("PHYSICAL_LABELS_FABRICATED=false\nSOURCE_ARTIFACTS_CHANGED=false\nPRODUCTION_PUCT_WIRED=false\nGPU_CANARY_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n")
 f.write(f"NEXT_STAGE={d['next_stage']}\nRESULT={sys.argv[1]}\n")
PY
else
 cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_A_STATUS=FAIL
RC=154
REASON=TERMINAL_PACKING_EVIDENCE_RESOLUTION_AUDIT_FAILED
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
