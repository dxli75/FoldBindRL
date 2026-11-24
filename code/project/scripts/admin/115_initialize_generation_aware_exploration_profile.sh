#!/usr/bin/env bash
# FoldBindRL_next Stage 10BA: audited exploration profile after a no-improvement cycle.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/115_initialize_generation_aware_exploration_profile.log"
    local payload="${log_root}/stage10ba_payload.115.$$"
    local test_rc=0 audit_rc=0

    mkdir -p "$log_root" "$payload/configs/learning_cycles" \
        "$payload/scripts/diagnostics" "$payload/tests/unit/orchestration" \
        "$payload/docs/architecture"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10BA_STATUS=FAIL\nRC=1151\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1151
    fi
    local base_config="$project/configs/learning_cycles/pdl1_generic_v1.json"
    if [ ! -f "$base_config" ] \
            || [ ! -f "$project/scripts/run/run_production_learning_cycle.py" ] \
            || [ ! -f "$project/scripts/run/train_mcts_policy_value_gpu3_retry.py" ]; then
        printf 'STAGE_10BA_STATUS=FAIL\nRC=1152\nREASON=STAGE_112_OR_114_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 1152
    fi

    cat >"$payload/scripts/diagnostics/audit_learning_cycle_exploration_profile.py" <<'PY'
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
PY

    "$python_bin" - "$base_config" "$payload/configs/learning_cycles/pdl1_generic_v1_explore_v1.json" <<'PY'
import json
import sys
from pathlib import Path

base_path = Path(sys.argv[1])
output_path = Path(sys.argv[2])
config = json.loads(base_path.read_text(encoding="utf-8"))

# Search diversity only.  All structure, reward, split, optimizer and promotion
# settings remain byte-for-byte equivalent to the production base profile.
config["search"]["c_puct"] = 2.5
config["search"]["maximum_pending_terminal_requests_per_root"] = 12
config["portfolio"]["maximum_candidates_per_context"] = 8
config["portfolio"]["maximum_candidates_per_root"] = 3

output_path.write_text(
    json.dumps(config, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
    newline="\n",
)
PY

    cat >"$payload/tests/unit/orchestration/test_exploration_profile.py" <<'PY'
import json
from pathlib import Path


def test_exploration_profile_preserves_training_and_increases_search_breadth():
    project = Path(__file__).resolve().parents[3]
    base = json.loads((project / "configs/learning_cycles/pdl1_generic_v1.json").read_text())
    explore = json.loads(
        (project / "configs/learning_cycles/pdl1_generic_v1_explore_v1.json").read_text()
    )
    assert explore["training"] == base["training"]
    assert explore["artifacts"] == base["artifacts"]
    assert explore["physical_gpu_id"] == base["physical_gpu_id"] == 3
    assert explore["search"]["c_puct"] > base["search"]["c_puct"]
    assert explore["search"]["maximum_pending_terminal_requests_per_root"] \
        > base["search"]["maximum_pending_terminal_requests_per_root"]
    assert explore["portfolio"]["maximum_candidates_per_root"] \
        > base["portfolio"]["maximum_candidates_per_root"]
PY

    cat >"$payload/docs/architecture/generation_aware_exploration_profile.md" <<'MD'
# Generation-aware exploration profile

A completed structure-and-backup cycle can legitimately fail checkpoint promotion
when its replay is too similar to data already learned by the active model. Repeating
optimizer trials or relaxing validation thresholds would not create new evidence.

The exploration profile therefore changes only MCTS data acquisition. It raises the
PUCT exploration constant from 1.5 to 2.5, raises the number of terminal requests per
root from 8 to 12, and permits broader per-context and per-root terminal portfolios.
The active checkpoint, packing constraints, ESMFold and Boltz2 settings, terminal
reward mapping, scaffold-grouped split, optimizer configuration and checkpoint
promotion thresholds remain unchanged.

The failed base cycle is retained as a negative optimization result. An exploration
cycle uses a distinct cycle identifier and a different workplan fingerprint, so its
search run and exactly-once backup ledger cannot collide with the earlier attempt.
MD

    install -m 0644 "$payload/configs/learning_cycles/pdl1_generic_v1_explore_v1.json" \
        "$project/configs/learning_cycles/pdl1_generic_v1_explore_v1.json" >>"$log_file" 2>&1 || return 1153
    install -m 0750 "$payload/scripts/diagnostics/audit_learning_cycle_exploration_profile.py" \
        "$project/scripts/diagnostics/audit_learning_cycle_exploration_profile.py" >>"$log_file" 2>&1 || return 1153
    install -m 0644 "$payload/tests/unit/orchestration/test_exploration_profile.py" \
        "$project/tests/unit/orchestration/test_exploration_profile.py" >>"$log_file" 2>&1 || return 1153
    install -m 0644 "$payload/docs/architecture/generation_aware_exploration_profile.md" \
        "$project/docs/architecture/generation_aware_exploration_profile.md" >>"$log_file" 2>&1 || return 1153

    PYTHONPATH="$project/src" "$python_bin" \
        "$project/scripts/diagnostics/audit_learning_cycle_exploration_profile.py" \
        --base-config "$base_config" \
        --exploration-config "$project/configs/learning_cycles/pdl1_generic_v1_explore_v1.json" \
        >>"$log_file" 2>&1 || audit_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$project/tests/unit/orchestration/test_exploration_profile.py" \
        "$project/tests/unit/orchestration/test_production_learning_cycle.py" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$audit_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10BA_STATUS=FAIL\nRC=1154\nAUDIT_RC=%s\nTEST_RC=%s\nREASON=EXPLORATION_PROFILE_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$audit_rc" "$test_rc" "$log_file"
        return 1154
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    printf '%s\n' \
        'STAGE_10BA_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'GENERATION_AWARE_EXPLORATION_PROFILE_READY=true' \
        'PUCT_EXPLORATION_C_PUCT_2_5_READY=true' \
        'TERMINAL_REQUESTS_PER_ROOT_12_READY=true' \
        'BROADER_CONTEXT_AND_ROOT_PORTFOLIO_READY=true' \
        'TRAINING_CONFIGURATION_UNCHANGED=true' \
        'TERMINAL_TRUTH_THRESHOLDS_UNCHANGED=true' \
        'PROMOTION_THRESHOLDS_UNCHANGED=true' \
        'FAILED_GENERATION3_BASE_CYCLE_PRESERVED=true' \
        'EXPLORATION_CYCLE_EXECUTION_PENDING=true' \
        'TEST_RC=0' "LOG=$log_file"
}

main "$@"
exit $?
