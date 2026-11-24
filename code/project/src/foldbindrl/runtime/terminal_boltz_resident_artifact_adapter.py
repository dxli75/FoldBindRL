"""Convert run-scoped resident Boltz outputs to the frozen run-artifact contract."""

from __future__ import annotations

import hashlib
import json
import statistics
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
    sha256_file,
)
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

PROTOCOL = "BOLTZ_RESIDENT_JSONL_V1"
REQUEST_PLAN_CONTRACT = "terminal-boltz-resident-request-plan-v1"
ARTIFACT_ADAPTER_CONTRACT = "terminal-boltz-resident-artifact-adapter-v1"


class TerminalBoltzResidentArtifactError(RuntimeError):
    pass


@dataclass(frozen=True)
class TerminalBoltzResidentRequestPlan:
    contract: str
    workplan_path: Path
    workplan_sha256: str
    target_id: str
    runtime_policy: Boltz2RuntimePolicy
    runtime_policy_fingerprint: str
    offline_asset_fingerprint: str
    runtime_request_keys: tuple[str, ...]
    cached_runtime_request_keys: tuple[str, ...]
    pending_records: tuple[dict[str, Any], ...]
    tasks_by_runtime_key: Mapping[str, Mapping[str, Any]]


@dataclass(frozen=True)
class TerminalBoltzResidentRunArtifact:
    contract: str
    path: Path
    sha256: str
    record_count: int
    runtime_policy_fingerprint: str
    offline_asset_fingerprint: str
    resident_worker_pid: int | None
    resident_worker_instance_id: str | None
    resident_worker_request_index: int | None


def _confidence_summary(value: Mapping[str, Any]) -> dict[str, float]:
    keys = (
        "confidence_score",
        "ptm",
        "iptm",
        "protein_iptm",
        "complex_plddt",
        "complex_iplddt",
    )
    missing = [
        key for key in keys
        if not isinstance(value.get(key), (int, float))
    ]
    if missing:
        raise TerminalBoltzResidentArtifactError(
            f"Boltz confidence JSON lacks numeric fields: {missing}"
        )
    return {key: float(value[key]) for key in keys}


def _require_under(path: Path, root: Path, *, field: str) -> Path:
    value = path.resolve()
    root = root.resolve()
    try:
        value.relative_to(root)
    except ValueError as exc:
        raise TerminalBoltzResidentArtifactError(
            f"{field} escapes FoldBindRL_next: {value}"
        ) from exc
    return value


def _assert_pristine_learning_state(workplan: Mapping[str, Any]) -> None:
    backup_keys = (
        "mcts_backup_count",
        "native_terminal_tree_backup_count",
    )
    present = [key for key in backup_keys if key in workplan]
    if not present:
        raise TerminalBoltzResidentArtifactError(
            "Boltz workplan lacks a terminal-backup audit field"
        )
    try:
        backups = [int(workplan[key]) for key in present]
        replay = int(workplan.get("rl_replay_record_count", -1))
    except (TypeError, ValueError) as exc:
        raise TerminalBoltzResidentArtifactError(
            "Boltz workplan learning-state audit is not integral"
        ) from exc
    if any(value != 0 for value in backups) or replay != 0:
        raise TerminalBoltzResidentArtifactError(
            "Boltz workplan already contains learning state"
        )


class TerminalBoltzResidentArtifactAdapter:
    """Prepare resident requests and materialize the existing Boltz run schema."""

    def __init__(
        self,
        *,
        project_root: Path,
        boltz_cache: Path,
        physical_gpu_id: int = 3,
        expected_boltz_version: str = "2.2.1",
    ) -> None:
        self.project_root = Path(project_root).resolve()
        self.boltz_cache = _require_under(
            Path(boltz_cache),
            self.project_root,
            field="Boltz cache",
        )
        expected = (self.project_root / "cache" / "boltz2").resolve()
        if self.boltz_cache != expected:
            raise TerminalBoltzResidentArtifactError(
                "Boltz cache must be FoldBindRL_next/cache/boltz2"
            )
        self.physical_gpu_id = int(physical_gpu_id)
        self.expected_boltz_version = expected_boltz_version
        self.store = Boltz2EvidenceStore(self.project_root)

    def _runtime_policy(
        self,
        tasks: Sequence[Mapping[str, Any]],
    ) -> tuple[Boltz2RuntimePolicy, dict[str, Any]]:
        if not tasks:
            raise TerminalBoltzResidentArtifactError(
                "Boltz resident workplan contains no tasks"
            )
        assets = audit_boltz2_offline_assets(self.boltz_cache)
        first = tasks[0]
        policy = Boltz2RuntimePolicy(
            provider_id=str(first["provider_id"]),
            model_version=str(first["model_version"]),
            installed_boltz_version=self.expected_boltz_version,
            base_config_fingerprint=str(first["config_fingerprint"]),
            recycling_steps=int(first["recycling_steps"]),
            sampling_steps=int(first["sampling_steps"]),
            diffusion_samples=int(first["diffusion_samples"]),
            offline_asset_fingerprint=assets["offline_asset_fingerprint"],
            mols_archive_sha256=assets["mols_archive_sha256"],
            structure_checkpoint_sha256=assets[
                "structure_checkpoint_sha256"
            ],
            affinity_checkpoint_sha256=assets[
                "affinity_checkpoint_sha256"
            ],
            mols_inventory_sha256=assets["mols_inventory_sha256"],
        )
        policy.validate()

        for task in tasks:
            if (
                task["provider_id"] != policy.provider_id
                or task["model_version"] != policy.model_version
                or task["config_fingerprint"] != policy.base_config_fingerprint
                or int(task["recycling_steps"]) != policy.recycling_steps
                or int(task["sampling_steps"]) != policy.sampling_steps
                or int(task["diffusion_samples"]) != policy.diffusion_samples
            ):
                raise TerminalBoltzResidentArtifactError(
                    "Boltz workplan tasks have different runtime configurations"
                )
        return policy, assets

    def build_request_plan(
        self,
        workplan_artifact: Path,
        *,
        expected_workplan_sha256: str | None = None,
    ) -> TerminalBoltzResidentRequestPlan:
        try:
            workplan_path, workplan = load_content_addressed(
                workplan_artifact,
                "boltz2-complex-execution-workplan-v1",
            )
        except Exception as exc:
            raise TerminalBoltzResidentArtifactError(
                f"Boltz workplan load failed: {exc}"
            ) from exc

        if (
            expected_workplan_sha256 is not None
            and workplan_path.stem != expected_workplan_sha256
        ):
            raise TerminalBoltzResidentArtifactError(
                "Boltz workplan SHA256 differs from expected authority"
            )
        _assert_pristine_learning_state(workplan)

        raw_tasks = workplan.get("tasks")
        if not isinstance(raw_tasks, list):
            raise TerminalBoltzResidentArtifactError(
                "Boltz workplan tasks must be a list"
            )
        tasks = sorted(raw_tasks, key=lambda item: str(item["task_id"]))
        if not tasks or len(tasks) != int(workplan.get("task_count", -1)):
            raise TerminalBoltzResidentArtifactError(
                "Boltz workplan task inventory differs"
            )

        policy, assets = self._runtime_policy(tasks)
        runtime_fingerprint = policy.fingerprint

        runtime_keys: list[str] = []
        cached: list[str] = []
        pending: list[dict[str, Any]] = []
        task_map: dict[str, Mapping[str, Any]] = {}

        for task in tasks:
            key = runtime_request_key(
                str(task["request_cache_key"]),
                runtime_fingerprint,
            )
            if key in task_map:
                raise TerminalBoltzResidentArtifactError(
                    "Boltz runtime request key duplicated"
                )
            task_map[key] = task
            runtime_keys.append(key)

            if self.store.load(key) is not None:
                cached.append(key)
                continue

            yaml_bytes = boltz_yaml(
                str(task["receptor_resource"]["sequence"]),
                str(task["binder_resource"]["sequence"]),
            )
            pending.append(
                {
                    "record_id": key,
                    "input_yaml": yaml_bytes.decode("utf-8"),
                    "input_yaml_sha256": hashlib.sha256(
                        yaml_bytes
                    ).hexdigest(),
                }
            )

        return TerminalBoltzResidentRequestPlan(
            contract=REQUEST_PLAN_CONTRACT,
            workplan_path=workplan_path,
            workplan_sha256=workplan_path.stem,
            target_id=str(workplan["target_id"]),
            runtime_policy=policy,
            runtime_policy_fingerprint=runtime_fingerprint,
            offline_asset_fingerprint=assets[
                "offline_asset_fingerprint"
            ],
            runtime_request_keys=tuple(sorted(runtime_keys)),
            cached_runtime_request_keys=tuple(sorted(cached)),
            pending_records=tuple(pending),
            tasks_by_runtime_key=task_map,
        )

    def materialize_run_artifact(
        self,
        plan: TerminalBoltzResidentRequestPlan,
        worker_response: Mapping[str, Any] | None,
        *,
        write: bool = True,
    ) -> TerminalBoltzResidentRunArtifact:
        if plan.contract != REQUEST_PLAN_CONTRACT:
            raise TerminalBoltzResidentArtifactError(
                "resident request plan contract mismatch"
            )

        pending_keys = {
            str(record["record_id"])
            for record in plan.pending_records
        }
        worker_pid: int | None = None
        worker_instance_id: str | None = None
        worker_request_index: int | None = None
        model_load_count = 0

        response_records: dict[str, Mapping[str, Any]] = {}

        if pending_keys:
            if not isinstance(worker_response, Mapping):
                raise TerminalBoltzResidentArtifactError(
                    "resident worker response is required for pending tasks"
                )
            if (
                worker_response.get("protocol") != PROTOCOL
                or worker_response.get("op") != "predict_result"
                or worker_response.get("status") != "PASS"
            ):
                raise TerminalBoltzResidentArtifactError(
                    "resident worker response contract/status differs"
                )
            if (
                worker_response.get("runtime_policy_fingerprint")
                != plan.runtime_policy_fingerprint
            ):
                raise TerminalBoltzResidentArtifactError(
                    "worker runtime policy fingerprint differs"
                )
            if (
                worker_response.get("offline_asset_fingerprint")
                != plan.offline_asset_fingerprint
            ):
                raise TerminalBoltzResidentArtifactError(
                    "worker offline asset fingerprint differs"
                )
            model_load_count = int(
                worker_response.get("model_load_count", 0)
            )
            if model_load_count != 1:
                raise TerminalBoltzResidentArtifactError(
                    "resident worker did not retain exactly one model load"
                )
            worker_pid = int(worker_response["pid"])
            worker_instance_id = str(
                worker_response["worker_instance_id"]
            )
            worker_request_index = int(
                worker_response.get("predict_request_count", 0)
            )

            rows = worker_response.get("records")
            if not isinstance(rows, list):
                raise TerminalBoltzResidentArtifactError(
                    "resident worker result inventory missing"
                )
            for row in rows:
                if not isinstance(row, Mapping):
                    raise TerminalBoltzResidentArtifactError(
                        "resident worker result row must be a mapping"
                    )
                key = str(row.get("record_id", ""))
                if key in response_records:
                    raise TerminalBoltzResidentArtifactError(
                        "resident worker result identity duplicated"
                    )
                response_records[key] = row
            if set(response_records) != pending_keys:
                raise TerminalBoltzResidentArtifactError(
                    "resident worker result inventory differs from pending tasks"
                )
        elif worker_response is not None:
            raise TerminalBoltzResidentArtifactError(
                "worker response supplied although all tasks are cache hits"
            )

        for key in sorted(pending_keys):
            task = plan.tasks_by_runtime_key[key]
            row = response_records[key]
            structure = _require_under(
                Path(str(row["structure_path"])),
                self.project_root,
                field="resident structure output",
            )
            confidence_path = _require_under(
                Path(str(row["confidence_path"])),
                self.project_root,
                field="resident confidence output",
            )
            if not structure.is_file() or not confidence_path.is_file():
                raise TerminalBoltzResidentArtifactError(
                    "resident Boltz output file is missing"
                )
            if sha256_file(structure) != row.get("structure_sha256"):
                raise TerminalBoltzResidentArtifactError(
                    "resident structure SHA256 differs"
                )
            if sha256_file(confidence_path) != row.get(
                "confidence_sha256"
            ):
                raise TerminalBoltzResidentArtifactError(
                    "resident confidence SHA256 differs"
                )
            confidence = json.loads(
                confidence_path.read_text(encoding="utf-8")
            )
            if not isinstance(confidence, Mapping):
                raise TerminalBoltzResidentArtifactError(
                    "resident confidence JSON is not an object"
                )

            expected_yaml = boltz_yaml(
                str(task["receptor_resource"]["sequence"]),
                str(task["binder_resource"]["sequence"]),
            )
            expected_yaml_sha = hashlib.sha256(expected_yaml).hexdigest()
            if row.get("input_yaml_sha256") != expected_yaml_sha:
                raise TerminalBoltzResidentArtifactError(
                    "resident input YAML SHA256 differs"
                )

            self.store.store(
                runtime_key=key,
                source_structure=structure,
                confidence=confidence,
                document={
                    "contract": BOLTZ2_EVIDENCE_CONTRACT,
                    "runtime_request_key": key,
                    "base_request_cache_key": task["request_cache_key"],
                    "runtime_policy_fingerprint":
                        plan.runtime_policy_fingerprint,
                    "runtime_policy": plan.runtime_policy.__dict__,
                    "target_id": plan.target_id,
                    "root_ids": task["root_ids"],
                    "receptor_sha256":
                        task["receptor_resource"]["sha256"],
                    "receptor_chain_id": "A",
                    "receptor_sequence_length": int(
                        task["receptor_resource"]["sequence_length"]
                    ),
                    "binder_chain_id": "B",
                    "binder_sequence":
                        task["binder_resource"]["sequence"],
                    "binder_sequence_length": int(
                        task["binder_resource"]["sequence_length"]
                    ),
                    "input_yaml_sha256": expected_yaml_sha,
                    "confidence_summary":
                        _confidence_summary(confidence),
                    "real_model_called": True,
                    "prediction_status": "COMPLETE",
                    "resident_runtime_contract":
                        ARTIFACT_ADAPTER_CONTRACT,
                    "resident_worker_pid": worker_pid,
                    "resident_worker_instance_id": worker_instance_id,
                    "resident_worker_request_index":
                        worker_request_index,
                    "resident_model_load_count": model_load_count,
                },
            )

        records = []
        for key in plan.runtime_request_keys:
            record = self.store.load(key)
            if record is None:
                raise TerminalBoltzResidentArtifactError(
                    f"Boltz evidence record missing after resident run: {key}"
                )
            records.append(record)

        confidence_scores = [
            float(record["confidence_summary"]["confidence_score"])
            for record in records
        ]
        run_document = {
            "contract": BOLTZ2_RUN_CONTRACT,
            "target_id": plan.target_id,
            "boltz2_workplan_sha256": plan.workplan_sha256,
            "runtime_policy_fingerprint":
                plan.runtime_policy_fingerprint,
            "runtime_policy": plan.runtime_policy.__dict__,
            "offline_asset_fingerprint":
                plan.offline_asset_fingerprint,
            "boltz_cache_root": str(self.boltz_cache),
            "physical_gpu_id": self.physical_gpu_id,
            "selected_task_count": len(plan.runtime_request_keys),
            "total_workplan_task_count": len(plan.runtime_request_keys),
            "cache_hit_count_before_execution":
                len(plan.cached_runtime_request_keys),
            "prediction_request_count_executed": len(pending_keys),
            "verified_record_count": len(records),
            "model_process_count": 1 if pending_keys else 0,
            "real_boltz_called": bool(pending_keys),
            "runtime_request_keys":
                list(plan.runtime_request_keys),
            "confidence_score_count": len(confidence_scores),
            "confidence_score_minimum": min(confidence_scores),
            "confidence_score_median":
                statistics.median(confidence_scores),
            "confidence_score_maximum": max(confidence_scores),
            "execution_scope": "FULL",
            "complex_prediction_stage_status": "COMPLETE",
            "complex_evaluation_status": "PENDING",
            "mcts_backup_count": 0,
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "execution_mode":
                "RUN_SCOPED_RESIDENT_BOLTZ_INPROCESS_V1",
            "resident_worker_pid": worker_pid,
            "resident_worker_instance_id": worker_instance_id,
            "resident_worker_request_index": worker_request_index,
            "resident_model_load_count": model_load_count,
        }

        if not write:
            raise TerminalBoltzResidentArtifactError(
                "current-run Boltz artifact adapter requires write=True"
            )
        try:
            path, digest, verified = write_boltz2_run(
                self.project_root,
                run_document,
            )
        except Boltz2CLIError as exc:
            raise TerminalBoltzResidentArtifactError(str(exc)) from exc
        if not verified or sha256_file(path) != digest:
            raise TerminalBoltzResidentArtifactError(
                "resident Boltz run artifact roundtrip verification failed"
            )

        return TerminalBoltzResidentRunArtifact(
            contract=ARTIFACT_ADAPTER_CONTRACT,
            path=path,
            sha256=digest,
            record_count=len(records),
            runtime_policy_fingerprint=
                plan.runtime_policy_fingerprint,
            offline_asset_fingerprint=
                plan.offline_asset_fingerprint,
            resident_worker_pid=worker_pid,
            resident_worker_instance_id=worker_instance_id,
            resident_worker_request_index=worker_request_index,
        )
