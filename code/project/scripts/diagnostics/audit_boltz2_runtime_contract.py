#!/usr/bin/env python3
"""Read-only audit of the installed Boltz2 CLI and selected validated legacy references."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path


def _run(command, environment, timeout):
    completed = subprocess.run(
        command, capture_output=True, text=True, env=environment,
        timeout=timeout, check=False,
    )
    return completed.returncode, completed.stdout, completed.stderr


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--boltz-python", required=True, type=Path)
    parser.add_argument("--boltz-executable", required=True, type=Path)
    parser.add_argument("--legacy-project", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--output-root", required=True, type=Path)
    parser.add_argument("--timeout", type=int, default=60)
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)]:
            raise ValueError("CUDA_VISIBLE_DEVICES must expose exactly the requested physical GPU")
        if not args.boltz_python.is_file() or not os.access(args.boltz_python, os.X_OK) \
                or not args.boltz_executable.is_file() or not os.access(args.boltz_executable, os.X_OK):
            raise ValueError("Boltz Python or executable is absent")
        output_root = args.output_root.resolve()
        output_root.mkdir(parents=True, exist_ok=True)
        environment = dict(os.environ)
        environment.pop("PYTHONPATH", None)
        probe_code = (
            "import json, importlib.metadata as m, torch, boltz; "
            "ds=(m.packages_distributions().get('boltz') or ['boltz']); "
            "print(json.dumps({'boltz_distribution': ds[0], "
            "'boltz_version': m.version(ds[0]), 'torch_version': torch.__version__, "
            "'cuda_available': torch.cuda.is_available(), "
            "'cuda_device_count': torch.cuda.device_count(), "
            "'cuda_device_name': torch.cuda.get_device_name(0) if torch.cuda.is_available() else None}))"
        )
        probe_rc, probe_out, probe_err = _run(
            [str(args.boltz_python), "-c", probe_code], environment, args.timeout,
        )
        help_rc, help_out, help_err = _run(
            [str(args.boltz_executable), "--help"], environment, args.timeout,
        )
        predict_rc, predict_out, predict_err = _run(
            [str(args.boltz_executable), "predict", "--help"], environment, args.timeout,
        )
        (output_root / "boltz_help.txt").write_text(help_out + help_err, "utf-8")
        (output_root / "boltz_predict_help.txt").write_text(predict_out + predict_err, "utf-8")
        legacy_candidates = [
            "scripts/diagnostics/k8b5r_13g9a3r2_make_top60_boltz_yaml_dir_from_validated_schema_v1.py",
            "scripts/diagnostics/k8b5r_13g9c8h5c2_ready_candidates_boltz_resident_cache_first_observe_only.py",
            "scripts/diagnostics/k8b5r_13g9c8h5c2a_boltz_resident_confckpt_no_affinity_observe_only.py",
        ]
        legacy = []
        for relative in legacy_candidates:
            path = args.legacy_project.resolve() / relative
            legacy.append({
                "path": str(path),
                "present": path.is_file(),
                "sha256": hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None,
            })
        predict_text = predict_out + predict_err
        result = {
            "status": "PASS" if probe_rc == help_rc == predict_rc == 0 else "FAIL",
            "physical_gpu_id": args.physical_gpu_id,
            "probe_return_code": probe_rc,
            "probe": json.loads(probe_out) if probe_rc == 0 else None,
            "probe_stderr_tail": probe_err[-2000:],
            "help_return_code": help_rc,
            "predict_help_return_code": predict_rc,
            "predict_option_presence": {
                value: value in predict_text for value in (
                    "--out_dir", "--recycling_steps", "--sampling_steps",
                    "--diffusion_samples", "--override", "--use_msa_server",
                )
            },
            "help_path": str(output_root / "boltz_help.txt"),
            "predict_help_path": str(output_root / "boltz_predict_help.txt"),
            "legacy_contract_references": legacy,
            "real_model_inference_called": False,
        }
        print(json.dumps(result, sort_keys=True))
        return 0 if result["status"] == "PASS" else 1
    except (KeyError, OSError, subprocess.SubprocessError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
