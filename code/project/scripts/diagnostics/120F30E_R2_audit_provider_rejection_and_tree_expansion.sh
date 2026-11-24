#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R2
# READ-ONLY audit after the successful F30E_R1 real GPU3 canary.
#
# Purpose:
#   Explain why the canary produced 8 on-demand packing requests but NODE_COUNT=1.
#   This stage does not modify source, does not use GPU, does not run structure
#   models, and does not start training.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F30E_R2_audit_provider_rejection_and_tree_expansion.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local result="$log_root/120F30E_R1_gpu3_canary_result.json"
    local canary_report="$log_root/120F30E_R1_gpu3_canary_report.json"
    local report="$log_root/120F30E_R2_provider_rejection_tree_expansion_audit.json"
    local details="$log_root/120F30E_R2_provider_rejection_tree_expansion_details.txt"
    local log_file="$log_root/120F30E_R2_provider_rejection_tree_expansion_audit.log"
    local summary="$log_root/120F30E_R2_SUMMARY.txt"

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$details"
    : > "$summary"
    rm -f "$report"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30E_R2_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi

    cd "$project" || return 120

    local rc=0
    "$python_bin" - \
        "$project" "$result" "$canary_report" "$report" "$details" \
        >>"$log_file" 2>&1 <<'PY' || rc=$?
import collections
import hashlib
import json
import math
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
result_path = Path(sys.argv[2]).resolve()
canary_report_path = Path(sys.argv[3]).resolve()
report_path = Path(sys.argv[4]).resolve()
details_path = Path(sys.argv[5]).resolve()

if not result_path.is_file():
    raise SystemExit("F30E_R1_RESULT_MISSING")
if not canary_report_path.is_file():
    raise SystemExit("F30E_R1_REPORT_MISSING")

result = json.loads(result_path.read_text(encoding="utf-8"))
canary_report = json.loads(canary_report_path.read_text(encoding="utf-8"))

if result.get("status") != "PASS":
    raise SystemExit("F30E_R1_RESULT_NOT_PASS")
if canary_report.get("status") != "PASS":
    raise SystemExit("F30E_R1_REPORT_NOT_PASS")

wave_meta = result.get("wave_artifact")
if not isinstance(wave_meta, dict):
    raise SystemExit("F30E_R1_WAVE_META_MISSING")

wave_path = Path(str(wave_meta.get("cache_path", ""))).resolve()
if not wave_path.is_file():
    raise SystemExit("F30E_R1_WAVE_MANIFEST_MISSING")
wave_sha = hashlib.sha256(wave_path.read_bytes()).hexdigest()
if wave_sha != str(wave_meta.get("artifact_sha256", "")):
    raise SystemExit("F30E_R1_WAVE_MANIFEST_SHA_DIFFERS")

manifest = json.loads(wave_path.read_text(encoding="utf-8"))
evidence_path = Path(
    str(manifest.get("internal_node_evidence_cache_path", ""))
).resolve()
if not evidence_path.is_file():
    raise SystemExit("F30E_R1_INTERNAL_NODE_EVIDENCE_MISSING")
evidence_sha = hashlib.sha256(evidence_path.read_bytes()).hexdigest()
if evidence_sha != str(manifest.get("internal_node_evidence_artifact_sha256", "")):
    raise SystemExit("F30E_R1_INTERNAL_NODE_EVIDENCE_SHA_DIFFERS")

evidence = json.loads(evidence_path.read_text(encoding="utf-8"))
records = evidence.get("records")
if not isinstance(records, list) or len(records) != int(evidence.get("record_count", -1)):
    raise SystemExit("F30E_R1_INTERNAL_NODE_EVIDENCE_INVENTORY_DIFFERS")

proposal_rows = []
for record_index, record in enumerate(records):
    rows = record.get("proposals")
    if rows is None:
        rows = record.get("bounded_proposals")
    if rows is None:
        rows = record.get("proposal_rows")
    if not isinstance(rows, list):
        raise SystemExit(
            f"F30E_R1_PROPOSAL_ROWS_MISSING:record={record_index}"
        )
    for row in rows:
        if not isinstance(row, dict):
            raise SystemExit("F30E_R1_PROPOSAL_ROW_INVALID")
        proposal_rows.append((record_index, record, row))

evaluated = [
    item for item in proposal_rows if item[2].get("provider_evaluated") is True
]
feasible = [
    item for item in evaluated if item[2].get("feasible") is True
]
rejected = [
    item for item in evaluated if item[2].get("feasible") is False
]
unevaluated = [
    item for item in proposal_rows
    if item[2].get("provider_evaluated") is not True
]

reason_counts = collections.Counter(
    str(item[2].get("decision_reason")) for item in evaluated
)
outcome_counts = collections.Counter(
    str(item[2].get("tree_outcome")) for item in proposal_rows
)
accepted_count = sum(
    item[2].get("accepted_into_tree") is True for item in proposal_rows
)

provider_evidence_fps = sorted({
    str(item[2]["provider_evidence_fingerprint"])
    for item in evaluated
    if item[2].get("provider_evidence_fingerprint")
})

sidecars = []
sidecar_missing = []
for fingerprint in provider_evidence_fps:
    hits = list(
        (project / "cache/on_demand_packing_evidence").rglob(
            f"{fingerprint}.json"
        )
    )
    if len(hits) != 1:
        sidecar_missing.append({
            "evidence_fingerprint": fingerprint,
            "match_count": len(hits),
        })
        continue
    path = hits[0].resolve()
    document = json.loads(path.read_text(encoding="utf-8"))
    sidecars.append({
        "evidence_fingerprint": fingerprint,
        "path": str(path),
        "contract": document.get("contract"),
        "request_fingerprint": document.get("request_fingerprint"),
        "provider_id": document.get("provider_id"),
        "feasible": document.get("feasible"),
        "reason": document.get("reason"),
        "evaluated_candidate_count": document.get("evaluated_candidate_count"),
        "packing_fingerprints": document.get("packing_fingerprints"),
        "request_action_identity": document.get("request_action_identity"),
        "decision_summary": document.get("decision_summary"),
    })

tree_request_count = int(result.get("tree_on_demand_request_count", -1))
tree_feasible_count = int(result.get("tree_on_demand_feasible_count", -1))
tree_rejection_count = int(result.get("tree_on_demand_rejection_count", -1))
node_count = int(result.get("node_count", -1))
root_visit_count = int(result.get("root_visit_count", -1))

if tree_request_count != len(evaluated):
    raise SystemExit(
        f"F30E_R1_REQUEST_COUNT_DIFFERS:tree={tree_request_count}:evidence={len(evaluated)}"
    )
if tree_feasible_count != len(feasible):
    raise SystemExit(
        f"F30E_R1_FEASIBLE_COUNT_DIFFERS:tree={tree_feasible_count}:evidence={len(feasible)}"
    )
if tree_rejection_count != len(rejected):
    raise SystemExit(
        f"F30E_R1_REJECTION_COUNT_DIFFERS:tree={tree_rejection_count}:evidence={len(rejected)}"
    )
if sidecar_missing:
    raise SystemExit(
        "F30E_R1_PROVIDER_EVIDENCE_SIDECAR_MISSING:"
        + json.dumps(sidecar_missing, sort_keys=True)
    )

if len(evaluated) > 0 and len(feasible) == 0 and node_count == 1:
    classification = "ALL_TOP8_PROVIDER_PROPOSALS_REJECTED_NO_CHILD_CREATED"
    recommended_next = "AUDIT_REJECTION_GEOMETRY_AND_PROPOSAL_DISTRIBUTION_BEFORE_F30F"
elif len(feasible) > 0 and accepted_count == 0 and node_count == 1:
    classification = "FEASIBLE_PROVIDER_DECISIONS_NOT_ADMITTED_TO_TREE"
    recommended_next = "REPAIR_TREE_ADMISSION_OR_DUPLICATE_NODE_CONTRACT_BEFORE_F30F"
elif accepted_count > 0 and node_count > 1:
    classification = "TREE_EXPANSION_CONFIRMED"
    recommended_next = "F30F_EIGHT_ROOT_FRESH_CORRECTED_WAVE"
else:
    classification = "MIXED_OR_UNRESOLVED_TREE_EXPANSION_STATE"
    recommended_next = "FURTHER_READ_ONLY_AUDIT_REQUIRED_BEFORE_F30F"

# Frozen invariants.
frozen = {
    "wave2": (
        project / "cache/interleaved_mcts_wave_runs"
        / "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json",
        "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99",
    ),
    "old_ledger": (
        project / "cache/interleaved_terminal_candidate_ledgers"
        / "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json",
        "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d",
    ),
    "checkpoint": (
        project / "checkpoints/mcts_policy_value"
        / "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt",
        "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a",
    ),
}
frozen_status = {}
for label, (path, expected) in frozen.items():
    observed = hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None
    frozen_status[label] = {
        "path": str(path),
        "expected_sha256": expected,
        "observed_sha256": observed,
        "unchanged": observed == expected,
    }
if not all(value["unchanged"] for value in frozen_status.values()):
    raise SystemExit("FROZEN_AUTHORITY_CHANGED")

source_expected = {
    "src/foldbindrl/mcts/resumable_search_wave.py":
        "07f9a94910d71a3a853baba0da55fb694f4ae3ea179adee72096ee0790ee9d11",
    "src/foldbindrl/mcts/gpu3_wave_runtime.py":
        "27bafed096bde56842931ebff1e2e6e7c3e8d66c93e78f4ffd8131855037623a",
    "src/foldbindrl/mcts/fresh_corrected_canary_authority.py":
        "d29234f9997be35edc4d3ec148a4a76cf0bc94154ecd1a51a361053202bc1dc8",
    "src/foldbindrl/mcts/internal_node_evidence.py":
        "5c7fa18a239d4c03dc7105bb126612c405a3f76dada8fc3c53ad5da67924fd7f",
    "src/foldbindrl/mcts/persistent_on_demand_packing_cache.py":
        "0eea0209fc5c81485abcde645bc19440f793391121b4e490be46880e654dff48",
    "src/foldbindrl/mcts/packing_puct_executor.py":
        "e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664",
}
source_status = {}
for relative, expected in source_expected.items():
    path = project / relative
    observed = hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None
    source_status[relative] = {
        "expected_sha256": expected,
        "observed_sha256": observed,
        "unchanged": observed == expected,
    }
if not all(value["unchanged"] for value in source_status.values()):
    raise SystemExit("F30D_SOURCE_CHANGED")

detail_lines = []
detail_lines.append("F30E_R1 PROVIDER / TREE EXPANSION DETAIL")
detail_lines.append("=" * 100)
for record_index, record, row in proposal_rows:
    detail_lines.append(
        "RECORD={record} RANK={rank} ACTION={pos}:{aa} "
        "P={prob:.12g} EVALUATED={evaluated} FEASIBLE={feasible} "
        "REASON={reason} OUTCOME={outcome} ACCEPTED={accepted} "
        "CHILD={child} PROVIDER_EVIDENCE={evidence}".format(
            record=record_index,
            rank=row.get("rank"),
            pos=row.get("position"),
            aa=row.get("amino_acid"),
            prob=float(row.get("policy_probability", 0.0)),
            evaluated=row.get("provider_evaluated"),
            feasible=row.get("feasible"),
            reason=row.get("decision_reason"),
            outcome=row.get("tree_outcome"),
            accepted=row.get("accepted_into_tree"),
            child=row.get("child_node_id"),
            evidence=row.get("provider_evidence_fingerprint"),
        )
    )
detail_lines.append("")
detail_lines.append("REASON_COUNTS=" + json.dumps(reason_counts, sort_keys=True))
detail_lines.append("TREE_OUTCOME_COUNTS=" + json.dumps(outcome_counts, sort_keys=True))
detail_lines.append("")
detail_lines.append("PROVIDER SIDECARS")
detail_lines.append("=" * 100)
for row in sidecars:
    detail_lines.append(json.dumps(row, ensure_ascii=False, sort_keys=True))
details_path.write_text("\n".join(detail_lines) + "\n", encoding="utf-8")

report = {
    "stage": "120F30E_R2",
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "recommended_next": recommended_next,
    "canary_result_path": str(result_path),
    "wave_manifest_path": str(wave_path),
    "wave_manifest_sha256": wave_sha,
    "internal_node_evidence_path": str(evidence_path),
    "internal_node_evidence_sha256": evidence_sha,
    "root_visit_count": root_visit_count,
    "node_count": node_count,
    "proposal_row_count": len(proposal_rows),
    "provider_evaluated_count": len(evaluated),
    "provider_feasible_count": len(feasible),
    "provider_rejected_count": len(rejected),
    "provider_unevaluated_count": len(unevaluated),
    "accepted_into_tree_count": accepted_count,
    "provider_evidence_count": len(provider_evidence_fps),
    "provider_evidence_sidecar_count": len(sidecars),
    "decision_reason_counts": dict(sorted(reason_counts.items())),
    "tree_outcome_counts": dict(sorted(outcome_counts.items())),
    "proposal_rows": [item[2] for item in proposal_rows],
    "provider_sidecars": sidecars,
    "frozen_authority": frozen_status,
    "source_status": source_status,
    "production_code_modified": False,
    "gpu_used": False,
    "training_started": False,
    "terminal_evaluation_started": False,
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("CLASSIFICATION=" + classification)
print("RECOMMENDED_NEXT=" + recommended_next)
print("ROOT_VISIT_COUNT=" + str(root_visit_count))
print("NODE_COUNT=" + str(node_count))
print("PROVIDER_EVALUATED_COUNT=" + str(len(evaluated)))
print("PROVIDER_FEASIBLE_COUNT=" + str(len(feasible)))
print("PROVIDER_REJECTED_COUNT=" + str(len(rejected)))
print("ACCEPTED_INTO_TREE_COUNT=" + str(accepted_count))
print("DECISION_REASON_COUNTS=" + json.dumps(dict(sorted(reason_counts.items())), sort_keys=True))
print("TREE_OUTCOME_COUNTS=" + json.dumps(dict(sorted(outcome_counts.items())), sort_keys=True))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_R2_STATUS=FAIL'
            echo "AUDIT_RC=$rc"
            echo 'AUDIT_MODE=READ_ONLY'
            echo 'PRODUCTION_CODE_MODIFIED=false'
            echo 'GPU_USED=false'
            echo 'TRAINING_STARTED=false'
            echo 'TERMINAL_EVALUATION_STARTED=false'
            echo "REPORT=$report"
            echo "DETAILS=$details"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    local classification next root_visits node_count eval_count feasible_count rejected_count accepted_count reasons outcomes
    classification="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["classification"])
PY
)"
    next="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["recommended_next"])
PY
)"
    root_visits="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["root_visit_count"])
PY
)"
    node_count="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["node_count"])
PY
)"
    eval_count="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["provider_evaluated_count"])
PY
)"
    feasible_count="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["provider_feasible_count"])
PY
)"
    rejected_count="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["provider_rejected_count"])
PY
)"
    accepted_count="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["accepted_into_tree_count"])
PY
)"
    reasons="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.dumps(json.load(open(sys.argv[1]))["decision_reason_counts"], sort_keys=True, separators=(",",":")))
PY
)"
    outcomes="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.dumps(json.load(open(sys.argv[1]))["tree_outcome_counts"], sort_keys=True, separators=(",",":")))
PY
)"

    {
        echo 'STAGE_120F30E_R2_STATUS=PASS'
        echo 'AUDIT_MODE=READ_ONLY'
        echo "CLASSIFICATION=$classification"
        echo "ROOT_VISIT_COUNT=$root_visits"
        echo "NODE_COUNT=$node_count"
        echo "PROVIDER_EVALUATED_COUNT=$eval_count"
        echo "PROVIDER_FEASIBLE_COUNT=$feasible_count"
        echo "PROVIDER_REJECTED_COUNT=$rejected_count"
        echo "ACCEPTED_INTO_TREE_COUNT=$accepted_count"
        echo "DECISION_REASON_COUNTS=$reasons"
        echo "TREE_OUTCOME_COUNTS=$outcomes"
        echo 'OLD_WAVE2_UNCHANGED=true'
        echo 'OLD_CANDIDATE_LEDGER_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'F30D_SOURCE_UNCHANGED=true'
        echo 'PRODUCTION_CODE_MODIFIED=false'
        echo 'GPU_USED=false'
        echo 'TRAINING_STARTED=false'
        echo 'TERMINAL_EVALUATION_STARTED=false'
        echo "REPORT=$report"
        echo "DETAILS=$details"
        echo "LOG=$log_file"
        echo "NEXT=$next"
    } | tee "$summary"

    return 0
}

main "$@"
