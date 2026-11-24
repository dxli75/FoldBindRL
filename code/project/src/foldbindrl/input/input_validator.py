"""编排 DesignRequest 与真实 receptor 校验，输出后续流水线的输入边界对象。"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any

from foldbindrl.runtime import ProjectPaths
from foldbindrl.schema import DesignRequest

from .design_request_loader import DesignRequestLoader
from .structure_loader import LoadedStructure, ResidueKey, StructureLoader
from .target_patch_validator import TargetPatchValidator


class InputValidationError(ValueError):
    """DesignRequest 缺少输入层所需字段。"""


def _attribute(value: Any, names: tuple[str, ...], label: str) -> Any:
    for name in names:
        if hasattr(value, name):
            result = getattr(value, name)
            if result is not None:
                return result
    raise InputValidationError(f"DesignRequest does not expose {label}; checked {names}")


@dataclass(frozen=True, slots=True)
class ValidatedInput:
    """已通过真实文件、链和 target patch 校验的设计输入。"""

    request: DesignRequest
    receptor: LoadedStructure
    receptor_chain_id: str
    target_residues: tuple[ResidueKey, ...]


class InputValidator:
    """Stage 2B 门面：YAML -> DesignRequest -> receptor -> target patch。"""

    _PATH_FIELDS = ("receptor_path", "receptor_structure_path", "structure_path")
    _CHAIN_FIELDS = ("receptor_chain", "receptor_chain_id", "chain_id")
    _PATCH_FIELDS = ("target_patch", "target_residues", "target_patch_residues")

    def __init__(
        self,
        project_paths: ProjectPaths,
        *,
        structure_loader: StructureLoader | None = None,
        patch_validator: TargetPatchValidator | None = None,
    ) -> None:
        self.request_loader = DesignRequestLoader(project_paths)
        self.structure_loader = structure_loader or StructureLoader()
        self.patch_validator = patch_validator or TargetPatchValidator()

    def load_and_validate(self, source: str | Path) -> ValidatedInput:
        return self.validate(self.request_loader.load(source))

    def validate(self, request: DesignRequest) -> ValidatedInput:
        receptor_path = _attribute(request, self._PATH_FIELDS, "receptor structure path")
        chain_id = str(_attribute(request, self._CHAIN_FIELDS, "receptor chain")).strip()
        target_patch = _attribute(request, self._PATCH_FIELDS, "target patch")
        receptor = self.structure_loader.load(receptor_path)
        residues = self.patch_validator.validate(
            receptor,
            chain_id=chain_id,
            target_patch=target_patch,
        )
        return ValidatedInput(request, receptor, chain_id, residues)
