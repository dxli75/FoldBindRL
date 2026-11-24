#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C1_R1
#
# Repair C1 using the exact installed feasibility-supervision API:
#   load_packing_feasibility_supervision_dataset(path) -> (resolved_path, dataset)
#   index_packing_feasibility_supervision(dataset) -> {root_id: record}
#
# This installer itself is CPU-only and does not train.
# It installs:
#   scripts/run/run_packing_action_feasibility_warmup_gpu3.py
#
# Safety:
#   - exact source/artifact SHA preflight;
#   - exact import-symbol preflight BEFORE writing the runner;
#   - stage-scoped backup if a prior runner exists;
#   - py_compile + CPU --preflight-only after installation;
#   - rollback on any failure.
#
# No src/foldbindrl/** modification.
# No checkpoint/replay/ledger/wave modification.
# No GPU and no training in C1_R1 itself.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

TARGET="$PROJECT/scripts/run/run_packing_action_feasibility_warmup_gpu3.py"
DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520.json"
C0_REPORT="$LOG_ROOT/120F30E_R9F_C0_dedicated_packing_action_warmup_contract.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
FEAS_MODULE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK_AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

EXPECTED_DATASET_SHA="94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520"
EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_FEAS_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_MASK_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"

STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_DIR="$PROJECT/backups/stage120F30E_R9F_C1_R1/$STAMP"
LOG="$LOG_ROOT/120F30E_R9F_C1_R1_install_exact_feasibility_api_warmup_canary_runner.log"
REPORT="$LOG_ROOT/120F30E_R9F_C1_R1_install_exact_feasibility_api_warmup_canary_runner.json"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT"

had_target=false

rollback() {
  if [ "$had_target" = true ]; then
    cp -a "$BACKUP_DIR/run_packing_action_feasibility_warmup_gpu3.py" "$TARGET" 2>/dev/null || true
  else
    rm -f "$TARGET"
  fi
}

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  rollback
  echo "STAGE_120F30E_R9F_C1_R1_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -d "$BACKUP_DIR" ] && echo "BACKUP_DIR=$BACKUP_DIR"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

# ---------------------------------------------------------------------------
# Exact preflight BEFORE any write.
# ---------------------------------------------------------------------------
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
 "$DATASET" "$C0_REPORT" "$MODEL" "$FEAS_MODULE" "$MASK_AUTHORITY" "$TRAINER" \
 "$GEN3" "$PACKING_ROOTS" "$PACKING_FEATURES" \
 "$EXPECTED_DATASET_SHA" "$EXPECTED_MODEL_SHA" "$EXPECTED_FEAS_SHA" \
 "$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_GEN3_SHA" \
 "$EXPECTED_PACKING_ROOTS_SHA" "$EXPECTED_PACKING_FEATURES_SHA" >>"$LOG" 2>&1 <<'PY' || rc=$?
import hashlib,json,sys
from pathlib import Path

from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork,
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.packing_feasibility_supervision import (
    bootstrap_zero_packing_action_branch_,
    index_packing_feasibility_supervision,
    load_packing_feasibility_supervision_dataset,
    packing_action_branch_has_zero_weight_serial_path,
    packing_feasibility_auxiliary_loss,
)
from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
)

dataset=Path(sys.argv[1]).resolve()
c0=Path(sys.argv[2]).resolve()
model=Path(sys.argv[3]).resolve()
feas=Path(sys.argv[4]).resolve()
mask=Path(sys.argv[5]).resolve()
trainer=Path(sys.argv[6]).resolve()
gen3=Path(sys.argv[7]).resolve()
roots=Path(sys.argv[8]).resolve()
features=Path(sys.argv[9]).resolve()

expected=sys.argv[10:18]
for label,path,sha_expected in (
    ("DATASET",dataset,expected[0]),
    ("MODEL",model,expected[1]),
    ("FEAS_MODULE",feas,expected[2]),
    ("MASK_AUTHORITY",mask,expected[3]),
    ("TRAINER",trainer,expected[4]),
    ("GEN3",gen3,expected[5]),
    ("PACKING_ROOTS",roots,expected[6]),
    ("PACKING_FEATURES",features,expected[7]),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    got=hashlib.sha256(path.read_bytes()).hexdigest()
    if got!=sha_expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{got}:expected={sha_expected}")

if not c0.is_file():
    raise SystemExit("C0_REPORT_MISSING")
doc=json.loads(c0.read_text())
if doc.get("status")!="PASS":
    raise SystemExit("C0_NOT_PASS")
if doc.get("trainer_gpu_before_bootstrap") is not True:
    raise SystemExit("C0_STAGE17_ORDER_BUG_NOT_CONFIRMED")
split=doc.get("dedicated_warmup_split",{})
if len(split.get("train_roots",[]))!=2 or len(split.get("validation_roots",[]))!=1:
    raise SystemExit("C0_SPLIT_DIFFERS")

# Verify exact installed feasibility API behavior, not only imports.
resolved, feasibility_dataset = load_packing_feasibility_supervision_dataset(dataset)
if resolved != dataset:
    raise SystemExit("FEASIBILITY_DATASET_RESOLVED_PATH_DIFFERS")
by_root = index_packing_feasibility_supervision(feasibility_dataset)
if len(by_root)!=3:
    raise SystemExit(f"FEASIBILITY_INDEX_ROOT_COUNT_DIFFERS:{len(by_root)}")
if ON_DEMAND_RUNTIME_PACKING!="ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS":
    raise SystemExit("ON_DEMAND_RUNTIME_LITERAL_DIFFERS")

print("INSTALL_PREFLIGHT=PASS")
print("EXACT_FEASIBILITY_API=load_tuple_plus_index_packing_feasibility_supervision")
print("FEASIBILITY_ROOT_COUNT=3")
PY
[ "$rc" -eq 0 ] || fail 120 "C1_R1_EXACT_PREFLIGHT_FAILED"

mkdir -p "$(dirname "$TARGET")"

if [ -f "$TARGET" ]; then
  had_target=true
  mkdir -p "$BACKUP_DIR"
  cp -a "$TARGET" "$BACKUP_DIR/run_packing_action_feasibility_warmup_gpu3.py" \
    || fail 120 "BACKUP_EXISTING_RUNNER_FAILED"
fi

cat > "$TARGET" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import math
import os
import tempfile
from pathlib import Path
from typing import Any, Iterable

import torch

from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork,
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.packing_feasibility_supervision import (
    bootstrap_zero_packing_action_branch_,
    index_packing_feasibility_supervision,
    load_packing_feasibility_supervision_dataset,
    packing_action_branch_has_zero_weight_serial_path,
    packing_feasibility_auxiliary_loss,
)
from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
)

PROJECT_DEFAULT = Path("/public/ldx/x_proj/FoldBindRL_next")
PARENT_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
DATASET_SHA = "94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520"
PACKING_ROOTS_SHA = "30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
PACKING_FEATURES_SHA = "5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
TRAINER_SHA = "db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"

TRAIN_ROOTS = (
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
)
VALID_ROOTS = (
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
)

CONTRACT = "packing-action-feasibility-warmup-candidate-v1"


class WarmupError(RuntimeError):
    pass


def _sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _state_cpu(model: torch.nn.Module) -> dict[str, torch.Tensor]:
    return {
        name: tensor.detach().cpu().clone()
        for name, tensor in model.state_dict().items()
    }


def _state_sha(state: dict[str, torch.Tensor]) -> str:
    h = hashlib.sha256()
    for name in sorted(state):
        tensor = state[name].detach().cpu().contiguous()
        h.update(name.encode("utf-8"))
        h.update(str(tensor.dtype).encode("ascii"))
        h.update(str(tuple(tensor.shape)).encode("ascii"))
        h.update(tensor.numpy().tobytes())
    return h.hexdigest()


def _load_trainer_record_adapter(trainer_path: Path):
    if _sha(trainer_path) != TRAINER_SHA:
        raise WarmupError("TRAINER_SHA_DIFFERS")
    spec = importlib.util.spec_from_file_location(
        "packing_action_warmup_trainer_adapter",
        trainer_path,
    )
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    helper = getattr(module, "_record_sample", None)
    if helper is None:
        raise WarmupError("TRAINER_RECORD_SAMPLE_HELPER_MISSING")
    return helper


def _runtime_assets(runtime_path: Path) -> dict[str, Path]:
    runtime = json.loads(runtime_path.read_text(encoding="utf-8"))
    required = (
        "context_artifact",
        "verified_context_artifact",
        "field_artifact",
        "scaffold_root",
    )
    out: dict[str, Path] = {}
    for key in required:
        value = runtime.get(key)
        if not isinstance(value, str) or not value:
            raise WarmupError(f"RUNTIME_ASSET_MISSING:{key}")
        path = Path(value).resolve()
        if not path.exists():
            raise WarmupError(f"RUNTIME_ASSET_PATH_MISSING:{key}:{path}")
        out[key] = path
    return out


def _build_samples(
    *,
    dataset_path: Path,
    runtime_path: Path,
    packing_roots_path: Path,
    packing_features_path: Path,
    trainer_path: Path,
):
    if _sha(dataset_path) != DATASET_SHA:
        raise WarmupError("DATASET_SHA_DIFFERS")
    if _sha(packing_roots_path) != PACKING_ROOTS_SHA:
        raise WarmupError("PACKING_ROOTS_SHA_DIFFERS")
    if _sha(packing_features_path) != PACKING_FEATURES_SHA:
        raise WarmupError("PACKING_FEATURES_SHA_DIFFERS")

    assets = _runtime_assets(runtime_path)

    resolved_dataset_path, dataset = (
        load_packing_feasibility_supervision_dataset(dataset_path)
    )
    if resolved_dataset_path != dataset_path.resolve():
        raise WarmupError("FEASIBILITY_DATASET_RESOLVED_PATH_DIFFERS")
    supervision = index_packing_feasibility_supervision(dataset)

    samples = load_real_packing_policy_value_samples(
        context_artifact=assets["context_artifact"],
        verified_context_artifact=assets["verified_context_artifact"],
        packing_seed_root_artifact=packing_roots_path,
        packing_feature_artifact=packing_features_path,
        field_artifact=assets["field_artifact"],
        scaffold_root=assets["scaffold_root"],
    )
    by_root = {str(sample.base.root_id): sample for sample in samples}
    adapter = _load_trainer_record_adapter(trainer_path)

    adapted: dict[str, Any] = {}
    batch_rows: dict[str, dict[str, Any]] = {}

    for root_id in (*TRAIN_ROOTS, *VALID_ROOTS):
        raw = by_root.get(root_id)
        if raw is None:
            raise WarmupError(f"ROOT_SAMPLE_MISSING:{root_id}")

        packing_fp = str(raw.packing_feature_fingerprint)
        synthetic_row = {
            "root_id": root_id,
            "packing_feature_fingerprint": packing_fp,
            "policy_action_mask_semantics": ON_DEMAND_RUNTIME_PACKING,
        }
        sample = adapter(synthetic_row, by_root)

        view_fp = getattr(sample, "policy_action_view_fingerprint", None)
        if not isinstance(view_fp, str) or len(view_fp) != 64:
            raise WarmupError(
                f"ACTION_VIEW_FINGERPRINT_INVALID:{root_id}:{view_fp!r}"
            )

        record = supervision.get(root_id)
        if record is None:
            raise WarmupError(f"SUPERVISION_ROOT_MISSING:{root_id}")
        if str(record["packing_feature_fingerprint"]) != packing_fp:
            raise WarmupError(f"PACKING_FINGERPRINT_DIFFERS:{root_id}")
        if str(record["policy_action_view_fingerprint"]) != view_fp:
            raise WarmupError(f"ACTION_VIEW_FINGERPRINT_DIFFERS:{root_id}")

        adapted[root_id] = sample
        batch_rows[root_id] = {
            "root_id": root_id,
            "packing_feature_fingerprint": packing_fp,
        }

    return dataset, supervision, adapted, batch_rows


def _make_batch(
    roots: tuple[str, ...],
    adapted: dict[str, Any],
    device: torch.device,
):
    return collate_packing_policy_value_inputs(
        [adapted[root] for root in roots]
    ).to(device)


def _loss(
    model: torch.nn.Module,
    roots: tuple[str, ...],
    adapted: dict[str, Any],
    batch_rows: dict[str, dict[str, Any]],
    supervision: dict[str, dict[str, Any]],
    device: torch.device,
):
    batch = _make_batch(roots, adapted, device)
    output = model(batch)
    rows = [batch_rows[root] for root in roots]
    value, n, pos, neg = packing_feasibility_auxiliary_loss(
        output,
        rows,
        supervision,
    )
    if n < 1 or pos < 1 or neg < 1:
        raise WarmupError(
            f"FEASIBILITY_BATCH_LACKS_BOTH_CLASSES:n={n}:pos={pos}:neg={neg}"
        )
    return value, int(n), int(pos), int(neg), output


def _root_margin(
    output: dict[str, torch.Tensor],
    roots: tuple[str, ...],
    supervision: dict[str, dict[str, Any]],
) -> dict[str, float]:
    logits = output["raw_packing_policy_delta"].detach().cpu()
    margins: dict[str, float] = {}
    for batch_index, root_id in enumerate(roots):
        positive = []
        negative = []
        for label in supervision[root_id]["labels"]:
            pos = int(label["position"])
            aa = int(label["amino_acid_index"])
            value = float(logits[batch_index, pos, aa].item())
            if label["feasible"] is True:
                positive.append(value)
            elif label["feasible"] is False:
                negative.append(value)
        if not positive or not negative:
            raise WarmupError(f"ROOT_DOES_NOT_HAVE_BOTH_CLASSES:{root_id}")
        margins[root_id] = (
            sum(positive) / len(positive)
            - sum(negative) / len(negative)
        )
    return margins


def _mean(values: Iterable[float]) -> float:
    values = list(values)
    if not values:
        raise WarmupError("EMPTY_MEAN")
    return sum(values) / len(values)


def _evaluate(
    model: torch.nn.Module,
    roots: tuple[str, ...],
    adapted: dict[str, Any],
    batch_rows: dict[str, dict[str, Any]],
    supervision: dict[str, dict[str, Any]],
    device: torch.device,
):
    model.eval()
    with torch.no_grad():
        loss, n, pos, neg, output = _loss(
            model,
            roots,
            adapted,
            batch_rows,
            supervision,
            device,
        )
        margins = _root_margin(output, roots, supervision)
    return {
        "loss": float(loss.item()),
        "label_count": n,
        "positive_label_count": pos,
        "negative_label_count": neg,
        "root_margins": margins,
        "mean_margin": _mean(margins.values()),
    }


def _set_dedicated_freeze_boundary(model: torch.nn.Module):
    trainable = []
    frozen = []
    for name, parameter in model.named_parameters():
        should_train = "packing_action" in name.lower()
        parameter.requires_grad_(should_train)
        (trainable if should_train else frozen).append(name)
    if len(trainable) != 8:
        raise WarmupError(
            f"PACKING_ACTION_PARAMETER_COUNT_DIFFERS:{len(trainable)}"
        )
    if not frozen:
        raise WarmupError("NON_PACKING_PARAMETER_SET_EMPTY")
    return trainable, frozen


def _write_candidate(
    *,
    output_root: Path,
    state: dict[str, torch.Tensor],
    metadata: dict[str, Any],
):
    output_root.mkdir(parents=True, exist_ok=True)
    payload = {
        "contract": CONTRACT,
        "parent_checkpoint_sha256": PARENT_SHA,
        "model_state_dict": state,
        "warmup_metadata": metadata,
    }
    fd, temp_name = tempfile.mkstemp(
        prefix=".packing-action-warmup-",
        suffix=".pt",
        dir=output_root,
    )
    os.close(fd)
    temp_path = Path(temp_name)
    try:
        torch.save(payload, temp_path)
        candidate_sha = _sha(temp_path)
        final_path = output_root / f"{candidate_sha}.pt"
        if final_path.exists():
            if _sha(final_path) != candidate_sha:
                raise WarmupError("CANDIDATE_CONTENT_ADDRESS_COLLISION")
            temp_path.unlink()
        else:
            os.replace(temp_path, final_path)
        return candidate_sha, final_path
    finally:
        if temp_path.exists():
            temp_path.unlink()


def _args():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, default=PROJECT_DEFAULT)
    parser.add_argument(
        "--dataset",
        type=Path,
        default=PROJECT_DEFAULT
        / "cache/packing_feasibility_supervision_datasets"
        / f"{DATASET_SHA}.json",
    )
    parser.add_argument(
        "--parent-checkpoint",
        type=Path,
        default=PROJECT_DEFAULT
        / "checkpoints/mcts_policy_value"
        / f"{PARENT_SHA}.pt",
    )
    parser.add_argument(
        "--packing-roots",
        type=Path,
        default=PROJECT_DEFAULT
        / "cache/packing_bound_seed_roots"
        / f"{PACKING_ROOTS_SHA}.json",
    )
    parser.add_argument(
        "--packing-features",
        type=Path,
        default=PROJECT_DEFAULT
        / "cache/packing_policy_features"
        / f"{PACKING_FEATURES_SHA}.json",
    )
    parser.add_argument(
        "--runtime-assets",
        type=Path,
        default=Path("/tmp/a_x/120F30E_R1_runtime_assets.json"),
    )
    parser.add_argument(
        "--trainer",
        type=Path,
        default=PROJECT_DEFAULT / "scripts/run/train_mcts_policy_value_gpu3.py",
    )
    parser.add_argument(
        "--candidate-root",
        type=Path,
        default=PROJECT_DEFAULT / "checkpoints/packing_action_warmup_candidates",
    )
    parser.add_argument(
        "--report",
        type=Path,
        default=Path(
            "/tmp/a_x/120F30E_R9F_C2_packing_action_warmup_gpu3_canary.json"
        ),
    )
    parser.add_argument("--epochs", type=int, default=200)
    parser.add_argument("--patience", type=int, default=30)
    parser.add_argument("--learning-rate", type=float, default=1.0e-3)
    parser.add_argument("--weight-decay", type=float, default=1.0e-4)
    parser.add_argument("--bootstrap-seed", type=int, default=20260815)
    parser.add_argument("--bootstrap-output-scale", type=float, default=1.0e-3)
    parser.add_argument("--minimum-free-gpu-bytes", type=int, default=1 << 30)
    parser.add_argument("--preflight-only", action="store_true")
    return parser.parse_args()


def main():
    args = _args()
    args.report.parent.mkdir(parents=True, exist_ok=True)

    if _sha(args.parent_checkpoint.resolve()) != PARENT_SHA:
        raise WarmupError("PARENT_CHECKPOINT_SHA_DIFFERS")

    dataset, supervision, adapted, batch_rows = _build_samples(
        dataset_path=args.dataset.resolve(),
        runtime_path=args.runtime_assets.resolve(),
        packing_roots_path=args.packing_roots.resolve(),
        packing_features_path=args.packing_features.resolve(),
        trainer_path=args.trainer.resolve(),
    )

    parent_payload = torch.load(
        args.parent_checkpoint.resolve(),
        map_location="cpu",
        weights_only=False,
    )
    model = PackingAwarePolicyValueNetwork()
    model.load_state_dict(parent_payload["model_state_dict"], strict=True)
    parent_state = _state_cpu(model)
    parent_state_sha = _state_sha(parent_state)

    if not packing_action_branch_has_zero_weight_serial_path(model):
        raise WarmupError("PARENT_ZERO_WEIGHT_SERIAL_PATH_NOT_PRESENT")

    bootstrap = bootstrap_zero_packing_action_branch_(
        model,
        seed=args.bootstrap_seed,
        output_scale=args.bootstrap_output_scale,
    )
    if bootstrap.get("status") != "BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH":
        raise WarmupError("CPU_BOOTSTRAP_DID_NOT_TRIGGER")
    if packing_action_branch_has_zero_weight_serial_path(model):
        raise WarmupError("CPU_BOOTSTRAP_DID_NOT_BREAK_ZERO_SERIAL_PATH")

    trainable_names, frozen_names = _set_dedicated_freeze_boundary(model)

    if args.preflight_only:
        print("PACKING_ACTION_WARMUP_PREFLIGHT=PASS")
        print("EXACT_FEASIBILITY_API=index_packing_feasibility_supervision")
        print("PARENT_CHECKPOINT_SHA256=" + PARENT_SHA)
        print("DATASET_SHA256=" + DATASET_SHA)
        print("DATASET_RECORD_COUNT=" + str(dataset["record_count"]))
        print("DATASET_LABEL_COUNT=" + str(dataset["label_count"]))
        print("TRAIN_ROOT_COUNT=" + str(len(TRAIN_ROOTS)))
        print("VALIDATION_ROOT_COUNT=" + str(len(VALID_ROOTS)))
        print("TRAINABLE_PARAMETER_COUNT=" + str(len(trainable_names)))
        print("GPU_USED=false")
        return 0

    if os.environ.get("CUDA_VISIBLE_DEVICES") != "3":
        raise WarmupError(
            "CUDA_VISIBLE_DEVICES_MUST_EQUAL_3:"
            + repr(os.environ.get("CUDA_VISIBLE_DEVICES"))
        )
    if not torch.cuda.is_available():
        raise WarmupError("CUDA_NOT_AVAILABLE")
    if torch.cuda.device_count() != 1:
        raise WarmupError(
            f"VISIBLE_CUDA_DEVICE_COUNT_DIFFERS:{torch.cuda.device_count()}"
        )

    free_bytes, total_bytes = torch.cuda.mem_get_info(0)
    if free_bytes < args.minimum_free_gpu_bytes:
        raise WarmupError(
            f"INSUFFICIENT_GPU3_FREE_MEMORY:{free_bytes}:"
            f"minimum={args.minimum_free_gpu_bytes}"
        )

    device = torch.device("cuda:0")
    model = model.to(device)

    before_train = _evaluate(
        model, TRAIN_ROOTS, adapted, batch_rows, supervision, device
    )
    before_valid = _evaluate(
        model, VALID_ROOTS, adapted, batch_rows, supervision, device
    )

    trainable_parameters = [
        parameter
        for name, parameter in model.named_parameters()
        if "packing_action" in name.lower() and parameter.requires_grad
    ]
    optimizer = torch.optim.AdamW(
        trainable_parameters,
        lr=args.learning_rate,
        weight_decay=args.weight_decay,
    )

    best_valid_loss = math.inf
    best_epoch = -1
    best_state = None
    history = []
    stale = 0

    for epoch in range(args.epochs):
        model.train()
        optimizer.zero_grad(set_to_none=True)

        train_loss, _, _, _, _ = _loss(
            model, TRAIN_ROOTS, adapted, batch_rows, supervision, device
        )
        train_loss.backward()

        nonzero_gradient_weight_count = 0
        for name, parameter in model.named_parameters():
            if (
                "packing_action" in name.lower()
                and name.endswith(".weight")
                and parameter.grad is not None
                and int(torch.count_nonzero(parameter.grad).item()) > 0
            ):
                nonzero_gradient_weight_count += 1
        if nonzero_gradient_weight_count < 1:
            raise WarmupError(
                "NO_PACKING_ACTION_WEIGHT_RECEIVED_NONZERO_GRADIENT"
            )

        optimizer.step()

        train_eval = _evaluate(
            model, TRAIN_ROOTS, adapted, batch_rows, supervision, device
        )
        valid_eval = _evaluate(
            model, VALID_ROOTS, adapted, batch_rows, supervision, device
        )

        history.append(
            {
                "epoch": epoch,
                "train_loss": train_eval["loss"],
                "train_mean_margin": train_eval["mean_margin"],
                "valid_loss": valid_eval["loss"],
                "valid_mean_margin": valid_eval["mean_margin"],
            }
        )

        if valid_eval["loss"] < best_valid_loss - 1.0e-12:
            best_valid_loss = valid_eval["loss"]
            best_epoch = epoch
            best_state = _state_cpu(model)
            stale = 0
        else:
            stale += 1

        if stale >= args.patience:
            break

    if best_state is None:
        raise WarmupError("NO_BEST_STATE_CAPTURED")

    model.load_state_dict(best_state, strict=True)

    after_train = _evaluate(
        model, TRAIN_ROOTS, adapted, batch_rows, supervision, device
    )
    after_valid = _evaluate(
        model, VALID_ROOTS, adapted, batch_rows, supervision, device
    )

    valid_loss_improved = after_valid["loss"] < before_valid["loss"]
    valid_margin_improved = (
        after_valid["mean_margin"] > before_valid["mean_margin"]
    )
    train_loss_improved = after_train["loss"] < before_train["loss"]
    train_margin_improved = (
        after_train["mean_margin"] > before_train["mean_margin"]
    )

    best_state_cpu = _state_cpu(model)

    nonpacking_equal = True
    packing_changed = 0
    useful_packing_weight_nonzero = 0

    for name, parent_tensor in parent_state.items():
        candidate_tensor = best_state_cpu[name]
        if "packing_action" in name.lower():
            if not torch.equal(parent_tensor, candidate_tensor):
                packing_changed += 1
            if (
                name.endswith(".weight")
                and int(torch.count_nonzero(candidate_tensor).item()) > 0
            ):
                useful_packing_weight_nonzero += 1
        elif not torch.equal(parent_tensor, candidate_tensor):
            nonpacking_equal = False

    if not nonpacking_equal:
        raise WarmupError("NON_PACKING_PARAMETER_CHANGED")
    if packing_changed < 1:
        raise WarmupError("NO_PACKING_ACTION_PARAMETER_CHANGED")
    if useful_packing_weight_nonzero < 1:
        raise WarmupError("PACKING_ACTION_WEIGHTS_REMAIN_ZERO")

    canary_pass = all(
        (
            valid_loss_improved,
            valid_margin_improved,
            train_loss_improved,
            train_margin_improved,
        )
    )

    metadata = {
        "stage": "120F30E_R9F_C2",
        "contract": CONTRACT,
        "dataset_sha256": DATASET_SHA,
        "parent_checkpoint_sha256": PARENT_SHA,
        "parent_state_sha256": parent_state_sha,
        "candidate_state_sha256": _state_sha(best_state_cpu),
        "train_roots": list(TRAIN_ROOTS),
        "validation_roots": list(VALID_ROOTS),
        "bootstrap": bootstrap,
        "epochs_requested": args.epochs,
        "epochs_completed": len(history),
        "best_epoch": best_epoch,
        "learning_rate": args.learning_rate,
        "weight_decay": args.weight_decay,
        "before_train": before_train,
        "before_validation": before_valid,
        "after_train": after_train,
        "after_validation": after_valid,
        "validation_loss_improved": valid_loss_improved,
        "validation_margin_improved": valid_margin_improved,
        "train_loss_improved": train_loss_improved,
        "train_margin_improved": train_margin_improved,
        "packing_action_parameter_changed_count": packing_changed,
        "useful_packing_action_weight_nonzero_count":
            useful_packing_weight_nonzero,
        "all_non_packing_parameters_parent_identical": nonpacking_equal,
        "canary_pass": canary_pass,
        "historical_replay_used": False,
        "policy_value_loss_used": False,
        "promotion_allowed": False,
        "active_checkpoint_update_allowed": False,
        "cuda_visible_devices": os.environ.get("CUDA_VISIBLE_DEVICES"),
        "gpu_free_bytes_before_training": int(free_bytes),
        "gpu_total_bytes": int(total_bytes),
    }

    candidate_sha = None
    candidate_path = None

    if canary_pass:
        candidate_sha, candidate_path = _write_candidate(
            output_root=args.candidate_root.resolve(),
            state=best_state_cpu,
            metadata=metadata,
        )

    report = {
        **metadata,
        "status": "PASS" if canary_pass else "CANARY_NOT_READY",
        "classification": (
            "DEDICATED_PACKING_ACTION_GPU3_WARMUP_CANARY_PASS"
            if canary_pass
            else "DEDICATED_PACKING_ACTION_GPU3_WARMUP_DID_NOT_GENERALIZE"
        ),
        "candidate_checkpoint_sha256": candidate_sha,
        "candidate_checkpoint_path":
            str(candidate_path) if candidate_path else None,
        "history": history,
    }

    args.report.write_text(
        json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
        encoding="utf-8",
    )

    print("STAGE_120F30E_R9F_C2_STATUS=" + report["status"])
    print("CLASSIFICATION=" + report["classification"])
    print("TRAIN_LOSS_BEFORE=" + str(before_train["loss"]))
    print("TRAIN_LOSS_AFTER=" + str(after_train["loss"]))
    print("TRAIN_MEAN_MARGIN_BEFORE=" + str(before_train["mean_margin"]))
    print("TRAIN_MEAN_MARGIN_AFTER=" + str(after_train["mean_margin"]))
    print("VALID_LOSS_BEFORE=" + str(before_valid["loss"]))
    print("VALID_LOSS_AFTER=" + str(after_valid["loss"]))
    print("VALID_MEAN_MARGIN_BEFORE=" + str(before_valid["mean_margin"]))
    print("VALID_MEAN_MARGIN_AFTER=" + str(after_valid["mean_margin"]))
    print(
        "PACKING_ACTION_PARAMETER_CHANGED_COUNT="
        + str(packing_changed)
    )
    print(
        "USEFUL_PACKING_ACTION_WEIGHT_NONZERO_COUNT="
        + str(useful_packing_weight_nonzero)
    )
    print("NON_PACKING_PARAMETERS_UNCHANGED=true")
    print("ACTIVE_CHECKPOINT_UPDATE_ALLOWED=false")
    print("PROMOTION_ALLOWED=false")

    if candidate_sha:
        print("CANDIDATE_CHECKPOINT_SHA256=" + candidate_sha)
        print("CANDIDATE_CHECKPOINT_PATH=" + str(candidate_path))
    else:
        print("CANDIDATE_CHECKPOINT_WRITTEN=false")

    print("REPORT=" + str(args.report.resolve()))
    return 0 if canary_pass else 3


if __name__ == "__main__":
    raise SystemExit(main())
PY

chmod 750 "$TARGET" || fail 120 "CHMOD_RUNNER_FAILED"

rc=0
"$PYTHON" -m py_compile "$TARGET" >>"$LOG" 2>&1 || rc=$?
[ "$rc" -eq 0 ] || fail 120 "RUNNER_PY_COMPILE_FAILED"

# CPU-only real runner preflight.
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" "$TARGET" --preflight-only >>"$LOG" 2>&1 || rc=$?
[ "$rc" -eq 0 ] || fail 120 "INSTALLED_RUNNER_CPU_PREFLIGHT_FAILED"

TARGET_SHA="$("$PYTHON" - "$TARGET" <<'PY'
import hashlib,sys
print(hashlib.sha256(open(sys.argv[1],"rb").read()).hexdigest())
PY
)"

"$PYTHON" - "$REPORT" "$TARGET" "$TARGET_SHA" "$BACKUP_DIR" "$had_target" <<'PY'
import json,sys
from pathlib import Path

report=Path(sys.argv[1])
doc={
    "stage":"120F30E_R9F_C1_R1",
    "status":"PASS",
    "classification":
        "EXACT_FEASIBILITY_API_DEDICATED_PACKING_ACTION_WARMUP_RUNNER_INSTALLED",
    "installed_runner":sys.argv[2],
    "installed_runner_sha256":sys.argv[3],
    "backup_dir":sys.argv[4],
    "replaced_existing_runner":sys.argv[5].lower()=="true",
    "exact_feasibility_loader":
        "load_packing_feasibility_supervision_dataset -> (path, dataset)",
    "exact_feasibility_indexer":
        "index_packing_feasibility_supervision(dataset)",
    "runner_contract":"packing-action-feasibility-warmup-candidate-v1",
    "parent_checkpoint_sha256":
        "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a",
    "feasibility_dataset_sha256":
        "94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520",
    "train_root_count":2,
    "validation_root_count":1,
    "trainable_scope":"packing_action_* only",
    "cpu_bootstrap_before_gpu_move":True,
    "historical_replay_used":False,
    "policy_value_loss_used":False,
    "promotion_allowed":False,
    "active_checkpoint_update_allowed":False,
    "gpu_used":False,
    "training_started":False,
    "src_foldbindrl_modified":False,
    "next_stage":"120F30E_R9F_C2_RUN_DEDICATED_PACKING_ACTION_GPU3_WARMUP_CANARY",
}
report.write_text(json.dumps(doc,sort_keys=True,indent=2)+"\n")
PY

echo 'STAGE_120F30E_R9F_C1_R1_STATUS=PASS'
echo 'CLASSIFICATION=EXACT_FEASIBILITY_API_DEDICATED_PACKING_ACTION_WARMUP_RUNNER_INSTALLED'
echo "INSTALLED_RUNNER=$TARGET"
echo "INSTALLED_RUNNER_SHA256=$TARGET_SHA"
echo "BACKUP_DIR=$BACKUP_DIR"
echo 'EXACT_FEASIBILITY_LOADER=load_packing_feasibility_supervision_dataset_returns_path_and_dataset'
echo 'EXACT_FEASIBILITY_INDEXER=index_packing_feasibility_supervision'
echo 'CPU_PREFLIGHT=PASS'
echo 'TRAINABLE_SCOPE=packing_action_*_only'
echo 'CPU_BOOTSTRAP_BEFORE_GPU_MOVE=true'
echo 'HISTORICAL_REPLAY_USED=false'
echo 'POLICY_VALUE_LOSS_USED=false'
echo 'PROMOTION_ALLOWED=false'
echo 'ACTIVE_CHECKPOINT_UPDATE_ALLOWED=false'
echo 'GPU_USED=false'
echo 'TRAINING_STARTED=false'
echo 'SRC_FOLDBINDRL_MODIFIED=false'
echo "REPORT=$REPORT"
echo 'NEXT=120F30E_R9F_C2_RUN_DEDICATED_PACKING_ACTION_GPU3_WARMUP_CANARY'
