#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R19"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_patch_nonrepeating_frontier_${STAMP}"
BACKUP_DIR="$OUT/backups"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r19_patch_report.json"
BACKFILL_MANIFEST="$OUT/wave3_frontier_backfill_manifest.json"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
TEST_FILE="$PROJECT/tests/unit/mcts/test_nonrepeating_packing_frontier_contract.py"

EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_SNAPSHOT_SHA="695bd4d37dd6b0ad2d776196e517af1887cf32f91694ebd6d04cb790359320df"
EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

mkdir -p "$OUT" "$BACKUP_DIR"

fail() {
  local rc="$1"; shift
  echo "ERROR=$*"
  exit "$rc"
}

latest_dir() {
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$1" -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
}

R18_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R18_audit_nonrepeating_frontier_patch_scope_*')"
[ -n "$R18_DIR" ] && [ -d "$R18_DIR" ] || fail 2 "R18_DIR_NOT_FOUND"
R18_REPORT="$R18_DIR/r46_r14_r4_r3_r3_r6_r18_frontier_patch_scope.json"

for f in "$R18_REPORT" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ ! -e "$TEST_FILE" ] || fail 2 "TEST_FILE_ALREADY_EXISTS:$TEST_FILE"

[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] \
  || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] \
  || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] \
  || fail 2 "SEARCH_SHA_DIFFERS"

cp -a "$EXECUTOR" "$BACKUP_DIR/packing_puct_executor.py"
cp -a "$SNAPSHOT" "$BACKUP_DIR/packing_puct_tree_snapshot.py"
cp -a "$SEARCH" "$BACKUP_DIR/resumable_search_wave.py"

rollback() {
  local rc="${1:-1}"
  cp -a "$BACKUP_DIR/packing_puct_executor.py" "$EXECUTOR" || true
  cp -a "$BACKUP_DIR/packing_puct_tree_snapshot.py" "$SNAPSHOT" || true
  cp -a "$BACKUP_DIR/resumable_search_wave.py" "$SEARCH" || true
  rm -f "$TEST_FILE" || true
  echo "ROLLBACK_PERFORMED=true"
  exit "$rc"
}

if ! CUDA_VISIBLE_DEVICES="" \
     PYTHONPATH="$PROJECT/src:$PROJECT" \
     "$PYTHON" - \
       "$PROJECT" "$R18_REPORT" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" \
       "$TEST_FILE" "$BACKFILL_MANIFEST" \
       >"$REPORT" <<'PY_PATCH'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys

P=pathlib.Path(sys.argv[1]).resolve()
R18_REPORT=pathlib.Path(sys.argv[2]).resolve()
EXECUTOR=pathlib.Path(sys.argv[3]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[4]).resolve()
SEARCH=pathlib.Path(sys.argv[5]).resolve()
TEST_FILE=pathlib.Path(sys.argv[6]).resolve()
BACKFILL_MANIFEST=pathlib.Path(sys.argv[7]).resolve()

EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_SNAPSHOT_SHA="695bd4d37dd6b0ad2d776196e517af1887cf32f91694ebd6d04cb790359320df"
EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

def load(path):
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def compile_source(text,label):
    tree=ast.parse(text)
    compile(tree,label,"exec")
    return tree

def line_offsets(text):
    lines=text.splitlines(keepends=True)
    offsets=[0]
    for line in lines:
        offsets.append(offsets[-1]+len(line))
    return lines,offsets

def insert_before_line(text,lineno,payload):
    lines,offsets=line_offsets(text)
    return text[:offsets[lineno-1]]+payload+text[offsets[lineno-1]:]

def insert_after_line(text,lineno,payload):
    lines,offsets=line_offsets(text)
    return text[:offsets[lineno]]+payload+text[offsets[lineno]:]

def source_segment(text,node):
    return ast.get_source_segment(text,node) or ast.unparse(node)

r18=load(R18_REPORT)
if r18.get("classification") != \
   "NONREPEATING_PROVIDER_REJECTION_FRONTIER_STATE_REQUIRED_RANK9_PLUS_NOT_PERSISTED_R10_REJECTIONS_BACKFILLABLE":
    raise RuntimeError("R18 classification differs")

for key in (
    "frontier_memory_absent_project_contract",
    "internal_evidence_stores_only_top8",
    "policy_candidates_truncated_before_provider",
    "r10_rejected_action_count_exact_80",
    "r10_rejections_backfillable_to_exact_selected_nodes",
    "rank9_plus_policy_order_not_persisted",
    "retry_frontier_memory_field_absent",
    "searchnode_frontier_memory_field_absent",
    "snapshot_frontier_memory_field_absent",
    "snapshot_provider_id_binding_present",
    "snapshot_workplan_binding_present",
    "snapshot_checkpoint_binding_present",
    "wave3_frontier_backfill_required",
):
    if (r18.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"R18 prerequisite false: {key}")
if (r18.get("checks") or {}).get("snapshot_geometry_binding_present") is not False:
    raise RuntimeError("snapshot geometry binding unexpectedly already present")

for path,expected,label in (
    (EXECUTOR,EXPECTED_EXECUTOR_SHA,"executor"),
    (SNAPSHOT,EXPECTED_SNAPSHOT_SHA,"snapshot"),
    (SEARCH,EXPECTED_SEARCH_SHA,"search"),
):
    if sha(path)!=expected:
        raise RuntimeError(f"{label} SHA differs before patch")

executor=EXECUTOR.read_text(encoding="utf-8")
compile_source(executor,str(EXECUTOR))

field_pattern=re.compile(
    r'(?m)^(?P<indent>\s*)terminal_compatible_packing_fingerprints:\s*'
    r'tuple\[str,\s*\.\.\.\]\s*=\s*\(\)\n'
    r'(?P=indent)children:\s*dict\[str,\s*[\'"]SearchNode[\'"]\]\s*=\s*'
    r'field\(default_factory=dict\)\s*$'
)
m=field_pattern.search(executor)
if not m:
    raise RuntimeError("SearchNode terminal/children field anchor missing")
indent=m.group("indent")
replacement=(
    f'{indent}terminal_compatible_packing_fingerprints: tuple[str, ...] = ()\n'
    f'{indent}provider_rejected_actions: tuple[tuple[int, str], ...] = ()\n'
    f'{indent}packing_frontier_exhausted: bool = False\n'
    f'{indent}children: dict[str, "SearchNode"] = field(default_factory=dict)'
)
executor,count=field_pattern.subn(replacement,executor,count=1)
if count!=1:
    raise RuntimeError("SearchNode frontier field patch count differs")

old_frontier='''        candidates.sort(key=lambda value: (-value[0], value[1], value[2]))
        proposal_limit = (
            self.maximum_on_demand_proposals if self.on_demand_mode
            else self.maximum_branching
        )
        candidates = candidates[:proposal_limit]
'''
new_frontier='''        candidates.sort(key=lambda value: (-value[0], value[1], value[2]))
        rejected_actions = (
            set(node.provider_rejected_actions) if self.on_demand_mode else set()
        )
        if self.on_demand_mode and rejected_actions:
            candidates = [
                value
                for value in candidates
                if (int(value[1]), str(value[2])) not in rejected_actions
            ]
        unseen_candidate_count = len(candidates)
        proposal_limit = (
            self.maximum_on_demand_proposals if self.on_demand_mode
            else self.maximum_branching
        )
        candidates = candidates[:proposal_limit]
'''
if executor.count(old_frontier)!=1:
    raise RuntimeError("candidate frontier anchor count differs")
executor=executor.replace(old_frontier,new_frontier,1)

old_reject='''                if not decision.feasible:
                    row["tree_outcome"] = "PROVIDER_REJECTED"
                    self.on_demand_rejection_count += 1
                    continue
'''
new_reject='''                if not decision.feasible:
                    rejected_actions.add((int(position), str(amino_acid)))
                    row["tree_outcome"] = "PROVIDER_REJECTED"
                    self.on_demand_rejection_count += 1
                    continue
'''
if executor.count(old_reject)!=1:
    raise RuntimeError("provider rejection anchor count differs")
executor=executor.replace(old_reject,new_reject,1)

old_expanded='''        node.expanded = True
        if inference_sample is None:
'''
new_expanded='''        if self.on_demand_mode:
            node.provider_rejected_actions = tuple(sorted(rejected_actions))
            node.packing_frontier_exhausted = bool(
                not node.children
                and unseen_candidate_count <= proposal_limit
            )
        node.expanded = True
        if inference_sample is None:
'''
if executor.count(old_expanded)!=1:
    raise RuntimeError("node expanded anchor count differs")
executor=executor.replace(old_expanded,new_expanded,1)

compile_source(executor,"<patched-packing_puct_executor.py>")

etree=ast.parse(executor)
node_class=next(
    n for n in ast.walk(etree)
    if isinstance(n,ast.ClassDef) and n.name=="SearchNode"
)
node_id_members=[
    n for n in node_class.body
    if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))
    and n.name=="node_id"
]
if node_id_members:
    node_identity_text="\n".join(
        source_segment(executor,n) for n in node_id_members
    )
else:
    node_identity_text=""
if (
    "provider_rejected_actions" in node_identity_text
    or "packing_frontier_exhausted" in node_identity_text
):
    raise RuntimeError("mutable frontier metadata leaked into node identity")

EXECUTOR.write_text(executor,encoding="utf-8")

search=SEARCH.read_text(encoding="utf-8")
stree=compile_source(search,str(SEARCH))
helper=next(
    (
        n for n in ast.walk(stree)
        if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))
        and n.name=="_prepare_childless_expanded_retry"
    ),
    None,
)
if helper is None:
    raise RuntimeError("childless retry helper missing")
if "packing_frontier_exhausted" in source_segment(search,helper):
    raise RuntimeError("childless retry helper already contains frontier exhaustion")

first_index=0
if (
    helper.body
    and isinstance(helper.body[0],ast.Expr)
    and isinstance(helper.body[0].value,ast.Constant)
    and isinstance(helper.body[0].value.value,str)
):
    first_index=1
if first_index>=len(helper.body):
    raise RuntimeError("childless retry helper has no executable body")
first_stmt=helper.body[first_index]
lines,_=line_offsets(search)
body_indent=re.match(r"^(\s*)",lines[first_stmt.lineno-1]).group(1)
payload=(
    f'{body_indent}if bool(getattr(node, "packing_frontier_exhausted", False)):\n'
    f'{body_indent}    return False\n'
)
search=insert_before_line(search,first_stmt.lineno,payload)
compile_source(search,"<patched-resumable_search_wave.py>")
SEARCH.write_text(search,encoding="utf-8")

snapshot=SNAPSHOT.read_text(encoding="utf-8")
compile_source(snapshot,str(SNAPSHOT))

provider_line='provider_id = str(provider.provider_id) if provider is not None else None'
provider_occ=[
    i for i,line in enumerate(snapshot.splitlines(),start=1)
    if provider_line in line
]
if len(provider_occ)!=1:
    raise RuntimeError(f"snapshot provider assignment count={len(provider_occ)}")
lines,_=line_offsets(snapshot)
provider_indent=re.match(
    r"^(\s*)",lines[provider_occ[0]-1]
).group(1)
geometry_payload=(
    f'{provider_indent}geometry_fingerprint = getattr(\n'
    f'{provider_indent}    getattr(tree, "static_geometry", None),\n'
    f'{provider_indent}    "geometry_fingerprint",\n'
    f'{provider_indent}    None,\n'
    f'{provider_indent})\n'
    f'{provider_indent}if geometry_fingerprint is not None:\n'
    f'{provider_indent}    geometry_fingerprint = str(geometry_fingerprint)\n'
)
snapshot=insert_after_line(snapshot,provider_occ[0],geometry_payload)

if snapshot.count('"packing_provider_id": provider_id,')!=1:
    raise RuntimeError("snapshot top-level packing_provider_id anchor differs")
snapshot=snapshot.replace(
    '"packing_provider_id": provider_id,',
    '"packing_provider_id": provider_id,\n'
    '        "static_geometry_fingerprint": geometry_fingerprint,',
    1,
)

tree=compile_source(snapshot,"<snapshot-after-geometry-writer>")
node_dicts=[]
for node in ast.walk(tree):
    if not isinstance(node,ast.Dict):
        continue
    keys=[]
    for key in node.keys:
        if isinstance(key,ast.Constant) and isinstance(key.value,str):
            keys.append(key.value)
        else:
            keys.append(None)
    if (
        "node_id" in keys
        and "terminal_compatible_packing_fingerprints" in keys
        and "children" in keys
    ):
        node_dicts.append((node,keys))
if len(node_dicts)!=1:
    raise RuntimeError(f"snapshot serialized node dict count={len(node_dicts)}")
node_dict,keys=node_dicts[0]
children_idx=keys.index("children")
children_key=node_dict.keys[children_idx]
lines,_=line_offsets(snapshot)
key_indent=re.match(
    r"^(\s*)",lines[children_key.lineno-1]
).group(1)
node_meta=(
    f'{key_indent}"provider_rejected_actions": [\n'
    f'{key_indent}    [int(position), str(amino_acid)]\n'
    f'{key_indent}    for position, amino_acid in node.provider_rejected_actions\n'
    f'{key_indent}],\n'
    f'{key_indent}"packing_frontier_exhausted": bool(\n'
    f'{key_indent}    node.packing_frontier_exhausted\n'
    f'{key_indent}),\n'
)
snapshot=insert_before_line(snapshot,children_key.lineno,node_meta)

tree=compile_source(snapshot,"<snapshot-after-node-serialize>")
restore=next(
    (
        n for n in tree.body
        if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))
        and n.name=="restore_tree"
    ),
    None,
)
if restore is None:
    raise RuntimeError("restore_tree missing")
restore_args={
    arg.arg for arg in (
        list(restore.args.posonlyargs)
        + list(restore.args.args)
        + list(restore.args.kwonlyargs)
    )
}
if "static_geometry" not in restore_args:
    raise RuntimeError("restore_tree lacks static_geometry argument")

calls=[]
for n in ast.walk(restore):
    if isinstance(n,ast.Call):
        try:
            fn=ast.unparse(n.func).split(".")[-1]
        except Exception:
            fn=""
        if fn=="SearchNode":
            calls.append(n)
if len(calls)!=1:
    raise RuntimeError(f"restore SearchNode constructor count={len(calls)}")
call=calls[0]
kw_by_name={kw.arg:kw for kw in call.keywords if kw.arg is not None}
if "sequence" not in kw_by_name:
    raise RuntimeError("restore SearchNode sequence keyword missing")
seq_names=[
    n.id for n in ast.walk(kw_by_name["sequence"].value)
    if isinstance(n,ast.Name)
    and n.id not in {"str","int","float","bool","tuple","list"}
]
if not seq_names:
    raise RuntimeError("cannot infer restore node record variable")
record_var=seq_names[0]

anchor_kw=(
    kw_by_name.get("terminal_compatible_packing_fingerprints")
    or kw_by_name.get("prior")
)
if anchor_kw is None:
    raise RuntimeError("restore SearchNode insertion anchor missing")
lines,_=line_offsets(snapshot)
kw_line=anchor_kw.value.lineno
for idx in range(max(1,kw_line-3),kw_line+1):
    if (
        "terminal_compatible_packing_fingerprints=" in lines[idx-1]
        or re.search(r"\bprior\s*=",lines[idx-1])
    ):
        kw_line=idx
        break
restore_indent=re.match(r"^(\s*)",lines[kw_line-1]).group(1)

restore_meta=(
    f'{restore_indent}provider_rejected_actions=tuple(\n'
    f'{restore_indent}    (int(value[0]), str(value[1]))\n'
    f'{restore_indent}    for value in {record_var}.get("provider_rejected_actions", [])\n'
    f'{restore_indent}),\n'
    f'{restore_indent}packing_frontier_exhausted=bool(\n'
    f'{restore_indent}    {record_var}.get("packing_frontier_exhausted", False)\n'
    f'{restore_indent}),\n'
)
snapshot=insert_before_line(snapshot,kw_line,restore_meta)

tree=compile_source(snapshot,"<snapshot-before-geometry-restore>")
restore=next(
    n for n in tree.body
    if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))
    and n.name=="restore_tree"
)
exception_name=None
for n in ast.walk(restore):
    if isinstance(n,ast.Raise) and n.exc is not None:
        text=source_segment(snapshot,n)
        if "tree snapshot workplan/checkpoint binding differs" in text:
            if isinstance(n.exc,ast.Call):
                exception_name=ast.unparse(n.exc.func)
            break
if exception_name is None:
    raise RuntimeError("snapshot restore exception class could not be inferred")

provider_if=None
for n in ast.walk(restore):
    if isinstance(n,ast.If):
        test=source_segment(snapshot,n.test)
        if "packing_provider.provider_id" in test and "packing_provider_id" in test:
            provider_if=n
            break
if provider_if is None:
    raise RuntimeError("snapshot provider binding if-block missing")
lines,_=line_offsets(snapshot)
if_indent=re.match(r"^(\s*)",lines[provider_if.lineno-1]).group(1)
geometry_restore=(
    f'{if_indent}snapshot_geometry_fingerprint = value.get(\n'
    f'{if_indent}    "static_geometry_fingerprint"\n'
    f'{if_indent})\n'
    f'{if_indent}if snapshot_geometry_fingerprint is not None:\n'
    f'{if_indent}    observed_geometry_fingerprint = getattr(\n'
    f'{if_indent}        static_geometry, "geometry_fingerprint", None\n'
    f'{if_indent}    )\n'
    f'{if_indent}    if str(observed_geometry_fingerprint) != str(\n'
    f'{if_indent}        snapshot_geometry_fingerprint\n'
    f'{if_indent}    ):\n'
    f'{if_indent}        raise {exception_name}(\n'
    f'{if_indent}            "tree snapshot static geometry binding differs"\n'
    f'{if_indent}        )\n'
)
snapshot=insert_after_line(snapshot,provider_if.end_lineno,geometry_restore)
compile_source(snapshot,"<patched-packing_puct_tree_snapshot.py>")
SNAPSHOT.write_text(snapshot,encoding="utf-8")

test_text=r'''from __future__ import annotations

from types import SimpleNamespace

import numpy as np

from foldbindrl.mcts.packing_puct_executor import (
    AMINO_ACID_ORDER,
    PackingPUCTTree,
    SearchNode,
)
from foldbindrl.mcts.resumable_search_wave import (
    _prepare_childless_expanded_retry,
)


class _RejectingProvider:
    provider_id = "unit-reject-provider"

    def __init__(self) -> None:
        self.actions: list[tuple[int, str]] = []

    def evaluate(self, request, geometry):
        self.actions.append((int(request.position), str(request.target_amino_acid)))
        return SimpleNamespace(
            feasible=False,
            packing_fingerprints=(),
            reason="UNIT_REJECT",
            evaluated_candidate_count=1,
        )


def _tree_with_one_residue(*, proposal_limit: int = 1):
    tree = object.__new__(PackingPUCTTree)
    tree.on_demand_mode = True
    tree.maximum_on_demand_proposals = proposal_limit
    tree.maximum_branching = 1
    tree.packing_provider = _RejectingProvider()
    tree.static_geometry = SimpleNamespace(geometry_fingerprint=None)
    tree.task = {
        "task_id": "unit-task",
        "root_id": "unit-root",
        "scaffold_id": "unit-scaffold",
        "pose_id": "unit-pose",
    }
    tree.on_demand_request_count = 0
    tree.on_demand_rejection_count = 0
    tree.on_demand_feasible_count = 0
    node = SearchNode(
        context_id="unit-context",
        sequence="A",
        mutation_history=(),
        remaining_budget=2,
        viable_packing_fingerprints=(),
        rotamer_assignments=(),
    )
    tree.nodes = {node.node_id: node}
    return tree, node


def test_frontier_metadata_does_not_change_node_id() -> None:
    _, node = _tree_with_one_residue()
    before = node.node_id
    node.provider_rejected_actions = ((0, "C"),)
    node.packing_frontier_exhausted = True
    assert node.node_id == before


def test_rejected_top_action_is_not_repeated_on_retry() -> None:
    tree, node = _tree_with_one_residue(proposal_limit=1)
    probabilities = np.zeros((1, len(AMINO_ACID_ORDER)), dtype=np.float32)
    probabilities[0, AMINO_ACID_ORDER.index("C")] = 0.9
    probabilities[0, AMINO_ACID_ORDER.index("D")] = 0.8

    tree.expand(node, probabilities, inference_sample=None, inference_value=None)
    assert tree.packing_provider.actions == [(0, "C")]
    assert node.provider_rejected_actions == ((0, "C"),)
    assert node.packing_frontier_exhausted is False
    assert node.children == {}

    node.expanded = False
    tree.expand(node, probabilities, inference_sample=None, inference_value=None)
    assert tree.packing_provider.actions == [(0, "C"), (0, "D")]
    assert node.provider_rejected_actions == ((0, "C"), (0, "D"))
    assert node.packing_frontier_exhausted is True
    assert node.children == {}


def test_exhausted_childless_node_is_not_reopened() -> None:
    _, node = _tree_with_one_residue()
    node.expanded = True
    node.packing_frontier_exhausted = True
    attempted: set[str] = set()
    assert _prepare_childless_expanded_retry(node, attempted) is False
    assert node.expanded is True
    assert attempted == set()


def test_nonexhausted_childless_node_keeps_once_per_wave_retry() -> None:
    _, node = _tree_with_one_residue()
    node.expanded = True
    attempted: set[str] = set()
    assert _prepare_childless_expanded_retry(node, attempted) is True
    assert node.expanded is False
    assert node.node_id in attempted
    node.expanded = True
    assert _prepare_childless_expanded_retry(node, attempted) is False
'''
compile_source(test_text,"<test_nonrepeating_packing_frontier_contract.py>")
TEST_FILE.parent.mkdir(parents=True,exist_ok=True)
TEST_FILE.write_text(test_text,encoding="utf-8")

hydration=r18.get("hydration_plan_by_root") or {}
if len(hydration)!=10:
    raise RuntimeError("R18 hydration root count differs")

entries=[]
provider_ids=set()
geometry_ids=set()
for root,row in sorted(hydration.items()):
    source_snapshot=pathlib.Path(row["wave3_snapshot_path"]).resolve()
    if not source_snapshot.is_file():
        raise RuntimeError(f"wave3 source snapshot missing: {root}")
    if sha(source_snapshot)!=str(row["wave3_snapshot_sha256"]):
        raise RuntimeError(f"wave3 source snapshot SHA differs: {root}")
    rejected=row.get("rejected_actions") or []
    if len(rejected)!=8:
        raise RuntimeError(f"rejected action count differs: {root}")

    root_provider_ids=set()
    root_geometry_ids=set()
    evidence_rows=[]
    for rejected_row in rejected:
        fp=str(rejected_row["provider_evidence_fingerprint"])
        matches=list((P/"cache"/"on_demand_packing_evidence").rglob(f"{fp}.json"))
        if len(matches)!=1:
            raise RuntimeError(
                f"provider evidence fingerprint path count={len(matches)}: {fp}"
            )
        evidence=load(matches[0])
        if str(evidence.get("evidence_fingerprint"))!=fp:
            raise RuntimeError("provider evidence fingerprint content differs")
        request_identity=evidence.get("request_action_identity") or {}
        decision=evidence.get("decision_evidence") or {}
        if bool(decision.get("feasible")) is not False:
            raise RuntimeError("backfill evidence is not an exact rejection")
        action=[
            int(request_identity["position"]),
            str(request_identity["target_amino_acid"]),
        ]
        if action != [
            int(rejected_row["action"][0]),
            str(rejected_row["action"][1]),
        ]:
            raise RuntimeError("R18 action/evidence identity differs")
        root_provider_ids.add(str(decision["provider_id"]))
        root_geometry_ids.add(str(request_identity["geometry_fingerprint"]))
        evidence_rows.append({
            "action":action,
            "rank":int(rejected_row["rank"]),
            "reason":str(decision["reason"]),
            "evaluated_candidate_count":
                int(decision["evaluated_candidate_count"]),
            "provider_evidence_fingerprint":fp,
            "provider_evidence_path":str(matches[0].resolve()),
            "provider_evidence_sha256":sha(matches[0]),
        })
    if len(root_provider_ids)!=1 or len(root_geometry_ids)!=1:
        raise RuntimeError(f"provider/geometry identity differs within root {root}")
    provider_ids.update(root_provider_ids)
    geometry_ids.update(root_geometry_ids)

    entries.append({
        "root_id":str(root),
        "selected_node_id":str(row["node_id"]),
        "sequence":str(row["sequence"]),
        "remaining_budget":int(row["remaining_budget"]),
        "source_wave3_snapshot_path":str(source_snapshot),
        "source_wave3_snapshot_sha256":sha(source_snapshot),
        "packing_provider_id":next(iter(root_provider_ids)),
        "static_geometry_fingerprint":next(iter(root_geometry_ids)),
        "rejected_actions":evidence_rows,
    })

if len(provider_ids)!=1:
    raise RuntimeError("R10 provider identity is not globally frozen")

manifest={
    "contract":"r46-r14-wave3-frontier-backfill-manifest-v1",
    "write_enabled":False,
    "source_wave_index":3,
    "source_internal_node_evidence_path":
        str(pathlib.Path(r18["internal_node_evidence"]["path"]).resolve()),
    "source_internal_node_evidence_sha256":
        str(r18["internal_node_evidence"]["sha256"]),
    "source_snapshot_count":10,
    "selected_node_count":10,
    "provider_rejected_action_count":80,
    "packing_provider_id":next(iter(provider_ids)),
    "geometry_fingerprint_count":len(geometry_ids),
    "entries":entries,
    "mutation_contract":{
        "allowed_changes":[
            "selected_node.provider_rejected_actions",
            "selected_node.packing_frontier_exhausted=false",
            "top_level.static_geometry_fingerprint",
            "snapshot_fingerprint/artifact_sha256 caused only by allowed metadata",
        ],
        "must_remain_identical":[
            "node_id",
            "sequence",
            "mutation_history",
            "remaining_budget",
            "visits",
            "value_sum",
            "cached_value",
            "children",
            "rotamer_assignments",
            "viable_packing_fingerprints",
            "terminal_compatible_packing_fingerprints",
            "applied_terminal_event_ids",
            "native terminal backup evidence",
            "wave_index=3",
            "search_workplan_sha256",
            "checkpoint_sha256",
            "packing_provider_id",
        ],
    },
    "next_action":
        "R46_R14_R4_R3_R3_R6_R20_BUILD_AND_VALIDATE_CONTENT_ADDRESSED_WAVE3_FRONTIER_BACKFILL_SNAPSHOTS_NO_GPU",
}
BACKFILL_MANIFEST.write_text(
    json.dumps(manifest,indent=2,sort_keys=True),
    encoding="utf-8",
)

report={
    "contract":"r46-r14-r4-r3-r3-r6-r19-nonrepeating-frontier-patch-v1",
    "audit_mode":"PRODUCTION_SOURCE_PATCH_TEST_AND_BACKFILL_MANIFEST_FREEZE_NO_GPU",
    "classification":"NONREPEATING_PACKING_FRONTIER_SOURCE_PATCHED_BACKFILL_MANIFEST_FROZEN",
    "next_action":manifest["next_action"],
    "checks":{
        "r18_contract_ready":True,
        "searchnode_frontier_fields_added":True,
        "rejected_actions_filtered_before_proposal_limit":True,
        "provider_rejections_persisted_on_node":True,
        "packing_frontier_exhausted_derived_from_unseen_frontier":True,
        "node_identity_excludes_frontier_metadata":True,
        "childless_retry_respects_frontier_exhaustion":True,
        "snapshot_frontier_fields_serialized":True,
        "snapshot_frontier_fields_restore_backward_compatible":True,
        "snapshot_geometry_binding_added":True,
        "legacy_snapshot_geometry_field_optional":True,
        "backfill_manifest_root_count_10":len(entries)==10,
        "backfill_manifest_rejected_action_count_80":
            sum(len(row["rejected_actions"]) for row in entries)==80,
        "backfill_provider_identity_frozen":len(provider_ids)==1,
        "backfill_geometry_identity_resolved_all_roots":
            all(row["static_geometry_fingerprint"] for row in entries),
        "gpu_hidden":True,
    },
    "source_before":{
        "packing_puct_executor.py":EXPECTED_EXECUTOR_SHA,
        "packing_puct_tree_snapshot.py":EXPECTED_SNAPSHOT_SHA,
        "resumable_search_wave.py":EXPECTED_SEARCH_SHA,
    },
    "source_after":{
        "packing_puct_executor.py":sha(EXECUTOR),
        "packing_puct_tree_snapshot.py":sha(SNAPSHOT),
        "resumable_search_wave.py":sha(SEARCH),
    },
    "test_file":{
        "path":str(TEST_FILE),
        "sha256":sha(TEST_FILE),
    },
    "backfill_manifest":{
        "path":str(BACKFILL_MANIFEST),
        "sha256":sha(BACKFILL_MANIFEST),
        "root_count":len(entries),
        "rejected_action_count":
            sum(len(row["rejected_actions"]) for row in entries),
    },
    "source_modified":True,
    "formal_runner_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY_PATCH
then
  rollback 30
fi

if ! "$PYTHON" -m py_compile "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$TEST_FILE"; then
  rollback 31
fi

if ! CUDA_VISIBLE_DEVICES="" \
     PYTHONPATH="$PROJECT/src:$PROJECT" \
     "$PYTHON" -m pytest -q \
     "$TEST_FILE" \
     "$PROJECT/tests/unit/mcts/test_childless_expanded_retry_contract.py"; then
  rollback 32
fi

if ! CUDA_VISIBLE_DEVICES="" \
     PYTHONPATH="$PROJECT/src:$PROJECT" \
     "$PYTHON" - "$REPORT" "$BACKFILL_MANIFEST" >"$OUT/details.txt" <<'PY_VERIFY'
import json,hashlib,pathlib,sys

report=json.load(open(sys.argv[1]))
manifest=json.load(open(sys.argv[2]))

def sha(path):
    return hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()

for row in manifest["entries"]:
    path=pathlib.Path(row["source_wave3_snapshot_path"])
    if not path.is_file():
        raise RuntimeError("source wave3 snapshot disappeared")
    if sha(path)!=row["source_wave3_snapshot_sha256"]:
        raise RuntimeError("source wave3 snapshot changed")

print("CLASSIFICATION="+report["classification"])
print("NEXT_ACTION="+report["next_action"])
for key,value in sorted(report["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))
for name,value in report["source_before"].items():
    print("SOURCE_BEFORE %s=%s"%(name,value))
for name,value in report["source_after"].items():
    print("SOURCE_AFTER %s=%s"%(name,value))
print("TEST_FILE="+report["test_file"]["path"])
print("TEST_FILE_SHA256="+report["test_file"]["sha256"])
print("BACKFILL_MANIFEST="+report["backfill_manifest"]["path"])
print("BACKFILL_MANIFEST_SHA256="+report["backfill_manifest"]["sha256"])
print("BACKFILL_ROOT_COUNT="+str(report["backfill_manifest"]["root_count"]))
print("BACKFILL_REJECTED_ACTION_COUNT="+str(report["backfill_manifest"]["rejected_action_count"]))
print("SOURCE_WAVE3_SNAPSHOTS_UNCHANGED=true")
PY_VERIFY
then
  rollback 33
fi

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R19_$(grep '^CLASSIFICATION=' "$OUT/details.txt" | cut -d= -f2-)"
  echo "AUDIT_MODE=PRODUCTION_SOURCE_PATCH_TEST_AND_BACKFILL_MANIFEST_FREEZE_NO_GPU"
  echo "SOURCE_MODIFIED=true"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "ROLLBACK_PERFORMED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |SOURCE_BEFORE |SOURCE_AFTER |TEST_FILE|TEST_FILE_SHA256|BACKFILL_MANIFEST|BACKFILL_MANIFEST_SHA256|BACKFILL_ROOT_COUNT|BACKFILL_REJECTED_ACTION_COUNT|SOURCE_WAVE3_SNAPSHOTS_UNCHANGED)' \
    "$OUT/details.txt" || true
  echo "REPORT=$REPORT"
  echo "BACKUP_DIR=$BACKUP_DIR"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
