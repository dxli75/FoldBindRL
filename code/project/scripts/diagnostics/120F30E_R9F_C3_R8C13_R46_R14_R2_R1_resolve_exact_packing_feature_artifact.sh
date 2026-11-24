#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R2_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_resolve_packing_feature_artifact_${STAMP}"
REPORT="$OUT/r46_r14_r2_r1_packing_feature_resolution.json"
DETAILS="$OUT/r46_r14_r2_r1_details.txt"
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

[ -n "${LATEST_R14R1R1:-}" ] && [ -d "$LATEST_R14R1R1" ] \
  || fail 2 "R46_R14_R1_R1_RUN_DIR_NOT_FOUND"

R14_REPORT="$LATEST_R14R1R1/r46_r14_r1_r1_lineage_inventory.json"
R14_ENV="$LATEST_R14R1R1/r46_r14_exact_runner_mapping.env"
CONT_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R14_REPORT" "$R14_ENV" "$CONT_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - "$R14_REPORT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
if not d.get("continuation_runner_input_mapping_ready"):
    raise SystemExit("R14_R1_R1 runner mapping is not ready")
if not d.get("current_binding_exact"):
    raise SystemExit("R14_R1_R1 current binding is not exact")
PY

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R14_REPORT" "$R14_ENV" "$CONT_RUNNER" "$OUT" \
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
RUNNER=pathlib.Path(sys.argv[4]).resolve()
OUT=pathlib.Path(sys.argv[5]).resolve()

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

def walk(x:Any):
    if isinstance(x,dict):
        yield x
        for v in x.values():
            yield from walk(v)
    elif isinstance(x,list):
        for v in x:
            yield from walk(v)

def recursive_strings(x:Any):
    out=[]
    if isinstance(x,str):
        out.append(x)
    elif isinstance(x,dict):
        for v in x.values():
            out.extend(recursive_strings(v))
    elif isinstance(x,list):
        for v in x:
            out.extend(recursive_strings(v))
    return out

def root_ids(doc:Any)->set[str]:
    return {
        str(row["root_id"])
        for row in walk(doc)
        if isinstance(row,dict) and row.get("root_id")
    }

def unique_recursive_values(doc:Any,key:str)->set[str]:
    values=set()
    for row in walk(doc):
        if isinstance(row,dict) and row.get(key) is not None:
            values.add(str(row[key]))
    return values

r14=obj(R14_REPORT)
env=load_env(R14_ENV)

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
        raise RuntimeError(f"R14 lineage artifact missing: {path}")

lineage_docs={
    "source_wave":obj(source_wave),
    "workplan":obj(workplan),
    "backup_commit":obj(backup_commit),
    "historical_workplan":obj(historical_workplan),
    "historical_commit":obj(historical_commit),
}

target_values={
    str(v)
    for d in lineage_docs.values()
    for v in [d.get("target_id")]
    if v is not None
}
if len(target_values)!=1:
    raise RuntimeError(f"target identity ambiguous: {sorted(target_values)}")
target_id=next(iter(target_values))

cycle_values={
    str(v)
    for d in lineage_docs.values()
    for v in [d.get("cycle_id")]
    if v is not None
}
run_values={
    str(v)
    for d in lineage_docs.values()
    for v in [d.get("run_id")]
    if v is not None
}
cycle_id=next(iter(cycle_values)) if len(cycle_values)==1 else None
run_id=next(iter(run_values)) if len(run_values)==1 else None

committed_roots=root_ids(lineage_docs["backup_commit"])
if len(committed_roots)!=10:
    raise RuntimeError(
        f"current backup commit root inventory count={len(committed_roots)}"
    )

runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)

# Locate the exact load_content_addressed call fed by args.packing_feature_artifact.
packing_load_calls=[]
for node in ast.walk(runner_tree):
    if not isinstance(node,ast.Call):
        continue
    try:
        call_src=ast.get_source_segment(runner_source,node) or ast.unparse(node)
    except Exception:
        call_src=""
    if "packing_feature_artifact" not in call_src:
        continue
    func_name=""
    if isinstance(node.func,ast.Name):
        func_name=node.func.id
    elif isinstance(node.func,ast.Attribute):
        func_name=node.func.attr
    if func_name!="load_content_addressed":
        continue
    packing_load_calls.append({
        "line":node.lineno,
        "source":call_src,
        "node":node,
    })

if len(packing_load_calls)!=1:
    raise RuntimeError(
        f"packing-feature load_content_addressed call count={len(packing_load_calls)}"
    )
load_call=packing_load_calls[0]
node=load_call["node"]

if len(node.args)<2:
    raise RuntimeError("packing-feature load call has fewer than two args")
contract_node=node.args[1]
contract_expr=ast.get_source_segment(runner_source,contract_node) or ast.unparse(contract_node)

# Resolve a literal/local/imported string contract without importing the runner.
module_constants={}
for top in runner_tree.body:
    if not isinstance(top,(ast.Assign,ast.AnnAssign)):
        continue
    targets=top.targets if isinstance(top,ast.Assign) else [top.target]
    value_node=top.value
    try:
        value=ast.literal_eval(value_node)
    except Exception:
        continue
    if not isinstance(value,str):
        continue
    for target in targets:
        if isinstance(target,ast.Name):
            module_constants[target.id]=value

imports={}
for top in runner_tree.body:
    if isinstance(top,ast.ImportFrom) and top.module:
        for alias in top.names:
            imports[alias.asname or alias.name]=(top.module,alias.name)

def resolve_imported_constant(module_name,name):
    # Resolve project-local Python modules statically.
    candidate=P/"src"/pathlib.Path(*module_name.split("."))
    py_path=candidate.with_suffix(".py")
    init_path=candidate/"__init__.py"
    source_path=py_path if py_path.exists() else init_path
    if not source_path.exists():
        return None,str(source_path)
    source=source_path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    for top in tree.body:
        if not isinstance(top,(ast.Assign,ast.AnnAssign)):
            continue
        targets=top.targets if isinstance(top,ast.Assign) else [top.target]
        if not any(isinstance(t,ast.Name) and t.id==name for t in targets):
            continue
        try:
            value=ast.literal_eval(top.value)
        except Exception:
            continue
        if isinstance(value,str):
            return value,str(source_path)
    return None,str(source_path)

contract_resolution_source=None
if isinstance(contract_node,ast.Constant) and isinstance(contract_node.value,str):
    required_contract=contract_node.value
    contract_resolution_source="RUNNER_LITERAL"
elif isinstance(contract_node,ast.Name):
    if contract_node.id in module_constants:
        required_contract=module_constants[contract_node.id]
        contract_resolution_source="RUNNER_MODULE_CONSTANT"
    elif contract_node.id in imports:
        module_name,original_name=imports[contract_node.id]
        required_contract,source_path=resolve_imported_constant(
            module_name,original_name
        )
        if required_contract is None:
            raise RuntimeError(
                "cannot statically resolve imported packing feature contract: "
                f"{module_name}.{original_name} source={source_path}"
            )
        contract_resolution_source=(
            "PROJECT_IMPORTED_CONSTANT:"+source_path+":"+original_name
        )
    else:
        raise RuntimeError(
            f"packing feature contract name unresolved: {contract_node.id}"
        )
else:
    raise RuntimeError(
        "unsupported packing feature contract expression: "+contract_expr
    )

# Capture runner usage of the loaded feature collection.
runner_lines=runner_source.splitlines()
usage_excerpts=[]
for idx,line in enumerate(runner_lines,1):
    if any(tok in line for tok in (
        "packing_feature",
        "packing_features",
        "feature_by_root",
        "features_by_root",
    )):
        lo=max(1,idx-4)
        hi=min(len(runner_lines),idx+8)
        usage_excerpts.append({
            "center_line":idx,
            "excerpt":"\n".join(
                f"{n}:{runner_lines[n-1]}"
                for n in range(lo,hi+1)
            ),
        })

# Build strong lineage references: exact 64-hex values and explicit paths in
# the source wave/workplans/commits.
lineage_hex_refs=Counter()
lineage_path_refs=defaultdict(list)
for label,doc in lineage_docs.items():
    for value in recursive_strings(doc):
        if re.fullmatch(r"[0-9a-f]{64}",value):
            lineage_hex_refs[value]+=1
        if "/" in value and (
            value.endswith(".json") or "packing" in value.lower()
        ):
            lineage_path_refs[value].append(label)

# Scan diagnostic text for prior actual CLI/env mentions of the packing feature
# path. This is read-only evidence, not a filename guess.
mention_evidence=defaultdict(list)
mention_patterns=[
    re.compile(
        r"--packing-feature-artifact(?:=|\s+)"
        r"(?P<path>'[^']+'|\"[^\"]+\"|\S+)"
    ),
    re.compile(
        r"(?:PACKING_FEATURE_ARTIFACT|PACKING_FEATURES_ARTIFACT)="
        r"(?P<path>'[^']+'|\"[^\"]+\"|\S+)"
    ),
]
text_suffixes={".txt",".log",".env",".sh",".json",".out"}
diagnostic_root=P/"outputs"/"diagnostics"
if diagnostic_root.exists():
    for path in diagnostic_root.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in text_suffixes:
            continue
        # Keep scan bounded for large binary-ish or huge logs.
        try:
            if path.stat().st_size > 8_000_000:
                continue
            text=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        for pat in mention_patterns:
            for match in pat.finditer(text):
                raw=match.group("path").strip().strip("'\"")
                p=pathlib.Path(raw)
                if p.is_absolute() and p.exists():
                    mention_evidence[str(p.resolve())].append(str(path.resolve()))

# Contract scan. Restrict to project-local JSON files under directories where
# content-addressed artifacts are expected.
scan_roots=[
    P/"cache",
    P/"data",
    P/"outputs",
]
candidate_rows=[]
seen_paths=set()
for scan_root in scan_roots:
    if not scan_root.exists():
        continue
    for path in scan_root.rglob("*.json"):
        path=path.resolve()
        if path in seen_paths:
            continue
        seen_paths.add(path)
        try:
            if path.stat().st_size > 50_000_000:
                continue
            d=json.loads(path.read_text(encoding="utf-8"))
        except Exception:
            continue
        if not isinstance(d,dict):
            continue
        if d.get("contract")!=required_contract:
            continue

        file_sha=sha(path)
        stem_is_sha=bool(re.fullmatch(r"[0-9a-f]{64}",path.stem))
        content_addressed_exact=(not stem_is_sha) or path.stem==file_sha

        roots=root_ids(d)
        targets=unique_recursive_values(d,"target_id")
        cycles=unique_recursive_values(d,"cycle_id")
        runs=unique_recursive_values(d,"run_id")

        target_compatible=(not targets) or targets=={target_id}
        cycle_compatible=(
            cycle_id is None or not cycles or cycles=={cycle_id}
        )
        run_compatible=(
            run_id is None or not runs or runs=={run_id}
        )

        root_exact=(roots==committed_roots)
        root_covers=(committed_roots <= roots)
        root_subset=(bool(roots) and roots <= committed_roots)

        lineage_sha_hits=(
            lineage_hex_refs.get(path.stem,0)
            + lineage_hex_refs.get(file_sha,0)
        )
        mention_sources=mention_evidence.get(str(path),[])

        # Explicit path references from lineage docs.
        lineage_path_hit_labels=[]
        for raw,labels in lineage_path_refs.items():
            try:
                if pathlib.Path(raw).resolve()==path:
                    lineage_path_hit_labels.extend(labels)
            except Exception:
                pass

        score=0
        score += 100 if content_addressed_exact else -100
        score += 40 if target_compatible else -200
        score += 20 if cycle_compatible else -100
        score += 20 if run_compatible else -100
        score += 50 if root_exact else (30 if root_covers else 0)
        score += 35*min(lineage_sha_hits,3)
        score += 60 if mention_sources else 0
        score += 80 if lineage_path_hit_labels else 0

        candidate_rows.append({
            "path":str(path),
            "file_sha256":file_sha,
            "path_stem":path.stem,
            "content_addressed_exact":content_addressed_exact,
            "target_values":sorted(targets),
            "cycle_values":sorted(cycles),
            "run_values":sorted(runs),
            "root_count":len(roots),
            "root_exact":root_exact,
            "root_covers_committed_roots":root_covers,
            "root_subset_of_committed_roots":root_subset,
            "target_compatible":target_compatible,
            "cycle_compatible":cycle_compatible,
            "run_compatible":run_compatible,
            "lineage_sha_hit_count":lineage_sha_hits,
            "lineage_path_hit_labels":sorted(set(lineage_path_hit_labels)),
            "prior_cli_or_env_mention_count":len(mention_sources),
            "prior_cli_or_env_mention_sources":sorted(set(mention_sources))[:30],
            "score":score,
        })

candidate_rows.sort(key=lambda x:(-x["score"],x["path"]))

strong_candidates=[
    row for row in candidate_rows
    if row["content_addressed_exact"]
    and row["target_compatible"]
    and row["cycle_compatible"]
    and row["run_compatible"]
    and (
        row["root_exact"]
        or row["root_covers_committed_roots"]
        or row["lineage_sha_hit_count"]>0
        or row["lineage_path_hit_labels"]
        or row["prior_cli_or_env_mention_count"]>0
    )
]

# If the artifact contract is intrinsically a global feature collection and
# carries no root/target metadata, a unique exact-contract artifact with prior
# CLI evidence is still acceptable.
if len(strong_candidates)!=1:
    mentioned_contract_candidates=[
        row for row in candidate_rows
        if row["content_addressed_exact"]
        and row["target_compatible"]
        and row["cycle_compatible"]
        and row["run_compatible"]
        and row["prior_cli_or_env_mention_count"]>0
    ]
else:
    mentioned_contract_candidates=strong_candidates

if len(strong_candidates)==1:
    selected=strong_candidates[0]
    resolution_method="UNIQUE_STRONG_CONTRACT_LINEAGE_CANDIDATE"
elif len(mentioned_contract_candidates)==1:
    selected=mentioned_contract_candidates[0]
    resolution_method="UNIQUE_PRIOR_CLI_ENV_MENTION_WITH_EXACT_CONTRACT"
elif len(candidate_rows)==1 and all(
    candidate_rows[0][key]
    for key in (
        "content_addressed_exact",
        "target_compatible",
        "cycle_compatible",
        "run_compatible",
    )
):
    selected=candidate_rows[0]
    resolution_method="UNIQUE_PROJECT_ARTIFACT_WITH_EXACT_RUNNER_CONTRACT"
else:
    selected=None
    resolution_method="NOT_UNIQUELY_RESOLVED"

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
    "contract":"r46-r14-r2-r1-packing-feature-artifact-resolution-v1",
    "audit_mode":"READ_ONLY_SOURCE_CONTRACT_AND_PROJECT_ARTIFACT_PROVENANCE_SCAN",
    "target_id":target_id,
    "cycle_id":cycle_id,
    "run_id":run_id,
    "committed_root_ids":sorted(committed_roots),
    "committed_root_count":len(committed_roots),
    "packing_feature_load_call_line":load_call["line"],
    "packing_feature_load_call_source":load_call["source"],
    "packing_feature_contract_expression":contract_expr,
    "packing_feature_contract":required_contract,
    "contract_resolution_source":contract_resolution_source,
    "runner_usage_excerpts":usage_excerpts,
    "lineage_hex_reference_count":sum(lineage_hex_refs.values()),
    "prior_existing_path_mention_count":sum(
        len(v) for v in mention_evidence.values()
    ),
    "contract_candidate_count":len(candidate_rows),
    "strong_candidate_count":len(strong_candidates),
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

print("PACKING_FEATURE_CONTRACT="+d["packing_feature_contract"])
print(
    "CONTRACT_RESOLUTION_SOURCE="
    +d["contract_resolution_source"]
)
print(
    "PACKING_FEATURE_LOAD_CALL_LINE="
    +str(d["packing_feature_load_call_line"])
)
print(
    "CONTRACT_CANDIDATE_COUNT="
    +str(d["contract_candidate_count"])
)
print(
    "STRONG_CANDIDATE_COUNT="
    +str(d["strong_candidate_count"])
)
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
    print(
        "PACKING_FEATURE_ROOT_EXACT="
        +str(bool(selected["root_exact"])).lower()
    )
    print(
        "PACKING_FEATURE_LINEAGE_SHA_HIT_COUNT="
        +str(selected["lineage_sha_hit_count"])
    )
    print(
        "PACKING_FEATURE_PRIOR_MENTION_COUNT="
        +str(selected["prior_cli_or_env_mention_count"])
    )

if not d["packing_feature_artifact_resolved"]:
    for row in d["candidate_rows"][:5]:
        print(
            "TOP_CANDIDATE "
            f"score={row['score']} "
            f"path={row['path']} "
            f"sha={row['file_sha256']} "
            f"root_count={row['root_count']} "
            f"root_exact={str(bool(row['root_exact'])).lower()} "
            f"target_ok={str(bool(row['target_compatible'])).lower()} "
            f"lineage_sha_hits={row['lineage_sha_hit_count']} "
            f"prior_mentions={row['prior_cli_or_env_mention_count']}"
        )
PY

RESOLVED="$(
  grep '^PACKING_FEATURE_ARTIFACT_RESOLVED=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$RESOLVED" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R2_R1_PACKING_FEATURE_ARTIFACT_UNIQUELY_RESOLVED"
  else
    echo "CLASSIFICATION=R46_R14_R2_R1_PACKING_FEATURE_ARTIFACT_NOT_UNIQUELY_RESOLVED"
  fi

  echo "AUDIT_MODE=READ_ONLY_SOURCE_CONTRACT_AND_PROJECT_ARTIFACT_PROVENANCE_SCAN"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(PACKING_FEATURE_CONTRACT|CONTRACT_RESOLUTION_SOURCE|PACKING_FEATURE_LOAD_CALL_LINE|CONTRACT_CANDIDATE_COUNT|STRONG_CANDIDATE_COUNT|RESOLUTION_METHOD|PACKING_FEATURE_ARTIFACT_RESOLVED|PACKING_FEATURE_ARTIFACT|PACKING_FEATURE_ARTIFACT_SHA256|PACKING_FEATURE_ROOT_COUNT|PACKING_FEATURE_ROOT_EXACT|PACKING_FEATURE_LINEAGE_SHA_HIT_COUNT|PACKING_FEATURE_PRIOR_MENTION_COUNT|TOP_CANDIDATE)' \
    "$DETAILS" || true

  if [ "$RESOLVED" = "true" ]; then
    echo "R46_R14_PACKING_FEATURE_ARTIFACT_READY=true"
    echo "NEXT=R46_R14_R2_R2_RESUME_FULL_RUNTIME_FREEZE_WITH_RESOLVED_PACKING_FEATURE_ARTIFACT"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R1_STATUS=PASS"
  else
    echo "R46_R14_PACKING_FEATURE_ARTIFACT_READY=false"
    echo "NEXT=R46_R14_R2_R1_R1_READ_ONLY_AUDIT_TOP_PACKING_FEATURE_CANDIDATES_OR_GENERATION_PROVENANCE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R1_STATUS=FAIL"
  fi

  echo "PACKING_FEATURE_ENV=$ENVFILE"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$RESOLVED" = "true" ]
