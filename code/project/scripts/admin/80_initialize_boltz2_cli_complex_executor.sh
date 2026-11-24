#!/usr/bin/env bash
# FoldBindRL_next Stage 10AA: real Boltz 2.2.1 CLI complex executor on GPU3.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/80_initialize_boltz2_cli_complex_executor.log"
    local payload="${log_root}/foldbindrl_stage10aa_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10AA_STATUS=FAIL\nRC=801\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 801
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AA_STATUS=FAIL\nRC=802\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 802
    fi
    if [ ! -f "$project/src/foldbindrl/workers/boltz2_complex.py" ]; then
        printf 'STAGE_10AA_STATUS=FAIL\nRC=803\nREASON=STAGE_10Z_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 803
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AA_STATUS=FAIL\nRC=804\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 804
    fi
    mkdir -p "$payload/src/foldbindrl/workers" "$payload/scripts/run" \
        "$payload/tests/unit/workers" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 804

    cat >"$payload/src/foldbindrl/workers/boltz2_cli_complex.py" <<'PY'
"""Runtime-bound, cache-first Boltz2 CLI complex evidence."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file


BOLTZ2_RUNTIME_CONTRACT = "boltz2-cli-runtime-policy-v1"
BOLTZ2_EVIDENCE_CONTRACT = "boltz2-complex-prediction-evidence-v1"
BOLTZ2_RUN_CONTRACT = "boltz2-complex-batch-run-v1"


class Boltz2CLIError(ValueError):
    pass


@dataclass(frozen=True)
class Boltz2RuntimePolicy:
    provider_id: str
    model_version: str
    installed_boltz_version: str
    base_config_fingerprint: str
    recycling_steps: int
    sampling_steps: int
    diffusion_samples: int
    input_schema_version: int = 1
    output_format: str = "mmcif"
    msa_policy: str = "EXPLICIT_EMPTY_BOTH_CHAINS"
    use_msa_server: bool = False
    max_parallel_samples: int = 1
    random_seed: int = 42
    step_scale: float = 1.5
    use_potentials: bool = False
    affinity_property_requested: bool = False

    def validate(self) -> None:
        if self.provider_id != "boltz2-cli-complex-v1" or self.model_version != "boltz2":
            raise Boltz2CLIError("Boltz provider or model identity differs")
        if self.installed_boltz_version != "2.2.1":
            raise Boltz2CLIError("this executor is frozen to installed Boltz 2.2.1")
        if len(self.base_config_fingerprint) != 64:
            raise Boltz2CLIError("base Boltz configuration fingerprint is invalid")
        if min(self.recycling_steps, self.sampling_steps, self.diffusion_samples) < 1:
            raise Boltz2CLIError("Boltz sampling configuration must be positive")
        if self.input_schema_version != 1 or self.output_format != "mmcif":
            raise Boltz2CLIError("Boltz input schema or output format differs")
        if self.msa_policy != "EXPLICIT_EMPTY_BOTH_CHAINS" or self.use_msa_server:
            raise Boltz2CLIError("this stage permits only explicit offline empty-MSA inference")
        if self.max_parallel_samples != 1 or self.random_seed < 0 \
                or self.step_scale != 1.5 or self.use_potentials:
            raise Boltz2CLIError("Boltz parallelism or random seed differs")
        if self.affinity_property_requested:
            raise Boltz2CLIError("affinity-property prediction is outside this structural stage")

    @property
    def fingerprint(self) -> str:
        self.validate()
        core = {"contract": BOLTZ2_RUNTIME_CONTRACT, **asdict(self)}
        return hashlib.sha256(canonical(core)).hexdigest()


def runtime_request_key(base_request_key: str, runtime_fingerprint: str) -> str:
    if len(base_request_key) != 64 or len(runtime_fingerprint) != 64:
        raise Boltz2CLIError("base request key or runtime fingerprint is invalid")
    return hashlib.sha256(canonical({
        "contract": "boltz2-runtime-request-key-v1",
        "base_request_key": base_request_key,
        "runtime_fingerprint": runtime_fingerprint,
    })).hexdigest()


def boltz_yaml(receptor_sequence: str, binder_sequence: str) -> bytes:
    allowed = set("ACDEFGHIKLMNPQRSTVWY")
    if not receptor_sequence or not binder_sequence \
            or set(receptor_sequence) - allowed or set(binder_sequence) - allowed:
        raise Boltz2CLIError("Boltz protein sequence contains unsupported residues")
    text = (
        "version: 1\n"
        "sequences:\n"
        "  - protein:\n"
        "      id: A\n"
        f"      sequence: {receptor_sequence}\n"
        "      msa: empty\n"
        "  - protein:\n"
        "      id: B\n"
        f"      sequence: {binder_sequence}\n"
        "      msa: empty\n"
    )
    return text.encode("utf-8")


class Boltz2EvidenceStore:
    def __init__(self, project_root: str | Path) -> None:
        self.project_root = Path(project_root).resolve()
        cache = self.project_root / "cache"
        self.record_root = cache / "boltz2_complex_predictions"
        self.structure_root = cache / "boltz2_complex_structures"
        self.confidence_root = cache / "boltz2_complex_confidence"

    def _paths(self, key: str) -> tuple[Path, Path, Path]:
        if len(key) != 64:
            raise Boltz2CLIError("runtime request key is invalid")
        return (
            self.record_root / f"{key}.json",
            self.structure_root / f"{key}.cif",
            self.confidence_root / f"{key}.json",
        )

    @staticmethod
    def _atomic_bytes(path: Path, payload: bytes) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        if path.exists():
            if path.read_bytes() != payload:
                raise Boltz2CLIError(f"content-addressed collision: {path}")
            return
        temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, path)

    def store(
        self,
        *,
        runtime_key: str,
        source_structure: str | Path,
        confidence: Mapping[str, Any],
        document: Mapping[str, Any],
    ) -> dict[str, Any]:
        record_path, structure_path, confidence_path = self._paths(runtime_key)
        if document.get("contract") != BOLTZ2_EVIDENCE_CONTRACT \
                or document.get("runtime_request_key") != runtime_key:
            raise Boltz2CLIError("Boltz evidence contract or runtime key differs")
        structure_bytes = Path(source_structure).resolve().read_bytes()
        confidence_bytes = canonical(confidence)
        structure_sha = hashlib.sha256(structure_bytes).hexdigest()
        confidence_sha = hashlib.sha256(confidence_bytes).hexdigest()
        self._atomic_bytes(structure_path, structure_bytes)
        self._atomic_bytes(confidence_path, confidence_bytes)
        complete = {
            **document,
            "structure_path": str(structure_path.relative_to(self.project_root)),
            "structure_sha256": structure_sha,
            "confidence_path": str(confidence_path.relative_to(self.project_root)),
            "confidence_sha256": confidence_sha,
        }
        self._atomic_bytes(record_path, canonical(complete))
        loaded = self.load(runtime_key)
        if loaded is None:
            raise Boltz2CLIError("Boltz evidence roundtrip verification failed")
        return loaded

    def load(self, runtime_key: str) -> dict[str, Any] | None:
        record_path, structure_path, confidence_path = self._paths(runtime_key)
        if not record_path.is_file():
            return None
        try:
            document = json.loads(record_path.read_bytes())
        except (json.JSONDecodeError, OSError) as error:
            raise Boltz2CLIError(f"invalid cached Boltz evidence: {error}") from error
        if document.get("contract") != BOLTZ2_EVIDENCE_CONTRACT \
                or document.get("runtime_request_key") != runtime_key:
            raise Boltz2CLIError("cached Boltz evidence identity differs")
        if not structure_path.is_file() or not confidence_path.is_file() \
                or sha256_file(structure_path) != document.get("structure_sha256") \
                or sha256_file(confidence_path) != document.get("confidence_sha256"):
            raise Boltz2CLIError("cached Boltz evidence payload hash differs")
        return document


def write_boltz2_run(
    project_root: str | Path, document: Mapping[str, Any],
) -> tuple[Path, str, bool]:
    if document.get("contract") != BOLTZ2_RUN_CONTRACT:
        raise Boltz2CLIError("unsupported Boltz2 run contract")
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = Path(project_root).resolve() / "cache" / "boltz2_complex_runs"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise Boltz2CLIError("content-addressed Boltz2 run collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest
PY

    cat >"$payload/scripts/run/run_boltz2_complex_workplan.py" <<'PY'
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
            "--step_scale", "--seed", "--model", "--override",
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
PY

    cat >"$payload/tests/unit/workers/test_boltz2_cli_complex.py" <<'PY'
import json

from foldbindrl.workers.boltz2_cli_complex import (
    Boltz2EvidenceStore,
    Boltz2RuntimePolicy,
    boltz_yaml,
    runtime_request_key,
)


def _policy():
    return Boltz2RuntimePolicy(
        provider_id="boltz2-cli-complex-v1",
        model_version="boltz2",
        installed_boltz_version="2.2.1",
        base_config_fingerprint="a" * 64,
        recycling_steps=3,
        sampling_steps=200,
        diffusion_samples=1,
    )


def test_runtime_identity_binds_msa_and_installed_version():
    policy = _policy()
    assert len(policy.fingerprint) == 64
    assert runtime_request_key("b" * 64, policy.fingerprint) != "b" * 64
    text = boltz_yaml("ACDE", "FGHI").decode()
    assert text.count("msa: empty") == 2
    assert "id: A" in text and "id: B" in text


def test_evidence_store_roundtrip_verifies_structure_and_confidence(tmp_path):
    policy = _policy()
    key = runtime_request_key("b" * 64, policy.fingerprint)
    source = tmp_path / "source.cif"
    source.write_text("data_test\n#\n", encoding="utf-8")
    store = Boltz2EvidenceStore(tmp_path)
    record = store.store(
        runtime_key=key,
        source_structure=source,
        confidence={"confidence_score": 0.75},
        document={
            "contract": "boltz2-complex-prediction-evidence-v1",
            "runtime_request_key": key,
            "base_request_cache_key": "b" * 64,
        },
    )
    assert record["structure_sha256"]
    assert store.load(key)["confidence_sha256"]


def test_runtime_policy_rejects_external_msa_server():
    value = _policy().__dict__.copy()
    value["use_msa_server"] = True
    try:
        Boltz2RuntimePolicy(**value).validate()
    except ValueError as error:
        assert "empty-MSA" in str(error)
    else:
        raise AssertionError("external MSA server was accepted")
PY

    cat >"$payload/docs/architecture/boltz2_cli_complex_executor.md" <<'MD'
# Boltz2 CLI complex executor

This stage converts the monomer-gated provider-neutral tasks into the installed
Boltz 2.2.1 YAML schema and performs real receptor–binder complex prediction.
Receptor chain A and binder chain B are submitted without an affinity property;
the output used here is structural mmCIF plus the native confidence JSON.

The MSA policy is explicit and provenance-bound. Both chains use `msa: empty`,
so the run is offline and never sends unpublished sequences to an external MSA
server. This single-sequence mode is reproducible but can be less accurate than
an appropriate precomputed MSA; it must therefore remain visible in every
runtime fingerprint and evidence record.

The runtime request key additionally binds installed Boltz version, input schema,
MSA policy, recycling/sampling settings, output format, and random seed. A pilot
run and the later full run safely share verified cache records. This stage does
not turn Boltz confidence into a biological reward, perform MCTS backup, or emit
RL replay; those belong to the complex-evaluation stage.
MD

    install -m 0644 "$payload/src/foldbindrl/workers/boltz2_cli_complex.py" \
        "$project/src/foldbindrl/workers/boltz2_cli_complex.py" >>"$log_file" 2>&1 || return 805
    install -m 0750 "$payload/scripts/run/run_boltz2_complex_workplan.py" \
        "$project/scripts/run/run_boltz2_complex_workplan.py" >>"$log_file" 2>&1 || return 805
    install -m 0644 "$payload/tests/unit/workers/test_boltz2_cli_complex.py" \
        "$project/tests/unit/workers/test_boltz2_cli_complex.py" >>"$log_file" 2>&1 || return 805
    install -m 0644 "$payload/docs/architecture/boltz2_cli_complex_executor.md" \
        "$project/docs/architecture/boltz2_cli_complex_executor.md" >>"$log_file" 2>&1 || return 805

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AA_STATUS=FAIL\nRC=806\nTEST_RC=%s\nREASON=BOLTZ2_EXECUTOR_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 806
    fi
    printf '%s\n' \
        'STAGE_10AA_STATUS=PASS' \
        'RC=0' \
        "PROJECT=$project" \
        "PYTHON=$python_bin" \
        'BOLTZ2_2_1_INPUT_SCHEMA_READY=true' \
        'OFFLINE_EMPTY_MSA_POLICY_BOUND=true' \
        'RUNTIME_CONFIGURATION_CACHE_IDENTITY_READY=true' \
        'GPU3_CACHE_FIRST_EXECUTOR_READY=true' \
        'PILOT_THEN_FULL_RESUME_READY=true' \
        'REAL_BOLTZ_INFERENCE_PENDING=true' \
        'COMPLEX_EVALUATION_PENDING=true' \
        'MCTS_BACKUP_COUNT=0' \
        'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" \
        "LOG=$log_file"
}

main "$@"
exit $?
