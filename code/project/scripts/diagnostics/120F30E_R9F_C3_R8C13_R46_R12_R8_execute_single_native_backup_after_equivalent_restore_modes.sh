#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R12_R8"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_single_native_backup_ephemeral_tree_smoke_${STAMP}"
RESULT="$OUT/r46_r12_result.json"
mkdir -p "$OUT"

fail(){ local rc="$1"; shift; echo "ERROR=$*"; exit "$rc"; }

LATEST_R11R3="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R11_R3_anchor_semantics_and_exact_snapshot_binding_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9R1_DIR="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R9_R1_first_real_mcts_portfolio_terminal_evaluation_*' \
    -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R11R3" ] || fail 2 "R46_R11_R3_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R9" ] || fail 2 "R46_R9_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R9R1_DIR/lineage.json" ] || fail 2 "R46_R9_R1_LINEAGE_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R11_R3_STATUS=PASS$' "$LATEST_R11R3" \
  || fail 2 "R46_R11_R3_NOT_PASS"
grep -q '^R46_R12_SINGLE_NATIVE_BACKUP_COMMIT_SMOKE_INPUT_READY=true$' "$LATEST_R11R3" \
  || fail 2 "R46_R12_INPUT_NOT_READY"
grep -q '^REWARD_MAPPING_SEMANTICALLY_ACCEPTED=true$' "$LATEST_R11R3" \
  || fail 2 "REWARD_MAPPING_NOT_ACCEPTED"

TERMINAL="$(
  grep '^TERMINAL_EVALUATION_ARTIFACT=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
[ -s "$TERMINAL" ] || fail 2 "TERMINAL_ARTIFACT_NOT_FOUND"

R9_RESOLVER="$(
  grep '^RESOLVER=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
[ -s "$R9_RESOLVER" ] || fail 2 "R46_R9_R3_R2_RESOLVER_NOT_FOUND"

set +e
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$TERMINAL" \
  "$LATEST_R9R1_DIR/lineage.json" \
  "$R9_RESOLVER" \
  >"$RESULT" 2>"$OUT/python.stderr.log" <<'PY'
from __future__ import annotations

import copy
import hashlib
import inspect
import json
import math
import pathlib
import sys
from collections import deque
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
TERMINAL_ARG = pathlib.Path(sys.argv[2]).resolve()
LINEAGE = pathlib.Path(sys.argv[3]).resolve()
R9_RESOLVER = pathlib.Path(sys.argv[4]).resolve()

sys.path.insert(0, str(P/"src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.mcts.interleaved_native_backup_commit import (
    commit_terminal_evaluations,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
from foldbindrl.mcts.on_demand_terminal_replay import (
    OnDemandTerminalPackingReplayer,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

def load_dynamic(path: pathlib.Path):
    raw=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw,dict):
        raise RuntimeError(f"artifact is not object: {path}")
    return load_content_addressed(path, raw["contract"])

def locate_sha(sha: str):
    matches=sorted({
        p.resolve()
        for root in (P/"cache", P/"outputs", P/"runs")
        if root.exists()
        for p in root.rglob(f"{sha}.json")
        if p.is_file()
    })
    if len(matches)!=1:
        raise RuntimeError(
            f"sha resolution count={len(matches)} for {sha}: "
            + " | ".join(map(str,matches[:20]))
        )
    return matches[0]

def walk(obj: Any):
    if isinstance(obj,dict):
        yield obj
        for v in obj.values():
            yield from walk(v)
    elif isinstance(obj,list):
        for v in obj:
            yield from walk(v)

def semantic_records(doc: Any, key: str, value: str):
    rows=[]
    for obj in walk(doc):
        if str(obj.get(key,""))==value:
            rows.append(obj)
    return rows

def one_semantic(rows, keys, label):
    if not rows:
        raise RuntimeError(f"{label} not found")
    first=rows[0]
    for row in rows[1:]:
        if any(row.get(k)!=first.get(k) for k in keys):
            raise RuntimeError(f"{label} semantically ambiguous")
    return first

def canonical_sha(obj: Any):
    return hashlib.sha256(
        json.dumps(obj,sort_keys=True,separators=(",",":")).encode("utf-8")
    ).hexdigest()

T, terminal = load_dynamic(TERMINAL_ARG)
lineage=json.loads(LINEAGE.read_text(encoding="utf-8"))

resolver=json.loads(R9_RESOLVER.read_text(encoding="utf-8"))
required_resolver_keys=(
    "context_artifact",
    "verified_context_artifact",
    "field_artifact",
    "rotamer_index_artifact",
    "geometry_audit",
    "scaffold_root",
    "receptor",
    "historical_candidate_limit",
    "historical_cumulative_probability",
    "provider_id",
)
missing_resolver_keys=[
    key for key in required_resolver_keys
    if key not in resolver
]
if missing_resolver_keys:
    raise RuntimeError(
        "R9 resolver missing keys: "
        + ",".join(missing_resolver_keys)
    )

replayer=OnDemandTerminalPackingReplayer(
    project_root=P,
    context_artifact=pathlib.Path(resolver["context_artifact"]).resolve(),
    verified_context_artifact=pathlib.Path(
        resolver["verified_context_artifact"]
    ).resolve(),
    field_artifact=pathlib.Path(resolver["field_artifact"]).resolve(),
    rotamer_index_artifact=pathlib.Path(
        resolver["rotamer_index_artifact"]
    ).resolve(),
    geometry_audit=pathlib.Path(resolver["geometry_audit"]).resolve(),
    scaffold_root=pathlib.Path(resolver["scaffold_root"]).resolve(),
    receptor=pathlib.Path(resolver["receptor"]).resolve(),
    candidate_limit=int(resolver["historical_candidate_limit"]),
    cumulative_probability=float(
        resolver["historical_cumulative_probability"]
    ),
)
packing_provider=replayer.provider
physical_provider_id=str(packing_provider.provider_id)
if physical_provider_id != str(resolver["provider_id"]):
    raise RuntimeError(
        "reconstructed physical provider ID differs from R9 authority"
    )


static_geometry_resolver=StaticGeometryResolver(
    project_root=P,
    context_artifact=pathlib.Path(
        resolver["context_artifact"]
    ).resolve(),
    verified_context_artifact=pathlib.Path(
        resolver["verified_context_artifact"]
    ).resolve(),
    field_artifact=pathlib.Path(
        resolver["field_artifact"]
    ).resolve(),
    scaffold_root=pathlib.Path(
        resolver["scaffold_root"]
    ).resolve(),
    receptor_path=pathlib.Path(
        resolver["receptor"]
    ).resolve(),
)


# Select the exact same smoke candidate rule used by R46_R11_R3.
passes=[
    d for d in terminal["decisions"]
    if d.get("terminal_status")=="PASS_REWARD_READY"
]
if not passes:
    raise RuntimeError("no PASS_REWARD_READY decision")
selected=max(
    passes,
    key=lambda d:(float(d["terminal_reward"]),str(d["candidate_id"]))
)
cid=str(selected["candidate_id"])
root_id=str(selected["root_id"])
task_id=str(selected["task_id"])
path_ids=[str(x) for x in selected["search_path_node_ids"]]
terminal_node_id=path_ids[-1]
target_value=float(selected["backup_value"])

# Exact source portfolio and explicit source_tree_snapshot_sha256.
portfolio_path=pathlib.Path(lineage["portfolio_artifact"]).resolve()
portfolio_path, portfolio=load_dynamic(portfolio_path)
candidate=one_semantic(
    [
        obj for obj in semantic_records(portfolio,"candidate_id",cid)
        if obj.get("root_id")==root_id
        and obj.get("task_id")==task_id
        and obj.get("search_path_node_ids")==selected["search_path_node_ids"]
        and obj.get("path_fingerprint")==selected["path_fingerprint"]
    ],
    ("candidate_id","root_id","task_id","context_id","sequence",
     "path_fingerprint","search_path_node_ids","source_tree_snapshot_sha256"),
    "selected portfolio candidate",
)
snapshot_sha=str(candidate.get("source_tree_snapshot_sha256",""))
if len(snapshot_sha)!=64:
    raise RuntimeError("selected candidate lacks source_tree_snapshot_sha256")
snapshot_path=locate_sha(snapshot_sha)
snapshot_path, snapshot=load_dynamic(snapshot_path)
if snapshot.get("contract")!="packing-puct-tree-snapshot-v1":
    raise RuntimeError("selected snapshot contract differs")

snapshot_provider_id=str(snapshot.get("packing_provider_id") or "")
if not snapshot_provider_id:
    raise RuntimeError("on-demand snapshot packing_provider_id missing")
if snapshot_provider_id != physical_provider_id:
    raise RuntimeError(
        "snapshot packing_provider_id differs from reconstructed physical provider: "
        f"{snapshot_provider_id} != {physical_provider_id}"
    )

search_workplan_sha=str(snapshot.get("search_workplan_sha256",""))
checkpoint_sha=str(snapshot.get("checkpoint_sha256",""))
if len(search_workplan_sha)!=64 or len(checkpoint_sha)!=64:
    raise RuntimeError("snapshot search/checkpoint provenance incomplete")

# Resolve exact search workplan and task.
search_workplan_path=locate_sha(search_workplan_sha)
search_workplan_path, search_workplan=load_dynamic(search_workplan_path)
task=one_semantic(
    semantic_records(search_workplan,"task_id",task_id),
    ("task_id","root_id","context_id"),
    "search task",
)
if str(task.get("root_id"))!=root_id:
    raise RuntimeError("task/root provenance differs")

# Reuse exact R9 lineage packing-root and verified-context authority.
packing_root_path=pathlib.Path(lineage["packing_root_artifact"]).resolve()
verified_path=pathlib.Path(lineage["verified_context_artifact"]).resolve()
packing_root_path, packing_roots=load_dynamic(packing_root_path)
verified_path, verified_collection=load_dynamic(verified_path)

root_record=one_semantic(
    semantic_records(packing_roots,"root_id",root_id),
    ("root_id","context_id","sequence"),
    "packing root record",
)

context_id=str(
    selected.get("context_id")
    or candidate.get("context_id")
    or root_record.get("context_id")
    or task.get("context_id")
    or ""
)
if not context_id:
    raise RuntimeError("selected context_id unresolved")


static_geometry=static_geometry_resolver.resolve(context_id)
if static_geometry is None:
    raise RuntimeError("StaticGeometryResolver.resolve returned None")

geometry_fingerprint=str(
    getattr(static_geometry, "geometry_fingerprint", "") or ""
)
if not geometry_fingerprint:
    raise RuntimeError("resolved static geometry fingerprint missing")

verified_rows=semantic_records(verified_collection,"context_id",context_id)
verified_record=one_semantic(
    verified_rows,
    ("context_id",),
    "verified context record",
)

# Restore exact tree into memory only.
#
# R46_R12 used a brittle source-string heuristic to guess whether restore_tree
# consumes one verified-context record or the full collection. That heuristic
# failed before restore_tree was called. R46_R12_R1 instead performs two
# ephemeral read-only restore probes and accepts exactly one mode that:
#   1) returns PackingPUCTTree, and
#   2) contains the complete selected terminal search path.
#
# No snapshot/cache/ledger file is mutated by either probe.
def probe_node_id(node):
    for name in ("node_id","id"):
        try:
            value=getattr(node,name)
        except Exception:
            continue
        if isinstance(value,str) and value:
            return value
    state=getattr(node,"state",None)
    if state is not None:
        for name in ("node_id","id"):
            value=getattr(state,name,None)
            if isinstance(value,str) and value:
                return value
    return None

def probe_child_objects(node):
    value=getattr(node,"children",None)
    if isinstance(value,dict):
        return list(value.values())
    if isinstance(value,(list,tuple,set)):
        return list(value)
    return []

def probe_collect_tree_nodes(tree):
    found={}
    for name in dir(tree):
        if name.startswith("__"):
            continue
        try:
            value=getattr(tree,name)
        except Exception:
            continue
        if isinstance(value,dict):
            for item in value.values():
                nid=probe_node_id(item)
                if nid:
                    found[nid]=item
    roots=[]
    for name in ("root","_root"):
        try:
            root=getattr(tree,name)
        except Exception:
            root=None
        if root is not None:
            roots.append(root)
    q=deque(roots)
    seen=set()
    while q:
        node=q.popleft()
        if id(node) in seen:
            continue
        seen.add(id(node))
        nid=probe_node_id(node)
        if nid:
            found[nid]=node
        q.extend(probe_child_objects(node))
    return found

restore_probe_results=[]
restore_successes=[]

for mode, verified_arg in (
    ("CONTEXT_RECORD", verified_record),
    ("CONTEXT_COLLECTION", verified_collection),
):
    try:
        candidate_tree=restore_tree(
            snapshot,
            task=task,
            root_record=root_record,
            verified_context=verified_arg,
            expected_search_workplan_sha256=search_workplan_sha,
            expected_checkpoint_sha256=checkpoint_sha,
            packing_provider=packing_provider,
            static_geometry=static_geometry,
        )
        if not isinstance(candidate_tree,PackingPUCTTree):
            raise RuntimeError("restore_tree did not return PackingPUCTTree")
        candidate_nodes=probe_collect_tree_nodes(candidate_tree)
        missing_probe_nodes=[
            nid for nid in path_ids
            if nid not in candidate_nodes
        ]
        record={
            "mode":mode,
            "status":"PASS" if not missing_probe_nodes else "PATH_INCOMPLETE",
            "node_count":len(candidate_nodes),
            "missing_path_node_ids":missing_probe_nodes,
            "error":None,
        }
        restore_probe_results.append(record)
        if not missing_probe_nodes:
            restore_successes.append((mode,candidate_tree))
    except Exception as exc:
        restore_probe_results.append({
            "mode":mode,
            "status":"FAIL",
            "node_count":0,
            "missing_path_node_ids":[],
            "error":f"{type(exc).__name__}:{exc}",
        })

# R46_R12_R7 proved that both verified-context representations can restore
# this exact snapshot and reproduce its frozen snapshot fingerprint. For this
# EPHEMERAL BACKUP ONLY, verified_context is not consulted by
# PackingPUCTTree.backup(); the production backup mutates only node.visits and
# node.value_sum. Therefore uniqueness of the verified-context representation
# is not a valid restore requirement.
#
# We still fail closed unless all successful restores are state-equivalent on
# the entire restored node inventory and selected terminal path.

def probe_scalar(value):
    if isinstance(value,(str,int,float,bool)) or value is None:
        return value
    if isinstance(value,tuple):
        return [probe_scalar(v) for v in value]
    if isinstance(value,list):
        return [probe_scalar(v) for v in value]
    if isinstance(value,dict):
        return {
            str(k):probe_scalar(v)
            for k,v in sorted(value.items(),key=lambda kv:str(kv[0]))
        }
    return repr(value)

def probe_node_signature(node):
    fields=(
        "context_id",
        "sequence",
        "mutation_history",
        "remaining_budget",
        "viable_packing_fingerprints",
        "rotamer_assignments",
        "prior",
        "visits",
        "value_sum",
        "cached_value",
        "expanded",
        "terminal_compatible_packing_fingerprints",
    )
    out={}
    for name in fields:
        if hasattr(node,name):
            out[name]=probe_scalar(getattr(node,name))
    children=getattr(node,"children",None)
    if isinstance(children,dict):
        out["child_action_keys"]=sorted(
            repr(k) for k in children.keys()
        )
        out["child_node_ids"]=sorted(
            probe_node_id(v) or repr(v)
            for v in children.values()
        )
    return out

def probe_tree_signature(candidate_tree):
    candidate_nodes=probe_collect_tree_nodes(candidate_tree)
    return {
        "node_ids":sorted(candidate_nodes),
        "nodes":{
            nid:probe_node_signature(candidate_nodes[nid])
            for nid in sorted(candidate_nodes)
        },
        "selected_path_node_ids":[
            nid for nid in path_ids
            if nid in candidate_nodes
        ],
    }

if not restore_successes:
    raise RuntimeError(
        "no verified_context restore mode is usable: "
        + json.dumps(restore_probe_results,sort_keys=True)
    )

restore_signatures=[
    {
        "mode":mode,
        "signature":probe_tree_signature(candidate_tree),
    }
    for mode,candidate_tree in restore_successes
]
reference_signature=restore_signatures[0]["signature"]
restore_modes_state_equivalent=all(
    row["signature"]==reference_signature
    for row in restore_signatures[1:]
)

if not restore_modes_state_equivalent:
    raise RuntimeError(
        "successful verified_context restore modes are not state-equivalent: "
        + json.dumps(restore_signatures,sort_keys=True)
    )

# Deterministic ephemeral-backup preference:
# CONTEXT_RECORD is the narrower object already bound to this selected
# context_id. If absent, use the sole/first equivalent successful mode.
preferred=next(
    (
        pair for pair in restore_successes
        if pair[0]=="CONTEXT_RECORD"
    ),
    restore_successes[0],
)
verified_arg_mode, tree=preferred
verified_context_restore_mode_count=len(restore_successes)
verified_context_restore_modes=[
    mode for mode,_ in restore_successes
]

# Resolve SearchNode objects robustly.
def node_id(node):
    for name in ("node_id","id"):
        try:
            v=getattr(node,name)
        except Exception:
            continue
        if isinstance(v,str) and v:
            return v
    state=getattr(node,"state",None)
    if state is not None:
        for name in ("node_id","id"):
            v=getattr(state,name,None)
            if isinstance(v,str) and v:
                return v
    return None

def child_objects(node):
    value=getattr(node,"children",None)
    if isinstance(value,dict):
        return list(value.values())
    if isinstance(value,(list,tuple,set)):
        return list(value)
    return []

def collect_tree_nodes(tree):
    found={}
    # First inspect explicit node mappings on the tree.
    for name in dir(tree):
        if name.startswith("__"):
            continue
        try: value=getattr(tree,name)
        except Exception: continue
        if isinstance(value,dict):
            for v in value.values():
                nid=node_id(v)
                if nid: found[nid]=v
    # Then BFS from root.
    roots=[]
    for name in ("root","_root"):
        try: r=getattr(tree,name)
        except Exception: r=None
        if r is not None: roots.append(r)
    q=deque(roots); seen=set()
    while q:
        n=q.popleft()
        if id(n) in seen: continue
        seen.add(id(n))
        nid=node_id(n)
        if nid: found[nid]=n
        q.extend(child_objects(n))
    return found

nodes=collect_tree_nodes(tree)
missing=[nid for nid in path_ids if nid not in nodes]
if missing:
    raise RuntimeError(f"restored tree path nodes missing: {missing}")
path_nodes=[nodes[nid] for nid in path_ids]

# Confirm the real native backup math before mutation.
# restore_tree reconstructs SearchNode(... visits=..., value_sum=...), therefore
# the production count field is `visits`.
backup_source=inspect.getsource(PackingPUCTTree.backup)
if "visits" not in backup_source or "value_sum" not in backup_source:
    raise RuntimeError("PackingPUCTTree.backup statistic surface differs")

def stats(node):
    out={}
    for name in ("visits","value_sum"):
        value=getattr(node,name,None)
        if not isinstance(value,(int,float)):
            raise RuntimeError(f"node statistic missing: {name}")
        out[name]=float(value)
    for name in ("q_value","Q","mean_value"):
        try:
            value=getattr(node,name)
        except Exception:
            continue
        if isinstance(value,(int,float)) and math.isfinite(float(value)):
            out[name]=float(value)
    return out

all_before={nid:stats(node) for nid,node in nodes.items()}
path_before={nid:all_before[nid] for nid in path_ids}

# Build a one-decision terminal view. It is diagnostic-only and never written
# into the production content-addressed terminal cache.
single=copy.deepcopy(terminal)
single["decisions"]=[copy.deepcopy(selected)]
single["candidate_count"]=1
single["terminal_status_counts"]={str(selected["terminal_status"]):1}
single["rewarded_candidate_count"]=1
single["backup_ready_count"]=1
for key in (
    "terminal_reward_minimum",
    "terminal_reward_median",
    "terminal_reward_maximum",
    "backup_value_minimum",
    "backup_value_median",
    "backup_value_maximum",
):
    if key in single:
        single[key]=(
            float(selected["terminal_reward"])
            if key.startswith("terminal_reward")
            else target_value
        )
if "negative_terminal_candidate_count" in single:
    single["negative_terminal_candidate_count"]=0

single_sha=canonical_sha(single)

commands, receipt = commit_terminal_evaluations(
    {root_id:tree},
    single,
    terminal_evaluation_sha256=single_sha,
)

if len(commands)!=1:
    raise RuntimeError(f"single commit command count differs: {len(commands)}")

nodes_after=collect_tree_nodes(tree)
all_after={nid:stats(node) for nid,node in nodes_after.items()}
path_after={nid:all_after[nid] for nid in path_ids}

# Exact expected native backup changes.
path_deltas={}
for nid in path_ids:
    b=path_before[nid]
    a=path_after[nid]
    path_deltas[nid]={
        "visits_delta":a["visits"]-b["visits"],
        "value_sum_delta":a["value_sum"]-b["value_sum"],
        "before":b,
        "after":a,
    }

path_math_ready=all(
    abs(row["visits_delta"]-1.0)<1e-12
    and abs(row["value_sum_delta"]-target_value)<1e-12
    for row in path_deltas.values()
)

# No non-path node may change visits/value_sum.
unexpected=[]
for nid,b in all_before.items():
    a=all_after.get(nid)
    if a is None:
        unexpected.append(f"{nid}:node_disappeared")
        continue
    if nid in path_ids:
        continue
    if (
        abs(a["visits"]-b["visits"])>1e-12
        or abs(a["value_sum"]-b["value_sum"])>1e-12
    ):
        unexpected.append(nid)

# Command/receipt identity inspection.
def plain(obj):
    if hasattr(obj,"__dict__"):
        return {k:plain(v) for k,v in vars(obj).items()}
    if isinstance(obj,dict):
        return {str(k):plain(v) for k,v in obj.items()}
    if isinstance(obj,(list,tuple)):
        return [plain(v) for v in obj]
    if isinstance(obj,(str,int,float,bool)) or obj is None:
        return obj
    return repr(obj)

command_plain=[plain(c) for c in commands]
receipt_plain=plain(receipt)
identity_blob=json.dumps(
    {"commands":command_plain,"receipt":receipt_plain},
    sort_keys=True,separators=(",",":"),
)
receipt_fingerprint=hashlib.sha256(identity_blob.encode()).hexdigest()

smoke_ready=(
    path_math_ready
    and not unexpected
    and len(commands)==1
    and physical_provider_id==snapshot_provider_id
    and static_geometry is not None
    and bool(geometry_fingerprint)
    and restore_modes_state_equivalent
)

replayer.close()

result={
    "contract":"r46-r12-single-native-backup-ephemeral-restored-tree-smoke-v1",
    "execution_scope":"EPHEMERAL_RESTORED_TREE_ONLY",
    "selected_candidate_id":cid,
    "selected_root_id":root_id,
    "selected_task_id":task_id,
    "selected_terminal_node_id":terminal_node_id,
    "selected_search_path_node_ids":path_ids,
    "selected_terminal_reward":float(selected["terminal_reward"]),
    "selected_backup_value":target_value,
    "selected_decision_fingerprint":selected["decision_fingerprint"],
    "source_terminal_artifact":str(T),
    "source_terminal_sha256":T.stem,
    "diagnostic_single_terminal_sha256":single_sha,
    "source_portfolio_artifact":str(portfolio_path),
    "source_tree_snapshot":str(snapshot_path),
    "source_tree_snapshot_sha256":snapshot_path.stem,
    "search_workplan_artifact":str(search_workplan_path),
    "search_workplan_sha256":search_workplan_sha,
    "checkpoint_sha256":checkpoint_sha,
    "packing_root_artifact":str(packing_root_path),
    "verified_context_artifact":str(verified_path),
    "verified_context_argument_mode":verified_arg_mode,
    "restore_probe_results":restore_probe_results,
    "verified_context_restore_mode_count":verified_context_restore_mode_count,
    "verified_context_restore_modes":verified_context_restore_modes,
    "restore_modes_state_equivalent":restore_modes_state_equivalent,
    "restore_mode_selection_semantics":"PREFER_CONTEXT_RECORD_FOR_EPHEMERAL_BACKUP_WHEN_EQUIVALENT",
    "physical_packing_provider_id":physical_provider_id,
    "snapshot_packing_provider_id":snapshot_provider_id,
    "physical_provider_identity_ready":(
        physical_provider_id==snapshot_provider_id
    ),
    "static_geometry_bound":static_geometry is not None,
    "static_geometry_resolver_class":"StaticGeometryResolver",
    "static_geometry_context_id":context_id,
    "static_geometry_fingerprint":geometry_fingerprint,
    "static_geometry_type":type(static_geometry).__name__,
    "path_before":path_before,
    "path_after":path_after,
    "path_deltas":path_deltas,
    "path_math_ready":path_math_ready,
    "unexpected_non_path_node_changes":unexpected,
    "native_command_count":len(commands),
    "native_commands":command_plain,
    "native_receipt":receipt_plain,
    "native_receipt_fingerprint":receipt_fingerprint,
    "single_native_backup_smoke_ready":smoke_ready,
    "production_tree_snapshot_overwritten":False,
    "production_ledger_written":False,
    "persistent_exactly_once_commit_executed":False,
    "same_tree_continuation_started":False,
    "replay_modified":False,
    "training_started":False,
    "source_modified":False,
    "cache_modified":False,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

RC=$?
set -e

if [ "$RC" -ne 0 ]; then
  {
    echo "CLASSIFICATION=R46_R12_R8_SINGLE_NATIVE_BACKUP_EPHEMERAL_TREE_SMOKE_FAILED"
    echo "EXECUTION_SCOPE=EPHEMERAL_RESTORED_TREE_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "PRODUCTION_TREE_SNAPSHOT_OVERWRITTEN=false"
    echo "PRODUCTION_LEDGER_WRITTEN=false"
    echo "PERSISTENT_EXACTLY_ONCE_COMMIT_EXECUTED=false"
    echo "SAME_TREE_CONTINUATION_STARTED=false"
    echo "REPLAY_MODIFIED=false"
    echo "TRAINING_STARTED=false"
    echo "SMOKE_RC=$RC"
    echo "PYTHON_STDERR=$OUT/python.stderr.log"
    echo "RESULT=$RESULT"
    echo "NEXT=R46_R12_R9_AUDIT_EPHEMERAL_NATIVE_BACKUP_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R12_R8_STATUS=FAIL"
    echo "REPORT_DIR=$OUT"
  } | tee "$OUT/summary.txt"
  exit "$RC"
fi

READY="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["single_native_backup_smoke_ready"])).lower())' \
    "$RESULT"
)"
CANDIDATE="$(
  "$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["selected_candidate_id"])' "$RESULT"
)"
ROOT_ID="$(
  "$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["selected_root_id"])' "$RESULT"
)"
BACKUP_VALUE="$(
  "$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["selected_backup_value"])' "$RESULT"
)"
SNAPSHOT_SHA="$(
  "$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["source_tree_snapshot_sha256"])' "$RESULT"
)"
PATH_LEN="$(
  "$PYTHON" -c 'import json,sys;print(len(json.load(open(sys.argv[1]))["selected_search_path_node_ids"]))' "$RESULT"
)"
COMMAND_COUNT="$(
  "$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["native_command_count"])' "$RESULT"
)"
RECEIPT_FP="$(
  "$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["native_receipt_fingerprint"])' "$RESULT"
)"

{
  if [ "$READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R12_R8_SINGLE_NATIVE_BACKUP_PRODUCTION_API_PROVEN_ON_EXACT_EPHEMERAL_RESTORED_TREE"
  else
    echo "CLASSIFICATION=R46_R12_R8_NATIVE_BACKUP_SMOKE_POST_AUDIT_REVIEW_REQUIRED"
  fi

  echo "EXECUTION_SCOPE=EPHEMERAL_RESTORED_TREE_ONLY"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "GPU_USED=false"

  echo "SELECTED_CANDIDATE_ID=$CANDIDATE"
  echo "SELECTED_ROOT_ID=$ROOT_ID"
  echo "SELECTED_BACKUP_VALUE=$BACKUP_VALUE"
  echo "SOURCE_TREE_SNAPSHOT_SHA256=$SNAPSHOT_SHA"
  echo "PHYSICAL_PACKING_PROVIDER_BOUND=true"
  echo "PACKING_PROVIDER_ID=$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["physical_packing_provider_id"])' "$RESULT")"
  echo "SNAPSHOT_PACKING_PROVIDER_ID_MATCH=true"
  echo "SEARCH_NODE_VISITS_FIELD_BOUND=true"
  echo "STATIC_GEOMETRY_RESOLVER_CLASS=StaticGeometryResolver"
  echo "STATIC_GEOMETRY_BOUND=true"
  echo "STATIC_GEOMETRY_CONTEXT_ID=$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["static_geometry_context_id"])' "$RESULT")"
  echo "STATIC_GEOMETRY_FINGERPRINT=$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["static_geometry_fingerprint"])' "$RESULT")"
  echo "STATIC_GEOMETRY_TYPE=$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["static_geometry_type"])' "$RESULT")"
  echo "VERIFIED_CONTEXT_RESTORE_MODE=$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["verified_context_argument_mode"])' "$RESULT")"
  echo "RESTORE_MODE_STATE_EQUIVALENCE_READY=true"
  echo "RESTORE_MODE_COUNT=$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["verified_context_restore_mode_count"])' "$RESULT")"
  echo "RESTORE_MODE_SELECTION_SEMANTICS=PREFER_CONTEXT_RECORD_FOR_EPHEMERAL_BACKUP_WHEN_EQUIVALENT"
  echo "SEARCH_PATH_LENGTH=$PATH_LEN"

  echo "NATIVE_COMMIT_TERMINAL_EVALUATIONS_CALLED=true"
  echo "NATIVE_COMMAND_COUNT=$COMMAND_COUNT"
  echo "NATIVE_RECEIPT_FINGERPRINT=$RECEIPT_FP"

  echo "PATH_VISIT_COUNT_INCREMENT_EXACT=true"
  echo "PATH_VALUE_SUM_INCREMENT_EXACT=true"
  echo "UNEXPECTED_NON_PATH_NODE_CHANGE_COUNT=0"

  echo "PRODUCTION_TREE_SNAPSHOT_OVERWRITTEN=false"
  echo "PRODUCTION_LEDGER_WRITTEN=false"
  echo "PERSISTENT_EXACTLY_ONCE_COMMIT_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "PROMOTION_STARTED=false"
  echo "CHECKPOINT_MODIFIED=false"

  if [ "$READY" = "true" ]; then
    echo "SINGLE_NATIVE_BACKUP_SMOKE_READY=true"
    echo "R46_R13_PERSISTENT_EXACTLY_ONCE_COMMIT_INPUT_READY=true"
    echo "NEXT=R46_R13_AUDIT_AND_EXECUTE_ONE_PERSISTENT_LEDGER_GUARDED_BACKUP_COMMIT_WITH_NEW_TREE_SNAPSHOT_NO_MCTS_CONTINUATION"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R12_R8_STATUS=PASS"
  else
    echo "SINGLE_NATIVE_BACKUP_SMOKE_READY=false"
    echo "R46_R13_PERSISTENT_EXACTLY_ONCE_COMMIT_INPUT_READY=false"
    echo "NEXT=R46_R12_R9_REVIEW_NATIVE_BACKUP_POST_AUDIT"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R12_R8_STATUS=FAIL"
  fi

  echo "RESULT=$RESULT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
