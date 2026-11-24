#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
R0O_DIAGNOSTIC="$PROJECT/scripts/diagnostics/execute_real_bbdep_adaptive_shadow_canary.py"
R0I_RESULT="$OUT_ROOT/121R0I_tier_a_broader_retry_shadow_canary.json"
R0K_RESULT="$OUT_ROOT/121R0K_stratified_broader_retry_shadow_calibration.json"
EVIDENCE_ROOT="$PROJECT/cache/on_demand_packing_evidence/692139321729ce010ff5e78c1dc6f6875e03b1337b5fa2c661312070be38064e"
R0B_DIAGNOSTIC="$PROJECT/scripts/diagnostics/audit_exact_on_demand_rejection_substages.py"
R0I_DIAGNOSTIC="$PROJECT/scripts/diagnostics/execute_tier_a_broader_retry_shadow_canary.py"
CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
INDEX="$PROJECT/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
GEOMETRY_AUDIT="$PROJECT/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"
RECEPTOR="$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"
RESULT="$OUT_ROOT/121R2E_real_bbdep_effective_adaptive_canary.json"
STDERR="$OUT_ROOT/121R2E_real_bbdep_effective_adaptive_canary.stderr"
SUMMARY="$OUT_ROOT/121R2E_SUMMARY.txt"
LOG="$OUT_ROOT/121R2E_execute_real_bbdep_effective_adaptive_canary.log"

mkdir -p "$OUT_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2E_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "PRODUCTION_MCTS_WIRED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "RESULT=$RESULT"
    echo "STDERR=$STDERR"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$R0O_DIAGNOSTIC" "$R0I_RESULT" "$R0K_RESULT" \
  "$R0B_DIAGNOSTIC" "$R0I_DIAGNOSTIC" "$CONTEXT" "$VERIFIED" "$FIELD" \
  "$INDEX" "$GEOMETRY_AUDIT" "$RECEPTOR" \
  "$PROJECT/src/foldbindrl/mcts/effective_adaptive_on_demand_provider.py"; do
  test -e "$path" || fail 126 "REQUIRED_INPUT_MISSING:$path"
done
test -d "$SCAFFOLD_ROOT" || fail 126 "SCAFFOLD_ROOT_MISSING"
test -d "$EVIDENCE_ROOT" || fail 126 "PROVIDER_EVIDENCE_ROOT_MISSING"

PYTHONPATH="$PROJECT/src" "$PYTHON" - \
  "$PROJECT" "$R0O_DIAGNOSTIC" "$R0I_RESULT" "$R0K_RESULT" "$EVIDENCE_ROOT" \
  "$R0B_DIAGNOSTIC" "$R0I_DIAGNOSTIC" "$CONTEXT" "$VERIFIED" "$FIELD" \
  "$INDEX" "$GEOMETRY_AUDIT" "$SCAFFOLD_ROOT" "$RECEPTOR" "$RESULT" \
  >"$LOG" 2>"$STDERR" <<'PY'
import importlib.util, json, sys
from pathlib import Path

from foldbindrl.mcts.adaptive_on_demand_query import DEFAULT_FIRST_TIER, DEFAULT_SECOND_TIER
from foldbindrl.mcts.effective_adaptive_on_demand_provider import EffectiveAdaptiveOnDemandProvider
from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

(project, r0o_path, r0i_path, r0k_path, evidence_root, r0b_path, r0i_diag,
 context_path, verified_path, field_path, index_path, audit_path, scaffold_root,
 receptor_path, output_path) = [Path(value).resolve() for value in sys.argv[1:]]

def load(path):
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict): raise RuntimeError(f"JSON object required: {path}")
    return value

def import_at(path,name):
    spec=importlib.util.spec_from_file_location(name,path)
    if spec is None or spec.loader is None: raise RuntimeError(f"cannot import {path}")
    module=importlib.util.module_from_spec(spec); sys.modules[name]=module
    spec.loader.exec_module(module); return module

r0o=import_at(r0o_path,"stage121r2e_r0o")
r0i=load(r0i_path); r0k=load(r0k_path)
cases=r0o.choose_cases(r0i,r0k)
r0i_module=import_at(r0i_diag,"stage121r2e_r0i")
r0b=r0i_module.import_r0b(r0b_path); r0i_module.install_metric_trace(r0b)
resolver=StaticGeometryResolver(project_root=project,context_artifact=context_path,
    verified_context_artifact=verified_path,field_artifact=field_path,
    scaffold_root=scaffold_root,receptor_path=receptor_path)

trace=r0b.TraceSession()
first_base=BBDepOnDemandPackingProvider(project_root=project,resolver=resolver,
    context_artifact=context_path,verified_context_artifact=verified_path,
    index_artifact=index_path,geometry_audit_artifact=audit_path,
    config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=16,
        cumulative_probability=0.99,maximum_active_positions=16))
first_base._candidate_provider=r0b.CandidateProviderTrace(first_base._candidate_provider,trace)
first_base._expander=r0b.ExpanderTrace(first_base._expander,trace)
first_base._coarse=r0b.CoarseTrace(first_base._coarse,trace)
first_base._directional=r0b.DirectionalTrace(first_base._directional,trace)
first_base._packer=r0b.PackerTrace(first_base._packer,trace)
first=r0o.PreparedFirstTierProvider(first_base,trace)
second=BBDepOnDemandPackingProvider(project_root=project,resolver=resolver,
    context_artifact=context_path,verified_context_artifact=verified_path,
    index_artifact=index_path,geometry_audit_artifact=audit_path,
    config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=32,
        cumulative_probability=0.995,maximum_active_positions=16))
wrapper=EffectiveAdaptiveOnDemandProvider(first_tier_provider=first,
    second_tier_provider=second,trace_source=r0o.RealInitialTraceSource(r0b,trace),
    first_tier_config=DEFAULT_FIRST_TIER,second_tier_config=DEFAULT_SECOND_TIER)

records=[]
try:
    for ordinal,(case_name,source) in enumerate(cases,1):
        provider_fp=str(source["historical_provider_evidence_fingerprint"])
        doc=load(evidence_root/f"{provider_fp}.json")
        action=doc["request_action_identity"]
        request=OnDemandPackingRequest.create(context_id=str(action["context_id"]),
            scaffold_id=str(action["scaffold_id"]),pose_id=str(action["pose_id"]),
            current_sequence=str(action["current_sequence"]),position=int(action["position"]),
            target_amino_acid=str(action["target_amino_acid"]),
            remaining_budget=int(action["remaining_budget"]),mutation_history=action["mutation_history"])
        geometry=resolver.resolve(request.context_id)
        decision,receipt=wrapper.evaluate_with_receipt(request,geometry)
        if decision.provider_id != wrapper.provider_id: raise RuntimeError("effective provider identity differs")
        if receipt.selected_tier == "SECOND" and not receipt.second_tier_called:
            raise RuntimeError("second-tier selection without call")
        if receipt.rescued_feasible and not decision.feasible:
            raise RuntimeError("rescued decision is not feasible")
        if case_name == "TIER_C_CONTROL" and receipt.second_tier_called:
            raise RuntimeError("Tier-C control unexpectedly escalated")
        records.append({"ordinal":ordinal,"case":case_name,
            "request_fingerprint":request.request_fingerprint,
            "effective_feasible":bool(decision.feasible),"receipt":receipt.to_document()})
        print(f"[{ordinal}/4] {case_name} class={receipt.escalation_class} tier={receipt.selected_tier} rescued={receipt.rescued_feasible}",file=sys.stderr,flush=True)
finally:
    wrapper.close()

second_calls=sum(x["receipt"]["second_tier_called"] for x in records)
rescues=sum(x["receipt"]["rescued_feasible"] for x in records)
first_tier_feasible=sum(
    x["receipt"]["selected_tier"] == "FIRST" and x["effective_feasible"]
    for x in records
)
absorbed_historical_rescues=sum(
    x["case"].endswith("_RESCUE")
    and x["receipt"]["selected_tier"] == "FIRST"
    and x["effective_feasible"]
    for x in records
)
if second_calls < 1: raise RuntimeError("effective adaptive canary produced no escalation")
if rescues + absorbed_historical_rescues < 1:
    raise RuntimeError("neither second-tier rescue nor first-tier absorbed rescue was observed")
result={"contract":"stage121r2e-real-bbdep-effective-adaptive-canary-v2","status":"PASS",
    "canary_case_count":len(records),"second_tier_call_count":second_calls,
    "rescued_feasible_count":rescues,
    "first_tier_feasible_count":first_tier_feasible,
    "absorbed_historical_rescue_count":absorbed_historical_rescues,
    "tier_c_second_tier_call_count":sum(x["case"]=="TIER_C_CONTROL" and x["receipt"]["second_tier_called"] for x in records),
    "effective_provider_id":wrapper.provider_id,"effective_decision_behavior_changed":True,
    "persistent_cache_written":False,"production_mcts_wired":False,
    "model_and_checkpoint_changed":False,"training_resumed":False,"gpu_required":False,
    "next_stage":"121R2F_WIRE_EFFECTIVE_ADAPTIVE_PROVIDER_INTO_FRESH_PUCT","records":records}
output_path.write_text(json.dumps(result,sort_keys=True,separators=(",",":"))+"\n",encoding="utf-8")
print(json.dumps({k:result[k] for k in ("status","canary_case_count","second_tier_call_count","rescued_feasible_count","next_stage")},sort_keys=True))
PY
RUN_RC=$?

if test "$RUN_RC" -ne 0; then
  cat "$STDERR" >>"$LOG" 2>/dev/null || true
  fail 126 "REAL_BBDEP_EFFECTIVE_CANARY_FAILED"
fi

"$PYTHON" - "$RESULT" >"$SUMMARY" <<'PY'
import json,sys
value=json.load(open(sys.argv[1],encoding="utf-8"))
if value.get("status")!="PASS" or value.get("canary_case_count")!=4: raise RuntimeError("canary inventory differs")
if value.get("second_tier_call_count",0)<1: raise RuntimeError("effective escalation absent")
if value.get("rescued_feasible_count",0)+value.get("absorbed_historical_rescue_count",0)<1:
    raise RuntimeError("effective or absorbed rescue absent")
if value.get("tier_c_second_tier_call_count")!=0: raise RuntimeError("Tier-C escalation differs")
print("STAGE_121R2E_STATUS=PASS")
print("REAL_BBDEP_EFFECTIVE_ADAPTIVE_CANARY_COMPLETE=true")
print("CANARY_CASE_COUNT=4")
print("SECOND_TIER_CALL_COUNT="+str(value["second_tier_call_count"]))
print("RESCUED_FEASIBLE_COUNT="+str(value["rescued_feasible_count"]))
print("FIRST_TIER_FEASIBLE_COUNT="+str(value["first_tier_feasible_count"]))
print("ABSORBED_HISTORICAL_RESCUE_COUNT="+str(value["absorbed_historical_rescue_count"]))
print("TIER_C_SECOND_TIER_CALL_COUNT=0")
print("EFFECTIVE_DECISION_BEHAVIOR_CHANGED=true")
print("PERSISTENT_CACHE_WRITTEN=false")
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE="+value["next_stage"])
print("RESULT=/tmp/a_x/121R2E_real_bbdep_effective_adaptive_canary.json")
print("STDERR=/tmp/a_x/121R2E_real_bbdep_effective_adaptive_canary.stderr")
print("LOG=/tmp/a_x/121R2E_execute_real_bbdep_effective_adaptive_canary.log")
PY
AUDIT_RC=$?
test "$AUDIT_RC" -eq 0 || fail 126 "RESULT_AUDIT_FAILED"
cat "$SUMMARY"
