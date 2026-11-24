#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
RESULT=/tmp/a_x/121R3G_A_live_packing_provider_and_puct_receipt_boundaries.json
SUMMARY=/tmp/a_x/121R3G_A_SUMMARY.txt
STDERR=/tmp/a_x/121R3G_A.stderr
LOG=/tmp/a_x/121R3G_A_audit_live_packing_provider_and_puct_receipt_boundaries.log

mkdir -p /tmp/a_x
exec > >(tee "$LOG") 2>&1
set +e
"$PYTHON" - "$PROJECT" "$RESULT" 2>"$STDERR" <<'PY'
import ast, hashlib, json, os, sys, tempfile
from pathlib import Path

project=Path(sys.argv[1]); result_path=Path(sys.argv[2])
src=project/"src/foldbindrl/mcts"
required={
    "effective_adaptive_on_demand_provider":src/"effective_adaptive_on_demand_provider.py",
    "on_demand_rotamer_packing":src/"on_demand_rotamer_packing.py",
    "packing_puct_executor":src/"packing_puct_executor.py",
    "mandatory_persistence":src/"mandatory_packing_receipt_persistence.py",
}
for name,path in required.items():
    if not path.is_file(): raise RuntimeError(f"required integration source absent: {name}:{path}")

def canonical(v): return json.dumps(v,sort_keys=True,separators=(",",":"),ensure_ascii=True).encode()
def source_inventory(path):
    raw=path.read_bytes(); text=raw.decode("utf-8"); tree=ast.parse(text)
    classes=[]; functions=[]; calls=[]
    for node in ast.walk(tree):
        if isinstance(node,ast.ClassDef):
            methods=[x.name for x in node.body if isinstance(x,(ast.FunctionDef,ast.AsyncFunctionDef))]
            classes.append({"name":node.name,"methods":sorted(methods),"line":node.lineno})
        elif isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            functions.append({"name":node.name,"line":node.lineno})
        elif isinstance(node,ast.Call):
            f=node.func
            if isinstance(f,ast.Attribute) and f.attr in {"evaluate","evaluate_with_receipt","expand","backup","persist_receipt"}:
                calls.append({"method":f.attr,"line":node.lineno})
    return {"path":str(path),"sha256":hashlib.sha256(raw).hexdigest(),"classes":classes,
            "functions":functions,"relevant_calls":calls}

sources={name:source_inventory(path) for name,path in required.items()}
provider_methods={m for c in sources["effective_adaptive_on_demand_provider"]["classes"] for m in c["methods"]}
packing_methods={m for c in sources["on_demand_rotamer_packing"]["classes"] for m in c["methods"]}
executor_methods={m for c in sources["packing_puct_executor"]["classes"] for m in c["methods"]}
if "evaluate_with_receipt" not in provider_methods:
    raise RuntimeError("active adaptive provider has no evaluate_with_receipt boundary")
if "evaluate" not in packing_methods:
    raise RuntimeError("on-demand packing provider has no evaluate boundary")
if not {"expand","backup"}.issubset(executor_methods):
    raise RuntimeError("PUCT executor expansion/backup boundary differs")

cache_roots=[project/"cache/on_demand_packing_decisions",project/"cache/on_demand_packing_receipts"]
files=[]
for root in cache_roots:
    if root.is_dir(): files.extend(sorted(root.rglob("*.json")))
files=files[:128]
documents=[]; parse_failures=[]
for path in files:
    try: doc=json.loads(path.read_bytes())
    except Exception as exc:
        parse_failures.append({"path":str(path),"reason":str(exc)}); continue
    def walk(value,path_expr="$",depth=0):
        if depth>5:return []
        out=[]
        if isinstance(value,dict):
            out.append({"path":path_expr,"keys":sorted(value),
                        "scalar_fields":{k:v for k,v in value.items() if v is None or isinstance(v,(str,int,float,bool))}})
            for k,v in value.items():
                if isinstance(v,(dict,list)):out.extend(walk(v,f"{path_expr}.{k}",depth+1))
        elif isinstance(value,list):
            for i,v in enumerate(value[:4]):
                if isinstance(v,(dict,list)):out.extend(walk(v,f"{path_expr}[{i}]",depth+1))
        return out
    documents.append({"path":str(path),"file_sha256":hashlib.sha256(path.read_bytes()).hexdigest(),
                      "root_type":type(doc).__name__,"schema_nodes":walk(doc)})

all_keys=set()
for item in documents:
    for node in item["schema_nodes"]: all_keys.update(node.get("keys") or [])
key_groups={
    "provider_identity":[x for x in all_keys if "provider" in x.lower() and ("id" in x.lower() or "fingerprint" in x.lower())],
    "request_identity":[x for x in all_keys if "request" in x.lower() and ("key" in x.lower() or "fingerprint" in x.lower())],
    "assignment_evidence":[x for x in all_keys if "assignment" in x.lower()],
    "rotamer_evidence":[x for x in all_keys if "rotamer" in x.lower()],
    "geometry_evidence":[x for x in all_keys if "geometry" in x.lower()],
    "anchor_evidence":[x for x in all_keys if "anchor" in x.lower() or "directional" in x.lower()],
    "receipt_identity":[x for x in all_keys if "receipt" in x.lower() and "fingerprint" in x.lower()],
}
key_groups={k:sorted(v) for k,v in key_groups.items()}

audit={
    "contract":"stage121r3g-a-live-packing-provider-and-puct-receipt-boundary-audit-v1",
    "status":"PASS",
    "source_inventories":sources,
    "evaluate_with_receipt_boundary_verified":True,
    "puct_expand_backup_boundary_verified":True,
    "mandatory_persistence_module_present":True,
    "persisted_json_sample_count":len(documents),
    "persisted_json_parse_failure_count":len(parse_failures),
    "persisted_schema_key_groups":key_groups,
    "persisted_document_samples":documents,
    "parse_failures":parse_failures,
    "source_artifacts_changed":False,
    "production_puct_wired":False,
    "gpu_canary_executed":False,
    "model_and_checkpoint_changed":False,
    "training_resumed":False,
    "next_stage":"121R3G_B_BUILD_SCHEMA_ADAPTER_AND_RUN_HISTORICAL_RECEIPT_CANARY",
}
audit_fp=hashlib.sha256(canonical(audit)).hexdigest(); audit["audit_fingerprint"]=audit_fp
payload=canonical(audit)+b"\n"; result_path.parent.mkdir(parents=True,exist_ok=True)
fd,tmp=tempfile.mkstemp(prefix=f".{result_path.name}.",dir=result_path.parent)
try:
    with os.fdopen(fd,"wb") as f:f.write(payload);f.flush();os.fsync(f.fileno())
    os.replace(tmp,result_path)
finally:
    if os.path.exists(tmp):os.unlink(tmp)
print(json.dumps({k:audit[k] for k in ("status","audit_fingerprint","persisted_json_sample_count",
      "persisted_json_parse_failure_count","persisted_schema_key_groups","next_stage")},sort_keys=True))
PY
RC=$?
set -e

if [[ $RC -eq 0 ]]; then
  "$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
g=d["persisted_schema_key_groups"]
with open(sys.argv[2],"w") as f:
    f.write("STAGE_121R3G_A_STATUS=PASS\n")
    f.write("LIVE_PACKING_PROVIDER_BOUNDARY_AUDIT_COMPLETE=true\n")
    f.write("EVALUATE_WITH_RECEIPT_BOUNDARY_VERIFIED=true\n")
    f.write("PUCT_EXPAND_BACKUP_BOUNDARY_VERIFIED=true\n")
    f.write(f"PERSISTED_JSON_SAMPLE_COUNT={d['persisted_json_sample_count']}\n")
    f.write(f"PERSISTED_JSON_PARSE_FAILURE_COUNT={d['persisted_json_parse_failure_count']}\n")
    for key in ("provider_identity","request_identity","assignment_evidence","rotamer_evidence","geometry_evidence","anchor_evidence","receipt_identity"):
        f.write(f"{key.upper()}_KEY_COUNT={len(g[key])}\n")
    f.write("SOURCE_ARTIFACTS_CHANGED=false\nPRODUCTION_PUCT_WIRED=false\nGPU_CANARY_EXECUTED=false\n")
    f.write("MODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n")
    f.write(f"NEXT_STAGE={d['next_stage']}\nRESULT={sys.argv[1]}\n")
PY
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3G_A_STATUS=FAIL
RC=152
REASON=LIVE_PACKING_PROVIDER_OR_PUCT_BOUNDARY_AUDIT_FAILED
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
