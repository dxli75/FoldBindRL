"""集中定义项目级和 run-scoped 路径，不在核心包中硬编码服务器绝对路径。"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path


def _absolute(path: str | Path, *, field: str) -> Path:
    """规范化绝对路径；相对路径会导致不同工作目录下的行为不一致。"""
    value = Path(path).expanduser()
    if not value.is_absolute():
        raise ValueError(f"{field} must be an absolute path: {value}")
    return value.resolve(strict=False)


def _validate_run_id(run_id: str) -> str:
    """限制 run_id 为单个安全路径段，避免目录穿越和含义不明确的嵌套目录。"""
    if not run_id or run_id in {".", ".."}:
        raise ValueError("run_id must be a non-empty path segment")
    if Path(run_id).name != run_id or "/" in run_id or "\\" in run_id:
        raise ValueError(f"run_id must not contain path separators: {run_id!r}")
    if any(character.isspace() for character in run_id):
        raise ValueError("run_id must not contain whitespace")
    return run_id


@dataclass(frozen=True, slots=True)
class ProjectPaths:
    """FoldBindRL 项目级目录契约。

    所有值均由部署/CLI 注入；类本身不检查目录是否存在，也不创建目录。
    """

    project_root: Path
    config_root: Path
    resource_root: Path
    cache_root: Path
    run_root: Path
    release_root: Path

    @classmethod
    def from_project_root(cls, project_root: str | Path) -> "ProjectPaths":
        root = _absolute(project_root, field="project_root")
        return cls(
            project_root=root,
            config_root=root / "configs",
            resource_root=root / "resources",
            cache_root=root / "cache",
            run_root=root / "runs",
            release_root=root / "releases",
        )

    def for_run(self, run_id: str) -> "RunPaths":
        return RunPaths.from_run_root(self.run_root, run_id)


@dataclass(frozen=True, slots=True)
class RunPaths:
    """一个正式 run 的固定目录布局；构造对象不会触碰文件系统。"""

    root: Path
    manifests: Path
    logs: Path
    staging: Path
    artifacts: Path
    workers: Path

    @classmethod
    def from_run_root(cls, run_root: str | Path, run_id: str) -> "RunPaths":
        base = _absolute(run_root, field="run_root") / _validate_run_id(run_id)
        return cls(
            root=base,
            manifests=base / "manifests",
            logs=base / "logs",
            staging=base / "staging",
            artifacts=base / "artifacts",
            workers=base / "workers",
        )

    def directories(self) -> tuple[Path, ...]:
        """按父目录优先顺序返回需要显式物化的全部目录。"""
        return (self.root, self.manifests, self.logs, self.staging, self.artifacts, self.workers)
