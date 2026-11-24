#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R20"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_build_wave3_frontier_backfill_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r20_wave3_backfill.json"
MIGRATED_MANIFEST="$OUT/wave3_frontier_migrated_snapshot_manifest.json"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
TEST_FILE="$PROJECT/tests/unit/mcts/test_nonrepeating_packing_frontier_contract.py"
CACHE_DIR="$PROJECT/cache/interleaved_mcts_tree_snapshots"

EXPECTED_EXECUTOR_SHA="3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA="7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA="509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_TEST_SHA="cede4db6502cf56c2952881090226b107677ebad36164dce69c551f499288863"
EXPECTED_BACKFILL_MANIFEST_SHA="9a1ace488d44ec7067c595e7b6ad9390ec30bc5f66570509b249542f2f8368fc"

mkdir -p "$OUT" "$CACHE_DIR"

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

R19_R2_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R19_R2_patch_nonrepeating_frontier_*')"
[ -n "$R19_R2_DIR" ] && [ -d "$R19_R2_DIR" ] || fail 2 "R19_R2_DIR_NOT_FOUND"

R19_R2_REPORT="$R19_R2_DIR/r46_r14_r4_r3_r3_r6_r19_r2_patch_report.json"
BACKFILL_MANIFEST="$R19_R2_DIR/wave3_frontier_backfill_manifest.json"

for f in "$R19_R2_REPORT" "$BACKFILL_MANIFEST" "$EXECUTOR" "$SNAPSHOT" \
         "$SEARCH" "$TEST_FILE" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] \
  || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] \
  || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] \
  || fail 2 "SEARCH_SHA_DIFFERS"
[ "$(sha256sum "$TEST_FILE" | awk '{print $1}')" = "$EXPECTED_TEST_SHA" ] \
  || fail 2 "TEST_SHA_DIFFERS"
[ "$(sha256sum "$BACKFILL_MANIFEST" | awk '{print $1}')" = "$EXPECTED_BACKFILL_MANIFEST_SHA" ] \
  || fail 2 "BACKFILL_MANIFEST_SHA_DIFFERS"

if ! CUDA_VISIBLE_DEVICES="" \
     PYTHONPATH="$PROJECT/src:$PROJECT" \
     "$PYTHON" - \
       "$PROJECT" "$R19_R2_REPORT" "$BACKFILL_MANIFEST" \
       "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$TEST_FILE" "$CACHE_DIR" \
       "$MIGRATED_MANIFEST" \
       >"$REPORT" <<'PY_BUILD'
from __future__ import annotations

import copy
import hashlib
import json
import os
import pathlib
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R19_R2_REPORT = pathlib.Path(sys.argv[2]).resolve()
BACKFILL_MANIFEST = pathlib.Path(sys.argv[3]).resolve()
EXECUTOR = pathlib.Path(sys.argv[4]).resolve()
SNAPSHOT_SOURCE = pathlib.Path(sys.argv[5]).resolve()
SEARCH = pathlib.Path(sys.argv[6]).resolve()
TEST_FILE = pathlib.Path(sys.argv[7]).resolve()
CACHE_DIR = pathlib.Path(sys.argv[8]).resolve()
MIGRATED_MANIFEST = pathlib.Path(sys.argv[9]).resolve()

EXPECTED_EXECUTOR_SHA = "3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA = "7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA = "509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_TEST_SHA = "cede4db6502cf56c2952881090226b107677ebad36164dce69c551f499288863"
EXPECTED_BACKFILL_MANIFEST_SHA = "9a1ace488d44ec7067c595e7b6ad9390ec30bc5f66570509b249542f2f8368fc"

from foldbindrl.mcts.packing_puct_executor import SearchNode
import foldbindrl.mcts.packing_puct_tree_snapshot as snapshot_mod


def sha_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load(path: pathlib.Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value


def canonical_bytes(value: Any) -> bytes:
    canonical = getattr(snapshot_mod, "canonical", None)
    if canonical is None:
        raise RuntimeError("snapshot module canonical serializer is unavailable")
    payload = canonical(value)
    if isinstance(payload, str):
        payload = payload.encode("utf-8")
    if not isinstance(payload, (bytes, bytearray)):
        raise RuntimeError("snapshot canonical serializer did not return bytes/text")
    return bytes(payload)


def snapshot_hash(value: Any) -> str:
    fn = getattr(snapshot_mod, "_sha", None)
    if fn is None:
        raise RuntimeError("snapshot module _sha helper is unavailable")
    result = fn(value)
    if not isinstance(result, str) or len(result) != 64:
        raise RuntimeError("snapshot module _sha returned invalid fingerprint")
    return result


def validated_document(value: dict[str, Any]) -> dict[str, Any]:
    fn = getattr(snapshot_mod, "_validated_document", None)
    if fn is None:
        raise RuntimeError("snapshot module _validated_document is unavailable")
    result = fn(value)
    if not isinstance(result, dict):
        result = dict(result)
    return result


def selected_node_document(document: dict[str, Any], node_id: str) -> dict[str, Any]:
    rows = document.get("nodes")
    if not isinstance(rows, list):
        raise RuntimeError("snapshot nodes are not a list")
    matches = [
        row for row in rows
        if isinstance(row, dict) and str(row.get("node_id")) == node_id
    ]
    if len(matches) != 1:
        raise RuntimeError(
            f"selected node inventory differs: node_id={node_id} count={len(matches)}"
        )
    return matches[0]


def node_identity_from_row(row: dict[str, Any]) -> str:
    cached = row.get("cached_value")
    node = SearchNode(
        context_id=str(row["context_id"]),
        sequence=str(row["sequence"]),
        mutation_history=tuple(tuple(item) for item in row["mutation_history"]),
        remaining_budget=int(row["remaining_budget"]),
        viable_packing_fingerprints=tuple(row["viable_packing_fingerprints"]),
        rotamer_assignments=tuple(tuple(item) for item in row["rotamer_assignments"]),
        prior=float(row["prior"]),
        visits=int(row["visits"]),
        value_sum=float(row["value_sum"]),
        cached_value=None if cached is None else float(cached),
        expanded=bool(row["expanded"]),
        terminal_compatible_packing_fingerprints=tuple(
            row["terminal_compatible_packing_fingerprints"]
        ),
        provider_rejected_actions=tuple(
            (int(item[0]), str(item[1]))
            for item in row.get("provider_rejected_actions", [])
        ),
        packing_frontier_exhausted=bool(
            row.get("packing_frontier_exhausted", False)
        ),
    )
    return node.node_id


def strip_selected_allowed(row: dict[str, Any]) -> dict[str, Any]:
    value = copy.deepcopy(row)
    value.pop("node_record_fingerprint", None)
    value.pop("provider_rejected_actions", None)
    value.pop("packing_frontier_exhausted", None)
    return value


def strip_snapshot_allowed(document: dict[str, Any]) -> dict[str, Any]:
    value = copy.deepcopy(document)
    value.pop("snapshot_fingerprint", None)
    value.pop("static_geometry_fingerprint", None)
    value.pop("nodes", None)
    return value


report = load(R19_R2_REPORT)
manifest = load(BACKFILL_MANIFEST)

if report.get("classification") != (
    "NONREPEATING_PACKING_FRONTIER_SOURCE_PATCHED_WITH_DISCOVERED_SNAPSHOT_SCHEMA"
):
    raise RuntimeError("R19_R2 classification differs")
if manifest.get("contract") != "r46-r14-wave3-frontier-backfill-manifest-v1":
    raise RuntimeError("backfill manifest contract differs")
if manifest.get("write_enabled") is not False:
    raise RuntimeError("backfill manifest freeze contract differs")
if int(manifest.get("source_wave_index", -1)) != 3:
    raise RuntimeError("backfill source wave differs")
if int(manifest.get("source_snapshot_count", -1)) != 10:
    raise RuntimeError("backfill snapshot count differs")
if int(manifest.get("provider_rejected_action_count", -1)) != 80:
    raise RuntimeError("backfill rejected action count differs")

for path, expected, label in (
    (EXECUTOR, EXPECTED_EXECUTOR_SHA, "executor"),
    (SNAPSHOT_SOURCE, EXPECTED_SNAPSHOT_SHA, "snapshot source"),
    (SEARCH, EXPECTED_SEARCH_SHA, "search"),
    (TEST_FILE, EXPECTED_TEST_SHA, "test"),
    (BACKFILL_MANIFEST, EXPECTED_BACKFILL_MANIFEST_SHA, "backfill manifest"),
):
    if sha_file(path) != expected:
        raise RuntimeError(f"{label} SHA differs")

if os.environ.get("CUDA_VISIBLE_DEVICES", "") != "":
    raise RuntimeError("CUDA must be hidden for R20")

entries = manifest.get("entries")
if not isinstance(entries, list) or len(entries) != 10:
    raise RuntimeError("backfill entries inventory differs")

provider_ids = {str(row["packing_provider_id"]) for row in entries}
if len(provider_ids) != 1:
    raise RuntimeError("backfill provider identity differs across roots")

source_sha_before = {}
source_docs = {}
for row in entries:
    root = str(row["root_id"])
    path = pathlib.Path(row["source_wave3_snapshot_path"]).resolve()
    if root in source_docs:
        raise RuntimeError(f"duplicate root in backfill entries: {root}")
    if not path.is_file():
        raise RuntimeError(f"source wave3 snapshot missing: {root}")
    observed = sha_file(path)
    if observed != str(row["source_wave3_snapshot_sha256"]):
        raise RuntimeError(f"source wave3 snapshot SHA differs: {root}")
    source_sha_before[root] = observed
    source_docs[root] = load(path)

migrated_rows = {}
written_count = 0
reused_count = 0
selected_node_fingerprint_changed = {}
snapshot_fingerprint_changed = {}

for row in sorted(entries, key=lambda value: str(value["root_id"])):
    root = str(row["root_id"])
    selected_node_id = str(row["selected_node_id"])
    source_path = pathlib.Path(row["source_wave3_snapshot_path"]).resolve()
    source_doc = source_docs[root]
    migrated = copy.deepcopy(source_doc)

    if int(source_doc.get("wave_index", -1)) != 3:
        raise RuntimeError(f"source snapshot is not wave3: {root}")
    if str(source_doc.get("root_id")) != root:
        raise RuntimeError(f"source snapshot root identity differs: {root}")
    if str(source_doc.get("packing_runtime_mode")) != "ON_DEMAND":
        raise RuntimeError(f"source snapshot is not ON_DEMAND: {root}")
    if str(source_doc.get("packing_provider_id")) != str(
        row["packing_provider_id"]
    ):
        raise RuntimeError(f"source provider binding differs: {root}")
    if "static_geometry_fingerprint" in source_doc:
        raise RuntimeError(
            f"source wave3 unexpectedly already has geometry binding: {root}"
        )

    source_selected = selected_node_document(source_doc, selected_node_id)
    target_selected = selected_node_document(migrated, selected_node_id)

    if str(source_selected.get("sequence")) != str(row["sequence"]):
        raise RuntimeError(f"selected node sequence differs: {root}")
    if int(source_selected.get("remaining_budget")) != int(row["remaining_budget"]):
        raise RuntimeError(f"selected node remaining budget differs: {root}")
    if source_selected.get("provider_rejected_actions") not in (None, [], ()):
        raise RuntimeError(
            f"source selected node already carries rejected frontier: {root}"
        )
    if bool(source_selected.get("packing_frontier_exhausted", False)):
        raise RuntimeError(
            f"source selected node unexpectedly frontier-exhausted: {root}"
        )

    rejected = row.get("rejected_actions")
    if not isinstance(rejected, list) or len(rejected) != 8:
        raise RuntimeError(f"backfill rejected action inventory differs: {root}")

    actions = sorted(
        {
            (int(item["action"][0]), str(item["action"][1]))
            for item in rejected
        }
    )
    if len(actions) != 8:
        raise RuntimeError(f"backfill rejected actions are not unique: {root}")

    child_keys = set(str(value) for value in source_selected.get("child_action_keys", []))
    rejected_action_keys = {f"{position}:{amino_acid}" for position, amino_acid in actions}
    if child_keys & rejected_action_keys:
        raise RuntimeError(
            f"rejected action overlaps an existing child edge: {root}"
        )

    target_selected["provider_rejected_actions"] = [
        [position, amino_acid] for position, amino_acid in actions
    ]
    target_selected.pop("packing_frontier_exhausted", None)

    selected_core = {
        key: value
        for key, value in target_selected.items()
        if key != "node_record_fingerprint"
    }
    target_selected["node_record_fingerprint"] = snapshot_hash(selected_core)

    if node_identity_from_row(target_selected) != selected_node_id:
        raise RuntimeError(f"frontier metadata changed node identity: {root}")

    if strip_selected_allowed(source_selected) != strip_selected_allowed(
        target_selected
    ):
        raise RuntimeError(
            f"selected node changed outside frontier metadata: {root}"
        )

    migrated["static_geometry_fingerprint"] = str(
        row["static_geometry_fingerprint"]
    )

    snapshot_core = {
        key: value
        for key, value in migrated.items()
        if key != "snapshot_fingerprint"
    }
    migrated["snapshot_fingerprint"] = snapshot_hash(snapshot_core)

    validated = validated_document(migrated)
    if canonical_bytes(validated) != canonical_bytes(migrated):
        raise RuntimeError(f"validated migrated snapshot differs: {root}")

    if strip_snapshot_allowed(source_doc) != strip_snapshot_allowed(migrated):
        raise RuntimeError(
            f"top-level snapshot changed outside allowed metadata: {root}"
        )

    source_nodes = {
        str(item["node_id"]): item
        for item in source_doc["nodes"]
    }
    migrated_nodes = {
        str(item["node_id"]): item
        for item in migrated["nodes"]
    }
    if set(source_nodes) != set(migrated_nodes):
        raise RuntimeError(f"node inventory changed during migration: {root}")

    for node_id in source_nodes:
        if node_id == selected_node_id:
            continue
        if source_nodes[node_id] != migrated_nodes[node_id]:
            raise RuntimeError(
                f"non-selected node changed during migration: {root}/{node_id}"
            )

    selected_node_fingerprint_changed[root] = (
        source_selected["node_record_fingerprint"]
        != target_selected["node_record_fingerprint"]
    )
    snapshot_fingerprint_changed[root] = (
        source_doc["snapshot_fingerprint"]
        != migrated["snapshot_fingerprint"]
    )
    if not selected_node_fingerprint_changed[root]:
        raise RuntimeError(f"selected node fingerprint did not change: {root}")
    if not snapshot_fingerprint_changed[root]:
        raise RuntimeError(f"snapshot fingerprint did not change: {root}")

    payload = canonical_bytes(migrated)
    artifact_sha = hashlib.sha256(payload).hexdigest()
    target_path = CACHE_DIR / f"{artifact_sha}.json"

    if target_path.exists():
        if target_path.read_bytes() != payload:
            raise RuntimeError(
                f"content-addressed target path has conflicting bytes: {target_path}"
            )
        reused_count += 1
    else:
        temp = CACHE_DIR / f".{artifact_sha}.json.tmp.{os.getpid()}"
        temp.write_bytes(payload)
        try:
            if hashlib.sha256(temp.read_bytes()).hexdigest() != artifact_sha:
                raise RuntimeError("temporary migrated snapshot SHA differs")
            os.replace(temp, target_path)
        finally:
            if temp.exists():
                temp.unlink()
        written_count += 1

    if sha_file(target_path) != artifact_sha:
        raise RuntimeError(f"migrated snapshot content SHA differs: {root}")

    disk_doc = load(target_path)
    if canonical_bytes(disk_doc) != payload:
        raise RuntimeError(f"migrated snapshot disk roundtrip differs: {root}")
    validated_document(disk_doc)

    migrated_rows[root] = {
        "path": str(target_path.resolve()),
        "sha256": artifact_sha,
        "wave_index": 3,
        "root_id": root,
        "selected_node_id": selected_node_id,
        "provider_rejected_action_count": 8,
        "provider_rejected_actions": [
            [position, amino_acid] for position, amino_acid in actions
        ],
        "packing_frontier_exhausted": False,
        "packing_provider_id": str(row["packing_provider_id"]),
        "static_geometry_fingerprint": str(
            row["static_geometry_fingerprint"]
        ),
        "snapshot_fingerprint": str(migrated["snapshot_fingerprint"]),
        "source_path": str(source_path),
        "source_sha256": str(row["source_wave3_snapshot_sha256"]),
        "source_snapshot_fingerprint": str(
            source_doc["snapshot_fingerprint"]
        ),
        "selected_node_record_fingerprint": str(
            target_selected["node_record_fingerprint"]
        ),
        "source_selected_node_record_fingerprint": str(
            source_selected["node_record_fingerprint"]
        ),
    }

# Source snapshots must remain immutable after all writes.
source_unchanged = {}
for row in entries:
    root = str(row["root_id"])
    path = pathlib.Path(row["source_wave3_snapshot_path"]).resolve()
    source_unchanged[root] = (
        path.is_file() and sha_file(path) == source_sha_before[root]
    )
if not all(source_unchanged.values()):
    raise RuntimeError("one or more source wave3 snapshots changed")

new_manifest = {
    "contract": "r46-r14-wave3-frontier-migrated-snapshot-manifest-v1",
    "source_wave_index": 3,
    "expected_next_wave_index": 4,
    "root_count": 10,
    "source_backfill_manifest_path": str(BACKFILL_MANIFEST),
    "source_backfill_manifest_sha256": sha_file(BACKFILL_MANIFEST),
    "source_patch_report_path": str(R19_R2_REPORT),
    "source_patch_report_sha256": sha_file(R19_R2_REPORT),
    "production_source_sha256": {
        "packing_puct_executor.py": sha_file(EXECUTOR),
        "packing_puct_tree_snapshot.py": sha_file(SNAPSHOT_SOURCE),
        "resumable_search_wave.py": sha_file(SEARCH),
    },
    "packing_provider_id": next(iter(provider_ids)),
    "source_snapshot_count": 10,
    "migrated_snapshot_count": 10,
    "provider_rejected_action_count": 80,
    "packing_frontier_exhausted_count": 0,
    "root_snapshots": migrated_rows,
    "source_snapshots_immutable": True,
    "write_contract": {
        "new_cache_files_only": True,
        "source_snapshots_modified": False,
        "gpu_used": False,
        "search_executed": False,
    },
    "next_action": (
        "R46_R14_R4_R3_R3_R6_R21_AUDIT_RESTORE_ROUNDTRIP_AND_"
        "FREEZE_WAVE4_GPU3_NONREPEATING_FRONTIER_CANARY"
    ),
}
MIGRATED_MANIFEST.write_text(
    json.dumps(new_manifest, indent=2, sort_keys=True),
    encoding="utf-8",
)

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r20-wave3-frontier-backfill-v1",
    "audit_mode": (
        "CONTENT_ADDRESSED_WAVE3_FRONTIER_BACKFILL_WRITE_NO_GPU_NO_SEARCH"
    ),
    "classification": (
        "WAVE3_FRONTIER_BACKFILL_SNAPSHOTS_BUILT_AND_DOCUMENT_VALIDATED"
    ),
    "next_action": new_manifest["next_action"],
    "checks": {
        "r19_r2_source_sha_exact": True,
        "r19_r2_test_sha_exact": True,
        "backfill_manifest_sha_exact": True,
        "backfill_root_count_10": len(migrated_rows) == 10,
        "backfill_rejected_action_count_80": sum(
            row["provider_rejected_action_count"]
            for row in migrated_rows.values()
        ) == 80,
        "selected_node_frontier_exact_8_all_10": all(
            row["provider_rejected_action_count"] == 8
            for row in migrated_rows.values()
        ),
        "packing_frontier_exhausted_false_all_10": all(
            row["packing_frontier_exhausted"] is False
            for row in migrated_rows.values()
        ),
        "selected_node_identity_unchanged_all_10": True,
        "selected_node_nonfrontier_fields_unchanged_all_10": True,
        "nonselected_nodes_unchanged_all_10": True,
        "top_level_nonmigration_fields_unchanged_all_10": True,
        "node_record_fingerprint_changed_all_10": all(
            selected_node_fingerprint_changed.values()
        ),
        "snapshot_fingerprint_changed_all_10": all(
            snapshot_fingerprint_changed.values()
        ),
        "static_geometry_binding_added_all_10": all(
            row["static_geometry_fingerprint"]
            for row in migrated_rows.values()
        ),
        "current_snapshot_validator_accepts_all_10": True,
        "content_addressed_sha_exact_all_10": all(
            pathlib.Path(row["path"]).stem == row["sha256"]
            for row in migrated_rows.values()
        ),
        "source_wave3_snapshots_unchanged_all_10": all(
            source_unchanged.values()
        ),
        "gpu_hidden": os.environ.get("CUDA_VISIBLE_DEVICES", "") == "",
    },
    "written_snapshot_count": written_count,
    "reused_snapshot_count": reused_count,
    "migrated_manifest": {
        "path": str(MIGRATED_MANIFEST),
        "sha256": sha_file(MIGRATED_MANIFEST),
    },
    "root_snapshots": migrated_rows,
    "source_snapshot_unchanged": source_unchanged,
    "source_modified": False,
    "formal_runner_modified": False,
    "production_cache_modified": written_count > 0,
    "gpu_used": False,
    "search_executed": False,
    "replay_modified": False,
    "training_started": False,
}
print(json.dumps(report, indent=2, sort_keys=True))
PY_BUILD
then
  fail 30 "R20_BUILD_OR_VALIDATION_FAILED"
fi

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$REPORT" >"$OUT/details.txt" <<'PY_SUMMARY'
import json
import sys

d = json.load(open(sys.argv[1]))

print("CLASSIFICATION=" + d["classification"])
print("NEXT_ACTION=" + d["next_action"])
for key, value in sorted(d["checks"].items()):
    print("CHECK %s=%s" % (key, str(bool(value)).lower()))

print("WRITTEN_SNAPSHOT_COUNT=" + str(d["written_snapshot_count"]))
print("REUSED_SNAPSHOT_COUNT=" + str(d["reused_snapshot_count"]))
print("MIGRATED_MANIFEST=" + d["migrated_manifest"]["path"])
print("MIGRATED_MANIFEST_SHA256=" + d["migrated_manifest"]["sha256"])

for root, row in sorted(d["root_snapshots"].items()):
    print(
        "MIGRATED_ROOT "
        f"root_id={root} "
        f"selected_node_id={row['selected_node_id']} "
        f"rejected_actions={row['provider_rejected_action_count']} "
        f"frontier_exhausted={str(bool(row['packing_frontier_exhausted'])).lower()} "
        f"geometry={row['static_geometry_fingerprint']} "
        f"snapshot_fp={row['snapshot_fingerprint']} "
        f"source_sha={row['source_sha256']} "
        f"migrated_sha={row['sha256']} "
        f"path={row['path']}"
    )
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R20_$(grep '^CLASSIFICATION=' "$OUT/details.txt" | cut -d= -f2-)"
  echo "AUDIT_MODE=CONTENT_ADDRESSED_WAVE3_FRONTIER_BACKFILL_WRITE_NO_GPU_NO_SEARCH"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=true"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |WRITTEN_SNAPSHOT_COUNT|REUSED_SNAPSHOT_COUNT|MIGRATED_MANIFEST|MIGRATED_MANIFEST_SHA256|MIGRATED_ROOT )' \
    "$OUT/details.txt" || true
  echo "REPORT=$REPORT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
