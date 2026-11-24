#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R5
#
# Targeted feasibility canary for the two root static-packing-support actions:
#   6:R  -- already evaluated in F30E_R1 and rejected by exact dynamic geometry
#   2:Q  -- static-support action not evaluated in F30E_R1
#
# Purpose:
#   Determine whether at least one static-support action is actually feasible
#   under the exact current root sequence / pose / scaffold / geometry.
#
# Safety:
#   - NO src/foldbindrl/** modification
#   - NO GPU
#   - NO policy/value inference
#   - NO MCTS expansion
#   - NO ESMFold / Boltz2 / PyRosetta
#   - NO terminal evaluation / reward
#   - NO native backup
#   - NO replay / training / promotion
#   - provider config frozen at candidate_limit=8, cumulative_probability=0.95
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F30E_R5_run_targeted_two_support_action_feasibility_canary.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local r4_report="$log_root/120F30E_R4_static_support_dynamic_geometry_provenance.json"
    local r3_report="$log_root/120F30E_R3_policy_packing_feasibility_alignment.json"
    local result="$log_root/120F30E_R1_gpu3_canary_result.json"
    local runtime="$log_root/120F30E_R1_runtime_assets.json"

    local report="$log_root/120F30E_R5_targeted_two_support_action_feasibility_canary.json"
    local details="$log_root/120F30E_R5_targeted_two_support_action_feasibility_canary.txt"
    local log_file="$log_root/120F30E_R5_targeted_two_support_action_feasibility_canary.log"
    local summary="$log_root/120F30E_R5_SUMMARY.txt"

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$details"
    : > "$summary"
    rm -f "$report"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30E_R5_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi

    cd "$project" || return 120

    local rc=0
    CUDA_VISIBLE_DEVICES="" \
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
    "$python_bin" - \
        "$project" "$r4_report" "$r3_report" "$result" "$runtime" \
        "$report" "$details" >>"$log_file" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

project = Path(sys.argv[1]).resolve()
r4_path = Path(sys.argv[2]).resolve()
r3_path = Path(sys.argv[3]).resolve()
result_path = Path(sys.argv[4]).resolve()
runtime_path = Path(sys.argv[5]).resolve()
report_path = Path(sys.argv[6]).resolve()
details_path = Path(sys.argv[7]).resolve()

for label, path in (
    ("R4_REPORT", r4_path),
    ("R3_REPORT", r3_path),
    ("R1_RESULT", result_path),
    ("R1_RUNTIME", runtime_path),
):
    if not path.is_file():
        raise SystemExit(f"F30E_R5_{label}_MISSING:{path}")

r4 = json.loads(r4_path.read_text(encoding="utf-8"))
r3 = json.loads(r3_path.read_text(encoding="utf-8"))
result = json.loads(result_path.read_text(encoding="utf-8"))
runtime = json.loads(runtime_path.read_text(encoding="utf-8"))

if r4.get("status") != "PASS" or r4.get("audit_mode") != "READ_ONLY":
    raise SystemExit("F30E_R5_R4_NOT_PASS_READ_ONLY")
if r3.get("status") != "PASS":
    raise SystemExit("F30E_R5_R3_NOT_PASS")
if result.get("status") != "PASS":
    raise SystemExit("F30E_R5_R1_RESULT_NOT_PASS")

root_id = str(r4["root_id"])
context_id = str(r4["context_id"])
sequence = str(r4["sequence"])
scaffold_id = str(r4["scaffold_id"])
pose_id = str(r4["pose_id"])
geometry_fp_expected = str(r4["geometry_fingerprint"])

support_rows = r4.get("support_actions")
if not isinstance(support_rows, list) or len(support_rows) != 2:
    raise SystemExit("F30E_R5_EXPECTED_EXACTLY_TWO_SUPPORT_ACTIONS")
support_by_action = {str(row["action"]): row for row in support_rows}
if set(support_by_action) != {"2:Q", "6:R"}:
    raise SystemExit(
        "F30E_R5_SUPPORT_ACTION_AUTHORITY_DIFFERS:"
        + json.dumps(sorted(support_by_action))
    )

if support_by_action["6:R"].get("exact_state_cache_truth") is not False:
    raise SystemExit("F30E_R5_6R_MUST_HAVE_PRIOR_EXACT_REJECTION")
if support_by_action["2:Q"].get("exact_state_cache_truth") is not None:
    raise SystemExit("F30E_R5_2Q_MUST_BE_PREVIOUSLY_UNEVALUATED")

required_runtime = (
    "context_artifact",
    "verified_context_artifact",
    "field_artifact",
    "scaffold_root",
    "rotamer_index_artifact",
    "geometry_audit",
    "receptor",
)
for key in required_runtime:
    value = runtime.get(key)
    if not isinstance(value, str) or not value:
        raise SystemExit(f"F30E_R5_RUNTIME_ASSET_MISSING:{key}")
    path = Path(value).resolve()
    if not path.exists():
        raise SystemExit(f"F30E_R5_RUNTIME_ASSET_PATH_MISSING:{key}:{path}")

# Freeze runtime search provider semantics. Stage13 can have 16/.99, but the
# corrected search/provider authority is explicitly 8/.95.
candidate_limit = int(runtime.get("search_candidate_limit", -1))
cumulative_probability = float(
    runtime.get("search_cumulative_probability", float("nan"))
)
if candidate_limit != 8 or abs(cumulative_probability - 0.95) > 1e-12:
    raise SystemExit("F30E_R5_SEARCH_PROVIDER_CONFIG_DIFFERS_FROM_FROZEN_8_095")

resolver = StaticGeometryResolver(
    project_root=project,
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(runtime["verified_context_artifact"]).resolve(),
    field_artifact=Path(runtime["field_artifact"]).resolve(),
    scaffold_root=Path(runtime["scaffold_root"]).resolve(),
    receptor_path=Path(runtime["receptor"]).resolve(),
)
geometry = resolver.resolve(context_id)
geometry_fp_observed = str(getattr(geometry, "geometry_fingerprint", ""))
if geometry_fp_observed != geometry_fp_expected:
    raise SystemExit(
        "F30E_R5_GEOMETRY_FINGERPRINT_DIFFERS:"
        + geometry_fp_observed + ":expected=" + geometry_fp_expected
    )

raw_provider = BBDepOnDemandPackingProvider(
    project_root=project,
    resolver=resolver,
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(runtime["verified_context_artifact"]).resolve(),
    index_artifact=Path(runtime["rotamer_index_artifact"]).resolve(),
    geometry_audit_artifact=Path(runtime["geometry_audit"]).resolve(),
    config=OnDemandRotamerPackingConfig(
        maximum_candidates_per_amino_acid=8,
        cumulative_probability=0.95,
    ),
)
provider = PersistentOnDemandPackingProvider(
    raw_provider,
    cache_root=project / "cache" / "on_demand_packing_decisions",
)

def snapshot_cache():
    decision_root = project / "cache/on_demand_packing_decisions"
    evidence_root = project / "cache/on_demand_packing_evidence"
    decision_files = set()
    evidence_files = set()
    if decision_root.is_dir():
        decision_files = {
            str(path.resolve()) for path in decision_root.rglob("*.json")
        }
    if evidence_root.is_dir():
        evidence_files = {
            str(path.resolve()) for path in evidence_root.rglob("*.json")
        }
    return decision_files, evidence_files

before_decisions, before_evidence = snapshot_cache()

def make_request(position, aa):
    return OnDemandPackingRequest.create(
        context_id=context_id,
        scaffold_id=scaffold_id,
        pose_id=pose_id,
        current_sequence=sequence,
        position=int(position),
        target_amino_acid=str(aa),
        remaining_budget=12,
        mutation_history=(),
    )

actions = ((6, "R"), (2, "Q"))
results = []
for position, aa in actions:
    request = make_request(position, aa)
    decision = provider.evaluate(request, geometry)
    results.append({
        "position": position,
        "amino_acid": aa,
        "action": f"{position}:{aa}",
        "request_fingerprint": str(request.request_fingerprint),
        "provider_id": str(decision.provider_id),
        "feasible": bool(decision.feasible),
        "reason": str(decision.reason),
        "packing_fingerprints": list(decision.packing_fingerprints),
        "evaluated_candidate_count":
            int(decision.evaluated_candidate_count),
        "decision_fingerprint": str(decision.decision_fingerprint),
    })

after_decisions, after_evidence = snapshot_cache()
new_decision_files = sorted(after_decisions - before_decisions)
new_evidence_files = sorted(after_evidence - before_evidence)

result_by_action = {row["action"]: row for row in results}

# 6:R must reproduce the earlier rejection for the identical physical state.
if result_by_action["6:R"]["feasible"] is not False:
    raise SystemExit("F30E_R5_6R_PREVIOUS_REJECTION_NOT_REPRODUCED")
if result_by_action["6:R"]["reason"] != "REJECT_PROPOSED_ROTAMER_GEOMETRY":
    raise SystemExit(
        "F30E_R5_6R_REJECTION_REASON_DIFFERS:"
        + result_by_action["6:R"]["reason"]
    )

q_feasible = bool(result_by_action["2:Q"]["feasible"])
q_reason = str(result_by_action["2:Q"]["reason"])

if q_feasible:
    if not result_by_action["2:Q"]["packing_fingerprints"]:
        raise SystemExit("F30E_R5_2Q_FEASIBLE_WITHOUT_PACKING_FINGERPRINT")
    classification = (
        "SECOND_STATIC_SUPPORT_ACTION_IS_EXACT_DYNAMIC_FEASIBLE_"
        "POLICY_TOP8_MISSED_FEASIBLE_SUPPORT_CONTROL"
    )
    next_stage = (
        "120F30E_R6_AUDIT_EXACT_GEN3_POLICY_RANK_OF_FEASIBLE_2Q_"
        "BEFORE_ANY_SEARCH_REPAIR"
    )
else:
    if result_by_action["2:Q"]["packing_fingerprints"]:
        raise SystemExit("F30E_R5_2Q_REJECTED_WITH_PACKING_FINGERPRINT")
    classification = (
        "BOTH_STATIC_SUPPORT_ACTIONS_FAIL_EXACT_DYNAMIC_GEOMETRY_"
        "ROOT_HAS_NO_SUPPORTED_FEASIBLE_CONTROL"
    )
    next_stage = (
        "120F30E_R6_SELECT_FRESH_ROOT_WITH_EXISTING_OR_TARGETED_"
        "EXACT_FEASIBLE_CONTROL"
    )

stats = provider.statistics()

# Frozen authorities.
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
    observed = (
        hashlib.sha256(path.read_bytes()).hexdigest()
        if path.is_file() else None
    )
    frozen_status[label] = {
        "path": str(path),
        "expected_sha256": expected,
        "observed_sha256": observed,
        "unchanged": observed == expected,
    }
if not all(row["unchanged"] for row in frozen_status.values()):
    raise SystemExit("F30E_R5_FROZEN_AUTHORITY_CHANGED")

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
    observed = (
        hashlib.sha256(path.read_bytes()).hexdigest()
        if path.is_file() else None
    )
    source_status[relative] = {
        "expected_sha256": expected,
        "observed_sha256": observed,
        "unchanged": observed == expected,
    }
if not all(row["unchanged"] for row in source_status.values()):
    raise SystemExit("F30E_R5_F30D_SOURCE_CHANGED")

report = {
    "stage": "120F30E_R5",
    "status": "PASS",
    "mode": "TARGETED_PROVIDER_CANARY_NO_GPU",
    "classification": classification,
    "next_stage": next_stage,
    "root_id": root_id,
    "context_id": context_id,
    "sequence": sequence,
    "scaffold_id": scaffold_id,
    "pose_id": pose_id,
    "geometry_fingerprint": geometry_fp_observed,
    "provider_config": {
        "maximum_candidates_per_amino_acid": 8,
        "cumulative_probability": 0.95,
    },
    "actions": results,
    "provider_statistics": stats,
    "new_persistent_decision_files": new_decision_files,
    "new_provider_evidence_files": new_evidence_files,
    "new_persistent_decision_file_count": len(new_decision_files),
    "new_provider_evidence_file_count": len(new_evidence_files),
    "six_r_rejection_reproduced": True,
    "two_q_exact_dynamic_feasible": q_feasible,
    "two_q_exact_dynamic_reason": q_reason,
    "frozen_authority": frozen_status,
    "source_status": source_status,
    "production_code_modified": False,
    "gpu_used": False,
    "policy_value_inference_used": False,
    "mcts_expansion_used": False,
    "provider_called": True,
    "terminal_evaluation_started": False,
    "native_terminal_backup_started": False,
    "training_started": False,
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

lines = [
    "F30E_R5 TARGETED TWO SUPPORT ACTION FEASIBILITY CANARY",
    "=" * 108,
    f"CLASSIFICATION={classification}",
    f"ROOT_ID={root_id}",
    f"CONTEXT_ID={context_id}",
    f"SEQUENCE={sequence}",
    f"GEOMETRY_FINGERPRINT={geometry_fp_observed}",
    "",
]
for row in results:
    lines.append(
        "ACTION={action} FEASIBLE={feasible} REASON={reason} "
        "EVALUATED_CANDIDATE_COUNT={count} PACKING_FP_COUNT={fp_count} "
        "REQUEST_FP={request_fp} DECISION_FP={decision_fp}".format(
            action=row["action"],
            feasible=row["feasible"],
            reason=row["reason"],
            count=row["evaluated_candidate_count"],
            fp_count=len(row["packing_fingerprints"]),
            request_fp=row["request_fingerprint"],
            decision_fp=row["decision_fingerprint"],
        )
    )
lines.extend([
    "",
    "NEW PERSISTENT DECISION FILES",
    "-" * 108,
    *new_decision_files,
    "",
    "NEW PROVIDER EVIDENCE FILES",
    "-" * 108,
    *new_evidence_files,
    "",
    "PROVIDER STATISTICS",
    "-" * 108,
    json.dumps(stats, ensure_ascii=False, sort_keys=True, indent=2),
])
details_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

print("CLASSIFICATION=" + classification)
print("NEXT_STAGE=" + next_stage)
for row in results:
    print(
        "ACTION_{action}_FEASIBLE={feasible}".format(
            action=row["action"].replace(":", "_"),
            feasible=str(row["feasible"]).lower(),
        )
    )
    print(
        "ACTION_{action}_REASON={reason}".format(
            action=row["action"].replace(":", "_"),
            reason=row["reason"],
        )
    )
    print(
        "ACTION_{action}_EVALUATED_CANDIDATE_COUNT={count}".format(
            action=row["action"].replace(":", "_"),
            count=row["evaluated_candidate_count"],
        )
    )
print("NEW_PERSISTENT_DECISION_FILE_COUNT=" + str(len(new_decision_files)))
print("NEW_PROVIDER_EVIDENCE_FILE_COUNT=" + str(len(new_evidence_files)))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_R5_STATUS=FAIL'
            echo "CANARY_RC=$rc"
            echo 'PRODUCTION_CODE_MODIFIED=false'
            echo 'GPU_USED=false'
            echo 'POLICY_VALUE_INFERENCE_USED=false'
            echo 'MCTS_EXPANSION_USED=false'
            echo 'TERMINAL_EVALUATION_STARTED=false'
            echo 'NATIVE_TERMINAL_BACKUP_STARTED=false'
            echo 'TRAINING_STARTED=false'
            echo "REPORT=$report"
            echo "DETAILS=$details"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    local classification next_stage r_feasible r_reason r_count q_feasible q_reason q_count new_decisions new_evidence
    classification="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["classification"])
PY
)"
    next_stage="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["next_stage"])
PY
)"
    r_feasible="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(next(r["feasible"] for r in d["actions"] if r["action"]=="6:R"))
PY
)"
    r_reason="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(next(r["reason"] for r in d["actions"] if r["action"]=="6:R"))
PY
)"
    r_count="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(next(r["evaluated_candidate_count"] for r in d["actions"] if r["action"]=="6:R"))
PY
)"
    q_feasible="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(next(r["feasible"] for r in d["actions"] if r["action"]=="2:Q"))
PY
)"
    q_reason="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(next(r["reason"] for r in d["actions"] if r["action"]=="2:Q"))
PY
)"
    q_count="$("$python_bin" - "$report" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(next(r["evaluated_candidate_count"] for r in d["actions"] if r["action"]=="2:Q"))
PY
)"
    new_decisions="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["new_persistent_decision_file_count"])
PY
)"
    new_evidence="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["new_provider_evidence_file_count"])
PY
)"

    {
        echo 'STAGE_120F30E_R5_STATUS=PASS'
        echo 'MODE=TARGETED_PROVIDER_CANARY_NO_GPU'
        echo "CLASSIFICATION=$classification"
        echo "ACTION_6_R_FEASIBLE=$r_feasible"
        echo "ACTION_6_R_REASON=$r_reason"
        echo "ACTION_6_R_EVALUATED_CANDIDATE_COUNT=$r_count"
        echo "ACTION_2_Q_FEASIBLE=$q_feasible"
        echo "ACTION_2_Q_REASON=$q_reason"
        echo "ACTION_2_Q_EVALUATED_CANDIDATE_COUNT=$q_count"
        echo "NEW_PERSISTENT_DECISION_FILE_COUNT=$new_decisions"
        echo "NEW_PROVIDER_EVIDENCE_FILE_COUNT=$new_evidence"
        echo 'OLD_WAVE2_UNCHANGED=true'
        echo 'OLD_CANDIDATE_LEDGER_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'F30D_SOURCE_UNCHANGED=true'
        echo 'PRODUCTION_CODE_MODIFIED=false'
        echo 'GPU_USED=false'
        echo 'POLICY_VALUE_INFERENCE_USED=false'
        echo 'MCTS_EXPANSION_USED=false'
        echo 'PROVIDER_CALLED=true'
        echo 'TERMINAL_EVALUATION_STARTED=false'
        echo 'NATIVE_TERMINAL_BACKUP_STARTED=false'
        echo 'TRAINING_STARTED=false'
        echo "REPORT=$report"
        echo "DETAILS=$details"
        echo "LOG=$log_file"
        echo "NEXT=$next_stage"
    } | tee "$summary"

    return 0
}

main "$@"
