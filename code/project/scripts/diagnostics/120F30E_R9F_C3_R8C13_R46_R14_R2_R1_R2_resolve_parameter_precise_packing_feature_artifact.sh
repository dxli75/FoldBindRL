#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R2_R1_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_parameter_precise_packing_feature_resolution_${STAMP}"
REPORT="$OUT/r46_r14_r2_r1_r2_resolution.json"
DETAILS="$OUT/r46_r14_r2_r1_r2_details.txt"
ENVFILE="$OUT/r46_r14_packing_feature.env"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R14R1R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R1_R1_resolve_intermediate_wave_and_inventory_semantics_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_TRACE="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R14_R2_R1_R1_trace_packing_feature_loader_*/r46_r14_r2_r1_r1_trace.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R14R1R1:-}" ] && [ -d "$LATEST_R14R1R1" ] \
  || fail 2 "R46_R14_R1_R1_RUN_DIR_NOT_FOUND"
[ -s "$LATEST_TRACE" ] || fail 2 "R46_R14_R2_R1_R1_TRACE_NOT_FOUND"

R14_REPORT="$LATEST_R14R1R1/r46_r14_r1_r1_lineage_inventory.json"
R14_ENV="$LATEST_R14R1R1/r46_r14_exact_runner_mapping.env"
CONT_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
HELPER="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"

for f in "$R14_REPORT" "$R14_ENV" "$CONT_RUNNER" "$HELPER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - "$R14_REPORT" "$LATEST_TRACE" <<'PY'
import json,sys
r14=json.load(open(sys.argv[1]))
trace=json.load(open(sys.argv[2]))

if not r14.get("continuation_runner_input_mapping_ready"):
    raise SystemExit("R14_R1_R1 runner mapping is not ready")
if trace.get("packing_arg_dest")!="packing_feature_artifact":
    raise SystemExit("packing feature argparse dest changed")
if not any(
    row.get("function")=="load_real_packing_policy_value_samples"
    for row in trace.get("helper_roots",[])
):
    raise SystemExit("expected packing policy/value helper was not traced")
PY

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R14_REPORT" "$R14_ENV" "$LATEST_TRACE" \
  "$CONT_RUNNER" "$HELPER" "$OUT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import shlex
import sys
from collections import Counter, defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R14_REPORT=pathlib.Path(sys.argv[2]).resolve()
R14_ENV=pathlib.Path(sys.argv[3]).resolve()
TRACE=pathlib.Path(sys.argv[4]).resolve()
RUNNER=pathlib.Path(sys.argv[5]).resolve()
HELPER=pathlib.Path(sys.argv[6]).resolve()
OUT=pathlib.Path(sys.argv[7]).resolve()

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load_env(path:pathlib.Path)->dict[str,str]:
    result={}
    for line in path.read_text(encoding="utf-8").splitlines():
        line=line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key,value=line.split("=",1)
        value=value.strip()
        if len(value)>=2 and value[0]==value[-1]=="'":
            value=value[1:-1].replace("'\"'\"'","'")
        result[key]=value
    return result

def source(source_text,node):
    try:
        return ast.get_source_segment(source_text,node) or ast.unparse(node)
    except Exception:
        return ""

def call_name(call):
    f=call.func
    if isinstance(f,ast.Name):
        return f.id
    if isinstance(f,ast.Attribute):
        parts=[]
        cur=f
        while isinstance(cur,ast.Attribute):
            parts.append(cur.attr)
            cur=cur.value
        if isinstance(cur,ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return ""

def assignment_targets(node):
    if isinstance(node,ast.Assign):
        raw=node.targets
    elif isinstance(node,ast.AnnAssign):
        raw=[node.target]
    else:
        return []
    result=[]
    for target in raw:
        for child in ast.walk(target):
            if isinstance(child,ast.Name):
                result.append(child.id)
    return result

def expr_uses_names(node,names):
    return any(
        isinstance(child,ast.Name) and child.id in names
        for child in ast.walk(node)
    )

def walk(doc:Any):
    if isinstance(doc,dict):
        yield doc
        for value in doc.values():
            yield from walk(value)
    elif isinstance(doc,list):
        for value in doc:
            yield from walk(value)

def root_ids(doc:Any)->set[str]:
    return {
        str(row["root_id"])
        for row in walk(doc)
        if isinstance(row,dict) and row.get("root_id")
    }

def recursive_values(doc:Any,key:str):
    return [
        row[key]
        for row in walk(doc)
        if isinstance(row,dict) and row.get(key) is not None
    ]

def resolve_contract_constant(helper_tree,name):
    # local constant
    for node in helper_tree.body:
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        if not any(isinstance(t,ast.Name) and t.id==name for t in targets):
            continue
        try:
            value=ast.literal_eval(node.value)
        except Exception:
            continue
        if isinstance(value,str):
            return value,f"{HELPER}:{name}"

    # imported project-local constant
    for node in helper_tree.body:
        if not isinstance(node,ast.ImportFrom) or not node.module:
            continue
        for alias in node.names:
            local=alias.asname or alias.name
            if local!=name:
                continue
            base=P/"src"/pathlib.Path(*node.module.split("."))
            candidates=(base.with_suffix(".py"),base/"__init__.py")
            source_path=next((p for p in candidates if p.exists()),None)
            if source_path is None:
                continue
            text=source_path.read_text(encoding="utf-8",errors="ignore")
            tree=ast.parse(text)
            original=alias.name
            for top in tree.body:
                if not isinstance(top,(ast.Assign,ast.AnnAssign)):
                    continue
                targets=top.targets if isinstance(top,ast.Assign) else [top.target]
                if not any(
                    isinstance(t,ast.Name) and t.id==original
                    for t in targets
                ):
                    continue
                try:
                    value=ast.literal_eval(top.value)
                except Exception:
                    continue
                if isinstance(value,str):
                    return value,f"{source_path}:{original}"
    return None,None

r14=obj(R14_REPORT)
trace=obj(TRACE)
env=load_env(R14_ENV)

runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)
helper_source=HELPER.read_text(encoding="utf-8",errors="ignore")
helper_tree=ast.parse(helper_source)

# Runner -> helper binding must be exact.
helper_calls=[]
for call in ast.walk(runner_tree):
    if not isinstance(call,ast.Call):
        continue
    if call_name(call).split(".")[-1]!="load_real_packing_policy_value_samples":
        continue
    helper_calls.append({
        "line":call.lineno,
        "keywords":{
            kw.arg:source(runner_source,kw.value)
            for kw in call.keywords
        },
        "source":source(runner_source,call),
    })

if len(helper_calls)!=1:
    raise RuntimeError(f"helper call count={len(helper_calls)}")

helper_call=helper_calls[0]
if helper_call["keywords"].get("packing_feature_artifact")!="args.packing_feature_artifact":
    raise RuntimeError(
        "runner packing_feature_artifact binding differs: "
        +json.dumps(helper_call["keywords"],sort_keys=True)
    )

helper_fn=next(
    (
        node for node in helper_tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="load_real_packing_policy_value_samples"
    ),
    None,
)
if helper_fn is None:
    raise RuntimeError("load_real_packing_policy_value_samples definition absent")

param_names=[
    arg.arg
    for arg in (
        list(helper_fn.args.posonlyargs)
        +list(helper_fn.args.args)
        +list(helper_fn.args.kwonlyargs)
    )
]
if "packing_feature_artifact" not in param_names:
    raise RuntimeError(
        "helper signature lacks packing_feature_artifact: "
        +json.dumps(param_names)
    )

# Parameter-sensitive taint inside helper.
tainted={"packing_feature_artifact"}
changed=True
while changed:
    changed=False
    for node in ast.walk(helper_fn):
        if not isinstance(node,(ast.Assign,ast.AnnAssign)) or node.value is None:
            continue
        if expr_uses_names(node.value,tainted):
            for name in assignment_targets(node):
                if name not in tainted:
                    tainted.add(name)
                    changed=True

parameter_loader_calls=[]
for call in ast.walk(helper_fn):
    if not isinstance(call,ast.Call):
        continue
    if not call_name(call).endswith("load_content_addressed"):
        continue
    if not call.args or not expr_uses_names(call.args[0],tainted):
        continue
    if len(call.args)<2:
        raise RuntimeError("tainted loader has no contract argument")

    contract_node=call.args[1]
    contract_expr=source(helper_source,contract_node)
    contract=None
    contract_source=None
    if isinstance(contract_node,ast.Constant) and isinstance(contract_node.value,str):
        contract=contract_node.value
        contract_source=f"{HELPER}:literal:{call.lineno}"
    elif isinstance(contract_node,ast.Name):
        contract,contract_source=resolve_contract_constant(
            helper_tree,contract_node.id
        )

    parameter_loader_calls.append({
        "line":call.lineno,
        "path_expr":source(helper_source,call.args[0]),
        "contract_expr":contract_expr,
        "contract":contract,
        "contract_source":contract_source,
        "source":source(helper_source,call),
    })

if len(parameter_loader_calls)!=1:
    raise RuntimeError(
        "parameter-specific loader count="
        +str(len(parameter_loader_calls))
        +" loaders="+json.dumps(parameter_loader_calls,sort_keys=True)
    )

loader=parameter_loader_calls[0]
required_contract=loader["contract"]
if required_contract!="packing-policy-value-feature-collection-v1":
    raise RuntimeError(
        "parameter-specific packing feature contract differs: "
        +str(required_contract)
    )

# Exact continuation lineage context.
source_wave=pathlib.Path(env["R14_SOURCE_WAVE_MANIFEST"]).resolve()
workplan=pathlib.Path(env["R14_SEARCH_WORKPLAN"]).resolve()
backup_commit=pathlib.Path(env["R14_BACKUP_COMMIT"]).resolve()
historical_workplan=pathlib.Path(
    env["R14_HISTORICAL_TASK_WORKPLAN"]
).resolve()
historical_commit=pathlib.Path(
    env["R14_HISTORICAL_BACKUP_COMMIT"]
).resolve()

for path in (
    source_wave,workplan,backup_commit,historical_workplan,historical_commit
):
    if not path.exists():
        raise RuntimeError(f"lineage artifact missing: {path}")

lineage_docs={
    "source_wave":obj(source_wave),
    "workplan":obj(workplan),
    "backup_commit":obj(backup_commit),
    "historical_workplan":obj(historical_workplan),
    "historical_commit":obj(historical_commit),
}

target_id=str(lineage_docs["source_wave"].get("target_id"))
cycle_id=str(lineage_docs["source_wave"].get("cycle_id"))
run_id=str(lineage_docs["source_wave"].get("run_id"))
current_roots=root_ids(lineage_docs["backup_commit"])
if len(current_roots)!=10:
    raise RuntimeError(f"current continuation root count={len(current_roots)}")

# Gather lineage SHA/path references.
lineage_shas=Counter()
lineage_paths=defaultdict(list)
for label,doc in lineage_docs.items():
    for row in walk(doc):
        if not isinstance(row,dict):
            continue
        for key,value in row.items():
            if isinstance(value,str) and re.fullmatch(r"[0-9a-f]{64}",value):
                lineage_shas[value]+=1
            if isinstance(value,str) and (
                "/" in value
                and (
                    value.endswith(".json")
                    or "feature" in key.lower()
                    or "packing" in key.lower()
                )
            ):
                lineage_paths[value].append(label)

# Prior real CLI/env mentions.
mention_patterns=(
    re.compile(
        r"--packing-feature-artifact(?:=|\s+)"
        r"(?P<path>'[^']+'|\"[^\"]+\"|\S+)"
    ),
    re.compile(
        r"(?:PACKING_FEATURE_ARTIFACT|R14_PACKING_FEATURE_ARTIFACT)="
        r"(?P<path>'[^']+'|\"[^\"]+\"|\S+)"
    ),
)
mention_evidence=defaultdict(list)
for root in (P/"outputs"/"diagnostics",P/"scripts"):
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in {
            ".txt",".log",".env",".sh",".json",".out"
        }:
            continue
        try:
            if path.stat().st_size>8_000_000:
                continue
            text=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        for pat in mention_patterns:
            for match in pat.finditer(text):
                raw=match.group("path").strip().strip("'\"")
                p=pathlib.Path(raw)
                if p.is_absolute() and p.exists():
                    mention_evidence[str(p.resolve())].append(
                        str(path.resolve())
                    )

# Exact contract scan.
candidate_rows=[]
seen=set()
for scan_root in (P/"cache",P/"data",P/"outputs"):
    if not scan_root.exists():
        continue
    for path in scan_root.rglob("*.json"):
        path=path.resolve()
        if path in seen:
            continue
        seen.add(path)
        try:
            if path.stat().st_size>50_000_000:
                continue
            d=json.loads(path.read_text(encoding="utf-8"))
        except Exception:
            continue
        if not isinstance(d,dict) or d.get("contract")!=required_contract:
            continue

        file_sha=sha(path)
        stem_is_sha=bool(re.fullmatch(r"[0-9a-f]{64}",path.stem))
        content_addressed_exact=(not stem_is_sha) or path.stem==file_sha

        roots=root_ids(d)
        targets={
            str(x) for x in recursive_values(d,"target_id")
            if x is not None
        }
        cycles={
            str(x) for x in recursive_values(d,"cycle_id")
            if x is not None
        }
        runs={
            str(x) for x in recursive_values(d,"run_id")
            if x is not None
        }

        target_ok=(not targets) or targets=={target_id}
        cycle_ok=(not cycles) or cycles=={cycle_id}
        run_ok=(not runs) or runs=={run_id}
        root_exact=(roots==current_roots)
        root_covers=(bool(roots) and current_roots<=roots)
        root_subset=(bool(roots) and roots<=current_roots)

        lineage_sha_hits=(
            lineage_shas.get(path.stem,0)
            +lineage_shas.get(file_sha,0)
        )
        path_labels=[]
        for raw,labels in lineage_paths.items():
            try:
                if pathlib.Path(raw).resolve()==path:
                    path_labels.extend(labels)
            except Exception:
                pass
        mentions=mention_evidence.get(str(path),[])

        score=0
        score += 200 if content_addressed_exact else -500
        score += 80 if target_ok else -500
        score += 40 if cycle_ok else -200
        score += 40 if run_ok else -200
        score += 100 if root_exact else (60 if root_covers else (15 if root_subset else 0))
        score += 60*min(lineage_sha_hits,3)
        score += 100 if path_labels else 0
        score += 120 if mentions else 0

        candidate_rows.append({
            "path":str(path),
            "file_sha256":file_sha,
            "path_stem":path.stem,
            "content_addressed_exact":content_addressed_exact,
            "target_values":sorted(targets),
            "cycle_values":sorted(cycles),
            "run_values":sorted(runs),
            "root_ids":sorted(roots),
            "root_count":len(roots),
            "target_ok":target_ok,
            "cycle_ok":cycle_ok,
            "run_ok":run_ok,
            "root_exact":root_exact,
            "root_covers":root_covers,
            "root_subset":root_subset,
            "lineage_sha_hits":lineage_sha_hits,
            "lineage_path_labels":sorted(set(path_labels)),
            "prior_mention_count":len(mentions),
            "prior_mention_sources":sorted(set(mentions))[:20],
            "score":score,
        })

candidate_rows.sort(key=lambda x:(-x["score"],x["path"]))

eligible=[
    row for row in candidate_rows
    if row["content_addressed_exact"]
    and row["target_ok"]
    and row["cycle_ok"]
    and row["run_ok"]
]
strong=[
    row for row in eligible
    if (
        row["root_exact"]
        or row["root_covers"]
        or row["lineage_sha_hits"]>0
        or bool(row["lineage_path_labels"])
        or row["prior_mention_count"]>0
    )
]

selected=None
resolution_method="NOT_UNIQUELY_RESOLVED"
if len(strong)==1:
    selected=strong[0]
    resolution_method="UNIQUE_PARAMETER_PRECISE_CONTRACT_AND_LINEAGE_CANDIDATE"
elif len(eligible)==1:
    selected=eligible[0]
    resolution_method="UNIQUE_PARAMETER_PRECISE_CONTRACT_COMPATIBLE_PROJECT_ARTIFACT"
else:
    mentioned=[row for row in eligible if row["prior_mention_count"]>0]
    if len(mentioned)==1:
        selected=mentioned[0]
        resolution_method="UNIQUE_PARAMETER_PRECISE_CONTRACT_PRIOR_REAL_USAGE"

resolved=selected is not None

env_path=OUT/"r46_r14_packing_feature.env"
if resolved:
    env_path.write_text(
        "R14_PACKING_FEATURE_ARTIFACT="
        +shlex.quote(selected["path"])+"\n"
        +"R14_PACKING_FEATURE_ARTIFACT_SHA256="
        +shlex.quote(selected["file_sha256"])+"\n"
        +"R14_PACKING_FEATURE_CONTRACT="
        +shlex.quote(required_contract)+"\n",
        encoding="utf-8",
    )
else:
    env_path.write_text(
        "R14_PACKING_FEATURE_ARTIFACT_UNRESOLVED=true\n",
        encoding="utf-8",
    )

report={
    "contract":"r46-r14-r2-r1-r2-parameter-precise-packing-feature-resolution-v1",
    "audit_mode":"PARAMETER_PRECISE_STATIC_DATAFLOW_AND_EXACT_CONTRACT_PROVENANCE_SCAN",
    "runner_helper_call":helper_call,
    "helper_parameter_names":param_names,
    "helper_parameter_tainted_names":sorted(tainted),
    "parameter_specific_loader_count":len(parameter_loader_calls),
    "parameter_specific_loader":loader,
    "required_contract":required_contract,
    "current_root_count":len(current_roots),
    "current_root_ids":sorted(current_roots),
    "target_id":target_id,
    "cycle_id":cycle_id,
    "run_id":run_id,
    "contract_candidate_count":len(candidate_rows),
    "eligible_candidate_count":len(eligible),
    "strong_candidate_count":len(strong),
    "candidate_rows":candidate_rows,
    "resolution_method":resolution_method,
    "packing_feature_artifact_resolved":resolved,
    "selected_candidate":selected,
    "packing_feature_env":str(env_path),
    "source_modified":False,
    "production_cache_modified":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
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

print("PARAMETER_SPECIFIC_LOADER_COUNT="+str(d["parameter_specific_loader_count"]))
print("REQUIRED_CONTRACT="+d["required_contract"])
print(
    "HELPER_PARAMETER_TAINTED_NAMES="
    +",".join(d["helper_parameter_tainted_names"])
)
loader=d["parameter_specific_loader"]
print("PACKING_FEATURE_LOADER_LINE="+str(loader["line"]))
print("PACKING_FEATURE_LOADER_PATH_EXPR="+loader["path_expr"])
print("PACKING_FEATURE_LOADER_CONTRACT_EXPR="+loader["contract_expr"])
print("PACKING_FEATURE_LOADER_CONTRACT_SOURCE="+str(loader["contract_source"]))
print("CURRENT_ROOT_COUNT="+str(d["current_root_count"]))
print("CONTRACT_CANDIDATE_COUNT="+str(d["contract_candidate_count"]))
print("ELIGIBLE_CANDIDATE_COUNT="+str(d["eligible_candidate_count"]))
print("STRONG_CANDIDATE_COUNT="+str(d["strong_candidate_count"]))
print("RESOLUTION_METHOD="+d["resolution_method"])
print(
    "PACKING_FEATURE_ARTIFACT_RESOLVED="
    +str(bool(d["packing_feature_artifact_resolved"])).lower()
)

selected=d.get("selected_candidate")
if isinstance(selected,dict):
    print("PACKING_FEATURE_ARTIFACT="+selected["path"])
    print("PACKING_FEATURE_ARTIFACT_SHA256="+selected["file_sha256"])
    print("PACKING_FEATURE_ROOT_COUNT="+str(selected["root_count"]))
    print("PACKING_FEATURE_ROOT_EXACT="+str(bool(selected["root_exact"])).lower())
    print("PACKING_FEATURE_ROOT_COVERS="+str(bool(selected["root_covers"])).lower())
    print("PACKING_FEATURE_LINEAGE_SHA_HITS="+str(selected["lineage_sha_hits"]))
    print("PACKING_FEATURE_PRIOR_MENTION_COUNT="+str(selected["prior_mention_count"]))
else:
    for row in d["candidate_rows"][:5]:
        print(
            "TOP_CANDIDATE "
            f"score={row['score']} path={row['path']} "
            f"sha={row['file_sha256']} "
            f"root_count={row['root_count']} "
            f"root_exact={str(bool(row['root_exact'])).lower()} "
            f"root_covers={str(bool(row['root_covers'])).lower()} "
            f"target_ok={str(bool(row['target_ok'])).lower()} "
            f"lineage_sha_hits={row['lineage_sha_hits']} "
            f"prior_mentions={row['prior_mention_count']}"
        )
PY

RESOLVED="$(
  grep '^PACKING_FEATURE_ARTIFACT_RESOLVED=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$RESOLVED" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R2_R1_R2_PACKING_FEATURE_PARAMETER_LOADER_AND_ARTIFACT_EXACTLY_RESOLVED"
  else
    echo "CLASSIFICATION=R46_R14_R2_R1_R2_PACKING_FEATURE_CONTRACT_PROVEN_ARTIFACT_NOT_UNIQUELY_RESOLVED"
  fi

  echo "AUDIT_MODE=PARAMETER_PRECISE_STATIC_DATAFLOW_AND_EXACT_CONTRACT_PROVENANCE_SCAN"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(PARAMETER_SPECIFIC_LOADER_COUNT|REQUIRED_CONTRACT|HELPER_PARAMETER_TAINTED_NAMES|PACKING_FEATURE_LOADER_LINE|PACKING_FEATURE_LOADER_PATH_EXPR|PACKING_FEATURE_LOADER_CONTRACT_EXPR|PACKING_FEATURE_LOADER_CONTRACT_SOURCE|CURRENT_ROOT_COUNT|CONTRACT_CANDIDATE_COUNT|ELIGIBLE_CANDIDATE_COUNT|STRONG_CANDIDATE_COUNT|RESOLUTION_METHOD|PACKING_FEATURE_ARTIFACT_RESOLVED|PACKING_FEATURE_ARTIFACT|PACKING_FEATURE_ARTIFACT_SHA256|PACKING_FEATURE_ROOT_COUNT|PACKING_FEATURE_ROOT_EXACT|PACKING_FEATURE_ROOT_COVERS|PACKING_FEATURE_LINEAGE_SHA_HITS|PACKING_FEATURE_PRIOR_MENTION_COUNT|TOP_CANDIDATE)' \
    "$DETAILS" || true

  if [ "$RESOLVED" = "true" ]; then
    echo "R46_R14_PACKING_FEATURE_ARTIFACT_READY=true"
    echo "NEXT=R46_R14_R2_R2_RESUME_FULL_RUNTIME_FREEZE_WITH_RESOLVED_PACKING_FEATURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R1_R2_STATUS=PASS"
  else
    echo "R46_R14_PACKING_FEATURE_ARTIFACT_READY=false"
    echo "NEXT=R46_R14_R2_R1_R3_READ_ONLY_AUDIT_PACKING_FEATURE_GENERATOR_PROVENANCE_OR_TOP_CANDIDATE_DIFF"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R1_R2_STATUS=FAIL"
  fi

  echo "PACKING_FEATURE_ENV=$ENVFILE"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$RESOLVED" = "true" ]
