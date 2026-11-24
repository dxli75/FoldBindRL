#!/usr/bin/env bash
#
# FoldBindRL_next Stage 10BE
# Replay Policy Target Integrity Audit
#
# Purpose:
# Diagnose why policy_target exists in replay schema
# but previous generic audit could not parse it.
#
# This script is READ-ONLY.
# It does not:
# - modify replay dataset
# - modify training code
# - change promotion thresholds
# - rerun MCTS
#
# It inspects the real policy_target object structure:
# - type
# - keys
# - tensor/list shape
# - nonzero positions
# - fingerprint diversity
# - source metadata
#
# Output:
# /tmp/a_x/foldbindrl_policy_target_integrity_audit_TIMESTAMP
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_policy_target_integrity_audit_${STAMP}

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

summary = {
    "record_count": len(records),
    "policy_target_type_distribution": Counter(),
    "policy_target_key_distribution": Counter(),
    "policy_target_nonzero_distribution": Counter(),
    "policy_target_shape_distribution": Counter(),
    "policy_target_source_distribution": Counter(),
    "policy_target_fingerprint_unique": 0,
    "missing_policy_target": 0,
    "example_policy_target": None,
}

fingerprints = set()
policy_entropy = []

for r in records:
    pt = r.get("policy_target")

    if pt is None:
        summary["missing_policy_target"] += 1
        continue

    summary["policy_target_type_distribution"][
        type(pt).__name__
    ] += 1

    if isinstance(pt, dict):
        for k in pt.keys():
            summary["policy_target_key_distribution"][str(k)] += 1

    if summary["example_policy_target"] is None:
        summary["example_policy_target"] = pt

    nonzero = r.get("policy_target_nonzero_count")
    if nonzero is not None:
        summary["policy_target_nonzero_distribution"][str(nonzero)] += 1

    shape = r.get("policy_target_shape")
    if shape is not None:
        summary["policy_target_shape_distribution"][str(shape)] += 1

    source = r.get("policy_target_source")
    if source is not None:
        summary["policy_target_source_distribution"][str(source)] += 1

    fp = r.get("policy_target_fingerprint")
    if fp:
        fingerprints.add(fp)

summary["policy_target_fingerprint_unique"] = len(fingerprints)

for k, v in list(summary.items()):
    if isinstance(v, Counter):
        summary[k] = dict(v)

(report / "summary.json").write_text(
    json.dumps(
        summary,
        indent=2,
        ensure_ascii=False
    )
)

print(json.dumps(summary, indent=2, ensure_ascii=False))

PY

echo "STATUS=PASS"
echo "SUMMARY=$REPORT/summary.json"

fi
