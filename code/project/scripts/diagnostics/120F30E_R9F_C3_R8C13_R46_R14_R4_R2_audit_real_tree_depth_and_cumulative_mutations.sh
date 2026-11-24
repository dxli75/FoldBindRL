#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_tree_depth_and_cumulative_mutations_${STAMP}"
REPORT="$OUT/r46_r14_r4_r2_tree_depth_mutations.json"
DETAILS="$OUT/r46_r14_r4_r2_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

LATEST_PERSIST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_EXEC="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R2_execute_same_tree_continuation_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_EXEC:-}" ] && [ -d "$LATEST_EXEC" ] \
  || fail 2 "R46_R14_R3_R2_RUN_DIR_NOT_FOUND"

PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"
POST="$LATEST_EXEC/post_execution_audit.json"

for f in "$PERSIST_REPORT" "$POST"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PERSIST_REPORT" "$POST" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import collections
import hashlib
import json
import pathlib
import re
import statistics
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[2]).resolve()
POST=pathlib.Path(sys.argv[3]).resolve()

AA=set("ACDEFGHIKLMNPQRSTVWY")
SEQ_KEY_PRIORITY=(
    "node_sequence",
    "current_sequence",
    "state_sequence",
    "sequence",
    "binder_sequence",
    "amino_acid_sequence",
    "child_sequence",
    "sequence_after",
)
ID_KEY_PRIORITY=(
    "node_id",
    "state_id",
    "tree_node_id",
    "id",
    "key",
)
PARENT_KEY_PRIORITY=(
    "parent_node_id",
    "parent_state_id",
    "parent_id",
    "parent",
)
DEPTH_KEY_PRIORITY=(
    "depth",
    "tree_depth",
    "node_depth",
)
VISIT_KEY_PRIORITY=(
    "visit_count",
    "visits",
    "N",
    "n",
)
TERMINAL_KEY_PRIORITY=(
    "is_terminal",
    "terminal",
    "terminal_flag",
    "terminal_eligible",
)

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def is_seq(value:Any)->bool:
    if not isinstance(value,str):
        return False
    s=value.strip().upper()
    return 5 <= len(s) <= 1000 and set(s) <= AA

def hamming(a:str,b:str):
    if len(a)!=len(b):
        return None
    return sum(x!=y for x,y in zip(a,b))

def flatten_scalars(value:Any, prefix="", depth=0, max_depth=3):
    rows=[]
    if depth>max_depth:
        return rows
    if isinstance(value,dict):
        for key,child in value.items():
            path=f"{prefix}.{key}" if prefix else str(key)
            if isinstance(child,(str,int,float,bool)) or child is None:
                rows.append((path,str(key),child))
            elif isinstance(child,(dict,list)):
                rows.extend(
                    flatten_scalars(
                        child,path,depth+1,max_depth
                    )
                )
    elif isinstance(value,list):
        for idx,child in enumerate(value[:10000]):
            path=f"{prefix}[{idx}]"
            if isinstance(child,(dict,list)):
                rows.extend(
                    flatten_scalars(
                        child,path,depth+1,max_depth
                    )
                )
    return rows

def exact_or_suffix(rows, keys, predicate=lambda x:True, reject_prefixes=()):
    for preferred in keys:
        for path,key,value in rows:
            low_path=path.lower()
            if key==preferred and predicate(value):
                if any(part in low_path for part in reject_prefixes):
                    continue
                return path,value
    for preferred in keys:
        for path,key,value in rows:
            low_path=path.lower()
            if key.lower()==preferred.lower() and predicate(value):
                if any(part in low_path for part in reject_prefixes):
                    continue
                return path,value
    return None,None

def extract_sequence(record):
    rows=flatten_scalars(record,max_depth=4)
    path,value=exact_or_suffix(
        rows,
        SEQ_KEY_PRIORITY,
        predicate=is_seq,
        reject_prefixes=(
            "parent_sequence",
            "root_sequence",
            "reference_sequence",
            "receptor_sequence",
            "target_sequence",
        ),
    )
    if value is not None:
        return path,str(value).strip().upper()

    # Fallback only for a uniquely resolvable sequence-looking scalar whose
    # key/path itself is sequence-like and is not an explicitly parent/root
    # reference.
    candidates=[]
    for path,key,value in rows:
        if not is_seq(value):
            continue
        low=path.lower()
        if "sequence" not in low and key.lower() not in {"seq"}:
            continue
        if any(
            token in low
            for token in (
                "parent_sequence","root_sequence","reference_sequence",
                "receptor_sequence","target_sequence",
            )
        ):
            continue
        candidates.append((path,str(value).strip().upper()))
    unique={value for _,value in candidates}
    if len(unique)==1 and candidates:
        return candidates[0]
    return None,None

def extract_scalar(record, keys, predicate=lambda x:True):
    rows=flatten_scalars(record,max_depth=3)
    return exact_or_suffix(rows,keys,predicate=predicate)

def collection_candidates(document):
    candidates=[]

    def rec(value,path=""):
        if isinstance(value,list):
            if len(value)>=2 and all(isinstance(x,dict) for x in value):
                records=[
                    {
                        "map_key":None,
                        "record":x,
                    }
                    for x in value
                ]
                candidates.append((path or "<root_list>",records))
            for idx,child in enumerate(value):
                if isinstance(child,(dict,list)):
                    rec(child,f"{path}[{idx}]")
        elif isinstance(value,dict):
            mapping_items=[
                (str(key),child)
                for key,child in value.items()
                if isinstance(child,dict)
            ]
            if len(mapping_items)>=2:
                records=[
                    {
                        "map_key":key,
                        "record":child,
                    }
                    for key,child in mapping_items
                ]
                candidates.append((path or "<root_mapping>",records))
            for key,child in value.items():
                if isinstance(child,(dict,list)):
                    rec(child,f"{path}.{key}" if path else str(key))
    rec(document)
    return candidates

def normalize_collection(path,records):
    nodes=[]
    seq_count=0
    id_count=0
    parent_count=0
    depth_count=0
    visit_count=0

    for idx,item in enumerate(records):
        record=item["record"]
        map_key=item["map_key"]

        seq_path,sequence=extract_sequence(record)

        id_path,node_id=extract_scalar(
            record,
            ID_KEY_PRIORITY,
            predicate=lambda x:isinstance(x,(str,int)),
        )
        if node_id is None and map_key is not None:
            node_id=map_key
            id_path="<mapping_key>"

        parent_path,parent_id=extract_scalar(
            record,
            PARENT_KEY_PRIORITY,
            predicate=lambda x:(
                x is None or isinstance(x,(str,int))
            ),
        )

        depth_path,explicit_depth=extract_scalar(
            record,
            DEPTH_KEY_PRIORITY,
            predicate=lambda x:(
                isinstance(x,int)
                and not isinstance(x,bool)
                and x>=0
            ),
        )

        visit_path,visits=extract_scalar(
            record,
            VISIT_KEY_PRIORITY,
            predicate=lambda x:(
                isinstance(x,(int,float))
                and not isinstance(x,bool)
                and x>=0
            ),
        )

        terminal_path,terminal=extract_scalar(
            record,
            TERMINAL_KEY_PRIORITY,
            predicate=lambda x:isinstance(x,bool),
        )

        if sequence is not None:
            seq_count+=1
        if node_id is not None:
            id_count+=1
        if parent_id is not None:
            parent_count+=1
        if explicit_depth is not None:
            depth_count+=1
        if visits is not None:
            visit_count+=1

        nodes.append({
            "index":idx,
            "node_id":None if node_id is None else str(node_id),
            "node_id_path":id_path,
            "parent_id":None if parent_id in (None,"","None","null") else str(parent_id),
            "parent_id_path":parent_path,
            "explicit_depth":explicit_depth,
            "explicit_depth_path":depth_path,
            "sequence":sequence,
            "sequence_path":seq_path,
            "visits":visits,
            "visits_path":visit_path,
            "terminal":terminal,
            "terminal_path":terminal_path,
        })

    n=len(nodes)
    path_low=path.lower()
    score=0.0
    score += 120 if "nodes" in path_low else 0
    score += 60 if "tree" in path_low else 0
    score += 40 if "node" in path_low else 0
    score += min(n,500)*0.2
    score += 100*(seq_count/n)
    score += 50*(id_count/n)
    score += 40*(parent_count/n)
    score += 30*(depth_count/n)
    score += 20*(visit_count/n)
    if seq_count<2:
        score-=500
    if id_count<2 and depth_count<2:
        score-=200

    return {
        "path":path,
        "score":score,
        "record_count":n,
        "sequence_count":seq_count,
        "id_count":id_count,
        "parent_count":parent_count,
        "depth_count":depth_count,
        "visit_count":visit_count,
        "nodes":nodes,
    }

def select_node_collection(document):
    normalized=[
        normalize_collection(path,records)
        for path,records in collection_candidates(document)
    ]
    normalized.sort(
        key=lambda row:(-row["score"],-row["sequence_count"],-row["record_count"],row["path"])
    )
    viable=[
        row for row in normalized
        if row["sequence_count"]>=2 and (
            row["id_count"]>=2 or row["depth_count"]>=2
        )
    ]
    if not viable:
        return None,normalized[:15]

    best=viable[0]

    # If several nested views expose exactly the same sequence/node-id set,
    # treat them as duplicate schema views rather than ambiguity.
    def signature(row):
        return (
            tuple(sorted(
                x["node_id"]
                for x in row["nodes"]
                if x["node_id"] is not None
            )),
            tuple(sorted(
                x["sequence"]
                for x in row["nodes"]
                if x["sequence"] is not None
            )),
        )

    best_sig=signature(best)
    near=[
        row for row in viable[1:]
        if abs(row["score"]-best["score"])<1e-9
        and signature(row)!=best_sig
    ]
    if near:
        return None,normalized[:15]
    return best,normalized[:15]

def resolve_depths(nodes):
    by_id={
        row["node_id"]:row
        for row in nodes
        if row["node_id"] is not None
    }

    explicit={
        row["node_id"]:int(row["explicit_depth"])
        for row in nodes
        if row["node_id"] is not None
        and row["explicit_depth"] is not None
    }

    computed={}
    visiting=set()

    def depth(node_id):
        if node_id in computed:
            return computed[node_id]
        if node_id in visiting:
            return None
        row=by_id.get(node_id)
        if row is None:
            return None
        parent=row["parent_id"]
        if parent is None or parent not in by_id:
            # If an explicit depth exists, retain it. Otherwise a node with no
            # resolvable parent is root only when explicit depth is absent.
            value=explicit.get(node_id,0)
            computed[node_id]=value
            return value
        visiting.add(node_id)
        pd=depth(parent)
        visiting.discard(node_id)
        if pd is None:
            return explicit.get(node_id)
        value=pd+1
        computed[node_id]=value
        return value

    for node_id in by_id:
        depth(node_id)

    # Rows lacking IDs can still contribute explicit depth evidence.
    row_depths=[]
    for row in nodes:
        if row["node_id"] is not None:
            value=computed.get(row["node_id"])
            if value is None:
                value=row["explicit_depth"]
        else:
            value=row["explicit_depth"]
        row_depths.append(value)

    conflicts=[]
    for row in nodes:
        if (
            row["node_id"] is not None
            and row["explicit_depth"] is not None
            and computed.get(row["node_id"]) is not None
            and int(row["explicit_depth"])!=int(computed[row["node_id"]])
        ):
            conflicts.append({
                "node_id":row["node_id"],
                "explicit_depth":int(row["explicit_depth"]),
                "computed_depth":int(computed[row["node_id"]]),
            })

    return by_id,row_depths,computed,conflicts

def root_sequence_from_nodes(nodes,row_depths,document):
    roots=[]
    for row,depth in zip(nodes,row_depths):
        if depth==0 and row["sequence"] is not None:
            roots.append(row["sequence"])
    unique_roots=sorted(set(roots))
    if len(unique_roots)==1:
        return unique_roots[0],"NODE_DEPTH_ZERO"

    # Conservative fallback to explicit root-sequence fields.
    rows=flatten_scalars(document,max_depth=5)
    candidates=[]
    for path,key,value in rows:
        if not is_seq(value):
            continue
        low=path.lower()
        if (
            key.lower() in {
                "root_sequence","initial_sequence","seed_sequence",
                "starting_sequence",
            }
            or any(
                token in low
                for token in (
                    ".root_sequence",".initial_sequence",
                    ".seed_sequence",".starting_sequence",
                )
            )
        ):
            candidates.append(str(value).strip().upper())
    unique=sorted(set(candidates))
    if len(unique)==1:
        return unique[0],"SNAPSHOT_ROOT_SEQUENCE_FIELD"
    return None,None

persist=obj(PERSIST_REPORT)
post=obj(POST)

if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("latest 10-root state is not persistently complete")
if persist.get("classification")!="ALL_10_ROOT_POST_SEARCH_STATES_PERSISTED":
    raise RuntimeError(
        "persistence classification differs: "
        +str(persist.get("classification"))
    )

for key in (
    "runner_rc_zero",
    "total_simulations_320",
    "root_count_10",
    "every_root_visit_delta_32",
    "same_run_q_visit_reuse_verified",
):
    if (post.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"real search check is not true: {key}")

latest=persist.get("latest_snapshot_by_root")
if not isinstance(latest,dict) or len(latest)!=10:
    raise RuntimeError(
        "latest_snapshot_by_root is absent or not exactly 10 roots"
    )

root_reports={}
schema_failures={}
global_edge_hamming=[]
global_node_hamming=[]
global_depths=[]
roots_with_depth_ge_2=[]
roots_with_hamming_ge_2=[]
roots_with_depth_ge_5=[]
roots_with_hamming_ge_5=[]
roots_single_edge_exact=[]
roots_with_edge_violation=[]
roots_without_edge_sequence_evidence=[]

for root_id,row in sorted(latest.items()):
    if not isinstance(row,dict):
        raise RuntimeError(f"latest snapshot row is not object: {root_id}")
    path_value=row.get("path")
    if not isinstance(path_value,str):
        raise RuntimeError(f"latest snapshot path absent: {root_id}")
    path=pathlib.Path(path_value).resolve()
    if not path.exists():
        raise RuntimeError(f"latest snapshot missing: {path}")

    document=obj(path)
    if document.get("contract")!="packing-puct-tree-snapshot-v1":
        raise RuntimeError(
            f"snapshot contract differs for {root_id}: "
            f"{document.get('contract')}"
        )
    if str(document.get("root_id"))!=str(root_id):
        raise RuntimeError(
            f"snapshot root id differs: {root_id} != {document.get('root_id')}"
        )

    selected,candidates=select_node_collection(document)
    if selected is None:
        schema_failures[root_id]={
            "reason":"NODE_COLLECTION_NOT_UNIQUELY_RESOLVED",
            "candidates":[
                {k:v for k,v in candidate.items() if k!="nodes"}
                for candidate in candidates
            ],
        }
        continue

    nodes=selected["nodes"]
    by_id,row_depths,computed_depths,depth_conflicts=resolve_depths(nodes)
    root_sequence,root_sequence_source=root_sequence_from_nodes(
        nodes,row_depths,document
    )

    depth_values=[
        int(value)
        for value in row_depths
        if isinstance(value,int) and not isinstance(value,bool)
    ]
    depth_dist=dict(sorted(collections.Counter(depth_values).items()))
    max_depth=max(depth_values) if depth_values else None

    node_hamming_rows=[]
    if root_sequence is not None:
        for row,depth in zip(nodes,row_depths):
            sequence=row["sequence"]
            if sequence is None:
                continue
            hd=hamming(root_sequence,sequence)
            if hd is None:
                continue
            node_hamming_rows.append({
                "node_id":row["node_id"],
                "depth":depth,
                "hamming_from_root":hd,
                "sequence":sequence,
            })
            global_node_hamming.append(hd)

    hamming_values=[
        row["hamming_from_root"] for row in node_hamming_rows
    ]
    hamming_dist=dict(
        sorted(collections.Counter(hamming_values).items())
    )
    max_hamming=max(hamming_values) if hamming_values else None

    edge_rows=[]
    for child in nodes:
        child_id=child["node_id"]
        parent_id=child["parent_id"]
        child_seq=child["sequence"]
        if (
            child_id is None
            or parent_id is None
            or child_seq is None
            or parent_id not in by_id
        ):
            continue
        parent=by_id[parent_id]
        parent_seq=parent["sequence"]
        if parent_seq is None:
            continue
        hd=hamming(parent_seq,child_seq)
        if hd is None:
            edge_rows.append({
                "parent_id":parent_id,
                "child_id":child_id,
                "edge_hamming":None,
                "reason":"SEQUENCE_LENGTH_MISMATCH",
            })
            continue
        edge_rows.append({
            "parent_id":parent_id,
            "child_id":child_id,
            "edge_hamming":hd,
        })
        global_edge_hamming.append(hd)

    edge_numeric=[
        row["edge_hamming"]
        for row in edge_rows
        if isinstance(row.get("edge_hamming"),int)
    ]
    edge_dist=dict(
        sorted(collections.Counter(edge_numeric).items())
    )
    edge_non1=[
        row for row in edge_rows
        if row.get("edge_hamming") != 1
    ]

    terminal_nodes=[
        {
            "node_id":row["node_id"],
            "depth":depth,
            "hamming_from_root":(
                None if root_sequence is None or row["sequence"] is None
                else hamming(root_sequence,row["sequence"])
            ),
        }
        for row,depth in zip(nodes,row_depths)
        if row["terminal"] is True
    ]

    depth_ge_2_count=sum(value>=2 for value in depth_values)
    depth_ge_5_count=sum(value>=5 for value in depth_values)
    hamming_ge_2_count=sum(value>=2 for value in hamming_values)
    hamming_ge_5_count=sum(value>=5 for value in hamming_values)

    if max_depth is not None:
        global_depths.extend(depth_values)
        if max_depth>=2:
            roots_with_depth_ge_2.append(root_id)
        if max_depth>=5:
            roots_with_depth_ge_5.append(root_id)
    if max_hamming is not None:
        if max_hamming>=2:
            roots_with_hamming_ge_2.append(root_id)
        if max_hamming>=5:
            roots_with_hamming_ge_5.append(root_id)

    if edge_rows:
        if not edge_non1:
            roots_single_edge_exact.append(root_id)
        else:
            roots_with_edge_violation.append(root_id)
    else:
        roots_without_edge_sequence_evidence.append(root_id)

    root_reports[root_id]={
        "snapshot_path":str(path),
        "snapshot_sha256":sha(path),
        "node_collection_path":selected["path"],
        "node_collection_score":selected["score"],
        "node_record_count":selected["record_count"],
        "sequence_node_count":selected["sequence_count"],
        "node_id_count":selected["id_count"],
        "parent_id_count":selected["parent_count"],
        "explicit_depth_count":selected["depth_count"],
        "visit_field_count":selected["visit_count"],
        "root_sequence_source":root_sequence_source,
        "root_sequence":root_sequence,
        "root_sequence_length":
            None if root_sequence is None else len(root_sequence),
        "max_depth":max_depth,
        "depth_distribution":depth_dist,
        "depth_ge_2_node_count":depth_ge_2_count,
        "depth_ge_5_node_count":depth_ge_5_count,
        "max_hamming_from_root":max_hamming,
        "hamming_distribution":hamming_dist,
        "hamming_ge_2_node_count":hamming_ge_2_count,
        "hamming_ge_5_node_count":hamming_ge_5_count,
        "edge_sequence_evidence_count":len(edge_rows),
        "edge_hamming_distribution":edge_dist,
        "edge_non_single_substitution_count":len(edge_non1),
        "edge_non_single_substitution_examples":edge_non1[:30],
        "depth_conflict_count":len(depth_conflicts),
        "depth_conflicts":depth_conflicts[:30],
        "terminal_flagged_node_count":len(terminal_nodes),
        "terminal_flagged_nodes":terminal_nodes[:100],
        "node_hamming_examples_top":[
            row for row in sorted(
                node_hamming_rows,
                key=lambda x:(
                    -x["hamming_from_root"],
                    -(x["depth"] if isinstance(x["depth"],int) else -1),
                    str(x["node_id"]),
                ),
            )[:30]
        ],
        "schema_candidates":[
            {k:v for k,v in candidate.items() if k!="nodes"}
            for candidate in candidates[:10]
        ],
    }

resolved_root_count=len(root_reports)
schema_exact=(resolved_root_count==10 and not schema_failures)

global_max_depth=max(global_depths) if global_depths else None
global_max_hamming=max(global_node_hamming) if global_node_hamming else None
global_edge_non1_count=sum(value!=1 for value in global_edge_hamming)

single_substitution_edge_contract_proven=(
    len(global_edge_hamming)>0
    and global_edge_non1_count==0
)
multi_step_depth_proven=(
    global_max_depth is not None
    and global_max_depth>=2
)
multi_residue_cumulative_mutation_proven=(
    global_max_hamming is not None
    and global_max_hamming>=2
)
single_mutation_only_hypothesis_rejected=(
    multi_step_depth_proven
    and multi_residue_cumulative_mutation_proven
)
deep_sequence_optimization_proven=(
    single_substitution_edge_contract_proven
    and single_mutation_only_hypothesis_rejected
)

# Stronger per-root coverage summary, but do not require every root to reach a
# given depth for global architectural proof.
all_resolved_roots_have_depth_ge_2=(
    schema_exact
    and len(roots_with_depth_ge_2)==10
)
all_resolved_roots_have_hamming_ge_2=(
    schema_exact
    and len(roots_with_hamming_ge_2)==10
)

# Source snippets are supplementary: search project-local Python for the
# mutation/child-sequence mechanics without interpreting them beyond text.
source_hits=[]
pattern=re.compile(
    r"(parent_sequence|child_sequence|current_sequence|"
    r"mutation_position|substitution|mutate|mutation)",
    re.I,
)
for root in (P/"src"/"foldbindrl"/"mcts",P/"src"/"foldbindrl"):
    if not root.exists():
        continue
    for path in root.rglob("*.py"):
        try:
            if path.stat().st_size>2_000_000:
                continue
            lines=path.read_text(
                encoding="utf-8",errors="ignore"
            ).splitlines()
        except Exception:
            continue
        for line_no,line in enumerate(lines,1):
            if not pattern.search(line):
                continue
            # Prefer lines combining sequence state with mutation/action terms.
            context="\n".join(
                lines[max(0,line_no-3):min(len(lines),line_no+2)]
            )
            if (
                "sequence" not in context.lower()
                or not re.search(
                    r"(mutat|substitut|action|position)",
                    context,
                    re.I,
                )
            ):
                continue
            source_hits.append({
                "path":str(path.resolve()),
                "line":line_no,
                "excerpt":"\n".join(
                    f"{n}:{lines[n-1]}"
                    for n in range(
                        max(1,line_no-2),
                        min(len(lines),line_no+2)+1,
                    )
                ),
            })
        if len(source_hits)>=100:
            break
    if len(source_hits)>=100:
        break

if schema_exact and deep_sequence_optimization_proven:
    classification=(
        "REAL_PERSISTED_MCTS_TREE_PROVES_SINGLE_SUBSTITUTION_EDGES_"
        "AND_CUMULATIVE_MULTI_RESIDUE_OPTIMIZATION"
    )
    next_action=(
        "R46_R14_R4_R3_AUDIT_ZERO_FRESH_TERMINAL_YIELD_CAUSE_"
        "FROM_TREE_FRONTIER_AND_TERMINAL_EMISSION_CONTRACT"
    )
elif schema_exact and multi_step_depth_proven and not multi_residue_cumulative_mutation_proven:
    classification=(
        "TREE_HAS_MULTI_STEP_DEPTH_BUT_NET_MULTI_RESIDUE_HAMMING_NOT_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R3_AUDIT_SEQUENCE_STATE_TRANSITIONS_AND_REVERSIONS"
    )
elif schema_exact and not multi_step_depth_proven:
    classification="REAL_TREE_DEPTH_IS_SINGLE_STEP_ONLY_POSSIBLE_MCTS_EXPANSION_BUG"
    next_action=(
        "R46_R14_R4_R3_TRACE_EXPANSION_CHILD_STATE_CONSTRUCTION_BEFORE_ANY_"
        "FURTHER_SEARCH"
    )
else:
    classification="TREE_NODE_SCHEMA_NOT_FULLY_RESOLVED_FOR_ALL_10_ROOTS"
    next_action=(
        "R46_R14_R4_R2_R1_READ_ONLY_TRACE_PACKING_PUCT_TREE_SNAPSHOT_SCHEMA"
    )

report={
    "contract":"r46-r14-r4-r2-real-tree-depth-cumulative-mutation-audit-v1",
    "audit_mode":"READ_ONLY_REAL_PERSISTED_TREE_STRUCTURE_AND_SEQUENCE_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "resolved_root_count":resolved_root_count,
    "schema_exact_all_10_roots":schema_exact,
    "schema_failures":schema_failures,
    "root_reports":root_reports,
    "global_metrics":{
        "root_count":10,
        "global_node_depth_evidence_count":len(global_depths),
        "global_max_depth":global_max_depth,
        "global_node_hamming_evidence_count":len(global_node_hamming),
        "global_max_hamming_from_root":global_max_hamming,
        "global_edge_sequence_evidence_count":len(global_edge_hamming),
        "global_edge_hamming_distribution":dict(
            sorted(collections.Counter(global_edge_hamming).items())
        ),
        "global_edge_non_single_substitution_count":
            global_edge_non1_count,
        "roots_with_depth_ge_2":roots_with_depth_ge_2,
        "roots_with_depth_ge_2_count":len(roots_with_depth_ge_2),
        "roots_with_hamming_ge_2":roots_with_hamming_ge_2,
        "roots_with_hamming_ge_2_count":len(roots_with_hamming_ge_2),
        "roots_with_depth_ge_5":roots_with_depth_ge_5,
        "roots_with_depth_ge_5_count":len(roots_with_depth_ge_5),
        "roots_with_hamming_ge_5":roots_with_hamming_ge_5,
        "roots_with_hamming_ge_5_count":len(roots_with_hamming_ge_5),
        "roots_single_substitution_edge_exact":
            roots_single_edge_exact,
        "roots_single_substitution_edge_exact_count":
            len(roots_single_edge_exact),
        "roots_with_edge_violation":roots_with_edge_violation,
        "roots_without_edge_sequence_evidence":
            roots_without_edge_sequence_evidence,
    },
    "checks":{
        "latest_10_root_persistent_state_complete":
            persist.get("persistent_state_complete") is True,
        "real_320_simulation_wave_success":
            (post.get("checks") or {}).get(
                "total_simulations_320"
            ) is True,
        "tree_node_schema_exact_all_10_roots":schema_exact,
        "single_substitution_edge_contract_proven":
            single_substitution_edge_contract_proven,
        "multi_step_depth_proven":multi_step_depth_proven,
        "multi_residue_cumulative_mutation_proven":
            multi_residue_cumulative_mutation_proven,
        "single_mutation_only_hypothesis_rejected":
            single_mutation_only_hypothesis_rejected,
        "deep_sequence_optimization_proven":
            deep_sequence_optimization_proven,
        "all_resolved_roots_have_depth_ge_2":
            all_resolved_roots_have_depth_ge_2,
        "all_resolved_roots_have_hamming_ge_2":
            all_resolved_roots_have_hamming_ge_2,
    },
    "source_sequence_mutation_hits":source_hits[:100],
    "source_sequence_mutation_hit_count":len(source_hits),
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
g=d["global_metrics"]

print("TREE_CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print("RESOLVED_ROOT_COUNT="+str(d["resolved_root_count"]))
print(
    "SCHEMA_EXACT_ALL_10_ROOTS="
    +str(bool(d["schema_exact_all_10_roots"])).lower()
)
print("GLOBAL_MAX_DEPTH="+str(g["global_max_depth"]))
print(
    "GLOBAL_MAX_HAMMING_FROM_ROOT="
    +str(g["global_max_hamming_from_root"])
)
print(
    "GLOBAL_EDGE_SEQUENCE_EVIDENCE_COUNT="
    +str(g["global_edge_sequence_evidence_count"])
)
print(
    "GLOBAL_EDGE_HAMMING_DISTRIBUTION="
    +json.dumps(g["global_edge_hamming_distribution"],sort_keys=True)
)
print(
    "GLOBAL_EDGE_NON_SINGLE_SUBSTITUTION_COUNT="
    +str(g["global_edge_non_single_substitution_count"])
)
print(
    "ROOTS_WITH_DEPTH_GE_2_COUNT="
    +str(g["roots_with_depth_ge_2_count"])
)
print(
    "ROOTS_WITH_HAMMING_GE_2_COUNT="
    +str(g["roots_with_hamming_ge_2_count"])
)
print(
    "ROOTS_WITH_DEPTH_GE_5_COUNT="
    +str(g["roots_with_depth_ge_5_count"])
)
print(
    "ROOTS_WITH_HAMMING_GE_5_COUNT="
    +str(g["roots_with_hamming_ge_5_count"])
)
print(
    "ROOTS_SINGLE_SUBSTITUTION_EDGE_EXACT_COUNT="
    +str(g["roots_single_substitution_edge_exact_count"])
)
print(
    "SOURCE_SEQUENCE_MUTATION_HIT_COUNT="
    +str(d["source_sequence_mutation_hit_count"])
)

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for root,row in sorted(d["root_reports"].items()):
    print(
        "ROOT_TREE "
        f"root_id={root} "
        f"nodes={row['node_record_count']} "
        f"seq_nodes={row['sequence_node_count']} "
        f"max_depth={row['max_depth']} "
        f"depth_ge2={row['depth_ge_2_node_count']} "
        f"max_hamming={row['max_hamming_from_root']} "
        f"hamming_ge2={row['hamming_ge_2_node_count']} "
        f"edges={row['edge_sequence_evidence_count']} "
        f"edge_non1={row['edge_non_single_substitution_count']} "
        f"collection={row['node_collection_path']}"
    )
    print(
        "ROOT_DEPTH_DISTRIBUTION "
        f"root_id={root} "
        f"value={json.dumps(row['depth_distribution'],sort_keys=True)}"
    )
    print(
        "ROOT_HAMMING_DISTRIBUTION "
        f"root_id={root} "
        f"value={json.dumps(row['hamming_distribution'],sort_keys=True)}"
    )
    print(
        "ROOT_EDGE_HAMMING_DISTRIBUTION "
        f"root_id={root} "
        f"value={json.dumps(row['edge_hamming_distribution'],sort_keys=True)}"
    )

for root,row in sorted(d["schema_failures"].items()):
    print(
        "SCHEMA_FAILURE "
        f"root_id={root} reason={row['reason']}"
    )

for row in d["source_sequence_mutation_hits"][:12]:
    print(
        "SOURCE_MUTATION_HIT "
        f"path={row['path']} line={row['line']}"
    )
PY

CLASSIFICATION="$(
  grep '^TREE_CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"
SCHEMA="$(
  grep '^SCHEMA_EXACT_ALL_10_ROOTS=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"
DEEP="$(
  grep '^CHECK deep_sequence_optimization_proven=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R2_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_REAL_PERSISTED_TREE_STRUCTURE_AND_SEQUENCE_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(TREE_CLASSIFICATION|NEXT_ACTION|RESOLVED_ROOT_COUNT|SCHEMA_EXACT_ALL_10_ROOTS|GLOBAL_MAX_DEPTH|GLOBAL_MAX_HAMMING_FROM_ROOT|GLOBAL_EDGE_SEQUENCE_EVIDENCE_COUNT|GLOBAL_EDGE_HAMMING_DISTRIBUTION|GLOBAL_EDGE_NON_SINGLE_SUBSTITUTION_COUNT|ROOTS_WITH_DEPTH_GE_2_COUNT|ROOTS_WITH_HAMMING_GE_2_COUNT|ROOTS_WITH_DEPTH_GE_5_COUNT|ROOTS_WITH_HAMMING_GE_5_COUNT|ROOTS_SINGLE_SUBSTITUTION_EDGE_EXACT_COUNT|SOURCE_SEQUENCE_MUTATION_HIT_COUNT|CHECK |ROOT_TREE |ROOT_DEPTH_DISTRIBUTION |ROOT_HAMMING_DISTRIBUTION |ROOT_EDGE_HAMMING_DISTRIBUTION |SCHEMA_FAILURE |SOURCE_MUTATION_HIT )' \
    "$DETAILS" || true

  if [ "$SCHEMA" = "true" ] && [ "$DEEP" = "true" ]; then
    echo "R46_R14_MULTI_STEP_SEQUENCE_OPTIMIZATION_READY=true"
    echo "R46_R14_SINGLE_MUTATION_ONLY_BUG=false"
    echo "NEXT=R46_R14_R4_R3_AUDIT_ZERO_FRESH_TERMINAL_YIELD_CAUSE_FROM_TREE_FRONTIER_AND_TERMINAL_EMISSION_CONTRACT"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_STATUS=PASS"
  elif [ "$SCHEMA" = "true" ]; then
    echo "R46_R14_MULTI_STEP_SEQUENCE_OPTIMIZATION_READY=false"
    echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_STATUS=PASS_BUG_OR_EDGE_CASE_PROVEN"
  else
    echo "R46_R14_MULTI_STEP_SEQUENCE_OPTIMIZATION_READY=UNRESOLVED"
    echo "NEXT=R46_R14_R4_R2_R1_READ_ONLY_TRACE_PACKING_PUCT_TREE_SNAPSHOT_SCHEMA"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_STATUS=FAIL_SCHEMA_UNRESOLVED"
  fi

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$SCHEMA" = "true" ]
