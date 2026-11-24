#!/usr/bin/env python3
"""
FoldBindRL 新架构主环境兼容性审计脚本。

本脚本的职责
------------
1. 检查当前 Python 解释器及 Conda 环境信息。
2. 检查新 FoldBindRL 核心开发阶段需要的基础 Python 依赖。
3. 检查当前环境中的 ``foldbindrl`` 包究竟指向旧项目、新项目，
   还是尚未安装。
4. 判断当前环境是否存在新旧项目包名冲突风险。
5. 将完整结果保存为 JSON，终端只输出精简摘要。

本脚本不会执行的操作
--------------------
1. 不安装或卸载任何 Python 包。
2. 不修改 Conda 环境。
3. 不导入或启动 ESMFold、Boltz、PyRosetta worker。
4. 不修改旧 FoldBindRL 项目。
5. 不创建新项目的可编辑安装。

设计原则
--------
这个脚本是只读审计工具。它可以在旧 ``foldbindrl_main`` 环境中安全运行，
用于判断该环境能否作为新环境的克隆基础。
"""

from __future__ import annotations

import argparse
import importlib
import importlib.metadata
import importlib.util
import json
import os
import platform
import subprocess
import sys
from datetime import datetime
from pathlib import Path
from typing import Any


# 新框架核心开发阶段所需的基础依赖。
#
# 第一列是 Python import 名称；
# 第二列是 pip/Conda distribution 名称。
#
# 当前阶段暂不检查 ESMFold、Boltz 和 PyRosetta：
# 它们由各自独立环境和 run-scoped resident worker 管理。
REQUIRED_MODULES: tuple[tuple[str, str], ...] = (
    ("numpy", "numpy"),
    ("yaml", "PyYAML"),
    ("torch", "torch"),
    ("pandas", "pandas"),
    ("scipy", "scipy"),
    ("Bio", "biopython"),
    ("networkx", "networkx"),
    ("pytest", "pytest"),
)

# 这些依赖不是建立第一批数据类的硬要求，
# 但后续骨架索引、配置校验和机器学习流程可能会用到。
OPTIONAL_MODULES: tuple[tuple[str, str], ...] = (
    ("pyarrow", "pyarrow"),
    ("sklearn", "scikit-learn"),
    ("pydantic", "pydantic"),
)


def parse_args() -> argparse.Namespace:
    """解析命令行参数。"""

    parser = argparse.ArgumentParser(
        description="审计 FoldBindRL 新架构对当前主环境的兼容性。"
    )

    parser.add_argument(
        "--project-root",
        type=Path,
        default=None,
        help=(
            "新项目根目录。未指定时，根据当前脚本所在位置自动推断。"
        ),
    )

    parser.add_argument(
        "--legacy-root",
        type=Path,
        default=None,
        help="旧 FoldBindRL 项目根目录，用于识别旧包路径。",
    )

    parser.add_argument(
        "--report-root",
        type=Path,
        default=Path("/tmp/a_x"),
        help="审计报告根目录，默认写入 /tmp/a_x。",
    )

    return parser.parse_args()


def resolve_project_root(value: Path | None) -> Path:
    """
    解析新项目根目录。

    当前脚本位于：
        <project>/scripts/admin/00_audit_main_environment.py

    因此 ``parents[2]`` 对应项目根目录。这里不写死
    ``FoldBindRL_next``，保证以后仓库改名后脚本仍然有效。
    """

    if value is not None:
        return value.expanduser().resolve()

    return Path(__file__).resolve().parents[2]


def safe_distribution_version(distribution_name: str) -> str | None:
    """
    安全读取 Python distribution 版本。

    某些模块可以正常导入，但 distribution 名称可能不同，
    因此读取失败时返回 None，而不是让审计脚本中断。
    """

    try:
        return importlib.metadata.version(distribution_name)
    except importlib.metadata.PackageNotFoundError:
        return None
    except Exception:
        return None


def inspect_module(
    import_name: str,
    distribution_name: str,
) -> dict[str, Any]:
    """
    检查一个 Python 模块是否能够正常导入。

    返回内容包括：
    - 是否可导入；
    - distribution 版本；
    - 模块文件路径；
    - 导入错误。
    """

    record: dict[str, Any] = {
        "import_name": import_name,
        "distribution_name": distribution_name,
        "available": False,
        "version": safe_distribution_version(distribution_name),
        "module_file": None,
        "error": None,
    }

    try:
        module = importlib.import_module(import_name)

        record["available"] = True
        record["module_file"] = getattr(module, "__file__", None)

        # 某些包没有标准 distribution metadata，
        # 尝试读取模块自身的 __version__ 作为补充。
        if record["version"] is None:
            module_version = getattr(module, "__version__", None)
            if module_version is not None:
                record["version"] = str(module_version)

    except Exception as exc:
        record["error"] = f"{type(exc).__name__}: {exc}"

    return record


def inspect_current_foldbindrl_resolution() -> dict[str, Any]:
    """
    检查当前解释器解析 ``foldbindrl`` 时实际找到的位置。

    这里只调用 ``find_spec``，不主动导入旧 FoldBindRL 的业务代码，
    从而减少历史模块产生副作用的风险。
    """

    result: dict[str, Any] = {
        "found": False,
        "origin": None,
        "search_locations": [],
        "distribution_version": safe_distribution_version("foldbindrl"),
        "error": None,
    }

    try:
        spec = importlib.util.find_spec("foldbindrl")

        if spec is None:
            return result

        result["found"] = True
        result["origin"] = spec.origin

        if spec.submodule_search_locations is not None:
            result["search_locations"] = [
                str(Path(item).expanduser().resolve())
                for item in spec.submodule_search_locations
            ]

    except Exception as exc:
        result["error"] = f"{type(exc).__name__}: {exc}"

    return result


def path_is_within(candidate: str | None, root: Path | None) -> bool:
    """
    判断一个路径是否位于指定根目录下。

    resolve 和 relative_to 可以避免仅靠字符串前缀判断造成误判。
    """

    if not candidate or root is None:
        return False

    try:
        candidate_path = Path(candidate).expanduser().resolve()
        root_path = root.expanduser().resolve()
        candidate_path.relative_to(root_path)
        return True
    except (ValueError, OSError):
        return False


def classify_foldbindrl_resolution(
    resolution: dict[str, Any],
    project_root: Path,
    legacy_root: Path | None,
) -> dict[str, Any]:
    """
    判断当前 ``foldbindrl`` 包解析到了哪里。

    可能结果：
    - NEW_PROJECT：当前指向新项目；
    - LEGACY_PROJECT：当前指向旧项目；
    - OTHER_LOCATION：指向其他安装位置；
    - NOT_FOUND：当前没有可解析的 foldbindrl 包。
    """

    candidate_paths: list[str] = []

    origin = resolution.get("origin")
    if isinstance(origin, str):
        candidate_paths.append(origin)

    for item in resolution.get("search_locations", []):
        if isinstance(item, str):
            candidate_paths.append(item)

    points_to_new = any(
        path_is_within(path, project_root)
        for path in candidate_paths
    )

    points_to_legacy = any(
        path_is_within(path, legacy_root)
        for path in candidate_paths
    )

    if not resolution.get("found"):
        classification = "NOT_FOUND"
    elif points_to_new:
        classification = "NEW_PROJECT"
    elif points_to_legacy:
        classification = "LEGACY_PROJECT"
    else:
        classification = "OTHER_LOCATION"

    return {
        "classification": classification,
        "points_to_new_project": points_to_new,
        "points_to_legacy_project": points_to_legacy,
        "candidate_paths": candidate_paths,
    }


def inspect_torch_runtime(
    required_records: list[dict[str, Any]],
) -> dict[str, Any]:
    """
    读取 PyTorch 和 CUDA 的基础信息。

    这里只查询运行时状态，不创建模型，也不分配大块 GPU 显存。
    """

    torch_record = next(
        (
            item
            for item in required_records
            if item["import_name"] == "torch"
        ),
        None,
    )

    if not torch_record or not torch_record["available"]:
        return {
            "available": False,
            "torch_version": None,
            "cuda_available": False,
            "cuda_version": None,
            "device_count": 0,
            "error": torch_record.get("error") if torch_record else None,
        }

    try:
        import torch

        return {
            "available": True,
            "torch_version": str(torch.__version__),
            "cuda_available": bool(torch.cuda.is_available()),
            "cuda_version": torch.version.cuda,
            "device_count": (
                int(torch.cuda.device_count())
                if torch.cuda.is_available()
                else 0
            ),
            "error": None,
        }
    except Exception as exc:
        return {
            "available": False,
            "torch_version": None,
            "cuda_available": False,
            "cuda_version": None,
            "device_count": 0,
            "error": f"{type(exc).__name__}: {exc}",
        }


def inspect_subprocess_with_new_src(
    project_root: Path,
) -> dict[str, Any]:
    """
    在独立子进程中把新项目 ``src`` 放到 PYTHONPATH 最前面，
    再检查 ``foldbindrl`` 的解析位置。

    该测试不会修改当前环境。它用于发现以下问题：

    1. 新项目还没有 ``__init__.py``，导致旧的常规包覆盖新命名空间包；
    2. 旧项目的 editable install 优先级仍然高于新源码；
    3. 新项目 src layout 配置不完整。
    """

    src_root = project_root / "src"

    code = r"""
import importlib.util
import json

spec = importlib.util.find_spec("foldbindrl")

result = {
    "found": spec is not None,
    "origin": None if spec is None else spec.origin,
    "search_locations": [],
}

if spec is not None and spec.submodule_search_locations is not None:
    result["search_locations"] = list(spec.submodule_search_locations)

print(json.dumps(result, ensure_ascii=False))
"""

    env = os.environ.copy()
    current_pythonpath = env.get("PYTHONPATH", "")

    env["PYTHONPATH"] = (
        str(src_root)
        if not current_pythonpath
        else str(src_root) + os.pathsep + current_pythonpath
    )

    try:
        completed = subprocess.run(
            [sys.executable, "-c", code],
            check=False,
            capture_output=True,
            text=True,
            env=env,
            timeout=30,
        )

        parsed: dict[str, Any] | None = None

        if completed.returncode == 0 and completed.stdout.strip():
            try:
                parsed = json.loads(completed.stdout.strip())
            except json.JSONDecodeError:
                parsed = None

        return {
            "return_code": completed.returncode,
            "stdout": completed.stdout.strip(),
            "stderr": completed.stderr.strip(),
            "parsed": parsed,
        }

    except Exception as exc:
        return {
            "return_code": None,
            "stdout": "",
            "stderr": "",
            "parsed": None,
            "error": f"{type(exc).__name__}: {exc}",
        }


def main() -> int:
    """执行完整的只读环境审计。"""

    args = parse_args()

    project_root = resolve_project_root(args.project_root)
    legacy_root = (
        args.legacy_root.expanduser().resolve()
        if args.legacy_root is not None
        else None
    )

    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    report_dir = (
        args.report_root.expanduser().resolve()
        / f"foldbindrl_next_env_audit_{timestamp}"
    )
    report_dir.mkdir(parents=True, exist_ok=True)

    required_records = [
        inspect_module(import_name, distribution_name)
        for import_name, distribution_name in REQUIRED_MODULES
    ]

    optional_records = [
        inspect_module(import_name, distribution_name)
        for import_name, distribution_name in OPTIONAL_MODULES
    ]

    missing_required = [
        item["import_name"]
        for item in required_records
        if not item["available"]
    ]

    current_resolution = inspect_current_foldbindrl_resolution()

    resolution_classification = classify_foldbindrl_resolution(
        resolution=current_resolution,
        project_root=project_root,
        legacy_root=legacy_root,
    )

    src_subprocess = inspect_subprocess_with_new_src(project_root)

    # 检查将 src 置于 PYTHONPATH 后，是否确实解析到新项目。
    subprocess_points_to_new = False
    parsed_subprocess = src_subprocess.get("parsed")

    if isinstance(parsed_subprocess, dict):
        subprocess_paths: list[str] = []

        subprocess_origin = parsed_subprocess.get("origin")
        if isinstance(subprocess_origin, str):
            subprocess_paths.append(subprocess_origin)

        for item in parsed_subprocess.get("search_locations", []):
            if isinstance(item, str):
                subprocess_paths.append(item)

        subprocess_points_to_new = any(
            path_is_within(path, project_root)
            for path in subprocess_paths
        )

    dependencies_ok = len(missing_required) == 0

    # 只要当前环境绑定了旧项目，就不建议在原环境中直接安装新项目。
    legacy_binding_detected = bool(
        resolution_classification["points_to_legacy_project"]
    )

    if not dependencies_ok:
        audit_status = "FAIL"
        recommendation = "FIX_REQUIRED_DEPENDENCIES"
    elif legacy_binding_detected:
        audit_status = "PASS_WITH_ISOLATION_REQUIRED"
        recommendation = "CLONE_FOLDBINDRL_MAIN_TO_V2"
    else:
        audit_status = "PASS"
        recommendation = "ENVIRONMENT_CAN_BE_USED_AS_BASE"

    report: dict[str, Any] = {
        "audit_version": "0.1.0",
        "timestamp": timestamp,
        "audit_status": audit_status,
        "recommendation": recommendation,
        "project_root": str(project_root),
        "legacy_root": str(legacy_root) if legacy_root else None,
        "runtime": {
            "python_executable": sys.executable,
            "python_version": platform.python_version(),
            "platform": platform.platform(),
            "conda_prefix": os.environ.get("CONDA_PREFIX"),
            "working_directory": str(Path.cwd().resolve()),
        },
        "required_modules": required_records,
        "optional_modules": optional_records,
        "missing_required_modules": missing_required,
        "torch_runtime": inspect_torch_runtime(required_records),
        "current_foldbindrl_resolution": current_resolution,
        "resolution_classification": resolution_classification,
        "new_src_subprocess_test": src_subprocess,
        "new_src_resolves_to_new_project": subprocess_points_to_new,
        "legacy_binding_detected": legacy_binding_detected,
        "safe_conclusions": {
            "dependencies_usable": dependencies_ok,
            "direct_shared_editable_install_recommended": False,
            "recommended_new_environment_name": "foldbindrl_main_v2",
        },
    }

    report_path = report_dir / "environment_audit.json"

    with report_path.open("w", encoding="utf-8") as handle:
        json.dump(
            report,
            handle,
            ensure_ascii=False,
            indent=2,
            sort_keys=True,
        )
        handle.write("\n")

    # 终端仅打印关键状态，完整信息保存在 JSON 报告中。
    current_class = resolution_classification["classification"]

    print(f"ENV_AUDIT_STATUS={audit_status}")
    print(f"PYTHON={sys.executable}")
    print(f"PYTHON_VERSION={platform.python_version()}")
    print(f"REQUIRED_MISSING_COUNT={len(missing_required)}")
    print(f"CURRENT_FOLDBINDRL_RESOLUTION={current_class}")
    print(f"LEGACY_BINDING_DETECTED={legacy_binding_detected}")
    print(
        "NEW_SRC_RESOLVES_TO_NEW_PROJECT="
        f"{subprocess_points_to_new}"
    )
    print(f"RECOMMENDATION={recommendation}")
    print(f"REPORT={report_path}")

    # 缺少硬依赖才返回非零。
    # 旧包绑定属于隔离要求，不代表环境依赖本身不可用。
    return 0 if dependencies_ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
