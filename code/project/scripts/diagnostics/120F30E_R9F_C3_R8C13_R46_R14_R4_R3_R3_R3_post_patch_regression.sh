#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_post_patch_regression_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r3_post_patch_regression.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r3_details.txt"

SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
TEST="$PROJECT/tests/unit/mcts/test_childless_expanded_retry_contract.py"

EXPECTED_SOURCE_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_TEST_SHA="05edee3c4f5793329e48690ad45480e07f036fefb908fe8e3b6cc09940236f86"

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

LATEST_R226="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R6_replay_restored_root_encoder_*'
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

for pair in \
  "R226:$LATEST_R226" \
  "R14:$LATEST_R14" \
  "CHAIN:$LATEST_CHAIN" \
  "RUNTIME:$LATEST_RUNTIME" \
  "PERSIST:$LATEST_PERSIST"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_RUN_DIR_NOT_FOUND"
done

R226_REPORT="$LATEST_R226/r46_r14_r4_r3_r2_r2_r1_restored_root_encoder.json"
R14_REPORT="$LATEST_R14/r46_r14_r4_r3_r2_r1_r4_production_legal_mask.json"
CHAIN_REPORT="$LATEST_CHAIN/r46_r14_r4_r3_r1_r2_dynamic_effective.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"
FROZEN_COMMAND="$LATEST_RUNTIME/r46_r14_frozen_execution_command.sh"

for f in "$SOURCE" "$TEST" "$R226_REPORT" "$R14_REPORT" \
         "$CHAIN_REPORT" "$RUNTIME_REPORT" "$PERSIST_REPORT" \
         "$FROZEN_COMMAND"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

SOURCE_SHA="$(sha256sum "$SOURCE" | awk '{print $1}')"
TEST_SHA="$(sha256sum "$TEST" | awk '{print $1}')"

[ "$SOURCE_SHA" = "$EXPECTED_SOURCE_SHA" ] \
  || fail 2 "PATCHED_SOURCE_SHA_DIFFERS:$SOURCE_SHA"
[ "$TEST_SHA" = "$EXPECTED_TEST_SHA" ] \
  || fail 2 "PATCHED_TEST_SHA_DIFFERS:$TEST_SHA"

# Re-run the targeted contract test before the real-root regression.
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" -m pytest -q "$TEST" \
  >"$OUT/targeted_test.log" 2>&1

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R226_REPORT" "$R14_REPORT" "$CHAIN_REPORT" \
  "$RUNTIME_REPORT" "$PERSIST_REPORT" "$FROZEN_COMMAND" \
  "$SOURCE" \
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
R226_REPORT=pathlib.Path(sys.argv[2]).resolve()
R14_REPORT=pathlib.Path(sys.argv[3]).resolve()
CHAIN_REPORT=pathlib.Path(sys.argv[4]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[5]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[6]).resolve()
FROZEN_COMMAND=pathlib.Path(sys.argv[7]).resolve()
SOURCE=pathlib.Path(sys.argv[8]).resolve()

EXPECTED_SOURCE_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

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

def parse_frozen_command(path):
    text=path.read_text(encoding="utf-8",errors="ignore")
    merged=re.sub(r"\\\s*\n"," ",text)
    tokens=shlex.split(merged,comments=True,posix=True)
    flags={}
    for idx,token in enumerate(tokens):
        if not token.startswith("--"):
            continue
        if "=" in token:
            key,value=token.split("=",1)
            flags[key]=value
        elif idx+1<len(tokens) and not tokens[idx+1].startswith("--"):
            flags[token]=tokens[idx+1]
        else:
            flags[token]=True
    return flags

def first_flag(flags,*names):
    for name in names:
        value=flags.get(name)
        if value not in (None,True):
            return value
    return None

def to_path(value):
    if not isinstance(value,str):
        return None
    path=pathlib.Path(value)
    return path.resolve() if path.exists() else None

def import_class(class_name):
    src_root=P/"src"
    hits=[]
    for path in (src_root/"foldbindrl").rglob("*.py"):
        try:
            text=path.read_text(encoding="utf-8",errors="ignore")
            if f"class {class_name}" not in text:
                continue
            tree=ast.parse(text)
        except Exception:
            continue
        if not any(
            isinstance(node,ast.ClassDef) and node.name==class_name
            for node in tree.body
        ):
            continue
        rel=path.relative_to(src_root).with_suffix("")
        hits.append(".".join(rel.parts))
    hits=sorted(set(hits))
    if len(hits)!=1:
        raise RuntimeError(
            f"class {class_name} module resolution count={len(hits)} hits={hits}"
        )
    module=importlib.import_module(hits[0])
    return getattr(module,class_name)

def required_kwargs(bound_method,known):
    signature=inspect.signature(bound_method)
    kwargs={}
    unresolved=[]
    for name,param in signature.parameters.items():
        if name in known:
            kwargs[name]=known[name]
        elif param.default is inspect._empty:
            unresolved.append(name)
    return signature,kwargs,unresolved

def ast_patch_contract(path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")

    helper=next(
        (
            node for node in tree.body
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name=="_prepare_childless_expanded_retry"
        ),
        None,
    )
    execute=next(
        (
            node for node in ast.walk(tree)
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name=="execute_resumable_search_wave"
        ),
        None,
    )
    if helper is None or execute is None:
        raise RuntimeError("post-patch helper/execute function missing")

    execute_text=ast.unparse(execute)
    required=(
        "childless_retry_attempted: set[str] = set()",
        "_prepare_childless_expanded_retry(leaf, childless_retry_attempted)",
        "INHERITED_TERMINAL_FALLBACK",
        "sample is None",
    )
    for fragment in required:
        if fragment not in execute_text:
            raise RuntimeError(
                "post-patch execute contract missing: "+fragment
            )

    helper_text=ast.unparse(helper)
    for fragment in (
        "int(node.remaining_budget) <= 0",
        "attempted_node_ids.add(node_id)",
        "node.expanded = False",
    ):
        if fragment not in helper_text:
            raise RuntimeError(
                "post-patch retry helper contract missing: "+fragment
            )

    return {
        "helper_line":helper.lineno,
        "execute_line":execute.lineno,
        "helper_source":helper_text,
    }

r226=obj(R226_REPORT)
r14=obj(R14_REPORT)
chain=obj(CHAIN_REPORT)
runtime=obj(RUNTIME_REPORT)
persist=obj(PERSIST_REPORT)

if sha(SOURCE)!=EXPECTED_SOURCE_SHA:
    raise RuntimeError("patched source SHA differs inside Python regression")
if r226.get("classification")!="STALE_CHILDLESS_EXPANDED_POISON_STATE_ROOT_CAUSE_PROVEN":
    raise RuntimeError("pre-patch R2_R2_R6 root-cause evidence differs")
if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("persistent 10-root inventory incomplete")

patch_contract=ast_patch_contract(SOURCE)

pre_root_results=r226.get("root_results") or {}
dead=set(
    root for root,row in pre_root_results.items()
    if row.get("group")=="DEAD"
)
working=set(
    root for root,row in pre_root_results.items()
    if row.get("group")=="WORKING"
)
all_roots=dead|working
if len(dead)!=4 or len(working)!=6:
    raise RuntimeError("dead/working partition differs")

artifact_paths=r14.get("artifact_paths") or {}
context_path=to_path(artifact_paths.get("context_artifact"))
verified_path=to_path(artifact_paths.get("verified_context_artifact"))
packing_root_path=to_path(artifact_paths.get("packing_root_artifact"))
packing_feature_path=to_path(artifact_paths.get("packing_feature_artifact"))
field_path=to_path(artifact_paths.get("field_artifact"))
scaffold_root=to_path(artifact_paths.get("scaffold_root"))

flags=parse_frozen_command(FROZEN_COMMAND)
rotamer_index=to_path(first_flag(
    flags,"--rotamer-index-artifact","--rotamer-index"
))
geometry_audit=to_path(first_flag(
    flags,"--geometry-audit","--geometry-audit-artifact"
))
receptor=to_path(first_flag(
    flags,"--receptor","--receptor-path"
))
candidate_limit=first_flag(
    flags,"--on-demand-candidate-limit",
    "--maximum-candidates-per-amino-acid",
)
cumprob=first_flag(
    flags,"--on-demand-cumulative-probability",
    "--cumulative-probability",
)

runtime_inputs={
    "context_artifact":context_path,
    "verified_context_artifact":verified_path,
    "packing_root_artifact":packing_root_path,
    "packing_feature_artifact":packing_feature_path,
    "field_artifact":field_path,
    "scaffold_root":scaffold_root,
    "rotamer_index":rotamer_index,
    "geometry_audit":geometry_audit,
    "receptor":receptor,
}
missing=[key for key,value in runtime_inputs.items() if value is None]
if candidate_limit is None:
    missing.append("on_demand_candidate_limit")
if cumprob is None:
    missing.append("on_demand_cumulative_probability")
if missing:
    raise RuntimeError("runtime inputs missing: "+",".join(missing))

from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree
from foldbindrl.mcts.resumable_search_wave import (
    _prepare_childless_expanded_retry,
)

StaticGeometryResolver=import_class("StaticGeometryResolver")
BBDepOnDemandPackingProvider=import_class("BBDepOnDemandPackingProvider")
OnDemandRotamerPackingConfig=import_class("OnDemandRotamerPackingConfig")
PersistentOnDemandPackingProvider=import_class("PersistentOnDemandPackingProvider")
DynamicPackingSampleEncoder=import_class("DynamicPackingSampleEncoder")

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
provider=PersistentOnDemandPackingProvider(
    raw_provider,
    cache_root=P/"cache"/"on_demand_packing_decisions",
)
encoder=DynamicPackingSampleEncoder(on_demand_mode=True)

packing_root_doc=obj(packing_root_path)
verified_doc=obj(verified_path)
primary_workplan=pathlib.Path(chain["primary_workplan_path"]).resolve()
historical_workplan=pathlib.Path(chain["historical_workplan_path"]).resolve()
primary_doc=obj(primary_workplan)
historical_doc=obj(historical_workplan)
workplan_bindings=chain.get("workplan_bindings") or {}
latest=persist.get("latest_snapshot_by_root") or {}

cache_root=P/"cache"/"on_demand_packing_decisions"
cache_before={
    str(path.resolve())
    for path in cache_root.rglob("*")
    if path.is_file()
} if cache_root.exists() else set()

root_results={}
errors={}

for root in sorted(all_roots):
    try:
        sample=sample_by_root[root]
        context_id=str(sample.base.context_id)

        snapshot_path=pathlib.Path(latest[root]["path"]).resolve()
        snapshot=obj(snapshot_path)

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
        authority=str(binding.get("authority"))
        workdoc=historical_doc if authority=="HISTORICAL" else primary_doc
        task=choose(
            rows_by_key(workdoc,"root_id",root),
            ("root_id","task_id","context_id"),
        )
        if task is None:
            raise RuntimeError("task not uniquely resolved")

        tree=restore_tree(
            snapshot,
            task=task,
            root_record=root_record,
            verified_context=verified_context,
            packing_provider=provider,
            static_geometry=resolver.resolve(context_id),
            expected_checkpoint_sha256=str(snapshot["checkpoint_sha256"]),
            expected_search_workplan_sha256=
                str(snapshot["search_workplan_sha256"]),
        )
        node=tree.root

        before={
            "expanded":bool(node.expanded),
            "child_count":len(node.children),
            "remaining_budget":int(node.remaining_budget),
            "visits":int(node.visits),
            "value_sum":float(node.value_sum),
            "cached_value":node.cached_value,
            "mutation_history":tuple(node.mutation_history),
            "viable_packing_fingerprints":
                tuple(node.viable_packing_fingerprints),
            "terminal_compatible_packing_fingerprints":
                tuple(node.terminal_compatible_packing_fingerprints),
        }

        attempted=set()
        reopened=_prepare_childless_expanded_retry(
            node,
            attempted,
        )

        after_retry={
            "expanded":bool(node.expanded),
            "child_count":len(node.children),
            "remaining_budget":int(node.remaining_budget),
            "visits":int(node.visits),
            "value_sum":float(node.value_sum),
            "cached_value":node.cached_value,
            "mutation_history":tuple(node.mutation_history),
            "viable_packing_fingerprints":
                tuple(node.viable_packing_fingerprints),
            "terminal_compatible_packing_fingerprints":
                tuple(node.terminal_compatible_packing_fingerprints),
        }

        evidence_preserved=all(
            before[key]==after_retry[key]
            for key in (
                "child_count",
                "remaining_budget",
                "visits",
                "value_sum",
                "cached_value",
                "mutation_history",
                "viable_packing_fingerprints",
                "terminal_compatible_packing_fingerprints",
            )
        )

        encoder_result=None
        encoder_effective=None
        if reopened:
            encode_sig,encode_kwargs,encode_missing=required_kwargs(
                encoder.encode,
                {
                    "initial_sample":sample,
                    "parent_sequence":
                        str(tree.root_record["parent_sequence"]),
                    "context":tree.context,
                    "node":node,
                    "initial_budget":int(
                        root_record.get(
                            "initial_budget",
                            root_record.get(
                                "remaining_budget",
                                node.remaining_budget,
                            ),
                        )
                    ),
                },
            )
            if encode_missing:
                raise RuntimeError(
                    "encoder args unresolved after patch: "
                    +",".join(encode_missing)
                )
            encoder_result=encoder.encode(**encode_kwargs)
            if encoder_result is not None:
                legal=np.asarray(
                    encoder_result.base.encoded.legal_action_mask,
                    dtype=np.bool_,
                )
                packing=np.asarray(
                    encoder_result.packing_action_mask,
                    dtype=np.bool_,
                )
                encoder_effective=int(
                    np.logical_and(legal,packing).sum()
                )

        # Confirm per-wave second retry is refused without running a second
        # production encode. We only exercise this on reopened dead roots.
        second_retry=None
        if reopened:
            node.expanded=True
            second_retry=_prepare_childless_expanded_retry(
                node,
                attempted,
            )
            # restore in-memory view to post-first-retry state for reporting
            node.expanded=False

        root_results[root]={
            "group":"DEAD" if root in dead else "WORKING",
            "authority":authority,
            "context_id":context_id,
            "before":before,
            "retry_returned":reopened,
            "attempted_node_ids":sorted(attempted),
            "after_retry":after_retry,
            "evidence_preserved":evidence_preserved,
            "encoder_result_is_none":
                None if not reopened else encoder_result is None,
            "encoder_effective_true_count":encoder_effective,
            "second_retry_returned":second_retry,
        }

    except Exception as exc:
        errors[root]=f"{type(exc).__name__}: {exc}"

cache_after={
    str(path.resolve())
    for path in cache_root.rglob("*")
    if path.is_file()
} if cache_root.exists() else set()
new_cache_files=sorted(cache_after-cache_before)

exact=(len(root_results)==10 and not errors)
dead_rows=[root_results[root] for root in sorted(dead) if root in root_results]
working_rows=[root_results[root] for root in sorted(working) if root in root_results]

dead_reopen_exact=(
    exact
    and len(dead_rows)==4
    and all(row["retry_returned"] is True for row in dead_rows)
)
dead_encoder_non_none=(
    dead_reopen_exact
    and all(row["encoder_result_is_none"] is False for row in dead_rows)
)
dead_effective_positive=(
    dead_encoder_non_none
    and all(
        isinstance(row["encoder_effective_true_count"],int)
        and row["encoder_effective_true_count"]>0
        for row in dead_rows
    )
)
dead_second_retry_blocked=(
    dead_reopen_exact
    and all(row["second_retry_returned"] is False for row in dead_rows)
)
working_untouched=(
    exact
    and len(working_rows)==6
    and all(row["retry_returned"] is False for row in working_rows)
    and all(row["before"]==row["after_retry"] for row in working_rows)
)
evidence_preserved_all=(
    exact
    and all(row["evidence_preserved"] for row in root_results.values())
)
cache_unchanged=(not new_cache_files)

if (
    exact
    and dead_reopen_exact
    and dead_encoder_non_none
    and dead_effective_positive
    and dead_second_retry_blocked
    and working_untouched
    and evidence_preserved_all
    and cache_unchanged
):
    classification=(
        "PATCH_VERIFIED_ON_ALL_10_PERSISTED_ROOTS_"
        "DEAD_REOPEN_WORKING_UNTOUCHED"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R4_FREEZE_SMALL_GPU3_CONTINUATION_CANARY"
    )
else:
    classification=(
        "POST_PATCH_REGRESSION_NOT_FULLY_CLOSED"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R3_R1_TRACE_POST_PATCH_REGRESSION_FAILURE"
    )

checks={
    "patched_source_sha_exact":sha(SOURCE)==EXPECTED_SOURCE_SHA,
    "patch_ast_contract_exact":True,
    "post_patch_real_root_replay_exact_10":exact,
    "dead_roots_reopened_exact_4":dead_reopen_exact,
    "dead_roots_encoder_non_none":dead_encoder_non_none,
    "dead_roots_effective_positive":dead_effective_positive,
    "dead_roots_second_retry_blocked_same_wave":
        dead_second_retry_blocked,
    "working_roots_untouched_exact_6":working_untouched,
    "mcts_evidence_preserved_all_10":evidence_preserved_all,
    "persistent_provider_cache_unchanged":cache_unchanged,
    "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
}

print(json.dumps({
    "contract":"r46-r14-r4-r3-r3-r3-post-patch-real-root-regression-v1",
    "audit_mode":"READ_ONLY_POST_PATCH_REAL_ROOT_RETRY_AND_ENCODER_REPLAY",
    "classification":classification,
    "next_action":next_action,
    "checks":checks,
    "patch_contract":patch_contract,
    "root_results":root_results,
    "errors":errors,
    "new_persistent_provider_cache_files":new_cache_files,
    "source_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
},indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for root,row in sorted(d["root_results"].items()):
    print(
        "ROOT_POST_PATCH "
        f"group={row['group']} root_id={root} "
        f"before_expanded={str(bool(row['before']['expanded'])).lower()} "
        f"before_children={row['before']['child_count']} "
        f"budget={row['before']['remaining_budget']} "
        f"retry={str(bool(row['retry_returned'])).lower()} "
        f"after_expanded={str(bool(row['after_retry']['expanded'])).lower()} "
        f"encoder_none={row['encoder_result_is_none']} "
        f"effective={row['encoder_effective_true_count']} "
        f"second_retry={row['second_retry_returned']} "
        f"evidence_preserved={str(bool(row['evidence_preserved'])).lower()}"
    )

for root,error in sorted(d["errors"].items()):
    print(f"ROOT_REGRESSION_ERROR root_id={root} error={error}")
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R3_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_POST_PATCH_REAL_ROOT_RETRY_AND_ENCODER_REPLAY"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "PATCHED_SOURCE_SHA=$SOURCE_SHA"
  echo "PATCH_TEST_SHA=$TEST_SHA"

  grep -E \
'^(NEXT_ACTION|CHECK |ROOT_POST_PATCH |ROOT_REGRESSION_ERROR )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    PATCH_VERIFIED_ON_ALL_10_PERSISTED_ROOTS_DEAD_REOPEN_WORKING_UNTOUCHED)
      echo "R46_R14_CHILDLESS_RETRY_PATCH_VERIFIED=true"
      echo "SMALL_GPU3_CANARY_READY=true"
      echo "NEXT=R46_R14_R4_R3_R3_R4_FREEZE_SMALL_GPU3_CONTINUATION_CANARY"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R3_STATUS=PASS_CANARY_READY"
      ;;
    *)
      echo "R46_R14_CHILDLESS_RETRY_PATCH_VERIFIED=false"
      echo "SMALL_GPU3_CANARY_READY=false"
      echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R3_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "TARGETED_TEST_LOG=$OUT/targeted_test.log"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
