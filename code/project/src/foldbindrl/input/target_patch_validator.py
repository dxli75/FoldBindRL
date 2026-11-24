"""校验 target patch 是否确实存在于 receptor 指定链。"""

from __future__ import annotations

import re
from collections.abc import Iterable, Mapping
from typing import Any

from .structure_loader import LoadedStructure, ResidueKey


class TargetPatchError(ValueError):
    """receptor chain 或 target residue 不存在/表达不合法。"""


_RESIDUE_LABEL = re.compile(r"^(-?\d+)([A-Za-z]?)$")


def _residue_key(value: Any) -> ResidueKey:
    if isinstance(value, ResidueKey):
        return value
    if isinstance(value, int):
        return ResidueKey(value)
    if isinstance(value, str):
        match = _RESIDUE_LABEL.fullmatch(value.strip())
        if match:
            return ResidueKey(int(match.group(1)), match.group(2))
    if isinstance(value, Mapping):
        number = value.get("sequence_number", value.get("residue_number", value.get("resseq")))
        code = value.get("insertion_code", value.get("icode", ""))
        if number is not None:
            return ResidueKey(int(number), str(code))
    for number_name in ("sequence_number", "residue_number", "resseq"):
        if hasattr(value, number_name):
            code = getattr(value, "insertion_code", getattr(value, "icode", ""))
            return ResidueKey(int(getattr(value, number_name)), str(code))
    raise TargetPatchError(f"unsupported target residue selector: {value!r}")


def _patch_items(patch: Any) -> Iterable[Any]:
    for attribute in ("residues", "residue_ids", "target_residues"):
        if hasattr(patch, attribute):
            return getattr(patch, attribute)
    if isinstance(patch, (str, bytes)) or not isinstance(patch, Iterable):
        raise TargetPatchError("target patch must be an iterable of residue selectors")
    return patch


class TargetPatchValidator:
    """把多种 schema residue 表达规范化为稳定、去重的 ResidueKey。"""

    def validate(
        self,
        structure: LoadedStructure,
        *,
        chain_id: str,
        target_patch: Any,
    ) -> tuple[ResidueKey, ...]:
        chain = str(chain_id).strip()
        if chain not in structure.chain_residues:
            raise TargetPatchError(
                f"receptor chain {chain!r} not found; available chains: {structure.chain_ids}"
            )
        normalized = tuple(dict.fromkeys(_residue_key(item) for item in _patch_items(target_patch)))
        if not normalized:
            raise TargetPatchError("target patch must contain at least one residue")
        available = structure.chain_residues[chain]
        missing = tuple(item.label() for item in normalized if item not in available)
        if missing:
            raise TargetPatchError(f"target residues not found in chain {chain!r}: {missing}")
        return normalized
