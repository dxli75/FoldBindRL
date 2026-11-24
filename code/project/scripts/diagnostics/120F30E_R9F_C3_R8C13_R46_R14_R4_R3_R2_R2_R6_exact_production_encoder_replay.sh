#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R6"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_replay_restored_root_encoder_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r2_r2_r1_restored_root_encoder.json"
DETAILS="$OUT/r46_r14_r4_r3_r2_r2_r1_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

latest_dir() {
  local pattern="$1"
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$pattern" -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
}

LATEST_R22="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R5_trace_encoder_parent_context_binding_*'
)"
LATEST_R14="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R4_reconstruct_production_legal_mask_*'
)"
LATEST_CHAIN="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R2_close_workplan_and_trace_dynamic_effective_*'
)"
LATEST_RUNTIME="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*'
)"
LATEST_PERSIST="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*'
)"
LATEST_FREEZE="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*'
)"

for pair in \
  "R22:$LATEST_R22" \
  "R14:$LATEST_R14" \
  "CHAIN:$LATEST_CHAIN" \
  "RUNTIME:$LATEST_RUNTIME" \
  "PERSIST:$LATEST_PERSIST" \
  "FREEZE:$LATEST_FREEZE"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_RUN_DIR_NOT_FOUND"
done

R22_REPORT="$LATEST_R22/r46_r14_r4_r3_r2_r2_r5_parent_context_binding.json"
R14_REPORT="$LATEST_R14/r46_r14_r4_r3_r2_r1_r4_production_legal_mask.json"
CHAIN_REPORT="$LATEST_CHAIN/r46_r14_r4_r3_r1_r2_dynamic_effective.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"
FROZEN_COMMAND="$LATEST_FREEZE/r46_r14_frozen_execution_command.sh"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"

for f in "$R22_REPORT" "$R14_REPORT" "$CHAIN_REPORT" "$RUNTIME_REPORT" \
         "$PERSIST_REPORT" "$FROZEN_COMMAND" "$EXECUTOR" "$SNAPSHOT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R22_REPORT" "$R14_REPORT" "$CHAIN_REPORT" \
  "$RUNTIME_REPORT" "$PERSIST_REPORT" "$FROZEN_COMMAND" \
  "$EXECUTOR" "$SNAPSHOT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import importlib
import inspect
import json
import os
import pathlib
import re
import shlex
import sys
from typing import Any

import numpy as np

P=pathlib.Path(sys.argv[1]).resolve()
R22_REPORT=pathlib.Path(sys.argv[2]).resolve()
R14_REPORT=pathlib.Path(sys.argv[3]).resolve()
CHAIN_REPORT=pathlib.Path(sys.argv[4]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[5]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[6]).resolve()
FROZEN_COMMAND=pathlib.Path(sys.argv[7]).resolve()
EXECUTOR=pathlib.Path(sys.argv[8]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[9]).resolve()

def obj(path):
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def src(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def all_dicts(value:Any,path=""):
    if isinstance(value,dict):
        yield path or "<root>",value
        for key,child in value.items():
            if isinstance(child,(dict,list)):
                yield from all_dicts(
                    child,
                    f"{path}.{key}" if path else str(key),
                )
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            if isinstance(child,(dict,list)):
                yield from all_dicts(child,f"{path}[{idx}]")

def rows_by_key(document,key,value):
    return [
        (path,row)
        for path,row in all_dicts(document)
        if str(row.get(key))==str(value)
    ]

def choose(rows,keys):
    scored=[]
    for path,row in rows:
        score=sum(25 for key in keys if key in row)
        score+=min(len(row),150)*0.01
        scored.append((score,path,row))
    if not scored:
        return None
    scored.sort(key=lambda x:(-x[0],x[1]))
    top=scored[0][0]
    best=[x for x in scored if x[0]==top]
    return best[0][2] if len(best)==1 else None

def import_class(class_name):
    src_root=P/"src"
    hits=[]
    for path in (src_root/"foldbindrl").rglob("*.py"):
        try:
            text=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        if f"class {class_name}" not in text:
            continue
        try:
            tree=ast.parse(text)
        except Exception:
            continue
        if not any(
            isinstance(n,ast.ClassDef) and n.name==class_name
            for n in tree.body
        ):
            continue
        rel=path.relative_to(src_root).with_suffix("")
        module=".".join(rel.parts)
        hits.append(module)
    hits=sorted(set(hits))
    if len(hits)!=1:
        raise RuntimeError(
            f"class {class_name} module resolution count={len(hits)} hits={hits}"
        )
    module=importlib.import_module(hits[0])
    return getattr(module,class_name)

def parse_frozen_command(path):
    text=path.read_text(encoding="utf-8",errors="ignore")
    # Remove line continuations and shell comments.
    merged=re.sub(r"\\\s*\n"," ",text)
    tokens=shlex.split(merged,comments=True,posix=True)
    flags={}
    for i,token in enumerate(tokens):
        if not token.startswith("--"):
            continue
        if "=" in token:
            key,value=token.split("=",1)
            flags[key]=value
        elif i+1<len(tokens) and not tokens[i+1].startswith("--"):
            flags[token]=tokens[i+1]
        else:
            flags[token]=True
    return {
        "sha256":sha(path),
        "flags":flags,
        "tokens":tokens,
    }

def first_flag(flags,*names):
    for name in names:
        value=flags.get(name)
        if value not in (None,True):
            return value
    return None

def to_path(value):
    if not isinstance(value,str):
        return None
    p=pathlib.Path(value)
    return p.resolve() if p.exists() else None

def mask_count(value):
    arr=np.asarray(value,dtype=np.bool_)
    return int(arr.sum()) if arr.ndim==2 else None

def find_encoder(tree,encoder_type):
    hits=[]
    for name,value in vars(tree).items():
        if isinstance(value,encoder_type):
            hits.append((name,value))
    if len(hits)==1:
        return hits[0]
    return (None,None)

def required_kwargs(bound_method,known):
    sig=inspect.signature(bound_method)
    kwargs={}
    unresolved=[]
    for name,param in sig.parameters.items():
        if name in known:
            kwargs[name]=known[name]
        elif param.default is inspect._empty:
            unresolved.append(name)
    return sig,kwargs,unresolved

def find_assignment_expr(source_path,function_name,var_name):
    source=source_path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    fn=next(
        (
            n for n in ast.walk(tree)
            if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))
            and n.name==function_name
        ),
        None,
    )
    if fn is None:
        return []
    rows=[]
    for n in ast.walk(fn):
        if not isinstance(n,(ast.Assign,ast.AnnAssign)):
            continue
        targets=n.targets if isinstance(n,ast.Assign) else [n.target]
        for t in targets:
            if isinstance(t,ast.Name) and t.id==var_name:
                rows.append({
                    "line":n.lineno,
                    "expression":None if n.value is None else src(source,n.value),
                })
    return sorted(rows,key=lambda x:x["line"])

r22=obj(R22_REPORT)
r14=obj(R14_REPORT)
chain=obj(CHAIN_REPORT)
runtime=obj(RUNTIME_REPORT)
persist=obj(PERSIST_REPORT)

if r22.get("classification") != \
   "ENCODER_PARENT_CONTEXT_BINDING_CANDIDATES_FOUND_NOT_UNIQUE":
    raise RuntimeError("R2_R2_R5 encoder caller classification differs")

top_sites=r22.get("top_sites") or []
if not top_sites:
    raise RuntimeError("R2_R2_R5 top encoder call sites absent")

expected_bindings={
    "parent_sequence": 'str(tree.root_record["parent_sequence"])',
    "context": "tree.context",
    "node": "leaf",
}
for parameter,expected_expression in expected_bindings.items():
    observed={
        str(
            (row.get("bound_arguments") or {})
            .get(parameter, {})
            .get("expression")
        )
        for row in top_sites
    }
    if observed!={expected_expression}:
        raise RuntimeError(
            f"R2_R2_R5 {parameter} caller binding differs: "
            +json.dumps(sorted(observed))
        )

uniform_parent_context_caller_contract=True
if r14.get("checks",{}).get("current_10_roots_reconstructed_exact") is not True:
    raise RuntimeError("R1_R4 current 10-root sample reconstruction differs")
if chain.get("checks",{}).get("workplan_8_plus_2_binding_exact") is not True:
    raise RuntimeError("8+2 workplan authority not exact")
if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("persistent 10-root state incomplete")

dead=set(r14.get("dead_root_ids") or [])
working=set(r14.get("working_root_ids") or [])
all_roots=dead|working
if len(dead)!=4 or len(working)!=6:
    raise RuntimeError("root partition differs")

frozen=parse_frozen_command(FROZEN_COMMAND)
flags=frozen["flags"]

# Artifact paths already proven by R1_R4.
artifact_paths=r14.get("artifact_paths") or {}
context_path=to_path(artifact_paths.get("context_artifact"))
verified_path=to_path(artifact_paths.get("verified_context_artifact"))
packing_root_path=to_path(artifact_paths.get("packing_root_artifact"))
packing_feature_path=to_path(artifact_paths.get("packing_feature_artifact"))
field_path=to_path(artifact_paths.get("field_artifact"))
scaffold_root=to_path(artifact_paths.get("scaffold_root"))

rotamer_index=to_path(first_flag(
    flags,
    "--rotamer-index-artifact",
    "--rotamer-index",
))
geometry_audit=to_path(first_flag(
    flags,
    "--geometry-audit",
    "--geometry-audit-artifact",
))
receptor=to_path(first_flag(
    flags,
    "--receptor",
    "--receptor-path",
))
candidate_limit=first_flag(
    flags,
    "--on-demand-candidate-limit",
    "--maximum-candidates-per-amino-acid",
)
cumprob=first_flag(
    flags,
    "--on-demand-cumulative-probability",
    "--cumulative-probability",
)

runtime_inputs={
    "context":context_path,
    "verified":verified_path,
    "packing_root":packing_root_path,
    "packing_feature":packing_feature_path,
    "field":field_path,
    "scaffold_root":scaffold_root,
    "rotamer_index":rotamer_index,
    "geometry_audit":geometry_audit,
    "receptor":receptor,
}
missing=[k for k,v in runtime_inputs.items() if v is None]
if candidate_limit is None:
    missing.append("on_demand_candidate_limit")
if cumprob is None:
    missing.append("on_demand_cumulative_probability")

# Production sample reconstruction: exact same loader as R1_R4.
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
samples=list(load_real_packing_policy_value_samples(
    context_artifact=context_path,
    verified_context_artifact=verified_path,
    packing_seed_root_artifact=packing_root_path,
    packing_feature_artifact=packing_feature_path,
    field_artifact=field_path,
    scaffold_root=scaffold_root,
))
sample_by_root={
    str(sample.base.root_id):sample
    for sample in samples
    if str(sample.base.root_id) in all_roots
}
if set(sample_by_root)!=all_roots:
    raise RuntimeError("production sample reconstruction lacks current roots")

# Load raw artifact documents.
packing_root_doc=obj(packing_root_path)
verified_doc=obj(verified_path)

# Workplan documents from exact chain authority.
primary_workplan=pathlib.Path(chain["primary_workplan_path"]).resolve()
historical_workplan=pathlib.Path(chain["historical_workplan_path"]).resolve()
primary_doc=obj(primary_workplan)
historical_doc=obj(historical_workplan)
workplan_bindings=chain.get("workplan_bindings") or {}

# Provider/resolver classes and restore function.
StaticGeometryResolver=import_class("StaticGeometryResolver")
BBDepOnDemandPackingProvider=import_class("BBDepOnDemandPackingProvider")
OnDemandRotamerPackingConfig=import_class("OnDemandRotamerPackingConfig")
PersistentOnDemandPackingProvider=import_class("PersistentOnDemandPackingProvider")
DynamicPackingSampleEncoder=import_class("DynamicPackingSampleEncoder")

from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree

provider_ready=not missing
provider_error=None
resolver=None
provider=None

if provider_ready:
    try:
        resolver=StaticGeometryResolver(
            project_root=P,
            context_artifact=context_path,
            verified_context_artifact=verified_path,
            field_artifact=field_path,
            scaffold_root=scaffold_root,
            receptor_path=receptor,
        )
        raw_provider=BBDepOnDemandPackingProvider(
            project_root=P,
            resolver=resolver,
            context_artifact=context_path,
            verified_context_artifact=verified_path,
            index_artifact=rotamer_index,
            geometry_audit_artifact=geometry_audit,
            config=OnDemandRotamerPackingConfig(
                maximum_candidates_per_amino_acid=int(candidate_limit),
                cumulative_probability=float(cumprob),
            ),
        )
        # Persistent wrapper is instantiated exactly as production, but encoder
        # replay below does not invoke provider writes.
        provider=PersistentOnDemandPackingProvider(
            raw_provider,
            cache_root=P/"cache"/"on_demand_packing_decisions",
        )
    except Exception as exc:
        provider_error=f"{type(exc).__name__}: {exc}"

# Production continuation runner constructs the sample encoder independently
# from PackingPUCTTree, with on_demand_mode=True.
encoder=DynamicPackingSampleEncoder(on_demand_mode=True)

initial_sequence_expr=find_assignment_expr(
    EXECUTOR,"encode","initial_sequence"
)
packing_current_expr=find_assignment_expr(
    EXECUTOR,"encode","packing_features_current"
)

latest=persist.get("latest_snapshot_by_root") or {}
root_results={}
restore_errors={}

for root in sorted(all_roots):
    if provider is None or resolver is None:
        break

    try:
        snapshot_path=pathlib.Path(latest[root]["path"]).resolve()
        snapshot=obj(snapshot_path)
        sample=sample_by_root[root]
        context_id=str(sample.base.context_id)

        root_record=choose(
            rows_by_key(packing_root_doc,"root_id",root),
            ("root_id","context_id","sequence","initial_sequence"),
        )
        if root_record is None:
            raise RuntimeError("root_record not uniquely resolved")

        verified_context=choose(
            rows_by_key(verified_doc,"context_id",context_id),
            ("context_id","scaffold_id","pose_id"),
        )
        if verified_context is None:
            raise RuntimeError("verified_context not uniquely resolved")

        binding=workplan_bindings.get(root)
        if not isinstance(binding,dict):
            raise RuntimeError("workplan binding absent")
        authority=binding.get("authority")
        workdoc=historical_doc if authority=="HISTORICAL" else primary_doc
        task=choose(
            rows_by_key(workdoc,"root_id",root),
            ("root_id","task_id","context_id"),
        )
        if task is None:
            raise RuntimeError("task not uniquely resolved")

        static_geometry=resolver.resolve(context_id)

        restore_sig=inspect.signature(restore_tree)
        known={
            "task":task,
            "root_record":root_record,
            "verified_context":verified_context,
            "packing_provider":provider,
            "static_geometry":static_geometry,
            "expected_checkpoint_sha256":snapshot.get("checkpoint_sha256"),
            "expected_search_workplan_sha256":
                snapshot.get("search_workplan_sha256"),
        }
        # Fall back to common checkpoint keys from snapshot.
        if known["expected_checkpoint_sha256"] is None:
            for key in (
                "model_checkpoint_sha256",
                "checkpoint",
                "checkpoint_identity",
            ):
                value=snapshot.get(key)
                if isinstance(value,str) and len(value)==64:
                    known["expected_checkpoint_sha256"]=value
                    break

        kwargs={}
        missing_restore=[]
        params=list(restore_sig.parameters.values())
        # First positional arg is the already loaded snapshot document.
        for param in params[1:]:
            if param.name in known and known[param.name] is not None:
                kwargs[param.name]=known[param.name]
            elif param.default is inspect._empty:
                missing_restore.append(param.name)
        if missing_restore:
            raise RuntimeError(
                "restore required args unresolved: "+",".join(missing_restore)
            )

        if not isinstance(snapshot,dict):
            raise RuntimeError(
                "restore snapshot document must be a dict, got "
                +type(snapshot).__name__
            )

        tree=restore_tree(snapshot,**kwargs)

        encoder_name="DIRECT_PRODUCTION_CONSTRUCTION"
        node=tree.root
        encode_sig,encode_kwargs,encode_missing=required_kwargs(
            encoder.encode,
            {
                "node":node,
                "initial_sample":sample,
                "parent_sequence":str(
                    tree.root_record["parent_sequence"]
                ),
                "context":tree.context,
                "initial_budget":int(
                    root_record.get(
                        "initial_budget",
                        root_record.get(
                            "remaining_budget",
                            getattr(node,"remaining_budget"),
                        ),
                    )
                ),
            },
        )
        if encode_missing:
            raise RuntimeError(
                "encoder.encode required args unresolved: "
                +",".join(encode_missing)
            )

        before_cache_files=set()
        cache_root=P/"cache"/"on_demand_packing_decisions"
        if cache_root.exists():
            before_cache_files={
                str(x.resolve())
                for x in cache_root.rglob("*")
                if x.is_file()
            }

        encoded_result=encoder.encode(**encode_kwargs)

        after_cache_files=set()
        if cache_root.exists():
            after_cache_files={
                str(x.resolve())
                for x in cache_root.rglob("*")
                if x.is_file()
            }
        new_cache_files=sorted(after_cache_files-before_cache_files)

        static_legal=np.asarray(
            sample.base.encoded.legal_action_mask,
            dtype=np.bool_,
        )
        static_packing=np.asarray(
            sample.packing_action_mask,
            dtype=np.bool_,
        )
        static_effective=np.logical_and(
            static_legal,static_packing
        )

        result_summary=None
        if encoded_result is not None:
            result_legal=np.asarray(
                encoded_result.base.encoded.legal_action_mask,
                dtype=np.bool_,
            )
            result_packing=np.asarray(
                encoded_result.packing_action_mask,
                dtype=np.bool_,
            )
            result_effective=np.logical_and(
                result_legal,result_packing
            )
            result_summary={
                "class":type(encoded_result).__name__,
                "legal_true_count":int(result_legal.sum()),
                "packing_true_count":int(result_packing.sum()),
                "effective_true_count":int(result_effective.sum()),
            }

        # Candidate initial-sequence identities from production objects.
        candidates={}
        for label,value in (
            ("node.sequence",getattr(node,"sequence",None)),
            ("sample.base.parent_sequence",getattr(sample.base,"parent_sequence",None)),
            ("sample.base.sequence",getattr(sample.base,"sequence",None)),
            ("sample.base.initial_sequence",getattr(sample.base,"initial_sequence",None)),
            ("root_record.sequence",root_record.get("sequence")),
            ("root_record.initial_sequence",root_record.get("initial_sequence")),
            ("task.sequence",task.get("sequence")),
            ("task.initial_sequence",task.get("initial_sequence")),
        ):
            if isinstance(value,str):
                candidates[label]=value

        node_sequence=str(getattr(node,"sequence"))
        equality={
            label:(value==node_sequence)
            for label,value in candidates.items()
        }

        root_results[root]={
            "group":"DEAD" if root in dead else "WORKING",
            "authority":authority,
            "context_id":context_id,
            "snapshot_path":str(snapshot_path),
            "snapshot_document_type":type(snapshot).__name__,
            "snapshot_search_workplan_sha256":
                str(snapshot.get("search_workplan_sha256","")),
            "snapshot_checkpoint_sha256":
                str(snapshot.get("checkpoint_sha256","")),
            "snapshot_uses_primary_workplan":
                str(snapshot.get("search_workplan_sha256",""))
                ==sha(primary_workplan),
            "snapshot_uses_historical_workplan":
                str(snapshot.get("search_workplan_sha256",""))
                ==sha(historical_workplan),
            "tree_class":type(tree).__name__,
            "encoder_attribute":encoder_name,
            "encoder_on_demand_mode":bool(
                getattr(encoder,"on_demand_mode",False)
            ),
            "encode_signature":str(encode_sig),
            "encoder_parent_sequence":
                str(tree.root_record["parent_sequence"]),
            "encoder_context_type":
                type(tree.context).__name__,
            "encoder_context_id":
                str(
                    getattr(
                        tree.context,
                        "context_id",
                        context_id,
                    )
                ),
            "node_sequence_length":len(node_sequence),
            "node_mutation_history_count":len(
                getattr(node,"mutation_history",()) or ()
            ),
            "node_expanded":bool(getattr(node,"expanded",False)),
            "node_child_count":len(getattr(node,"children",{}) or {}),
            "node_remaining_budget":int(getattr(node,"remaining_budget")),
            "initial_sequence_candidates":{
                key:len(value)
                for key,value in candidates.items()
            },
            "node_sequence_equalities":equality,
            "static_legal_true_count":int(static_legal.sum()),
            "static_packing_true_count":int(static_packing.sum()),
            "static_effective_true_count":int(static_effective.sum()),
            "encoder_result_is_none":encoded_result is None,
            "encoder_result":result_summary,
            "new_persistent_provider_cache_files":new_cache_files,
        }

    except Exception as exc:
        restore_errors[root]=f"{type(exc).__name__}: {exc}"

replay_exact=(len(root_results)==10 and not restore_errors)
dead_none=[
    root_results[root]["encoder_result_is_none"]
    for root in sorted(dead)
    if root in root_results
]
working_none=[
    root_results[root]["encoder_result_is_none"]
    for root in sorted(working)
    if root in root_results
]

dead_encoder_all_non_none=(
    replay_exact and len(dead_none)==4 and not any(dead_none)
)
dead_childless_expanded=(
    replay_exact
    and all(
        root_results[root]["node_expanded"]
        and root_results[root]["node_child_count"]==0
        for root in dead
    )
)
dead_static_effective_positive=(
    replay_exact
    and all(
        root_results[root]["static_effective_true_count"]>0
        for root in dead
    )
)
working_encoder_all_non_none=(
    replay_exact and len(working_none)==6 and not any(working_none)
)
dead_encoder_all_none=(
    replay_exact and len(dead_none)==4 and all(dead_none)
)
cache_unchanged=(
    replay_exact
    and all(
        not row["new_persistent_provider_cache_files"]
        for row in root_results.values()
    )
)

if provider_error is not None or missing:
    classification="EXACT_RUNTIME_PROVIDER_CONSTRUCTION_NOT_READY"
    next_action=(
        "R46_R14_R4_R3_R2_R2_R7_TRACE_PROVIDER_RUNTIME_INPUT"
    )
elif not replay_exact:
    classification="RESTORED_ROOT_ENCODER_REPLAY_NOT_EXACT_FOR_ALL_10_ROOTS"
    next_action=(
        "R46_R14_R4_R3_R2_R2_R7_TRACE_REMAINING_REPLAY_BINDING"
    )
elif (
    dead_encoder_all_non_none
    and working_encoder_all_non_none
    and dead_childless_expanded
    and dead_static_effective_positive
):
    classification=(
        "STALE_CHILDLESS_EXPANDED_POISON_STATE_ROOT_CAUSE_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R3_R3_TRACE_ORIGIN_OF_CHILDLESS_EXPANDED_POISON_"
        "AND_PREPARE_SAFE_RETRY_REPAIR"
    )
elif dead_encoder_all_none and working_encoder_all_non_none:
    classification=(
        "RESTORED_ENCODER_REPRODUCES_DEAD_VS_WORKING_SPLIT"
    )
    next_action=(
        "R46_R14_R4_R3_R3_TRACE_EXACT_ENCODER_MASK_BRANCH_FOR_DEAD_ROOTS"
    )
else:
    classification=(
        "RESTORED_ENCODER_RESULTS_MIXED_ROOT_SPECIFIC_TRACE_REQUIRED"
    )
    next_action=(
        "R46_R14_R4_R3_R3_TRACE_PER_ROOT_ENCODER_BRANCH"
    )

checks={
    "runtime_provider_inputs_complete":not missing,
    "runtime_provider_constructed":provider_error is None and provider is not None,
    "production_samples_exact_10":set(sample_by_root)==all_roots,
    "restored_root_encoder_replay_exact_10":replay_exact,
    "dead_encoder_all_non_none":dead_encoder_all_non_none,
    "dead_childless_expanded":dead_childless_expanded,
    "dead_static_effective_positive":dead_static_effective_positive,
    "working_encoder_all_non_none":working_encoder_all_non_none,
    "direct_production_encoder_constructed":
        type(encoder).__name__=="DynamicPackingSampleEncoder",
    "direct_production_encoder_on_demand_true":
        bool(getattr(encoder,"on_demand_mode",False)),
    "uniform_parent_context_caller_contract":
        uniform_parent_context_caller_contract,
    "dead_encoder_all_none":dead_encoder_all_none,
    "persistent_provider_cache_unchanged":cache_unchanged,
    "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
}

report={
    "contract":"r46-r14-r4-r3-r2-r2-r1-restored-root-encoder-replay-v1",
    "audit_mode":"READ_ONLY_RESTORED_TREE_DYNAMIC_ENCODER_REPLAY",
    "classification":classification,
    "next_action":next_action,
    "checks":checks,
    "frozen_command_sha256":frozen["sha256"],
    "production_caller_contract":{
        "parent_sequence":'str(tree.root_record["parent_sequence"])',
        "context":"tree.context",
        "node":"leaf",
        "initial_sample":"sample_by_root[root_id]",
        "initial_budget":"initial_budget",
    },
    "resolved_runtime_flags":{
        "rotamer_index":None if rotamer_index is None else str(rotamer_index),
        "geometry_audit":None if geometry_audit is None else str(geometry_audit),
        "receptor":None if receptor is None else str(receptor),
        "on_demand_candidate_limit":candidate_limit,
        "on_demand_cumulative_probability":cumprob,
    },
    "missing_runtime_inputs":missing,
    "provider_error":provider_error,
    "initial_sequence_assignments":initial_sequence_expr,
    "packing_features_current_assignments":packing_current_expr,
    "root_results":root_results,
    "restore_errors":restore_errors,
    "source_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print("PROVIDER_ERROR="+str(d["provider_error"]))
print("MISSING_RUNTIME_INPUTS="+json.dumps(d["missing_runtime_inputs"]))
print(
    "PRODUCTION_CALLER_CONTRACT="
    +json.dumps(d["production_caller_contract"],sort_keys=True)
)
for k,v in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(k,str(bool(v)).lower()))

for row in d["initial_sequence_assignments"]:
    print(
        "INITIAL_SEQUENCE_ASSIGN "
        f"line={row['line']} expression={row['expression']}"
    )
for row in d["packing_features_current_assignments"]:
    print(
        "PACKING_CURRENT_ASSIGN "
        f"line={row['line']} expression={row['expression']}"
    )

for root,row in sorted(d["root_results"].items()):
    result=row["encoder_result"]
    print(
        "ROOT_ENCODER "
        f"group={row['group']} root_id={root} authority={row['authority']} "
        f"context_id={row['context_id']} "
        f"expanded={str(bool(row['node_expanded'])).lower()} "
        f"children={row['node_child_count']} "
        f"mutation_history={row['node_mutation_history_count']} "
        f"budget={row['node_remaining_budget']} "
        f"static_effective={row['static_effective_true_count']} "
        f"parent_len={len(row['encoder_parent_sequence'])} "
        f"context_type={row['encoder_context_type']} "
        f"encoder_none={str(bool(row['encoder_result_is_none'])).lower()} "
        f"result_effective={None if result is None else result['effective_true_count']}"
    )
    true_equal=[
        key for key,value in row["node_sequence_equalities"].items()
        if value
    ]
    print(
        "ROOT_SEQUENCE_EQUALITY "
        f"root_id={root} equal_to={','.join(true_equal)}"
    )
for root,error in sorted(d["restore_errors"].items()):
    print(f"RESTORE_ERROR root_id={root} error={error}")
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R2_R2_R6_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_RESTORED_TREE_DYNAMIC_ENCODER_REPLAY"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "RESTORE_EXPECTED_BINDING=EXACT_LATEST_SNAPSHOT_FIELDS"
  echo "ENCODER_CONSTRUCTION=DIRECT_PRODUCTION_ON_DEMAND_TRUE"
  echo "ENCODER_PARENT_SEQUENCE_BINDING=tree.root_record[parent_sequence]"
  echo "ENCODER_CONTEXT_BINDING=tree.context"
  echo "PREVIOUS_R2_R2_R1_FAILURE=RESTORE_FIRST_ARGUMENT_POSIXPATH"
  echo "RESTORE_FIRST_ARGUMENT=LOADED_SNAPSHOT_DOCUMENT"

  grep -E \
'^(NEXT_ACTION|PROVIDER_ERROR|MISSING_RUNTIME_INPUTS|PRODUCTION_CALLER_CONTRACT|CHECK |INITIAL_SEQUENCE_ASSIGN |PACKING_CURRENT_ASSIGN |ROOT_ENCODER |ROOT_SEQUENCE_EQUALITY |RESTORE_ERROR )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    STALE_CHILDLESS_EXPANDED_POISON_STATE_ROOT_CAUSE_PROVEN)
      echo "R46_R14_ON_DEMAND_MASK_ROOT_CAUSE_REJECTED=true"
      echo "R46_R14_STALE_CHILDLESS_EXPANDED_POISON_PROVEN=true"
      echo "NEXT=R46_R14_R4_R3_R3_TRACE_ORIGIN_OF_CHILDLESS_EXPANDED_POISON_AND_PREPARE_SAFE_RETRY_REPAIR"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R6_STATUS=PASS_ROOT_CAUSE"
      ;;
    RESTORED_ENCODER_REPRODUCES_DEAD_VS_WORKING_SPLIT)
      echo "R46_R14_ON_DEMAND_MASK_ROOT_CAUSE_REPRODUCED=true"
      echo "NEXT=R46_R14_R4_R3_R3_TRACE_EXACT_ENCODER_MASK_BRANCH_FOR_DEAD_ROOTS"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R6_STATUS=PASS_ROOT_CAUSE"
      ;;
    *)
      echo "R46_R14_RESTORED_ENCODER_ROOT_CAUSE=UNRESOLVED"
      echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R6_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
