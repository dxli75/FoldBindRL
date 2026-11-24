#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R7A
#
# READ-ONLY preflight before any source-level terminal-replay repair.
#
# R6B proved that, for both current candidates, the FINAL persistent decision
# contains the same packing_fingerprints as the search record. However R6B
# intentionally matched only the mutation's physical fields and did not yet
# prove equality of the two remaining persistent query authorities:
#   provider_id
#   geometry_fingerprint
#
# R7A therefore:
#   1. instantiates the CURRENT Stage13 replayer WITHOUT evaluating packing;
#   2. compares its provider_id + resolved geometry_fingerprint against the
#      exact matching persistent search-time records from R6B;
#   3. searches existing immutable caches for structural evidence carrying the
#      expected historical packing fingerprints;
#   4. classifies whether a safe direct R7B repair is possible, or whether the
#      old candidate must not be force-replayed and a fresh search event is
#      required after evidence persistence is repaired.
#
# No source/config/cache writes. No Anchor replay. No packing evaluate.
# No reward / MCTS backup / replay dataset / training / GPU.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F26E_R7A_audit_exact_persistent_authority_and_evidence_recoverability.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local r6b="$tmp/120F26E_R6B_exact_mutation_query_lineage.json"
    local r5="$tmp/120F26E_R5_exact_runtime_inputs.json"
    local replay_src="$project/src/foldbindrl/mcts/on_demand_terminal_replay.py"
    local cache_src="$project/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"

    local report="$tmp/120F26E_R7A_persistent_authority_and_evidence.json"
    local detail="$tmp/120F26E_R7A_persistent_authority_and_evidence.txt"
    local log="$tmp/120F26E_R7A_audit.log"
    local summary="$tmp/120F26E_R7A_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$log"
    : > "$detail"
    : > "$summary"

    local rc=0
    for p in "$python_bin" "$r6b" "$r5" "$replay_src" "$cache_src"; do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done
    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7A_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "AUDIT_MODE=READ_ONLY"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local replay_before cache_before
    replay_before="$(sha256sum "$replay_src" | awk '{print $1}')"
    cache_before="$(sha256sum "$cache_src" | awk '{print $1}')"

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$r6b" "$r5" "$report" "$detail" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import json
import sys
from pathlib import Path

from foldbindrl.mcts.on_demand_terminal_replay import OnDemandTerminalPackingReplayer

project = Path(sys.argv[1]).resolve()
r6b_path = Path(sys.argv[2]).resolve()
r5_path = Path(sys.argv[3]).resolve()
report_path = Path(sys.argv[4]).resolve()
detail_path = Path(sys.argv[5]).resolve()

def load(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))

r6b = load(r6b_path)
r5 = load(r5_path)

if r6b.get("status") != "PASS":
    raise SystemExit("R7A_R6B_REPORT_NOT_PASS")
if r6b.get("aggregate_classification") != \
        "FINAL_PERSISTENT_DECISION_MATCHES_SEARCH_TERMINAL_FINGERPRINTS":
    raise SystemExit(
        "R7A_R6B_CLASSIFICATION_DIFFERS:"
        + str(r6b.get("aggregate_classification"))
    )

required_r5 = (
    "context_artifact",
    "interaction_field_artifact",
    "rotamer_index_artifact",
    "geometry_audit",
    "scaffold_root",
    "receptor",
    "candidate_limit",
    "cumulative_probability",
)
missing = [k for k in required_r5 if r5.get(k) in (None, "")]
if missing:
    raise SystemExit("R7A_R5_RUNTIME_KEYS_MISSING:" + ",".join(missing))

verified = project / "cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
if not verified.is_file():
    raise SystemExit("R7A_VERIFIED_CONTEXT_ARTIFACT_MISSING")

replayer = OnDemandTerminalPackingReplayer(
    project_root=project,
    context_artifact=Path(r5["context_artifact"]),
    verified_context_artifact=verified,
    field_artifact=Path(r5["interaction_field_artifact"]),
    rotamer_index_artifact=Path(r5["rotamer_index_artifact"]),
    geometry_audit=Path(r5["geometry_audit"]),
    scaffold_root=Path(r5["scaffold_root"]),
    receptor=Path(r5["receptor"]),
    candidate_limit=int(r5["candidate_limit"]),
    cumulative_probability=float(r5["cumulative_probability"]),
)

try:
    runtime_provider_id = str(replayer.provider.provider_id)

    candidate_results = {}
    all_expected = set()
    authority_match_all = True

    for cid, row in sorted(r6b.get("candidate_results", {}).items()):
        steps = row.get("steps")
        if not isinstance(steps, list) or not steps:
            raise SystemExit("R7A_R6B_STEPS_MISSING:" + cid)
        final_step = steps[-1]
        expected = tuple(sorted(str(x) for x in row.get(
            "expected_terminal_packing_fingerprints", []
        )))
        if not expected:
            raise SystemExit("R7A_EXPECTED_FINGERPRINTS_MISSING:" + cid)

        all_expected.update(expected)
        records = final_step.get("persistent_records")
        if not isinstance(records, list) or not records:
            raise SystemExit("R7A_FINAL_PERSISTENT_RECORDS_MISSING:" + cid)

        matching_records = []
        for rec in records:
            fps = rec.get("packing_fingerprints")
            if isinstance(fps, list) and tuple(sorted(str(x) for x in fps)) == expected:
                matching_records.append(rec)
        if not matching_records:
            raise SystemExit("R7A_NO_MATCHING_FINAL_PERSISTENT_RECORD:" + cid)

        provider_ids = sorted({
            str(rec.get("provider_id", ""))
            for rec in matching_records if rec.get("provider_id")
        })
        geometry_fps = sorted({
            str((rec.get("query_identity") or {}).get("geometry_fingerprint", ""))
            for rec in matching_records
            if (rec.get("query_identity") or {}).get("geometry_fingerprint")
        })

        if len(provider_ids) != 1:
            raise SystemExit(
                "R7A_PERSISTENT_PROVIDER_AUTHORITY_COUNT_DIFFERS:"
                + cid + ":" + str(len(provider_ids))
            )
        if len(geometry_fps) != 1:
            raise SystemExit(
                "R7A_PERSISTENT_GEOMETRY_AUTHORITY_COUNT_DIFFERS:"
                + cid + ":" + str(len(geometry_fps))
            )

        context_id = str(row.get("context_id", ""))
        if not context_id:
            raise SystemExit("R7A_CONTEXT_ID_MISSING:" + cid)
        geometry = replayer.resolver.resolve(context_id)
        runtime_geometry_fp = str(geometry.geometry_fingerprint)

        provider_match = runtime_provider_id == provider_ids[0]
        geometry_match = runtime_geometry_fp == geometry_fps[0]
        authority_match = provider_match and geometry_match
        authority_match_all = authority_match_all and authority_match

        candidate_results[cid] = {
            "expected_terminal_packing_fingerprints": list(expected),
            "persistent_provider_id": provider_ids[0],
            "runtime_provider_id": runtime_provider_id,
            "provider_id_match": provider_match,
            "persistent_geometry_fingerprint": geometry_fps[0],
            "runtime_geometry_fingerprint": runtime_geometry_fp,
            "geometry_fingerprint_match": geometry_match,
            "exact_persistent_query_authority_match": authority_match,
            "matching_persistent_record_count": len(matching_records),
            "matching_query_keys": sorted({
                str(rec.get("query_key", ""))
                for rec in matching_records if rec.get("query_key")
            }),
        }

    # Search only known immutable/current cache families for historical structural
    # evidence keyed by the exact expected packing fingerprint.
    search_roots = [
        project / "cache/on_demand_packing_decisions",
        project / "cache/rotamer_verified_contexts",
        project / "cache/simultaneous_sidechain_packings",
        project / "cache/interleaved_mcts_expanded_wave_runs",
        project / "cache/interleaved_mcts_wave_runs",
        project / "cache/interleaved_mcts_tree_snapshots",
        project / "cache/mcts_terminal_candidate_portfolios",
    ]
    search_roots = [p for p in search_roots if p.exists()]

    evidence_hits = {fp: [] for fp in sorted(all_expected)}
    scanned = 0

    def walk(obj, prefix=""):
        if isinstance(obj, dict):
            yield prefix, obj
            for k, v in obj.items():
                kp = f"{prefix}.{k}" if prefix else str(k)
                yield from walk(v, kp)
        elif isinstance(obj, list):
            for i, v in enumerate(obj):
                yield from walk(v, f"{prefix}[{i}]")

    for root in search_roots:
        for path in root.rglob("*.json"):
            if not path.is_file():
                continue
            try:
                if path.stat().st_size > 64 * 1024 * 1024:
                    continue
                raw = path.read_text(encoding="utf-8", errors="replace")
            except Exception:
                continue
            present = [fp for fp in all_expected if fp in raw]
            if not present:
                continue
            scanned += 1
            try:
                doc = json.loads(raw)
            except Exception:
                continue
            for kp, obj in walk(doc):
                if not isinstance(obj, dict):
                    continue
                pf = obj.get("packing_fingerprint")
                if pf not in evidence_hits:
                    continue
                structural = {
                    "assignments_present": isinstance(obj.get("assignments"), list),
                    "nodes_present": isinstance(obj.get("nodes"), list),
                    "packing_score_present": "packing_score" in obj,
                    "packed_position_count_present": "packed_position_count" in obj,
                    "sequence_present": isinstance(obj.get("sequence"), str),
                    "context_id_present": isinstance(obj.get("context_id"), str),
                }
                evidence_hits[str(pf)].append({
                    "path": str(path.resolve()),
                    "record_path": kp,
                    "structural_fields": structural,
                    "recoverable_directly": (
                        structural["assignments_present"]
                        and structural["packing_score_present"]
                    ),
                })

    recoverable = {}
    for fp, hits in evidence_hits.items():
        recoverable[fp] = any(bool(h.get("recoverable_directly")) for h in hits)

    evidence_recoverable_all = bool(recoverable) and all(recoverable.values())

    if not authority_match_all:
        classification = (
            "REPLAY_RUNTIME_PROVIDER_OR_GEOMETRY_AUTHORITY_DIFFERS_FROM_SEARCH"
        )
        next_stage = "120F26E_R7B_REPAIR_RUNTIME_PROVIDER_OR_GEOMETRY_AUTHORITY"
    elif evidence_recoverable_all:
        classification = (
            "EXACT_QUERY_AUTHORITY_MATCH_AND_HISTORICAL_STRUCTURAL_EVIDENCE_RECOVERABLE"
        )
        next_stage = "120F26E_R7B_REPAIR_TERMINAL_REPLAY_TO_PERSISTENT_AUTHORITY"
    else:
        classification = (
            "EXACT_QUERY_AUTHORITY_MATCH_BUT_HISTORICAL_STRUCTURAL_EVIDENCE_NOT_FULLY_PERSISTED"
        )
        next_stage = "120F26E_R7B_REPAIR_EVIDENCE_PERSISTENCE_THEN_FRESH_SAME_TREE_EVENT"

    result = {
        "status": "PASS",
        "audit_mode": "READ_ONLY",
        "classification": classification,
        "next_stage": next_stage,
        "runtime_provider_id": runtime_provider_id,
        "candidate_results": candidate_results,
        "exact_query_authority_match_all": authority_match_all,
        "expected_packing_fingerprint_count": len(all_expected),
        "structural_evidence_search_roots": [str(p) for p in search_roots],
        "structural_evidence_matched_file_count": scanned,
        "evidence_hits": evidence_hits,
        "fingerprint_recoverability": recoverable,
        "historical_structural_evidence_recoverable_all": evidence_recoverable_all,
    }
    report_path.write_text(
        json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
        encoding="utf-8",
    )

    with detail_path.open("w", encoding="utf-8") as f:
        f.write("CLASSIFICATION=" + classification + "\n")
        f.write("NEXT_STAGE=" + next_stage + "\n")
        f.write("RUNTIME_PROVIDER_ID=" + runtime_provider_id + "\n")
        f.write(
            "EXACT_QUERY_AUTHORITY_MATCH_ALL="
            + str(authority_match_all).lower() + "\n"
        )
        f.write(
            "HISTORICAL_STRUCTURAL_EVIDENCE_RECOVERABLE_ALL="
            + str(evidence_recoverable_all).lower() + "\n"
        )
        for cid, row in candidate_results.items():
            f.write("\nCANDIDATE=" + cid + "\n")
            for k, v in row.items():
                f.write(k + "=" + json.dumps(v, sort_keys=True) + "\n")
        for fp, hits in evidence_hits.items():
            f.write("\nPACKING_FINGERPRINT=" + fp + "\n")
            f.write(
                "RECOVERABLE=" + str(recoverable[fp]).lower() + "\n"
            )
            for hit in hits:
                f.write(json.dumps(hit, sort_keys=True) + "\n")

    print("F26E_R7A_AUDIT=PASS")
    print("CLASSIFICATION=" + classification)
    print("EXACT_QUERY_AUTHORITY_MATCH_ALL=" + str(authority_match_all).lower())
    print(
        "HISTORICAL_STRUCTURAL_EVIDENCE_RECOVERABLE_ALL="
        + str(evidence_recoverable_all).lower()
    )
    for cid, row in candidate_results.items():
        print(
            "CANDIDATE=" + cid
            + " PROVIDER_MATCH=" + str(row["provider_id_match"]).lower()
            + " GEOMETRY_MATCH=" + str(row["geometry_fingerprint_match"]).lower()
            + " AUTHORITY_MATCH="
            + str(row["exact_persistent_query_authority_match"]).lower()
        )
    print("EXPECTED_PACKING_FINGERPRINT_COUNT=" + str(len(all_expected)))
    print("NEXT=" + next_stage)
    print("REPORT=" + str(report_path))
    print("DETAIL=" + str(detail_path))
finally:
    replayer.close()
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7A_STATUS=FAIL"
            echo "REASON=EXACT_PERSISTENT_AUTHORITY_OR_EVIDENCE_AUDIT_FAILED"
            echo "AUDIT_MODE=READ_ONLY"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "REPORT=$report"
            echo "DETAIL=$detail"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local replay_after cache_after
    replay_after="$(sha256sum "$replay_src" | awk '{print $1}')"
    cache_after="$(sha256sum "$cache_src" | awk '{print $1}')"
    if [ "$replay_before" != "$replay_after" ] || [ "$cache_before" != "$cache_after" ]; then
        {
            echo "STAGE_120F26E_R7A_STATUS=FAIL"
            echo "REASON=SOURCE_CHANGED_DURING_READ_ONLY_AUDIT"
            echo "AUDIT_MODE=READ_ONLY"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local classification next_stage
    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_stage="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_stage"])' "$report")"

    {
        echo "STAGE_120F26E_R7A_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "CLASSIFICATION=$classification"
        echo "ANCHOR_REALIZATION_STARTED=false"
        echo "TERMINAL_REWARD_MAPPING_STARTED=false"
        echo "MCTS_BACKUP_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "NEXT=$next_stage"
        echo "REPORT=$report"
        echo "DETAIL=$detail"
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
