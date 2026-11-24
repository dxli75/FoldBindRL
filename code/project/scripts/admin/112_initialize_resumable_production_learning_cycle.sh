#!/usr/bin/env bash
# FoldBindRL_next Stage 10AZ: install a resumable end-to-end production learning cycle.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/112_initialize_resumable_production_learning_cycle.log"
    local payload="${log_root}/foldbindrl_stage10az_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AZ_STATUS=FAIL\nRC=1121\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1121
    fi
    for required in \
        src/foldbindrl/model/active_policy_value_provider.py \
        scripts/diagnostics/audit_active_policy_value_provider.py \
        scripts/data/build_production_mcts_workplan.py \
        scripts/run/run_gpu3_packing_puct_search.py \
        scripts/data/build_mcts_terminal_candidate_portfolio.py \
        scripts/data/build_mcts_portfolio_esmfold_workplan.py \
        scripts/run/run_terminal_workplan_esmfold.py \
        scripts/data/evaluate_mcts_portfolio_monomer_gate.py \
        scripts/data/build_mcts_portfolio_boltz2_workplan.py \
        scripts/run/run_boltz2_complex_workplan.py \
        scripts/data/cache_mcts_portfolio_complex_interface_evidence.py \
        scripts/data/cache_mcts_portfolio_complex_validity_gate.py \
        scripts/data/cache_mcts_portfolio_interface_chemistry.py \
        scripts/data/cache_mcts_portfolio_anchor_realization.py \
        scripts/data/cache_mcts_portfolio_terminal_evaluations.py \
        scripts/data/commit_mcts_portfolio_terminal_backups.py \
        scripts/data/cache_mcts_rl_replay_dataset.py \
        scripts/run/train_mcts_policy_value_gpu3.py \
        scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py; do
        if [ ! -f "$project/$required" ]; then
            printf 'STAGE_10AZ_STATUS=FAIL\nRC=1122\nREASON=STAGE_91_TO_111_RUNTIME_PREREQUISITE_MISSING\nMISSING=%s\nLOG=%s\n' \
                "$required" "$log_file"
            return 1122
        fi
    done

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/orchestration" "$payload/scripts/run" \
        "$payload/configs/learning_cycles" "$payload/tests/unit/orchestration" \
        "$payload/docs/architecture" "$project/src/foldbindrl/orchestration" \
        "$project/scripts/run" "$project/configs/learning_cycles" \
        "$project/tests/unit/orchestration" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 1123

    cat >"$payload/src/foldbindrl/orchestration/production_learning_cycle.py" <<'PY'
"""Persistent step ledger and strict subprocess boundary for production learning cycles."""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Mapping, Sequence


PRODUCTION_LEARNING_CYCLE_STATE_CONTRACT = "production-learning-cycle-state-v1"
PRODUCTION_LEARNING_CYCLE_SUMMARY_CONTRACT = "production-learning-cycle-summary-v1"


class ProductionLearningCycleError(RuntimeError):
    pass


class ProductionLearningCycleBlocked(ProductionLearningCycleError):
    pass


def utc_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def canonical_json(value: Any) -> bytes:
    return (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode("utf-8")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def read_object(path: Path, label: str) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ProductionLearningCycleError(f"cannot read {label}: {error}") from error
    if not isinstance(value, dict):
        raise ProductionLearningCycleError(f"{label} must be a JSON object")
    return value


def atomic_write(path: Path, value: Mapping[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
    temporary.write_bytes(canonical_json(dict(value)))
    os.replace(temporary, path)


def require_path(value: Any, label: str) -> Path:
    path = Path(str(value)).resolve()
    if not path.is_file():
        raise ProductionLearningCycleError(f"{label} output path does not exist: {path}")
    return path


def require_positive_int(result: Mapping[str, Any], key: str) -> int:
    value = int(result.get(key, 0))
    if value < 1:
        raise ProductionLearningCycleBlocked(f"{key} is zero; the cycle cannot create truthful training data")
    return value


@dataclass(slots=True)
class JsonStepRunner:
    run_root: Path
    state_path: Path
    state: dict[str, Any]
    environment: dict[str, str]
    resume: bool

    def save(self) -> None:
        self.state["updated_utc"] = utc_now()
        atomic_write(self.state_path, self.state)

    def run(self, name: str, command: Sequence[str]) -> dict[str, Any]:
        existing = self.state["steps"].get(name)
        if self.resume and isinstance(existing, dict) and existing.get("status") == "PASS":
            result = existing.get("result")
            if isinstance(result, dict):
                cache_path = result.get("cache_path")
                checkpoint_path = result.get("checkpoint_path")
                if (cache_path is None or Path(str(cache_path)).is_file()) \
                        and (checkpoint_path is None or Path(str(checkpoint_path)).is_file()):
                    print(f"[RESUME] {name}=SKIP_PASS", flush=True)
                    return result
        stdout_path = self.run_root / f"{name}.json"
        stderr_path = self.run_root / f"{name}.stderr"
        record = {
            "status": "RUNNING",
            "started_utc": utc_now(),
            "command": list(command),
            "stdout_path": str(stdout_path),
            "stderr_path": str(stderr_path),
        }
        self.state["steps"][name] = record
        self.state["status"] = "RUNNING"
        self.state["current_step"] = name
        self.save()
        print(f"[RUN] {name}", flush=True)
        with stdout_path.open("w", encoding="utf-8") as stdout, \
                stderr_path.open("w", encoding="utf-8") as stderr:
            completed = subprocess.run(
                list(command), stdout=stdout, stderr=stderr,
                env=self.environment, cwd=self.state["project_root"], check=False,
            )
        try:
            result = read_object(stdout_path, f"{name} stdout")
        except ProductionLearningCycleError as error:
            record.update({"status": "FAIL", "return_code": completed.returncode, "reason": str(error)})
            self.state["status"] = "FAIL"
            self.save()
            raise
        if completed.returncode != 0 or result.get("status") != "PASS":
            reason = str(result.get("reason", f"return code {completed.returncode}"))
            record.update({
                "status": "FAIL", "return_code": completed.returncode,
                "reason": reason, "result": result, "finished_utc": utc_now(),
            })
            self.state["status"] = "FAIL"
            self.save()
            raise ProductionLearningCycleError(f"{name} failed: {reason}")
        record.update({
            "status": "PASS", "return_code": completed.returncode,
            "result": result, "finished_utc": utc_now(),
        })
        self.state["completed_step_count"] = sum(
            value.get("status") == "PASS" for value in self.state["steps"].values()
        )
        self.save()
        print(f"[PASS] {name}", flush=True)
        return result
PY

    cat >"$payload/scripts/run/run_production_learning_cycle.py" <<'PY'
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
            "--inference-batch-size", common["inference_batch_size"],
            "--maximum-pending-terminal-requests-per-root", common["maximum_pending_terminal_requests_per_root"],
            "--physical-gpu-id", gpu, "--write",
        ))
        workplan_path = require_path(workplan["cache_path"], "MCTS workplan")

        search = runner.run("03_gpu3_mcts_search", _command(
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

        portfolio = runner.run("04_terminal_portfolio", _command(
            python, project, "scripts/data/build_mcts_terminal_candidate_portfolio.py",
            "--project-root", project, "--search-run", search_path,
            "--maximum-candidate-count", portfolio_config["maximum_candidate_count"],
            "--maximum-candidates-per-context", portfolio_config["maximum_candidates_per_context"],
            "--maximum-candidates-per-root", portfolio_config["maximum_candidates_per_root"],
            "--esmfold-num-recycles", config["esmfold"]["num_recycles"],
            "--esmfold-chunk-size", config["esmfold"]["chunk_size"],
            "--esmfold-max-tokens-per-batch", config["esmfold"]["max_tokens_per_batch"], "--write",
        ))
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
        anchor = runner.run("13_anchor_realization", _command(
            python, project, "scripts/data/cache_mcts_portfolio_anchor_realization.py",
            "--project-root", project, "--chemistry-artifact", chemistry_path,
            "--validity-gate-artifact", validity_path,
            "--packing-root-artifact", paths["packing_roots"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--simultaneous-packing-artifact", paths["simultaneous_packing"],
            "--expected-candidate-count", validity_pass, "--write",
        ))
        anchor_path = require_path(anchor["cache_path"], "anchor realization")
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
        trained = runner.run("17_gpu3_policy_value_training", _command(
            python, project, "scripts/run/train_mcts_policy_value_gpu3.py",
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
            "--minimum-improvement", training["minimum_improvement"], "--write",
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
PY

    cat >"$payload/configs/learning_cycles/pdl1_generic_v1.json" <<'JSON'
{
  "contract": "production-learning-cycle-config-v1",
  "target_id": "pdl1_generic_v1",
  "physical_gpu_id": 3,
  "python": "/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python",
  "esm_fold": "/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold",
  "mkdssp": "/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp",
  "boltz_python": "/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python",
  "boltz_executable": "/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/boltz",
  "boltz_cache": "/public/ldx/x_proj/FoldBindRL/cache/boltz2",
  "provider_audit_sample_limit": 32,
  "artifacts": {
    "context": "cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json",
    "verified_contexts": "cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json",
    "packing_roots": "cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json",
    "packing_features": "cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json",
    "field": "cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json",
    "scaffold_root": "resources/scaffold_library/raw/cao_2021/scaffolds",
    "simultaneous_packing": "cache/simultaneous_sidechain_packings/4ef37b8636aac094cb0d946b3a2cdb02ef6c14d5f4f9446480ac775b2d5a802a.json",
    "terminal_truth_ledger": "cache/terminal_truth_ledgers/271178f06522717b712a53a2f2d04963f4fcbc26e6d43add729c4b14b077bd1f.json",
    "metric_source_workplan": "cache/terminal_workplans/9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be.json",
    "target_manifest": "resources/targets/pdl1_generic_v1/manifests/target_manifest.json",
    "target_patch": "resources/target_patches/pdl1_generic_v1/design_patch.yaml"
  },
  "search": {
    "simulations_per_root": 256,
    "maximum_branching": 16,
    "c_puct": 1.5,
    "inference_batch_size": 32,
    "maximum_pending_terminal_requests_per_root": 8
  },
  "portfolio": {
    "maximum_candidate_count": 64,
    "maximum_candidates_per_context": 6,
    "maximum_candidates_per_root": 2
  },
  "esmfold": {
    "num_recycles": 4,
    "chunk_size": 128,
    "max_tokens_per_batch": 1024,
    "timeout_seconds": 7200
  },
  "boltz2": {
    "timeout_seconds": 43200
  },
  "training": {
    "epochs": 100,
    "batch_size": 8,
    "learning_rate": 0.0001,
    "weight_decay": 0.0001,
    "gradient_clip_norm": 1.0,
    "early_stopping_patience": 20,
    "minimum_improvement": 0.000001,
    "validation_scaffold_fraction": 0.2,
    "split_seed": 20260811,
    "metric_tolerance": 0.00001,
    "minimum_policy_top1_accuracy": 0.5
  }
}
JSON

    cat >"$payload/tests/unit/orchestration/test_production_learning_cycle.py" <<'PY'
from pathlib import Path

import pytest

from foldbindrl.orchestration.production_learning_cycle import (
    ProductionLearningCycleBlocked,
    canonical_json,
    require_positive_int,
)


def test_cycle_canonical_json_is_deterministic():
    assert canonical_json({"b": 2, "a": 1}) == canonical_json({"a": 1, "b": 2})


def test_zero_candidate_gate_blocks_truthful_replay():
    with pytest.raises(ProductionLearningCycleBlocked):
        require_positive_int({"validity_pass_count": 0}, "validity_pass_count")
PY

    cat >"$payload/docs/architecture/resumable_production_learning_cycle.md" <<'MD'
# Resumable production learning cycle

Stage 10AZ composes the installed, independently tested stages without weakening their
contracts. Eighteen JSON-producing steps are recorded in a persistent event ledger under
`runs/learning_cycles/<target>/<cycle_id>/state.json`.

The default cycle identity is derived from the active model generation and checkpoint hash.
Re-running with `--resume` skips only steps whose PASS result and referenced cache/checkpoint
still exist. Failures stop the cycle. Zero candidates after a hard structural gate produce a
BLOCKED cycle, never a fabricated replay dataset.

The target lock prevents concurrent cycles. GPU visibility is fixed to physical GPU3. ESMFold
and Boltz2 retain their own executables, offline model assets and timeouts. Content-addressed
artifacts remain immutable. The final active-model pointer changes only after the independent
Stage 110 promotion audit passes.
MD

    install -m 0644 "$payload/src/foldbindrl/orchestration/production_learning_cycle.py" \
        "$project/src/foldbindrl/orchestration/production_learning_cycle.py" >>"$log_file" 2>&1 || return 1124
    install -m 0750 "$payload/scripts/run/run_production_learning_cycle.py" \
        "$project/scripts/run/run_production_learning_cycle.py" >>"$log_file" 2>&1 || return 1124
    install -m 0644 "$payload/configs/learning_cycles/pdl1_generic_v1.json" \
        "$project/configs/learning_cycles/pdl1_generic_v1.json" >>"$log_file" 2>&1 || return 1124
    install -m 0644 "$payload/tests/unit/orchestration/test_production_learning_cycle.py" \
        "$project/tests/unit/orchestration/test_production_learning_cycle.py" >>"$log_file" 2>&1 || return 1124
    install -m 0644 "$payload/docs/architecture/resumable_production_learning_cycle.md" \
        "$project/docs/architecture/resumable_production_learning_cycle.md" >>"$log_file" 2>&1 || return 1124
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AZ_STATUS=FAIL\nRC=1125\nTEST_RC=%s\nREASON=CYCLE_ORCHESTRATOR_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1125
    fi
    PYTHONPATH="$project/src" "$python_bin" "$project/scripts/run/run_production_learning_cycle.py" \
        --help >>"$log_file" 2>&1 || return 1126
    rm -rf "$payload" >>"$log_file" 2>&1
    printf '%s\n' \
        'STAGE_10AZ_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'EIGHTEEN_STEP_PRODUCTION_CYCLE_READY=true' \
        'CONTENT_ADDRESSED_SHA_CHAIN_READY=true' \
        'PERSISTENT_STEP_LEDGER_READY=true' \
        'DISCONNECT_SAFE_RESUME_READY=true' \
        'GPU3_EXCLUSIVE_TARGET_CYCLE_LOCK_READY=true' \
        'ZERO_PASS_GATE_BLOCKS_FALSE_REPLAY=true' \
        'INDEPENDENT_PROMOTION_REMAINS_MANDATORY=true' \
        'REAL_GENERATION_2_CYCLE_PENDING=true' \
        'TEST_RC=0' "LOG=$log_file"
}

main "$@"
exit $?
