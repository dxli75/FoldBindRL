#!/usr/bin/env bash
set -u

# Stage 121R0A -- read-only rejection provenance audit.
# This stage does not patch FoldBindRL, write project cache, launch GPU work,
# resume a learning cycle, or change any model/checkpoint/threshold.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
INTERNAL_SHA="${INTERNAL_SHA:-8132d52354d74b3d0baa23e59dacb946811f5b6b7997e0d3a6881a9e62f68bdb}"
EVIDENCE_PROVIDER_SHA="${EVIDENCE_PROVIDER_SHA:-692139321729ce010ff5e78c1dc6f6875e03b1337b5fa2c661312070be38064e}"
INDEX_MANIFEST_SHA="${INDEX_MANIFEST_SHA:-090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9}"

RESULT="$OUT_ROOT/121R0A_bbdep_query_coverage_and_rejection_schema.json"
STDERR="$OUT_ROOT/121R0A_bbdep_query_coverage_and_rejection_schema.stderr"
SUMMARY="$OUT_ROOT/121R0A_SUMMARY.txt"
LOG="$OUT_ROOT/121R0A_audit_bbdep_query_coverage_and_rejection_schema.log"

mkdir -p "$OUT_ROOT"
: >"$LOG"

PROJECT="$PROJECT" \
INTERNAL_SHA="$INTERNAL_SHA" \
EVIDENCE_PROVIDER_SHA="$EVIDENCE_PROVIDER_SHA" \
INDEX_MANIFEST_SHA="$INDEX_MANIFEST_SHA" \
"$PYTHON" - <<'PY' >"$RESULT" 2>"$STDERR"
from __future__ import annotations

import ast
import hashlib
import json
import os
import sqlite3
from collections import Counter, defaultdict
from pathlib import Path


def canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")


def load_json(path: Path) -> dict:
    with path.open("r", encoding="utf-8") as handle:
        value = json.load(handle)
    if not isinstance(value, dict):
        raise RuntimeError(f"JSON object required: {path}")
    return value


project = Path(os.environ["PROJECT"]).resolve()
internal_path = (
    project
    / "cache/interleaved_internal_node_evidence"
    / f"{os.environ['INTERNAL_SHA']}.json"
)
evidence_root = (
    project
    / "cache/on_demand_packing_evidence"
    / os.environ["EVIDENCE_PROVIDER_SHA"]
)
manifest_path = (
    project
    / "cache/rotamer_index_manifests"
    / f"{os.environ['INDEX_MANIFEST_SHA']}.json"
)
provider_path = project / "src/foldbindrl/mcts/on_demand_rotamer_packing.py"
candidate_path = project / "src/foldbindrl/rotamer_library/bbdep_candidate.py"
index_reader_path = project / "src/foldbindrl/rotamer_library/bbdep_index.py"

required = [
    internal_path,
    evidence_root,
    manifest_path,
    provider_path,
    candidate_path,
    index_reader_path,
]
missing = [str(path) for path in required if not path.exists()]
if missing:
    raise RuntimeError("required audit inputs are absent: " + ", ".join(missing))

manifest = load_json(manifest_path)
index_path = Path(str(manifest["index_path"])).resolve()
if not index_path.is_file():
    raise RuntimeError(f"BBDep SQLite index is absent: {index_path}")
index_hasher = hashlib.sha256()
with index_path.open("rb") as handle:
    for chunk in iter(lambda: handle.read(1024 * 1024), b""):
        index_hasher.update(chunk)
index_sha = index_hasher.hexdigest()
if index_sha != str(manifest["index_sha256"]):
    raise RuntimeError("BBDep SQLite index hash differs from its manifest")

# Query the index itself. Record totals alone are not used as coverage proof.
with sqlite3.connect(f"file:{index_path.as_posix()}?mode=ro", uri=True) as connection:
    group_rows = connection.execute(
        "SELECT amino_acid, COUNT(*) FROM ("
        "SELECT DISTINCT amino_acid, phi_bin, psi_bin FROM rotamers"
        ") GROUP BY amino_acid ORDER BY amino_acid"
    ).fetchall()
    missing_group_rows = connection.execute(
        "WITH RECURSIVE angles(value) AS ("
        "SELECT -180 UNION ALL SELECT value + 10 FROM angles WHERE value < 180"
        "), amino(amino_acid) AS ("
        "SELECT DISTINCT amino_acid FROM rotamers"
        "), expected AS ("
        "SELECT amino.amino_acid, p.value AS phi_bin, q.value AS psi_bin "
        "FROM amino CROSS JOIN angles p CROSS JOIN angles q"
        ") SELECT expected.amino_acid, expected.phi_bin, expected.psi_bin "
        "FROM expected LEFT JOIN rotamers r "
        "ON r.amino_acid=expected.amino_acid "
        "AND r.phi_bin=expected.phi_bin AND r.psi_bin=expected.psi_bin "
        "WHERE r.amino_acid IS NULL ORDER BY 1,2,3"
    ).fetchall()

group_counts = {str(aa): int(count) for aa, count in group_rows}
expected_grid_size = 37 * 37
full_grid = (
    len(group_counts) == 18
    and all(count == expected_grid_size for count in group_counts.values())
    and not missing_group_rows
)

# Verify that the production select call is not enclosed by an exception handler.
provider_source = provider_path.read_text(encoding="utf-8")
provider_tree = ast.parse(provider_source)
parent: dict[ast.AST, ast.AST] = {}
for node in ast.walk(provider_tree):
    for child in ast.iter_child_nodes(node):
        parent[child] = node

select_calls = []
for node in ast.walk(provider_tree):
    if (
        isinstance(node, ast.Call)
        and isinstance(node.func, ast.Attribute)
        and node.func.attr == "select"
    ):
        ancestors = []
        cursor = parent.get(node)
        while cursor is not None:
            ancestors.append(cursor)
            cursor = parent.get(cursor)
        select_calls.append(
            {
                "line": int(node.lineno),
                "inside_try": any(isinstance(value, ast.Try) for value in ancestors),
            }
        )
if len(select_calls) != 1:
    raise RuntimeError(f"expected one production candidate select call; got {select_calls}")

index_source = index_reader_path.read_text(encoding="utf-8")
candidate_source = candidate_path.read_text(encoding="utf-8")
no_rows_raises = (
    'raise BBDepIndexError(f"no rotamers for {aa} at phi={phi_bin}, psi={psi_bin}")'
    in index_source
)
candidate_query_direct = "statistics = self.reader.query(aa, phi, psi)" in candidate_source
bin_miss_can_be_silent_geometry_rejection = not (
    full_grid
    and no_rows_raises
    and candidate_query_direct
    and select_calls[0]["inside_try"] is False
)

internal = load_json(internal_path)
records = internal.get("records")
if not isinstance(records, list) or len(records) != int(internal.get("record_count", -1)):
    raise RuntimeError("internal-node evidence record count differs")

evidence_docs = {}
all_reason_counts = Counter()
for path in sorted(evidence_root.glob("*.json")):
    document = load_json(path)
    fingerprint = str(document.get("evidence_fingerprint", ""))
    if fingerprint != path.stem:
        raise RuntimeError(f"evidence filename/fingerprint differs: {path}")
    evidence_docs[fingerprint] = document
    all_reason_counts[str(document["decision_evidence"]["reason"])] += 1

proposal_rows = []
missing_links = []
for record in records:
    proposals = record.get("proposals")
    if not isinstance(proposals, list):
        raise RuntimeError("internal-node proposal inventory is absent")
    for proposal in proposals:
        fingerprint = str(proposal.get("provider_evidence_fingerprint", ""))
        document = evidence_docs.get(fingerprint)
        if document is None:
            missing_links.append(fingerprint)
            continue
        decision = document["decision_evidence"]
        action = document["request_action_identity"]
        if (
            int(action["position"]) != int(proposal["position"])
            or str(action["target_amino_acid"]) != str(proposal["amino_acid"])
            or str(decision["reason"]) != str(proposal["decision_reason"])
        ):
            raise RuntimeError("proposal/provider evidence identity differs")
        position = int(action["position"])
        sequence = str(action["current_sequence"])
        proposal_rows.append(
            {
                "node_id": str(record["node_id"]),
                "position": position,
                "amino_acid": str(action["target_amino_acid"]),
                "reason": str(decision["reason"]),
                "evaluated_candidate_count": int(decision["evaluated_candidate_count"]),
                "position_is_internal": 0 < position < len(sequence) - 1,
            }
        )

proposal_reason_counts = Counter(row["reason"] for row in proposal_rows)
proposal_aa_counts = Counter(row["amino_acid"] for row in proposal_rows)
substage_fields = {
    "bbdep_candidate_count",
    "coordinate_expansion_count",
    "coarse_geometry_pass_count",
    "directional_geometry_pass_count",
    "final_rejection_stage",
}
substage_persisted_count = 0
for row in proposal_rows:
    # Linked documents use the same schema, so inspect their decision payloads.
    pass
for record in records:
    for proposal in record["proposals"]:
        document = evidence_docs[str(proposal["provider_evidence_fingerprint"])]
        if substage_fields.issubset(document["decision_evidence"]):
            substage_persisted_count += 1

historical_substage_resolved = substage_persisted_count == len(proposal_rows)
result = {
    "status": "PASS",
    "contract": "stage121r0a-bbdep-query-coverage-and-rejection-schema-audit-v1",
    "source_processing": "READ_ONLY",
    "bbdep_index_sha256_verified": True,
    "bbdep_flexible_amino_acid_count": len(group_counts),
    "bbdep_expected_backbone_grid_size": expected_grid_size,
    "bbdep_distinct_backbone_group_counts": group_counts,
    "bbdep_missing_amino_acid_backbone_bin_count": len(missing_group_rows),
    "bbdep_complete_18_by_37_by_37_grid": full_grid,
    "candidate_select_call_audit": select_calls,
    "bbdep_no_rows_raises_exception": no_rows_raises,
    "bbdep_candidate_provider_calls_index_directly": candidate_query_direct,
    "bbdep_bin_miss_can_be_silent_geometry_rejection": (
        bin_miss_can_be_silent_geometry_rejection
    ),
    "provider_evidence_document_count": len(evidence_docs),
    "provider_evidence_reason_counts": dict(sorted(all_reason_counts.items())),
    "audited_internal_node_count": len(records),
    "audited_wave_proposal_count": len(proposal_rows),
    "proposal_evidence_missing_link_count": len(missing_links),
    "proposal_reason_counts": dict(sorted(proposal_reason_counts.items())),
    "proposal_amino_acid_counts": dict(sorted(proposal_aa_counts.items())),
    "proposal_non_internal_position_count": sum(
        not row["position_is_internal"] for row in proposal_rows
    ),
    "historical_rejection_substage_persisted_count": substage_persisted_count,
    "historical_rejection_substage_resolved": historical_substage_resolved,
    "historical_geometry_rejection_schema_is_ambiguous": (
        not historical_substage_resolved
    ),
    "next_stage": "121R0B_TRACE_EXACT_REJECTIONS_WITHOUT_CHANGING_POLICY",
    "model_and_checkpoint_changed": False,
    "production_mcts_wired_changed": False,
    "action_mask_changed": False,
    "terminal_reward_changed": False,
}
print(json.dumps(result, sort_keys=True, separators=(",", ":")))
PY

RUN_RC=$?

if [ "$RUN_RC" -eq 0 ]; then
  "$PYTHON" - "$RESULT" <<'PY' >"$SUMMARY"
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)

print("STAGE_121R0A_STATUS=PASS")
print("SOURCE_PROCESSING=READ_ONLY")
print(f"BBDEP_INDEX_SHA256_VERIFIED={str(value['bbdep_index_sha256_verified']).lower()}")
print(f"BBDEP_COMPLETE_18_BY_37_BY_37_GRID={str(value['bbdep_complete_18_by_37_by_37_grid']).lower()}")
print(f"BBDEP_MISSING_BIN_COUNT={value['bbdep_missing_amino_acid_backbone_bin_count']}")
print(f"BBDEP_BIN_MISS_CAN_BE_SILENT_GEOMETRY_REJECTION={str(value['bbdep_bin_miss_can_be_silent_geometry_rejection']).lower()}")
print(f"AUDITED_WAVE_PROPOSAL_COUNT={value['audited_wave_proposal_count']}")
print(f"PROPOSAL_EVIDENCE_MISSING_LINK_COUNT={value['proposal_evidence_missing_link_count']}")
print(f"HISTORICAL_REJECTION_SUBSTAGE_RESOLVED={str(value['historical_rejection_substage_resolved']).lower()}")
print(f"HISTORICAL_GEOMETRY_REJECTION_SCHEMA_IS_AMBIGUOUS={str(value['historical_geometry_rejection_schema_is_ambiguous']).lower()}")
print(f"NEXT_STAGE={value['next_stage']}")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("PRODUCTION_MCTS_WIRED_CHANGED=false")
print("ACTION_MASK_CHANGED=false")
print("TERMINAL_REWARD_CHANGED=false")
PY
  AUDIT_RC=$?
else
  AUDIT_RC=1
fi

cat "$STDERR" >>"$LOG"
if [ -f "$RESULT" ]; then cat "$RESULT" >>"$LOG"; printf '\n' >>"$LOG"; fi
if [ -f "$SUMMARY" ]; then cat "$SUMMARY" >>"$LOG"; fi

if [ "$RUN_RC" -ne 0 ] || [ "$AUDIT_RC" -ne 0 ]; then
  cat >"$SUMMARY" <<EOF
STAGE_121R0A_STATUS=FAIL
RUN_RC=$RUN_RC
AUDIT_RC=$AUDIT_RC
SOURCE_PROCESSING=READ_ONLY
MODEL_AND_CHECKPOINT_CHANGED=false
LOG=$LOG
EOF
  cat "$SUMMARY"
  exit 121
fi

cat "$SUMMARY"
printf 'RESULT=%s\nSTDERR=%s\nLOG=%s\n' "$RESULT" "$STDERR" "$LOG"
