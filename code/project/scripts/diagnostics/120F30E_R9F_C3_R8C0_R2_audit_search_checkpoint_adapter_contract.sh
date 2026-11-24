#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R8C0_R2
#
# READ-ONLY audit before building any search-checkpoint adapter.
#
# R8B proved:
#   - search-only runner exists and is observable enough;
#   - warmup candidate schema is NOT directly accepted by
#     load_production_policy_value_provider();
#   - production loader accepts only promoted-MCTS or value-warm-start
#     checkpoint contracts.
#
# This audit answers the safety-critical question:
#
#   Can the validated candidate be represented by an EXISTING non-promoted
#   checkpoint contract without falsifying promotion/training metadata and
#   while still exposing the candidate's learned packing-aware POLICY?
#
# It inspects:
#   - exact active_policy_value_provider.py constants/classes/loaders;
#   - active Gen3 checkpoint sidecar and payload schema;
#   - existing value-warm-start checkpoint examples and their sidecars;
#   - exact BootstrapValueProvider policy behavior;
#   - direct CPU loader behavior for active Gen3 and the candidate;
#   - whether a safe existing contract can carry the candidate policy.
#
# It does NOT create an adapter, modify source, write project checkpoints,
# touch CURRENT.json, replay, ledger, Wave2, packing cache, or use GPU/MCTS.
#
# If no existing safe contract exists, the next stage must install a dedicated
# search-only candidate provider/adapter instead of spoofing a promoted model.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/$CANDIDATE_SHA.pt"

ACTIVE_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
ACTIVE_PT="$PROJECT/checkpoints/mcts_policy_value/$ACTIVE_SHA.pt"
ACTIVE_JSON="$PROJECT/checkpoints/mcts_policy_value/$ACTIVE_SHA.json"

PROVIDER_SOURCE="$PROJECT/src/foldbindrl/model/active_policy_value_provider.py"
SEARCH_RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
EXPECTED_SEARCH_RUNNER_SHA="c56bed318ac2597e213ca8cfb6f0c10b4b74434934d8c12a2f573ba143b3a695"

R7_REPORT="$LOG_ROOT/120F30E_R9F_C3_R7_independent_audit_weighted_geometry_sgd_candidate.json"
R8B_REPORT="$LOG_ROOT/120F30E_R9F_C3_R8B_fresh_mcts_candidate_schema_cli_and_closure_observability.json"

REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/$LEDGER_SHA.json"
WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/$WAVE2_SHA.json"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R8C0_R2_search_checkpoint_adapter_contract.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R8C0_R2_search_checkpoint_adapter_contract.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R8C0_R2_search_checkpoint_adapter_contract.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R8C0_R2_STATUS=FAIL"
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
"$PROJECT" "$CANDIDATE" "$CANDIDATE_SHA" \
"$ACTIVE_PT" "$ACTIVE_JSON" "$ACTIVE_SHA" \
"$PROVIDER_SOURCE" "$SEARCH_RUNNER" "$EXPECTED_SEARCH_RUNNER_SHA" \
"$R7_REPORT" "$R8B_REPORT" \
"$REGISTRY" "$EXPECTED_REGISTRY_SHA" \
"$LEDGER" "$LEDGER_SHA" "$WAVE2" "$WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import importlib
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
active_json=Path(sys.argv[5]).resolve()
active_sha=sys.argv[6]
provider_source=Path(sys.argv[7]).resolve()
search_runner=Path(sys.argv[8]).resolve()
expected_search_runner_sha=sys.argv[9]
r7_path=Path(sys.argv[10]).resolve()
r8b_path=Path(sys.argv[11]).resolve()
registry_path=Path(sys.argv[12]).resolve()
registry_sha=sys.argv[13]
ledger_path=Path(sys.argv[14]).resolve()
ledger_sha=sys.argv[15]
wave2_path=Path(sys.argv[16]).resolve()
wave2_sha=sys.argv[17]
report_path=Path(sys.argv[18]).resolve()
details_path=Path(sys.argv[19]).resolve()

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
verify("ACTIVE_PT",active_pt,active_sha)
verify("SEARCH_RUNNER",search_runner,expected_search_runner_sha)
verify("REGISTRY",registry_path,registry_sha)
verify("LEDGER",ledger_path,ledger_sha)
verify("WAVE2",wave2_path,wave2_sha)

for label,path in (
    ("ACTIVE_JSON",active_json),
    ("PROVIDER_SOURCE",provider_source),
    ("R7_REPORT",r7_path),
    ("R8B_REPORT",r8b_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")

r7=json.loads(r7_path.read_text(encoding="utf-8"))
r8b=json.loads(r8b_path.read_text(encoding="utf-8"))
if r7.get("status")!="PASS":
    raise SystemExit("R7_NOT_PASS")
if r8b.get("status")!="PASS":
    raise SystemExit("R8B_NOT_PASS")
if r8b.get("classification") != (
    "SEARCH_ENTRYPOINT_READY_BUT_WARMUP_CANDIDATE_SCHEMA_NOT_DIRECTLY_PROVEN_"
    "REQUIRES_SEARCH_CHECKPOINT_ADAPTER"
):
    raise SystemExit("R8B_CLASSIFICATION_DIFFERS")
if r8b.get("candidate_sha256")!=candidate_sha:
    raise SystemExit("R8B_CANDIDATE_SHA_DIFFERS")

provider_sha_before=sha(provider_source)
active_json_sha_before=sha(active_json)

# ---------------------------------------------------------------------------
# Exact provider source contract.
# ---------------------------------------------------------------------------
text=provider_source.read_text(encoding="utf-8")
lines=text.splitlines()
tree=ast.parse(text,filename=str(provider_source))

def dotted(node:ast.AST)->str:
    if isinstance(node,ast.Name):
        return node.id
    if isinstance(node,ast.Attribute):
        left=dotted(node.value)
        return f"{left}.{node.attr}" if left else node.attr
    return ""

def excerpt(lineno:int,radius:int=5)->dict[str,Any]:
    start=max(1,lineno-radius)
    end=min(len(lines),lineno+radius)
    return {
        "start_line":start,
        "end_line":end,
        "text":"\n".join(
            f"{i:05d}: {lines[i-1]}" for i in range(start,end+1)
        ),
    }

constants={}
classes={}
functions={}
loader_calls=[]

for node in tree.body:
    if isinstance(node,(ast.Assign,ast.AnnAssign)):
        targets=[]
        value=None
        if isinstance(node,ast.Assign):
            targets=node.targets
            value=node.value
        else:
            targets=[node.target]
            value=node.value
        for t in targets:
            if isinstance(t,ast.Name):
                try:
                    val=ast.literal_eval(value)
                except Exception:
                    continue
                if isinstance(val,(str,int,float,bool,type(None))):
                    constants[t.id]=val

    elif isinstance(node,ast.ClassDef):
        methods=[]
        for child in node.body:
            if isinstance(child,(ast.FunctionDef,ast.AsyncFunctionDef)):
                methods.append({
                    "name":child.name,
                    "lineno":child.lineno,
                    "params":[
                        a.arg for a in (
                            list(child.args.posonlyargs)
                            +list(child.args.args)
                            +list(child.args.kwonlyargs)
                        )
                    ],
                    "excerpt":excerpt(child.lineno,8),
                })
        classes[node.name]={
            "lineno":node.lineno,
            "methods":methods,
        }

    elif isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
        functions[node.name]={
            "lineno":node.lineno,
            "params":[
                a.arg for a in (
                    list(node.args.posonlyargs)
                    +list(node.args.args)
                    +list(node.args.kwonlyargs)
                )
            ],
            "excerpt":excerpt(node.lineno,8),
        }

for node in ast.walk(tree):
    if isinstance(node,ast.Call):
        name=dotted(node.func)
        if (
            name=="torch.load"
            or name.endswith(".load_checkpoint")
            or name.endswith(".load_state_dict")
            or "BootstrapValueProvider" in name
            or "ActivePolicyValueProvider" in name
        ):
            try:
                src=ast.unparse(node)
            except Exception:
                src=""
            loader_calls.append({
                "call":name,
                "lineno":node.lineno,
                "source":src,
                "excerpt":excerpt(node.lineno,5),
            })

# The checkpoint contract symbols used by active_policy_value_provider.py may
# be imported from another module rather than assigned locally. Therefore
# top-level AST assignments are not an authoritative way to resolve them.
#
# R8C0 failed here because it inspected only local Assign/AnnAssign nodes.
# R8C0_R1 resolves the exact symbols from the imported runtime module, then
# cross-checks that the source actually references those symbol names.
provider_module=importlib.import_module(
    "foldbindrl.model.active_policy_value_provider"
)

mcts_contract=getattr(
    provider_module,
    "MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT",
    None,
)
warm_contract=getattr(
    provider_module,
    "VALUE_WARM_START_CHECKPOINT_CONTRACT",
    None,
)

if not isinstance(mcts_contract,str) or not mcts_contract:
    raise SystemExit(
        "MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT_RUNTIME_SYMBOL_NOT_RESOLVED"
    )
if not isinstance(warm_contract,str) or not warm_contract:
    raise SystemExit(
        "VALUE_WARM_START_CHECKPOINT_CONTRACT_RUNTIME_SYMBOL_NOT_RESOLVED"
    )

if "MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT" not in text:
    raise SystemExit("MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT_SOURCE_REFERENCE_MISSING")
if "VALUE_WARM_START_CHECKPOINT_CONTRACT" not in text:
    raise SystemExit("VALUE_WARM_START_CHECKPOINT_CONTRACT_SOURCE_REFERENCE_MISSING")

runtime_contract_resolution={
    "mcts_symbol_name":"MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT",
    "mcts_contract":mcts_contract,
    "warm_symbol_name":"VALUE_WARM_START_CHECKPOINT_CONTRACT",
    "warm_contract":warm_contract,
    "resolution_method":"imported_runtime_module_globals",
    "provider_module_file":str(
        Path(provider_module.__file__).resolve()
    ),
}

if Path(provider_module.__file__).resolve()!=provider_source:
    raise SystemExit(
        "PROVIDER_RUNTIME_MODULE_FILE_DIFFERS:"
        +str(Path(provider_module.__file__).resolve())
    )

# ---------------------------------------------------------------------------
# Payload/sidecar schemas.
# ---------------------------------------------------------------------------
candidate=torch.load(candidate_path,map_location="cpu",weights_only=False)
active_payload=torch.load(active_pt,map_location="cpu",weights_only=False)
active_sidecar=json.loads(active_json.read_text(encoding="utf-8"))

candidate_schema={
    "top_level_keys":sorted(candidate.keys()) if isinstance(candidate,dict) else None,
    "contract":candidate.get("contract") if isinstance(candidate,dict) else None,
    "has_metadata":isinstance(candidate,dict) and isinstance(candidate.get("metadata"),dict),
    "has_model_state_dict":isinstance(candidate,dict) and isinstance(candidate.get("model_state_dict"),dict),
    "parent_checkpoint_sha256":candidate.get("parent_checkpoint_sha256") if isinstance(candidate,dict) else None,
}
active_schema={
    "payload_top_level_keys":sorted(active_payload.keys()) if isinstance(active_payload,dict) else None,
    "payload_metadata":active_payload.get("metadata") if isinstance(active_payload,dict) else None,
    "sidecar":active_sidecar,
    "sidecar_sha256":sha(active_json),
}

if active_sidecar.get("checkpoint_sha256")!=active_sha:
    raise SystemExit("ACTIVE_SIDECAR_CHECKPOINT_SHA_DIFFERS")
if active_sidecar.get("contract")!=mcts_contract:
    raise SystemExit("ACTIVE_SIDECAR_CONTRACT_DIFFERS")
if candidate_schema["parent_checkpoint_sha256"]!=active_sha:
    raise SystemExit("CANDIDATE_PARENT_DIFFERS")

# ---------------------------------------------------------------------------
# Search for actual warm-start checkpoint examples.
# ---------------------------------------------------------------------------
warm_examples=[]
for sidecar in (project/"checkpoints").rglob("*.json"):
    try:
        obj=json.loads(sidecar.read_text(encoding="utf-8"))
    except Exception:
        continue
    if not isinstance(obj,dict) or obj.get("contract")!=warm_contract:
        continue
    pt=sidecar.with_suffix(".pt")
    row={
        "sidecar_path":str(sidecar.relative_to(project)),
        "sidecar_sha256":sha(sidecar),
        "sidecar":obj,
        "checkpoint_exists":pt.is_file(),
        "checkpoint_path":str(pt.relative_to(project)) if pt.is_file() else None,
    }
    if pt.is_file():
        row["checkpoint_sha256"]=sha(pt)
        try:
            payload=torch.load(pt,map_location="cpu",weights_only=False)
            row["payload_top_level_keys"]=(
                sorted(payload.keys()) if isinstance(payload,dict) else None
            )
            row["payload_metadata"]=(
                payload.get("metadata") if isinstance(payload,dict) else None
            )
        except Exception as exc:
            row["payload_load_error"]=f"{type(exc).__name__}:{exc}"
    warm_examples.append(row)

# ---------------------------------------------------------------------------
# Exact runtime loader behavior on CPU.
# ---------------------------------------------------------------------------
load_provider=getattr(
    provider_module,
    "load_production_policy_value_provider",
)

def try_load(path:Path)->dict[str,Any]:
    try:
        provider=load_provider(path,device="cpu")
        readiness=getattr(provider,"readiness",None)
        if callable(readiness):
            try:
                readiness=readiness()
            except Exception as exc:
                readiness=f"CALL_ERROR:{type(exc).__name__}:{exc}"
        return {
            "success":True,
            "provider_class":type(provider).__name__,
            "readiness":readiness,
        }
    except Exception as exc:
        return {
            "success":False,
            "error_type":type(exc).__name__,
            "error":str(exc),
        }

active_load=try_load(active_pt)
candidate_load=try_load(candidate_path)

if active_load.get("success") is not True:
    raise SystemExit(
        "ACTIVE_PROVIDER_CPU_LOAD_FAILED:"
        +json.dumps(active_load,sort_keys=True)
    )
if candidate_load.get("success") is not False:
    raise SystemExit("CANDIDATE_UNEXPECTEDLY_DIRECT_LOADABLE_R8B_STALE")

# ---------------------------------------------------------------------------
# Is the existing warm-start provider semantically sufficient for candidate
# POLICY search? We inspect exact class source/methods conservatively.
# ---------------------------------------------------------------------------
# BootstrapValueProvider may be imported into active_policy_value_provider.py
# rather than defined in that file. R8C0_R1 incorrectly required a local AST
# ClassDef. Resolve both provider classes from the actual imported runtime
# module, then inspect each class at its defining source file.
bootstrap_cls=getattr(provider_module,"BootstrapValueProvider",None)
active_cls=getattr(provider_module,"ActivePolicyValueProvider",None)

if not inspect.isclass(bootstrap_cls):
    raise SystemExit("BOOTSTRAP_VALUE_PROVIDER_RUNTIME_CLASS_MISSING")
if not inspect.isclass(active_cls):
    raise SystemExit("ACTIVE_POLICY_VALUE_PROVIDER_RUNTIME_CLASS_MISSING")

def runtime_class_info(cls):
    cls_file=Path(inspect.getsourcefile(cls) or "").resolve()
    try:
        cls_source=inspect.getsource(cls)
    except (OSError,TypeError) as exc:
        raise SystemExit(
            f"RUNTIME_CLASS_SOURCE_UNAVAILABLE:{cls.__name__}:"
            f"{type(exc).__name__}:{exc}"
        )
    methods=[
        name for name,value in inspect.getmembers(cls)
        if callable(value) and not name.startswith("__")
    ]
    return {
        "name":cls.__name__,
        "module":cls.__module__,
        "source_file":str(cls_file),
        "source_file_sha256":sha(cls_file) if cls_file.is_file() else None,
        "method_names":sorted(set(methods)),
        "source":cls_source,
    }

bootstrap_runtime=runtime_class_info(bootstrap_cls)
active_runtime=runtime_class_info(active_cls)

bootstrap_method_names=set(bootstrap_runtime["method_names"])
active_method_names=set(active_runtime["method_names"])

bootstrap_source=bootstrap_runtime["source"]
bootstrap_lower=bootstrap_source.lower()

bootstrap_policy_signals={
    "contains_policy_word":"policy" in bootstrap_lower,
    "contains_uniform_word":"uniform" in bootstrap_lower,
    "contains_softmax_word":"softmax" in bootstrap_lower,
    "contains_packing_policy_delta":"packing_policy_delta" in bootstrap_lower,
    "contains_raw_packing_policy_delta":"raw_packing_policy_delta" in bootstrap_lower,
    "contains_packing_aware_network":"packingawarepolicyvaluenetwork" in bootstrap_lower,
}

# A safe existing adapter contract must:
#   - not claim promoted-mcts contract;
#   - preserve candidate learned policy;
#   - be accepted by search loader.
#
# We never infer "preserve learned policy" just because the word policy exists.
# Existing warm-start is considered sufficient only if source explicitly loads
# PackingAwarePolicyValueNetwork/model_state_dict and exposes packing policy
# deltas. Otherwise a dedicated search-only candidate provider is required.
warm_start_preserves_candidate_policy=all([
    bootstrap_policy_signals["contains_policy_word"],
    bootstrap_policy_signals["contains_packing_aware_network"],
    (
        bootstrap_policy_signals["contains_packing_policy_delta"]
        or bootstrap_policy_signals["contains_raw_packing_policy_delta"]
    ),
])

existing_safe_contract_found=bool(
    warm_start_preserves_candidate_policy
    and warm_examples
)

# Promoted contract cannot be repurposed merely to satisfy loader schema.
promoted_contract_spoof_forbidden=True

if existing_safe_contract_found:
    classification=(
        "EXISTING_NONPROMOTED_WARM_START_CONTRACT_CAN_PRESERVE_"
        "CANDIDATE_PACKING_POLICY_ADAPTER_MAY_BE_BUILT"
    )
    next_stage=(
        "120F30E_R9F_C3_R8C1_BUILD_CONTENT_ADDRESSED_WARM_START_"
        "SEARCH_ADAPTER_FOR_VALIDATED_CANDIDATE"
    )
else:
    classification=(
        "NO_EXISTING_NONPROMOTED_CHECKPOINT_CONTRACT_PROVEN_TO_PRESERVE_"
        "CANDIDATE_PACKING_POLICY_REQUIRES_DEDICATED_SEARCH_ONLY_PROVIDER_ADAPTER"
    )
    next_stage=(
        "120F30E_R9F_C3_R8C1_AUDIT_MINIMAL_DEDICATED_SEARCH_ONLY_"
        "CANDIDATE_PROVIDER_ADAPTER_BOUNDARY"
    )

report={
    "stage":"120F30E_R9F_C3_R8C0_R2",
    "status":"PASS",
    "audit_mode":"READ_ONLY_SEARCH_CHECKPOINT_ADAPTER_CONTRACT",
    "classification":classification,
    "candidate_sha256":candidate_sha,
    "candidate_path":str(candidate_path),
    "candidate_schema":candidate_schema,
    "active_gen3":{
        "checkpoint_sha256":active_sha,
        "checkpoint_path":str(active_pt),
        "sidecar_path":str(active_json),
        "schema":active_schema,
        "cpu_loader_result":active_load,
    },
    "production_provider_source":{
        "path":str(provider_source.relative_to(project)),
        "sha256":provider_sha_before,
        "runtime_contract_resolution":runtime_contract_resolution,
        "ast_local_constants":constants,
        "constants":{
            "MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT":mcts_contract,
            "VALUE_WARM_START_CHECKPOINT_CONTRACT":warm_contract,
        },
        "classes":classes,
        "functions":functions,
        "loader_calls":loader_calls,
    },
    "candidate_direct_cpu_loader_result":candidate_load,
    "warm_start_examples":warm_examples,
    "bootstrap_value_provider":{
        "runtime_class":bootstrap_runtime,
        "method_names":sorted(bootstrap_method_names),
        "policy_signals":bootstrap_policy_signals,
        "preserves_candidate_packing_policy_proven":
            warm_start_preserves_candidate_policy,
    },
    "active_policy_value_provider":{
        "runtime_class":active_runtime,
        "method_names":sorted(active_method_names),
    },
    "adapter_safety":{
        "promoted_contract_spoof_forbidden":True,
        "existing_safe_nonpromoted_contract_found":
            existing_safe_contract_found,
        "candidate_may_be_relabelled_as_promoted_checkpoint":False,
        "candidate_model_state_may_be_retrained_or_changed_by_adapter":False,
        "CURRENT_registry_may_be_changed_by_adapter":False,
        "adapter_must_be_search_only":True,
        "adapter_must_be_content_addressed":True,
        "adapter_must_preserve_candidate_model_state_exactly":True,
    },
    "model_status":{
        "parameter_level_candidate_validated":True,
        "fresh_mcts_behavioral_closure_complete":False,
        "model_problem_closed":False,
        "multi_round_native_backup_allowed_yet":False,
    },
    "source_modified":False,
    "runner_modified":False,
    "checkpoint_modified":False,
    "project_adapter_created":False,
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

report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R8C0_R2 SEARCH CHECKPOINT ADAPTER CONTRACT AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"CANDIDATE={candidate_sha}",
    f"MCTS_CONTRACT={mcts_contract}",
    f"WARM_START_CONTRACT={warm_contract}",
    f"ACTIVE_CPU_LOAD={active_load}",
    f"CANDIDATE_DIRECT_CPU_LOAD={candidate_load}",
    f"WARM_START_EXAMPLE_COUNT={len(warm_examples)}",
    f"WARM_START_PRESERVES_CANDIDATE_PACKING_POLICY_PROVEN={warm_start_preserves_candidate_policy}",
    "",
    "ACTIVE SIDECAR / PAYLOAD",
    "-"*118,
    json.dumps(active_schema,sort_keys=True,indent=2),
    "",
    "WARM START EXAMPLES",
    "-"*118,
    json.dumps(warm_examples,sort_keys=True,indent=2),
    "",
    "BOOTSTRAP VALUE PROVIDER",
    "-"*118,
    json.dumps(report["bootstrap_value_provider"],sort_keys=True,indent=2),
    "",
    "LOADER CALLS",
    "-"*118,
    json.dumps(loader_calls,sort_keys=True,indent=2),
]
details_path.write_text(
    "\n".join(details)+"\n",
    encoding="utf-8",
)

# Frozen-source recheck.
if sha(provider_source)!=provider_sha_before:
    raise SystemExit("PROVIDER_SOURCE_CHANGED_DURING_AUDIT")
if sha(active_json)!=active_json_sha_before:
    raise SystemExit("ACTIVE_SIDECAR_CHANGED_DURING_AUDIT")

print("CLASSIFICATION="+classification)
print("CANDIDATE_SHA256="+candidate_sha)
print("PROVIDER_SOURCE_SHA256="+provider_sha_before)
print("CONTRACT_RESOLUTION_METHOD=imported_runtime_module_globals")
print("AST_LOCAL_CONSTANT_NAMES="+json.dumps(sorted(constants)))
print("RUNTIME_CONTRACT_RESOLUTION="+json.dumps(runtime_contract_resolution,sort_keys=True))
print("MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT="+mcts_contract)
print("VALUE_WARM_START_CHECKPOINT_CONTRACT="+warm_contract)
print("ACTIVE_GEN3_CPU_LOADER_RESULT="+json.dumps(active_load,sort_keys=True))
print("CANDIDATE_DIRECT_CPU_LOADER_RESULT="+json.dumps(candidate_load,sort_keys=True))
print("ACTIVE_SIDECAR="+json.dumps(active_sidecar,sort_keys=True))
print("WARM_START_EXAMPLE_COUNT="+str(len(warm_examples)))
print("WARM_START_EXAMPLES="+json.dumps(warm_examples,sort_keys=True))
print("BOOTSTRAP_VALUE_PROVIDER_RUNTIME_MODULE="+bootstrap_runtime["module"])
print("BOOTSTRAP_VALUE_PROVIDER_SOURCE_FILE="+bootstrap_runtime["source_file"])
print("BOOTSTRAP_VALUE_PROVIDER_SOURCE_SHA256="+str(bootstrap_runtime["source_file_sha256"]))
print("ACTIVE_POLICY_VALUE_PROVIDER_RUNTIME_MODULE="+active_runtime["module"])
print("ACTIVE_POLICY_VALUE_PROVIDER_SOURCE_FILE="+active_runtime["source_file"])
print("BOOTSTRAP_VALUE_PROVIDER="+json.dumps(report["bootstrap_value_provider"],sort_keys=True))
print("ADAPTER_SAFETY="+json.dumps(report["adapter_safety"],sort_keys=True))
print("MODEL_PROBLEM_CLOSED=false")
print("MULTI_ROUND_NATIVE_BACKUP_ALLOWED_YET=false")
print("SOURCE_MODIFIED=false")
print("RUNNER_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("PROJECT_ADAPTER_CREATED=false")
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
  fail 120 "C3_R8C0_R2_SEARCH_CHECKPOINT_ADAPTER_CONTRACT_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding="utf-8"))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R8C0_R2_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "CANDIDATE_SHA256=$(getf candidate_sha256)"
echo "ACTIVE_GEN3=$(getf active_gen3)"
echo "CANDIDATE_DIRECT_CPU_LOADER_RESULT=$(getf candidate_direct_cpu_loader_result)"
echo "WARM_START_EXAMPLES=$(getf warm_start_examples)"
echo "BOOTSTRAP_VALUE_PROVIDER=$(getf bootstrap_value_provider)"
echo "ADAPTER_SAFETY=$(getf adapter_safety)"
echo "MODEL_STATUS=$(getf model_status)"
echo 'SOURCE_MODIFIED=false'
echo 'RUNNER_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'PROJECT_ADAPTER_CREATED=false'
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
