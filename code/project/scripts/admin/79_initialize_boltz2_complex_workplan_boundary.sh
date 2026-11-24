#!/usr/bin/env bash
# FoldBindRL_next Stage 10Z: monomer-gated Boltz2 complex workplan and runtime-contract audit boundary.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/79_initialize_boltz2_complex_workplan_boundary.log"
    local payload="${log_root}/foldbindrl_stage10z_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10Z_STATUS=FAIL\nRC=791\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 791
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10Z_STATUS=FAIL\nRC=792\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 792
    fi
    if [ ! -f "$project/src/foldbindrl/terminal/production_monomer_gate.py" ] || \
       [ ! -f "$project/src/foldbindrl/terminal/production_workplan.py" ] || \
       [ ! -f "$project/src/foldbindrl/workers/esmfold_batch.py" ]; then
        printf 'STAGE_10Z_STATUS=FAIL\nRC=793\nREASON=STAGE_10Y_10W_OR_10B_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 793
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10Z_STATUS=FAIL\nRC=794\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 794
    fi
    mkdir -p "$payload/src/foldbindrl/workers" "$payload/scripts/data" \
        "$payload/scripts/diagnostics" "$payload/tests/unit/workers" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || return 794

    cat >"$payload/src/foldbindrl/workers/boltz2_complex.py" <<'PY'
"""Provider-neutral Boltz2 complex requests gated by production monomer evidence."""

from __future__ import annotations

import hashlib
import os
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.terminal.structure_reward import complex_cache_key


BOLTZ2_COMPLEX_WORKPLAN_CONTRACT = "boltz2-complex-execution-workplan-v1"


class Boltz2ComplexError(ValueError):
    pass


def build_boltz2_complex_workplan(
    *,
    monomer_gate: Mapping[str, Any],
    monomer_gate_sha256: str,
    terminal_workplan: Mapping[str, Any],
    terminal_workplan_sha256: str,
    receptor_path: str | Path,
    receptor_sha256: str,
    receptor_chain_id: str,
    receptor_sequence: str,
) -> dict[str, Any]:
    if monomer_gate.get("contract") != "production-scaffold-conditioned-monomer-gate-v1" \
            or monomer_gate.get("production_monomer_gate_status") != "COMPLETE":
        raise Boltz2ComplexError("production monomer gate is incomplete")
    if monomer_gate.get("terminal_workplan_sha256") != terminal_workplan_sha256:
        raise Boltz2ComplexError("monomer gate and terminal workplan provenance differ")
    if terminal_workplan.get("contract") != "packing-bound-structure-terminal-workplan-v1":
        raise Boltz2ComplexError("terminal workplan contract is unsupported")
    if int(monomer_gate.get("mcts_backup_count", -1)) != 0 \
            or int(monomer_gate.get("rl_replay_record_count", -1)) != 0:
        raise Boltz2ComplexError("monomer gate already contains downstream learning state")
    path = Path(receptor_path).resolve()
    if not path.is_file() or sha256_file(path) != receptor_sha256 \
            or receptor_sha256 != terminal_workplan.get("receptor_sha256"):
        raise Boltz2ComplexError("normalized receptor identity differs")
    if len(receptor_chain_id) != 1 or not receptor_sequence:
        raise Boltz2ComplexError("normalized receptor chain or sequence is absent")
    config = terminal_workplan.get("config")
    if not isinstance(config, Mapping):
        raise Boltz2ComplexError("terminal Boltz configuration is absent")
    provider_id = str(config["boltz_provider_id"])
    model_version = str(config["boltz_model_version"])
    config_fingerprint = str(terminal_workplan["boltz_config_fingerprint"])
    eligible = monomer_gate.get("boltz_eligible_complex_requests")
    if not isinstance(eligible, list) or len(eligible) != int(
        monomer_gate.get("boltz_prediction_request_count", -1)
    ):
        raise Boltz2ComplexError("Boltz-eligible request inventory differs")
    tasks = []
    seen: set[str] = set()
    for request in sorted(eligible, key=lambda value: str(value["request_cache_key"])):
        key = str(request["request_cache_key"])
        binder = str(request["binder_sequence"])
        expected = complex_cache_key(
            receptor_sha256=receptor_sha256,
            binder_sequence=binder,
            provider_id=provider_id,
            model_version=model_version,
            config_fingerprint=config_fingerprint,
        )
        if key != expected or key in seen \
                or request.get("submission_status") != "READY_AFTER_MONOMER_GATE" \
                or request.get("provider_id") != provider_id \
                or request.get("model_version") != model_version \
                or request.get("config_fingerprint") != config_fingerprint:
            raise Boltz2ComplexError("Boltz request identity, readiness, or uniqueness differs")
        seen.add(key)
        roots = tuple(sorted(str(value) for value in request.get("root_ids", [])))
        if not roots:
            raise Boltz2ComplexError("Boltz request has no eligible roots")
        tasks.append({
            "task_id": key,
            "request_cache_key": key,
            "root_ids": list(roots),
            "receptor_resource": {
                "path": str(path),
                "sha256": receptor_sha256,
                "source_chain_id": receptor_chain_id,
                "boltz_chain_id": "A",
                "sequence": receptor_sequence,
                "sequence_length": len(receptor_sequence),
            },
            "binder_resource": {
                "boltz_chain_id": "B",
                "sequence": binder,
                "sequence_length": len(binder),
            },
            "provider_id": provider_id,
            "model_version": model_version,
            "config_fingerprint": config_fingerprint,
            "recycling_steps": int(config["boltz_recycling_steps"]),
            "sampling_steps": int(config["boltz_sampling_steps"]),
            "diffusion_samples": int(config["boltz_diffusion_samples"]),
            "prediction_status": "PENDING_RUNTIME_CONTRACT",
        })
    core = {
        "contract": BOLTZ2_COMPLEX_WORKPLAN_CONTRACT,
        "target_id": monomer_gate["target_id"],
        "production_monomer_gate_sha256": monomer_gate_sha256,
        "terminal_workplan_sha256": terminal_workplan_sha256,
        "receptor_sha256": receptor_sha256,
        "provider_id": provider_id,
        "model_version": model_version,
        "config_fingerprint": config_fingerprint,
        "task_count": len(tasks),
        "eligible_root_count": len({root for task in tasks for root in task["root_ids"]}),
        "tasks": tasks,
        "sequence_deduplication_ready": True,
        "input_schema_status": "PENDING_INSTALLED_BOLTZ_RUNTIME_AUDIT",
        "execution_status": "PENDING",
        "real_boltz_called": False,
        "mcts_backup_count": 0,
        "rl_replay_record_count": 0,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }
    return {**core, "workplan_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}


class Boltz2ComplexWorkplanStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "boltz2_complex_workplans"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str, bool]:
        if document.get("contract") != BOLTZ2_COMPLEX_WORKPLAN_CONTRACT:
            raise Boltz2ComplexError("unsupported Boltz2 workplan contract")
        payload = canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise Boltz2ComplexError("content-addressed Boltz2 workplan collision")
        if not output.exists():
            temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        return output, digest, sha256_file(output) == digest
PY

    cat >"$payload/scripts/data/build_boltz2_complex_workplan.py" <<'PY'
#!/usr/bin/env python3
"""Build the 29-request provider-neutral Boltz2 workplan after monomer gating."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from Bio.Data.PDBData import protein_letters_3to1

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.workers.boltz2_complex import (
    Boltz2ComplexError,
    Boltz2ComplexWorkplanStore,
    build_boltz2_complex_workplan,
)


def _chain_sequence(loaded, chain_id: str) -> str:
    if chain_id not in loaded.first_model:
        raise Boltz2ComplexError(f"normalized receptor chain is absent: {chain_id}")
    values = []
    for residue in loaded.first_model[chain_id]:
        if str(residue.id[0]).strip():
            continue
        value = protein_letters_3to1.get(str(residue.resname).strip().upper())
        if value is None:
            raise Boltz2ComplexError(f"unsupported receptor residue: {residue.resname}")
        values.append(value)
    if not values:
        raise Boltz2ComplexError("normalized receptor sequence is empty")
    return "".join(values)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--monomer-gate-artifact", required=True, type=Path)
    parser.add_argument("--terminal-workplan", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        gate_path, gate = load_content_addressed(
            args.monomer_gate_artifact, "production-scaffold-conditioned-monomer-gate-v1",
        )
        terminal_path, terminal = load_content_addressed(
            args.terminal_workplan, "packing-bound-structure-terminal-workplan-v1",
        )
        manifest_bytes = args.target_manifest.resolve().read_bytes()
        if sha256_file(args.target_manifest) != terminal.get("target_manifest_sha256"):
            raise Boltz2ComplexError("target manifest differs from terminal workplan")
        manifest = json.loads(manifest_bytes)
        normalized = manifest["normalized_receptor"]
        resources = args.project_root.resolve() / "resources"
        receptor = (resources / str(normalized["path"])).resolve()
        if not receptor.is_relative_to(resources):
            raise Boltz2ComplexError("normalized receptor path escapes resources")
        sequence = _chain_sequence(StructureLoader().load(receptor), str(normalized["chain_id"]))
        document = build_boltz2_complex_workplan(
            monomer_gate=gate,
            monomer_gate_sha256=gate_path.stem,
            terminal_workplan=terminal,
            terminal_workplan_sha256=terminal_path.stem,
            receptor_path=receptor,
            receptor_sha256=str(normalized["sha256"]),
            receptor_chain_id=str(normalized["chain_id"]),
            receptor_sequence=sequence,
        )
        cache_path = artifact_sha = None
        verified = False
        if args.write:
            cache_path, artifact_sha, verified = Boltz2ComplexWorkplanStore(
                args.project_root
            ).write(document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "task_count": document["task_count"],
            "eligible_root_count": document["eligible_root_count"],
            "receptor_sequence_length": len(sequence),
            "provider_id": document["provider_id"],
            "model_version": document["model_version"],
            "input_schema_status": document["input_schema_status"],
            "execution_status": document["execution_status"],
            "real_boltz_called": False,
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": verified,
        }, sort_keys=True))
        return 0
    except (Boltz2ComplexError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/scripts/diagnostics/audit_terminal_dssp_missing_positions.py" <<'PY'
#!/usr/bin/env python3
"""Audit where the one missing DSSP annotation occurs in terminal ESMFold records."""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.workers.esmfold_batch import ESMFoldRecordStore


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--esmfold-run-artifact", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        _, run = load_content_addressed(
            args.esmfold_run_artifact, "terminal-workplan-esmfold-batch-run-v1",
        )
        store = ESMFoldRecordStore(args.project_root)
        position_counts, label_counts, category_counts = Counter(), Counter(), Counter()
        records = []
        for key in run["request_cache_keys"]:
            record = store.load(str(key))
            if record is None:
                raise ValueError(f"missing ESMFold record: {key}")
            length = int(record["sequence_length"])
            positions = tuple(int(value) for value in record.get("dssp_missing_annotation_positions", []))
            labels = tuple(str(value) for value in record.get("dssp_missing_annotation_residue_labels", []))
            for position in positions:
                category = "N_TERMINUS" if position == 1 else (
                    "C_TERMINUS" if position == length else "INTERNAL"
                )
                position_counts[str(position)] += 1
                category_counts[category] += 1
            label_counts.update(labels)
            records.append({
                "request_cache_key": key,
                "sequence_length": length,
                "missing_positions": list(positions),
                "missing_residue_labels": list(labels),
            })
        print(json.dumps({
            "status": "PASS",
            "record_count": len(records),
            "missing_annotation_count_total": sum(position_counts.values()),
            "missing_category_counts": dict(sorted(category_counts.items())),
            "missing_position_counts": dict(sorted(position_counts.items(), key=lambda x: int(x[0]))),
            "missing_residue_label_counts": dict(sorted(label_counts.items())),
            "all_records_missing_exactly_one": all(len(value["missing_positions"]) == 1 for value in records),
            "all_missing_at_n_terminus": category_counts["N_TERMINUS"] == len(records),
            "all_missing_at_c_terminus": category_counts["C_TERMINUS"] == len(records),
            "internal_missing_count": category_counts["INTERNAL"],
        }, sort_keys=True))
        return 0
    except (KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/scripts/diagnostics/audit_boltz2_runtime_contract.py" <<'PY'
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
PY

    cat >"$payload/tests/unit/workers/test_boltz2_complex.py" <<'PY'
import json

from foldbindrl.context.generalized_multi_scaffold import sha256_file
from foldbindrl.terminal.structure_reward import complex_cache_key
from foldbindrl.workers.boltz2_complex import build_boltz2_complex_workplan


def test_monomer_gate_is_the_only_source_of_boltz_tasks(tmp_path):
    receptor = tmp_path / "receptor.pdb"
    receptor.write_text("TEST\n", "utf-8")
    receptor_sha = sha256_file(receptor)
    config_fp = "f" * 64
    key = complex_cache_key(
        receptor_sha256=receptor_sha, binder_sequence="ACDE",
        provider_id="boltz2-cli-complex-v1", model_version="boltz2",
        config_fingerprint=config_fp,
    )
    terminal = {
        "contract": "packing-bound-structure-terminal-workplan-v1",
        "receptor_sha256": receptor_sha,
        "config": {
            "boltz_provider_id": "boltz2-cli-complex-v1",
            "boltz_model_version": "boltz2",
            "boltz_recycling_steps": 3,
            "boltz_sampling_steps": 200,
            "boltz_diffusion_samples": 1,
        },
        "boltz_config_fingerprint": config_fp,
    }
    gate = {
        "contract": "production-scaffold-conditioned-monomer-gate-v1",
        "production_monomer_gate_status": "COMPLETE",
        "terminal_workplan_sha256": "b" * 64,
        "target_id": "target",
        "mcts_backup_count": 0,
        "rl_replay_record_count": 0,
        "boltz_prediction_request_count": 1,
        "boltz_eligible_complex_requests": [{
            "request_cache_key": key,
            "binder_sequence": "ACDE",
            "root_ids": ["a" * 64],
            "provider_id": "boltz2-cli-complex-v1",
            "model_version": "boltz2",
            "config_fingerprint": config_fp,
            "submission_status": "READY_AFTER_MONOMER_GATE",
        }],
    }
    result = build_boltz2_complex_workplan(
        monomer_gate=gate, monomer_gate_sha256="c" * 64,
        terminal_workplan=terminal, terminal_workplan_sha256="b" * 64,
        receptor_path=receptor, receptor_sha256=receptor_sha,
        receptor_chain_id="A", receptor_sequence="ACDEFG",
    )
    assert result["task_count"] == 1
    assert result["tasks"][0]["prediction_status"] == "PENDING_RUNTIME_CONTRACT"
    assert result["real_boltz_called"] is False
PY

    cat >"$payload/docs/architecture/boltz2_complex_workplan_boundary.md" <<'MD'
# Monomer-gated Boltz2 complex boundary

Only candidates that passed the frozen scaffold-conditioned monomer gate may
enter this workplan. Requests are deduplicated by normalized receptor digest,
binder sequence, provider identity, model version, and frozen configuration.

The workplan is provider-neutral until the exact installed Boltz CLI version,
predict options, and validated input schema are audited. This prevents silently
using a legacy or version-incompatible YAML contract. No inference, MCTS backup,
or RL replay mutation occurs in this stage.
MD

    install -m 0644 "$payload/src/foldbindrl/workers/boltz2_complex.py" \
        "$project/src/foldbindrl/workers/boltz2_complex.py" >>"$log_file" 2>&1 || return 795
    install -m 0750 "$payload/scripts/data/build_boltz2_complex_workplan.py" \
        "$project/scripts/data/build_boltz2_complex_workplan.py" >>"$log_file" 2>&1 || return 795
    install -m 0750 "$payload/scripts/diagnostics/audit_terminal_dssp_missing_positions.py" \
        "$project/scripts/diagnostics/audit_terminal_dssp_missing_positions.py" \
        >>"$log_file" 2>&1 || return 795
    install -m 0750 "$payload/scripts/diagnostics/audit_boltz2_runtime_contract.py" \
        "$project/scripts/diagnostics/audit_boltz2_runtime_contract.py" \
        >>"$log_file" 2>&1 || return 795
    install -m 0644 "$payload/tests/unit/workers/test_boltz2_complex.py" \
        "$project/tests/unit/workers/test_boltz2_complex.py" >>"$log_file" 2>&1 || return 795
    install -m 0644 "$payload/docs/architecture/boltz2_complex_workplan_boundary.md" \
        "$project/docs/architecture/boltz2_complex_workplan_boundary.md" \
        >>"$log_file" 2>&1 || return 795

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10Z_STATUS=FAIL\nRC=796\nTEST_RC=%s\nREASON=BOLTZ2_BOUNDARY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 796
    fi
    printf '%s\n' \
        'STAGE_10Z_STATUS=PASS' \
        'RC=0' \
        "PROJECT=$project" \
        "PYTHON=$python_bin" \
        'MONOMER_GATED_BOLTZ2_WORKPLAN_READY=true' \
        'RECEPTOR_SEQUENCE_DEDUPLICATED_REQUESTS_READY=true' \
        'DSSP_MISSING_POSITION_AUDIT_READY=true' \
        'INSTALLED_BOLTZ_RUNTIME_AUDIT_READY=true' \
        'LEGACY_CONTRACT_REFERENCE_AUDIT_READY=true' \
        'REAL_BOLTZ_INFERENCE_PENDING=true' \
        'MCTS_BACKUP_COUNT=0' \
        'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" \
        "LOG=$log_file"
}

main "$@"
exit $?
