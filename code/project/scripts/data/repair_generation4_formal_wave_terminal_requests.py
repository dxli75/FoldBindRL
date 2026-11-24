#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

from foldbindrl.mcts.generation4_terminal_request_inventory import build_complete_terminal_request_inventory


def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    parser.add_argument("--search", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--expected-tree-count", type=int, default=32)
    parser.add_argument("--expected-request-count", type=int, default=47)
    parser.add_argument("--expected-physical-evaluation-count", type=int, default=38)
    args = parser.parse_args()
    search = load(args.search.resolve())
    if search.get("status") != "PASS" or search.get("formal_production_wave") is not True:
        raise RuntimeError("formal Generation4 search authority differs")
    snapshots = search.get("tree_snapshots")
    if not isinstance(snapshots, list) or len(snapshots) != args.expected_tree_count:
        raise RuntimeError("formal search snapshot inventory differs")
    inventory = build_complete_terminal_request_inventory(tree_snapshots=snapshots)
    if inventory["terminal_request_count"] != args.expected_request_count:
        raise RuntimeError(
            f"complete terminal request count differs: {inventory['terminal_request_count']}"
        )
    if inventory["physical_evaluation_count"] != args.expected_physical_evaluation_count:
        raise RuntimeError(
            "complete physical evaluation count differs: "
            f"{inventory['physical_evaluation_count']}"
        )
    original = list(search.get("terminal_requests", []))
    original_ids = {str(row["request_id"]) for row in original}
    complete = list(inventory["terminal_requests"])
    if not original_ids.issubset({str(row["request_id"]) for row in complete}):
        raise RuntimeError("original terminal requests are not a subset of reconstructed inventory")
    core = {
        **{key: value for key, value in search.items() if key not in {"artifact_sha256", "cache_path"}},
        "terminal_requests": complete,
        "terminal_request_count": len(complete),
        "fresh_terminal_request_count": len(complete),
        "terminal_candidate_ledger": {
            "contract": "interleaved-terminal-candidate-ledger-v1",
            "run_id": str(search["run_id"]),
            "issued_request_ids": sorted(str(row["request_id"]) for row in complete),
            "issued_node_ids": sorted(str(row["node_id"]) for row in complete),
            "issued_context_sequence_keys": sorted(str(row["context_sequence_key"]) for row in complete),
            "issued_candidate_count": len(complete),
        },
        "terminal_request_limits_applied": False,
        "terminal_request_inventory_fingerprint": inventory["inventory_fingerprint"],
        "source_formal_search_artifact_sha256": str(search.get("artifact_sha256", args.search.stem)),
        "next_stage": "GENERATION4_WAVE_TERMINAL_TRANSACTION",
    }
    ledger_core = {key: value for key, value in core["terminal_candidate_ledger"].items() if key != "ledger_fingerprint"}
    core["terminal_candidate_ledger"]["ledger_fingerprint"] = hashlib.sha256(canonical(ledger_core)).hexdigest()
    payload = canonical(core)
    artifact_sha = hashlib.sha256(payload).hexdigest()
    cache = args.project.resolve() / "cache/generation4_formal_wave_search_runs" / f"{artifact_sha}.json"
    cache.parent.mkdir(parents=True, exist_ok=True)
    if cache.exists() and cache.read_bytes() != payload:
        raise RuntimeError("content-addressed repaired search collision")
    cache.write_bytes(payload)
    result = {
        "contract": "stage121r3g-b-b-r26-r1-wave0-path-and-physical-inventory-v1",
        "status": "PASS",
        "source_terminal_request_count": len(original),
        "complete_terminal_request_count": len(complete),
        "physical_evaluation_count": int(inventory["physical_evaluation_count"]),
        "duplicate_path_reuse_count": int(inventory["duplicate_path_reuse_count"]),
        "added_terminal_request_count": len(complete) - len(original),
        "search_reexecuted": False,
        "source_search_mutated": False,
        "repaired_search": str(cache),
        "repaired_search_sha256": artifact_sha,
        "next_stage": "R27_RUN_WAVE0_TERMINAL_TRANSACTION",
    }
    args.output.write_text(json.dumps(result, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
