"""定义单次 FoldBindRL 运行上下文及显式目录物化边界。"""

from __future__ import annotations

from dataclasses import dataclass

from .paths import ProjectPaths, RunPaths, _validate_run_id


@dataclass(frozen=True, slots=True)
class RunContext:
    """绑定 run 标识、项目路径和 run 路径。

    create() 只构造内存对象；materialize() 是唯一明确的目录创建入口。
    """

    run_id: str
    project_paths: ProjectPaths
    paths: RunPaths

    @classmethod
    def create(cls, *, run_id: str, project_paths: ProjectPaths) -> "RunContext":
        safe_run_id = _validate_run_id(run_id)
        return cls(
            run_id=safe_run_id,
            project_paths=project_paths,
            paths=project_paths.for_run(safe_run_id),
        )

    def materialize(self, *, exist_ok: bool = False) -> "RunContext":
        """显式创建 run 目录；默认拒绝复用已有 run，防止实验相互污染。"""
        self.paths.root.mkdir(parents=True, exist_ok=exist_ok)
        for directory in self.paths.directories()[1:]:
            directory.mkdir(exist_ok=exist_ok)
        return self
