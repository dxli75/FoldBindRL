"""安全加载 DesignRequest YAML，并把项目相对结构路径解析为绝对路径。"""

from __future__ import annotations

import dataclasses
import types
from enum import Enum
from pathlib import Path
from typing import TYPE_CHECKING, Any, Mapping, TypeVar, Union, get_args, get_origin, get_type_hints

import yaml

from foldbindrl.schema import DesignRequest

if TYPE_CHECKING:
    from foldbindrl.runtime.paths import ProjectPaths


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
