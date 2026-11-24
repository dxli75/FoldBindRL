#!/usr/bin/env python3
"""Controlled terminal-only evaluation entrypoint.

R41 binds two runtime boundaries while keeping production execution disabled:

* a real run-scoped resident ESMFold client factory;
* an authority-bound post-ESMFold file/artifact handoff adapter.

The CLI remains ``--contract-probe-only``.  R41 does not start the resident
worker, does not run ESMFold, does not invoke the legacy post-ESMFold script, and
does not begin terminal evaluation.  A later audit must bind the exact legacy
file/artifact invocation before the first controlled real terminal-only smoke.

This module contains no MCTS, native backup, training, promotion, registry,
replay, or learning-cycle orchestration.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Mapping, Sequence

from foldbindrl.runtime.esmfold_resident_worker_client import (
    ESMFoldResidentWorkerClient,
    ESMFoldResidentWorkerConfig,
)
from foldbindrl.runtime.esmfold_run_scoped_adapter import (
    RunScopedESMFoldAdapter,
)
from foldbindrl.runtime.terminal_esmfold_resident_bridge import (
    TerminalESMFoldResidentArtifact,
    TerminalESMFoldResidentBridge,
    load_terminal_esmfold_resident_binding_authority,
    normalize_workplan_records,
)
from foldbindrl.runtime.terminal_post_esmfold_downstream_adapter import (
    TerminalPostESMFoldDownstreamAdapter,
    load_terminal_post_esmfold_runtime_binding_authority,
)


ENTRYPOINT_CONTRACT = "controlled-terminal-only-entrypoint-contract-v1"


class ControlledTerminalOnlyError(RuntimeError):
    pass


@dataclass(frozen=True)
class ControlledTerminalOnlyProbeConfig:
    project: Path
    terminal_workplan_path: Path
    terminal_workplan_sha256: str
    binding_authority_path: Path
    binding_authority_sha256: str
    entrypoint_contract_authority_path: Path
    entrypoint_contract_authority_sha256: str
    runtime_binding_authority_path: Path
    runtime_binding_authority_sha256: str
    esmfold_resident_worker_authority_path: Path
    esmfold_resident_worker_authority_sha256: str
    external_output_root: Path


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _validate_sha256(value: str, *, field: str) -> str:
    if not isinstance(value, str) or len(value) != 64:
        raise ControlledTerminalOnlyError(
            f"{field} must be a SHA256 hex string"
        )
    try:
        int(value, 16)
    except ValueError as exc:
        raise ControlledTerminalOnlyError(
            f"{field} must be a SHA256 hex string"
        ) from exc
    return value


def _load_json_object(path: Path, *, field: str) -> dict[str, Any]:
    if not path.is_file():
        raise ControlledTerminalOnlyError(
            f"{field} does not exist: {path}"
        )
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise ControlledTerminalOnlyError(
            f"{field} is not valid JSON: {path}"
        ) from exc
    if not isinstance(value, dict):
        raise ControlledTerminalOnlyError(
            f"{field} root must be a JSON object"
        )
    return value


def load_controlled_terminal_only_entrypoint_contract_authority(
    path: Path,
    *,
    expected_sha256: str,
) -> dict[str, Any]:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="entrypoint_contract_authority_sha256",
    )
    path = Path(path)
    if not path.is_file():
        raise ControlledTerminalOnlyError(
            f"entrypoint contract authority does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise ControlledTerminalOnlyError(
            "entrypoint contract authority SHA256 mismatch"
        )

    document = _load_json_object(
        path,
        field="entrypoint contract authority",
    )

    if document.get("contract") != ENTRYPOINT_CONTRACT:
        raise ControlledTerminalOnlyError(
            "entrypoint contract authority contract mismatch"
        )
    if document.get("production_execution_allowed_yet") is not False:
        raise ControlledTerminalOnlyError(
            "R41 requires a non-executing entrypoint authority"
        )
    if document.get(
        "dedicated_r39_tests_required_before_execution"
    ) is not True:
        raise ControlledTerminalOnlyError(
            "entrypoint authority does not preserve dedicated entrypoint tests"
        )
    if document.get("learning_cycle_config_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows learning-cycle config"
        )
    if document.get("whole_learning_cycle_config_required") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly requires whole-cycle config"
        )
    if document.get("implicit_config_inheritance_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows implicit config"
        )
    if document.get("checkpoint_change_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows checkpoint changes"
        )
    if document.get("native_backup_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows native backup"
        )
    if document.get("training_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows training"
        )
    if document.get("promotion_allowed") is not False:
        raise ControlledTerminalOnlyError(
            "entrypoint authority unexpectedly allows promotion"
        )

    return document


def _validate_worker_authority(
    path: Path,
    *,
    expected_sha256: str,
) -> dict[str, Any]:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="esmfold_resident_worker_authority_sha256",
    )
    path = Path(path)
    if not path.is_file():
        raise ControlledTerminalOnlyError(
            f"ESMFold worker authority does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise ControlledTerminalOnlyError(
            "ESMFold worker authority SHA256 mismatch"
        )
    document = _load_json_object(
        path,
        field="ESMFold worker authority",
    )
    if document.get("contract") != "esmfold-resident-worker-authority-v3":
        raise ControlledTerminalOnlyError(
            "ESMFold worker authority contract mismatch"
        )
    if document.get("protocol") != "ESMFOLD_RESIDENT_JSONL_V1":
        raise ControlledTerminalOnlyError(
            "ESMFold worker protocol mismatch"
        )
    return document


def _load_terminal_workplan(
    path: Path,
    *,
    expected_sha256: str,
) -> dict[str, Any]:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="terminal_workplan_sha256",
    )
    path = Path(path)
    if not path.is_file():
        raise ControlledTerminalOnlyError(
            f"terminal workplan does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise ControlledTerminalOnlyError(
            "terminal workplan SHA256 mismatch"
        )
    return _load_json_object(
        path,
        field="terminal workplan",
    )


def build_run_scoped_resident_esmfold_adapter(
    worker_config: ESMFoldResidentWorkerConfig,
) -> RunScopedESMFoldAdapter:
    """Bind the exact owned resident client without starting it yet."""

    return RunScopedESMFoldAdapter(
        backend_factory=lambda: ESMFoldResidentWorkerClient(
            worker_config
        ).start(),
        predictor=lambda client, records: client.predict_records(records),
        cleanup=lambda client: client.close(),
        healthcheck=lambda client: client.health(),
    )


def build_post_esmfold_downstream_adapter(
    *,
    project: Path,
    runtime_binding_authority_path: Path,
    runtime_binding_authority_sha256: str,
) -> TerminalPostESMFoldDownstreamAdapter:
    """Bind the R40_R1 nonexecuting post-ESMFold compatibility boundary."""

    return TerminalPostESMFoldDownstreamAdapter(
        project_root=project,
        runtime_binding_authority_path=runtime_binding_authority_path,
        runtime_binding_authority_sha256=runtime_binding_authority_sha256,
    )


def build_nonexecuting_terminal_only_plan(
    config: ControlledTerminalOnlyProbeConfig,
) -> dict[str, Any]:
    """Validate frozen authorities and build a no-write, no-model plan."""

    project = config.project.resolve()

    entrypoint_authority = (
        load_controlled_terminal_only_entrypoint_contract_authority(
            config.entrypoint_contract_authority_path,
            expected_sha256=config.entrypoint_contract_authority_sha256,
        )
    )

    binding = load_terminal_esmfold_resident_binding_authority(
        config.binding_authority_path,
        expected_sha256=config.binding_authority_sha256,
    )

    runtime_binding = load_terminal_post_esmfold_runtime_binding_authority(
        config.runtime_binding_authority_path,
        expected_sha256=config.runtime_binding_authority_sha256,
        project_root=project,
    )

    _validate_worker_authority(
        config.esmfold_resident_worker_authority_path,
        expected_sha256=config.esmfold_resident_worker_authority_sha256,
    )

    if (
        entrypoint_authority.get(
            "corrected_binding_authority_sha256"
        )
        != config.binding_authority_sha256
    ):
        raise ControlledTerminalOnlyError(
            "entrypoint authority and binding authority SHA disagree"
        )
    if (
        entrypoint_authority.get(
            "esmfold_resident_worker_authority_sha256"
        )
        != config.esmfold_resident_worker_authority_sha256
    ):
        raise ControlledTerminalOnlyError(
            "entrypoint authority and ESMFold worker authority SHA disagree"
        )

    workplan = _load_terminal_workplan(
        config.terminal_workplan_path,
        expected_sha256=config.terminal_workplan_sha256,
    )

    records = normalize_workplan_records(
        workplan,
        binding=binding,
        project_root=project,
        external_output_root=config.external_output_root,
    )

    if not records:
        raise ControlledTerminalOnlyError(
            "terminal workplan normalized to zero records"
        )

    return {
        "status": "PASS",
        "mode": "NONEXECUTING_CONTRACT_PROBE",
        "production_execution_allowed": False,
        "record_count": len(records),
        "record_ids": [record.record_id for record in records],
        "sequence_sha256": [
            hashlib.sha256(record.sequence.encode("utf-8")).hexdigest()
            for record in records
        ],
        "pdb_paths": [str(record.pdb_path) for record in records],
        "external_output_root": str(config.external_output_root),
        "binding_authority_sha256": config.binding_authority_sha256,
        "entrypoint_contract_authority_sha256":
            config.entrypoint_contract_authority_sha256,
        "runtime_binding_authority_sha256":
            config.runtime_binding_authority_sha256,
        "runtime_binding_mode": runtime_binding.binding_mode,
        "primary_downstream_source":
            runtime_binding.primary_downstream_source,
        "primary_downstream_main_import_forbidden":
            runtime_binding.primary_downstream_main_import_forbidden,
        "esmfold_resident_worker_authority_sha256":
            config.esmfold_resident_worker_authority_sha256,
        "resident_client_factory_bound": True,
        "post_esmfold_downstream_adapter_bound": True,
        "legacy_file_artifact_invocation_bound": False,
        "gpu_used": False,
        "esmfold_model_loaded": False,
        "esmfold_inference_executed": False,
        "terminal_evaluation_started": False,
    }


def _run_injected_nonproduction_contract_test(
    *,
    config: ControlledTerminalOnlyProbeConfig,
    adapter: Any,
    downstream_runner: Callable[
        [Sequence[TerminalESMFoldResidentArtifact], Mapping[str, Any]],
        Any,
    ],
    nonproduction_test_only: bool,
) -> dict[str, Any]:
    """Exercise resident bridge ordering with injected fakes only."""

    if nonproduction_test_only is not True:
        raise ControlledTerminalOnlyError(
            "injected orchestration is restricted to nonproduction tests"
        )

    plan = build_nonexecuting_terminal_only_plan(config)

    binding = load_terminal_esmfold_resident_binding_authority(
        config.binding_authority_path,
        expected_sha256=config.binding_authority_sha256,
    )
    workplan = _load_terminal_workplan(
        config.terminal_workplan_path,
        expected_sha256=config.terminal_workplan_sha256,
    )

    bridge = TerminalESMFoldResidentBridge(
        adapter=adapter,
        authority_sha256=config.esmfold_resident_worker_authority_sha256,
    )
    artifacts = bridge.evaluate_workplan(
        workplan,
        binding=binding,
        project_root=config.project,
        external_output_root=config.external_output_root,
    )

    downstream_result = downstream_runner(
        artifacts,
        workplan,
    )

    return {
        "status": "PASS",
        "mode": "INJECTED_NONPRODUCTION_TEST_ONLY",
        "record_count": plan["record_count"],
        "artifact_count": len(artifacts),
        "record_ids": [artifact.record_id for artifact in artifacts],
        "downstream_result": downstream_result,
        "production_execution_allowed": False,
    }


def _run_bound_nonproduction_handoff_contract_test(
    *,
    config: ControlledTerminalOnlyProbeConfig,
    adapter: Any,
    nonproduction_test_only: bool,
) -> dict[str, Any]:
    """Exercise the real R41 downstream adapter with a fake resident backend."""

    if nonproduction_test_only is not True:
        raise ControlledTerminalOnlyError(
            "bound handoff orchestration is restricted to nonproduction tests"
        )

    binding = load_terminal_esmfold_resident_binding_authority(
        config.binding_authority_path,
        expected_sha256=config.binding_authority_sha256,
    )
    workplan = _load_terminal_workplan(
        config.terminal_workplan_path,
        expected_sha256=config.terminal_workplan_sha256,
    )

    bridge = TerminalESMFoldResidentBridge(
        adapter=adapter,
        authority_sha256=config.esmfold_resident_worker_authority_sha256,
    )
    artifacts = bridge.evaluate_workplan(
        workplan,
        binding=binding,
        project_root=config.project,
        external_output_root=config.external_output_root,
    )

    downstream_adapter = build_post_esmfold_downstream_adapter(
        project=config.project,
        runtime_binding_authority_path=
            config.runtime_binding_authority_path,
        runtime_binding_authority_sha256=
            config.runtime_binding_authority_sha256,
    )
    handoff = downstream_adapter.build_nonexecuting_handoff_plan(
        artifacts,
        workplan,
        expected_external_output_root=config.external_output_root,
    )

    return {
        "status": "PASS",
        "mode": "BOUND_NONPRODUCTION_HANDOFF_TEST_ONLY",
        "record_count": len(artifacts),
        "handoff": handoff,
        "production_execution_allowed": False,
    }



def build_legacy_file_artifact_invocation_planner(
    *,
    project: Path,
    legacy_invocation_authority_path: Path,
    legacy_invocation_authority_sha256: str,
    python_executable: Path,
):
    # Bind R42's exact legacy argv/static-dependency contract without executing it.
    from foldbindrl.runtime.terminal_post_esmfold_downstream_adapter import (
        TerminalLegacyInvocationPlanner,
    )

    return TerminalLegacyInvocationPlanner(
        project_root=project,
        legacy_invocation_authority_path=legacy_invocation_authority_path,
        legacy_invocation_authority_sha256=legacy_invocation_authority_sha256,
        python_executable=python_executable,
    )

def build_dynamic_artifact_provenance_planner(
    *,
    project: Path,
    authority_path: Path,
    authority_sha256: str,
    workplan_path: Path,
    workplan_sha256: str,
):
    # Bind R44_R5 immutable/current provenance without executing producers.
    from foldbindrl.runtime.terminal_dynamic_artifact_provenance import (
        TerminalDynamicArtifactProvenancePlanner,
    )

    return TerminalDynamicArtifactProvenancePlanner(
        project_root=project,
        authority_path=authority_path,
        authority_sha256=authority_sha256,
        workplan_path=workplan_path,
        workplan_sha256=workplan_sha256,
    )


# R46_R6_RUN_SCOPED_RESIDENT_BOLTZ_BINDING_V1
from contextlib import contextmanager as _r46_contextmanager
from pathlib import Path as _R46Path


def build_run_scoped_resident_boltz_worker_config(
    *,
    project,
    boltz_python,
    boltz_cache,
    base_config_fingerprint,
    recycling_steps,
    sampling_steps,
    diffusion_samples,
    physical_gpu_id=3,
    output_root=None,
    stderr_log=None,
):
    """Build the frozen run-scoped resident Boltz worker configuration."""
    from foldbindrl.runtime.boltz_resident_worker_client import (
        BoltzResidentWorkerConfig,
    )

    project_root = _R46Path(project).resolve()
    cache_root = _R46Path(boltz_cache).resolve()
    expected_cache = (project_root / "cache" / "boltz2").resolve()
    if cache_root != expected_cache:
        raise ValueError(
            "resident Boltz cache must be FoldBindRL_next/cache/boltz2"
        )

    worker_script = (
        project_root
        / "scripts"
        / "workers"
        / "boltz_resident_jsonl_worker.py"
    )
    return BoltzResidentWorkerConfig(
        project=project_root,
        boltz_python=_R46Path(boltz_python).resolve(),
        worker_script=worker_script,
        boltz_cache=cache_root,
        base_config_fingerprint=str(base_config_fingerprint),
        recycling_steps=int(recycling_steps),
        sampling_steps=int(sampling_steps),
        diffusion_samples=int(diffusion_samples),
        gpu_physical=str(physical_gpu_id),
        output_root=(
            None if output_root is None else _R46Path(output_root).resolve()
        ),
        stderr_log=(
            None if stderr_log is None else _R46Path(stderr_log).resolve()
        ),
    )


def build_run_scoped_resident_boltz_client(
    worker_config,
    *,
    client_factory=None,
):
    """Construct but do not implicitly execute an owned resident Boltz client."""
    if client_factory is None:
        from foldbindrl.runtime.boltz_resident_worker_client import (
            BoltzResidentWorkerClient,
        )
        client_factory = BoltzResidentWorkerClient
    return client_factory(worker_config)


@_r46_contextmanager
def owned_run_scoped_resident_boltz_client(
    worker_config,
    *,
    client_factory=None,
):
    """Start exactly one owned client and close it in the run-level finalizer."""
    client = build_run_scoped_resident_boltz_client(
        worker_config,
        client_factory=client_factory,
    )
    try:
        yield client.start()
    finally:
        client.close()


def build_terminal_boltz_resident_artifact_adapter(
    *,
    project,
    boltz_cache,
    physical_gpu_id=3,
    adapter_factory=None,
):
    """Build the current-run artifact adapter without invoking Boltz."""
    if adapter_factory is None:
        from foldbindrl.runtime.terminal_boltz_resident_artifact_adapter import (
            TerminalBoltzResidentArtifactAdapter,
        )
        adapter_factory = TerminalBoltzResidentArtifactAdapter
    return adapter_factory(
        project_root=_R46Path(project).resolve(),
        boltz_cache=_R46Path(boltz_cache).resolve(),
        physical_gpu_id=int(physical_gpu_id),
    )

def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Controlled terminal-only evaluation entrypoint. "
            "R41 binds resident-client/downstream-adapter boundaries but "
            "production execution remains disabled."
        )
    )
    parser.add_argument("--project", required=True)
    parser.add_argument("--terminal-workplan", required=True)
    parser.add_argument("--terminal-workplan-sha256", required=True)
    parser.add_argument("--binding-authority", required=True)
    parser.add_argument("--binding-authority-sha256", required=True)
    parser.add_argument("--entrypoint-contract-authority", required=True)
    parser.add_argument("--entrypoint-contract-authority-sha256", required=True)
    parser.add_argument("--runtime-binding-authority", required=True)
    parser.add_argument("--runtime-binding-authority-sha256", required=True)
    parser.add_argument("--esmfold-resident-worker-authority", required=True)
    parser.add_argument("--esmfold-resident-worker-authority-sha256", required=True)
    parser.add_argument("--external-output-root", required=True)
    parser.add_argument(
        "--contract-probe-only",
        action="store_true",
        help="Validate and print the nonexecuting terminal-only plan.",
    )
    parser.add_argument(
        "--output-json",
        required=False,
        help="Optional path for the nonexecuting probe JSON.",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)

    if args.contract_probe_only is not True:
        parser.error(
            "R41 production execution is disabled; use --contract-probe-only"
        )

    config = ControlledTerminalOnlyProbeConfig(
        project=Path(args.project),
        terminal_workplan_path=Path(args.terminal_workplan),
        terminal_workplan_sha256=args.terminal_workplan_sha256,
        binding_authority_path=Path(args.binding_authority),
        binding_authority_sha256=args.binding_authority_sha256,
        entrypoint_contract_authority_path=Path(
            args.entrypoint_contract_authority
        ),
        entrypoint_contract_authority_sha256=(
            args.entrypoint_contract_authority_sha256
        ),
        runtime_binding_authority_path=Path(
            args.runtime_binding_authority
        ),
        runtime_binding_authority_sha256=(
            args.runtime_binding_authority_sha256
        ),
        esmfold_resident_worker_authority_path=Path(
            args.esmfold_resident_worker_authority
        ),
        esmfold_resident_worker_authority_sha256=(
            args.esmfold_resident_worker_authority_sha256
        ),
        external_output_root=Path(args.external_output_root),
    )

    result = build_nonexecuting_terminal_only_plan(config)
    rendered = json.dumps(
        result,
        indent=2,
        sort_keys=True,
    ) + "\n"

    if args.output_json:
        output = Path(args.output_json)
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_text(rendered, encoding="utf-8")
    else:
        print(rendered, end="")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
