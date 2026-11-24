#!/usr/bin/env bash
# FoldBindRL_next Stage 10AA_R1: bind explicit offline Boltz2 assets to runtime identity.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/81_repair_boltz2_offline_asset_binding.log"
    local module="$project/src/foldbindrl/workers/boltz2_cli_complex.py"
    local runner="$project/scripts/run/run_boltz2_complex_workplan.py"
    local test_file="$project/tests/unit/workers/test_boltz2_cli_complex.py"
    local diagnostic="$project/scripts/diagnostics/audit_boltz2_offline_assets.py"
    local backup_root="${log_root}/boltz2_offline_asset_binding_backup.81.$$"
    local patch_rc=0
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10AA_R1_STATUS=FAIL\nRC=811\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 811
    fi
    if [ ! -x "$python_bin" ] || [ ! -f "$module" ] || \
       [ ! -f "$runner" ] || [ ! -f "$test_file" ]; then
        printf 'STAGE_10AA_R1_STATUS=FAIL\nRC=812\nREASON=STAGE_10AA_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 812
    fi

    if grep -q 'BOLTZ2_OFFLINE_ASSET_CONTRACT' "$module" && \
       grep -q '"--boltz-cache"' "$runner"; then
        printf '[INFO] offline asset binding already installed\n' >>"$log_file"
    else
        mkdir -p "$backup_root" || return 813
        cp "$module" "$backup_root/boltz2_cli_complex.py.before_stage10aa_r1" || return 813
        cp "$runner" "$backup_root/run_boltz2_complex_workplan.py.before_stage10aa_r1" || return 813
        cp "$test_file" "$backup_root/test_boltz2_cli_complex.py.before_stage10aa_r1" || return 813

        MODULE="$module" RUNNER="$runner" TEST_FILE="$test_file" \
        "$python_bin" - <<'PY' >>"$log_file" 2>&1
import os
from pathlib import Path


def replace_once(text, old, new, label):
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"{label}: expected one anchor, found {count}")
    return text.replace(old, new, 1)


module_path = Path(os.environ["MODULE"])
runner_path = Path(os.environ["RUNNER"])
test_path = Path(os.environ["TEST_FILE"])
module = module_path.read_text("utf-8")
runner = runner_path.read_text("utf-8")
tests = test_path.read_text("utf-8")

module = replace_once(
    module,
    'BOLTZ2_RUN_CONTRACT = "boltz2-complex-batch-run-v1"\n',
    'BOLTZ2_RUN_CONTRACT = "boltz2-complex-batch-run-v1"\n'
    'BOLTZ2_OFFLINE_ASSET_CONTRACT = "boltz2-offline-runtime-assets-v1"\n',
    "offline asset contract",
)
module = replace_once(
    module,
    'class Boltz2CLIError(ValueError):\n    pass\n\n\n@dataclass(frozen=True)\n',
    '''class Boltz2CLIError(ValueError):
    pass


def audit_boltz2_offline_assets(cache_root: str | Path) -> dict[str, Any]:
    root = Path(cache_root).expanduser().resolve()
    if not root.is_dir():
        raise Boltz2CLIError("Boltz offline cache root is absent")
    required = {
        "mols_archive_sha256": root / "mols.tar",
        "structure_checkpoint_sha256": root / "boltz2_conf.ckpt",
        "affinity_checkpoint_sha256": root / "boltz2_aff.ckpt",
    }
    for name, path in required.items():
        if not path.is_file() or path.stat().st_size < 1:
            raise Boltz2CLIError(f"required offline Boltz asset is absent or empty: {path}")
    mols = root / "mols"
    if not mols.is_dir():
        raise Boltz2CLIError("extracted Boltz mols directory is absent")
    inventory = []
    for path in sorted((value for value in mols.rglob("*") if value.is_file()), key=str):
        inventory.append({"path": path.relative_to(mols).as_posix(), "size": path.stat().st_size})
    if not inventory:
        raise Boltz2CLIError("extracted Boltz mols directory is empty")
    hashes = {name: sha256_file(path) for name, path in required.items()}
    mols_inventory_sha256 = hashlib.sha256(canonical(inventory)).hexdigest()
    core = {
        "contract": BOLTZ2_OFFLINE_ASSET_CONTRACT,
        **hashes,
        "mols_inventory_sha256": mols_inventory_sha256,
        "mols_file_count": len(inventory),
        "mols_total_bytes": sum(value["size"] for value in inventory),
    }
    return {
        **core,
        "cache_root": str(root),
        "offline_asset_fingerprint": hashlib.sha256(canonical(core)).hexdigest(),
    }


@dataclass(frozen=True)
''',
    "offline asset auditor",
)
module = replace_once(
    module,
    '    diffusion_samples: int\n    input_schema_version: int = 1\n',
    '    diffusion_samples: int\n'
    '    offline_asset_fingerprint: str\n'
    '    mols_archive_sha256: str\n'
    '    structure_checkpoint_sha256: str\n'
    '    affinity_checkpoint_sha256: str\n'
    '    mols_inventory_sha256: str\n'
    '    input_schema_version: int = 1\n',
    "runtime asset identity fields",
)
module = replace_once(
    module,
    '        if len(self.base_config_fingerprint) != 64:\n'
    '            raise Boltz2CLIError("base Boltz configuration fingerprint is invalid")\n',
    '        if len(self.base_config_fingerprint) != 64:\n'
    '            raise Boltz2CLIError("base Boltz configuration fingerprint is invalid")\n'
    '        asset_hashes = (self.offline_asset_fingerprint, self.mols_archive_sha256,\n'
    '                        self.structure_checkpoint_sha256, self.affinity_checkpoint_sha256,\n'
    '                        self.mols_inventory_sha256)\n'
    '        if any(len(value) != 64 for value in asset_hashes):\n'
    '            raise Boltz2CLIError("offline Boltz asset identity is invalid")\n',
    "runtime asset validation",
)

runner = replace_once(
    runner,
    '    Boltz2RuntimePolicy,\n    boltz_yaml,\n',
    '    Boltz2RuntimePolicy,\n    audit_boltz2_offline_assets,\n    boltz_yaml,\n',
    "runner asset auditor import",
)
runner = replace_once(
    runner,
    '    parser.add_argument("--boltz-executable", required=True, type=Path)\n',
    '    parser.add_argument("--boltz-executable", required=True, type=Path)\n'
    '    parser.add_argument("--boltz-cache", required=True, type=Path)\n',
    "runner cache argument",
)
runner = replace_once(
    runner,
    '        workplan_path, workplan = load_content_addressed(\n',
    '        offline_assets = audit_boltz2_offline_assets(args.boltz_cache)\n'
    '        os.environ["BOLTZ_CACHE"] = offline_assets["cache_root"]\n'
    '        workplan_path, workplan = load_content_addressed(\n',
    "runner pre-GPU cache audit",
)
runner = replace_once(
    runner,
    '            diffusion_samples=int(first["diffusion_samples"]),\n        )\n',
    '            diffusion_samples=int(first["diffusion_samples"]),\n'
    '            offline_asset_fingerprint=offline_assets["offline_asset_fingerprint"],\n'
    '            mols_archive_sha256=offline_assets["mols_archive_sha256"],\n'
    '            structure_checkpoint_sha256=offline_assets["structure_checkpoint_sha256"],\n'
    '            affinity_checkpoint_sha256=offline_assets["affinity_checkpoint_sha256"],\n'
    '            mols_inventory_sha256=offline_assets["mols_inventory_sha256"],\n'
    '        )\n',
    "runner policy asset binding",
)
runner = replace_once(
    runner,
    '            "--step_scale", "--seed", "--model", "--override",\n',
    '            "--step_scale", "--seed", "--model", "--cache", "--override",\n',
    "runner cache option audit",
)
runner = replace_once(
    runner,
    '                str(args.boltz_executable), "predict", str(input_root),\n'
    '                "--out_dir", str(output_root),\n',
    '                str(args.boltz_executable), "predict", str(input_root),\n'
    '                "--out_dir", str(output_root),\n'
    '                "--cache", offline_assets["cache_root"],\n',
    "runner explicit cache option",
)
runner = replace_once(
    runner,
    '            "runtime_policy": policy.__dict__,\n            "physical_gpu_id": args.physical_gpu_id,\n',
    '            "runtime_policy": policy.__dict__,\n'
    '            "offline_asset_fingerprint": offline_assets["offline_asset_fingerprint"],\n'
    '            "boltz_cache_root": offline_assets["cache_root"],\n'
    '            "physical_gpu_id": args.physical_gpu_id,\n',
    "run artifact asset provenance",
)
runner = replace_once(
    runner,
    '            "runtime_policy_fingerprint": runtime_fingerprint,\n'
    '            "msa_policy": policy.msa_policy,\n',
    '            "runtime_policy_fingerprint": runtime_fingerprint,\n'
    '            "offline_asset_fingerprint": offline_assets["offline_asset_fingerprint"],\n'
    '            "boltz_cache_root": offline_assets["cache_root"],\n'
    '            "msa_policy": policy.msa_policy,\n',
    "summary asset provenance",
)

tests = replace_once(
    tests,
    '    Boltz2RuntimePolicy,\n    boltz_yaml,\n',
    '    Boltz2RuntimePolicy,\n    audit_boltz2_offline_assets,\n    boltz_yaml,\n',
    "test asset auditor import",
)
tests = replace_once(
    tests,
    '        diffusion_samples=1,\n    )\n',
    '        diffusion_samples=1,\n'
    '        offline_asset_fingerprint="c" * 64,\n'
    '        mols_archive_sha256="d" * 64,\n'
    '        structure_checkpoint_sha256="e" * 64,\n'
    '        affinity_checkpoint_sha256="f" * 64,\n'
    '        mols_inventory_sha256="1" * 64,\n'
    '    )\n',
    "test policy asset fields",
)
tests += '''

def test_offline_asset_audit_binds_all_required_payloads(tmp_path):
    (tmp_path / "mols").mkdir()
    (tmp_path / "mols" / "A.pkl").write_bytes(b"molecule")
    (tmp_path / "mols.tar").write_bytes(b"archive")
    (tmp_path / "boltz2_conf.ckpt").write_bytes(b"structure")
    (tmp_path / "boltz2_aff.ckpt").write_bytes(b"affinity")
    value = audit_boltz2_offline_assets(tmp_path)
    assert value["mols_file_count"] == 1
    assert len(value["offline_asset_fingerprint"]) == 64
'''

module_path.write_text(module, "utf-8")
runner_path.write_text(runner, "utf-8")
test_path.write_text(tests, "utf-8")
PY
        patch_rc=$?
        if [ "$patch_rc" -ne 0 ]; then
            printf 'STAGE_10AA_R1_STATUS=FAIL\nRC=814\nPATCH_RC=%s\nREASON=STAGE_10AA_SOURCE_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
                "$patch_rc" "$backup_root" "$log_file"
            return 814
        fi
    fi

    cat >"$diagnostic" <<'PY'
#!/usr/bin/env python3
"""Audit a complete offline Boltz 2.2.1 asset directory without model inference."""
from __future__ import annotations
import argparse
import json
import sys
from pathlib import Path
from foldbindrl.workers.boltz2_cli_complex import Boltz2CLIError, audit_boltz2_offline_assets


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--boltz-cache", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        value = audit_boltz2_offline_assets(args.boltz_cache)
        print(json.dumps({"status": "PASS", **value}, sort_keys=True))
        return 0
    except (Boltz2CLIError, OSError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY
    chmod 750 "$diagnostic" || return 815

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AA_R1_STATUS=FAIL\nRC=816\nTEST_RC=%s\nREASON=OFFLINE_ASSET_BINDING_OR_REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$test_rc" "$backup_root" "$log_file"
        return 816
    fi

    printf '%s\n' \
        'STAGE_10AA_R1_STATUS=PASS' \
        'RC=0' \
        "PROJECT=$project" \
        "PYTHON=$python_bin" \
        'EXPLICIT_OFFLINE_BOLTZ_CACHE_REQUIRED=true' \
        'MOLS_ARCHIVE_HASH_BOUND=true' \
        'MOLS_INVENTORY_HASH_BOUND=true' \
        'STRUCTURE_CHECKPOINT_HASH_BOUND=true' \
        'AFFINITY_CHECKPOINT_HASH_BOUND=true' \
        'VALIDATED_LEGACY_CACHE_READ_ONLY_REUSE_READY=true' \
        'SILENT_NETWORK_DOWNLOAD_PREVENTED_BY_PREFLIGHT=true' \
        'REAL_BOLTZ_REEXECUTION_REQUIRED=true' \
        'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" \
        "BACKUP=$backup_root" \
        "LOG=$log_file"
}

main "$@"
exit $?
