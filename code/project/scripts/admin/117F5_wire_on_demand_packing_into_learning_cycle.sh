#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F5
# Wire the GPU3-verified on-demand packing path into the resumable one-command
# production learning-cycle orchestrator. Install/audit only; launch no cycle.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local patch_rc=0 config_rc=0 syntax_rc=0 import_rc=0 static_rc=0 test_rc=0
    local rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f5_${stamp}"
    backup="$report/backup"
    summary="$log_root/117F5_SUMMARY.txt"
    log_file="$log_root/117F5_wire_on_demand_packing_into_learning_cycle.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local cycle="$project/scripts/run/run_production_learning_cycle.py"
    local gpu_runner="$project/scripts/run/run_gpu3_packing_puct_search.py"
    local base_config="$project/configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json"
    local config="$project/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
    local test_file="$project/tests/unit/orchestration/test_on_demand_learning_cycle_wiring.py"
    local doc_file="$project/docs/architecture/on_demand_packing_learning_cycle_wiring_v1.md"

    local index="$project/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
    local geometry_audit="$project/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json"
    local receptor="$project/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"

    for required in "$cycle" "$gpu_runner" "$base_config" "$index" \
            "$geometry_audit" "$receptor" \
            "$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py" \
            "$project/src/foldbindrl/runtime/static_geometry_resolver.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_117F5_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
                echo "PROJECT=$project"
            } | tee "$summary" "$log_file"
            return 61
        fi
    done
    if [ ! -x "$python_bin" ]; then
        echo 'STAGE_117F5_STATUS=FAIL' | tee "$summary" "$log_file"
        echo 'REASON=PYTHON_NOT_EXECUTABLE' | tee -a "$summary" "$log_file"
        return 62
    fi

    for relative in scripts/run/run_production_learning_cycle.py; do
        mkdir -p "$backup/$(dirname "$relative")"
        cp -p "$project/$relative" "$backup/$relative" || patch_rc=1
    done
    for target in "$config" "$test_file" "$doc_file"; do
        if [ -f "$target" ]; then
            relative="${target#"$project/"}"
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || patch_rc=1
        else
            echo "${target#"$project/"}" >> "$backup/CREATED_FILES.txt"
        fi
    done
    mkdir -p "$(dirname "$config")" "$(dirname "$test_file")" "$(dirname "$doc_file")"

    cat > "$report/patch.py" <<'PY'
from pathlib import Path
import sys

project = Path(sys.argv[1]).resolve()
cycle = project / "scripts/run/run_production_learning_cycle.py"
text = cycle.read_text(encoding="utf-8")
marker = 'on_demand_packing_config = config.get("on_demand_packing", {})'

if marker not in text:
    old = '''        search = runner.run("03_gpu3_mcts_search", _command(
            python, project, "scripts/run/run_gpu3_packing_puct_search.py",
            "--project-root", project, "--workplan", workplan_path,
            "--checkpoint", parent_checkpoint, "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--packing-root-artifact", paths["packing_roots"],
            "--packing-feature-artifact", paths["packing_features"],
            "--field-artifact", paths["field"], "--scaffold-root", paths["scaffold_root"],
            "--physical-gpu-id", gpu, "--write",
        ))
        search_path = require_path(search["cache_path"], "MCTS search run")
        require_positive_int(search, "novel_terminal_request_count")
'''
    new = '''        on_demand_packing_config = config.get("on_demand_packing", {})
        on_demand_search_arguments = []
        if on_demand_packing_config.get("enabled", False):
            required_on_demand_keys = (
                "rotamer_index_artifact", "geometry_audit", "receptor",
                "candidate_limit", "cumulative_probability", "proposal_multiplier",
            )
            missing_on_demand_keys = [
                key for key in required_on_demand_keys
                if key not in on_demand_packing_config
            ]
            if missing_on_demand_keys:
                raise ProductionLearningCycleError(
                    f"on-demand packing configuration is incomplete: {missing_on_demand_keys}"
                )
            on_demand_search_arguments = [
                "--on-demand-packing",
                "--rotamer-index-artifact", require_path(
                    on_demand_packing_config["rotamer_index_artifact"],
                    "rotamer index artifact",
                ),
                "--geometry-audit", require_path(
                    on_demand_packing_config["geometry_audit"],
                    "sidechain geometry audit",
                ),
                "--receptor", require_path(
                    on_demand_packing_config["receptor"], "normalized receptor",
                ),
                "--on-demand-candidate-limit", on_demand_packing_config["candidate_limit"],
                "--on-demand-cumulative-probability", on_demand_packing_config["cumulative_probability"],
                "--on-demand-proposal-multiplier", on_demand_packing_config["proposal_multiplier"],
            ]

        search = runner.run("03_gpu3_mcts_search", _command(
            python, project, "scripts/run/run_gpu3_packing_puct_search.py",
            "--project-root", project, "--workplan", workplan_path,
            "--checkpoint", parent_checkpoint, "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--packing-root-artifact", paths["packing_roots"],
            "--packing-feature-artifact", paths["packing_features"],
            "--field-artifact", paths["field"], "--scaffold-root", paths["scaffold_root"],
            "--physical-gpu-id", gpu, *on_demand_search_arguments, "--write",
        ))
        search_path = require_path(search["cache_path"], "MCTS search run")
        require_positive_int(search, "novel_terminal_request_count")
        if on_demand_packing_config.get("enabled", False):
            if search.get("packing_runtime_mode") != "ON_DEMAND" \
                    or not str(search.get("on_demand_packing_provider_id", "")).startswith(
                        "bbdep2010-on-demand-packing-provider-v1:"
                    ):
                raise ProductionLearningCycleError(
                    "production search silently diverged from on-demand packing mode"
                )
            require_positive_int(search, "on_demand_packing_request_count")
            require_positive_int(search, "on_demand_packing_feasible_count")
'''
    count = text.count(old)
    if count != 1:
        raise RuntimeError(
            f"learning-cycle Stage 03 anchor differs: expected=1 observed={count}"
        )
    cycle.write_text(text.replace(old, new, 1), encoding="utf-8", newline="\n")
PY

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" "$report/patch.py" "$project" >> "$log_file" 2>&1 || patch_rc=$?
    fi

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" - "$base_config" "$config" "$index" "$geometry_audit" "$receptor" \
            >> "$log_file" 2>&1 <<'PY'
import json
import sys
from pathlib import Path

source, target, index, geometry_audit, receptor = map(Path, sys.argv[1:])
config = json.loads(source.read_text(encoding="utf-8"))
if config.get("contract") != "production-learning-cycle-config-v1":
    raise SystemExit("unexpected learning-cycle configuration contract")
config["on_demand_packing"] = {
    "enabled": True,
    "rotamer_index_artifact": str(index.resolve()),
    "geometry_audit": str(geometry_audit.resolve()),
    "receptor": str(receptor.resolve()),
    "candidate_limit": 16,
    "cumulative_probability": 0.99,
    "proposal_multiplier": 4,
    "role": "PHYSICAL_FEASIBILITY_VALIDATOR_NOT_ACTION_UNIVERSE",
}
target.write_text(
    json.dumps(config, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)
print("ON_DEMAND_LEARNING_CYCLE_CONFIG=PASS")
PY
        config_rc=$?
    fi

    cat > "$test_file" <<'PY'
import json
from pathlib import Path


def test_learning_cycle_wires_on_demand_runtime_assets():
    project = Path(__file__).resolve().parents[3]
    source = (project / "scripts/run/run_production_learning_cycle.py").read_text(
        encoding="utf-8"
    )
    required = (
        'on_demand_packing_config = config.get("on_demand_packing", {})',
        '"--on-demand-packing"',
        '"--rotamer-index-artifact"',
        '"--geometry-audit"',
        '"--receptor"',
        '"on_demand_packing_feasible_count"',
        'production search silently diverged from on-demand packing mode',
    )
    assert all(token in source for token in required)


def test_on_demand_cycle_config_preserves_exploration_and_physics():
    project = Path(__file__).resolve().parents[3]
    config = json.loads((
        project / "configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
    ).read_text(encoding="utf-8"))
    assert config["on_demand_packing"]["enabled"] is True
    assert config["on_demand_packing"]["candidate_limit"] == 16
    assert config["on_demand_packing"]["cumulative_probability"] == 0.99
    assert config["on_demand_packing"]["proposal_multiplier"] == 4
    assert config["search"]["root_dirichlet_enabled"] is True
    assert config["portfolio"]["cross_generation_exclusion_enabled"] is True
PY

    cat > "$doc_file" <<'MD'
# On-demand Packing Learning-cycle Wiring v1

Stage 117F5 promotes the GPU3-canary-verified BBDep2010 on-demand packing path
from an isolated search CLI option into the resumable production learning-cycle
orchestrator.

At Stage 03, the Policy-Value Network ranks a bounded proposal set. The real
sequence-conditioned packing provider validates each proposed mutation against
the immutable receptor/scaffold/pose geometry. Only feasible mutations create
MCTS children. The orchestrator rejects silent fallback to the historical
precomputed packing mask by requiring `packing_runtime_mode=ON_DEMAND`, a real
provider identity, positive provider request count, and positive feasible count.

The new configuration preserves Root Dirichlet Noise, Cross-generation
Portfolio Exclusion, ESMFold monomer gating, Boltz2 complex evaluation,
Exactly-once Backup, cumulative replay, joint Policy-Value training, and strict
checkpoint promotion. Stage 117F5 does not launch a cycle.
MD

    if [ "$patch_rc" -eq 0 ] && [ "$config_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$cycle" "$test_file" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" "$cycle" --help \
            >> "$log_file" 2>&1 || import_rc=$?
        "$python_bin" - "$cycle" "$gpu_runner" "$config" \
            >> "$log_file" 2>&1 <<'PY'
import json
import sys
from pathlib import Path

cycle = Path(sys.argv[1]).read_text(encoding="utf-8")
runner = Path(sys.argv[2]).read_text(encoding="utf-8")
config = json.loads(Path(sys.argv[3]).read_text(encoding="utf-8"))
checks = {
    "cycle_flag": '"--on-demand-packing"' in cycle,
    "cycle_assets": all(value in cycle for value in (
        '"--rotamer-index-artifact"', '"--geometry-audit"', '"--receptor"',
    )),
    "cycle_positive_gate": '"on_demand_packing_feasible_count"' in cycle,
    "runner_flag": 'parser.add_argument("--on-demand-packing"' in runner,
    "runner_write_boundary": 'packing_runtime_mode' in runner,
    "config_enabled": config["on_demand_packing"]["enabled"] is True,
    "root_noise_preserved": config["search"]["root_dirichlet_enabled"] is True,
    "exclusion_preserved": config["portfolio"]["cross_generation_exclusion_enabled"] is True,
}
if not all(checks.values()):
    raise SystemExit(f"static wiring checks failed: {checks}")
print(json.dumps({"status": "PASS", "checks": checks}, sort_keys=True))
PY
        static_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$test_file" \
            "$project/tests/unit/orchestration/test_production_learning_cycle.py" \
            "$project/tests/unit/mcts/test_on_demand_puct_wiring.py" \
            -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$config_rc" -ne 0 ] \
            || [ "$syntax_rc" -ne 0 ] || [ "$import_rc" -ne 0 ] \
            || [ "$static_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        cp -p "$backup/scripts/run/run_production_learning_cycle.py" "$cycle"
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        for target in "$config" "$test_file" "$doc_file"; do
            relative="${target#"$project/"}"
            [ -f "$backup/$relative" ] && cp -p "$backup/$relative" "$target"
        done
        {
            echo 'STAGE_117F5_STATUS=FAIL'
            echo "PATCH_RC=$patch_rc"
            echo "CONFIG_RC=$config_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "STATIC_AUDIT_RC=$static_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "PROJECT=$project"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 63
    fi

    {
        echo 'STAGE_117F5_STATUS=PASS'
        echo 'ON_DEMAND_PACKING_LEARNING_CYCLE_WIRED=true'
        echo 'SILENT_LEGACY_FALLBACK_REJECTED=true'
        echo 'REAL_PROVIDER_POSITIVE_FEASIBILITY_GATE_READY=true'
        echo 'ROOT_DIRICHLET_WIRING_PRESERVED=true'
        echo 'CROSS_GENERATION_EXCLUSION_PRESERVED=true'
        echo 'ONE_COMMAND_CYCLE_ON_DEMAND_CONFIG_READY=true'
        echo 'NEW_LEARNING_CYCLE_LAUNCHED=false'
        echo 'FAILED_EXPLORE02_RESUMED=false'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
        echo 'TRAINING_LOSS_UNCHANGED=true'
        echo 'PROMOTION_THRESHOLDS_UNCHANGED=true'
        echo "CONFIG=$config"
        echo "PATCH_RC=$patch_rc"
        echo "CONFIG_RC=$config_rc"
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "STATIC_AUDIT_RC=$static_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
exit $?
