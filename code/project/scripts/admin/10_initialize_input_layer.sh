#!/usr/bin/env bash
# FoldBindRL_next Stage 2B 部署脚本：Input Layer（输入层）
#
# 本阶段只建立“配置契约 -> 真实结构 -> target patch 校验 -> validated input”的边界：
#   - DesignRequestLoader：安全读取 YAML，并按现有 dataclass schema 构造 DesignRequest；
#   - StructureLoader：用 Biopython 读取 PDB/mmCIF，形成只读索引；
#   - TargetPatchValidator：校验 receptor chain 与 target residue；
#   - InputValidator：编排上述步骤，输出后续 interaction field 可消费的 ValidatedInput。
#
# 安全约束：
#   - 不修改 Stage 1 schema 和 Stage 2A runtime；
#   - 已有同名文件内容不一致时拒绝覆盖；
#   - 先在临时 payload 中生成，再复制到项目；
#   - 完整日志写入 /tmp/a_2b，终端只输出摘要；
#   - 不使用顶层 set -e；被 source 时只 return，不关闭交互 shell。
#
# 推荐执行：
#   PROJECT=/public/ldx/x_proj/FoldBindRL_next \
#   PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python \
#   bash /public/ldx/x_proj/FoldBindRL_next/scripts/admin/10_initialize_input_layer.sh

stage_2b_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_2b}"
    local log_file="${log_root}/10_initialize_input_layer.log"
    local payload="${log_root}/payload"
    local rc=0
    local install_rc=0
    local test_rc=0
    local conflict_count=0
    local dependency_rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_2B_STATUS=FAIL\nRC=30\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 30
    }
    : >"$log_file"

    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_2B_STATUS=FAIL\nRC=31\nREASON=PROJECT_OR_PYPROJECT_MISSING\nPROJECT=%s\nLOG=%s\n' "$project" "$log_file"
        return 31
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_2B_STATUS=FAIL\nRC=32\nREASON=PYTHON_NOT_EXECUTABLE\nPYTHON=%s\nLOG=%s\n' "$python_bin" "$log_file"
        return 32
    fi
    if [ ! -f "$project/src/foldbindrl/runtime/paths.py" ] || \
       [ ! -f "$project/src/foldbindrl/schema/design_request.py" ]; then
        printf 'STAGE_2B_STATUS=FAIL\nRC=33\nREASON=STAGE_1_OR_2A_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 33
    fi

    "$python_bin" -c 'import Bio, yaml, pytest; from foldbindrl.runtime.paths import ProjectPaths; from foldbindrl.schema import DesignRequest' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_2B_STATUS=FAIL\nRC=34\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 34
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/input" \
        "$payload/tests/unit/input" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=35
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_2B_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/input/__init__.py" <<'PY'
"""FoldBindRL input API with cycle-safe lazy public exports."""

from __future__ import annotations

from importlib import import_module

_EXPORTS = {
    "DesignRequestLoader": (".design_request_loader", "DesignRequestLoader"),
    "RequestLoadError": (".design_request_loader", "RequestLoadError"),
    "InputValidationError": (".input_validator", "InputValidationError"),
    "InputValidator": (".input_validator", "InputValidator"),
    "ValidatedInput": (".input_validator", "ValidatedInput"),
    "LoadedStructure": (".structure_loader", "LoadedStructure"),
    "ResidueKey": (".structure_loader", "ResidueKey"),
    "StructureLoadError": (".structure_loader", "StructureLoadError"),
    "StructureLoader": (".structure_loader", "StructureLoader"),
    "TargetPatchError": (".target_patch_validator", "TargetPatchError"),
    "TargetPatchValidator": (".target_patch_validator", "TargetPatchValidator"),
}

__all__ = sorted(_EXPORTS)

def __getattr__(name: str):
    try:
        module_name, attribute = _EXPORTS[name]
    except KeyError as error:
        raise AttributeError(name) from error
    value = getattr(import_module(module_name, __name__), attribute)
    globals()[name] = value
    return value

PY

    cat >"$payload/src/foldbindrl/input/design_request_loader.py" <<'PY'
"""安全加载 DesignRequest YAML，并把项目相对结构路径解析为绝对路径。"""

from __future__ import annotations

import dataclasses
import types
from enum import Enum
from pathlib import Path
from typing import Any, Mapping, TypeVar, Union, get_args, get_origin, get_type_hints

import yaml

from foldbindrl.runtime.paths import ProjectPaths
from foldbindrl.schema import DesignRequest


class RequestLoadError(ValueError):
    """DesignRequest 文件、YAML 形状或 schema 构造失败。"""


T = TypeVar("T")
_PATH_KEYS = frozenset({"receptor_path", "receptor_structure_path", "structure_path"})


def _decode(value: Any, annotation: Any) -> Any:
    """把 YAML 基础类型递归转换为 dataclass/Enum/Path 契约类型。"""
    if annotation is Any:
        return value
    origin = get_origin(annotation)
    args = get_args(annotation)
    if origin in (Union, types.UnionType):
        if value is None and type(None) in args:
            return None
        errors: list[Exception] = []
        for option in (item for item in args if item is not type(None)):
            try:
                return _decode(value, option)
            except (TypeError, ValueError) as error:
                errors.append(error)
        raise TypeError(f"value {value!r} does not match union {annotation!r}: {errors}")
    if origin in (list, tuple, set, frozenset):
        if not isinstance(value, (list, tuple)):
            raise TypeError(f"expected a sequence for {annotation!r}")
        item_type = args[0] if args else Any
        converted = [_decode(item, item_type) for item in value]
        return origin(converted) if origin is not tuple else tuple(converted)
    if origin is dict:
        key_type, value_type = args if args else (Any, Any)
        if not isinstance(value, Mapping):
            raise TypeError(f"expected a mapping for {annotation!r}")
        return {_decode(k, key_type): _decode(v, value_type) for k, v in value.items()}
    if annotation is Path:
        return Path(value)
    if isinstance(annotation, type) and issubclass(annotation, Enum):
        try:
            return annotation(value)
        except ValueError:
            return annotation[str(value)]
    if isinstance(annotation, type) and dataclasses.is_dataclass(annotation):
        if not isinstance(value, Mapping):
            raise TypeError(f"expected a mapping for {annotation.__name__}")
        return _construct_dataclass(annotation, value)
    return value


def _construct_dataclass(model_type: type[T], values: Mapping[str, Any]) -> T:
    """严格按 dataclass 字段构造对象，拒绝 YAML 中的未知键。"""
    fields = {field.name: field for field in dataclasses.fields(model_type)}
    unknown = sorted(set(values) - set(fields))
    if unknown:
        raise TypeError(f"unknown fields for {model_type.__name__}: {unknown}")
    hints = get_type_hints(model_type)
    converted = {
        name: _decode(value, hints.get(name, fields[name].type))
        for name, value in values.items()
    }
    return model_type(**converted)


def _resolve_project_paths(value: Any, project_root: Path, key: str | None = None) -> Any:
    """仅解析结构路径字段；不擅自改写 manifest、cache 或输出路径。"""
    if isinstance(value, Mapping):
        return {
            item_key: _resolve_project_paths(item, project_root, str(item_key))
            for item_key, item in value.items()
        }
    if isinstance(value, list):
        return [_resolve_project_paths(item, project_root, key) for item in value]
    if key in _PATH_KEYS and isinstance(value, str):
        path = Path(value).expanduser()
        return str(path if path.is_absolute() else (project_root / path).resolve(strict=False))
    return value


class DesignRequestLoader:
    """读取 YAML 并生成 Stage 1 的 DesignRequest。"""

    def __init__(self, project_paths: ProjectPaths) -> None:
        self.project_paths = project_paths

    def load_mapping(self, source: str | Path) -> dict[str, Any]:
        path = Path(source).expanduser().resolve(strict=False)
        if not path.is_file():
            raise RequestLoadError(f"DesignRequest YAML does not exist: {path}")
        try:
            with path.open("r", encoding="utf-8") as stream:
                document = yaml.safe_load(stream)
        except (OSError, yaml.YAMLError) as error:
            raise RequestLoadError(f"cannot read DesignRequest YAML {path}: {error}") from error
        if not isinstance(document, Mapping):
            raise RequestLoadError("DesignRequest YAML root must be a mapping")
        return dict(_resolve_project_paths(document, self.project_paths.project_root))

    def load(self, source: str | Path) -> DesignRequest:
        values = self.load_mapping(source)
        try:
            factory = getattr(DesignRequest, "from_dict", None)
            if callable(factory):
                return factory(values)
            if not dataclasses.is_dataclass(DesignRequest):
                raise TypeError("DesignRequest must be a dataclass or expose from_dict()")
            return _construct_dataclass(DesignRequest, values)
        except (KeyError, TypeError, ValueError) as error:
            raise RequestLoadError(f"DesignRequest schema validation failed: {error}") from error
PY

    cat >"$payload/src/foldbindrl/input/structure_loader.py" <<'PY'
"""用 Biopython 读取 receptor PDB/mmCIF，并建立稳定的链与残基索引。"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any

from Bio.PDB import MMCIFParser, PDBParser
from Bio.PDB.Polypeptide import is_aa


class StructureLoadError(ValueError):
    """结构文件不可读、格式不支持或不含有效模型。"""


@dataclass(frozen=True, order=True, slots=True)
class ResidueKey:
    """PDB/mmCIF 残基身份；保留 insertion code，避免 42 与 42A 混淆。"""

    sequence_number: int
    insertion_code: str = ""

    def __post_init__(self) -> None:
        code = self.insertion_code.strip()
        if len(code) > 1:
            raise ValueError("insertion_code must contain at most one character")
        object.__setattr__(self, "insertion_code", code)

    def label(self) -> str:
        return f"{self.sequence_number}{self.insertion_code}"


@dataclass(frozen=True, slots=True)
class LoadedStructure:
    """已加载 receptor 以及供校验使用的不可变索引。"""

    source_path: Path
    structure_format: str
    structure: Any
    first_model: Any
    chain_residues: dict[str, frozenset[ResidueKey]]

    @property
    def chain_ids(self) -> tuple[str, ...]:
        return tuple(sorted(self.chain_residues))


class StructureLoader:
    """读取 PDB/mmCIF；当前输入层只索引第一个 model 的标准氨基酸。"""

    _PDB_SUFFIXES = frozenset({".pdb", ".ent"})
    _MMCIF_SUFFIXES = frozenset({".cif", ".mmcif"})

    def load(self, source: str | Path) -> LoadedStructure:
        path = Path(source).expanduser().resolve(strict=False)
        if not path.is_file():
            raise StructureLoadError(f"structure file does not exist: {path}")
        suffix = path.suffix.lower()
        if suffix in self._PDB_SUFFIXES:
            parser, structure_format = PDBParser(QUIET=True), "pdb"
        elif suffix in self._MMCIF_SUFFIXES:
            parser, structure_format = MMCIFParser(QUIET=True), "mmcif"
        else:
            raise StructureLoadError(f"unsupported structure format: {path.suffix}")
        try:
            structure = parser.get_structure(path.stem, str(path))
            first_model = next(structure.get_models())
        except (OSError, KeyError, StopIteration, ValueError) as error:
            raise StructureLoadError(f"cannot parse structure {path}: {error}") from error

        chain_residues: dict[str, frozenset[ResidueKey]] = {}
        for chain in first_model:
            residues = frozenset(
                ResidueKey(int(residue.id[1]), str(residue.id[2]).strip())
                for residue in chain
                if is_aa(residue, standard=False) and str(residue.id[0]).strip() in {"", " "}
            )
            if residues:
                chain_residues[str(chain.id)] = residues
        if not chain_residues:
            raise StructureLoadError(f"no standard polymer amino-acid chains found: {path}")
        return LoadedStructure(path, structure_format, structure, first_model, chain_residues)
PY

    cat >"$payload/src/foldbindrl/input/target_patch_validator.py" <<'PY'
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
PY

    cat >"$payload/src/foldbindrl/input/input_validator.py" <<'PY'
"""编排 DesignRequest 与真实 receptor 校验，输出后续流水线的输入边界对象。"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any

from foldbindrl.runtime.paths import ProjectPaths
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
PY

    cat >"$payload/tests/unit/input/test_design_request_loader.py" <<'PY'
from pathlib import Path

import pytest

from foldbindrl.input.design_request_loader import DesignRequestLoader, RequestLoadError
from foldbindrl.runtime.paths import ProjectPaths


def test_load_mapping_resolves_only_receptor_path(tmp_path: Path) -> None:
    project = tmp_path / "project"
    yaml_path = tmp_path / "request.yaml"
    yaml_path.write_text(
        "receptor_path: resources/targets/receptor.pdb\nrun_label: relative-label\n",
        encoding="utf-8",
    )
    loaded = DesignRequestLoader(ProjectPaths.from_project_root(project)).load_mapping(yaml_path)
    assert loaded["receptor_path"] == str(project / "resources/targets/receptor.pdb")
    assert loaded["run_label"] == "relative-label"


def test_yaml_root_must_be_mapping(tmp_path: Path) -> None:
    yaml_path = tmp_path / "bad.yaml"
    yaml_path.write_text("- not\n- a\n- request\n", encoding="utf-8")
    with pytest.raises(RequestLoadError, match="mapping"):
        DesignRequestLoader(ProjectPaths.from_project_root(tmp_path / "project")).load_mapping(yaml_path)
PY

    cat >"$payload/tests/unit/input/test_structure_and_patch_validation.py" <<'PY'
from pathlib import Path

import pytest

from foldbindrl.input import ResidueKey, StructureLoadError, StructureLoader
from foldbindrl.input import TargetPatchError, TargetPatchValidator


PDB = """\
ATOM      1  N   ALA A   1      11.104  13.207  14.099  1.00 20.00           N
ATOM      2  CA  ALA A   1      12.000  12.200  13.500  1.00 20.00           C
ATOM      3  C   GLY A   2      13.200  12.800  12.800  1.00 20.00           C
ATOM      4  CA  GLY A   2      12.800  13.900  13.700  1.00 20.00           C
ATOM      5  N   SER B  10      16.104  13.207  14.099  1.00 20.00           N
ATOM      6  CA  SER B  10      17.000  12.200  13.500  1.00 20.00           C
TER
END
"""


def _structure(tmp_path: Path):
    path = tmp_path / "receptor.pdb"
    path.write_text(PDB, encoding="ascii")
    return StructureLoader().load(path)


def test_pdb_chain_and_residue_index(tmp_path: Path) -> None:
    loaded = _structure(tmp_path)
    assert loaded.structure_format == "pdb"
    assert loaded.chain_ids == ("A", "B")
    assert ResidueKey(1) in loaded.chain_residues["A"]
    assert ResidueKey(10) in loaded.chain_residues["B"]


def test_patch_validation_normalizes_and_deduplicates(tmp_path: Path) -> None:
    loaded = _structure(tmp_path)
    residues = TargetPatchValidator().validate(
        loaded,
        chain_id="A",
        target_patch=[1, "2", {"residue_number": 2}],
    )
    assert residues == (ResidueKey(1), ResidueKey(2))


def test_missing_chain_and_residue_are_rejected(tmp_path: Path) -> None:
    loaded = _structure(tmp_path)
    validator = TargetPatchValidator()
    with pytest.raises(TargetPatchError, match="not found"):
        validator.validate(loaded, chain_id="Z", target_patch=[1])
    with pytest.raises(TargetPatchError, match="not found"):
        validator.validate(loaded, chain_id="A", target_patch=[999])


def test_unsupported_structure_suffix_is_rejected(tmp_path: Path) -> None:
    path = tmp_path / "receptor.txt"
    path.write_text(PDB, encoding="ascii")
    with pytest.raises(StructureLoadError, match="unsupported"):
        StructureLoader().load(path)
PY

    cat >"$payload/docs/architecture/input_layer.md" <<'MD'
# Stage 2B Input Layer

输入层是 schema（“用户想设计什么”）和真实结构数据（“服务器文件中实际有什么”）之间的验证边界。

```text
DesignRequest YAML
        │ safe_load + schema construction
        ▼
DesignRequestLoader ── ProjectPaths 解析项目相对结构路径
        │
        ▼
StructureLoader ────── PDB/mmCIF、first model、chain/residue index
        │
        ▼
TargetPatchValidator ─ chain 存在、残基存在、insertion code 不歧义
        │
        ▼
ValidatedInput ─────── 后续 Target Interaction Field 的输入
```

## 职责边界

- `schema` 只定义数据契约，不访问文件系统。
- `runtime` 提供部署时注入的项目路径和 run 边界。
- `input` 才检查文件、格式、receptor chain 和 target residues。
- 本阶段不采样 rotamer、不计算 interaction anchor、不做 scaffold 检索。

## 结构语义

PDB/mmCIF 可能包含多个 model。本阶段明确使用第一个 model 建立输入索引；target residue 由
`sequence_number + insertion_code` 标识，避免 PDB 中 `42` 与 `42A` 被错误合并。异源原子、配体和水不进入
氨基酸 target patch 索引，但完整 Biopython structure 仍保留在 `LoadedStructure`，供后续相互作用场分析。

## 与整体模型的关系

`ValidatedInput` 是 Target Interaction Field Builder 的上游输入。后续数据流仍为：

```text
ValidatedInput -> interaction anchors -> scaffold/pose retrieval
-> ScaffoldPoseContext -> substitution-only MCTS
-> hierarchical terminal evaluation -> exactly-one backup
```
MD

    # 安装前比对：相同文件允许幂等跳过，内容不同则报告冲突并停止。
    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)

    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_2B_STATUS=FAIL\nRC=36\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 36
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)

    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_2B_STATUS=FAIL\nRC=37\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 37
    fi

    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q tests/unit/input tests/unit/runtime tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?

    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_2B_STATUS=FAIL\nRC=38\nTEST_RC=%s\nREASON=INPUT_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 38
    fi

    printf 'STAGE_2B_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nINPUT_IMPORT_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_2b_main "$@"
STAGE_2B_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_2B_RC"
fi
return "$STAGE_2B_RC"
