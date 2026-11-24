#!/usr/bin/env bash
#
# FoldBindRL_next Stage 10BC
# Cumulative Replay Policy-Diversity Audit
#
# Read-only audit.
# Does not modify replay, checkpoints, thresholds or training rules.
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_replay_diversity_audit_${STAMP}

mkdir -p "$REPORT"

REPLAY=$(find "$PROJECT/cache/cumulative_mcts_rl_replay_datasets" -name "*.json" 2>/dev/null | sort | tail -n 1)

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

replay = Path(sys.argv[1])
report = Path(sys.argv[2])

obj = json.loads(replay.read_text())

records = obj.get("records", []) if isinstance(obj, dict) else obj

out = {
    "record_count": len(records),
    "scaffold_count": 0,
    "root_count": 0,
    "generation_count": 0,
}

scaffolds = Counter()
roots = Counter()
generations = Counter()
actions = Counter()
entropies = []
values = []

for r in records:
    scaffolds[str(
        r.get("scaffold_id")
        or r.get("scaffold")
        or "UNKNOWN"
    )] += 1

    roots[str(
        r.get("root_id")
        or r.get("root_context_id")
        or "UNKNOWN"
    )] += 1

    generations[str(
        r.get("generation")
        or r.get("cycle_id")
        or "UNKNOWN"
    )] += 1

    policy = r.get("policy_target") or r.get("action_distribution") or {}

    if isinstance(policy, dict) and policy:
        total = sum(policy.values())
        if total > 0:
            entropy = 0.0
            for v in policy.values():
                p = v / total
                if p > 0:
                    entropy -= p * math.log(p)
            entropies.append(entropy)

        for k, _ in sorted(policy.items(), key=lambda x:x[1], reverse=True)[:10]:
            actions[str(k)] += 1

    value = (
        r.get("value_target")
        or r.get("terminal_value")
    )

    if isinstance(value, (int, float)):
        values.append(value)

out["scaffold_count"] = len(scaffolds)
out["root_count"] = len(roots)
out["generation_count"] = len(generations)
out["top_scaffolds"] = scaffolds.most_common(20)
out["top_roots"] = roots.most_common(20)
out["top_actions"] = actions.most_common(30)

if entropies:
    out["policy_entropy"] = {
        "mean": sum(entropies)/len(entropies),
        "min": min(entropies),
        "max": max(entropies),
    }

if values:
    out["value_distribution"] = {
        "min": min(values),
        "max": max(values),
        "mean": sum(values)/len(values),
    }

(report / "summary.json").write_text(
    json.dumps(out, indent=2, ensure_ascii=False)
)

print(json.dumps(out, indent=2, ensure_ascii=False))
PY

echo "AUDIT_STATUS=PASS"
echo "SUMMARY=$REPORT/summary.json"

fi
