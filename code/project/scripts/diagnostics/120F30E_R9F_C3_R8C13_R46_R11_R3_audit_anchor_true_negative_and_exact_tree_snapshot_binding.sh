#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R11_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_anchor_semantics_and_exact_snapshot_binding_${STAMP}"
REPORT="$OUT/r46_r11_r3.json"
DETAILS="$OUT/r46_r11_r3_details.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R9="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R11R2="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R11_R2_anchor_zero_reward_and_commit_api_review_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R9" ] || fail 2 "R46_R9_R3_R2_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R11R2" ] || fail 2 "R46_R11_R2_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R9_R3_R2_STATUS=PASS$' "$LATEST_R9" \
  || fail 2 "R46_R9_R3_R2_NOT_PASS"
grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R11_R2_STATUS=PASS$' "$LATEST_R11R2" \
  || fail 2 "R46_R11_R2_NOT_PASS"
grep -q '^NATIVE_COMMIT_API_READY=true$' "$LATEST_R11R2" \
  || fail 2 "NATIVE_COMMIT_API_NOT_READY"

TERMINAL="$(
  grep '^TERMINAL_EVALUATION_ARTIFACT=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
ANCHOR="$(
  grep '^ANCHOR_REALIZATION_ARTIFACT=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
[ -s "$TERMINAL" ] || fail 2 "TERMINAL_ARTIFACT_NOT_FOUND"
[ -s "$ANCHOR" ] || fail 2 "ANCHOR_ARTIFACT_NOT_FOUND"

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$TERMINAL" "$ANCHOR" >"$REPORT" <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import re
import sys
from collections import defaultdict
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
T = pathlib.Path(sys.argv[2]).resolve()
A = pathlib.Path(sys.argv[3]).resolve()

sys.path.insert(0, str(P / "src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

SHA_RE = re.compile(r"^[0-9a-f]{64}$")

def load_dynamic(path: pathlib.Path):
    raw = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw, dict):
        raise RuntimeError(f"artifact is not object: {path}")
    return load_content_addressed(path, raw["contract"])

def raw_json(path: pathlib.Path):
    obj = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(obj, dict):
        raise RuntimeError(f"json is not object: {path}")
    return obj

def walk(obj: Any, path=()):
    if isinstance(obj, dict):
        yield path, obj
        for k, v in obj.items():
            yield from walk(v, path + (str(k),))
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            yield from walk(v, path + (str(i),))

def scalar_walk(obj: Any, path=()):
    if isinstance(obj, dict):
        for k, v in obj.items():
            yield from scalar_walk(v, path + (str(k),))
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            yield from scalar_walk(v, path + (str(i),))
    else:
        yield path, obj

def locate_cache_sha(sha: str):
    matches = sorted({
        p.resolve()
        for root in (P/"cache", P/"outputs", P/"runs")
        if root.exists()
        for p in root.rglob(f"{sha}.json")
        if p.is_file()
    })
    return matches

T, terminal = load_dynamic(T)
A, anchor = load_dynamic(A)

decisions = terminal.get("decisions")
if not isinstance(decisions, list) or not decisions:
    raise RuntimeError("terminal decisions missing")

# 1) Anchor semantics: true negative only if every expected intent exists,
#    every intent has observed matching explicitly absent, and every intent
#    is realized=False despite deterministic packing replay.
anchor_by_candidate = {
    str(r.get("candidate_id")): r
    for r in anchor.get("results", [])
    if r.get("candidate_id")
}

anchor_semantics = []
for d in decisions:
    if d.get("terminal_status") != "PASS_REWARD_READY":
        continue
    cid = str(d["candidate_id"])
    row = anchor_by_candidate.get(cid)
    if row is None:
        raise RuntimeError(f"anchor row missing for {cid}")

    ar = row.get("anchor_realization")
    if not isinstance(ar, dict):
        raise RuntimeError(f"anchor_realization missing for {cid}")

    alternatives = ar.get("packing_alternative_realizations")
    if not isinstance(alternatives, list) or not alternatives:
        raise RuntimeError(f"packing alternatives missing for {cid}")

    alt_records = []
    total_expected = 0
    total_realized = 0
    all_matching_absent = True
    all_realized_false = True

    for alt in alternatives:
        intents = alt.get("anchor_intents")
        if not isinstance(intents, list) or not intents:
            raise RuntimeError(f"anchor intents missing for {cid}")
        expected = int(alt.get("expected_anchor_intent_count", len(intents)))
        realized = int(alt.get("realized_anchor_intent_count", -1))
        total_expected += expected
        total_realized += realized

        for intent in intents:
            if intent.get("matched_observed_interaction_index") is not None:
                all_matching_absent = False
            if intent.get("realized") is not False:
                all_realized_false = False

        alt_records.append({
            "packing_fingerprint": alt.get("packing_fingerprint"),
            "expected_anchor_intent_count": expected,
            "realized_anchor_intent_count": realized,
            "anchor_position_realization_fraction":
                alt.get("anchor_position_realization_fraction"),
            "weighted_anchor_realization":
                alt.get("weighted_anchor_realization"),
        })

    deterministic_replay = (
        row.get("terminal_packing_evidence_mode")
        == "ON_DEMAND_DETERMINISTIC_REPLAY"
    )
    weighted_zero = float(row.get("weighted_anchor_realization", -1)) == 0.0
    true_negative = (
        deterministic_replay
        and total_expected > 0
        and total_realized == 0
        and all_matching_absent
        and all_realized_false
        and weighted_zero
    )

    anchor_semantics.append({
        "candidate_id": cid,
        "terminal_reward": d.get("terminal_reward"),
        "backup_value": d.get("backup_value"),
        "terminal_packing_evidence_mode":
            row.get("terminal_packing_evidence_mode"),
        "terminal_packing_replay_fingerprint":
            row.get("terminal_packing_replay_fingerprint"),
        "compatible_packing_count":
            ar.get("compatible_packing_count"),
        "total_expected_anchor_intents_across_alternatives":
            total_expected,
        "total_realized_anchor_intents_across_alternatives":
            total_realized,
        "all_matched_observed_interaction_indices_absent":
            all_matching_absent,
        "all_anchor_intents_realized_false":
            all_realized_false,
        "weighted_anchor_realization":
            row.get("weighted_anchor_realization"),
        "true_negative_anchor_signal": true_negative,
        "alternatives": alt_records,
    })

anchor_true_negative_ready = (
    len(anchor_semantics) > 0
    and all(r["true_negative_anchor_signal"] for r in anchor_semantics)
)

# 2) Choose exactly one smoke candidate: highest reward PASS_REWARD_READY.
pass_decisions = [
    d for d in decisions
    if d.get("terminal_status") == "PASS_REWARD_READY"
]
if not pass_decisions:
    raise RuntimeError("no PASS_REWARD_READY decision")

selected = max(
    pass_decisions,
    key=lambda d: (float(d["terminal_reward"]), str(d["candidate_id"])),
)

selected_cid = str(selected["candidate_id"])
selected_root = str(selected["root_id"])
selected_terminal_node = str(selected["search_path_node_ids"][-1])
selected_path_fp = str(selected["path_fingerprint"])

# 3) Resolve source portfolio and candidate.
portfolio_sha = str(terminal.get("source_portfolio_sha256", ""))
portfolio_matches = locate_cache_sha(portfolio_sha)
if len(portfolio_matches) != 1:
    raise RuntimeError(
        f"portfolio SHA resolution count={len(portfolio_matches)}"
    )
portfolio_path, portfolio = load_dynamic(portfolio_matches[0])

candidate_records = []
for path, obj in walk(portfolio):
    if str(obj.get("candidate_id", "")) != selected_cid:
        continue
    if obj.get("root_id") != selected_root:
        continue
    if obj.get("path_fingerprint") != selected_path_fp:
        continue
    if obj.get("search_path_node_ids") != selected.get("search_path_node_ids"):
        continue
    candidate_records.append({
        "json_path": ".".join(path),
        "record": obj,
    })

if not candidate_records:
    raise RuntimeError("selected portfolio candidate not found")

# Records may be duplicated under summary/detail sections; require semantic
# identity rather than object count.
candidate = candidate_records[0]["record"]
identity_keys = (
    "candidate_id", "root_id", "task_id", "context_id", "sequence",
    "path_fingerprint", "search_path_node_ids",
)
for rec in candidate_records[1:]:
    if any(rec["record"].get(k) != candidate.get(k) for k in identity_keys):
        raise RuntimeError("portfolio candidate semantic ambiguity")

# 4) Gather EXPLICIT snapshot references from the selected candidate itself,
#    then from provenance artifacts that explicitly contain this candidate/root.
explicit_snapshot_refs = []

def collect_snapshot_scalars(obj: Any, source_label: str, source_path: str):
    for path, value in scalar_walk(obj):
        if not isinstance(value, str) or not SHA_RE.match(value):
            continue
        key_path = ".".join(path).lower()
        if "snapshot" in key_path and ("tree" in key_path or "mcts" in key_path):
            explicit_snapshot_refs.append({
                "source_label": source_label,
                "source_path": source_path,
                "json_path": ".".join(path),
                "sha256": value,
            })

collect_snapshot_scalars(
    candidate,
    "portfolio_candidate",
    str(portfolio_path),
)

# Search only known provenance-bearing artifact families, and only artifacts
# containing exact candidate/root/terminal-node identity.
families = [
    P/"cache/interleaved_mcts_wave_runs",
    P/"cache/production_mcts_search_runs",
    P/"cache/mcts_terminal_candidate_portfolios",
    P/"cache/mcts_portfolio_monomer_gates",
]
provenance_artifacts = []

for root in families:
    if not root.is_dir():
        continue
    for path in root.glob("*.json"):
        try:
            obj = raw_json(path)
            text = json.dumps(obj, sort_keys=True)
        except Exception:
            continue
        if selected_cid not in text:
            continue
        if selected_root not in text:
            continue
        if selected_terminal_node not in text:
            continue
        provenance_artifacts.append({
            "path": str(path.resolve()),
            "contract": obj.get("contract"),
            "sha256": path.stem,
        })
        collect_snapshot_scalars(
            obj,
            "provenance_artifact",
            str(path.resolve()),
        )

# 5) Validate explicitly referenced snapshots against exact root/path/node.
snapshot_records = []
for ref in explicit_snapshot_refs:
    matches = locate_cache_sha(ref["sha256"])
    if len(matches) != 1:
        snapshot_records.append({
            **ref,
            "resolved": False,
            "resolution_count": len(matches),
            "candidate_match": False,
        })
        continue

    path = matches[0]
    raw = raw_json(path)
    if raw.get("contract") != "packing-puct-tree-snapshot-v1":
        snapshot_records.append({
            **ref,
            "resolved": True,
            "path": str(path),
            "contract": raw.get("contract"),
            "candidate_match": False,
        })
        continue

    text = json.dumps(raw, sort_keys=True)
    snapshot_records.append({
        **ref,
        "resolved": True,
        "path": str(path),
        "contract": raw.get("contract"),
        "search_workplan_sha256": raw.get("search_workplan_sha256"),
        "checkpoint_sha256": raw.get("checkpoint_sha256"),
        "root_present": selected_root in text,
        "terminal_node_present": selected_terminal_node in text,
        "path_fingerprint_present": selected_path_fp in text,
        "candidate_match": (
            selected_root in text
            and selected_terminal_node in text
        ),
    })

valid_explicit_snapshots = {
    r["sha256"]: r
    for r in snapshot_records
    if r.get("resolved")
    and r.get("contract") == "packing-puct-tree-snapshot-v1"
    and r.get("candidate_match")
}

# If no explicit snapshot SHA is present in provenance artifacts, do not guess
# among multiple same-root snapshots. The next audit must bind via exact wave
# commit/source fields instead.
exact_snapshot_binding_ready = len(valid_explicit_snapshots) == 1
selected_snapshot = (
    next(iter(valid_explicit_snapshots.values()))
    if exact_snapshot_binding_ready else None
)

result = {
    "contract":
        "r46-r11-r3-anchor-semantics-and-exact-snapshot-binding-v1",
    "audit_mode": "READ_ONLY",
    "anchor_true_negative_ready": anchor_true_negative_ready,
    "anchor_semantics": anchor_semantics,
    "reward_policy_change_required": False,
    "reward_policy_change_recommended": False,
    "selected_smoke_candidate": {
        "candidate_id": selected_cid,
        "root_id": selected_root,
        "task_id": selected.get("task_id"),
        "terminal_node_id": selected_terminal_node,
        "path_fingerprint": selected_path_fp,
        "terminal_status": selected.get("terminal_status"),
        "terminal_reward": selected.get("terminal_reward"),
        "backup_value": selected.get("backup_value"),
        "decision_fingerprint": selected.get("decision_fingerprint"),
        "search_path_node_ids": selected.get("search_path_node_ids"),
    },
    "source_portfolio": str(portfolio_path),
    "source_portfolio_sha256": portfolio_path.stem,
    "portfolio_candidate_record_count": len(candidate_records),
    "provenance_artifacts": provenance_artifacts,
    "explicit_snapshot_references": explicit_snapshot_refs,
    "snapshot_records": snapshot_records,
    "valid_explicit_snapshot_count": len(valid_explicit_snapshots),
    "exact_snapshot_binding_ready": exact_snapshot_binding_ready,
    "selected_tree_snapshot": selected_snapshot,
    "native_commit_api_ready": True,
    "safe_to_execute_native_backup_now":
        anchor_true_negative_ready and exact_snapshot_binding_ready,
    "source_modified": False,
    "cache_modified": False,
    "tree_modified": False,
    "ledger_modified": False,
    "native_backup_executed": False,
    "mcts_continuation_started": False,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json, sys
d=json.load(open(sys.argv[1]))

print("ANCHOR_TRUE_NEGATIVE_READY="+
      str(bool(d["anchor_true_negative_ready"])).lower())
print("REWARD_POLICY_CHANGE_REQUIRED="+
      str(bool(d["reward_policy_change_required"])).lower())
print("REWARD_POLICY_CHANGE_RECOMMENDED="+
      str(bool(d["reward_policy_change_recommended"])).lower())
print("VALID_EXPLICIT_SNAPSHOT_COUNT="+
      str(d["valid_explicit_snapshot_count"]))
print("EXACT_SNAPSHOT_BINDING_READY="+
      str(bool(d["exact_snapshot_binding_ready"])).lower())
print("SAFE_TO_EXECUTE_NATIVE_BACKUP_NOW="+
      str(bool(d["safe_to_execute_native_backup_now"])).lower())

s=d["selected_smoke_candidate"]
print(
    "SELECTED_SMOKE_CANDIDATE "
    f"candidate_id={s['candidate_id']} "
    f"root_id={s['root_id']} "
    f"task_id={s['task_id']} "
    f"terminal_node_id={s['terminal_node_id']} "
    f"terminal_status={s['terminal_status']} "
    f"terminal_reward={s['terminal_reward']} "
    f"backup_value={s['backup_value']} "
    f"decision_fingerprint={s['decision_fingerprint']}"
)

for r in d["anchor_semantics"]:
    print(
        "ANCHOR_SEMANTICS "
        f"candidate_id={r['candidate_id']} "
        f"mode={r['terminal_packing_evidence_mode']} "
        f"compatible_packing_count={r['compatible_packing_count']} "
        f"expected_total={r['total_expected_anchor_intents_across_alternatives']} "
        f"realized_total={r['total_realized_anchor_intents_across_alternatives']} "
        f"all_matches_absent={str(bool(r['all_matched_observed_interaction_indices_absent'])).lower()} "
        f"all_realized_false={str(bool(r['all_anchor_intents_realized_false'])).lower()} "
        f"weighted_anchor={r['weighted_anchor_realization']} "
        f"true_negative={str(bool(r['true_negative_anchor_signal'])).lower()}"
    )

for r in d["explicit_snapshot_references"]:
    print(
        "EXPLICIT_SNAPSHOT_REF "
        f"source_label={r['source_label']} "
        f"source_path={r['source_path']} "
        f"json_path={r['json_path']} "
        f"sha256={r['sha256']}"
    )

for r in d["snapshot_records"]:
    print(
        "SNAPSHOT_RECORD "
        f"sha256={r['sha256']} "
        f"resolved={str(bool(r.get('resolved'))).lower()} "
        f"contract={r.get('contract')} "
        f"candidate_match={str(bool(r.get('candidate_match'))).lower()} "
        f"root_present={str(bool(r.get('root_present'))).lower()} "
        f"terminal_node_present={str(bool(r.get('terminal_node_present'))).lower()} "
        f"path_fingerprint_present={str(bool(r.get('path_fingerprint_present'))).lower()} "
        f"path={r.get('path')}"
    )

st=d.get("selected_tree_snapshot")
if st:
    print(
        "SELECTED_TREE_SNAPSHOT "
        f"sha256={st['sha256']} "
        f"path={st.get('path')} "
        f"search_workplan_sha256={st.get('search_workplan_sha256')} "
        f"checkpoint_sha256={st.get('checkpoint_sha256')}"
    )
PY

ANCHOR_READY="$(
  grep '^ANCHOR_TRUE_NEGATIVE_READY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
SNAP_READY="$(
  grep '^EXACT_SNAPSHOT_BINDING_READY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
SAFE="$(
  grep '^SAFE_TO_EXECUTE_NATIVE_BACKUP_NOW=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R11_R3_ANCHOR_TRUE_NEGATIVE_SEMANTICS_AND_EXACT_TREE_SNAPSHOT_BINDING_AUDITED_READ_ONLY"
  echo "AUDIT_MODE=READ_ONLY"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "TREE_MODIFIED=false"
  echo "LEDGER_MODIFIED=false"
  echo "NATIVE_BACKUP_EXECUTED=false"
  echo "MCTS_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(ANCHOR_TRUE_NEGATIVE_READY|REWARD_POLICY_CHANGE_REQUIRED|REWARD_POLICY_CHANGE_RECOMMENDED|VALID_EXPLICIT_SNAPSHOT_COUNT|EXACT_SNAPSHOT_BINDING_READY|SAFE_TO_EXECUTE_NATIVE_BACKUP_NOW|SELECTED_SMOKE_CANDIDATE|ANCHOR_SEMANTICS|EXPLICIT_SNAPSHOT_REF|SNAPSHOT_RECORD|SELECTED_TREE_SNAPSHOT)' \
    "$DETAILS" || true

  if [ "$ANCHOR_READY" = "true" ]; then
    echo "REWARD_MAPPING_SEMANTICALLY_ACCEPTED=true"
  else
    echo "REWARD_MAPPING_SEMANTICALLY_ACCEPTED=false"
  fi

  if [ "$SAFE" = "true" ] && [ "$SNAP_READY" = "true" ]; then
    echo "R46_R12_SINGLE_NATIVE_BACKUP_COMMIT_SMOKE_INPUT_READY=true"
    echo "NEXT=R46_R12_EXECUTE_ONE_PASS_REWARD_READY_TERMINAL_EVENT_EXACTLY_ONCE_NATIVE_BACKUP_WITH_BEFORE_AFTER_TREE_AND_LEDGER_AUDIT"
  else
    echo "R46_R12_SINGLE_NATIVE_BACKUP_COMMIT_SMOKE_INPUT_READY=false"
    echo "NEXT=R46_R11_R4_RESOLVE_EXACT_WAVE_TO_TREE_SNAPSHOT_PROVENANCE_WITHOUT_GUESSING"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R11_R3_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
