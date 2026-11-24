#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R4"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
RUNTIME="$PROJECT/src/foldbindrl/mcts/puct_packing_receipt_runtime.py"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_puct_receipt_runtime_canary.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_wire_mandatory_receipt_runtime_into_puct_canary.log"
BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R4_STATUS=FAIL\n'
    printf 'RC=1516\n'
    printf 'REASON=%s\n' "$reason"
    printf 'REAL_PUCT_SEARCH_EXECUTED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'BACKUP=%s\n' "$BACKUP"
    printf 'STDERR=%s\n' "$STDERR"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

for required in \
  "$EXECUTOR" \
  "$PROJECT/src/foldbindrl/mcts/live_packing_receipt_adapter.py" \
  "$PROJECT/src/foldbindrl/mcts/mandatory_packing_receipt_persistence.py"; do
  [[ -f "$required" ]] || fail "MISSING_REQUIRED_RUNTIME:${required}"
done
cp -a "$EXECUTOR" "$BACKUP/"
[[ ! -e "$RUNTIME" ]] || cp -a "$RUNTIME" "$BACKUP/"

cat > "$RUNTIME" <<'PY'
"""Exactly-once formal receipt commit at the PUCT accepted-child boundary."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any, Mapping

from .live_packing_receipt_adapter import persist_bound_receipt


class PUCTPackingReceiptRuntimeError(RuntimeError):
    pass


class PUCTPackingReceiptRuntime:
    def __init__(self, *, raw_evidence_root: str | Path, receipt_root: str | Path) -> None:
        self.raw_evidence_root = Path(raw_evidence_root)
        self.receipt_root = Path(receipt_root)
        self.commit_count = 0
        self.receipt_paths: list[str] = []

    def commit_feasible_child(
        self, *, request: Any, decision: Any, tree: Any, child: Any,
        static_geometry: Any, provider: Any,
    ) -> tuple[Path, ...]:
        if not bool(getattr(decision, "feasible", False)):
            raise PUCTPackingReceiptRuntimeError("cannot commit a rejected decision")
        task = tree.task
        root_id = str(task.get("root_id", ""))
        tree_id = str(task.get("tree_id", ""))
        source_context_id = str(tree.root_record.get("source_context_id", ""))
        if not root_id or not tree_id or not source_context_id:
            raise PUCTPackingReceiptRuntimeError(
                "PUCT root/tree/source binding is incomplete"
            )
        geometry_fp = str(getattr(static_geometry, "geometry_fingerprint", ""))
        if not geometry_fp:
            raise PUCTPackingReceiptRuntimeError("static geometry fingerprint is absent")
        context = tree.context
        anchors = context.get("directional_anchor_expectations", [])
        if not isinstance(anchors, list):
            raise PUCTPackingReceiptRuntimeError(
                "directional anchor expectations are not a list"
            )
        paths = []
        for fingerprint in decision.packing_fingerprints:
            raw_path = self.raw_evidence_root / f"{fingerprint}.json"
            if not raw_path.is_file():
                raise PUCTPackingReceiptRuntimeError(
                    f"raw packing evidence is absent: {fingerprint}"
                )
            wrapper = json.loads(raw_path.read_text())
            binding = {
                "request_fingerprint": str(request.request_fingerprint),
                "source_context_id": source_context_id,
                "verified_context_id": str(request.context_id),
                "pose_id": str(request.pose_id),
                "root_id": root_id,
                "tree_id": tree_id,
                "node_id": str(child.node_id),
                "mutation_history": [list(value) for value in child.mutation_history],
                "geometry_fingerprint": geometry_fp,
                "directional_anchor_expectations": anchors,
            }
            path = persist_bound_receipt(wrapper, binding, self.receipt_root)
            paths.append(path)
            self.receipt_paths.append(str(path))
        self.commit_count += len(paths)
        return tuple(paths)
PY

"$PYTHON" - "$EXECUTOR" <<'PY' 2>"$STDERR" || fail "PUCT_RECEIPT_HOOK_PATCH_FAILED"
import ast
import sys
from pathlib import Path

path = Path(sys.argv[1])
source = path.read_text()
if "packing_receipt_runtime: Any | None = None" in source:
    raise RuntimeError("PUCT receipt runtime is already wired")

old = '''        packing_provider: Any | None = None,
        static_geometry: Any | None = None,
        maximum_on_demand_proposals: int | None = None,
    ) -> None:'''
new = '''        packing_provider: Any | None = None,
        static_geometry: Any | None = None,
        maximum_on_demand_proposals: int | None = None,
        packing_receipt_runtime: Any | None = None,
    ) -> None:'''
if source.count(old) != 1:
    raise RuntimeError("PackingPUCTTree constructor anchor differs")
source = source.replace(old, new)

old = '''        self.packing_provider = packing_provider
        self.static_geometry = static_geometry
        self.on_demand_mode = packing_provider is not None
'''
new = '''        self.packing_provider = packing_provider
        self.static_geometry = static_geometry
        self.packing_receipt_runtime = packing_receipt_runtime
        self.on_demand_mode = packing_provider is not None
        if self.packing_receipt_runtime is not None and not self.on_demand_mode:
            raise PackingPUCTError("packing receipt runtime requires on-demand provider")
'''
if source.count(old) != 1:
    raise RuntimeError("PackingPUCTTree runtime assignment anchor differs")
source = source.replace(old, new)

old = '''            accepted.append((
                probability, position, amino_acid, previous,
                next_fingerprints, next_assignments,
            ))'''
new = '''            accepted.append((
                probability, position, amino_acid, previous,
                next_fingerprints, next_assignments,
                request if self.on_demand_mode else None,
                decision if self.on_demand_mode else None,
            ))'''
if source.count(old) != 1:
    raise RuntimeError("accepted on-demand proposal anchor differs")
source = source.replace(old, new)

old = '''        for probability, position, amino_acid, previous, next_fingerprints, next_assignments in accepted:
'''
new = '''        for (probability, position, amino_acid, previous, next_fingerprints,
             next_assignments, packing_request, packing_decision) in accepted:
'''
if source.count(old) != 1:
    raise RuntimeError("accepted proposal unpack anchor differs")
source = source.replace(old, new)

old = '''            if child.node_id in self.nodes:
                continue
            node.children[action.key] = child
            self.nodes[child.node_id] = child
'''
new = '''            if child.node_id in self.nodes:
                continue
            if self.packing_receipt_runtime is not None:
                self.packing_receipt_runtime.commit_feasible_child(
                    request=packing_request, decision=packing_decision,
                    tree=self, child=child, static_geometry=self.static_geometry,
                    provider=self.packing_provider,
                )
            node.children[action.key] = child
            self.nodes[child.node_id] = child
'''
if source.count(old) != 1:
    raise RuntimeError("child registration anchor differs")
source = source.replace(old, new)
ast.parse(source)
path.write_text(source)
PY

"$PYTHON" -m py_compile "$EXECUTOR" "$RUNTIME" 2>>"$STDERR" \
  || fail "PATCHED_PUCT_RUNTIME_COMPILE_FAILED"

PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$RESULT" <<'PY' 2>>"$STDERR" \
  || fail "PUCT_RECEIPT_RUNTIME_CANARY_FAILED"
import hashlib
import json
import tempfile
from pathlib import Path
from types import SimpleNamespace
import sys

project = Path(sys.argv[1])
result_path = Path(sys.argv[2])
from foldbindrl.mcts.puct_packing_receipt_runtime import (
    PUCTPackingReceiptRuntime, PUCTPackingReceiptRuntimeError,
)
from foldbindrl.mcts.mandatory_packing_receipt_persistence import load_receipt

raw_root = project / "cache/on_demand_raw_packing_evidence"
raw_paths = sorted(raw_root.glob("*.json"))
if len(raw_paths) < 4:
    raise RuntimeError("real raw evidence inventory is below four")
wrapper = json.loads(raw_paths[0].read_text())
raw = wrapper["raw_evidence"]
fingerprint = wrapper["packing_fingerprint"]
context_id = raw["context_id"]
sequence = raw["sequence"]
request = SimpleNamespace(
    request_fingerprint=hashlib.sha256(b"r4-canary-request").hexdigest(),
    context_id=context_id, pose_id="R4_CANARY_POSE",
)
decision = SimpleNamespace(feasible=True, packing_fingerprints=(fingerprint,))
child = SimpleNamespace(
    node_id=hashlib.sha256(b"r4-canary-node").hexdigest(),
    mutation_history=(),
)
tree = SimpleNamespace(
    task={"root_id": "R4_CANARY_ROOT", "tree_id": "R4_CANARY_TREE"},
    root_record={"source_context_id": "R4_CANARY_SOURCE"},
    context={"directional_anchor_expectations": []},
)
geometry = SimpleNamespace(
    geometry_fingerprint=hashlib.sha256(b"r4-canary-geometry").hexdigest()
)
with tempfile.TemporaryDirectory() as temporary:
    runtime = PUCTPackingReceiptRuntime(
        raw_evidence_root=raw_root, receipt_root=temporary,
    )
    paths = runtime.commit_feasible_child(
        request=request, decision=decision, tree=tree, child=child,
        static_geometry=geometry, provider=None,
    )
    if len(paths) != 1 or runtime.commit_count != 1:
        raise RuntimeError("isolated PUCT receipt commit count differs")
    receipt = load_receipt(paths[0])
    if receipt.get("physical_packing_fingerprint") != fingerprint:
        raise RuntimeError("formal receipt lost physical packing identity")

failed_closed = False
tree.task.pop("tree_id")
try:
    with tempfile.TemporaryDirectory() as temporary:
        PUCTPackingReceiptRuntime(
            raw_evidence_root=raw_root, receipt_root=temporary,
        ).commit_feasible_child(
            request=request, decision=decision, tree=tree, child=child,
            static_geometry=geometry, provider=None,
        )
except PUCTPackingReceiptRuntimeError:
    failed_closed = True
if not failed_closed:
    raise RuntimeError("missing tree identity did not fail closed")

report = {
    "status": "PASS",
    "contract": "stage121r3g-b-b-r4-puct-receipt-runtime-canary-v1",
    "puct_executor_hook_installed": True,
    "hook_boundary": "AFTER_ACCEPTED_CHILD_ID_BEFORE_CHILD_REGISTRATION",
    "physical_packing_fingerprint_preserved": True,
    "isolated_canary_receipt_roundtrip_verified": True,
    "missing_tree_identity_fails_closed": True,
    "production_receipt_count": 0,
    "formal_receipts_fabricated": False,
    "real_puct_search_executed": False,
    "production_puct_wired": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3G_B_B_R5_RUN_REAL_PUCT_MANDATORY_RECEIPT_CANARY",
}
result_path.write_text(json.dumps(report, sort_keys=True) + "\n")
PY

{
  printf 'STAGE_121R3G_B_B_R4_STATUS=PASS\n'
  printf 'PUCT_EXECUTOR_RECEIPT_HOOK_INSTALLED=true\n'
  printf 'HOOK_AFTER_ACCEPTED_CHILD_ID_BEFORE_REGISTRATION=true\n'
  printf 'ISOLATED_CANARY_RECEIPT_ROUNDTRIP_VERIFIED=true\n'
  printf 'MISSING_TREE_IDENTITY_FAILS_CLOSED=true\n'
  printf 'PRODUCTION_RECEIPT_COUNT=0\n'
  printf 'FORMAL_RECEIPTS_FABRICATED=false\n'
  printf 'REAL_PUCT_SEARCH_EXECUTED=false\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'RUNTIME=%s\n' "$RUNTIME"
  printf 'RESULT=%s\n' "$RESULT"
  printf 'NEXT_STAGE=121R3G_B_B_R5_RUN_REAL_PUCT_MANDATORY_RECEIPT_CANARY\n'
  printf 'BACKUP=%s\n' "$BACKUP"
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"

cat "$RESULT"
