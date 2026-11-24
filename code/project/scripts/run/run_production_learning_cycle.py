#!/usr/bin/env python3
"""Run one resumable MCTS-to-structure-to-RL-to-promotion cycle on GPU3."""

from __future__ import annotations

import argparse
import fcntl
import hashlib
import json
import os
import shutil
import sys
from pathlib import Path

from foldbindrl.orchestration.production_learning_cycle import (
    PRODUCTION_LEARNING_CYCLE_STATE_CONTRACT,
    PRODUCTION_LEARNING_CYCLE_SUMMARY_CONTRACT,
    JsonStepRunner,
    ProductionLearningCycleBlocked,
    ProductionLearningCycleError,
    atomic_write,
    read_object,
    require_path,
    require_positive_int,
    utc_now,
)


def _resolve(project: Path, value: str) -> Path:
    path = Path(value)
    return (project / path).resolve() if not path.is_absolute() else path.resolve()


def _command(python: Path, project: Path, relative: str, *arguments: object) -> list[str]:
    return [str(python), str(project / relative), *(str(value) for value in arguments)]


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--config", required=True, type=Path)
    parser.add_argument("--cycle-id")
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--stop-after-wave-commit", action="store_true")
    args = parser.parse_args(argv)
    project = args.project_root.resolve()
    try:
        config = read_object(args.config.resolve(), "learning-cycle configuration")
        target_id = str(config["target_id"])
        gpu = int(config["physical_gpu_id"])
        if gpu != 3:
            raise ProductionLearningCycleError("this production configuration must use physical GPU3")
        python = _resolve(project, str(config["python"])); esm_fold = _resolve(project, str(config["esm_fold"]))
        mkdssp = _resolve(project, str(config["mkdssp"])); boltz_python = _resolve(project, str(config["boltz_python"]))
        boltz_executable = _resolve(project, str(config["boltz_executable"])); boltz_cache = _resolve(project, str(config["boltz_cache"]))
        for path, label in ((python, "python"), (esm_fold, "esm-fold"), (mkdssp, "mkdssp"),
                            (boltz_python, "boltz python"), (boltz_executable, "boltz executable")):
            if not path.is_file() or not os.access(path, os.X_OK):
                raise ProductionLearningCycleError(f"{label} executable is missing: {path}")
        if not (boltz_cache / "mols").is_dir():
            raise ProductionLearningCycleError("offline Boltz mols directory is missing")
        paths = {key: _resolve(project, value) for key, value in config["artifacts"].items()}
        for key, path in paths.items():
            if key != "scaffold_root" and not path.is_file():
                raise ProductionLearningCycleError(f"configured artifact is missing: {key}={path}")
        if not paths["scaffold_root"].is_dir():
            raise ProductionLearningCycleError("configured scaffold root is missing")
        pointer = read_object(
            project / "releases" / "model_registry" / target_id / "CURRENT.json",
            "active-model pointer",
        )
        generation = int(pointer["generation"]); active_sha = str(pointer["checkpoint_sha256"])
        cycle_id = args.cycle_id or f"g{generation:04d}_{active_sha[:12]}"
        cycle_root = project / "runs" / "learning_cycles" / target_id / cycle_id
        state_path = cycle_root / "state.json"
        cycle_root.mkdir(parents=True, exist_ok=True)
        lock_path = project / "runs" / "learning_cycles" / target_id / ".cycle.lock"
        lock_path.parent.mkdir(parents=True, exist_ok=True)
        lock_handle = lock_path.open("a+")
        try:
            fcntl.flock(lock_handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise ProductionLearningCycleError("another learning cycle already owns this target lock") from error
        if state_path.exists():
            if not args.resume:
                raise ProductionLearningCycleError("cycle state already exists; rerun with --resume")
            state = read_object(state_path, "cycle state")
            if state.get("contract") != PRODUCTION_LEARNING_CYCLE_STATE_CONTRACT \
                    or state.get("cycle_id") != cycle_id \
                    or state.get("starting_checkpoint_sha256") != active_sha:
                raise ProductionLearningCycleError("resume state identity differs from current active model")
        else:
            state = {
                "contract": PRODUCTION_LEARNING_CYCLE_STATE_CONTRACT,
                "cycle_id": cycle_id,
                "target_id": target_id,
                "project_root": str(project),
                "starting_generation": generation,
                "starting_checkpoint_sha256": active_sha,
                "config_path": str(args.config.resolve()),
                "config_sha256": hashlib.sha256(args.config.read_bytes()).hexdigest(),
                "physical_gpu_id": gpu,
                "status": "PENDING",
                "current_step": None,
                "completed_step_count": 0,
                "steps": {},
                "started_utc": utc_now(),
            }
            atomic_write(state_path, state)
        environment = dict(os.environ)
        environment["CUDA_VISIBLE_DEVICES"] = str(gpu)
        environment["PYTHONPATH"] = str(project / "src") + (
            os.pathsep + environment["PYTHONPATH"] if environment.get("PYTHONPATH") else ""
        )
        runner = JsonStepRunner(cycle_root, state_path, state, environment, args.resume)
        common = config["search"]
        portfolio_config = config["portfolio"]
        training = config["training"]
        work_root = Path("/tmp/a_x")

        active = runner.run("01_active_provider_audit", _command(
            python, project, "scripts/diagnostics/audit_active_policy_value_provider.py",
            "--project-root", project, "--target-id", target_id,
            "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--packing-root-artifact", paths["packing_roots"],
            "--packing-feature-artifact", paths["packing_features"],
            "--field-artifact", paths["field"], "--scaffold-root", paths["scaffold_root"],
            "--physical-gpu-id", gpu, "--sample-limit", config["provider_audit_sample_limit"], "--write",
        ))
        active_audit = require_path(active["cache_path"], "active provider audit")
        parent_checkpoint = require_path(active["checkpoint_path"], "active checkpoint")

        workplan = runner.run("02_mcts_workplan", _command(
            python, project, "scripts/data/build_production_mcts_workplan.py",
            "--project-root", project, "--provider-audit", active_audit,
            "--terminal-truth-ledger", paths["terminal_truth_ledger"],
            "--packing-root-artifact", paths["packing_roots"],
            "--simulations-per-root", common["simulations_per_root"],
            "--maximum-branching", common["maximum_branching"], "--c-puct", common["c_puct"],
            "--root-dirichlet-enabled",
            "true" if common.get("root_dirichlet_enabled", False) else "false",
            "--root-dirichlet-alpha", common.get("root_dirichlet_alpha", 0.3),
            "--root-dirichlet-epsilon", common.get("root_dirichlet_epsilon", 0.25),
            "--root-dirichlet-seed", common.get("root_dirichlet_seed", 20260812),
            "--inference-batch-size", common["inference_batch_size"],
            "--maximum-pending-terminal-requests-per-root", common["maximum_pending_terminal_requests_per_root"],
            "--physical-gpu-id", gpu, "--write",
        ))
        workplan_path = require_path(workplan["cache_path"], "MCTS workplan")

        on_demand_packing_config = config.get("on_demand_packing", {})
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
            if on_demand_packing_config.get("adaptive_shadow_observer", False):
                on_demand_search_arguments.extend([
                    "--adaptive-shadow-observer",
                    "--adaptive-shadow-candidate-limit", on_demand_packing_config["adaptive_shadow_candidate_limit"],
                    "--adaptive-shadow-cumulative-probability", on_demand_packing_config["adaptive_shadow_cumulative_probability"],
                ])

        search = runner.run("03_gpu3_mcts_search", _command(
            python, project, "scripts/run/run_gpu3_packing_puct_search.py",
            "--project-root", project, "--workplan", workplan_path,
            "--checkpoint", parent_checkpoint, "--snapshot-cycle-id", cycle_id, "--snapshot-run-id", cycle_id, "--snapshot-wave-index", 0, "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--packing-root-artifact", paths["packing_roots"],
            "--packing-feature-artifact", paths["packing_features"],
            "--field-artifact", paths["field"], "--scaffold-root", paths["scaffold_root"],
            "--physical-gpu-id", gpu, *on_demand_search_arguments, "--write",
        ))
        search_path = require_path(search["cache_path"], "MCTS search run")
        require_positive_int(search, "novel_terminal_request_count")
        if on_demand_packing_config.get("enabled", False):
            if search.get("packing_runtime_mode") != "ON_DEMAND"                     or not str(search.get("on_demand_packing_provider_id", "")).startswith(("bbdep2010-on-demand-packing-provider-v1:", "adaptive-on-demand-v1:")):
                raise ProductionLearningCycleError(
                    "production search silently diverged from on-demand packing mode"
                )
            require_positive_int(search, "on_demand_packing_request_count")
            require_positive_int(search, "on_demand_packing_feasible_count")

        exclusion_path = None
        if portfolio_config.get("cross_generation_exclusion_enabled", False):
            historical_portfolio_paths = set()
            for prior_state_path in sorted(cycle_root.parent.glob("*/state.json")):
                if prior_state_path.resolve() == state_path.resolve():
                    continue
                try:
                    prior_state = read_object(prior_state_path, "prior learning-cycle state")
                except ProductionLearningCycleError:
                    continue
                prior_step = prior_state.get("steps", {}).get("04_terminal_portfolio", {})
                prior_result = prior_step.get("result") if prior_step.get("status") == "PASS" else None
                if isinstance(prior_result, dict):
                    prior_cache = Path(str(prior_result.get("cache_path", ""))).resolve()
                    if prior_cache.is_file():
                        historical_portfolio_paths.add(prior_cache)
            if not historical_portfolio_paths:
                raise ProductionLearningCycleBlocked(
                    "cross-generation portfolio exclusion is enabled but no completed historical portfolio exists"
                )
            exclusion_command = list(_command(
                python, project,
                "scripts/data/cache_cross_generation_terminal_portfolio_exclusion_index.py",
                "--project-root", project,
                "--target-id", target_id,
                "--minimum-source-count", 1,
                "--write",
            ))
            for historical_portfolio_path in sorted(historical_portfolio_paths):
                exclusion_command.extend(("--portfolio", str(historical_portfolio_path)))
            exclusion = runner.run(
                "03b_cross_generation_portfolio_exclusion_index",
                exclusion_command,
            )
            exclusion_path = require_path(
                exclusion["cache_path"],
                "cross-generation terminal portfolio exclusion index",
            )

        portfolio_command = list(_command(
            python, project, "scripts/data/build_mcts_terminal_candidate_portfolio.py",
            "--project-root", project, "--search-run", search_path,
            "--maximum-candidate-count", portfolio_config["maximum_candidate_count"],
            "--maximum-candidates-per-context", portfolio_config["maximum_candidates_per_context"],
            "--maximum-candidates-per-root", portfolio_config["maximum_candidates_per_root"],
            "--esmfold-num-recycles", config["esmfold"]["num_recycles"],
            "--esmfold-chunk-size", config["esmfold"]["chunk_size"],
            "--esmfold-max-tokens-per-batch", config["esmfold"]["max_tokens_per_batch"], "--write",
        ))
        if exclusion_path is not None:
            portfolio_command.extend(("--exclusion-index", str(exclusion_path)))
        portfolio = runner.run("04_terminal_portfolio", portfolio_command)
        portfolio_path = require_path(portfolio["cache_path"], "terminal portfolio")
        portfolio_count = require_positive_int(portfolio, "selected_candidate_count")

        esm_workplan = runner.run("05_esmfold_workplan", _command(
            python, project, "scripts/data/build_mcts_portfolio_esmfold_workplan.py",
            "--project-root", project, "--portfolio", portfolio_path, "--write",
        ))
        esm_workplan_path = require_path(esm_workplan["cache_path"], "ESMFold workplan")
        esm_run = runner.run("06_gpu3_esmfold", _command(
            python, project, "scripts/run/run_terminal_workplan_esmfold.py",
            "--project-root", project, "--terminal-workplan", esm_workplan_path,
            "--esm-fold", esm_fold, "--mkdssp", mkdssp, "--work-root", work_root,
            "--physical-gpu-id", gpu, "--request-limit", 0,
            "--timeout", config["esmfold"]["timeout_seconds"], "--write",
        ))
        esm_run_path = require_path(esm_run["cache_path"], "ESMFold run")

        monomer = runner.run("07_monomer_gate", _command(
            python, project, "scripts/data/evaluate_mcts_portfolio_monomer_gate.py",
            "--project-root", project, "--portfolio", portfolio_path,
            "--esmfold-workplan", esm_workplan_path, "--esmfold-run", esm_run_path,
            "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--metric-source-workplan", paths["metric_source_workplan"],
            "--scaffold-root", paths["scaffold_root"], "--mkdssp", mkdssp,
            "--expected-candidate-count", portfolio_count, "--write",
        ))
        monomer_path = require_path(monomer["cache_path"], "monomer gate")
        monomer_pass = require_positive_int(monomer, "monomer_gate_pass_count")

        boltz_workplan = runner.run("08_boltz2_workplan", _command(
            python, project, "scripts/data/build_mcts_portfolio_boltz2_workplan.py",
            "--project-root", project, "--monomer-gate-artifact", monomer_path,
            "--metric-source-workplan", paths["metric_source_workplan"],
            "--target-manifest", paths["target_manifest"],
            "--expected-candidate-count", monomer_pass, "--write",
        ))
        boltz_workplan_path = require_path(boltz_workplan["cache_path"], "Boltz2 workplan")
        boltz_run = runner.run("09_gpu3_boltz2", _command(
            python, project, "scripts/run/run_boltz2_complex_workplan.py",
            "--project-root", project, "--workplan", boltz_workplan_path,
            "--boltz-python", boltz_python, "--boltz-executable", boltz_executable,
            "--boltz-cache", boltz_cache, "--work-root", work_root,
            "--physical-gpu-id", gpu, "--task-limit", 0,
            "--timeout", config["boltz2"]["timeout_seconds"], "--write",
        ))
        boltz_run_path = require_path(boltz_run["cache_path"], "Boltz2 run")

        interface = runner.run("10_complex_interface", _command(
            python, project, "scripts/data/cache_mcts_portfolio_complex_interface_evidence.py",
            "--project-root", project, "--boltz-run-artifact", boltz_run_path,
            "--boltz-workplan", boltz_workplan_path, "--monomer-gate-artifact", monomer_path,
            "--target-manifest", paths["target_manifest"], "--target-patch", paths["target_patch"],
            "--expected-candidate-count", monomer_pass, "--write",
        ))
        interface_path = require_path(interface["cache_path"], "complex interface evidence")
        interface_count = require_positive_int(interface, "candidate_count")
        validity = runner.run("11_complex_validity", _command(
            python, project, "scripts/data/cache_mcts_portfolio_complex_validity_gate.py",
            "--project-root", project, "--interface-evidence-artifact", interface_path,
            "--expected-candidate-count", interface_count, "--write",
        ))
        validity_path = require_path(validity["cache_path"], "complex validity gate")
        validity_pass = require_positive_int(validity, "validity_pass_count")
        chemistry = runner.run("12_interface_chemistry", _command(
            python, project, "scripts/data/cache_mcts_portfolio_interface_chemistry.py",
            "--project-root", project, "--interface-evidence-artifact", interface_path,
            "--validity-gate-artifact", validity_path, "--target-manifest", paths["target_manifest"],
            "--target-patch", paths["target_patch"], "--expected-passing-count", validity_pass, "--write",
        ))
        chemistry_path = require_path(chemistry["cache_path"], "interface chemistry")
        # Stage 117F8-R2: Stage 13 must replay the same sequence-conditioned
        # BBDep packing evidence that admitted the MCTS terminal mutation path.
        stage13_on_demand_config = config.get("on_demand_packing", {})
        stage13_on_demand_arguments = []
        if stage13_on_demand_config.get("enabled", False):
            required_stage13_keys = (
                "rotamer_index_artifact", "geometry_audit", "receptor",
                "candidate_limit", "cumulative_probability",
            )
            missing_stage13_keys = [
                key for key in required_stage13_keys
                if key not in stage13_on_demand_config
            ]
            if missing_stage13_keys:
                raise ProductionLearningCycleError(
                    "Stage 13 on-demand packing configuration is incomplete: "
                    f"{missing_stage13_keys}"
                )
            stage13_on_demand_arguments = [
                "--on-demand-packing",
                "--context-artifact", paths["context"],
                "--field-artifact", paths["field"],
                "--rotamer-index-artifact", require_path(
                    stage13_on_demand_config["rotamer_index_artifact"],
                    "Stage 13 rotamer index artifact",
                ),
                "--geometry-audit", require_path(
                    stage13_on_demand_config["geometry_audit"],
                    "Stage 13 sidechain geometry audit",
                ),
                "--scaffold-root", paths["scaffold_root"],
                "--receptor", require_path(
                    stage13_on_demand_config["receptor"],
                    "Stage 13 normalized receptor",
                ),
                "--on-demand-candidate-limit",
                stage13_on_demand_config["candidate_limit"],
                "--on-demand-cumulative-probability",
                stage13_on_demand_config["cumulative_probability"],
            ]

        anchor = runner.run("13_anchor_realization", _command(
            python, project, "scripts/data/cache_mcts_portfolio_anchor_realization.py",
            "--project-root", project, "--chemistry-artifact", chemistry_path,
            "--validity-gate-artifact", validity_path,
            "--packing-root-artifact", paths["packing_roots"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--simultaneous-packing-artifact", paths["simultaneous_packing"],
            *stage13_on_demand_arguments,
            "--expected-candidate-count", validity_pass, "--write",
        ))
        anchor_path = require_path(anchor["cache_path"], "anchor realization")
        # Stage 117F8-R3: the CLI result is intentionally compact. Runtime
        # provenance is authoritative in the hash-bound Stage 13 artifact.
        anchor_artifact = read_object(anchor_path, "Stage 13 anchor artifact")
        if stage13_on_demand_config.get("enabled", False):
            if anchor_artifact.get("terminal_packing_evidence_mode") !=                     "ON_DEMAND_DETERMINISTIC_REPLAY":
                raise ProductionLearningCycleError(
                    "Stage 13 artifact used precomputed packing inventory"
                )
            if int(anchor_artifact.get("on_demand_terminal_replay_count", 0)) < 1:
                raise ProductionLearningCycleError(
                    "Stage 13 artifact contains no on-demand terminal replay evidence"
                )
        terminal = runner.run("14_terminal_evaluation", _command(
            python, project, "scripts/data/cache_mcts_portfolio_terminal_evaluations.py",
            "--project-root", project, "--portfolio-artifact", portfolio_path,
            "--monomer-gate-artifact", monomer_path, "--interface-evidence-artifact", interface_path,
            "--validity-gate-artifact", validity_path, "--chemistry-artifact", chemistry_path,
            "--anchor-realization-artifact", anchor_path,
            "--expected-candidate-count", portfolio_count, "--write",
        ))
        terminal_path = require_path(terminal["cache_path"], "terminal evaluations")
        backup = runner.run("15_exactly_once_backup", _command(
            python, project, "scripts/data/commit_mcts_portfolio_terminal_backups.py",
            "--project-root", project, "--search-run", search_path,
            "--search-workplan", workplan_path, "--portfolio-artifact", portfolio_path,
            "--terminal-evaluation-artifact", terminal_path,
            "--expected-backup-count", portfolio_count, "--write",
        ))
        backup_path = require_path(backup["cache_path"], "native backup ledger")
        replay_count = require_positive_int(backup, "policy_supervision_record_count")
        replay = runner.run("16_rl_replay", _command(
            python, project, "scripts/data/cache_mcts_rl_replay_dataset.py",
            "--project-root", project, "--native-backup-ledger", backup_path,
            "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--packing-root-artifact", paths["packing_roots"],
            "--packing-feature-artifact", paths["packing_features"],
            "--field-artifact", paths["field"], "--scaffold-root", paths["scaffold_root"],
            "--expected-record-count", replay_count,
            "--validation-scaffold-fraction", training["validation_scaffold_fraction"],
            "--seed", training["split_seed"], "--write",
        ))
        replay_path = require_path(replay["cache_path"], "RL replay dataset")
        rewarded = runner.run("16b_rewarded_tree_snapshots", _command(
            python, project, "scripts/data/commit_production_wave_rewarded_snapshots.py",
            "--project-root", project, "--search-run", search_path, "--search-workplan", workplan_path,
            "--terminal-evaluation", terminal_path, "--native-backup", backup_path, "--replay", replay_path,
            "--packing-root-artifact", paths["packing_roots"], "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"], "--field-artifact", paths["field"],
            "--rotamer-index-artifact", require_path(on_demand_packing_config["rotamer_index_artifact"], "rotamer index artifact"),
            "--geometry-audit", require_path(on_demand_packing_config["geometry_audit"], "sidechain geometry audit"),
            "--scaffold-root", paths["scaffold_root"],
            "--receptor", require_path(on_demand_packing_config["receptor"], "normalized receptor"),
            "--on-demand-candidate-limit", on_demand_packing_config["candidate_limit"],
            "--on-demand-cumulative-probability", on_demand_packing_config["cumulative_probability"],
            "--ledger", cycle_root / "multi_wave_terminal_backup_ledger.json", "--write",
        ))
        if rewarded.get("exactly_once_backup_complete") is not True:
            raise ProductionLearningCycleBlocked("rewarded tree snapshot commit is incomplete")
        rewarded_snapshots = rewarded.get("output_tree_snapshots")
        if not isinstance(rewarded_snapshots, list) or not rewarded_snapshots:
            raise ProductionLearningCycleBlocked("rewarded tree snapshot inventory is empty")
        state["rewarded_tree_snapshots"] = rewarded_snapshots
        state["rewarded_snapshot_commit_sha256"] = str(rewarded["commit_sha256"])
        if args.stop_after_wave_commit:
            state["status"] = "WAVE_COMMITTED"
            state["current_step"] = None
            state["wave_index"] = 0
            state["wave_search_artifact"] = str(require_path(search["cache_path"], "MCTS search run"))
            state["wave_replay_artifact"] = str(replay_path)
            state["training_executed"] = False
            state["checkpoint_promotion_executed"] = False
            runner.save()
            return 0

        source_replay_paths = {replay_path.resolve()}
        for prior_state_path in sorted(cycle_root.parent.glob("*/state.json")):
            if prior_state_path.resolve() == state_path.resolve():
                continue
            try:
                prior_state = read_object(prior_state_path, "prior learning-cycle state")
            except ProductionLearningCycleError:
                continue
            prior_step = prior_state.get("steps", {}).get("16_rl_replay", {})
            prior_result = prior_step.get("result") if prior_step.get("status") == "PASS" else None
            if isinstance(prior_result, dict):
                prior_cache = Path(str(prior_result.get("cache_path", ""))).resolve()
                if prior_cache.is_file():
                    source_replay_paths.add(prior_cache)
        if len(source_replay_paths) < 2:
            raise ProductionLearningCycleBlocked(
                "fewer than two completed cycle replays are available for cumulative training"
            )
        cumulative_command = list(_command(
            python, project, "scripts/data/cache_cumulative_mcts_rl_replay_dataset.py",
            "--project-root", project, "--minimum-source-count", 2, "--write",
        ))
        for source_replay_path in sorted(source_replay_paths):
            cumulative_command.extend(("--replay-dataset", str(source_replay_path)))
        replay = runner.run("16b_cumulative_rl_replay", cumulative_command)
        replay_path = require_path(replay["cache_path"], "cumulative RL replay dataset")

        trained = runner.run("17_gpu3_policy_value_training", _command(
            python, project, "scripts/run/train_mcts_policy_value_gpu3_retry.py",
            "--project-root", project, "--replay-dataset", replay_path,
            "--parent-checkpoint", parent_checkpoint, "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--packing-root-artifact", paths["packing_roots"],
            "--packing-feature-artifact", paths["packing_features"],
            "--field-artifact", paths["field"], "--scaffold-root", paths["scaffold_root"],
            "--physical-gpu-id", gpu, "--epochs", training["epochs"],
            "--batch-size", training["batch_size"], "--learning-rate", training["learning_rate"],
            "--weight-decay", training["weight_decay"],
            "--gradient-clip-norm", training["gradient_clip_norm"],
            "--early-stopping-patience", training["early_stopping_patience"],
            "--minimum-improvement", training["minimum_improvement"], "--minimum-policy-top1-accuracy", training["minimum_policy_top1_accuracy"], "--write",
        ))
        training_run_path = require_path(trained["cache_path"], "training run")
        candidate_checkpoint = require_path(trained["checkpoint_path"], "candidate checkpoint")
        promotion = runner.run("18_checkpoint_audit_promotion", _command(
            python, project, "scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py",
            "--project-root", project, "--training-run", training_run_path,
            "--replay-dataset", replay_path, "--candidate-checkpoint", candidate_checkpoint,
            "--parent-checkpoint", parent_checkpoint, "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--packing-root-artifact", paths["packing_roots"],
            "--packing-feature-artifact", paths["packing_features"],
            "--field-artifact", paths["field"], "--scaffold-root", paths["scaffold_root"],
            "--physical-gpu-id", gpu, "--metric-tolerance", training["metric_tolerance"],
            "--minimum-policy-top1-accuracy", training["minimum_policy_top1_accuracy"],
            "--write", "--promote",
        ))
        state["status"] = "COMPLETE"; state["current_step"] = None; state["finished_utc"] = utc_now()
        state["ending_generation"] = int(promotion["promotion_generation"])
        state["ending_checkpoint_sha256"] = str(promotion["checkpoint_sha256"])
        runner.save()
        summary = {
            "contract": PRODUCTION_LEARNING_CYCLE_SUMMARY_CONTRACT,
            "status": "PASS", "cycle_id": cycle_id, "target_id": target_id,
            "starting_generation": generation, "ending_generation": state["ending_generation"],
            "starting_checkpoint_sha256": active_sha,
            "ending_checkpoint_sha256": state["ending_checkpoint_sha256"],
            "completed_step_count": state["completed_step_count"],
            "terminal_candidate_count": portfolio_count,
            "monomer_gate_pass_count": monomer_pass,
            "complex_validity_pass_count": validity_pass,
            "native_terminal_backup_count": int(backup["native_terminal_tree_backup_count"]),
            "rl_replay_record_count": int(replay["rl_replay_record_count"]),
            "training_best_epoch": int(trained["best_epoch"]),
            "checkpoint_promotion_status": promotion["checkpoint_promotion_status"],
            "run_root": str(cycle_root), "state_path": str(state_path),
            "finished_utc": state["finished_utc"],
        }
        summary_path = cycle_root / "summary.json"; atomic_write(summary_path, summary)
        tmp_summary = Path("/tmp/a_x") / f"{cycle_id}_summary.json"
        shutil.copy2(summary_path, tmp_summary)
        print(json.dumps({**summary, "summary_path": str(summary_path), "tmp_summary_path": str(tmp_summary)}, sort_keys=True))
        return 0
    except ProductionLearningCycleBlocked as error:
        result = {"status": "BLOCKED", "reason": str(error)}
        if "state" in locals():
            state["status"] = "BLOCKED"; state["reason"] = str(error); state["finished_utc"] = utc_now()
            atomic_write(state_path, state); result.update({"cycle_id": cycle_id, "state_path": str(state_path)})
        print(json.dumps(result, sort_keys=True)); return 2
    except (ProductionLearningCycleError, KeyError, OSError, ValueError) as error:
        result = {"status": "FAIL", "reason": str(error)}
        if "state" in locals():
            state["status"] = "FAIL"; state["reason"] = str(error); state["finished_utc"] = utc_now()
            atomic_write(state_path, state); result.update({"cycle_id": cycle_id, "state_path": str(state_path)})
        print(json.dumps(result, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
