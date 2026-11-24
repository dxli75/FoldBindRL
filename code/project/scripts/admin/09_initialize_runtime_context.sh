#!/usr/bin/env bash
# FoldBindRL_next Stage 2A 部署脚本：runtime paths + RunContext
#
# 目标：
#   1. 新增 ProjectPaths，集中管理项目级目录；
#   2. 新增 RunPaths / RunContext，定义 run-scoped（单次运行域）目录；
#   3. 保证 create() 无文件系统副作用，只有 materialize() 才创建目录；
#   4. 安装前比较已有文件；内容冲突时拒绝覆盖，保护服务器现状；
#   5. 执行定向单元测试，完整日志写入 /tmp/a_2a。
#
# 推荐执行：
#   bash /tmp/09_initialize_runtime_context.sh
# 或显式指定：
#   PROJECT=/public/ldx/x_proj/FoldBindRL_next \
#   PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python \
#   bash /tmp/09_initialize_runtime_context.sh
#
# 本脚本不使用顶层 set -e；被 source 时只 return，不会关闭交互 shell。

stage_2a_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_2a}"
    local log_file="${log_root}/09_initialize_runtime_context.log"
    local payload="${log_root}/payload"
    local rc=0
    local install_rc=0
    local test_rc=0
    local conflict_count=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_2A_STATUS=FAIL\nRC=20\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 20
    }
    : >"$log_file"

    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_2A_STATUS=FAIL\nRC=21\nREASON=PROJECT_OR_PYPROJECT_MISSING\nPROJECT=%s\nLOG=%s\n' "$project" "$log_file"
        return 21
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_2A_STATUS=FAIL\nRC=22\nREASON=PYTHON_NOT_EXECUTABLE\nPYTHON=%s\nLOG=%s\n' "$python_bin" "$log_file"
        return 22
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/runtime" \
        "$payload/tests/unit/runtime" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=23
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_2A_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/runtime/__init__.py" <<'PY'
"""FoldBindRL 运行时路径与单次运行上下文。"""

from .paths import ProjectPaths, RunPaths
from .run_context import RunContext

__all__ = ["ProjectPaths", "RunPaths", "RunContext"]
PY

    cat >"$payload/src/foldbindrl/runtime/paths.py" <<'PY'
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
PY

    cat >"$payload/src/foldbindrl/runtime/run_context.py" <<'PY'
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
PY

    cat >"$payload/tests/unit/runtime/test_paths.py" <<'PY'
from pathlib import Path

import pytest

from foldbindrl.runtime import ProjectPaths, RunPaths


def test_project_paths_are_derived_without_io(tmp_path: Path) -> None:
    root = tmp_path / "FoldBindRL_next"
    paths = ProjectPaths.from_project_root(root)
    assert paths.project_root == root
    assert paths.config_root == root / "configs"
    assert paths.resource_root == root / "resources"
    assert paths.cache_root == root / "cache"
    assert paths.run_root == root / "runs"
    assert paths.release_root == root / "releases"
    assert not root.exists()


def test_relative_project_root_is_rejected() -> None:
    with pytest.raises(ValueError, match="absolute"):
        ProjectPaths.from_project_root("FoldBindRL_next")


@pytest.mark.parametrize("run_id", ["", ".", "..", "a/b", r"a\\b", "two words"])
def test_unsafe_run_ids_are_rejected(tmp_path: Path, run_id: str) -> None:
    with pytest.raises(ValueError):
        RunPaths.from_run_root(tmp_path / "runs", run_id)
PY

    cat >"$payload/tests/unit/runtime/test_run_context.py" <<'PY'
from pathlib import Path

import pytest

from foldbindrl.runtime import ProjectPaths, RunContext


def test_create_has_no_filesystem_side_effect(tmp_path: Path) -> None:
    project = tmp_path / "project"
    context = RunContext.create(
        run_id="run-20260807-001",
        project_paths=ProjectPaths.from_project_root(project),
    )
    assert context.paths.root == project / "runs" / "run-20260807-001"
    assert not project.exists()


def test_materialize_creates_complete_layout(tmp_path: Path) -> None:
    context = RunContext.create(
        run_id="smoke-001",
        project_paths=ProjectPaths.from_project_root(tmp_path / "project"),
    ).materialize()
    assert all(path.is_dir() for path in context.paths.directories())


def test_existing_run_is_rejected_by_default(tmp_path: Path) -> None:
    context = RunContext.create(
        run_id="immutable-run",
        project_paths=ProjectPaths.from_project_root(tmp_path / "project"),
    )
    context.materialize()
    with pytest.raises(FileExistsError):
        context.materialize()
    context.materialize(exist_ok=True)
PY

    cat >"$payload/docs/architecture/runtime_paths_and_run_context.md" <<'MD'
# Runtime paths 与 RunContext

Stage 2A 把服务器路径从核心业务模块中移出，形成两个层次。

- `ProjectPaths`：项目级目录契约，包含 configs、resources、cache、runs、releases。
- `RunPaths`：单次运行目录契约，包含 manifests、logs、staging、artifacts、workers。
- `RunContext`：把 `run_id` 与两层路径绑定，是后续输入、worker、MCTS 和评估器共享的运行边界。

`ProjectPaths.from_project_root()` 接受部署时注入的绝对项目根目录。源码不包含
`/public/ldx/...` 或外层工程名，因此项目迁移或最终从 `FoldBindRL_next` 改名时无需修改包代码。

`RunContext.create()` 是纯内存操作，不创建文件。只有显式调用 `materialize()` 才建立：

```text
runs/<run_id>/
├── manifests/  # 冻结配置、版本和资源 hash
├── logs/       # 完整运行日志
├── staging/    # 可审计、可清理的中间产物
├── artifacts/  # 正式候选结构与结果
└── workers/    # run-scoped resident worker 的 PID、端口和状态
```

默认 `exist_ok=False`，从而避免无意复用 run 目录造成实验污染；明确恢复已有运行时可由上层调用
`materialize(exist_ok=True)`，后续还应结合 manifest 一致性检查。
MD

    # 安装前逐文件比对：相同文件可幂等跳过，任何差异都视为冲突，绝不静默覆盖。
    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)

    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_2A_STATUS=FAIL\nRC=24\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"
        return 24
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)

    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_2A_STATUS=FAIL\nRC=25\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 25
    fi

    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q tests/unit/runtime
    ) >>"$log_file" 2>&1
    test_rc=$?

    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_2A_STATUS=FAIL\nRC=26\nTEST_RC=%s\nREASON=RUNTIME_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"
        return 26
    fi

    printf 'STAGE_2A_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nRUNTIME_IMPORT_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_2a_main "$@"
STAGE_2A_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    # 独立进程正常返回状态，不会关闭调用者的交互 shell。
    exit "$STAGE_2A_RC"
fi
return "$STAGE_2A_RC"
