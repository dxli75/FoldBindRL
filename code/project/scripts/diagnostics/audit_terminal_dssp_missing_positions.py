#!/usr/bin/env python3
"""Audit where the one missing DSSP annotation occurs in terminal ESMFold records."""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.workers.esmfold_batch import ESMFoldRecordStore


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--esmfold-run-artifact", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        _, run = load_content_addressed(
            args.esmfold_run_artifact, "terminal-workplan-esmfold-batch-run-v1",
        )
        store = ESMFoldRecordStore(args.project_root)
        position_counts, label_counts, category_counts = Counter(), Counter(), Counter()
        records = []
        for key in run["request_cache_keys"]:
            record = store.load(str(key))
            if record is None:
                raise ValueError(f"missing ESMFold record: {key}")
            length = int(record["sequence_length"])
            positions = tuple(int(value) for value in record.get("dssp_missing_annotation_positions", []))
            labels = tuple(str(value) for value in record.get("dssp_missing_annotation_residue_labels", []))
            for position in positions:
                category = "N_TERMINUS" if position == 1 else (
                    "C_TERMINUS" if position == length else "INTERNAL"
                )
                position_counts[str(position)] += 1
                category_counts[category] += 1
            label_counts.update(labels)
            records.append({
                "request_cache_key": key,
                "sequence_length": length,
                "missing_positions": list(positions),
                "missing_residue_labels": list(labels),
            })
        print(json.dumps({
            "status": "PASS",
            "record_count": len(records),
            "missing_annotation_count_total": sum(position_counts.values()),
            "missing_category_counts": dict(sorted(category_counts.items())),
            "missing_position_counts": dict(sorted(position_counts.items(), key=lambda x: int(x[0]))),
            "missing_residue_label_counts": dict(sorted(label_counts.items())),
            "all_records_missing_exactly_one": all(len(value["missing_positions"]) == 1 for value in records),
            "all_missing_at_n_terminus": category_counts["N_TERMINUS"] == len(records),
            "all_missing_at_c_terminus": category_counts["C_TERMINUS"] == len(records),
            "internal_missing_count": category_counts["INTERNAL"],
        }, sort_keys=True))
        return 0
    except (KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
