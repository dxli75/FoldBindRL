#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R6B
#
# READ-ONLY audit of the exact mutation-by-mutation packing query lineage.
#
# Why:
#   R5B searched the persistent cache using context + TERMINAL sequence.
#   That was too coarse/wrong for this cache schema: the persistent query key
#   stores the PRE-MUTATION current_sequence together with position and target AA.
#
# This audit reconstructs every mutation exactly as terminal replay does:
#   seed-root sequence -> mutation 1 -> ... -> terminal mutation
# and matches each request against persistent-on-demand-packing-decision-v1
# records by the physical query fields actually used by _query_identity():
#   context_id, scaffold_id, pose_id, current_sequence, position, target_amino_acid
#
# It then compares the FINAL mutation's persisted packing_fingerprints with the
# candidate's search-time terminal_compatible_packing_fingerprints.
#
# No source/config/cache modification. No Anchor. No packing execution.
# No reward / backup / replay dataset / training / GPU.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F26E_R6B_audit_exact_mutation_query_lineage.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local root_sha="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local roots="$project/cache/packing_bound_seed_roots/$root_sha.json"
    local cache_root="$project/cache/on_demand_packing_decisions"
    local cache_src="$project/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
    local replay_src="$project/src/foldbindrl/mcts/on_demand_terminal_replay.py"

    local report="$tmp/120F26E_R6B_exact_mutation_query_lineage.json"
    local detail="$tmp/120F26E_R6B_exact_mutation_query_lineage.txt"
    local log="$tmp/120F26E_R6B_audit.log"
    local summary="$tmp/120F26E_R6B_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$log"
    : > "$detail"
    : > "$summary"

    local rc=0
    for p in "$python_bin" "$portfolio" "$roots" "$cache_root" "$cache_src" "$replay_src"; do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done
    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R6B_STATUS=FAIL"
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

    local portfolio_before roots_before cache_src_before replay_src_before
    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    roots_before="$(sha256sum "$roots" | awk '{print $1}')"
    cache_src_before="$(sha256sum "$cache_src" | awk '{print $1}')"
    replay_src_before="$(sha256sum "$replay_src" | awk '{print $1}')"

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$portfolio" "$roots" "$cache_root" "$cache_src" "$replay_src" \
        "$portfolio_sha" "$root_sha" "$report" "$detail" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import hashlib
import json
import sys
from pathlib import Path

(
    portfolio_s, roots_s, cache_root_s, cache_src_s, replay_src_s,
    portfolio_sha, root_sha, report_s, detail_s,
) = sys.argv[1:]

portfolio_p = Path(portfolio_s).resolve()
roots_p = Path(roots_s).resolve()
cache_root = Path(cache_root_s).resolve()
cache_src = Path(cache_src_s).resolve()
replay_src = Path(replay_src_s).resolve()
report_p = Path(report_s).resolve()
detail_p = Path(detail_s).resolve()

CANDIDATES = (
    "80b78bd9bb219e2f95b5c63f30f5c513fd6c063f02ef3648dac7e3b94f535963",
    "93eba90d26e789b1f772458ab434f4ebc4aa029fcb9347f023fb0e4bd6ccc388",
)

def sha256(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()

def load(p):
    return json.loads(Path(p).read_text(encoding="utf-8"))

def recurse(obj, prefix=""):
    if isinstance(obj, dict):
        yield prefix, obj
        for k, v in obj.items():
            kp = f"{prefix}.{k}" if prefix else str(k)
            yield from recurse(v, kp)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            yield from recurse(v, f"{prefix}[{i}]")

def candidate_rows(doc, cid):
    return [(p, d) for p, d in recurse(doc)
            if isinstance(d, dict) and str(d.get("candidate_id", "")) == cid]

def root_rows(doc, rid):
    return [(p, d) for p, d in recurse(doc)
            if isinstance(d, dict) and str(d.get("root_id", "")) == rid]

if sha256(portfolio_p) != portfolio_sha:
    raise SystemExit("R6B_PORTFOLIO_SHA_DIFFERS")
if sha256(roots_p) != root_sha:
    raise SystemExit("R6B_PACKING_ROOT_SHA_DIFFERS")

portfolio = load(portfolio_p)
roots = load(roots_p)

# Validate that the installed sources still use the physical query identity we audit.
cache_text = cache_src.read_text(encoding="utf-8", errors="replace")
for token in (
    '"persistent-on-demand-packing-query-identity-v1"',
    '"context_id": request.context_id',
    '"scaffold_id": request.scaffold_id',
    '"pose_id": request.pose_id',
    '"current_sequence": request.current_sequence',
    '"position": request.position',
    '"target_amino_acid": request.target_amino_acid',
):
    if token not in cache_text:
        raise SystemExit("R6B_PERSISTENT_QUERY_IDENTITY_TOKEN_MISSING:" + token)

replay_text = replay_src.read_text(encoding="utf-8", errors="replace")
for token in (
    "sequence = str(seed_root.get(\"sequence\", \"\"))",
    "history = candidate.get(\"mutation_history\")",
    "current_sequence=sequence",
    "position=position",
    "target_amino_acid=amino_acid",
):
    if token not in replay_text:
        raise SystemExit("R6B_REPLAY_RECONSTRUCTION_TOKEN_MISSING:" + token)

# Read all persistent records once.
records = []
scanned = 0
for p in cache_root.rglob("*.json"):
    if not p.is_file():
        continue
    scanned += 1
    try:
        doc = load(p)
    except Exception:
        continue
    if not isinstance(doc, dict):
        continue
    if doc.get("contract") != "persistent-on-demand-packing-decision-v1":
        continue
    qi = doc.get("query_identity")
    if not isinstance(qi, dict):
        continue
    records.append({
        "path": str(p.resolve()),
        "query_key": doc.get("query_key"),
        "query_identity": qi,
        "provider_id": doc.get("provider_id"),
        "feasible": doc.get("feasible"),
        "reason": doc.get("reason"),
        "packing_fingerprints": doc.get("packing_fingerprints"),
        "evaluated_candidate_count": doc.get("evaluated_candidate_count"),
        "record_fingerprint": doc.get("record_fingerprint"),
    })

if not records:
    raise SystemExit("R6B_NO_PERSISTENT_PACKING_RECORDS_FOUND")

candidate_results = {}
aggregate_labels = []

for cid in CANDIDATES:
    hits = candidate_rows(portfolio, cid)
    if not hits:
        raise SystemExit("R6B_CANDIDATE_NOT_FOUND:" + cid)

    # Prefer the portfolio record containing both mutation history and terminal packing set.
    ranked = sorted(
        hits,
        key=lambda item: (
            0 if isinstance(item[1].get("mutation_history"), list) else 1,
            0 if isinstance(item[1].get("terminal_compatible_packing_fingerprints"), list) else 1,
            len(item[0]),
        ),
    )
    cpath, cand = ranked[0]

    rid = str(cand.get("root_id", ""))
    context_id = str(cand.get("context_id", ""))
    scaffold_id = str(cand.get("scaffold_id", ""))
    pose_id = str(cand.get("pose_id", ""))
    terminal_sequence = str(cand.get("sequence", cand.get("binder_sequence", "")))
    history = cand.get("mutation_history")
    expected = cand.get("terminal_compatible_packing_fingerprints")

    if not all((rid, context_id, scaffold_id, pose_id, terminal_sequence)):
        raise SystemExit("R6B_CANDIDATE_IDENTITY_INCOMPLETE:" + cid)
    if not isinstance(history, list) or not history:
        raise SystemExit("R6B_MUTATION_HISTORY_MISSING:" + cid)
    if not isinstance(expected, list) or not expected:
        raise SystemExit("R6B_TERMINAL_PACKING_SET_MISSING:" + cid)

    rhits = root_rows(roots, rid)
    if not rhits:
        raise SystemExit("R6B_SEED_ROOT_NOT_FOUND:" + rid)

    # Prefer exact same context.
    rhits = sorted(
        rhits,
        key=lambda item: (
            0 if str(item[1].get("context_id", "")) == context_id else 1,
            len(item[0]),
        ),
    )
    rpath, root = rhits[0]
    seed_sequence = str(root.get("sequence", ""))
    initial_state = root.get("initial_mcts_state", {})
    remaining = int(initial_state.get("remaining_budget", -1))
    if not seed_sequence or remaining < 1:
        raise SystemExit("R6B_SEED_ROOT_STATE_INCOMPLETE:" + rid)

    sequence = seed_sequence
    accumulated = []
    steps = []

    for step_index, raw in enumerate(history):
        if not isinstance(raw, (list, tuple)) or len(raw) != 3:
            raise SystemExit("R6B_MUTATION_MALFORMED:" + cid)
        position, previous, target = int(raw[0]), str(raw[1]), str(raw[2])

        if remaining < 1 or not 0 <= position < len(sequence) or sequence[position] != previous:
            raise SystemExit("R6B_REPLAY_STATE_INVALID:" + cid + ":" + str(step_index))

        physical_identity = {
            "context_id": context_id,
            "scaffold_id": scaffold_id,
            "pose_id": pose_id,
            "current_sequence": sequence,
            "position": position,
            "target_amino_acid": target,
        }

        matched = []
        for rec in records:
            qi = rec["query_identity"]
            if all(qi.get(k) == v for k, v in physical_identity.items()):
                matched.append(rec)

        fingerprint_sets = sorted({
            tuple(sorted(str(x) for x in rec.get("packing_fingerprints", [])))
            for rec in matched
            if isinstance(rec.get("packing_fingerprints"), list)
        })

        steps.append({
            "step_index": step_index,
            "remaining_budget_search_bookkeeping": remaining,
            "mutation_history_prefix": [list(x) for x in accumulated],
            "physical_identity": physical_identity,
            "persistent_record_count": len(matched),
            "persistent_query_keys": sorted({
                str(rec.get("query_key", "")) for rec in matched if rec.get("query_key")
            }),
            "persistent_provider_ids": sorted({
                str(rec.get("provider_id", "")) for rec in matched if rec.get("provider_id")
            }),
            "persistent_fingerprint_sets": [list(x) for x in fingerprint_sets],
            "persistent_records": matched,
        })

        sequence = sequence[:position] + target + sequence[position + 1:]
        accumulated.append((position, previous, target))
        remaining -= 1

    if sequence != terminal_sequence:
        raise SystemExit("R6B_RECONSTRUCTED_TERMINAL_SEQUENCE_DIFFERS:" + cid)

    final_step = steps[-1]
    expected_set = tuple(sorted(str(x) for x in expected))
    observed_sets = [
        tuple(x) for x in final_step["persistent_fingerprint_sets"]
    ]

    if not final_step["persistent_record_count"]:
        label = "FINAL_SEARCH_PHYSICAL_QUERY_NOT_FOUND_IN_PERSISTENT_CACHE"
    elif expected_set in observed_sets and len(observed_sets) == 1:
        label = "FINAL_PERSISTENT_DECISION_MATCHES_SEARCH_TERMINAL_FINGERPRINTS"
    elif expected_set in observed_sets:
        label = "FINAL_PERSISTENT_CACHE_HAS_MATCHING_AND_DIVERGENT_DECISIONS"
    else:
        label = "FINAL_PERSISTENT_DECISION_DIFFERS_FROM_SEARCH_TERMINAL_FINGERPRINTS"

    aggregate_labels.append(label)
    candidate_results[cid] = {
        "candidate_record_path": cpath,
        "seed_root_record_path": rpath,
        "root_id": rid,
        "context_id": context_id,
        "scaffold_id": scaffold_id,
        "pose_id": pose_id,
        "seed_sequence": seed_sequence,
        "terminal_sequence": terminal_sequence,
        "mutation_count": len(history),
        "expected_terminal_packing_fingerprints": list(expected_set),
        "steps": steps,
        "final_classification": label,
    }

if len(set(aggregate_labels)) == 1:
    aggregate = aggregate_labels[0]
else:
    aggregate = "MIXED:" + ",".join(sorted(set(aggregate_labels)))

result = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "persistent_cache_json_scanned": scanned,
    "persistent_decision_record_count": len(records),
    "candidate_results": candidate_results,
    "aggregate_classification": aggregate,
}
report_p.write_text(
    json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

with detail_p.open("w", encoding="utf-8") as f:
    f.write("PERSISTENT_CACHE_JSON_SCANNED=" + str(scanned) + "\n")
    f.write("PERSISTENT_DECISION_RECORD_COUNT=" + str(len(records)) + "\n")
    f.write("AGGREGATE_CLASSIFICATION=" + aggregate + "\n")
    for cid, result_row in candidate_results.items():
        f.write("\n===== CANDIDATE " + cid + " =====\n")
        f.write("FINAL_CLASSIFICATION=" + result_row["final_classification"] + "\n")
        f.write(
            "EXPECTED_TERMINAL_FINGERPRINTS="
            + json.dumps(result_row["expected_terminal_packing_fingerprints"], sort_keys=True)
            + "\n"
        )
        for step in result_row["steps"]:
            f.write(
                "STEP="
                + str(step["step_index"])
                + " RECORD_COUNT="
                + str(step["persistent_record_count"])
                + " IDENTITY="
                + json.dumps(step["physical_identity"], sort_keys=True)
                + " FINGERPRINT_SETS="
                + json.dumps(step["persistent_fingerprint_sets"], sort_keys=True)
                + "\n"
            )

print("F26E_R6B_AUDIT=PASS")
print("PERSISTENT_CACHE_JSON_SCANNED=" + str(scanned))
print("PERSISTENT_DECISION_RECORD_COUNT=" + str(len(records)))
for cid, row in candidate_results.items():
    print(
        "CANDIDATE="
        + cid
        + " MUTATION_COUNT="
        + str(row["mutation_count"])
        + " FINAL_PERSISTENT_RECORD_COUNT="
        + str(row["steps"][-1]["persistent_record_count"])
        + " FINAL_CLASSIFICATION="
        + row["final_classification"]
    )
print("AGGREGATE_CLASSIFICATION=" + aggregate)
print("REPORT=" + str(report_p))
print("DETAIL=" + str(detail_p))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R6B_STATUS=FAIL"
            echo "REASON=EXACT_MUTATION_QUERY_LINEAGE_AUDIT_FAILED"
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

    local portfolio_after roots_after cache_src_after replay_src_after
    portfolio_after="$(sha256sum "$portfolio" | awk '{print $1}')"
    roots_after="$(sha256sum "$roots" | awk '{print $1}')"
    cache_src_after="$(sha256sum "$cache_src" | awk '{print $1}')"
    replay_src_after="$(sha256sum "$replay_src" | awk '{print $1}')"

    if [ "$portfolio_before" != "$portfolio_after" ] \
       || [ "$roots_before" != "$roots_after" ] \
       || [ "$cache_src_before" != "$cache_src_after" ] \
       || [ "$replay_src_before" != "$replay_src_after" ]; then
        {
            echo "STAGE_120F26E_R6B_STATUS=FAIL"
            echo "REASON=SOURCE_OR_AUTHORITY_CHANGED_DURING_READ_ONLY_AUDIT"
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

    local aggregate
    aggregate="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["aggregate_classification"])' "$report")"

    {
        echo "STAGE_120F26E_R6B_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "AGGREGATE_CLASSIFICATION=$aggregate"
        echo "R5B_TERMINAL_SEQUENCE_CACHE_ASSUMPTION_RETIRED=true"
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
        echo "NEXT=120F26E_R7_REPAIR_TERMINAL_REPLAY_FROM_EXACT_QUERY_LINEAGE"
        echo "REPORT=$report"
        echo "DETAIL=$detail"
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
