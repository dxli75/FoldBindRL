#!/usr/bin/env python3
"""Run cache-missing Boltz 2.2.1 complex tasks on one explicitly selected GPU."""

from __future__ import annotations

import argparse
import json
import os
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.workers.boltz2_cli_complex import (
    BOLTZ2_EVIDENCE_CONTRACT,
    BOLTZ2_RUN_CONTRACT,
    Boltz2CLIError,
    Boltz2EvidenceStore,
    Boltz2RuntimePolicy,
    audit_boltz2_offline_assets,
    boltz_yaml,
    runtime_request_key,
    write_boltz2_run,
)


def _assert_pristine_learning_state(workplan):
    backup_keys = ("mcts_backup_count", "native_terminal_tree_backup_count")
    present_keys = [key for key in backup_keys if key in workplan]
    if not present_keys:
        raise Boltz2CLIError("Boltz workplan lacks a terminal-backup audit field")
    try:
        backup_counts = [int(workplan[key]) for key in present_keys]
        replay_count = int(workplan.get("rl_replay_record_count", -1))
    except (TypeError, ValueError) as error:
        raise Boltz2CLIError("Boltz workplan learning-state audit is not integral") from error
    if any(value != 0 for value in backup_counts) or replay_count != 0:
        raise Boltz2CLIError("Boltz workplan already contains learning state")


def _confidence_summary(value):
    keys = (
        "confidence_score", "ptm", "iptm", "protein_iptm",
        "complex_plddt", "complex_iplddt",
    )
    missing = [key for key in keys if not isinstance(value.get(key), (int, float))]
    if missing:
        raise Boltz2CLIError(f"Boltz confidence JSON lacks numeric fields: {missing}")
    return {key: float(value[key]) for key in keys}


def _exact_output(root: Path, name: str) -> Path:
    values = list(root.glob(f"**/{name}"))
    if len(values) != 1:
        raise Boltz2CLIError(f"expected exactly one Boltz output named {name}; found {len(values)}")
    return values[0]


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--boltz-python", required=True, type=Path)
    parser.add_argument("--boltz-executable", required=True, type=Path)
    parser.add_argument("--boltz-cache", required=True, type=Path)
    parser.add_argument("--work-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--expected-boltz-version", default="2.2.1")
    parser.add_argument("--task-limit", type=int, default=0)
    parser.add_argument("--timeout", type=int, default=43200)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [v.strip() for v in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if v.strip()]
        if visible != [str(args.physical_gpu_id)]:
            raise Boltz2CLIError("CUDA_VISIBLE_DEVICES must expose exactly the requested physical GPU")
        if not args.boltz_python.is_file() or not os.access(args.boltz_python, os.X_OK) \
                or not args.boltz_executable.is_file() or not os.access(args.boltz_executable, os.X_OK):
            raise Boltz2CLIError("Boltz Python or executable is absent or not executable")
        if args.task_limit < 0 or args.timeout < 1:
            raise Boltz2CLIError("task limit or timeout is invalid")
        offline_assets = audit_boltz2_offline_assets(args.boltz_cache)
        os.environ["BOLTZ_CACHE"] = offline_assets["cache_root"]
        workplan_path, workplan = load_content_addressed(
            args.workplan, "boltz2-complex-execution-workplan-v1",
        )
        tasks = sorted(workplan.get("tasks", []), key=lambda item: str(item["task_id"]))
        if not tasks or len(tasks) != int(workplan.get("task_count", -1)):
            raise Boltz2CLIError("Boltz workplan task inventory differs")
        _assert_pristine_learning_state(workplan)
        if args.task_limit:
            tasks = tasks[:args.task_limit]
        first = tasks[0]
        policy = Boltz2RuntimePolicy(
            provider_id=str(first["provider_id"]),
            model_version=str(first["model_version"]),
            installed_boltz_version=args.expected_boltz_version,
            base_config_fingerprint=str(first["config_fingerprint"]),
            recycling_steps=int(first["recycling_steps"]),
            sampling_steps=int(first["sampling_steps"]),
            diffusion_samples=int(first["diffusion_samples"]),
            offline_asset_fingerprint=offline_assets["offline_asset_fingerprint"],
            mols_archive_sha256=offline_assets["mols_archive_sha256"],
            structure_checkpoint_sha256=offline_assets["structure_checkpoint_sha256"],
            affinity_checkpoint_sha256=offline_assets["affinity_checkpoint_sha256"],
            mols_inventory_sha256=offline_assets["mols_inventory_sha256"],
        )
        runtime_fingerprint = policy.fingerprint
        for task in tasks:
            if task["provider_id"] != policy.provider_id \
                    or task["model_version"] != policy.model_version \
                    or task["config_fingerprint"] != policy.base_config_fingerprint \
                    or int(task["recycling_steps"]) != policy.recycling_steps \
                    or int(task["sampling_steps"]) != policy.sampling_steps \
                    or int(task["diffusion_samples"]) != policy.diffusion_samples:
                raise Boltz2CLIError("Boltz task runtime configurations differ")
        environment = dict(os.environ)
        environment.pop("PYTHONPATH", None)
        version_probe = subprocess.run(
            [str(args.boltz_python), "-c", "import importlib.metadata as m; print(m.version('boltz'))"],
            capture_output=True, text=True, env=environment, timeout=60, check=False,
        )
        if version_probe.returncode != 0 or version_probe.stdout.strip() != args.expected_boltz_version:
            raise Boltz2CLIError("installed Boltz distribution version differs from 2.2.1")
        help_probe = subprocess.run(
            [str(args.boltz_executable), "predict", "--help"], capture_output=True,
            text=True, env=environment, timeout=60, check=False,
        )
        required_options = (
            "--out_dir", "--recycling_steps", "--sampling_steps", "--diffusion_samples",
            "--max_parallel_samples", "--output_format", "--accelerator", "--devices",
            "--step_scale", "--seed", "--model", "--cache", "--override",
        )
        help_text = help_probe.stdout + help_probe.stderr
        missing_options = [value for value in required_options if value not in help_text]
        if help_probe.returncode != 0 or missing_options:
            raise Boltz2CLIError(f"installed Boltz CLI options differ: {missing_options}")
        store = Boltz2EvidenceStore(args.project_root)
        task_rows = []
        cached_before = []
        pending = []
        for task in tasks:
            key = runtime_request_key(str(task["request_cache_key"]), runtime_fingerprint)
            row = {"task": task, "runtime_request_key": key}
            task_rows.append(row)
            if store.load(key) is None:
                pending.append(row)
            else:
                cached_before.append(row)
        args.work_root.mkdir(parents=True, exist_ok=True)
        execution_root = Path(tempfile.mkdtemp(
            prefix=f"boltz2.{workplan_path.stem[:12]}.", dir=str(args.work_root.resolve()),
        ))
        input_root = execution_root / "inputs"
        output_root = execution_root / "outputs"
        input_root.mkdir()
        output_root.mkdir()
        for row in pending:
            task = row["task"]
            (input_root / f"{row['runtime_request_key']}.yaml").write_bytes(boltz_yaml(
                str(task["receptor_resource"]["sequence"]),
                str(task["binder_resource"]["sequence"]),
            ))
        real_called = False
        model_process_count = 0
        if pending:
            command = [
                str(args.boltz_executable), "predict", str(input_root),
                "--out_dir", str(output_root),
                "--cache", offline_assets["cache_root"],
                "--recycling_steps", str(policy.recycling_steps),
                "--sampling_steps", str(policy.sampling_steps),
                "--diffusion_samples", str(policy.diffusion_samples),
                "--max_parallel_samples", str(policy.max_parallel_samples),
                "--step_scale", str(policy.step_scale),
                "--output_format", policy.output_format,
                "--accelerator", "gpu", "--devices", "1",
                "--seed", str(policy.random_seed), "--model", policy.model_version, "--override",
            ]
            cli_stdout = args.work_root / "boltz2_complex_cli.stdout"
            cli_stderr = args.work_root / "boltz2_complex_cli.stderr"
            with cli_stdout.open("w", encoding="utf-8") as stdout_handle, \
                    cli_stderr.open("w", encoding="utf-8") as stderr_handle:
                completed = subprocess.run(
                    command, stdout=stdout_handle, stderr=stderr_handle, text=True,
                    env=environment, timeout=args.timeout, check=False,
                )
            real_called = True
            model_process_count = 1
            if completed.returncode != 0:
                raise Boltz2CLIError(
                    f"boltz predict failed with return code {completed.returncode}; "
                    f"work directory preserved at {execution_root}"
                )
            for row in pending:
                task = row["task"]
                key = row["runtime_request_key"]
                structure = _exact_output(output_root, f"{key}_model_0.cif")
                confidence_path = _exact_output(output_root, f"confidence_{key}_model_0.json")
                confidence = json.loads(confidence_path.read_bytes())
                store.store(
                    runtime_key=key,
                    source_structure=structure,
                    confidence=confidence,
                    document={
                        "contract": BOLTZ2_EVIDENCE_CONTRACT,
                        "runtime_request_key": key,
                        "base_request_cache_key": task["request_cache_key"],
                        "runtime_policy_fingerprint": runtime_fingerprint,
                        "runtime_policy": policy.__dict__,
                        "target_id": workplan["target_id"],
                        "root_ids": task["root_ids"],
                        "receptor_sha256": task["receptor_resource"]["sha256"],
                        "receptor_chain_id": "A",
                        "receptor_sequence_length": task["receptor_resource"]["sequence_length"],
                        "binder_chain_id": "B",
                        "binder_sequence": task["binder_resource"]["sequence"],
                        "binder_sequence_length": task["binder_resource"]["sequence_length"],
                        "input_yaml_sha256": __import__("hashlib").sha256(boltz_yaml(
                            str(task["receptor_resource"]["sequence"]),
                            str(task["binder_resource"]["sequence"]),
                        )).hexdigest(),
                        "confidence_summary": _confidence_summary(confidence),
                        "real_model_called": True,
                        "prediction_status": "COMPLETE",
                    },
                )
        records = []
        for row in task_rows:
            record = store.load(row["runtime_request_key"])
            if record is None:
                raise Boltz2CLIError("post-execution Boltz cache verification failed")
            records.append(record)
        confidence_scores = [
            float(record["confidence_summary"]["confidence_score"])
            for record in records if "confidence_score" in record["confidence_summary"]
        ]
        run_complete = len(tasks) == int(workplan["task_count"])
        run_document = {
            "contract": BOLTZ2_RUN_CONTRACT,
            "target_id": workplan["target_id"],
            "boltz2_workplan_sha256": workplan_path.stem,
            "runtime_policy_fingerprint": runtime_fingerprint,
            "runtime_policy": policy.__dict__,
            "offline_asset_fingerprint": offline_assets["offline_asset_fingerprint"],
            "boltz_cache_root": offline_assets["cache_root"],
            "physical_gpu_id": args.physical_gpu_id,
            "selected_task_count": len(tasks),
            "total_workplan_task_count": int(workplan["task_count"]),
            "cache_hit_count_before_execution": len(cached_before),
            "prediction_request_count_executed": len(pending),
            "verified_record_count": len(records),
            "model_process_count": model_process_count,
            "real_boltz_called": real_called,
            "runtime_request_keys": sorted(row["runtime_request_key"] for row in task_rows),
            "confidence_score_count": len(confidence_scores),
            "confidence_score_minimum": min(confidence_scores) if confidence_scores else None,
            "confidence_score_median": statistics.median(confidence_scores) if confidence_scores else None,
            "confidence_score_maximum": max(confidence_scores) if confidence_scores else None,
            "execution_scope": "FULL" if run_complete else "PARTIAL_PILOT",
            "complex_prediction_stage_status": "COMPLETE" if run_complete else "PARTIAL",
            "complex_evaluation_status": "PENDING",
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        if args.write:
            cache_path, artifact_sha, verified = write_boltz2_run(args.project_root, run_document)
        else:
            cache_path, artifact_sha, verified = Path(""), "", False
        print(json.dumps({
            "status": "PASS",
            "target_id": run_document["target_id"],
            "boltz2_workplan_sha256": workplan_path.stem,
            "installed_boltz_version": policy.installed_boltz_version,
            "runtime_policy_fingerprint": runtime_fingerprint,
            "offline_asset_fingerprint": offline_assets["offline_asset_fingerprint"],
            "boltz_cache_root": offline_assets["cache_root"],
            "msa_policy": policy.msa_policy,
            "selected_task_count": len(tasks),
            "total_workplan_task_count": int(workplan["task_count"]),
            "cache_hit_count_before_execution": len(cached_before),
            "prediction_request_count_executed": len(pending),
            "verified_record_count": len(records),
            "real_boltz_called": real_called,
            "physical_gpu_id": args.physical_gpu_id,
            "execution_scope": run_document["execution_scope"],
            "complex_prediction_stage_status": run_document["complex_prediction_stage_status"],
            "complex_evaluation_status": "PENDING",
            "confidence_score_minimum": run_document["confidence_score_minimum"],
            "confidence_score_median": run_document["confidence_score_median"],
            "confidence_score_maximum": run_document["confidence_score_maximum"],
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if args.write else None,
            "work_directory": str(execution_root),
            "roundtrip_verified": verified,
        }, sort_keys=True))
        return 0
    except (Boltz2CLIError, KeyError, OSError, TypeError, ValueError,
            json.JSONDecodeError, subprocess.SubprocessError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
