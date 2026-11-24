#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R5
# Install the dedicated weighted geometry-only SGD GPU3 warmup canary runner.
#
# This installer changes scripts/run only. It does NOT modify src/**.
# It performs CPU-only preflight after installation.
#
# Installed file:
#   scripts/run/run_weighted_geometry_sgd_warmup_gpu3.py
#
# Next stage after PASS:
#   R6 executes the installed runner on physical GPU3.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

TARGET="$PROJECT/scripts/run/run_weighted_geometry_sgd_warmup_gpu3.py"
BACKUP_ROOT="$LOG_ROOT/120F30E_R9F_C3_R5_backup"
REPORT="$LOG_ROOT/120F30E_R9F_C3_R5_install_weighted_geometry_sgd_gpu3_runner.json"
LOG="$LOG_ROOT/120F30E_R9F_C3_R5_install_weighted_geometry_sgd_gpu3_runner.log"

EXPECTED_DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/f0c4c361ef7f3f7eed43d9be5667ce866e022b463ca99fbc06545533236261e0.json"
R3_REPORT="$LOG_ROOT/120F30E_R9F_C3_R3_reason_stratified_geometry_supervision_and_pareto_split.json"
R4A_REPORT="$LOG_ROOT/120F30E_R9F_C3_R4A_weighted_geometry_optimizer_direction.json"

mkdir -p "$LOG_ROOT" "$PROJECT/scripts/run" "$BACKUP_ROOT"
: > "$LOG"
rm -f "$REPORT"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R5_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

[ -f "$EXPECTED_DATASET" ] || fail 120 "AUTHORITATIVE_DATASET_MISSING"
[ -f "$R3_REPORT" ] || fail 120 "R3_REPORT_MISSING"
[ -f "$R4A_REPORT" ] || fail 120 "R4A_REPORT_MISSING"

backup_path=""
if [ -e "$TARGET" ]; then
  ts="$(date +%Y%m%d_%H%M%S)"
  backup_path="$BACKUP_ROOT/run_weighted_geometry_sgd_warmup_gpu3.py.$ts.bak"
  cp -a "$TARGET" "$backup_path" || fail 120 "BACKUP_FAILED"
fi

tmp="$TARGET.tmp.$$"
cleanup() {
  rm -f "$tmp"
}
trap cleanup EXIT

cat > "$tmp" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import copy
import hashlib
import importlib.util
import json
import math
import os
import sys
from pathlib import Path
from typing import Any

import torch
import torch.nn.functional as F

from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.packing_feasibility_supervision import (
    load_packing_feasibility_supervision_dataset,
    packing_action_branch_has_zero_weight_serial_path,
    bootstrap_zero_packing_action_branch_,
)
from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
)

PASS = "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
GEOM = "REJECT_PROPOSED_ROTAMER_GEOMETRY"
NO_TARGET = "REJECT_NO_TARGET_INTERACTION_OPPORTUNITY"
INSUFFICIENT = "REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS"

TRAIN_ROOTS = (
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
)
HELDOUT_ROOT = "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7"

TRAIN_WEIGHTS = {
    TRAIN_ROOTS[0]: 0.46,
    TRAIN_ROOTS[1]: 0.02,
    TRAIN_ROOTS[2]: 0.52,
}

EXPECTED_DATASET_SHA = "f0c4c361ef7f3f7eed43d9be5667ce866e022b463ca99fbc06545533236261e0"
EXPECTED_PACKING_ROOTS_SHA = "30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA = "5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
EXPECTED_MODEL_SHA = "e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_FEAS_SHA = "187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_MASK_SHA = "8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA = "db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_GEN3_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA = "564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_LEDGER_SHA = "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

R3_CLASSIFICATION = (
    "REASON_STRATIFIED_GEOMETRY_SUPERVISION_HAS_TRAIN_ONLY_PARETO_DIRECTION_"
    "WITH_INDEPENDENT_HELDOUT_ALIGNMENT"
)
R4A_CLASSIFICATION = (
    "ADAPTIVE_FIRST_STEP_NORMALIZATION_BREAKS_PARETO_DIRECTION_"
    "PLAIN_SGD_RESTORES_TRAIN_AND_INDEPENDENT_HELDOUT_IMPROVEMENT"
)

BOOTSTRAP_SEED = 20260815
BOOTSTRAP_SCALE = 1.0e-3
EXPECTED_SGD_LR = 2.0e-4


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def canonical(obj: Any) -> bytes:
    return (
        json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
        + "\n"
    ).encode("utf-8")


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load module: {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def verify_file(label: str, path: Path, expected_sha: str) -> None:
    if not path.is_file():
        raise RuntimeError(f"{label}_MISSING:{path}")
    got = sha256_file(path)
    if got != expected_sha:
        raise RuntimeError(f"{label}_SHA_DIFFERS:{got}:expected={expected_sha}")


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser()
    p.add_argument(
        "--project",
        default="/public/ldx/x_proj/FoldBindRL_next",
    )
    p.add_argument(
        "--python-env-note",
        default="/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python",
    )
    p.add_argument(
        "--dataset",
        default="cache/packing_feasibility_supervision_datasets/"
        + EXPECTED_DATASET_SHA
        + ".json",
    )
    p.add_argument(
        "--r3-report",
        default="/tmp/a_x/120F30E_R9F_C3_R3_reason_stratified_geometry_supervision_and_pareto_split.json",
    )
    p.add_argument(
        "--r4a-report",
        default="/tmp/a_x/120F30E_R9F_C3_R4A_weighted_geometry_optimizer_direction.json",
    )
    p.add_argument(
        "--runtime-assets",
        default="/tmp/a_x/120F30E_R1_runtime_assets.json",
    )
    p.add_argument("--learning-rate", type=float, default=EXPECTED_SGD_LR)
    p.add_argument("--epochs", type=int, default=200)
    p.add_argument("--patience", type=int, default=30)
    p.add_argument("--min-delta", type=float, default=0.0)
    p.add_argument("--min-free-gib", type=float, default=1.0)
    p.add_argument("--seed", type=int, default=20260815)
    p.add_argument("--preflight-only", action="store_true")
    p.add_argument(
        "--report",
        default="/tmp/a_x/120F30E_R9F_C3_R6_weighted_geometry_only_sgd_gpu3_warmup_canary.json",
    )
    p.add_argument(
        "--details",
        default="/tmp/a_x/120F30E_R9F_C3_R6_weighted_geometry_only_sgd_gpu3_warmup_canary.txt",
    )
    return p.parse_args()


def prepare_paths(project: Path, args: argparse.Namespace) -> dict[str, Path]:
    return {
        "dataset": (project / args.dataset).resolve()
        if not Path(args.dataset).is_absolute()
        else Path(args.dataset).resolve(),
        "r3": Path(args.r3_report).resolve(),
        "r4a": Path(args.r4a_report).resolve(),
        "runtime": Path(args.runtime_assets).resolve(),
        "packing_roots": project
        / "cache/packing_bound_seed_roots/"
        "30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json",
        "packing_features": project
        / "cache/packing_policy_features/"
        "5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json",
        "model": project / "src/foldbindrl/model/packing_aware_policy_value.py",
        "feas": project / "src/foldbindrl/training/packing_feasibility_supervision.py",
        "mask": project / "src/foldbindrl/training/policy_action_mask_authority.py",
        "trainer": project / "scripts/run/train_mcts_policy_value_gpu3.py",
        "gen3": project
        / "checkpoints/mcts_policy_value/"
        "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt",
        "registry": project
        / "releases/model_registry/pdl1_generic_v1/CURRENT.json",
        "ledger": project
        / "cache/interleaved_terminal_candidate_ledgers/"
        "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json",
        "wave2": project
        / "cache/interleaved_mcts_wave_runs/"
        "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json",
        "candidate_root": project / "checkpoints/packing_action_warmup_candidates",
        "report": Path(args.report).resolve(),
        "details": Path(args.details).resolve(),
    }


def verify_frozen(paths: dict[str, Path]) -> None:
    verify_file("DATASET", paths["dataset"], EXPECTED_DATASET_SHA)
    verify_file("PACKING_ROOTS", paths["packing_roots"], EXPECTED_PACKING_ROOTS_SHA)
    verify_file("PACKING_FEATURES", paths["packing_features"], EXPECTED_PACKING_FEATURES_SHA)
    verify_file("MODEL", paths["model"], EXPECTED_MODEL_SHA)
    verify_file("FEAS_MODULE", paths["feas"], EXPECTED_FEAS_SHA)
    verify_file("MASK_AUTHORITY", paths["mask"], EXPECTED_MASK_SHA)
    verify_file("TRAINER", paths["trainer"], EXPECTED_TRAINER_SHA)
    verify_file("GEN3", paths["gen3"], EXPECTED_GEN3_SHA)
    verify_file("REGISTRY", paths["registry"], EXPECTED_REGISTRY_SHA)
    verify_file("LEDGER", paths["ledger"], EXPECTED_LEDGER_SHA)
    verify_file("WAVE2", paths["wave2"], EXPECTED_WAVE2_SHA)


def verify_authority(paths: dict[str, Path], lr: float) -> tuple[dict, dict]:
    if not paths["r3"].is_file():
        raise RuntimeError("R3_REPORT_MISSING")
    if not paths["r4a"].is_file():
        raise RuntimeError("R4A_REPORT_MISSING")

    r3 = json.loads(paths["r3"].read_text(encoding="utf-8"))
    r4a = json.loads(paths["r4a"].read_text(encoding="utf-8"))

    if r3.get("status") != "PASS" or r3.get("classification") != R3_CLASSIFICATION:
        raise RuntimeError("R3_AUTHORITY_DIFFERS")
    if r4a.get("status") != "PASS" or r4a.get("classification") != R4A_CLASSIFICATION:
        raise RuntimeError("R4A_AUTHORITY_DIFFERS")

    split = r3.get("split", {})
    if tuple(split.get("train_roots", [])) != TRAIN_ROOTS:
        raise RuntimeError("R3_TRAIN_ROOTS_DIFFER")
    if split.get("heldout_root") != HELDOUT_ROOT:
        raise RuntimeError("R3_HELDOUT_ROOT_DIFFERS")
    if split.get("heldout_used_for_weight_selection") is not False:
        raise RuntimeError("R3_HELDOUT_WEIGHT_SELECTION_BOUNDARY_DIFFERS")

    observed_weights = r3.get("weight_search", {}).get("best_train_only_weights", {})
    for root_id, expected in TRAIN_WEIGHTS.items():
        got = float(observed_weights.get(root_id, float("nan")))
        if not math.isfinite(got) or abs(got - expected) > 1e-12:
            raise RuntimeError(
                f"R3_WEIGHT_DIFFERS:{root_id}:{got}:expected={expected}"
            )

    authority = r4a.get("training_authority", {})
    if authority.get("gpu_sgd_warmup_allowed") is not True:
        raise RuntimeError("R4A_GPU_SGD_WARMUP_NOT_ALLOWED")
    allowed_lr = float(authority.get("gpu_sgd_warmup_learning_rate"))
    if abs(allowed_lr - EXPECTED_SGD_LR) > 1e-12:
        raise RuntimeError(
            f"R4A_SGD_LR_DIFFERS:{allowed_lr}:expected={EXPECTED_SGD_LR}"
        )
    if abs(lr - allowed_lr) > 1e-12:
        raise RuntimeError(
            f"REQUESTED_SGD_LR_DIFFERS:{lr}:allowed={allowed_lr}"
        )
    if r4a.get("selected_sgd_heldout_safe") is not True:
        raise RuntimeError("R4A_HELDOUT_SGD_ONE_STEP_NOT_SAFE")
    if r4a.get("selected_sgd_original_1c746_control_safe") is not True:
        raise RuntimeError("R4A_ORIGINAL_CONTROL_NOT_SAFE")

    return r3, r4a


def gpu_free_gib(device_index: int = 0) -> float:
    free, _total = torch.cuda.mem_get_info(device_index)
    return float(free) / (1024.0 ** 3)


def build_geometry_labels(dataset: dict) -> dict[str, list[dict]]:
    records = {str(r["root_id"]): r for r in dataset["records"]}
    out: dict[str, list[dict]] = {}
    for root_id in TRAIN_ROOTS + (HELDOUT_ROOT,):
        labels = [
            x
            for x in records[root_id].get("labels", [])
            if str(x.get("reason")) in (PASS, GEOM)
        ]
        pos = sum(
            1
            for x in labels
            if x.get("feasible") is True and str(x.get("reason")) == PASS
        )
        neg = sum(
            1
            for x in labels
            if x.get("feasible") is False and str(x.get("reason")) == GEOM
        )
        if pos < 1 or neg < 1:
            raise RuntimeError(f"ROOT_NOT_GEOMETRY_CONTRAST:{root_id}")
        out[root_id] = labels
    return out


def make_model(payload: dict) -> tuple[PackingAwarePolicyValueNetwork, list[tuple[str, torch.nn.Parameter]], dict]:
    model = PackingAwarePolicyValueNetwork()
    model.load_state_dict(payload["model_state_dict"], strict=True)

    if not packing_action_branch_has_zero_weight_serial_path(model):
        raise RuntimeError("GEN3_ZERO_WEIGHT_SERIAL_PATH_NOT_PRESENT")

    bootstrap = bootstrap_zero_packing_action_branch_(
        model,
        seed=BOOTSTRAP_SEED,
        output_scale=BOOTSTRAP_SCALE,
    )
    if bootstrap.get("status") != "BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH":
        raise RuntimeError("BOOTSTRAP_STATUS_DIFFERS")

    for p in model.parameters():
        p.requires_grad_(False)

    named: list[tuple[str, torch.nn.Parameter]] = []
    for name, p in model.named_parameters():
        if "packing_action" in name.lower():
            p.requires_grad_(True)
            named.append((name, p))

    if len(named) != 8:
        raise RuntimeError(
            f"PACKING_ACTION_PARAMETER_COUNT_DIFFERS:{len(named)}"
        )
    return model, named, bootstrap


def root_objectives(
    model: PackingAwarePolicyValueNetwork,
    runner_module,
    adapted: dict,
    geometry_labels: dict,
    root_id: str,
    device: torch.device,
) -> tuple[torch.Tensor, torch.Tensor, dict]:
    batch = runner_module._make_batch(
        (root_id,),
        adapted,
        device,
    )
    out = model(batch)

    if not bool(out["packing_features_current"][0].item()):
        raise RuntimeError(f"PACKING_FEATURES_NOT_CURRENT:{root_id}")

    raw = out["raw_packing_policy_delta"]
    effective = out["effective_action_mask"]

    logits = []
    targets = []
    pos_logits = []
    neg_logits = []

    for label in geometry_labels[root_id]:
        pos = int(label["position"])
        aa = int(label["amino_acid_index"])
        reason = str(label["reason"])

        if not bool(effective[0, pos, aa].item()):
            raise RuntimeError(
                f"GEOMETRY_LABEL_OUTSIDE_EFFECTIVE_MASK:"
                f"{root_id}:{pos}:{aa}:{reason}"
            )

        logit = raw[0, pos, aa]
        logits.append(logit)

        if reason == PASS:
            pos_logits.append(logit)
            targets.append(1.0)
        elif reason == GEOM:
            neg_logits.append(logit)
            targets.append(0.0)
        else:
            raise RuntimeError(reason)

    logits_t = torch.stack(logits)
    targets_t = torch.tensor(
        targets,
        dtype=logits_t.dtype,
        device=device,
    )

    bce = F.binary_cross_entropy_with_logits(
        logits_t,
        targets_t,
        reduction="mean",
    )
    margin = torch.stack(pos_logits).mean() - torch.stack(neg_logits).mean()

    metrics = {
        "bce": float(bce.detach().item()),
        "margin": float(margin.detach().item()),
        "positive_count": len(pos_logits),
        "geometry_negative_count": len(neg_logits),
    }
    return bce, margin, metrics


def evaluate_roots(
    model,
    runner_module,
    adapted,
    geometry_labels,
    roots,
    device,
) -> dict[str, dict]:
    model.eval()
    result: dict[str, dict] = {}
    with torch.no_grad():
        for root_id in roots:
            _bce, _margin, metrics = root_objectives(
                model,
                runner_module,
                adapted,
                geometry_labels,
                root_id,
                device,
            )
            result[root_id] = metrics
    return result


def train_score(
    baseline: dict[str, dict],
    current: dict[str, dict],
) -> tuple[bool, float, dict]:
    per_root = {}
    safe = True
    normalized_scores = []

    for root_id in TRAIN_ROOTS:
        b = baseline[root_id]
        c = current[root_id]
        bce_improvement = b["bce"] - c["bce"]
        margin_improvement = c["margin"] - b["margin"]

        root_safe = bce_improvement > 0.0 and margin_improvement > 0.0
        safe = safe and root_safe

        # Scale-free selection score. Baseline magnitudes are stabilized by
        # a small floor; this score is TRAIN-only and never uses heldout.
        bce_scale = max(abs(b["bce"]), 1.0e-6)
        margin_scale = max(abs(b["margin"]), 1.0e-4)

        bce_norm = bce_improvement / bce_scale
        margin_norm = margin_improvement / margin_scale
        root_score = min(bce_norm, margin_norm)
        normalized_scores.append(root_score)

        per_root[root_id] = {
            "baseline": b,
            "current": c,
            "bce_improvement": bce_improvement,
            "margin_improvement": margin_improvement,
            "safe_bce_down_margin_up": root_safe,
            "normalized_bce_improvement": bce_norm,
            "normalized_margin_improvement": margin_norm,
            "root_min_improvement_score": root_score,
        }

    minimum_score = min(normalized_scores) if normalized_scores else -float("inf")
    return safe, minimum_score, per_root


def main() -> int:
    args = parse_args()
    project = Path(args.project).resolve()
    paths = prepare_paths(project, args)

    verify_frozen(paths)
    r3, r4a = verify_authority(paths, args.learning_rate)

    if not paths["runtime"].is_file():
        raise RuntimeError("RUNTIME_ASSETS_MISSING")

    resolved, dataset = load_packing_feasibility_supervision_dataset(
        paths["dataset"]
    )
    if resolved != paths["dataset"]:
        raise RuntimeError("DATASET_RESOLVED_PATH_DIFFERS")

    geometry_labels = build_geometry_labels(dataset)

    runtime = json.loads(paths["runtime"].read_text(encoding="utf-8"))
    for key in (
        "context_artifact",
        "verified_context_artifact",
        "field_artifact",
        "scaffold_root",
    ):
        value = runtime.get(key)
        if not isinstance(value, str) or not value:
            raise RuntimeError(f"RUNTIME_ASSET_MISSING:{key}")
        if not Path(value).resolve().exists():
            raise RuntimeError(f"RUNTIME_ASSET_PATH_MISSING:{key}:{value}")

    samples = load_real_packing_policy_value_samples(
        context_artifact=Path(runtime["context_artifact"]).resolve(),
        verified_context_artifact=Path(
            runtime["verified_context_artifact"]
        ).resolve(),
        packing_seed_root_artifact=paths["packing_roots"],
        packing_feature_artifact=paths["packing_features"],
        field_artifact=Path(runtime["field_artifact"]).resolve(),
        scaffold_root=Path(runtime["scaffold_root"]).resolve(),
    )
    sample_by_root = {str(x.base.root_id): x for x in samples}

    trainer = load_module(paths["trainer"], "r9f_c3_r5_trainer")
    base_runner_path = project / "scripts/run/run_packing_action_feasibility_warmup_gpu3.py"
    if not base_runner_path.is_file():
        raise RuntimeError("BASE_WARMUP_RUNNER_MISSING")
    base_runner = load_module(base_runner_path, "r9f_c3_r5_base_runner")

    if not hasattr(trainer, "_record_sample"):
        raise RuntimeError("TRAINER_RECORD_SAMPLE_HELPER_MISSING")
    if not hasattr(base_runner, "_make_batch"):
        raise RuntimeError("BASE_WARMUP_RUNNER_BATCH_HELPER_MISSING")

    adapted = {}
    for root_id in TRAIN_ROOTS + (HELDOUT_ROOT,):
        raw = sample_by_root.get(root_id)
        if raw is None:
            raise RuntimeError(f"ROOT_SAMPLE_MISSING:{root_id}")
        adapted[root_id] = trainer._record_sample(
            {
                "root_id": root_id,
                "packing_feature_fingerprint": str(
                    raw.packing_feature_fingerprint
                ),
                "policy_action_mask_semantics": ON_DEMAND_RUNTIME_PACKING,
            },
            sample_by_root,
        )

    payload = torch.load(paths["gen3"], map_location="cpu", weights_only=False)
    cpu_model, cpu_named, bootstrap = make_model(payload)

    if args.preflight_only:
        report = {
            "stage": "120F30E_R9F_C3_R5_PREFLIGHT",
            "status": "PASS",
            "classification": (
                "WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_RUNNER_PREFLIGHT_READY"
            ),
            "authoritative_dataset_sha256": EXPECTED_DATASET_SHA,
            "optimizer": "SGD",
            "learning_rate": args.learning_rate,
            "momentum": 0.0,
            "weight_decay": 0.0,
            "train_roots": list(TRAIN_ROOTS),
            "heldout_root": HELDOUT_ROOT,
            "train_weights": TRAIN_WEIGHTS,
            "geometry_included_reasons": [PASS, GEOM],
            "geometry_excluded_reasons": [NO_TARGET, INSUFFICIENT],
            "trainable_parameter_names": [name for name, _ in cpu_named],
            "trainable_parameter_count": len(cpu_named),
            "bootstrap_status": bootstrap.get("status"),
            "cpu_bootstrap_before_gpu_move": True,
            "heldout_used_for_training": False,
            "heldout_used_for_epoch_selection": False,
            "heldout_used_for_lr_selection": False,
            "promotion_allowed": False,
            "active_checkpoint_update_allowed": False,
            "gpu_used": False,
            "training_started": False,
        }
        print(json.dumps(report, sort_keys=True))
        return 0

    if args.epochs < 1:
        raise RuntimeError("EPOCHS_MUST_BE_POSITIVE")
    if args.patience < 1:
        raise RuntimeError("PATIENCE_MUST_BE_POSITIVE")

    if not torch.cuda.is_available():
        raise RuntimeError("CUDA_NOT_AVAILABLE")

    visible = os.environ.get("CUDA_VISIBLE_DEVICES", "")
    if visible.strip() != "3":
        raise RuntimeError(
            f"CUDA_VISIBLE_DEVICES_MUST_BE_EXACT_PHYSICAL_GPU3:got={visible!r}"
        )

    device = torch.device("cuda:0")
    free_gib = gpu_free_gib(0)
    if free_gib < args.min_free_gib:
        raise RuntimeError(
            f"GPU3_INSUFFICIENT_FREE_MEMORY_GIB:{free_gib:.3f}:"
            f"minimum={args.min_free_gib:.3f}"
        )

    torch.manual_seed(args.seed)
    torch.cuda.manual_seed_all(args.seed)

    model, named_params, bootstrap = make_model(payload)
    baseline_cpu_state = copy.deepcopy(model.state_dict())
    packing_names = [name for name, _ in named_params]
    nonpacking_names = [
        name
        for name in baseline_cpu_state
        if name not in packing_names
    ]

    # Required lifecycle: CPU bootstrap first, GPU move second.
    model = model.to(device)

    optimizer = torch.optim.SGD(
        [p for _, p in named_params],
        lr=args.learning_rate,
        momentum=0.0,
        weight_decay=0.0,
    )

    baseline_train = evaluate_roots(
        model,
        base_runner,
        adapted,
        geometry_labels,
        TRAIN_ROOTS,
        device,
    )

    # HELDOUT baseline is measured once before optimization but is NOT consulted
    # during optimization or checkpoint/epoch selection.
    baseline_heldout = evaluate_roots(
        model,
        base_runner,
        adapted,
        geometry_labels,
        (HELDOUT_ROOT,),
        device,
    )[HELDOUT_ROOT]

    best_state = None
    best_epoch = None
    best_train_score = -float("inf")
    best_train_metrics = None
    best_train_per_root = None
    no_improve = 0
    history = []

    for epoch in range(1, args.epochs + 1):
        model.train()
        optimizer.zero_grad(set_to_none=True)

        weighted_loss = None
        train_loss_components = {}

        for root_id in TRAIN_ROOTS:
            bce, _margin, _metrics = root_objectives(
                model,
                base_runner,
                adapted,
                geometry_labels,
                root_id,
                device,
            )
            train_loss_components[root_id] = float(bce.detach().item())
            term = TRAIN_WEIGHTS[root_id] * bce
            weighted_loss = term if weighted_loss is None else weighted_loss + term

        if weighted_loss is None:
            raise RuntimeError("WEIGHTED_TRAIN_LOSS_EMPTY")

        weighted_loss_value = float(weighted_loss.detach().item())
        weighted_loss.backward()

        for name, p in named_params:
            if p.grad is None:
                raise RuntimeError(f"PACKING_ACTION_GRADIENT_MISSING:{name}")
            if not torch.isfinite(p.grad).all():
                raise RuntimeError(f"PACKING_ACTION_GRADIENT_NONFINITE:{name}")

        optimizer.step()

        current_train = evaluate_roots(
            model,
            base_runner,
            adapted,
            geometry_labels,
            TRAIN_ROOTS,
            device,
        )
        safe, score, per_root = train_score(
            baseline_train,
            current_train,
        )

        improved = (
            safe
            and score > best_train_score + args.min_delta
        )

        if improved:
            best_train_score = score
            best_epoch = epoch
            best_state = {
                k: v.detach().cpu().clone()
                for k, v in model.state_dict().items()
            }
            best_train_metrics = copy.deepcopy(current_train)
            best_train_per_root = copy.deepcopy(per_root)
            no_improve = 0
        else:
            no_improve += 1

        history.append(
            {
                "epoch": epoch,
                "weighted_train_loss_before_step": weighted_loss_value,
                "train_loss_components_before_step": train_loss_components,
                "train_safe_all_roots": safe,
                "train_minimum_improvement_score": score,
                "selected_as_best": improved,
                "no_improve_count": no_improve,
                "train_metrics_after_step": current_train,
            }
        )

        if best_state is not None and no_improve >= args.patience:
            break

    if best_state is None or best_epoch is None:
        classification = (
            "WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_NO_TRAIN_PARETO_SAFE_CANDIDATE"
        )
        report = {
            "stage": "120F30E_R9F_C3_R6",
            "status": "CANARY_NOT_READY",
            "classification": classification,
            "authoritative_dataset_sha256": EXPECTED_DATASET_SHA,
            "optimizer": "SGD",
            "learning_rate": args.learning_rate,
            "epochs_requested": args.epochs,
            "epochs_completed": len(history),
            "best_epoch": None,
            "train_weights": TRAIN_WEIGHTS,
            "baseline_train_metrics": baseline_train,
            "baseline_heldout_metrics": baseline_heldout,
            "history": history,
            "heldout_used_for_training": False,
            "heldout_used_for_epoch_selection": False,
            "heldout_used_for_lr_selection": False,
            "candidate_written": False,
            "promotion_allowed": False,
            "active_checkpoint_update_allowed": False,
        }
        paths["report"].write_text(
            json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2)
            + "\n",
            encoding="utf-8",
        )
        print(json.dumps(report, sort_keys=True))
        return 0

    # Freeze TRAIN-selected best epoch BEFORE any heldout candidate decision.
    model.load_state_dict(best_state, strict=True)
    selected_heldout = evaluate_roots(
        model,
        base_runner,
        adapted,
        geometry_labels,
        (HELDOUT_ROOT,),
        device,
    )[HELDOUT_ROOT]

    heldout_bce_improvement = (
        baseline_heldout["bce"] - selected_heldout["bce"]
    )
    heldout_margin_improvement = (
        selected_heldout["margin"] - baseline_heldout["margin"]
    )
    heldout_safe = (
        heldout_bce_improvement > 0.0
        and heldout_margin_improvement > 0.0
    )

    original_control = best_train_per_root[TRAIN_ROOTS[0]]
    original_control_safe = bool(
        original_control["safe_bce_down_margin_up"]
    )

    selected_state = {
        k: v.detach().cpu()
        for k, v in model.state_dict().items()
    }

    nonpacking_changed = [
        key
        for key in nonpacking_names
        if not torch.equal(
            selected_state[key],
            baseline_cpu_state[key],
        )
    ]
    packing_changed = [
        key
        for key in packing_names
        if not torch.equal(
            selected_state[key],
            baseline_cpu_state[key],
        )
    ]

    if nonpacking_changed:
        raise RuntimeError(
            "NONPACKING_PARAMETER_CHANGED:"
            + json.dumps(nonpacking_changed)
        )
    if len(packing_changed) != len(packing_names):
        raise RuntimeError(
            "NOT_ALL_PACKING_ACTION_PARAMETERS_CHANGED:"
            + json.dumps(packing_changed)
        )

    candidate_allowed = (
        heldout_safe
        and original_control_safe
        and best_train_score > 0.0
    )

    candidate_path = None
    candidate_sha = None

    if candidate_allowed:
        paths["candidate_root"].mkdir(parents=True, exist_ok=True)
        candidate_payload = {
            "contract": "packing-action-geometry-sgd-warmup-candidate-v1",
            "parent_checkpoint_sha256": EXPECTED_GEN3_SHA,
            "model_state_dict": selected_state,
            "optimizer": {
                "name": "SGD",
                "learning_rate": args.learning_rate,
                "momentum": 0.0,
                "weight_decay": 0.0,
            },
            "training_authority": {
                "r3_report_sha256": sha256_file(paths["r3"]),
                "r4a_report_sha256": sha256_file(paths["r4a"]),
                "dataset_sha256": EXPECTED_DATASET_SHA,
                "train_roots": list(TRAIN_ROOTS),
                "heldout_root": HELDOUT_ROOT,
                "train_weights": TRAIN_WEIGHTS,
                "geometry_included_reasons": [PASS, GEOM],
                "geometry_excluded_reasons": [NO_TARGET, INSUFFICIENT],
                "heldout_used_for_training": False,
                "heldout_used_for_epoch_selection": False,
                "heldout_used_for_lr_selection": False,
                "best_epoch_selected_from_train_only": True,
            },
            "best_epoch": best_epoch,
            "best_train_score": best_train_score,
            "best_train_metrics": best_train_metrics,
            "heldout_metrics": {
                "baseline": baseline_heldout,
                "selected": selected_heldout,
                "bce_improvement": heldout_bce_improvement,
                "margin_improvement": heldout_margin_improvement,
            },
        }

        tmp = paths["candidate_root"] / ".r6_candidate.tmp.pt"
        torch.save(candidate_payload, tmp)
        candidate_sha = sha256_file(tmp)
        candidate_path = paths["candidate_root"] / f"{candidate_sha}.pt"

        if candidate_path.exists():
            if sha256_file(candidate_path) != candidate_sha:
                raise RuntimeError("CANDIDATE_CONTENT_ADDRESS_COLLISION")
            tmp.unlink()
        else:
            tmp.replace(candidate_path)

        if sha256_file(candidate_path) != candidate_sha:
            raise RuntimeError("CANDIDATE_ROUNDTRIP_SHA_DIFFERS")

    classification = (
        "WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_CANARY_READY_FOR_INDEPENDENT_AUDIT"
        if candidate_allowed
        else
        "WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_TRAIN_SAFE_BUT_HELDOUT_OR_CONTROL_FAILED"
    )

    report = {
        "stage": "120F30E_R9F_C3_R6",
        "status": "PASS" if candidate_allowed else "CANARY_NOT_READY",
        "classification": classification,
        "authoritative_dataset_sha256": EXPECTED_DATASET_SHA,
        "parent_checkpoint_sha256": EXPECTED_GEN3_SHA,
        "optimizer": {
            "name": "SGD",
            "learning_rate": args.learning_rate,
            "momentum": 0.0,
            "weight_decay": 0.0,
        },
        "epochs_requested": args.epochs,
        "epochs_completed": len(history),
        "patience": args.patience,
        "best_epoch": best_epoch,
        "best_train_score": best_train_score,
        "train_weights": TRAIN_WEIGHTS,
        "baseline_train_metrics": baseline_train,
        "best_train_metrics": best_train_metrics,
        "best_train_per_root": best_train_per_root,
        "baseline_heldout_metrics": baseline_heldout,
        "selected_heldout_metrics": selected_heldout,
        "heldout_bce_improvement": heldout_bce_improvement,
        "heldout_margin_improvement": heldout_margin_improvement,
        "heldout_safe": heldout_safe,
        "original_1c746_control_safe": original_control_safe,
        "packing_changed_parameter_count": len(packing_changed),
        "nonpacking_changed_parameter_count": len(nonpacking_changed),
        "packing_changed_parameter_names": packing_changed,
        "candidate_written": candidate_allowed,
        "candidate_sha256": candidate_sha,
        "candidate_path": str(candidate_path) if candidate_path else None,
        "history": history,
        "heldout_used_for_training": False,
        "heldout_used_for_epoch_selection": False,
        "heldout_used_for_lr_selection": False,
        "best_epoch_selected_from_train_only": True,
        "active_checkpoint_modified": False,
        "registry_modified": False,
        "replay_modified": False,
        "ledger_modified": False,
        "wave2_modified": False,
        "promotion_allowed": False,
        "production_stage17_started": False,
        "next_stage": (
            "120F30E_R9F_C3_R7_INDEPENDENT_AUDIT_WEIGHTED_GEOMETRY_SGD_CANDIDATE"
            if candidate_allowed
            else
            "120F30E_R9F_C3_R6A_AUDIT_MULTI_STEP_SGD_GENERALIZATION"
        ),
    }

    paths["report"].parent.mkdir(parents=True, exist_ok=True)
    paths["details"].parent.mkdir(parents=True, exist_ok=True)

    paths["report"].write_text(
        json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2)
        + "\n",
        encoding="utf-8",
    )

    details = [
        "F30E_R9F_C3_R6 WEIGHTED GEOMETRY-ONLY SGD GPU3 WARMUP CANARY",
        "=" * 110,
        "CLASSIFICATION=" + classification,
        f"BEST_EPOCH={best_epoch}",
        f"BEST_TRAIN_SCORE={best_train_score}",
        f"HELDOUT_SAFE={heldout_safe}",
        f"ORIGINAL_1C746_CONTROL_SAFE={original_control_safe}",
        f"CANDIDATE_SHA256={candidate_sha}",
        "",
        "BEST TRAIN METRICS",
        "-" * 110,
        json.dumps(best_train_metrics, sort_keys=True, indent=2),
        "",
        "HELDOUT",
        "-" * 110,
        json.dumps(
            {
                "baseline": baseline_heldout,
                "selected": selected_heldout,
                "bce_improvement": heldout_bce_improvement,
                "margin_improvement": heldout_margin_improvement,
            },
            sort_keys=True,
            indent=2,
        ),
    ]
    paths["details"].write_text(
        "\n".join(details) + "\n",
        encoding="utf-8",
    )

    # Re-check frozen production authorities after the canary.
    verify_frozen(paths)

    print(json.dumps(report, sort_keys=True))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(
            json.dumps(
                {
                    "stage": "120F30E_R9F_C3_R6",
                    "status": "FAIL",
                    "classification": "WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_FAILED",
                    "error": f"{type(exc).__name__}:{exc}",
                },
                sort_keys=True,
            ),
            file=sys.stderr,
        )
        raise

PY

chmod 750 "$tmp"

# Syntax + AST parse before install.
"$PYTHON" -m py_compile "$tmp" >>"$LOG" 2>&1 || fail 120 "RUNNER_PY_COMPILE_FAILED"

"$PYTHON" - "$tmp" >>"$LOG" 2>&1 <<'PY'
import ast,sys
p=sys.argv[1]
ast.parse(open(p,"r",encoding="utf-8").read(),filename=p)
print("AST_PASS")
PY
rc=$?
if [ "$rc" -ne 0 ]; then
  fail 120 "RUNNER_AST_PARSE_FAILED"
fi

mv "$tmp" "$TARGET"
chmod 750 "$TARGET"

RUNNER_SHA="$(sha256sum "$TARGET" | awk '{print $1}')"

# CPU-only import/preflight. CUDA is hidden deliberately.
preflight_json=""
rc=0
preflight_json="$(
  CUDA_VISIBLE_DEVICES="" \
  PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
  "$PYTHON" "$TARGET" \
    --project "$PROJECT" \
    --learning-rate 0.0002 \
    --preflight-only 2>>"$LOG"
)" || rc=$?

if [ "$rc" -ne 0 ]; then
  if [ -n "$backup_path" ] && [ -f "$backup_path" ]; then
    cp -a "$backup_path" "$TARGET"
  else
    rm -f "$TARGET"
  fi
  fail 120 "RUNNER_CPU_PREFLIGHT_FAILED_ROLLED_BACK"
fi

# Validate preflight contract exactly and write installer report.
rc=0
"$PYTHON" - "$REPORT" "$RUNNER_SHA" "$TARGET" "$backup_path" "$preflight_json" <<'PY' >>"$LOG" 2>&1 || rc=$?
import json,sys
report_path,runner_sha,target,backup,raw=sys.argv[1:]
pre=json.loads(raw)
if pre.get("status")!="PASS":
    raise SystemExit("PREFLIGHT_STATUS_NOT_PASS")
if pre.get("classification")!="WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_RUNNER_PREFLIGHT_READY":
    raise SystemExit("PREFLIGHT_CLASSIFICATION_DIFFERS")
if pre.get("optimizer")!="SGD":
    raise SystemExit("PREFLIGHT_OPTIMIZER_DIFFERS")
if abs(float(pre.get("learning_rate"))-2e-4)>1e-12:
    raise SystemExit("PREFLIGHT_LR_DIFFERS")
if pre.get("cpu_bootstrap_before_gpu_move") is not True:
    raise SystemExit("PREFLIGHT_CPU_BOOTSTRAP_ORDER_DIFFERS")
if pre.get("heldout_used_for_training") is not False:
    raise SystemExit("PREFLIGHT_HELDOUT_TRAINING_BOUNDARY_DIFFERS")
if pre.get("heldout_used_for_epoch_selection") is not False:
    raise SystemExit("PREFLIGHT_HELDOUT_EPOCH_SELECTION_BOUNDARY_DIFFERS")
if pre.get("heldout_used_for_lr_selection") is not False:
    raise SystemExit("PREFLIGHT_HELDOUT_LR_SELECTION_BOUNDARY_DIFFERS")
if pre.get("gpu_used") is not False or pre.get("training_started") is not False:
    raise SystemExit("PREFLIGHT_GPU_OR_TRAINING_USED")
report={
    "stage":"120F30E_R9F_C3_R5",
    "status":"PASS",
    "classification":"WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_CANARY_RUNNER_INSTALLED_AND_CPU_PREFLIGHT_PASSED",
    "runner_path":target,
    "runner_sha256":runner_sha,
    "backup_path":backup or None,
    "optimizer":"SGD",
    "learning_rate":2e-4,
    "momentum":0.0,
    "weight_decay":0.0,
    "train_weights":pre.get("train_weights"),
    "train_roots":pre.get("train_roots"),
    "heldout_root":pre.get("heldout_root"),
    "geometry_included_reasons":pre.get("geometry_included_reasons"),
    "geometry_excluded_reasons":pre.get("geometry_excluded_reasons"),
    "trainable_parameter_count":pre.get("trainable_parameter_count"),
    "cpu_bootstrap_before_gpu_move":True,
    "heldout_used_for_training":False,
    "heldout_used_for_epoch_selection":False,
    "heldout_used_for_lr_selection":False,
    "source_modified":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "gpu_used":False,
    "training_started":False,
    "promotion_allowed":False,
    "next_stage":"120F30E_R9F_C3_R6_RUN_WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_CANARY",
}
open(report_path,"w",encoding="utf-8").write(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n"
)
print(json.dumps(report,sort_keys=True))
PY

if [ "$rc" -ne 0 ]; then
  if [ -n "$backup_path" ] && [ -f "$backup_path" ]; then
    cp -a "$backup_path" "$TARGET"
  else
    rm -f "$TARGET"
  fi
  fail 120 "INSTALL_REPORT_VALIDATION_FAILED_ROLLED_BACK"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R5_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "RUNNER_PATH=$(getf runner_path)"
echo "RUNNER_SHA256=$(getf runner_sha256)"
echo "OPTIMIZER=$(getf optimizer)"
echo "LEARNING_RATE=$(getf learning_rate)"
echo "TRAIN_WEIGHTS=$(getf train_weights)"
echo "TRAIN_ROOTS=$(getf train_roots)"
echo "HELDOUT_ROOT=$(getf heldout_root)"
echo "CPU_BOOTSTRAP_BEFORE_GPU_MOVE=$(getf cpu_bootstrap_before_gpu_move)"
echo 'HELDOUT_USED_FOR_TRAINING=false'
echo 'HELDOUT_USED_FOR_EPOCH_SELECTION=false'
echo 'HELDOUT_USED_FOR_LR_SELECTION=false'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'GPU_USED=false'
echo 'TRAINING_STARTED=false'
echo 'PROMOTION_ALLOWED=false'
echo "REPORT=$REPORT"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
