#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R11_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_anchor_zero_reward_and_commit_api_review_${STAMP}"
REPORT="$OUT/r46_r11_r2.json"
DETAILS="$OUT/r46_r11_r2_details.txt"
mkdir -p "$OUT"

fail(){ local rc="$1"; shift; echo "ERROR=$*"; exit "$rc"; }

LATEST_R9="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R11R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R11_R1_exact_reward_formula_and_native_commit_api_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R9" ] || fail 2 "R46_R9_R3_R2_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R11R1" ] || fail 2 "R46_R11_R1_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R9_R3_R2_STATUS=PASS$' "$LATEST_R9" \
  || fail 2 "R46_R9_R3_R2_NOT_PASS"
grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R11_R1_STATUS=PASS$' "$LATEST_R11R1" \
  || fail 2 "R46_R11_R1_NOT_PASS"

TERMINAL="$(
  grep '^TERMINAL_EVALUATION_ARTIFACT=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
ANCHOR="$(
  grep '^ANCHOR_REALIZATION_ARTIFACT=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
[ -s "$TERMINAL" ] || fail 2 "TERMINAL_ARTIFACT_NOT_FOUND"
[ -s "$ANCHOR" ] || fail 2 "ANCHOR_ARTIFACT_NOT_FOUND"

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$TERMINAL" "$ANCHOR" >"$REPORT" <<'PY'
from __future__ import annotations

import ast, dataclasses, hashlib, importlib, inspect, json, math, pathlib, sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
T=pathlib.Path(sys.argv[2]).resolve()
A=pathlib.Path(sys.argv[3]).resolve()
sys.path.insert(0,str(P/"src")); sys.path.insert(0,str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

def load_dynamic(path):
    raw=json.loads(path.read_text())
    return load_content_addressed(path, raw["contract"])

def flatten(prefix,obj,out):
    if isinstance(obj,dict):
        for k,v in obj.items():
            flatten(f"{prefix}.{k}" if prefix else str(k),v,out)
    elif isinstance(obj,list):
        for i,v in enumerate(obj):
            flatten(f"{prefix}[{i}]",v,out)
    elif isinstance(obj,(str,int,float,bool)) or obj is None:
        out.append((prefix,obj))

T,term=load_dynamic(T)
A,anchor=load_dynamic(A)

# ---- exact current reward formula ----
reward_mod=importlib.import_module("foldbindrl.terminal.production_terminal_evaluator")
cfg_cls=getattr(reward_mod,"ProductionTerminalMetricConfig")
cfg=cfg_cls()

def unit(x):
    x=float(x)
    if not math.isfinite(x): raise ValueError(x)
    return min(1.0,max(0.0,x))

def geometric(values,weights,eps):
    total=sum(float(weights[k]) for k in values)
    return math.exp(sum(float(weights[k])*math.log(max(unit(values[k]),eps))
                        for k in values)/total)

complex_weights={
    "interface_confidence":cfg.interface_confidence_weight,
    "interface_local_confidence":cfg.interface_local_confidence_weight,
    "target_patch_coverage":cfg.target_patch_coverage_weight,
    "anchor_realization":cfg.anchor_realization_weight,
    "patch_specificity":cfg.patch_specificity_weight,
    "interface_contact_quality":cfg.interface_contact_quality_weight,
}
outer_weights={
    "complex_interaction_reward":cfg.complex_interaction_reward_weight,
    "sequence_interface_reward":cfg.sequence_interface_reward_weight,
}

pass_rows=[]
for d in term["decisions"]:
    if d.get("terminal_status")!="PASS_REWARD_READY":
        continue
    m=d["terminal_metrics"]
    comps=dict(m["components"])
    seq=float(m["sequence_interface_reward"])
    current_complex=geometric(comps,complex_weights,cfg.numerical_epsilon)
    current_terminal=geometric({
        "complex_interaction_reward":current_complex,
        "sequence_interface_reward":seq,
    },outer_weights,cfg.numerical_epsilon)

    cf=[]
    for a in (0.0,0.25,0.5,0.75,1.0):
        alt=dict(comps); alt["anchor_realization"]=a
        cr=geometric(alt,complex_weights,cfg.numerical_epsilon)
        tr=geometric({
            "complex_interaction_reward":cr,
            "sequence_interface_reward":seq,
        },outer_weights,cfg.numerical_epsilon)
        cf.append({
            "anchor_realization":a,
            "complex_interaction_reward":cr,
            "terminal_reward":tr,
            "backup_value":2*tr-1,
        })
    pass_rows.append({
        "candidate_id":d["candidate_id"],
        "terminal_reward":float(d["terminal_reward"]),
        "backup_value":float(d["backup_value"]),
        "components":comps,
        "sequence_interface_reward":seq,
        "formula_recomputed_complex_interaction_reward":current_complex,
        "formula_recomputed_terminal_reward":current_terminal,
        "counterfactual_anchor":cf,
    })

# ---- inspect actual anchor artifact/results ----
anchor_rows=[]
results=anchor.get("results",[])
if not isinstance(results,list): results=[]
for row in results:
    flat=[]; flatten("",row,flat)
    relevant=[]
    for k,v in flat:
        low=k.lower()
        if any(tok in low for tok in (
            "anchor","realiz","packing","replay","contact","interaction",
            "target","required","matched","expected","observed","weight"
        )):
            relevant.append({"key":k,"value":v})
    anchor_rows.append({
        "candidate_id":row.get("candidate_id"),
        "weighted_anchor_realization":row.get("weighted_anchor_realization"),
        "relevant_fields":relevant,
    })

anchor_source_path=P/"scripts/data/cache_mcts_portfolio_anchor_realization.py"
anchor_source=anchor_source_path.read_text(encoding="utf-8",errors="ignore")
anchor_source_context=[]
lines=anchor_source.splitlines()
for i,line in enumerate(lines,1):
    if "weighted_anchor_realization" in line or "anchor_realization" in line.lower():
        lo=max(1,i-8); hi=min(len(lines),i+14)
        block="\n".join(f"{j}:{lines[j-1]}" for j in range(lo,hi+1))
        anchor_source_context.append({"match_line":i,"context":block})

# ---- exact native commit API, correcting R11_R1 return-annotation mismatch ----
commit_mod=importlib.import_module("foldbindrl.mcts.interleaved_native_backup_commit")
commit_fn=getattr(commit_mod,"commit_terminal_evaluations")
sig=inspect.signature(commit_fn)
params=list(sig.parameters)
commit_param_ready=(
    params==["trees_by_root_id","terminal","terminal_evaluation_sha256"]
    and sig.parameters["terminal_evaluation_sha256"].kind
        is inspect.Parameter.KEYWORD_ONLY
)
commit_source=inspect.getsource(commit_fn)
commit_semantic_ready=(
    "apply_multi_root_native_terminal_microbatch" in commit_source
    and "terminal_evaluation_sha256" in commit_source
)
commit_api_ready=commit_param_ready and commit_semantic_ready

# Find actual tree snapshots only, not generic artifacts that merely contain IDs.
root_ids=sorted({str(d["root_id"]) for d in term["decisions"]})
terminal_nodes={
    str(d["candidate_id"]):str(d["search_path_node_ids"][-1])
    for d in term["decisions"]
}
snapshot_root=P/"cache/interleaved_mcts_tree_snapshots"
snapshot_matches=[]
if snapshot_root.is_dir():
    for path in sorted(snapshot_root.glob("*.json")):
        try:
            raw=json.loads(path.read_text())
        except Exception:
            continue
        text=json.dumps(raw,sort_keys=True)
        roots=[rid for rid in root_ids if rid in text]
        nodes=[cid for cid,nid in terminal_nodes.items() if nid in text]
        if roots or nodes:
            snapshot_matches.append({
                "path":str(path),
                "sha256":path.stem,
                "root_ids":roots,
                "candidate_ids_by_terminal_node":nodes,
                "contract":raw.get("contract"),
                "search_workplan_sha256":raw.get("search_workplan_sha256"),
                "checkpoint_sha256":raw.get("checkpoint_sha256"),
            })

# Classification: no source/reward change yet.
all_anchor_zero=bool(pass_rows) and all(
    float(r["components"]["anchor_realization"])==0.0 for r in pass_rows
)
anchor_zero_is_material=all_anchor_zero and cfg.anchor_realization_weight>0

result={
 "contract":"r46-r11-r2-anchor-zero-reward-and-commit-api-review-v1",
 "audit_mode":"READ_ONLY",
 "terminal_artifact":str(T),
 "anchor_artifact":str(A),
 "production_terminal_config":dataclasses.asdict(cfg),
 "pass_rows":pass_rows,
 "anchor_rows":anchor_rows,
 "anchor_top_level":{
    k:v for k,v in anchor.items()
    if k not in ("results",)
 },
 "anchor_source_path":str(anchor_source_path.relative_to(P)),
 "anchor_source_context":anchor_source_context,
 "all_pass_candidates_anchor_zero":all_anchor_zero,
 "anchor_zero_material_under_geometric_fusion":anchor_zero_is_material,
 "native_commit_signature":str(sig),
 "native_commit_parameter_surface_ready":commit_param_ready,
 "native_commit_semantics_ready":commit_semantic_ready,
 "native_commit_api_ready":commit_api_ready,
 "native_commit_source":commit_source,
 "tree_snapshot_matches":snapshot_matches,
 "tree_snapshot_match_count":len(snapshot_matches),
 "reward_policy_change_recommended_now":False,
 "native_backup_execution_allowed":False,
 "source_modified":False,"cache_modified":False,
 "tree_modified":False,"ledger_modified":False,"native_backup_executed":False,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("ALL_PASS_CANDIDATES_ANCHOR_ZERO="+
      str(bool(d["all_pass_candidates_anchor_zero"])).lower())
print("ANCHOR_ZERO_MATERIAL_UNDER_GEOMETRIC_FUSION="+
      str(bool(d["anchor_zero_material_under_geometric_fusion"])).lower())
print("NATIVE_COMMIT_API_READY="+str(bool(d["native_commit_api_ready"])).lower())
print("NATIVE_COMMIT_SIGNATURE="+str(d["native_commit_signature"]))
print("TREE_SNAPSHOT_MATCH_COUNT="+str(d["tree_snapshot_match_count"]))
for r in d["pass_rows"]:
    print("PASS_BASE candidate_id=%s reward=%.9f backup=%.9f anchor=%s contact=%.9f seq=%.9f patch_cov=%.9f patch_spec=%.9f iface_conf=%.9f local_conf=%.9f"%
          (r["candidate_id"],r["terminal_reward"],r["backup_value"],
           r["components"]["anchor_realization"],
           r["components"]["interface_contact_quality"],
           r["sequence_interface_reward"],
           r["components"]["target_patch_coverage"],
           r["components"]["patch_specificity"],
           r["components"]["interface_confidence"],
           r["components"]["interface_local_confidence"]))
    for x in r["counterfactual_anchor"]:
        print("ANCHOR_COUNTERFACTUAL candidate_id=%s anchor=%.2f complex=%.9f reward=%.9f backup=%.9f"%
              (r["candidate_id"],x["anchor_realization"],
               x["complex_interaction_reward"],x["terminal_reward"],x["backup_value"]))
for r in d["anchor_rows"]:
    print("ANCHOR_RESULT candidate_id=%s weighted_anchor_realization=%s"%
          (r["candidate_id"],r["weighted_anchor_realization"]))
    for f in r["relevant_fields"]:
        print("ANCHOR_FIELD candidate_id=%s key=%s value=%s"%
              (r["candidate_id"],f["key"],f["value"]))
for b in d["anchor_source_context"]:
    print("ANCHOR_SOURCE_BLOCK match_line=%s"%b["match_line"])
    print(b["context"])
for r in d["tree_snapshot_matches"]:
    print("TREE_SNAPSHOT path=%s roots=%s candidates=%s contract=%s search_workplan_sha256=%s checkpoint_sha256=%s"%
          (r["path"],",".join(r["root_ids"]),
           ",".join(r["candidate_ids_by_terminal_node"]),
           r["contract"],r["search_workplan_sha256"],r["checkpoint_sha256"]))
PY

COMMIT_READY="$(grep '^NATIVE_COMMIT_API_READY=' "$DETAILS"|tail -1|cut -d= -f2-)"
ANCHOR_ZERO="$(grep '^ALL_PASS_CANDIDATES_ANCHOR_ZERO=' "$DETAILS"|tail -1|cut -d= -f2-)"

{
 echo "CLASSIFICATION=R46_R11_R2_ANCHOR_ZERO_REWARD_ROOT_CAUSE_AND_NATIVE_COMMIT_API_REVIEWED_READ_ONLY"
 echo "AUDIT_MODE=READ_ONLY"
 echo "SOURCE_MODIFIED=false"
 echo "CACHE_MODIFIED=false"
 echo "TREE_MODIFIED=false"
 echo "LEDGER_MODIFIED=false"
 echo "NATIVE_BACKUP_EXECUTED=false"
 echo "MCTS_CONTINUATION_STARTED=false"
 echo "REPLAY_MODIFIED=false"
 echo "TRAINING_STARTED=false"

 grep -E '^(ALL_PASS_CANDIDATES_ANCHOR_ZERO|ANCHOR_ZERO_MATERIAL_UNDER_GEOMETRIC_FUSION|NATIVE_COMMIT_API_READY|NATIVE_COMMIT_SIGNATURE|TREE_SNAPSHOT_MATCH_COUNT|PASS_BASE|ANCHOR_COUNTERFACTUAL|ANCHOR_RESULT|ANCHOR_FIELD|TREE_SNAPSHOT)' "$DETAILS" || true

 echo "REWARD_POLICY_MODIFIED=false"
 echo "REWARD_POLICY_CHANGE_RECOMMENDED_NOW=false"
 echo "SAFE_TO_EXECUTE_NATIVE_BACKUP_NOW=false"

 if [ "$COMMIT_READY" = true ]; then
   echo "R46_R12_COMMIT_API_ENGINEERING_READY=true"
 else
   echo "R46_R12_COMMIT_API_ENGINEERING_READY=false"
 fi

 if [ "$ANCHOR_ZERO" = true ]; then
   echo "R46_R11_R3_ANCHOR_SEMANTIC_AUDIT_REQUIRED=true"
   echo "NEXT=R46_R11_R3_DECIDE_WHETHER_ZERO_ANCHOR_IS_TRUE_NEGATIVE_SIGNAL_OR_ANCHOR_SCORING_PROVENANCE_BUG_BEFORE_NATIVE_BACKUP"
 else
   echo "R46_R11_R3_ANCHOR_SEMANTIC_AUDIT_REQUIRED=false"
   echo "NEXT=R46_R12_BUILD_SINGLE_NATIVE_BACKUP_COMMIT_SMOKE"
 fi

 echo "STAGE_120F30E_R9F_C3_R8C13_R46_R11_R2_STATUS=PASS"
 echo "REPORT=$REPORT"
 echo "DETAILS=$DETAILS"
 echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
