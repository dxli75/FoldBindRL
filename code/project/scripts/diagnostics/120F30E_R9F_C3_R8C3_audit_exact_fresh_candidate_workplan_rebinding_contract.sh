#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
AUTHORITY_SHA="a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
PROVIDER_SHA="b63db172210490fa764e128ed8fb735dd97396d03096dd74e94190dedddf7796"
RUNNER_SHA="c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"
ACTIVE_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/$CANDIDATE_SHA.pt"
AUTHORITY="$PROJECT/cache/search_only_candidate_authorities/$AUTHORITY_SHA.json"
PROVIDER="$PROJECT/src/foldbindrl/model/search_only_candidate_policy_value_provider.py"
RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
ACTIVE="$PROJECT/checkpoints/mcts_policy_value/$ACTIVE_SHA.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/$LEDGER_SHA.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/$WAVE2_SHA.json"
R8C2_REPORT="$LOG_ROOT/120F30E_R9F_C3_R8C2_install_search_only_candidate_provider.json"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R8C3_exact_fresh_candidate_workplan_rebinding_contract.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R8C3_exact_fresh_candidate_workplan_rebinding_contract.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R8C3_exact_fresh_candidate_workplan_rebinding_contract.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R8C3_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

for spec in \
  "$CANDIDATE:$CANDIDATE_SHA" \
  "$AUTHORITY:$AUTHORITY_SHA" \
  "$PROVIDER:$PROVIDER_SHA" \
  "$RUNNER:$RUNNER_SHA" \
  "$ACTIVE:$ACTIVE_SHA" \
  "$REGISTRY:$REGISTRY_SHA" \
  "$LEDGER:$LEDGER_SHA" \
  "$WAVE2:$WAVE2_SHA"
do
  path="${spec%:*}"
  expected="${spec##*:}"
  [ -f "$path" ] || fail 120 "MISSING:$path"
  got="$(sha256sum "$path" | awk '{print $1}')"
  [ "$got" = "$expected" ] || fail 120 "SHA_DIFFERS:$path:$got"
done

[ -f "$R8C2_REPORT" ] || fail 120 "R8C2_REPORT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$RUNNER" "$CANDIDATE_SHA" "$AUTHORITY_SHA" "$R8C2_REPORT" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations
import ast, hashlib, json, sys
from pathlib import Path

project=Path(sys.argv[1]).resolve()
runner=Path(sys.argv[2]).resolve()
candidate_sha=sys.argv[3]
authority_sha=sys.argv[4]
r8c2_path=Path(sys.argv[5]).resolve()
report_path=Path(sys.argv[6]).resolve()
details_path=Path(sys.argv[7]).resolve()

FRESH8={
"1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
"205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
"23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
"613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
"7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
"ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
"ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
"f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
}

def sha(p):
    h=hashlib.sha256()
    with p.open("rb") as f:
        for c in iter(lambda:f.read(1<<20),b""):
            h.update(c)
    return h.hexdigest()

r8c2=json.loads(r8c2_path.read_text(encoding="utf-8"))
if r8c2.get("status")!="PASS":
    raise SystemExit("R8C2_NOT_PASS")
if r8c2.get("authority",{}).get("sha256")!=authority_sha:
    raise SystemExit("R8C2_AUTHORITY_DIFFERS")
if r8c2.get("candidate_model_state_byte_identical_after_load") is not True:
    raise SystemExit("R8C2_CANDIDATE_STATE_NOT_IDENTICAL")

# Exact runner evidence.
text=runner.read_text(encoding="utf-8")
tree=ast.parse(text,filename=str(runner))
workplan_checks=[]
for node in ast.walk(tree):
    if isinstance(node,ast.Call):
        try:
            src=ast.unparse(node)
        except Exception:
            src=""
        if "workplan" in src.lower() or "production-mcts-workplan-v1" in src:
            workplan_checks.append({"lineno":getattr(node,"lineno",-1),"source":src})

# Find builder/source definitions that mention production workplan/task contracts.
tokens={
"production-mcts-workplan-v1",
"production-mcts-search-task-v1",
"production-mcts-search-task-identity-v1",
"production-packing-puct-search-identity-v1",
"production-mcts-search-config-v1",
}
source_hits=[]
builders=[]
for root in [project/"src/foldbindrl", project/"scripts"]:
    if not root.exists():
        continue
    for p in root.rglob("*.py"):
        try:
            t=p.read_text(encoding="utf-8")
        except Exception:
            continue
        hits=sorted(x for x in tokens if x in t)
        if not hits:
            continue
        try:
            tr=ast.parse(t,filename=str(p))
        except SyntaxError:
            continue
        defs=[]
        for node in tr.body:
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
                seg=ast.get_source_segment(t,node) or ""
                if any(x in seg for x in hits):
                    params=[a.arg for a in list(node.args.args)+list(node.args.kwonlyargs)]
                    row={"name":node.name,"lineno":node.lineno,"params":params,
                         "tokens":[x for x in hits if x in seg]}
                    defs.append(row)
                    if "production-mcts-workplan-v1" in seg:
                        lower=seg.lower()
                        row2={"path":str(p.relative_to(project)),**row,
                              "checkpoint_explicit":("checkpoint_sha256" in lower or any("checkpoint" in q.lower() for q in params)),
                              "registry_coupled":("current.json" in lower or "model_registry" in lower)}
                        builders.append(row2)
        source_hits.append({"path":str(p.relative_to(project)),"sha256":sha(p),"tokens":hits,"definitions":defs})

# Discover actual workplans.
def strings(obj):
    out=[]
    if isinstance(obj,dict):
        for k,v in obj.items():
            if isinstance(k,str): out.append(k)
            out.extend(strings(v))
    elif isinstance(obj,list):
        for v in obj: out.extend(strings(v))
    elif isinstance(obj,str):
        out.append(obj)
    return out

def fields(obj,prefix=""):
    out=[]
    if isinstance(obj,dict):
        for k,v in obj.items():
            p=f"{prefix}.{k}" if prefix else k
            if any(x in k.lower() for x in ("checkpoint","identity","fingerprint","sha256")):
                out.append({"path":p,"value":v})
            out.extend(fields(v,p))
    elif isinstance(obj,list):
        for i,v in enumerate(obj):
            out.extend(fields(v,f"{prefix}[{i}]"))
    return out

workplans=[]
for p in project.rglob("*.json"):
    try:
        if p.stat().st_size>3_000_000:
            continue
        obj=json.loads(p.read_text(encoding="utf-8"))
    except Exception:
        continue
    if not isinstance(obj,dict) or obj.get("contract")!="production-mcts-workplan-v1":
        continue
    s=set(strings(obj))
    fresh=len(FRESH8 & s)
    workplans.append({
        "path":str(p.relative_to(project)),
        "sha256":sha(p),
        "fresh8_id_count":fresh,
        "workplan_status":obj.get("workplan_status"),
        "execution_status":obj.get("execution_status"),
        "target_id":obj.get("target_id"),
        "task_count":len(obj.get("tasks",[])) if isinstance(obj.get("tasks"),list) else None,
        "search_config":obj.get("search_config"),
        "bound_fields":fields(obj),
    })

workplans.sort(key=lambda r:(-r["fresh8_id_count"],r["path"]))
fresh_templates=[r for r in workplans if r["fresh8_id_count"]==8]
safe_builders=[b for b in builders if b["checkpoint_explicit"] and not b["registry_coupled"]]

if fresh_templates and safe_builders:
    classification=("EXACT_FRESH8_WORKPLAN_TEMPLATE_AND_CHECKPOINT_EXPLICIT_BUILDER_FOUND_"
                    "CANDIDATE_WORKPLAN_MAY_BE_BUILT_WITHOUT_REGISTRY_REBINDING")
    next_stage=("120F30E_R9F_C3_R8C4_BUILD_CONTENT_ADDRESSED_FRESH_CANDIDATE_"
                "MCTS_WORKPLAN_AND_CPU_PREFLIGHT")
elif fresh_templates:
    classification=("FRESH8_WORKPLAN_TEMPLATE_FOUND_BUT_CHECKPOINT_EXPLICIT_BUILDER_NOT_PROVEN_"
                    "REQUIRES_EXACT_WORKPLAN_IDENTITY_REBINDING_AUDIT")
    next_stage=("120F30E_R9F_C3_R8C3A_AUDIT_EXACT_WORKPLAN_TASK_IDENTITY_RECOMPUTATION_BOUNDARY")
else:
    classification=("NO_EXACT_FRESH8_WORKPLAN_TEMPLATE_FOUND_REQUIRES_ARTIFACT_PROVENANCE_"
                    "RESOLUTION_BEFORE_CANDIDATE_WORKPLAN_BUILD")
    next_stage=("120F30E_R9F_C3_R8C3A_RESOLVE_FRESH8_WORKPLAN_AND_COMPANION_ARTIFACT_PROVENANCE")

report={
"stage":"120F30E_R9F_C3_R8C3",
"status":"PASS",
"audit_mode":"READ_ONLY_EXACT_WORKPLAN_REBINDING",
"classification":classification,
"candidate":{"checkpoint_sha256":candidate_sha,"authority_sha256":authority_sha},
"runner_workplan_checks":workplan_checks,
"source_hits":source_hits,
"builder_candidates":builders,
"safe_checkpoint_explicit_builders":safe_builders,
"workplan_count":len(workplans),
"fresh8_workplan_template_count":len(fresh_templates),
"fresh8_templates":fresh_templates[:10],
"workplans_top50":workplans[:50],
"build_readiness":{
    "safe_checkpoint_explicit_builder_found":bool(safe_builders),
    "exact_fresh8_template_found":bool(fresh_templates),
    "candidate_workplan_build_allowed_yet":bool(safe_builders and fresh_templates),
    "old_wave2_resume_allowed":False,
},
"frozen_constraints":{
    "maximum_branching":4,
    "maximum_on_demand_proposals":8,
    "on_demand_candidate_limit":8,
    "on_demand_cumulative_probability":0.95,
    "on_demand_proposal_multiplier":2,
    "simulations_per_root":32,
    "root_count":8,
    "c_puct":2.5,
    "dirichlet_alpha":0.3,
    "dirichlet_fraction":0.25,
    "seed":20260812,
    "online_sidechain_packing_required":True,
    "fresh_tree_only":True,
    "terminal_evaluation_enabled":False,
    "native_backup_enabled":False,
    "training_enabled":False,
    "promotion_enabled":False,
},
"model_status":{
    "search_only_candidate_provider_installed":True,
    "fresh_candidate_workplan_built":False,
    "fresh_mcts_behavioral_closure_complete":False,
    "model_problem_closed":False,
    "multi_round_native_backup_allowed_yet":False,
},
"source_modified":False,
"runner_modified":False,
"checkpoint_modified":False,
"registry_modified":False,
"replay_modified":False,
"ledger_modified":False,
"wave2_modified":False,
"cache_modified":False,
"gpu_used":False,
"provider_inference_called":False,
"mcts_used":False,
"native_backup_started":False,
"training_started":False,
"next_stage":next_stage,
}
report_path.write_text(json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",encoding="utf-8")
details_path.write_text(
    "\n".join([
        "F30E_R9F_C3_R8C3 EXACT FRESH CANDIDATE WORKPLAN REBINDING AUDIT",
        "="*110,
        "CLASSIFICATION="+classification,
        f"WORKPLAN_COUNT={len(workplans)}",
        f"FRESH8_TEMPLATE_COUNT={len(fresh_templates)}",
        f"SAFE_BUILDER_COUNT={len(safe_builders)}",
        "SAFE_BUILDERS="+json.dumps(safe_builders,sort_keys=True),
        "FRESH8_TEMPLATES="+json.dumps(fresh_templates[:10],sort_keys=True),
    ])+"\n",
    encoding="utf-8",
)

print("CLASSIFICATION="+classification)
print("WORKPLAN_COUNT="+str(len(workplans)))
print("FRESH8_WORKPLAN_TEMPLATE_COUNT="+str(len(fresh_templates)))
print("SAFE_CHECKPOINT_EXPLICIT_BUILDER_COUNT="+str(len(safe_builders)))
print("SAFE_CHECKPOINT_EXPLICIT_BUILDERS="+json.dumps(safe_builders,sort_keys=True))
print("FRESH8_TEMPLATES="+json.dumps(fresh_templates[:10],sort_keys=True))
print("BUILD_READINESS="+json.dumps(report["build_readiness"],sort_keys=True))
print("FROZEN_CONSTRAINTS="+json.dumps(report["frozen_constraints"],sort_keys=True))
print("MODEL_STATUS="+json.dumps(report["model_status"],sort_keys=True))
print("SOURCE_MODIFIED=false")
print("RUNNER_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_INFERENCE_CALLED=false")
print("MCTS_USED=false")
print("NATIVE_BACKUP_STARTED=false")
print("TRAINING_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "R8C3_EXACT_WORKPLAN_REBINDING_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding="utf-8"))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R8C3_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "WORKPLAN_COUNT=$(getf workplan_count)"
echo "FRESH8_WORKPLAN_TEMPLATE_COUNT=$(getf fresh8_workplan_template_count)"
echo "SAFE_CHECKPOINT_EXPLICIT_BUILDERS=$(getf safe_checkpoint_explicit_builders)"
echo "FRESH8_TEMPLATES=$(getf fresh8_templates)"
echo "BUILD_READINESS=$(getf build_readiness)"
echo "FROZEN_CONSTRAINTS=$(getf frozen_constraints)"
echo "MODEL_STATUS=$(getf model_status)"
echo 'SOURCE_MODIFIED=false'
echo 'RUNNER_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_INFERENCE_CALLED=false'
echo 'MCTS_USED=false'
echo 'NATIVE_BACKUP_STARTED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
