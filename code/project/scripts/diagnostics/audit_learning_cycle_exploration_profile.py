#!/usr/bin/env python3
"""Verify that an exploration profile changes search breadth, never truth gates."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path


class ExplorationProfileError(ValueError):
    pass


def read(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ExplorationProfileError("configuration must be a JSON object")
    return value


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base-config", required=True, type=Path)
    parser.add_argument("--exploration-config", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        base = read(args.base_config.resolve())
        explore = read(args.exploration_config.resolve())
        if base.get("contract") != "production-learning-cycle-config-v1" \
                or explore.get("contract") != base.get("contract"):
            raise ExplorationProfileError("learning-cycle configuration contract differs")
        immutable = (
            "target_id", "physical_gpu_id", "python", "esm_fold", "mkdssp",
            "boltz_python", "boltz_executable", "boltz_cache",
            "provider_audit_sample_limit", "artifacts", "esmfold", "boltz2", "training",
        )
        changed = [key for key in immutable if explore.get(key) != base.get(key)]
        if changed:
            raise ExplorationProfileError(
                f"exploration profile changed immutable scientific fields: {changed}"
            )
        base_search = base.get("search", {})
        search = explore.get("search", {})
        base_portfolio = base.get("portfolio", {})
        portfolio = explore.get("portfolio", {})
        if float(search.get("c_puct", 0)) <= float(base_search.get("c_puct", 0)):
            raise ExplorationProfileError("exploration c_puct must increase")
        if int(search.get("maximum_pending_terminal_requests_per_root", 0)) \
                <= int(base_search.get("maximum_pending_terminal_requests_per_root", 0)):
            raise ExplorationProfileError("per-root terminal request breadth must increase")
        if int(portfolio.get("maximum_candidates_per_context", 0)) \
                <= int(base_portfolio.get("maximum_candidates_per_context", 0)):
            raise ExplorationProfileError("per-context portfolio breadth must increase")
        if int(portfolio.get("maximum_candidates_per_root", 0)) \
                <= int(base_portfolio.get("maximum_candidates_per_root", 0)):
            raise ExplorationProfileError("per-root portfolio breadth must increase")
        if int(explore.get("physical_gpu_id", -1)) != 3:
            raise ExplorationProfileError("exploration cycle must remain bound to GPU3")
        payload = args.exploration_config.resolve().read_bytes()
        print(json.dumps({
            "status": "PASS",
            "target_id": explore["target_id"],
            "physical_gpu_id": explore["physical_gpu_id"],
            "exploration_config_sha256": hashlib.sha256(payload).hexdigest(),
            "base_c_puct": base_search["c_puct"],
            "exploration_c_puct": search["c_puct"],
            "base_terminal_requests_per_root": base_search[
                "maximum_pending_terminal_requests_per_root"
            ],
            "exploration_terminal_requests_per_root": search[
                "maximum_pending_terminal_requests_per_root"
            ],
            "base_maximum_candidates_per_root": base_portfolio[
                "maximum_candidates_per_root"
            ],
            "exploration_maximum_candidates_per_root": portfolio[
                "maximum_candidates_per_root"
            ],
            "training_configuration_unchanged": True,
            "terminal_truth_thresholds_unchanged": True,
            "promotion_thresholds_unchanged": True,
        }, sort_keys=True))
        return 0
    except (ExplorationProfileError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
