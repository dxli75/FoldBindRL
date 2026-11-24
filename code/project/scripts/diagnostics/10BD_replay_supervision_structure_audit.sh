#!/usr/bin/env bash
#
# FoldBindRL_next Stage 10BD
# Replay Supervision Structure Audit
#
# Purpose:
# Deep audit of cumulative MCTS RL replay after Stage 10BC.
#
# Current hypothesis:
# - scaffold diversity is acceptable;
# - root diversity is acceptable;
# - policy supervision extraction may be incomplete or collapsed;
# - value targets are highly negative and concentrated.
#
# This script is READ-ONLY.
# It does not:
# - modify replay files;
# - retrain models;
# - change promotion gates;
# - create checkpoints.
#
# Output:
# /tmp/a_x/foldbindrl_replay_supervision_audit_TIMESTAMP
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_replay_supervision_audit_${STAMP}

mkdir -p "$REPORT"

REPLAY=$(find "$PROJECT/cache/cumulative_mcts_rl_replay_datasets" \
    -name "*.json" 2>/dev/null | sort | tail -n 1)

echo "PROJECT=$PROJECT"
echo "REPLAY=$REPLAY"
echo "REPORT=$REPORT"

if [ ! -s "$REPLAY" ]; then
    echo "STATUS=FAIL"
    echo "REASON=REPLAY_NOT_FOUND"
    true
else

"$PYTHON" - "$REPLAY" "$REPORT" <<'PY'
import json
import sys
from pathlib import Path
from collections import Counter
import math

replay_path = Path(sys.argv[1])
report = Path(sys.argv[2])

obj = json.loads(replay_path.read_text())

records = obj.get("records", []) if isinstance(obj, dict) else obj

summary = {}

summary["record_count"] = len(records)

field_counter = Counter()
policy_keys = Counter()
sequence_lengths = Counter()
terminal_stages = Counter()
failure_stages = Counter()
value_counter = Counter()

policy_entropy = []
missing_policy_count = 0
missing_value_count = 0

for r in records:

    for k in r.keys():
        field_counter[k] += 1

    policy = (
        r.get("policy_target")
        or r.get("policy_distribution")
        or r.get("action_distribution")
    )

    if isinstance(policy, dict) and policy:
        total = sum(policy.values())

        for k in policy.keys():
            policy_keys[str(k)] += 1

        if total > 0:
            entropy = 0
            for v in policy.values():
                p = v / total
                if p > 0:
                    entropy -= p * math.log(p)

            policy_entropy.append(entropy)
    else:
        missing_policy_count += 1

    value = (
        r.get("value_target")
        or r.get("terminal_value")
        or r.get("target_value")
    )

    if isinstance(value, (int, float)):
        value_counter[str(round(value, 4))] += 1
    else:
        missing_value_count += 1

    stage = (
        r.get("terminal_stage")
        or r.get("failure_stage")
        or "UNKNOWN"
    )

    terminal_stages[str(stage)] += 1

    seq = r.get("sequence")
    if isinstance(seq, str):
        sequence_lengths[len(seq)] += 1


summary["available_fields"] = field_counter.most_common(100)

summary["missing_policy_count"] = missing_policy_count
summary["missing_value_count"] = missing_value_count

summary["policy_target_key_count"] = len(policy_keys)
summary["top_policy_keys"] = policy_keys.most_common(50)

summary["terminal_stage_distribution"] = dict(terminal_stages)

summary["sequence_length_distribution"] = dict(sequence_lengths)

summary["value_distribution"] = value_counter.most_common(30)

if policy_entropy:
    summary["policy_entropy"] = {
        "count": len(policy_entropy),
        "mean": sum(policy_entropy)/len(policy_entropy),
        "min": min(policy_entropy),
        "max": max(policy_entropy)
    }
else:
    summary["policy_entropy"] = "NO_POLICY_DISTRIBUTION_FOUND"


(report / "summary.json").write_text(
    json.dumps(summary, indent=2, ensure_ascii=False)
)

print(json.dumps(summary, indent=2, ensure_ascii=False))

PY

echo "STATUS=PASS"
echo "SUMMARY=$REPORT/summary.json"

fi
