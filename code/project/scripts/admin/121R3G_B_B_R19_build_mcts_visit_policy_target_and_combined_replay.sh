#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
R18_RESULT="${R18_RESULT:-$OUT_ROOT/121R3G_B_B_R18_real_committed_event_replay.json}"
RESULT="$OUT_ROOT/121R3G_B_B_R19_mcts_visit_policy_target_and_combined_replay.json"
STDERR="$OUT_ROOT/121R3G_B_B_R19.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R19_build_mcts_visit_policy_target_and_combined_replay.log"

mkdir -p "$OUT_ROOT" "$PROJECT/cache/generation4_multi_wave_policy_value_replays"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$PROJECT" "$R18_RESULT" "$RESULT" <<'PY' 2>"$STDERR" | tee -a "$LOG"
import hashlib, json, os, sys
from pathlib import Path

project, r18_path, result_path = map(Path, sys.argv[1:])

def canon(x):
    return json.dumps(x, sort_keys=True, separators=(",", ":"), ensure_ascii=False)

def digest(x):
    return hashlib.sha256(canon(x).encode()).hexdigest()

def load(path):
    with Path(path).open("r", encoding="utf-8") as fh:
        return json.load(fh)

def content_address_ok(path, doc):
    name = Path(path).stem
    return len(name) != 64 or name == digest(doc)

def node_id(node):
    for key in ("node_id", "id"):
        if node.get(key) is not None:
            return str(node[key])
    return None

def parent_id(node):
    for key in ("parent_node_id", "parent_id"):
        if node.get(key) is not None:
            return str(node[key])
    return None

def action_from(node, fallback=None):
    for key in ("action_from_parent", "action", "action_key", "mutation"):
        if node.get(key) is not None:
            return node[key]
    return fallback

def visits_of(node):
    for key in ("visits", "visit_count", "N"):
        value = node.get(key)
        if isinstance(value, int) and not isinstance(value, bool) and value >= 0:
            return value
    return None

def extract_children(parent, nodes, by_id):
    found = []
    raw = parent.get("children")
    if isinstance(raw, dict):
        for key, value in raw.items():
            if isinstance(value, dict):
                child = value
                cid = node_id(child)
                if cid in by_id:
                    child = by_id[cid]
                found.append((child, key))
            else:
                child = by_id.get(str(value))
                if child is not None:
                    found.append((child, key))
    elif isinstance(raw, list):
        for value in raw:
            if isinstance(value, dict):
                child = value
                cid = node_id(child)
                if cid in by_id:
                    child = by_id[cid]
                found.append((child, None))
            else:
                child = by_id.get(str(value))
                if child is not None:
                    found.append((child, None))
    if not found:
        pid = node_id(parent)
        found = [(n, None) for n in nodes if parent_id(n) == pid]
    unique = {}
    for child, fallback in found:
        cid = node_id(child)
        if cid is not None:
            unique[cid] = (child, fallback)
    return list(unique.values())

r18 = load(r18_path)
if r18.get("status") != "PASS" or not r18.get("value_training_eligible"):
    raise RuntimeError("R18 value-training authority is not PASS")
replay_path = Path(r18["replay"])
replay = load(replay_path)
expected_replay_sha = str(r18.get("replay_sha256") or "")
if len(expected_replay_sha) != 64 or replay_path.stem != expected_replay_sha:
    raise RuntimeError("R18 result-to-replay authoritative identity differs")
records = replay.get("records") or replay.get("replay_records")
if not isinstance(records, list) or not records:
    raise RuntimeError("R18 replay records are unavailable")

combined, audits = [], []
for record in records:
    audit = {"candidate_id": record.get("candidate_id"), "policy_target_available": False}
    snapshot_path = record.get("committed_snapshot_path") or record.get("snapshot_path")
    path_ids = record.get("search_path_node_ids")
    if not snapshot_path or not isinstance(path_ids, list) or len(path_ids) < 2:
        audit["reason"] = "SNAPSHOT_OR_SEARCH_PATH_UNAVAILABLE"
        audits.append(audit); continue
    snapshot = load(snapshot_path)
    expected_snapshot_sha = str(
        record.get("committed_snapshot_fingerprint")
        or record.get("committed_snapshot_sha256")
        or record.get("snapshot_fingerprint")
        or record.get("snapshot_sha256")
        or ""
    )
    if len(expected_snapshot_sha) != 64 or Path(snapshot_path).stem != expected_snapshot_sha:
        audit["reason"] = "COMMITTED_SNAPSHOT_AUTHORITY_CHAIN_DIFFERS"
        audits.append(audit); continue
    nodes = snapshot.get("nodes")
    if not isinstance(nodes, list):
        audit["reason"] = "SNAPSHOT_NODE_INVENTORY_UNAVAILABLE"
        audits.append(audit); continue
    by_id = {node_id(n): n for n in nodes if isinstance(n, dict) and node_id(n) is not None}
    pid, tid = str(path_ids[-2]), str(path_ids[-1])
    parent, terminal = by_id.get(pid), by_id.get(tid)
    if parent is None or terminal is None:
        audit["reason"] = "TERMINAL_PARENT_PATH_NOT_RESOLVABLE"
        audits.append(audit); continue
    children = extract_children(parent, nodes, by_id)
    entries = []
    bad = False
    for child, fallback in children:
        action, visits = action_from(child, fallback), visits_of(child)
        if action is None or visits is None:
            bad = True; break
        entries.append({"action": action, "child_node_id": node_id(child), "visit_count": visits})
    total = sum(x["visit_count"] for x in entries)
    if bad or not entries or total <= 0:
        audit["reason"] = "COMPLETE_CHILD_ACTION_VISIT_INVENTORY_UNAVAILABLE"
        audit["discovered_child_count"] = len(entries)
        audits.append(audit); continue
    for entry in entries:
        entry["probability"] = entry["visit_count"] / total
    target = {
        "contract": "mcts-visit-policy-target-v1",
        "parent_node_id": pid,
        "terminal_node_id": tid,
        "normalization": "VISIT_COUNT_SUM_TEMPERATURE_1",
        "total_child_visit_count": total,
        "actions": entries,
    }
    target["policy_target_sha256"] = digest(target)
    new_record = dict(record)
    new_record.update({
        "policy_target": target,
        "policy_target_available": True,
        "policy_supervision": "MCTS_CHILD_VISIT_DISTRIBUTION",
        "value_training_eligible": True,
        "policy_training_eligible": True,
        "combined_policy_value_training_eligible": True,
    })
    new_record["record_sha256"] = digest({k: v for k, v in new_record.items() if k != "record_sha256"})
    combined.append(new_record)
    audit.update({"policy_target_available": True, "parent_node_id": pid,
                  "child_action_count": len(entries), "total_child_visit_count": total,
                  "policy_target_sha256": target["policy_target_sha256"]})
    audits.append(audit)

all_ready = len(combined) == len(records)
artifact = None
if all_ready:
    doc = {
        "contract": "generation4-multi-wave-combined-policy-value-replay-v1",
        "source_value_replay_sha256": replay_path.stem,
        "record_count": len(combined),
        "records": combined,
        "policy_target_source": "COMMITTED_MCTS_SNAPSHOT_CHILD_VISITS",
        "status": "PASS",
    }
    sha = digest(doc)
    artifact = project / "cache/generation4_multi_wave_policy_value_replays" / f"{sha}.json"
    artifact.write_text(canon(doc) + "\n", encoding="utf-8")

out = {
    "contract": "stage121r3g-b-b-r19-mcts-visit-policy-target-and-combined-replay-v1",
    "status": "PASS",
    "value_training_eligible": True,
    "policy_training_eligible": all_ready,
    "combined_policy_value_training_eligible": all_ready,
    "production_rl_training_eligible": all_ready,
    "source_record_count": len(records),
    "policy_target_ready_count": len(combined),
    "policy_target_audits": audits,
    "combined_replay": str(artifact) if artifact else None,
    "combined_replay_sha256": artifact.stem if artifact else None,
    "model_prior_used_as_policy_target": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": ("121R3G_B_B_R20_RUN_COMBINED_POLICY_VALUE_TRAINING_CANARY" if all_ready else
                   "121R3G_B_B_R19_R1_PERSIST_COMPLETE_CHILD_ACTION_VISIT_INVENTORY"),
}
Path(result_path).write_text(canon(out) + "\n", encoding="utf-8")
print(canon(out))
PY
RC=${PIPESTATUS[0]}
set -e

if [[ "$RC" -ne 0 ]]; then
  cat >"$OUT_ROOT/121R3G_B_B_R19_SUMMARY.txt" <<EOF
STAGE_121R3G_B_B_R19_STATUS=FAIL
RC=1519
REASON=MCTS_VISIT_POLICY_TARGET_BUILD_FAILED
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
  cat "$OUT_ROOT/121R3G_B_B_R19_SUMMARY.txt"
  exit 151
fi

"$PYTHON" - "$RESULT" >"$OUT_ROOT/121R3G_B_B_R19_SUMMARY.txt" <<'PY'
import json, sys
d=json.load(open(sys.argv[1]))
print("STAGE_121R3G_B_B_R19_STATUS=PASS")
print("VALUE_TRAINING_ELIGIBLE=true")
print(f"POLICY_TRAINING_ELIGIBLE={str(d['policy_training_eligible']).lower()}")
print(f"COMBINED_POLICY_VALUE_TRAINING_ELIGIBLE={str(d['combined_policy_value_training_eligible']).lower()}")
print(f"PRODUCTION_RL_TRAINING_ELIGIBLE={str(d['production_rl_training_eligible']).lower()}")
print(f"POLICY_TARGET_READY_COUNT={d['policy_target_ready_count']}")
print(f"SOURCE_RECORD_COUNT={d['source_record_count']}")
print("MODEL_PRIOR_USED_AS_POLICY_TARGET=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print(f"COMBINED_REPLAY={d['combined_replay'] or ''}")
print(f"NEXT_STAGE={d['next_stage']}")
PY
cat "$OUT_ROOT/121R3G_B_B_R19_SUMMARY.txt"
