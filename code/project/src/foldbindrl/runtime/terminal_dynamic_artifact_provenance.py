"""Nonexecuting runtime binding for the frozen terminal dynamic-artifact provenance.

R45 binds immutable/current provenance and exact producer source contracts.
It deliberately does not execute ESMFold, Boltz, monomer, interface, validity,
or the final terminal evaluator.

Current-run ESMFold and Boltz result artifacts remain explicit runtime roles.
They must be bound by a later execution-contract audit before the first real
terminal-only smoke.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence


DYNAMIC_PROVENANCE_CONTRACT = (
    "controlled-terminal-only-dynamic-artifact-provenance-authority-v2"
)
DYNAMIC_BINDING_PLAN_CONTRACT = (
    "controlled-terminal-only-dynamic-artifact-binding-plan-v1"
)


class TerminalDynamicArtifactProvenanceError(RuntimeError):
    pass


@dataclass(frozen=True)
class TerminalDynamicArtifactProvenanceBinding:
    authority_sha256: str
    workplan_sha256: str
    context_artifact: Path
    context_artifact_sha256: str
    scaffold_root: Path
    scaffold_structure_count: int
    scaffold_manifest_sha256: str
    selected_producers: Mapping[str, Mapping[str, Any]]
    producer_required_input_resolution: Mapping[str, Mapping[str, Any]]


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _validate_sha256(value: str, *, field: str) -> str:
    if not isinstance(value, str) or len(value) != 64:
        raise TerminalDynamicArtifactProvenanceError(
            f"{field} must be a SHA256 hex string"
        )
    try:
        int(value, 16)
    except ValueError as exc:
        raise TerminalDynamicArtifactProvenanceError(
            f"{field} must be a SHA256 hex string"
        ) from exc
    return value


def _scaffold_manifest(root: Path) -> tuple[int, str]:
    rows: list[list[Any]] = []
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        if path.suffix.lower() not in {".pdb", ".cif", ".mmcif", ".ent"}:
            continue
        rows.append(
            [
                str(path.relative_to(root)),
                _sha256_file(path),
                path.stat().st_size,
            ]
        )
    rows.sort()
    raw = (
        json.dumps(
            rows,
            ensure_ascii=False,
            separators=(",", ":"),
        )
        + "\n"
    ).encode("utf-8")
    return len(rows), hashlib.sha256(raw).hexdigest()


def load_terminal_dynamic_artifact_provenance_authority(
    path: Path,
    *,
    expected_sha256: str,
    project_root: Path,
) -> TerminalDynamicArtifactProvenanceBinding:
    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="dynamic_provenance_authority_sha256",
    )
    path = Path(path)
    project_root = Path(project_root).resolve()

    if not path.is_file():
        raise TerminalDynamicArtifactProvenanceError(
            f"dynamic provenance authority missing: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic provenance authority SHA256 mismatch"
        )

    document = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(document, Mapping):
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic provenance authority root must be a mapping"
        )
    if document.get("contract") != DYNAMIC_PROVENANCE_CONTRACT:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic provenance authority contract mismatch"
        )
    if document.get("dynamic_artifact_provenance_chain_ready") is not True:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic provenance chain is not ready"
        )
    if document.get("dynamic_artifact_producers_bound_yet") is not False:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic authority unexpectedly claims producers are bound"
        )
    if document.get("real_terminal_execution_allowed_yet") is not False:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic authority already allows real terminal execution"
        )
    if document.get("first_real_smoke_allowed_yet") is not False:
        raise TerminalDynamicArtifactProvenanceError(
            "dynamic authority already allows first real smoke"
        )

    workplan_sha = _validate_sha256(
        document.get("real_workplan_sha256"),
        field="real_workplan_sha256",
    )

    selected = document.get("selected_producers")
    resolution = document.get("producer_required_input_resolution")
    if not isinstance(selected, Mapping) or not isinstance(resolution, Mapping):
        raise TerminalDynamicArtifactProvenanceError(
            "selected producer or required-input resolution missing"
        )

    for role in (
        "monomer_gate",
        "validity_gate",
        "interface_evidence",
    ):
        record = selected.get(role)
        if not isinstance(record, Mapping):
            raise TerminalDynamicArtifactProvenanceError(
                f"selected producer missing: {role}"
            )

        rel = record.get("path")
        if not isinstance(rel, str) or not rel:
            raise TerminalDynamicArtifactProvenanceError(
                f"selected producer path invalid: {role}"
            )
        expected_source_sha = _validate_sha256(
            record.get("source_sha256"),
            field=f"{role}.source_sha256",
        )

        source = (project_root / rel).resolve()
        try:
            source.relative_to(project_root)
        except ValueError as exc:
            raise TerminalDynamicArtifactProvenanceError(
                f"selected producer escapes project root: {role}"
            ) from exc

        if not source.is_file():
            raise TerminalDynamicArtifactProvenanceError(
                f"selected producer source missing: {role}"
            )
        if _sha256_file(source) != expected_source_sha:
            raise TerminalDynamicArtifactProvenanceError(
                f"selected producer source changed: {role}"
            )

    context_record = (
        document.get("monomer_context_resolution", {})
        .get("existing_context")
    )
    if not isinstance(context_record, Mapping):
        raise TerminalDynamicArtifactProvenanceError(
            "existing current context artifact missing"
        )

    context_path = Path(context_record.get("path", "")).resolve()
    context_sha = _validate_sha256(
        context_record.get("sha256"),
        field="context_artifact_sha256",
    )
    if not context_path.is_file() or _sha256_file(context_path) != context_sha:
        raise TerminalDynamicArtifactProvenanceError(
            "current context artifact changed"
        )

    scaffold = document.get("monomer_scaffold_root")
    if not isinstance(scaffold, Mapping):
        raise TerminalDynamicArtifactProvenanceError(
            "monomer scaffold root contract missing"
        )
    scaffold_root = Path(scaffold.get("path", "")).resolve()
    scaffold_count = scaffold.get("structure_count")
    scaffold_manifest = _validate_sha256(
        scaffold.get("manifest_sha256"),
        field="scaffold_manifest_sha256",
    )
    if not isinstance(scaffold_count, int) or scaffold_count <= 0:
        raise TerminalDynamicArtifactProvenanceError(
            "invalid scaffold structure count"
        )

    actual_count, actual_manifest = _scaffold_manifest(scaffold_root)
    if actual_count != scaffold_count:
        raise TerminalDynamicArtifactProvenanceError(
            "scaffold structure count changed"
        )
    if actual_manifest != scaffold_manifest:
        raise TerminalDynamicArtifactProvenanceError(
            "scaffold manifest changed"
        )

    return TerminalDynamicArtifactProvenanceBinding(
        authority_sha256=expected_sha256,
        workplan_sha256=workplan_sha,
        context_artifact=context_path,
        context_artifact_sha256=context_sha,
        scaffold_root=scaffold_root,
        scaffold_structure_count=scaffold_count,
        scaffold_manifest_sha256=scaffold_manifest,
        selected_producers=selected,
        producer_required_input_resolution=resolution,
    )


class TerminalDynamicArtifactProvenancePlanner:
    """Build a nonexecuting exact producer-binding plan."""

    def __init__(
        self,
        *,
        project_root: Path,
        authority_path: Path,
        authority_sha256: str,
        workplan_path: Path,
        workplan_sha256: str,
    ) -> None:
        self._project_root = Path(project_root).resolve()
        self._workplan_path = Path(workplan_path).resolve()
        self._workplan_sha256 = _validate_sha256(
            workplan_sha256,
            field="workplan_sha256",
        )
        if not self._workplan_path.is_file():
            raise TerminalDynamicArtifactProvenanceError(
                f"workplan missing: {self._workplan_path}"
            )
        if _sha256_file(self._workplan_path) != self._workplan_sha256:
            raise TerminalDynamicArtifactProvenanceError(
                "workplan SHA256 mismatch"
            )

        self._binding = (
            load_terminal_dynamic_artifact_provenance_authority(
                authority_path,
                expected_sha256=authority_sha256,
                project_root=self._project_root,
            )
        )
        if self._binding.workplan_sha256 != self._workplan_sha256:
            raise TerminalDynamicArtifactProvenanceError(
                "dynamic authority and workplan SHA disagree"
            )

    @property
    def binding(self) -> TerminalDynamicArtifactProvenanceBinding:
        return self._binding

    def _required_options(self, role: str) -> list[str]:
        record = self._binding.selected_producers.get(role)
        if not isinstance(record, Mapping):
            raise TerminalDynamicArtifactProvenanceError(
                f"producer missing: {role}"
            )
        options: list[str] = []
        for arg in record.get("cli", []):
            if not isinstance(arg, Mapping) or arg.get("required") is not True:
                continue
            raw = arg.get("options")
            if not isinstance(raw, list) or not raw:
                continue
            long_options = [
                value
                for value in raw
                if isinstance(value, str) and value.startswith("--")
            ]
            option = long_options[0] if long_options else raw[0]
            if isinstance(option, str):
                options.append(option)
        return options

    def _resolution(self, role: str, option: str) -> Mapping[str, Any]:
        role_record = self._binding.producer_required_input_resolution.get(role)
        if not isinstance(role_record, Mapping):
            raise TerminalDynamicArtifactProvenanceError(
                f"required-input resolution missing: {role}"
            )
        for item in role_record.get("required_inputs", []):
            if isinstance(item, Mapping) and item.get("option") == option:
                return item
        raise TerminalDynamicArtifactProvenanceError(
            f"required option lacks authority resolution: {role}:{option}"
        )

    def build_nonexecuting_plan(
        self,
        *,
        expected_candidate_count: int,
    ) -> dict[str, Any]:
        if expected_candidate_count <= 0:
            raise TerminalDynamicArtifactProvenanceError(
                "expected_candidate_count must be positive"
            )

        producer_plans: dict[str, Any] = {}

        for role in (
            "monomer_gate",
            "interface_evidence",
            "validity_gate",
        ):
            selected = self._binding.selected_producers[role]
            required_options = self._required_options(role)
            bindings = []

            for option in required_options:
                authority_resolution = dict(
                    self._resolution(role, option)
                )
                binding_kind = authority_resolution.get("resolution")
                value: str | None = None
                concrete = False

                if option == "--project-root":
                    binding_kind = "PROJECT_ROOT"
                    value = str(self._project_root)
                    concrete = True
                elif role == "monomer_gate" and option == "--terminal-workplan":
                    binding_kind = "CURRENT_TERMINAL_WORKPLAN"
                    value = str(self._workplan_path)
                    concrete = True
                elif role == "monomer_gate" and option == "--context-artifact":
                    binding_kind = "EXISTING_CURRENT_CONTEXT_ARTIFACT"
                    value = str(self._binding.context_artifact)
                    concrete = True
                elif role == "monomer_gate" and option == "--scaffold-root":
                    binding_kind = "CURRENT_SCAFFOLD_ROOT"
                    value = str(self._binding.scaffold_root)
                    concrete = True
                elif role == "monomer_gate" and option == "--esmfold-run-artifact":
                    binding_kind = "CURRENT_RUN_ESMFOLD_COMPATIBILITY_ARTIFACT"
                    value = None
                    concrete = False
                elif role == "interface_evidence" and option == "--boltz-run-artifact":
                    binding_kind = "CURRENT_RUN_BOLTZ_ARTIFACT"
                    value = None
                    concrete = False
                elif role == "validity_gate" and option == "--interface-evidence-artifact":
                    binding_kind = "UPSTREAM_PRODUCER_OUTPUT:interface_evidence"
                    value = None
                    concrete = False
                elif role == "validity_gate" and option == "--expected-candidate-count":
                    binding_kind = "EXPECTED_CANDIDATE_COUNT"
                    value = str(expected_candidate_count)
                    concrete = True

                bindings.append(
                    {
                        "option": option,
                        "binding_kind": binding_kind,
                        "value": value,
                        "concrete_now": concrete,
                        "authority_resolution": authority_resolution,
                    }
                )

            producer_plans[role] = {
                "source": selected["path"],
                "source_sha256": selected["source_sha256"],
                "required_options": required_options,
                "required_bindings": bindings,
                "execution_allowed": False,
            }

        return {
            "contract": DYNAMIC_BINDING_PLAN_CONTRACT,
            "status": "PASS",
            "mode": "NONEXECUTING_DYNAMIC_PROVENANCE_BINDING",
            "authority_sha256": self._binding.authority_sha256,
            "workplan_path": str(self._workplan_path),
            "workplan_sha256": self._workplan_sha256,
            "expected_candidate_count": expected_candidate_count,
            "context_artifact": str(self._binding.context_artifact),
            "context_artifact_sha256":
                self._binding.context_artifact_sha256,
            "scaffold_root": str(self._binding.scaffold_root),
            "scaffold_structure_count":
                self._binding.scaffold_structure_count,
            "scaffold_manifest_sha256":
                self._binding.scaffold_manifest_sha256,
            "producer_plans": producer_plans,
            "selected_producer_contracts_bound": True,
            "immutable_context_bound": True,
            "immutable_scaffold_root_bound": True,
            "current_run_esmfold_artifact_bound": False,
            "current_run_boltz_artifact_bound": False,
            "producer_runtime_outputs_bound": False,
            "dynamic_artifact_provenance_bound": True,
            "dynamic_artifact_producers_executed": False,
            "real_terminal_execution_allowed": False,
            "first_real_smoke_allowed": False,
        }
