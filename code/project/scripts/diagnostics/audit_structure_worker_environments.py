#!/usr/bin/env python3
"""Read-only audit of isolated ESMFold/Boltz environments and legacy worker entry points."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path


PROBE = r'''
import importlib.metadata, importlib.util, json, platform
modules = {name: importlib.util.find_spec(name) is not None for name in MODULE_NAMES}
result = {"python": platform.python_version(), "modules": modules}
try:
    import torch
    result.update({"torch_version": torch.__version__, "cuda_available": torch.cuda.is_available(),
                   "cuda_device_count": torch.cuda.device_count(),
                   "cuda_device_name": torch.cuda.get_device_name(0) if torch.cuda.is_available() else None})
except Exception as error:
    result["torch_error"] = f"{type(error).__name__}: {error}"
print(json.dumps(result, sort_keys=True))
'''


def _probe(executable: Path, module_names: tuple[str, ...], timeout: int) -> dict:
    if not executable.is_file() or not os.access(executable, os.X_OK):
        return {"executable": str(executable), "status": "MISSING"}
    code = "MODULE_NAMES=" + repr(module_names) + "\n" + PROBE
    environment = os.environ.copy()
    environment.pop("PYTHONPATH", None)
    completed = subprocess.run(
        [str(executable), "-c", code], capture_output=True, text=True,
        timeout=timeout, env=environment, check=False,
    )
    parsed = None
    if completed.returncode == 0:
        try:
            parsed = json.loads(completed.stdout.strip())
        except json.JSONDecodeError:
            pass
    bin_root = executable.parent
    entry_points = sorted(
        item.name for item in bin_root.iterdir()
        if item.is_file() and re.search(r"esm|fold|boltz", item.name, re.IGNORECASE)
    )[:100]
    return {
        "executable": str(executable), "status": "PASS" if parsed is not None else "FAIL",
        "return_code": completed.returncode, "probe": parsed,
        "stderr_tail": completed.stderr.strip()[-2000:], "candidate_entry_points": entry_points,
    }


def _legacy_matches(root: Path) -> list[dict]:
    if not root.is_dir():
        return []
    allowed = {".py", ".sh", ".yaml", ".yml", ".toml", ".md"}
    excluded = {"cache", "runs", ".git", "data", "resources", "__pycache__"}
    matches = []
    root_files = [path for path in root.iterdir() if path.is_file()]
    recursive_files = []
    for directory in (root / "scripts", root / "src", root / "workers", root / "configs"):
        if directory.is_dir():
            recursive_files.extend(directory.rglob("*"))
    for path in [*root_files, *recursive_files]:
        if len(matches) >= 200:
            break
        if not path.is_file() or path.suffix.lower() not in allowed \
                or any(part in excluded for part in path.relative_to(root).parts):
            continue
        try:
            if path.stat().st_size > 2_000_000:
                continue
            for number, line in enumerate(path.read_text("utf-8", errors="ignore").splitlines(), 1):
                if re.search(r"esmfold|boltz", line, re.IGNORECASE):
                    matches.append({"path": str(path), "line": number})
                    break
        except OSError:
            continue
    unique = {(item["path"], item["line"]): item for item in matches}
    return [unique[key] for key in sorted(unique)]


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--esmfold-python", required=True, type=Path)
    parser.add_argument("--boltz-python", required=True, type=Path)
    parser.add_argument("--legacy-project", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--timeout", type=int, default=60)
    args = parser.parse_args(argv)
    visible = os.environ.get("CUDA_VISIBLE_DEVICES", "")
    if [value.strip() for value in visible.split(",") if value.strip()] != [str(args.physical_gpu_id)]:
        print(json.dumps({
            "status": "FAIL", "reason": "CUDA_VISIBLE_DEVICES must expose exactly physical GPU id",
        }, sort_keys=True)); return 1
    try:
        esmfold = _probe(args.esmfold_python, ("torch", "esm"), args.timeout)
        boltz = _probe(args.boltz_python, ("torch", "boltz"), args.timeout)
        legacy = _legacy_matches(args.legacy_project.resolve())
        print(json.dumps({
            "status": "PASS", "physical_gpu_id": args.physical_gpu_id,
            "cuda_visible_devices": visible, "esmfold_environment": esmfold,
            "boltz_environment": boltz, "legacy_worker_reference_count": len(legacy),
            "legacy_worker_references": legacy,
            "real_model_inference_called": False, "environment_mutated": False,
        }, sort_keys=True)); return 0
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
