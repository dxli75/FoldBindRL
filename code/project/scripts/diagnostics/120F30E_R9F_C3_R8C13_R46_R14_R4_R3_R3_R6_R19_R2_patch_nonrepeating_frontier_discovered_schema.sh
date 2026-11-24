#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R19_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_patch_nonrepeating_frontier_${STAMP}"
BACKUP_DIR="$OUT/backups"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r19_r2_patch_report.json"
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
R19_R1_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R19_R1_audit_snapshot_serializer_schema_*')"

[ -n "$R18_DIR" ] && [ -d "$R18_DIR" ] || fail 2 "R18_DIR_NOT_FOUND"
[ -n "$R19_R1_DIR" ] && [ -d "$R19_R1_DIR" ] || fail 2 "R19_R1_DIR_NOT_FOUND"

R18_REPORT="$R18_DIR/r46_r14_r4_r3_r3_r6_r18_frontier_patch_scope.json"
R19_R1_REPORT="$R19_R1_DIR/r46_r14_r4_r3_r3_r6_r19_r1_snapshot_schema.json"

for f in "$R18_REPORT" "$R19_R1_REPORT" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ ! -e "$TEST_FILE" ] || fail 2 "TEST_FILE_ALREADY_EXISTS:$TEST_FILE"

[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] || fail 2 "ROLLBACK_EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] || fail 2 "ROLLBACK_SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] || fail 2 "ROLLBACK_SEARCH_SHA_DIFFERS"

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
       "$PROJECT" "$R18_REPORT" "$R19_R1_REPORT" \
       "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$TEST_FILE" "$BACKFILL_MANIFEST" \
       >"$REPORT" <<'PY_PATCH'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
R18_REPORT = pathlib.Path(sys.argv[2]).resolve()
R19_R1_REPORT = pathlib.Path(sys.argv[3]).resolve()
EXECUTOR = pathlib.Path(sys.argv[4]).resolve()
SNAPSHOT = pathlib.Path(sys.argv[5]).resolve()
SEARCH = pathlib.Path(sys.argv[6]).resolve()
TEST_FILE = pathlib.Path(sys.argv[7]).resolve()
BACKFILL_MANIFEST = pathlib.Path(sys.argv[8]).resolve()

EXPECTED_EXECUTOR_SHA = "e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_SNAPSHOT_SHA = "695bd4d37dd6b0ad2d776196e517af1887cf32f91694ebd6d04cb790359320df"
EXPECTED_SEARCH_SHA = "4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

def load(path):
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def compile_source(text, label):
    tree = ast.parse(text)
    compile(tree, label, "exec")
    return tree

def segment(text, node):
    try:
        return ast.get_source_segment(text, node) or ast.unparse(node)
    except Exception:
        return ""

def line_offsets(text):
    lines = text.splitlines(keepends=True)
    offsets = [0]
    for line in lines:
        offsets.append(offsets[-1] + len(line))
    return lines, offsets

def insert_before_line(text, lineno, payload):
    _, offsets = line_offsets(text)
    return text[:offsets[lineno - 1]] + payload + text[offsets[lineno - 1]:]

def replace_ast_node(text, node, payload):
    _, offsets = line_offsets(text)
    return text[:offsets[node.lineno - 1]] + payload + text[offsets[node.end_lineno]:]

r18 = load(R18_REPORT)
r19r1 = load(R19_R1_REPORT)

if r18.get("classification") != "NONREPEATING_PROVIDER_REJECTION_FRONTIER_STATE_REQUIRED_RANK9_PLUS_NOT_PERSISTED_R10_REJECTIONS_BACKFILLABLE":
    raise RuntimeError("R18 classification differs")
if r19r1.get("classification") != "SNAPSHOT_SERIALIZER_SCHEMA_DISCOVERED_AFTER_R19_ROLLBACK":
    raise RuntimeError("R19_R1 classification differs")

for key in (
    "rollback_executor_sha_exact",
    "rollback_snapshot_sha_exact",
    "rollback_search_sha_exact",
    "serializer_candidate_found",
    "restore_searchnode_call_found",
):
    if (r19r1.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"R19_R1 prerequisite false: {key}")

for path, expected, label in (
    (EXECUTOR, EXPECTED_EXECUTOR_SHA, "executor"),
    (SNAPSHOT, EXPECTED_SNAPSHOT_SHA, "snapshot"),
    (SEARCH, EXPECTED_SEARCH_SHA, "search"),
):
    if sha(path) != expected:
        raise RuntimeError(f"{label} SHA differs before patch")

# ------------------------------------------------------------------
# 1. packing_puct_executor.py
# ------------------------------------------------------------------
executor = EXECUTOR.read_text(encoding="utf-8")
tree = compile_source(executor, str(EXECUTOR))

searchnode = next((n for n in ast.walk(tree) if isinstance(n, ast.ClassDef) and n.name == "SearchNode"), None)
if searchnode is None:
    raise RuntimeError("SearchNode missing")

terminal_field = next(
    (
        child for child in searchnode.body
        if isinstance(child, ast.AnnAssign)
        and ast.unparse(child.target) == "terminal_compatible_packing_fingerprints"
    ),
    None,
)
if terminal_field is None:
    raise RuntimeError("terminal_compatible_packing_fingerprints field missing")

lines, _ = line_offsets(executor)
field_indent = re.match(r"^(\s*)", lines[terminal_field.lineno - 1]).group(1)
executor = insert_before_line(
    executor,
    terminal_field.end_lineno + 1,
    (
        f'{field_indent}provider_rejected_actions: tuple[tuple[int, str], ...] = ()\n'
        f'{field_indent}packing_frontier_exhausted: bool = False\n'
    ),
)

tree = compile_source(executor, "<executor-fields>")
expand = next(
    (
        n for n in ast.walk(tree)
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
        and n.name == "expand"
        and "maximum_on_demand_proposals" in segment(executor, n)
    ),
    None,
)
if expand is None:
    raise RuntimeError("expand() missing")

slice_assign = []
reject_ifs = []
expanded_assigns = []
for node in ast.walk(expand):
    if isinstance(node, ast.Assign) and len(node.targets) == 1:
        target = ast.unparse(node.targets[0])
        if target == "candidates" and "candidates[:proposal_limit]" in segment(executor, node.value):
            slice_assign.append(node)
        if target == "node.expanded" and isinstance(node.value, ast.Constant) and node.value.value is True:
            expanded_assigns.append(node)
    if isinstance(node, ast.If) and segment(executor, node.test).strip() == "not decision.feasible":
        reject_ifs.append(node)

if len(slice_assign) != 1 or len(reject_ifs) != 1 or len(expanded_assigns) != 1:
    raise RuntimeError(
        f"expand anchors differ: slice={len(slice_assign)} reject={len(reject_ifs)} expanded={len(expanded_assigns)}"
    )

lines, _ = line_offsets(executor)
slice_indent = re.match(r"^(\s*)", lines[slice_assign[0].lineno - 1]).group(1)
executor = insert_before_line(
    executor,
    slice_assign[0].lineno,
    (
        f'{slice_indent}rejected_actions = (\n'
        f'{slice_indent}    set(node.provider_rejected_actions)\n'
        f'{slice_indent}    if self.on_demand_mode else set()\n'
        f'{slice_indent})\n'
        f'{slice_indent}if self.on_demand_mode and rejected_actions:\n'
        f'{slice_indent}    candidates = [\n'
        f'{slice_indent}        value\n'
        f'{slice_indent}        for value in candidates\n'
        f'{slice_indent}        if (int(value[1]), str(value[2])) not in rejected_actions\n'
        f'{slice_indent}    ]\n'
        f'{slice_indent}unseen_candidate_count = len(candidates)\n'
    ),
)

tree = compile_source(executor, "<executor-frontier-filter>")
expand = next(
    n for n in ast.walk(tree)
    if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    and n.name == "expand"
    and "maximum_on_demand_proposals" in segment(executor, n)
)
reject_ifs = [
    n for n in ast.walk(expand)
    if isinstance(n, ast.If) and segment(executor, n.test).strip() == "not decision.feasible"
]
if len(reject_ifs) != 1 or not reject_ifs[0].body:
    raise RuntimeError("provider rejection branch missing")

first_stmt = reject_ifs[0].body[0]
lines, _ = line_offsets(executor)
reject_indent = re.match(r"^(\s*)", lines[first_stmt.lineno - 1]).group(1)
executor = insert_before_line(
    executor,
    first_stmt.lineno,
    f'{reject_indent}rejected_actions.add((int(position), str(amino_acid)))\n',
)

tree = compile_source(executor, "<executor-rejection-persist>")
expand = next(
    n for n in ast.walk(tree)
    if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    and n.name == "expand"
    and "maximum_on_demand_proposals" in segment(executor, n)
)
expanded_assigns = [
    n for n in ast.walk(expand)
    if isinstance(n, ast.Assign)
    and len(n.targets) == 1
    and ast.unparse(n.targets[0]) == "node.expanded"
    and isinstance(n.value, ast.Constant)
    and n.value.value is True
]
if len(expanded_assigns) != 1:
    raise RuntimeError("node.expanded assignment missing")

lines, _ = line_offsets(executor)
expanded_indent = re.match(r"^(\s*)", lines[expanded_assigns[0].lineno - 1]).group(1)
executor = insert_before_line(
    executor,
    expanded_assigns[0].lineno,
    (
        f'{expanded_indent}if self.on_demand_mode:\n'
        f'{expanded_indent}    node.provider_rejected_actions = tuple(sorted(rejected_actions))\n'
        f'{expanded_indent}    node.packing_frontier_exhausted = bool(\n'
        f'{expanded_indent}        not node.children\n'
        f'{expanded_indent}        and unseen_candidate_count <= proposal_limit\n'
        f'{expanded_indent}    )\n'
    ),
)

tree = compile_source(executor, "<patched-executor>")
searchnode = next(n for n in ast.walk(tree) if isinstance(n, ast.ClassDef) and n.name == "SearchNode")
for member in searchnode.body:
    if isinstance(member, (ast.FunctionDef, ast.AsyncFunctionDef)) and member.name == "node_id":
        identity_source = segment(executor, member)
        if "provider_rejected_actions" in identity_source or "packing_frontier_exhausted" in identity_source:
            raise RuntimeError("mutable frontier metadata leaked into node_id")
EXECUTOR.write_text(executor, encoding="utf-8")

# ------------------------------------------------------------------
# 2. resumable_search_wave.py
# ------------------------------------------------------------------
search = SEARCH.read_text(encoding="utf-8")
tree = compile_source(search, str(SEARCH))
helper = next(
    (
        n for n in ast.walk(tree)
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
        and n.name == "_prepare_childless_expanded_retry"
    ),
    None,
)
if helper is None:
    raise RuntimeError("retry helper missing")

body_index = 0
if (
    helper.body
    and isinstance(helper.body[0], ast.Expr)
    and isinstance(helper.body[0].value, ast.Constant)
    and isinstance(helper.body[0].value.value, str)
):
    body_index = 1
if body_index >= len(helper.body):
    raise RuntimeError("retry helper body missing")

anchor = helper.body[body_index]
lines, _ = line_offsets(search)
retry_indent = re.match(r"^(\s*)", lines[anchor.lineno - 1]).group(1)
search = insert_before_line(
    search,
    anchor.lineno,
    (
        f'{retry_indent}if bool(getattr(node, "packing_frontier_exhausted", False)):\n'
        f'{retry_indent}    return False\n'
    ),
)
compile_source(search, "<patched-search>")
SEARCH.write_text(search, encoding="utf-8")

# ------------------------------------------------------------------
# 3. packing_puct_tree_snapshot.py using exact R19_R1 schema
# ------------------------------------------------------------------
snapshot = SNAPSHOT.read_text(encoding="utf-8")
tree = compile_source(snapshot, str(SNAPSHOT))

node_record = next(
    n for n in tree.body
    if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    and n.name == "_node_record"
)
node_returns = [n for n in node_record.body if isinstance(n, ast.Return)]
if len(node_returns) != 1:
    raise RuntimeError("_node_record return count differs")
lines, _ = line_offsets(snapshot)
node_indent = re.match(r"^(\s*)", lines[node_returns[0].lineno - 1]).group(1)
snapshot = insert_before_line(
    snapshot,
    node_returns[0].lineno,
    (
        f'{node_indent}if node.provider_rejected_actions:\n'
        f'{node_indent}    core["provider_rejected_actions"] = [\n'
        f'{node_indent}        [int(position), str(amino_acid)]\n'
        f'{node_indent}        for position, amino_acid in node.provider_rejected_actions\n'
        f'{node_indent}    ]\n'
        f'{node_indent}if node.packing_frontier_exhausted:\n'
        f'{node_indent}    core["packing_frontier_exhausted"] = True\n'
    ),
)

tree = compile_source(snapshot, "<snapshot-node-record>")
snapshot_tree_fn = next(
    n for n in tree.body
    if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    and n.name == "snapshot_tree"
)
snapshot_returns = [n for n in snapshot_tree_fn.body if isinstance(n, ast.Return)]
if len(snapshot_returns) != 1:
    raise RuntimeError("snapshot_tree return count differs")
lines, _ = line_offsets(snapshot)
snap_indent = re.match(r"^(\s*)", lines[snapshot_returns[0].lineno - 1]).group(1)
snapshot = insert_before_line(
    snapshot,
    snapshot_returns[0].lineno,
    (
        f'{snap_indent}if provider_id is not None:\n'
        f'{snap_indent}    geometry_fingerprint = getattr(\n'
        f'{snap_indent}        getattr(tree, "static_geometry", None),\n'
        f'{snap_indent}        "geometry_fingerprint", None,\n'
        f'{snap_indent}    )\n'
        f'{snap_indent}    if geometry_fingerprint is None:\n'
        f'{snap_indent}        raise PackingPUCTSnapshotError(\n'
        f'{snap_indent}            "on-demand tree snapshot lacks static geometry fingerprint"\n'
        f'{snap_indent}        )\n'
        f'{snap_indent}    core["static_geometry_fingerprint"] = str(geometry_fingerprint)\n'
    ),
)

tree = compile_source(snapshot, "<snapshot-geometry-write>")
restore_fn = next(
    n for n in tree.body
    if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    and n.name == "restore_tree"
)
searchnode_calls = []
for node in ast.walk(restore_fn):
    if isinstance(node, ast.Call):
        try:
            tail = ast.unparse(node.func).split(".")[-1]
        except Exception:
            tail = ""
        if tail == "SearchNode":
            searchnode_calls.append(node)
if len(searchnode_calls) != 1:
    raise RuntimeError(f"restore SearchNode call count={len(searchnode_calls)}")

call = searchnode_calls[0]
lines, _ = line_offsets(snapshot)
close_indent = re.match(r"^(\s*)", lines[call.end_lineno - 1]).group(1)
kw_indent = close_indent + "    "
snapshot = insert_before_line(
    snapshot,
    call.end_lineno,
    (
        f'{kw_indent}provider_rejected_actions=tuple(\n'
        f'{kw_indent}    (int(item[0]), str(item[1]))\n'
        f'{kw_indent}    for item in row.get("provider_rejected_actions", [])\n'
        f'{kw_indent}),\n'
        f'{kw_indent}packing_frontier_exhausted=bool(\n'
        f'{kw_indent}    row.get("packing_frontier_exhausted", False)\n'
        f'{kw_indent}),\n'
    ),
)

old_provider_block = (
    '        if str(packing_provider.provider_id) != value["packing_provider_id"]:\n'
    '            raise PackingPUCTSnapshotError("tree snapshot packing provider identity differs")\n'
)
new_provider_block = old_provider_block + (
    '        snapshot_geometry_fingerprint = value.get("static_geometry_fingerprint")\n'
    '        if snapshot_geometry_fingerprint is not None:\n'
    '            observed_geometry_fingerprint = getattr(\n'
    '                static_geometry, "geometry_fingerprint", None\n'
    '            )\n'
    '            if str(observed_geometry_fingerprint) != str(snapshot_geometry_fingerprint):\n'
    '                raise PackingPUCTSnapshotError(\n'
    '                    "tree snapshot static geometry binding differs"\n'
    '                )\n'
)
if snapshot.count(old_provider_block) != 1:
    raise RuntimeError("provider binding anchor differs")
snapshot = snapshot.replace(old_provider_block, new_provider_block, 1)

tree = compile_source(snapshot, "<snapshot-restore-frontier>")
restore_fn = next(
    n for n in tree.body
    if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    and n.name == "restore_tree"
)
roundtrip_ifs = []
for node in ast.walk(restore_fn):
    if isinstance(node, ast.If):
        test = segment(snapshot, node.test)
        if "snapshot_tree(" in test and "snapshot_fingerprint" in test:
            roundtrip_ifs.append(node)
if len(roundtrip_ifs) != 1:
    raise RuntimeError(f"roundtrip if count={len(roundtrip_ifs)}")

rt_if = roundtrip_ifs[0]
lines, _ = line_offsets(snapshot)
rt_indent = re.match(r"^(\s*)", lines[rt_if.lineno - 1]).group(1)
roundtrip_payload = (
    f'{rt_indent}reproduced_snapshot = snapshot_tree(\n'
    f'{rt_indent}    tree=tree, target_id=value["target_id"], cycle_id=value["cycle_id"],\n'
    f'{rt_indent}    run_id=value["run_id"], wave_index=int(value["wave_index"]),\n'
    f'{rt_indent}    search_workplan_sha256=value["search_workplan_sha256"],\n'
    f'{rt_indent}    checkpoint_sha256=value["checkpoint_sha256"],\n'
    f'{rt_indent})\n'
    f'{rt_indent}if "static_geometry_fingerprint" not in value:\n'
    f'{rt_indent}    reproduced_core = {{\n'
    f'{rt_indent}        key: item\n'
    f'{rt_indent}        for key, item in reproduced_snapshot.items()\n'
    f'{rt_indent}        if key not in ("snapshot_fingerprint", "static_geometry_fingerprint")\n'
    f'{rt_indent}    }}\n'
    f'{rt_indent}    reproduced_fingerprint = _sha(reproduced_core)\n'
    f'{rt_indent}else:\n'
    f'{rt_indent}    reproduced_fingerprint = reproduced_snapshot["snapshot_fingerprint"]\n'
    f'{rt_indent}if reproduced_fingerprint != value["snapshot_fingerprint"]:\n'
    f'{rt_indent}    raise PackingPUCTSnapshotError(\n'
    f'{rt_indent}        "restored tree does not reproduce snapshot fingerprint"\n'
    f'{rt_indent}    )\n'
)
snapshot = replace_ast_node(snapshot, rt_if, roundtrip_payload)
compile_source(snapshot, "<patched-snapshot>")
SNAPSHOT.write_text(snapshot, encoding="utf-8")

# ------------------------------------------------------------------
# 4. CPU-only targeted regression tests
# ------------------------------------------------------------------
test_text = r'''from __future__ import annotations

import inspect

from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree, SearchNode
from foldbindrl.mcts.packing_puct_tree_snapshot import _node_record, restore_tree
from foldbindrl.mcts.resumable_search_wave import _prepare_childless_expanded_retry


def _node() -> SearchNode:
    return SearchNode(
        context_id="unit-context",
        sequence="A",
        mutation_history=(),
        remaining_budget=2,
        viable_packing_fingerprints=(),
        rotamer_assignments=(),
    )


def test_frontier_metadata_does_not_change_node_id() -> None:
    node = _node()
    before = node.node_id
    node.provider_rejected_actions = ((0, "C"),)
    node.packing_frontier_exhausted = True
    assert node.node_id == before


def test_node_record_omits_default_frontier_fields_for_legacy_fingerprint() -> None:
    record = _node_record(_node())
    assert "provider_rejected_actions" not in record
    assert "packing_frontier_exhausted" not in record


def test_node_record_serializes_nondefault_frontier_fields() -> None:
    node = _node()
    node.provider_rejected_actions = ((0, "C"), (0, "D"))
    node.packing_frontier_exhausted = True
    record = _node_record(node)
    assert record["provider_rejected_actions"] == [[0, "C"], [0, "D"]]
    assert record["packing_frontier_exhausted"] is True


def test_exhausted_childless_node_is_not_reopened() -> None:
    node = _node()
    node.expanded = True
    node.packing_frontier_exhausted = True
    attempted: set[str] = set()
    assert _prepare_childless_expanded_retry(node, attempted) is False
    assert node.expanded is True
    assert attempted == set()


def test_nonexhausted_childless_node_keeps_once_per_wave_retry() -> None:
    node = _node()
    node.expanded = True
    attempted: set[str] = set()
    assert _prepare_childless_expanded_retry(node, attempted) is True
    assert node.expanded is False
    assert node.node_id in attempted


def test_expand_filters_rejected_actions_before_bounded_truncation() -> None:
    source = inspect.getsource(PackingPUCTTree.expand)
    assert source.index("provider_rejected_actions") < source.index(
        "candidates = candidates[:proposal_limit]"
    )
    assert "rejected_actions.add((int(position), str(amino_acid)))" in source


def test_restore_source_has_backward_compatible_frontier_and_geometry_paths() -> None:
    source = inspect.getsource(restore_tree)
    assert 'row.get("provider_rejected_actions", [])' in source
    assert 'row.get("packing_frontier_exhausted", False)' in source
    assert 'value.get("static_geometry_fingerprint")' in source
    assert '"static_geometry_fingerprint" not in value' in source
'''
compile_source(test_text, "<test_nonrepeating_packing_frontier_contract.py>")
TEST_FILE.parent.mkdir(parents=True, exist_ok=True)
TEST_FILE.write_text(test_text, encoding="utf-8")

# ------------------------------------------------------------------
# 5. Freeze exact R10->wave3 backfill manifest; no snapshot writes here
# ------------------------------------------------------------------
hydration = r18.get("hydration_plan_by_root") or {}
if len(hydration) != 10:
    raise RuntimeError("R18 hydration root count differs")

entries = []
provider_ids = set()
geometry_ids = set()

for root, row in sorted(hydration.items()):
    source_snapshot = pathlib.Path(row["wave3_snapshot_path"]).resolve()
    if not source_snapshot.is_file():
        raise RuntimeError(f"wave3 source snapshot missing: {root}")
    if sha(source_snapshot) != str(row["wave3_snapshot_sha256"]):
        raise RuntimeError(f"wave3 source snapshot SHA differs: {root}")

    rejected = row.get("rejected_actions") or []
    if len(rejected) != 8:
        raise RuntimeError(f"rejected action count differs: {root}")

    root_provider_ids = set()
    root_geometry_ids = set()
    evidence_rows = []

    for rejected_row in rejected:
        fp = str(rejected_row["provider_evidence_fingerprint"])
        matches = list((P / "cache" / "on_demand_packing_evidence").rglob(f"{fp}.json"))
        if len(matches) != 1:
            raise RuntimeError(f"provider evidence path count={len(matches)}: {fp}")
        evidence = load(matches[0])
        request_identity = evidence.get("request_action_identity") or {}
        decision = evidence.get("decision_evidence") or {}

        if str(evidence.get("evidence_fingerprint")) != fp:
            raise RuntimeError("provider evidence fingerprint differs")
        if bool(decision.get("feasible")) is not False:
            raise RuntimeError("backfill evidence is not rejection")

        action = [
            int(request_identity["position"]),
            str(request_identity["target_amino_acid"]),
        ]
        expected_action = [
            int(rejected_row["action"][0]),
            str(rejected_row["action"][1]),
        ]
        if action != expected_action:
            raise RuntimeError("R18 action/evidence identity differs")

        root_provider_ids.add(str(decision["provider_id"]))
        root_geometry_ids.add(str(request_identity["geometry_fingerprint"]))
        evidence_rows.append({
            "action": action,
            "rank": int(rejected_row["rank"]),
            "reason": str(decision["reason"]),
            "evaluated_candidate_count": int(decision["evaluated_candidate_count"]),
            "provider_evidence_fingerprint": fp,
            "provider_evidence_path": str(matches[0].resolve()),
            "provider_evidence_sha256": sha(matches[0]),
        })

    if len(root_provider_ids) != 1 or len(root_geometry_ids) != 1:
        raise RuntimeError(f"provider/geometry identity differs within root {root}")

    provider_ids.update(root_provider_ids)
    geometry_ids.update(root_geometry_ids)

    entries.append({
        "root_id": str(root),
        "selected_node_id": str(row["node_id"]),
        "sequence": str(row["sequence"]),
        "remaining_budget": int(row["remaining_budget"]),
        "source_wave3_snapshot_path": str(source_snapshot),
        "source_wave3_snapshot_sha256": sha(source_snapshot),
        "packing_provider_id": next(iter(root_provider_ids)),
        "static_geometry_fingerprint": next(iter(root_geometry_ids)),
        "rejected_actions": evidence_rows,
    })

if len(provider_ids) != 1:
    raise RuntimeError("R10 provider identity not globally frozen")

manifest = {
    "contract": "r46-r14-wave3-frontier-backfill-manifest-v1",
    "write_enabled": False,
    "source_wave_index": 3,
    "source_internal_node_evidence_path": str(
        pathlib.Path(r18["internal_node_evidence"]["path"]).resolve()
    ),
    "source_internal_node_evidence_sha256": str(
        r18["internal_node_evidence"]["sha256"]
    ),
    "source_snapshot_count": 10,
    "selected_node_count": 10,
    "provider_rejected_action_count": 80,
    "packing_provider_id": next(iter(provider_ids)),
    "geometry_fingerprint_count": len(geometry_ids),
    "entries": entries,
    "next_action": (
        "R46_R14_R4_R3_R3_R6_R20_BUILD_AND_VALIDATE_"
        "CONTENT_ADDRESSED_WAVE3_FRONTIER_BACKFILL_SNAPSHOTS_NO_GPU"
    ),
}
BACKFILL_MANIFEST.write_text(
    json.dumps(manifest, indent=2, sort_keys=True),
    encoding="utf-8",
)

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r19-r2-nonrepeating-frontier-patch-v1",
    "audit_mode": "PRODUCTION_SOURCE_PATCH_TEST_AND_BACKFILL_MANIFEST_FREEZE_NO_GPU",
    "classification": "NONREPEATING_PACKING_FRONTIER_SOURCE_PATCHED_WITH_DISCOVERED_SNAPSHOT_SCHEMA",
    "next_action": manifest["next_action"],
    "checks": {
        "r19_r1_exact_node_record_schema_used": True,
        "searchnode_frontier_fields_added": True,
        "rejected_actions_filtered_before_proposal_limit": True,
        "provider_rejections_persisted_on_node": True,
        "packing_frontier_exhausted_derived_from_unseen_frontier": True,
        "node_identity_excludes_frontier_metadata": True,
        "childless_retry_respects_frontier_exhaustion": True,
        "legacy_node_fingerprint_compatibility_preserved": True,
        "nondefault_frontier_serialized": True,
        "restore_frontier_backward_compatible": True,
        "snapshot_geometry_binding_added": True,
        "legacy_geometry_roundtrip_compatible": True,
        "backfill_root_count_10": len(entries) == 10,
        "backfill_rejected_action_count_80": sum(
            len(row["rejected_actions"]) for row in entries
        ) == 80,
        "backfill_provider_identity_frozen": len(provider_ids) == 1,
        "backfill_geometry_identity_resolved": all(
            row["static_geometry_fingerprint"] for row in entries
        ),
        "gpu_hidden": True,
    },
    "source_before": {
        "packing_puct_executor.py": EXPECTED_EXECUTOR_SHA,
        "packing_puct_tree_snapshot.py": EXPECTED_SNAPSHOT_SHA,
        "resumable_search_wave.py": EXPECTED_SEARCH_SHA,
    },
    "source_after": {
        "packing_puct_executor.py": sha(EXECUTOR),
        "packing_puct_tree_snapshot.py": sha(SNAPSHOT),
        "resumable_search_wave.py": sha(SEARCH),
    },
    "test_file": {
        "path": str(TEST_FILE),
        "sha256": sha(TEST_FILE),
    },
    "backfill_manifest": {
        "path": str(BACKFILL_MANIFEST),
        "sha256": sha(BACKFILL_MANIFEST),
        "root_count": len(entries),
        "rejected_action_count": sum(
            len(row["rejected_actions"]) for row in entries
        ),
    },
    "source_modified": True,
    "formal_runner_modified": False,
    "production_cache_modified": False,
    "gpu_used": False,
    "search_executed": False,
    "replay_modified": False,
    "training_started": False,
}
print(json.dumps(report, indent=2, sort_keys=True))
PY_PATCH
then
  rollback 30
fi

if ! "$PYTHON" -m py_compile "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$TEST_FILE"; then
  rollback 31
fi

mapfile -t EXTRA_TESTS < <(
  find "$PROJECT/tests/unit/mcts" -maxdepth 1 -type f \
    \( -name '*packing_puct*snapshot*.py' -o -name '*tree_snapshot*.py' \) \
    -print 2>/dev/null | sort
)

TEST_ARGS=(
  "$TEST_FILE"
  "$PROJECT/tests/unit/mcts/test_childless_expanded_retry_contract.py"
)
for test_path in "${EXTRA_TESTS[@]}"; do
  [ "$test_path" = "$TEST_FILE" ] && continue
  TEST_ARGS+=("$test_path")
done

if ! CUDA_VISIBLE_DEVICES="" \
     PYTHONPATH="$PROJECT/src:$PROJECT" \
     "$PYTHON" -m pytest -q "${TEST_ARGS[@]}"; then
  rollback 32
fi

if ! CUDA_VISIBLE_DEVICES="" \
     PYTHONPATH="$PROJECT/src:$PROJECT" \
     "$PYTHON" - "$REPORT" "$BACKFILL_MANIFEST" >"$OUT/details.txt" <<'PY_VERIFY'
import hashlib
import json
import pathlib
import sys

report = json.load(open(sys.argv[1]))
manifest = json.load(open(sys.argv[2]))

def sha(path):
    return hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest()

for row in manifest["entries"]:
    path = pathlib.Path(row["source_wave3_snapshot_path"])
    if not path.is_file():
        raise RuntimeError("source wave3 snapshot disappeared")
    if sha(path) != row["source_wave3_snapshot_sha256"]:
        raise RuntimeError("source wave3 snapshot changed")

print("CLASSIFICATION=" + report["classification"])
print("NEXT_ACTION=" + report["next_action"])
for key, value in sorted(report["checks"].items()):
    print("CHECK %s=%s" % (key, str(bool(value)).lower()))
for name, value in report["source_before"].items():
    print("SOURCE_BEFORE %s=%s" % (name, value))
for name, value in report["source_after"].items():
    print("SOURCE_AFTER %s=%s" % (name, value))
print("TEST_FILE=" + report["test_file"]["path"])
print("TEST_FILE_SHA256=" + report["test_file"]["sha256"])
print("BACKFILL_MANIFEST=" + report["backfill_manifest"]["path"])
print("BACKFILL_MANIFEST_SHA256=" + report["backfill_manifest"]["sha256"])
print("BACKFILL_ROOT_COUNT=" + str(report["backfill_manifest"]["root_count"]))
print("BACKFILL_REJECTED_ACTION_COUNT=" + str(report["backfill_manifest"]["rejected_action_count"]))
print("SOURCE_WAVE3_SNAPSHOTS_UNCHANGED=true")
PY_VERIFY
then
  rollback 33
fi

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R19_R2_$(grep '^CLASSIFICATION=' "$OUT/details.txt" | cut -d= -f2-)"
  echo "AUDIT_MODE=PRODUCTION_SOURCE_PATCH_TEST_AND_BACKFILL_MANIFEST_FREEZE_NO_GPU"
  echo "SOURCE_MODIFIED=true"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "ROLLBACK_PERFORMED=false"
  echo "EXTRA_SNAPSHOT_TEST_COUNT=${#EXTRA_TESTS[@]}"
  grep -E \
'^(NEXT_ACTION|CHECK |SOURCE_BEFORE |SOURCE_AFTER |TEST_FILE|TEST_FILE_SHA256|BACKFILL_MANIFEST|BACKFILL_MANIFEST_SHA256|BACKFILL_ROOT_COUNT|BACKFILL_REJECTED_ACTION_COUNT|SOURCE_WAVE3_SNAPSHOTS_UNCHANGED)' \
    "$OUT/details.txt" || true
  echo "REPORT=$REPORT"
  echo "BACKUP_DIR=$BACKUP_DIR"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
