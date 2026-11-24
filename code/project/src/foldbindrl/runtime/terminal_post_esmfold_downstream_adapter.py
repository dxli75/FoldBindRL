"""Authority-bound post-ESMFold terminal handoff adapter.

R41 binds the *boundary* between resident ESMFold PDB artifacts and the frozen
historical post-ESMFold file/artifact chain.  It intentionally does not execute
the historical script yet.

The R40_R1 runtime-binding authority proved:

* no safe single monolithic downstream callable exists;
* ``cache_interleaved_zero_pass_terminal_evaluations.py::main`` must not be
  imported/called as a runtime primitive;
* the correct compatibility mode is
  ``EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER``;
* resident PDB artifacts can enter the existing frozen downstream chain without
  re-running ESMFold.

This module therefore validates resident artifacts, preserves provenance, and
builds a deterministic nonexecuting handoff plan.  A later stage must bind the
exact legacy file/artifact invocation before the first real terminal smoke.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.runtime.terminal_esmfold_resident_bridge import (
    TerminalESMFoldResidentArtifact,
)


RUNTIME_BINDING_CONTRACT = "controlled-terminal-only-runtime-binding-contract-v1"
BINDING_MODE = "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER"
HANDOFF_PLAN_CONTRACT = "terminal-post-esmfold-nonexecuting-handoff-plan-v1"


class TerminalPostESMFoldDownstreamError(RuntimeError):
    pass


@dataclass(frozen=True)
class TerminalPostESMFoldRuntimeBinding:
    authority_sha256: str
    primary_downstream_source: str
    primary_downstream_source_sha256: str
    binding_mode: str
    primary_downstream_main_import_forbidden: bool
    real_terminal_execution_allowed_yet: bool
    first_real_smoke_allowed_yet: bool


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _sha256_text(value: str) -> str:
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def _validate_sha256(value: str, *, field: str) -> str:
    if not isinstance(value, str) or len(value) != 64:
        raise TerminalPostESMFoldDownstreamError(
            f"{field} must be a SHA256 hex string"
        )
    try:
        int(value, 16)
    except ValueError as exc:
        raise TerminalPostESMFoldDownstreamError(
            f"{field} must be a SHA256 hex string"
        ) from exc
    return value


def load_terminal_post_esmfold_runtime_binding_authority(
    path: Path,
    *,
    expected_sha256: str,
    project_root: Path,
) -> TerminalPostESMFoldRuntimeBinding:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="runtime_binding_authority_sha256",
    )
    path = Path(path)
    project_root = Path(project_root).resolve()

    if not path.is_file():
        raise TerminalPostESMFoldDownstreamError(
            f"runtime binding authority does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority SHA256 mismatch"
        )

    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority JSON is invalid"
        ) from exc

    if not isinstance(document, Mapping):
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority root must be a mapping"
        )
    if document.get("contract") != RUNTIME_BINDING_CONTRACT:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority contract mismatch"
        )
    if document.get("thin_downstream_adapter_required") is not True:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority does not require the thin adapter"
        )
    if document.get("thin_downstream_adapter_binding_mode") != BINDING_MODE:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding mode mismatch"
        )
    if document.get("single_existing_downstream_runner_ready") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "authority unexpectedly claims a monolithic downstream runner"
        )
    if document.get("primary_downstream_main_import_forbidden") is not True:
        raise TerminalPostESMFoldDownstreamError(
            "authority does not forbid importing/calling the historical main()"
        )
    if document.get("real_terminal_execution_allowed_yet") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority already allows real execution"
        )
    if document.get("first_real_smoke_allowed_yet") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "runtime binding authority already allows the real smoke"
        )

    source_rel = document.get("primary_downstream_source")
    source_sha = document.get("primary_downstream_source_sha256")
    if not isinstance(source_rel, str) or not source_rel:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source path is invalid"
        )
    _validate_sha256(
        source_sha,
        field="primary_downstream_source_sha256",
    )

    source_path = (project_root / source_rel).resolve()
    try:
        source_path.relative_to(project_root)
    except ValueError as exc:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source escapes project root"
        ) from exc

    if not source_path.is_file():
        raise TerminalPostESMFoldDownstreamError(
            f"primary downstream source does not exist: {source_path}"
        )
    if _sha256_file(source_path) != source_sha:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source SHA256 mismatch"
        )

    return TerminalPostESMFoldRuntimeBinding(
        authority_sha256=expected_sha256,
        primary_downstream_source=source_rel,
        primary_downstream_source_sha256=source_sha,
        binding_mode=BINDING_MODE,
        primary_downstream_main_import_forbidden=True,
        real_terminal_execution_allowed_yet=False,
        first_real_smoke_allowed_yet=False,
    )


class TerminalPostESMFoldDownstreamAdapter:
    """Validate resident PDB artifacts and build a no-execution handoff plan."""

    def __init__(
        self,
        *,
        project_root: Path,
        runtime_binding_authority_path: Path,
        runtime_binding_authority_sha256: str,
    ) -> None:
        self._project_root = Path(project_root).resolve()
        self._binding = load_terminal_post_esmfold_runtime_binding_authority(
            runtime_binding_authority_path,
            expected_sha256=runtime_binding_authority_sha256,
            project_root=self._project_root,
        )

    @property
    def binding(self) -> TerminalPostESMFoldRuntimeBinding:
        return self._binding

    def build_nonexecuting_handoff_plan(
        self,
        artifacts: Sequence[TerminalESMFoldResidentArtifact],
        workplan: Mapping[str, Any],
        *,
        expected_external_output_root: Path,
    ) -> dict[str, Any]:
        artifacts = list(artifacts)
        if not artifacts:
            raise TerminalPostESMFoldDownstreamError(
                "post-ESMFold handoff requires at least one resident artifact"
            )
        if not isinstance(workplan, Mapping):
            raise TerminalPostESMFoldDownstreamError(
                "terminal workplan must be a mapping"
            )

        raw_candidates = workplan.get("candidates")
        if not isinstance(raw_candidates, list) or not raw_candidates:
            raise TerminalPostESMFoldDownstreamError(
                "terminal workplan candidates must be a non-empty list"
            )

        candidates: dict[str, str] = {}
        for index, raw in enumerate(raw_candidates):
            if not isinstance(raw, Mapping):
                raise TerminalPostESMFoldDownstreamError(
                    f"candidate[{index}] must be a mapping"
                )
            terminal_key = raw.get("terminal_key")
            sequence = raw.get("sequence")
            if not isinstance(terminal_key, str) or not terminal_key:
                raise TerminalPostESMFoldDownstreamError(
                    f"candidate[{index}] terminal_key invalid"
                )
            if not isinstance(sequence, str) or not sequence:
                raise TerminalPostESMFoldDownstreamError(
                    f"candidate[{index}] sequence invalid"
                )
            sequence = sequence.strip().upper()
            if terminal_key in candidates:
                raise TerminalPostESMFoldDownstreamError(
                    f"duplicate terminal_key in workplan: {terminal_key}"
                )
            candidates[terminal_key] = sequence

        expected_root = Path(expected_external_output_root).resolve()
        seen_ids = set()
        composition_shas = set()
        records = []

        for artifact in artifacts:
            record_id = artifact.record_id
            if record_id in seen_ids:
                raise TerminalPostESMFoldDownstreamError(
                    f"duplicate resident artifact record_id: {record_id}"
                )
            seen_ids.add(record_id)

            sequence = candidates.get(record_id)
            if sequence is None:
                raise TerminalPostESMFoldDownstreamError(
                    f"resident artifact not present in workplan: {record_id}"
                )

            expected_sequence_sha = _sha256_text(sequence)
            if artifact.sequence_sha256 != expected_sequence_sha:
                raise TerminalPostESMFoldDownstreamError(
                    f"sequence SHA mismatch for {record_id}"
                )

            _validate_sha256(
                artifact.microbatch_composition_sha256,
                field=f"{record_id}.microbatch_composition_sha256",
            )
            composition_shas.add(
                artifact.microbatch_composition_sha256
            )

            pdb_path = Path(artifact.pdb_path).resolve()
            try:
                pdb_path.relative_to(expected_root)
            except ValueError as exc:
                raise TerminalPostESMFoldDownstreamError(
                    f"PDB path escapes expected external output root: {pdb_path}"
                ) from exc

            if not pdb_path.is_file():
                raise TerminalPostESMFoldDownstreamError(
                    f"resident PDB does not exist: {pdb_path}"
                )
            if _sha256_file(pdb_path) != artifact.pdb_sha256:
                raise TerminalPostESMFoldDownstreamError(
                    f"resident PDB SHA mismatch: {pdb_path}"
                )
            if pdb_path.stat().st_size != artifact.pdb_size_bytes:
                raise TerminalPostESMFoldDownstreamError(
                    f"resident PDB size mismatch: {pdb_path}"
                )

            records.append({
                "terminal_key": record_id,
                "sequence_sha256": artifact.sequence_sha256,
                "microbatch_composition_sha256":
                    artifact.microbatch_composition_sha256,
                "pdb_path": str(pdb_path),
                "pdb_sha256": artifact.pdb_sha256,
                "pdb_size_bytes": artifact.pdb_size_bytes,
            })

        if len(composition_shas) != 1:
            raise TerminalPostESMFoldDownstreamError(
                "all artifacts in one handoff must share one microbatch "
                "composition fingerprint"
            )

        return {
            "contract": HANDOFF_PLAN_CONTRACT,
            "status": "PASS",
            "mode": "NONEXECUTING_FILE_ARTIFACT_HANDOFF",
            "runtime_binding_authority_sha256":
                self._binding.authority_sha256,
            "binding_mode": self._binding.binding_mode,
            "primary_downstream_source":
                self._binding.primary_downstream_source,
            "primary_downstream_source_sha256":
                self._binding.primary_downstream_source_sha256,
            "primary_downstream_main_import_forbidden": True,
            "record_count": len(records),
            "record_ids": [record["terminal_key"] for record in records],
            "microbatch_composition_sha256":
                next(iter(composition_shas)),
            "expected_external_output_root": str(expected_root),
            "records": records,
            "legacy_file_artifact_invocation_bound": False,
            "real_terminal_execution_allowed": False,
            "first_real_smoke_allowed": False,
            "next_required_binding":
                "exact legacy file/artifact invocation and static terminal "
                "dependencies before first controlled real smoke",
        }


# ---------------------------------------------------------------------------
# R43: exact legacy file/artifact invocation planning.  This remains
# nonexecuting; no subprocess call is introduced here.
# ---------------------------------------------------------------------------

LEGACY_INVOCATION_CONTRACT = (
    "controlled-terminal-only-legacy-file-artifact-invocation-authority-v1"
)
LEGACY_INVOCATION_PLAN_CONTRACT = (
    "terminal-post-esmfold-legacy-invocation-plan-v1"
)
_EXPECTED_REQUIRED_LEGACY_OPTIONS = frozenset(
    {
        "--expected-candidate-count",
        "--interface-evidence-artifact",
        "--monomer-gate-artifact",
        "--portfolio-artifact",
        "--project-root",
        "--validity-gate-artifact",
    }
)


@dataclass(frozen=True)
class TerminalLegacyInvocationBinding:
    authority_sha256: str
    primary_downstream_source: str
    primary_downstream_source_sha256: str
    required_options: tuple[str, ...]
    all_options: tuple[str, ...]
    cli_contract: tuple[Mapping[str, Any], ...]
    static_terminal_dependencies_ready: bool
    real_terminal_execution_allowed_yet: bool
    first_real_smoke_allowed_yet: bool


def load_terminal_legacy_invocation_authority(
    path: Path,
    *,
    expected_sha256: str,
    project_root: Path,
) -> TerminalLegacyInvocationBinding:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="legacy_invocation_authority_sha256",
    )
    path = Path(path)
    project_root = Path(project_root).resolve()

    if not path.is_file():
        raise TerminalPostESMFoldDownstreamError(
            f"legacy invocation authority does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise TerminalPostESMFoldDownstreamError(
            "legacy invocation authority SHA256 mismatch"
        )

    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise TerminalPostESMFoldDownstreamError(
            "legacy invocation authority JSON is invalid"
        ) from exc

    if not isinstance(document, Mapping):
        raise TerminalPostESMFoldDownstreamError(
            "legacy invocation authority root must be a mapping"
        )
    if document.get("contract") != LEGACY_INVOCATION_CONTRACT:
        raise TerminalPostESMFoldDownstreamError(
            "legacy invocation authority contract mismatch"
        )
    if document.get("legacy_invocation_mode") != (
        "EXACT_SCRIPT_FILE_ARTIFACT_CONTRACT"
    ):
        raise TerminalPostESMFoldDownstreamError(
            "legacy invocation authority mode mismatch"
        )
    if document.get("primary_downstream_main_import_forbidden") is not True:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority does not forbid importing historical main()"
        )
    if document.get("static_terminal_dependencies_ready") is not True:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority static dependencies are not ready"
        )
    if document.get("legacy_file_artifact_invocation_bound_yet") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority unexpectedly claims invocation is already bound"
        )
    if document.get("real_terminal_execution_allowed_yet") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority already allows real terminal execution"
        )
    if document.get("first_real_smoke_allowed_yet") is not False:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority already allows first real smoke"
        )
    if document.get("post_esmfold_direct_esmfold_rerun_count") != 0:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority would re-run ESMFold downstream"
        )

    required_options = tuple(document.get("required_options") or ())
    if set(required_options) != _EXPECTED_REQUIRED_LEGACY_OPTIONS:
        raise TerminalPostESMFoldDownstreamError(
            "legacy required option set differs from frozen R42 contract"
        )

    cli_contract = document.get("cli_contract")
    if not isinstance(cli_contract, list) or not cli_contract:
        raise TerminalPostESMFoldDownstreamError(
            "legacy CLI contract is missing"
        )

    argument_resolution = document.get("argument_resolution")
    if not isinstance(argument_resolution, list):
        raise TerminalPostESMFoldDownstreamError(
            "legacy argument resolution is missing"
        )

    unresolved_required = [
        record
        for record in argument_resolution
        if isinstance(record, Mapping)
        and record.get("required") is True
        and record.get("resolved") is not True
    ]
    if unresolved_required:
        raise TerminalPostESMFoldDownstreamError(
            "legacy authority contains unresolved required arguments"
        )

    source_rel = document.get("primary_downstream_source")
    source_sha = document.get("primary_downstream_source_sha256")
    if not isinstance(source_rel, str) or not source_rel:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source path invalid"
        )
    _validate_sha256(
        source_sha,
        field="primary_downstream_source_sha256",
    )

    source_path = (project_root / source_rel).resolve()
    try:
        source_path.relative_to(project_root)
    except ValueError as exc:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source escapes project root"
        ) from exc

    if not source_path.is_file():
        raise TerminalPostESMFoldDownstreamError(
            f"primary downstream source missing: {source_path}"
        )
    if _sha256_file(source_path) != source_sha:
        raise TerminalPostESMFoldDownstreamError(
            "primary downstream source SHA256 mismatch"
        )

    return TerminalLegacyInvocationBinding(
        authority_sha256=expected_sha256,
        primary_downstream_source=source_rel,
        primary_downstream_source_sha256=source_sha,
        required_options=required_options,
        all_options=tuple(document.get("all_options") or ()),
        cli_contract=tuple(
            record
            for record in cli_contract
            if isinstance(record, Mapping)
        ),
        static_terminal_dependencies_ready=True,
        real_terminal_execution_allowed_yet=False,
        first_real_smoke_allowed_yet=False,
    )


class TerminalLegacyInvocationPlanner:
    """Build the exact historical evaluator argv without executing it."""

    def __init__(
        self,
        *,
        project_root: Path,
        legacy_invocation_authority_path: Path,
        legacy_invocation_authority_sha256: str,
        python_executable: Path,
    ) -> None:
        self._project_root = Path(project_root).resolve()
        self._python_executable = Path(python_executable).resolve()

        if not self._python_executable.is_file():
            raise TerminalPostESMFoldDownstreamError(
                f"python executable does not exist: {self._python_executable}"
            )

        self._binding = load_terminal_legacy_invocation_authority(
            legacy_invocation_authority_path,
            expected_sha256=legacy_invocation_authority_sha256,
            project_root=self._project_root,
        )

    @property
    def binding(self) -> TerminalLegacyInvocationBinding:
        return self._binding

    def build_nonexecuting_invocation_plan(
        self,
        handoff_plan: Mapping[str, Any],
        *,
        portfolio_artifact: Path,
        monomer_gate_artifact: Path,
        validity_gate_artifact: Path,
        interface_evidence_artifact: Path,
        optional_argument_values: Mapping[str, str] | None = None,
    ) -> dict[str, Any]:
        if not isinstance(handoff_plan, Mapping):
            raise TerminalPostESMFoldDownstreamError(
                "handoff_plan must be a mapping"
            )
        if handoff_plan.get("status") != "PASS":
            raise TerminalPostESMFoldDownstreamError(
                "handoff_plan must have PASS status"
            )
        if handoff_plan.get("mode") != "NONEXECUTING_FILE_ARTIFACT_HANDOFF":
            raise TerminalPostESMFoldDownstreamError(
                "legacy invocation requires the R41 nonexecuting handoff mode"
            )
        if handoff_plan.get("legacy_file_artifact_invocation_bound") is not False:
            raise TerminalPostESMFoldDownstreamError(
                "handoff plan unexpectedly claims legacy invocation already bound"
            )
        if handoff_plan.get("real_terminal_execution_allowed") is not False:
            raise TerminalPostESMFoldDownstreamError(
                "handoff plan unexpectedly allows real execution"
            )

        record_count = handoff_plan.get("record_count")
        if not isinstance(record_count, int) or record_count <= 0:
            raise TerminalPostESMFoldDownstreamError(
                "handoff record_count must be a positive integer"
            )

        dynamic_paths = {
            "--portfolio-artifact": Path(portfolio_artifact).resolve(),
            "--monomer-gate-artifact": Path(monomer_gate_artifact).resolve(),
            "--validity-gate-artifact": Path(validity_gate_artifact).resolve(),
            "--interface-evidence-artifact":
                Path(interface_evidence_artifact).resolve(),
        }
        for option, path in dynamic_paths.items():
            if not path.is_file():
                raise TerminalPostESMFoldDownstreamError(
                    f"{option} file does not exist: {path}"
                )

        values: dict[str, str] = {
            "--project-root": str(self._project_root),
            "--expected-candidate-count": str(record_count),
            **{
                option: str(path)
                for option, path in dynamic_paths.items()
            },
        }

        optional_argument_values = dict(
            optional_argument_values or {}
        )
        unknown_optional = set(optional_argument_values) - set(
            self._binding.all_options
        )
        if unknown_optional:
            raise TerminalPostESMFoldDownstreamError(
                "unknown optional legacy arguments: "
                + repr(sorted(unknown_optional))
            )
        forbidden_optional_override = set(optional_argument_values).intersection(
            self._binding.required_options
        )
        if forbidden_optional_override:
            raise TerminalPostESMFoldDownstreamError(
                "required legacy arguments cannot be overridden through "
                "optional_argument_values"
            )

        values.update(
            {
                option: str(value)
                for option, value in optional_argument_values.items()
            }
        )

        primary_source = (
            self._project_root
            / self._binding.primary_downstream_source
        ).resolve()

        argv = [
            str(self._python_executable),
            str(primary_source),
        ]
        emitted_options = []

        for record in self._binding.cli_contract:
            options = record.get("options")
            if not isinstance(options, list) or not options:
                continue
            long_options = [
                option
                for option in options
                if isinstance(option, str)
                and option.startswith("--")
            ]
            option = long_options[0] if long_options else options[0]
            if option not in values:
                continue

            argv.extend([option, values[option]])
            emitted_options.append(option)

        missing_required = set(self._binding.required_options) - set(
            emitted_options
        )
        if missing_required:
            raise TerminalPostESMFoldDownstreamError(
                "failed to emit required legacy arguments: "
                + repr(sorted(missing_required))
            )

        return {
            "contract": LEGACY_INVOCATION_PLAN_CONTRACT,
            "status": "PASS",
            "mode": "NONEXECUTING_EXACT_LEGACY_ARGV_PLAN",
            "legacy_invocation_authority_sha256":
                self._binding.authority_sha256,
            "primary_downstream_source":
                self._binding.primary_downstream_source,
            "primary_downstream_source_sha256":
                self._binding.primary_downstream_source_sha256,
            "python_executable": str(self._python_executable),
            "record_count": record_count,
            "required_options": list(self._binding.required_options),
            "emitted_options": emitted_options,
            "argv": argv,
            "static_terminal_dependencies_bound": True,
            "legacy_file_artifact_invocation_contract_bound": True,
            "legacy_file_artifact_invocation_executed": False,
            "dynamic_artifact_producers_bound": False,
            "real_terminal_execution_allowed": False,
            "first_real_smoke_allowed": False,
        }
