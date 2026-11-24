#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R8C1
#
# READ-ONLY boundary audit for the dedicated search-only candidate provider.
#
# R8C0_R2 proved that:
#   - the validated candidate cannot be relabelled as a promoted checkpoint;
#   - the existing value-warm-start provider intentionally discards learned
#     policy semantics and therefore cannot carry the repaired packing policy;
#   - a dedicated search-only provider is required.
#
# This stage determines the MINIMAL safe implementation boundary before any
# source modification.
#
# It audits:
#   1) exact search-runner use of the provider object;
#   2) exact ActivePolicyValueProvider / BootstrapValueProvider public surface;
#   3) whether downstream search code uses duck typing or hard isinstance/type
#      restrictions;
#   4) candidate vs active model-state key/shape/dtype compatibility;
#   5) whether the production loader can remain byte-identical;
#   6) exact recommended new module / optional runner gate / authority artifact
#      and their responsibilities.
#
# It does NOT modify src/**, scripts/run/**, checkpoint files, registry, replay,
# ledger, Wave2, caches, or use GPU/provider inference/MCTS/training.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/$CANDIDATE_SHA.pt"

ACTIVE_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
ACTIVE_PT="$PROJECT/checkpoints/mcts_policy_value/$ACTIVE_SHA.pt"

SEARCH_RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
EXPECTED_SEARCH_RUNNER_SHA="c56bed318ac2597e213ca8cfb6f0c10b4b74434934d8c12a2f573ba143b3a695"
ACTIVE_PROVIDER_SOURCE="$PROJECT/src/foldbindrl/model/active_policy_value_provider.py"
BOOTSTRAP_PROVIDER_SOURCE="$PROJECT/src/foldbindrl/model/bootstrap_value_provider.py"
MODEL_SOURCE="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
PACKING_EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
RESUMABLE_WAVE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
GPU3_RUNTIME="$PROJECT/src/foldbindrl/mcts/gpu3_wave_runtime.py"

R7_REPORT="$LOG_ROOT/120F30E_R9F_C3_R7_independent_audit_weighted_geometry_sgd_candidate.json"
R8A_REPORT="$LOG_ROOT/120F30E_R9F_C3_R8A_exact_fresh_mcts_candidate_binding_and_search_only_entrypoint.json"
R8B_REPORT="$LOG_ROOT/120F30E_R9F_C3_R8B_fresh_mcts_candidate_schema_cli_and_closure_observability.json"
R8C0_REPORT="$LOG_ROOT/120F30E_R9F_C3_R8C0_R2_search_checkpoint_adapter_contract.json"

REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/$LEDGER_SHA.json"
WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/$WAVE2_SHA.json"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R8C1_minimal_dedicated_search_only_candidate_provider_boundary.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R8C1_minimal_dedicated_search_only_candidate_provider_boundary.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R8C1_minimal_dedicated_search_only_candidate_provider_boundary.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R8C1_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$CANDIDATE" "$CANDIDATE_SHA" "$ACTIVE_PT" "$ACTIVE_SHA" \
"$SEARCH_RUNNER" "$EXPECTED_SEARCH_RUNNER_SHA" \
"$ACTIVE_PROVIDER_SOURCE" "$BOOTSTRAP_PROVIDER_SOURCE" "$MODEL_SOURCE" \
"$PACKING_EXECUTOR" "$RESUMABLE_WAVE" "$GPU3_RUNTIME" \
"$R7_REPORT" "$R8A_REPORT" "$R8B_REPORT" "$R8C0_REPORT" \
"$REGISTRY" "$EXPECTED_REGISTRY_SHA" \
"$LEDGER" "$LEDGER_SHA" "$WAVE2" "$WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import inspect
import json
import sys
from pathlib import Path
from typing import Any

import torch

project=Path(sys.argv[1]).resolve()
candidate_path=Path(sys.argv[2]).resolve()
candidate_sha=sys.argv[3]
active_pt=Path(sys.argv[4]).resolve()
active_sha=sys.argv[5]
search_runner=Path(sys.argv[6]).resolve()
expected_search_runner_sha=sys.argv[7]
active_provider_source=Path(sys.argv[8]).resolve()
bootstrap_provider_source=Path(sys.argv[9]).resolve()
model_source=Path(sys.argv[10]).resolve()
packing_executor=Path(sys.argv[11]).resolve()
resumable_wave=Path(sys.argv[12]).resolve()
gpu3_runtime=Path(sys.argv[13]).resolve()
r7_path=Path(sys.argv[14]).resolve()
r8a_path=Path(sys.argv[15]).resolve()
r8b_path=Path(sys.argv[16]).resolve()
r8c0_path=Path(sys.argv[17]).resolve()
registry_path=Path(sys.argv[18]).resolve()
registry_sha=sys.argv[19]
ledger_path=Path(sys.argv[20]).resolve()
ledger_sha=sys.argv[21]
wave2_path=Path(sys.argv[22]).resolve()
wave2_sha=sys.argv[23]
report_path=Path(sys.argv[24]).resolve()
details_path=Path(sys.argv[25]).resolve()

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

def verify(label:str,path:Path,expected:str)->None:
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    got=sha(path)
    if got!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{got}:expected={expected}")

verify("CANDIDATE",candidate_path,candidate_sha)
verify("ACTIVE_CHECKPOINT",active_pt,active_sha)
verify("SEARCH_RUNNER",search_runner,expected_search_runner_sha)
verify("REGISTRY",registry_path,registry_sha)
verify("LEDGER",ledger_path,ledger_sha)
verify("WAVE2",wave2_path,wave2_sha)

for label,path in (
    ("ACTIVE_PROVIDER_SOURCE",active_provider_source),
    ("BOOTSTRAP_PROVIDER_SOURCE",bootstrap_provider_source),
    ("MODEL_SOURCE",model_source),
    ("PACKING_EXECUTOR",packing_executor),
    ("RESUMABLE_WAVE",resumable_wave),
    ("GPU3_RUNTIME",gpu3_runtime),
    ("R7_REPORT",r7_path),
    ("R8A_REPORT",r8a_path),
    ("R8B_REPORT",r8b_path),
    ("R8C0_REPORT",r8c0_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")

r7=json.loads(r7_path.read_text(encoding="utf-8"))
r8a=json.loads(r8a_path.read_text(encoding="utf-8"))
r8b=json.loads(r8b_path.read_text(encoding="utf-8"))
r8c0=json.loads(r8c0_path.read_text(encoding="utf-8"))

if r7.get("status")!="PASS":
    raise SystemExit("R7_NOT_PASS")
if r7.get("candidate_sha256")!=candidate_sha:
    raise SystemExit("R7_CANDIDATE_SHA_DIFFERS")
if r8a.get("classification") != (
    "EXPLICIT_CANDIDATE_CHECKPOINT_BINDING_AND_SEARCH_ONLY_ENTRYPOINT_CONFIRMED"
):
    raise SystemExit("R8A_CLASSIFICATION_DIFFERS")
if r8b.get("classification") != (
    "SEARCH_ENTRYPOINT_READY_BUT_WARMUP_CANDIDATE_SCHEMA_NOT_DIRECTLY_PROVEN_"
    "REQUIRES_SEARCH_CHECKPOINT_ADAPTER"
):
    raise SystemExit("R8B_CLASSIFICATION_DIFFERS")
if r8c0.get("classification") != (
    "NO_EXISTING_NONPROMOTED_CHECKPOINT_CONTRACT_PROVEN_TO_PRESERVE_"
    "CANDIDATE_PACKING_POLICY_REQUIRES_DEDICATED_SEARCH_ONLY_PROVIDER_ADAPTER"
):
    raise SystemExit("R8C0_CLASSIFICATION_DIFFERS")
if r8c0.get("adapter_safety",{}).get(
    "existing_safe_nonpromoted_contract_found"
) is not False:
    raise SystemExit("R8C0_EXISTING_CONTRACT_BOUNDARY_DIFFERS")

r8c0_provider=r8c0.get("production_provider_source",{})
expected_active_provider_sha=r8c0_provider.get("sha256")
if not isinstance(expected_active_provider_sha,str) or len(expected_active_provider_sha)!=64:
    raise SystemExit("R8C0_ACTIVE_PROVIDER_SHA_MISSING")
verify("ACTIVE_PROVIDER_SOURCE",active_provider_source,expected_active_provider_sha)

bootstrap_runtime=(r8c0.get("bootstrap_value_provider",{}).get("runtime_class",{}))
expected_bootstrap_sha=bootstrap_runtime.get("source_file_sha256")
if not isinstance(expected_bootstrap_sha,str) or len(expected_bootstrap_sha)!=64:
    raise SystemExit("R8C0_BOOTSTRAP_PROVIDER_SHA_MISSING")
verify("BOOTSTRAP_PROVIDER_SOURCE",bootstrap_provider_source,expected_bootstrap_sha)

source_paths=[
    active_provider_source,
    bootstrap_provider_source,
    model_source,
    packing_executor,
    resumable_wave,
    gpu3_runtime,
    search_runner,
]
source_sha_before={str(p):sha(p) for p in source_paths}

candidate=torch.load(candidate_path,map_location="cpu",weights_only=False)
active=torch.load(active_pt,map_location="cpu",weights_only=False)

if not isinstance(candidate,dict):
    raise SystemExit("CANDIDATE_PAYLOAD_INVALID")
if candidate.get("contract")!="packing-action-geometry-sgd-warmup-candidate-v1":
    raise SystemExit("CANDIDATE_CONTRACT_DIFFERS")
if candidate.get("parent_checkpoint_sha256")!=active_sha:
    raise SystemExit("CANDIDATE_PARENT_SHA_DIFFERS")
if not isinstance(candidate.get("model_state_dict"),dict):
    raise SystemExit("CANDIDATE_MODEL_STATE_MISSING")
if not isinstance(active,dict) or not isinstance(active.get("model_state_dict"),dict):
    raise SystemExit("ACTIVE_MODEL_STATE_MISSING")

candidate_state=candidate["model_state_dict"]
active_state=active["model_state_dict"]
candidate_keys=set(candidate_state)
active_keys=set(active_state)
if candidate_keys!=active_keys:
    raise SystemExit("CANDIDATE_ACTIVE_STATE_KEY_SET_DIFFERS")

shape_dtype_diffs=[]
bitwise_changed=[]
bitwise_same=[]
for key in sorted(candidate_keys):
    c=candidate_state[key]
    a=active_state[key]
    if not torch.is_tensor(c) or not torch.is_tensor(a):
        raise SystemExit(f"NON_TENSOR_STATE_ENTRY:{key}")
    if tuple(c.shape)!=tuple(a.shape) or c.dtype!=a.dtype:
        shape_dtype_diffs.append(key)
    if torch.equal(c,a):
        bitwise_same.append(key)
    else:
        bitwise_changed.append(key)

if shape_dtype_diffs:
    raise SystemExit("CANDIDATE_ACTIVE_SHAPE_DTYPE_DIFFERS:"+json.dumps(shape_dtype_diffs))

def state_fingerprint(state:dict[str,torch.Tensor])->str:
    h=hashlib.sha256()
    for name in sorted(state):
        t=state[name].detach().cpu().contiguous()
        h.update(name.encode("utf-8")); h.update(b"\0")
        h.update(str(t.dtype).encode("utf-8")); h.update(b"\0")
        h.update(json.dumps(list(t.shape)).encode("utf-8")); h.update(b"\0")
        h.update(t.numpy().tobytes(order="C")); h.update(b"\0")
    return h.hexdigest()

candidate_state_fp=state_fingerprint(candidate_state)
active_state_fp=state_fingerprint(active_state)

def dotted(node:ast.AST)->str:
    if isinstance(node,ast.Name):
        return node.id
    if isinstance(node,ast.Attribute):
        left=dotted(node.value)
        return f"{left}.{node.attr}" if left else node.attr
    return ""

def excerpt(lines:list[str],lineno:int,radius:int=4)->dict[str,Any]:
    start=max(1,lineno-radius)
    end=min(len(lines),lineno+radius)
    return {
        "start_line":start,
        "end_line":end,
        "text":"\n".join(f"{i:05d}: {lines[i-1]}" for i in range(start,end+1)),
    }

runner_text=search_runner.read_text(encoding="utf-8")
runner_lines=runner_text.splitlines()
runner_tree=ast.parse(runner_text,filename=str(search_runner))

provider_assignment_names=set()
provider_uses=[]
hard_type_restrictions=[]
loader_call_sites=[]

for node in ast.walk(runner_tree):
    if isinstance(node,ast.Assign):
        try:
            src=ast.unparse(node.value)
        except Exception:
            src=""
        if "load_production_policy_value_provider" in src:
            for target in node.targets:
                if isinstance(target,ast.Name):
                    provider_assignment_names.add(target.id)
            loader_call_sites.append({
                "lineno":node.lineno,
                "source":src,
                "excerpt":excerpt(runner_lines,node.lineno,5),
            })

if not provider_assignment_names:
    raise SystemExit("SEARCH_RUNNER_PROVIDER_ASSIGNMENT_NOT_RESOLVED")

for node in ast.walk(runner_tree):
    if isinstance(node,ast.Attribute) and isinstance(node.value,ast.Name):
        if node.value.id in provider_assignment_names:
            provider_uses.append({
                "variable":node.value.id,
                "attribute":node.attr,
                "lineno":node.lineno,
                "excerpt":excerpt(runner_lines,node.lineno,3),
            })
    if isinstance(node,ast.Call):
        name=dotted(node.func)
        try:
            src=ast.unparse(node)
        except Exception:
            src=""
        if name in {"isinstance","issubclass","type"} and any(v in src for v in provider_assignment_names):
            hard_type_restrictions.append({
                "call":name,
                "lineno":node.lineno,
                "source":src,
                "excerpt":excerpt(runner_lines,node.lineno,4),
            })

provider_attributes=sorted({row["attribute"] for row in provider_uses})

from foldbindrl.model.active_policy_value_provider import ActivePolicyValueProvider
from foldbindrl.model.bootstrap_value_provider import BootstrapValueProvider
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork

def callable_signature(cls,name):
    obj=getattr(cls,name,None)
    if obj is None:
        return None
    try:
        return str(inspect.signature(obj))
    except Exception:
        return "UNAVAILABLE"

active_surface={
    "module":ActivePolicyValueProvider.__module__,
    "predict_signature":callable_signature(ActivePolicyValueProvider,"predict"),
    "readiness_is_property":isinstance(inspect.getattr_static(ActivePolicyValueProvider,"readiness",None),property),
    "provider_id":getattr(ActivePolicyValueProvider,"provider_id",None),
}
bootstrap_surface={
    "module":BootstrapValueProvider.__module__,
    "predict_signature":callable_signature(BootstrapValueProvider,"predict"),
    "readiness_is_property":isinstance(inspect.getattr_static(BootstrapValueProvider,"readiness",None),property),
    "provider_id":getattr(BootstrapValueProvider,"provider_id",None),
}

probe=PackingAwarePolicyValueNetwork()
try:
    probe.load_state_dict(candidate_state,strict=True)
except RuntimeError as exc:
    raise SystemExit("CANDIDATE_STRICT_MODEL_LOAD_FAILED:"+str(exc))

core_audit={}
for path in (packing_executor,resumable_wave,gpu3_runtime):
    text=path.read_text(encoding="utf-8")
    lines=text.splitlines()
    tree=ast.parse(text,filename=str(path))
    type_checks=[]
    for node in ast.walk(tree):
        if isinstance(node,ast.Call):
            name=dotted(node.func)
            try:
                src=ast.unparse(node)
            except Exception:
                src=""
            if name in {"isinstance","issubclass","type"} and "provider" in src.lower():
                type_checks.append({
                    "lineno":node.lineno,
                    "source":src,
                    "excerpt":excerpt(lines,node.lineno,3),
                })
    core_audit[str(path.relative_to(project))]={
        "hard_provider_type_checks":type_checks,
    }

core_hard_type_checks=[
    {"path":path,**row}
    for path,data in core_audit.items()
    for row in data["hard_provider_type_checks"]
]

interface_compatible=(
    active_surface["predict_signature"] is not None
    and active_surface["readiness_is_property"]
    and not hard_type_restrictions
    and not core_hard_type_checks
)
isolated_loader_call=(len(loader_call_sites)==1 and "provider" in provider_assignment_names)
production_loader_can_remain_unchanged=bool(interface_compatible and isolated_loader_call)

recommended_contract={
    "provider_contract":"validated-search-only-candidate-policy-value-provider-v1",
    "authority_contract":"validated-search-only-candidate-authority-v1",
    "new_module":"src/foldbindrl/model/search_only_candidate_policy_value_provider.py",
    "minimal_runner_update":"scripts/run/run_gpu3_packing_puct_search.py",
    "production_loader_must_remain_byte_identical":production_loader_can_remain_unchanged,
    "authority_directory":"cache/search_only_candidate_authorities",
    "authority_required_fields":[
        "contract",
        "candidate_checkpoint_sha256",
        "candidate_model_state_fingerprint",
        "parent_active_checkpoint_sha256",
        "r7_independent_audit_sha256",
        "r8c0_adapter_contract_audit_sha256",
        "search_only",
        "production_mcts_eligible",
        "production_rl_training_eligible",
        "promotion_eligible",
    ],
    "provider_readiness_required_fields":{
        "learned_policy_ready":True,
        "search_only_candidate":True,
        "search_only_mcts_closure_eligible":True,
        "production_mcts_eligible":False,
        "production_rl_training_eligible":False,
        "promotion_eligible":False,
    },
    "loader_requirements":[
        "candidate .pt filename stem equals candidate content SHA256",
        "candidate contract equals packing-action-geometry-sgd-warmup-candidate-v1",
        "candidate parent checkpoint equals frozen active Gen3 SHA",
        "authority is content-addressed and binds candidate SHA + model-state fingerprint",
        "R7 independent audit PASS and candidate SHA match",
        "strict PackingAwarePolicyValueNetwork.load_state_dict",
        "loaded model-state fingerprint equals authority fingerprint",
        "model moved to requested device and eval mode only",
        "torch.inference_mode for prediction",
        "no optimizer",
        "no parameter mutation",
        "no registry or promotion manifest lookup/write",
    ],
    "runner_gate_requirements":[
        "new candidate-provider path is opt-in only",
        "without opt-in, existing load_production_policy_value_provider path is unchanged",
        "workplan checkpoint_sha256 must equal candidate filename stem",
        "fresh tree only; old Wave2 resume forbidden",
    ],
}

if production_loader_can_remain_unchanged:
    classification=(
        "MINIMAL_DEDICATED_SEARCH_ONLY_CANDIDATE_PROVIDER_BOUNDARY_CONFIRMED_"
        "PRODUCTION_LOADER_CAN_REMAIN_UNCHANGED"
    )
    next_stage=(
        "120F30E_R9F_C3_R8C2_INSTALL_DEDICATED_SEARCH_ONLY_CANDIDATE_"
        "PROVIDER_AND_OPT_IN_RUNNER_GATE"
    )
else:
    classification="DEDICATED_SEARCH_ONLY_PROVIDER_REQUIRES_DEEPER_RUNTIME_COUPLING_REPAIR"
    next_stage="120F30E_R9F_C3_R8C1A_AUDIT_PROVIDER_TYPE_COUPLING_BEFORE_SOURCE_CHANGE"

report={
    "stage":"120F30E_R9F_C3_R8C1",
    "status":"PASS",
    "audit_mode":"READ_ONLY_MINIMAL_PROVIDER_BOUNDARY",
    "classification":classification,
    "candidate":{
        "checkpoint_sha256":candidate_sha,
        "path":str(candidate_path),
        "parent_active_checkpoint_sha256":active_sha,
        "model_state_fingerprint":candidate_state_fp,
        "state_key_count":len(candidate_keys),
        "state_shape_dtype_compatible_with_active":True,
        "bitwise_changed_state_key_count":len(bitwise_changed),
        "bitwise_changed_state_keys":bitwise_changed,
        "bitwise_same_state_key_count":len(bitwise_same),
    },
    "active":{
        "checkpoint_sha256":active_sha,
        "model_state_fingerprint":active_state_fp,
    },
    "search_runner":{
        "path":str(search_runner.relative_to(project)),
        "sha256":expected_search_runner_sha,
        "provider_assignment_names":sorted(provider_assignment_names),
        "provider_loader_call_sites":loader_call_sites,
        "provider_attributes_used":provider_attributes,
        "provider_uses":provider_uses,
        "hard_provider_type_restrictions":hard_type_restrictions,
        "isolated_loader_call":isolated_loader_call,
    },
    "provider_surfaces":{
        "ActivePolicyValueProvider":active_surface,
        "BootstrapValueProvider":bootstrap_surface,
    },
    "search_core_provider_coupling":core_audit,
    "search_core_hard_provider_type_checks":core_hard_type_checks,
    "boundary_decision":{
        "interface_compatible":interface_compatible,
        "isolated_loader_call":isolated_loader_call,
        "production_loader_can_remain_unchanged":production_loader_can_remain_unchanged,
        "active_policy_value_provider_source_must_change":False if production_loader_can_remain_unchanged else None,
        "new_dedicated_provider_module_required":True,
        "search_runner_opt_in_gate_required":True,
        "promoted_checkpoint_contract_reuse_allowed":False,
        "value_warm_start_contract_reuse_allowed":False,
    },
    "recommended_contract":recommended_contract,
    "source_change_plan":{
        "new_files":[
            {
                "path":"src/foldbindrl/model/search_only_candidate_policy_value_provider.py",
                "responsibility":"Strict inference-only loader/provider for independently validated warmup candidates; preserves learned policy/value state without promotion semantics.",
                "call_chain_position":"run_gpu3_packing_puct_search.py -> SearchOnlyCandidatePolicyValueProvider -> PackingAwarePolicyValueNetwork -> fresh PUCT search",
                "persistent_state":"none; read-only candidate + authority inputs",
            },
        ],
        "updated_files":[
            {
                "path":"scripts/run/run_gpu3_packing_puct_search.py",
                "responsibility":"Add an explicit opt-in candidate-authority gate selecting the dedicated provider; default production loader path remains unchanged.",
                "call_chain_position":"search-only GPU3 entrypoint before root tensor inference / PackingPUCTTree construction",
                "persistent_state":"no new persistent state; provider selection changes only under explicit gate",
            },
        ],
        "must_not_change":[
            "src/foldbindrl/model/active_policy_value_provider.py",
            "src/foldbindrl/model/bootstrap_value_provider.py",
            "src/foldbindrl/model/packing_aware_policy_value.py",
            "src/foldbindrl/mcts/packing_puct_executor.py",
            "src/foldbindrl/mcts/resumable_search_wave.py",
            "src/foldbindrl/mcts/gpu3_wave_runtime.py",
            "releases/model_registry/pdl1_generic_v1/CURRENT.json",
        ],
    },
    "fresh_mcts_closure_constraints":{
        "candidate_checkpoint_frozen":True,
        "fresh_tree_only":True,
        "resume_old_wave2_allowed":False,
        "online_sidechain_packing_required":True,
        "maximum_branching":4,
        "maximum_on_demand_proposals":8,
        "on_demand_candidate_limit":8,
        "on_demand_cumulative_probability":0.95,
        "on_demand_proposal_multiplier":2,
        "terminal_evaluation_enabled":False,
        "native_backup_enabled":False,
        "training_enabled":False,
        "promotion_enabled":False,
    },
    "model_status":{
        "parameter_level_candidate_validated":True,
        "search_only_provider_boundary_resolved":production_loader_can_remain_unchanged,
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
    "promotion_started":False,
    "next_stage":next_stage,
}

report_path.write_text(json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",encoding="utf-8")

details=[
    "F30E_R9F_C3_R8C1 MINIMAL DEDICATED SEARCH-ONLY PROVIDER BOUNDARY",
    "="*118,
    "CLASSIFICATION="+classification,
    f"CANDIDATE_STATE_FP={candidate_state_fp}",
    f"ACTIVE_STATE_FP={active_state_fp}",
    f"PROVIDER_ATTRIBUTES_USED={provider_attributes}",
    f"HARD_RUNNER_TYPE_RESTRICTIONS={hard_type_restrictions}",
    f"HARD_CORE_TYPE_RESTRICTIONS={core_hard_type_checks}",
    f"PRODUCTION_LOADER_CAN_REMAIN_UNCHANGED={production_loader_can_remain_unchanged}",
    "",
    "SEARCH RUNNER PROVIDER USE",
    "-"*118,
    json.dumps(report["search_runner"],sort_keys=True,indent=2),
    "",
    "PROVIDER SURFACES",
    "-"*118,
    json.dumps(report["provider_surfaces"],sort_keys=True,indent=2),
    "",
    "RECOMMENDED CONTRACT",
    "-"*118,
    json.dumps(recommended_contract,sort_keys=True,indent=2),
    "",
    "SOURCE CHANGE PLAN",
    "-"*118,
    json.dumps(report["source_change_plan"],sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

for p in source_paths:
    if sha(p)!=source_sha_before[str(p)]:
        raise SystemExit("SOURCE_CHANGED_DURING_AUDIT:"+str(p))

print("CLASSIFICATION="+classification)
print("CANDIDATE_SHA256="+candidate_sha)
print("CANDIDATE_MODEL_STATE_FINGERPRINT="+candidate_state_fp)
print("ACTIVE_MODEL_STATE_FINGERPRINT="+active_state_fp)
print("STATE_KEY_COUNT="+str(len(candidate_keys)))
print("STATE_SHAPE_DTYPE_COMPATIBLE=true")
print("BITWISE_CHANGED_STATE_KEY_COUNT="+str(len(bitwise_changed)))
print("SEARCH_RUNNER_PROVIDER_ASSIGNMENT_NAMES="+json.dumps(sorted(provider_assignment_names)))
print("SEARCH_RUNNER_PROVIDER_ATTRIBUTES_USED="+json.dumps(provider_attributes))
print("SEARCH_RUNNER_HARD_PROVIDER_TYPE_RESTRICTIONS="+json.dumps(hard_type_restrictions,sort_keys=True))
print("SEARCH_CORE_HARD_PROVIDER_TYPE_CHECKS="+json.dumps(core_hard_type_checks,sort_keys=True))
print("PROVIDER_SURFACES="+json.dumps(report["provider_surfaces"],sort_keys=True))
print("BOUNDARY_DECISION="+json.dumps(report["boundary_decision"],sort_keys=True))
print("RECOMMENDED_CONTRACT="+json.dumps(recommended_contract,sort_keys=True))
print("SOURCE_CHANGE_PLAN="+json.dumps(report["source_change_plan"],sort_keys=True))
print("FRESH_MCTS_CLOSURE_CONSTRAINTS="+json.dumps(report["fresh_mcts_closure_constraints"],sort_keys=True))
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
  fail 120 "C3_R8C1_MINIMAL_PROVIDER_BOUNDARY_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding="utf-8"))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R8C1_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "CANDIDATE=$(getf candidate)"
echo "SEARCH_RUNNER=$(getf search_runner)"
echo "PROVIDER_SURFACES=$(getf provider_surfaces)"
echo "BOUNDARY_DECISION=$(getf boundary_decision)"
echo "SOURCE_CHANGE_PLAN=$(getf source_change_plan)"
echo "FRESH_MCTS_CLOSURE_CONSTRAINTS=$(getf fresh_mcts_closure_constraints)"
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
