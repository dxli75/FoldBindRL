from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path


def load(path: Path):
    return json.loads(path.read_text())


def valid_content_address(path: Path) -> bool:
    return path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == path.stem


def passed(path: Path) -> bool:
    if not path.is_file():
        return False
    try:
        return load(path).get("status") == "PASS"
    except Exception:
        return False


def run(argv, stdout: Path, stderr: Path, env):
    with stdout.open("w") as out, stderr.open("w") as err:
        proc = subprocess.run(argv, stdout=out, stderr=err, env=env)
    if proc.returncode:
        raise RuntimeError(f"command failed rc={proc.returncode}: {argv[1]}")


def materialize_last_json(stdout: Path, result: Path):
    documents = []
    for line in stdout.read_text().splitlines():
        try:
            value = json.loads(line)
            if isinstance(value, dict):
                documents.append(value)
        except json.JSONDecodeError:
            pass
    if not documents or documents[-1].get("status") != "PASS":
        raise RuntimeError("command emitted no terminal PASS JSON")
    result.write_text(json.dumps(documents[-1], sort_keys=True) + "\n")


def resolve(project: Path, wave_index: int):
    pointer = load(project / "releases/model_registry/pdl1_generic_v1/CURRENT.json")
    active_checkpoint_sha = str(pointer.get("checkpoint_sha256", ""))
    if pointer.get("status") != "ACTIVE" or len(active_checkpoint_sha) != 64:
        raise RuntimeError("active production checkpoint pointer differs")
    authorities = []
    for path in (project / "cache/generation4_production_wave_authorities").glob("*.json"):
        if valid_content_address(path):
            value = load(path)
            if value.get("contract") == "generation4-production-mixed-tier-wave-authority-v1" \
                    and len(value.get("waves", [])) > wave_index:
                authorities.append((path, value))
    coverages = []
    expected_replays = {str(index) for index in range(wave_index)}
    for path in (project / "cache/generation4_production_coverage_ledgers").glob("*.json"):
        if valid_content_address(path):
            value = load(path)
            if int(value.get("next_wave_index", -1)) == wave_index \
                    and set(value.get("replay_by_wave", {})) == expected_replays \
                    and str(value.get("checkpoint_by_wave", {}).get(str(wave_index - 1), "")) == active_checkpoint_sha:
                coverages.append((path, value))
    pairs = [
        (ap, authority, cp, coverage)
        for ap, authority in authorities
        for cp, coverage in coverages
        if authority.get("authority_fingerprint") == coverage.get("authority_fingerprint")
    ]
    if len(pairs) != 1:
        raise RuntimeError(f"unique authority/coverage pair unresolved: {len(pairs)}")
    authority_path, authority, coverage_path, coverage = pairs[0]

    checkpoint_sha = active_checkpoint_sha
    checkpoint_matches = [
        path for path in (project / "checkpoints").rglob("*.pt")
        if path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == checkpoint_sha
    ]
    if len(checkpoint_matches) != 1:
        raise RuntimeError(f"unique active checkpoint unresolved: {len(checkpoint_matches)}")
    native = project / "cache/generation4_packing_policy_features/2ae785166f6660bd3d8af3c3654fed71de8b06e608ce3c08e44d62d47a40faf4.json"
    if not valid_content_address(native):
        raise RuntimeError("generation4 native policy feature authority differs")
    return authority_path, authority, coverage_path, coverage, checkpoint_matches[0], native


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--run-root", type=Path, required=True)
    parser.add_argument("--wave-index", type=int, required=True)
    parser.add_argument("--gpu", type=int, default=3)
    args = parser.parse_args()
    project = args.project.resolve()
    root = args.run_root.resolve()
    wave_index = int(args.wave_index)
    root.mkdir(parents=True, exist_ok=True)
    python = sys.executable
    authority_path, authority, coverage_path, _, checkpoint, native = resolve(project, wave_index)
    config = project / "configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
    environment = {
        **os.environ,
        "PYTHONPATH": str(project / "src"),
        "CUDA_VISIBLE_DEVICES": str(args.gpu),
    }

    search = root / "01_search.json"
    if not passed(search):
        run([
            python, str(project / "scripts/run/run_generation4_formal_wave_search.py"),
            "--project", str(project), "--authority", str(authority_path),
            "--ledger", str(coverage_path), "--config", str(config),
            "--checkpoint", str(checkpoint), "--native_feature", str(native),
            "--output", str(search), "--wave-index", str(wave_index),
            "--physical-gpu-id", str(args.gpu),
        ], root / "01_search.stdout", root / "01_search.stderr", environment)

    search_document = load(search)
    portfolio = root / "02_terminal_portfolio.json"
    if not passed(portfolio):
        run([
            python, str(project / "scripts/data/build_generation4_wave_terminal_portfolio.py"),
            "--project", str(project), "--repaired-search", search_document["cache_path"],
            "--authority", str(authority_path), "--config", str(config),
            "--output", str(portfolio),
        ], root / "02_terminal_portfolio.stdout", root / "02_terminal_portfolio.stderr", environment)

    portfolio_document = load(portfolio)
    workplan = root / "03_esmfold_workplan.json"
    if not passed(workplan):
        run([
            python, str(project / "scripts/data/build_mcts_portfolio_esmfold_workplan.py"),
            "--project-root", str(project), "--portfolio", portfolio_document["portfolio"],
            "--write",
        ], root / "03_esmfold_workplan.stdout", root / "03_esmfold_workplan.stderr", environment)
        materialize_last_json(root / "03_esmfold_workplan.stdout", workplan)

    config_document = load(config)
    workplan_document = load(workplan)
    esmfold = root / "04_esmfold_run.json"
    if not passed(esmfold):
        run([
            python, str(project / "scripts/run/run_terminal_workplan_esmfold.py"),
            "--project-root", str(project), "--terminal-workplan", workplan_document["cache_path"],
            "--esm-fold", str(config_document["esm_fold"]),
            "--mkdssp", str(config_document["mkdssp"]),
            "--work-root", str(root / "esmfold_work"), "--physical-gpu-id", str(args.gpu),
            "--request-limit", "0", "--timeout", str(config_document["esmfold"]["timeout_seconds"]),
            "--write",
        ], root / "04_esmfold_run.stdout", root / "04_esmfold_run.stderr", environment)
        materialize_last_json(root / "04_esmfold_run.stdout", esmfold)

    atomic_plan = root / "atomic_write_plan.json"
    writer = project / "scripts/run/run_generation4_generic_write_transaction.py"
    atomic_plan.write_text(json.dumps({
        "status": "PASS", "wave_index": wave_index,
        "argv": [python, str(writer), "--project", str(project), "--run-root", str(root),
                 "--wave-index", str(wave_index)],
    }, sort_keys=True) + "\n")

    final = root / "full_transaction.complete.json"
    if not passed(final):
        tail_environment = {
            **environment, "PROJECT": str(project), "PYTHON": python,
            "RUN_ROOT": str(root), "WAVE_INDEX": str(wave_index),
            "ATOMIC_WRITE_PLAN": str(atomic_plan),
        }
        run(["bash", str(project / "scripts/run/run_generation4_dynamic_wave_reward_tail.sh")],
            root / "reward_tail.stdout", root / "reward_tail.stderr", tail_environment)
        replay_coverage = load(root / "15_replay_pool_coverage.json")
        if replay_coverage.get("status") != "PASS" or replay_coverage.get("production_rl_training_eligible") is not True \
                or not replay_coverage.get("reward_v2_training_view_sha256"):
            raise RuntimeError("Reward V2 event-expanded training authority was not committed")
        final.write_text(json.dumps({
            "status": "PASS", "wave_index": wave_index, "search": str(search),
            "atomic_write": str(root / "14_atomic_write.json"),
            "replay_coverage": str(root / "15_replay_pool_coverage.json"),
            "reward_v2_training_view": replay_coverage["reward_v2_training_view"],
            "reward_v2_training_view_sha256": replay_coverage["reward_v2_training_view_sha256"],
            "reward_v2_training_record_count": replay_coverage["reward_v2_training_record_count"],
        }, sort_keys=True) + "\n")
    print(final.read_text(), end="")


if __name__ == "__main__":
    main()
