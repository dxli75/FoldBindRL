#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9E_R1
#
# R9E failed only because its generic sidecar scanner could not rediscover the
# exact feasible 2:Q record:
#   EXACT_PROVIDER_CONTROL_NOT_FOUND:2:Q:True
#
# R5 already persisted the exact real targeted-provider decisions in its PASS
# report, including:
#   - action
#   - feasible
#   - reason
#   - request_fingerprint
#   - decision_fingerprint
#   - provider_id
#   - packing_fingerprints
# and explicitly recorded the newly written provider-evidence sidecar path.
#
# R9E_R1 therefore binds supervision directly to the exact R5 provider decision
# records instead of heuristically rediscovering action identity from sidecars.
#
# It then:
#   1) builds a content-addressed future-only feasibility dataset;
#   2) loads the exact Gen3 checkpoint and exact real root tensors;
#   3) triggers the safe zero-weight-serial-path bootstrap in memory;
#   4) runs sparse BCE feasibility backward on 2:Q vs 6:R;
#   5) proves useful packing_action weights receive non-zero gradients;
#   6) performs ONE in-memory SGD step and requires the feasible-minus-rejected
#      raw packing-policy margin to improve.
#
# Safety:
#   - no source modification
#   - no checkpoint write
#   - no historical replay modification
#   - no GPU
#   - no provider call
#   - no MCTS / terminal / native backup
#   - no formal training run

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

R9D_R1="$LOG_ROOT/120F30E_R9D_R1_bootstrap_predicate_repair.json"
R5="$LOG_ROOT/120F30E_R5_targeted_two_support_action_feasibility_canary.json"
R6="$LOG_ROOT/120F30E_R6_exact_gen3_rank_of_feasible_2Q.json"

ROOT_ID="1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b"
CONTEXT_ID="fbe21576ada8925839af5999906e9d961e071bc42fa59aa921390882badda93b"
GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
MODULE_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
HIST_REPLAY_SHA="8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44"

CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"

CACHE_ROOT="$PROJECT/cache/packing_feasibility_supervision_datasets"
REPORT="$LOG_ROOT/120F30E_R9E_R1_r5_bound_feasibility_cpu_gradient_smoke.json"
DETAILS="$LOG_ROOT/120F30E_R9E_R1_r5_bound_feasibility_cpu_gradient_smoke.txt"
LOG="$LOG_ROOT/120F30E_R9E_R1_r5_bound_feasibility_cpu_gradient_smoke.log"

mkdir -p "$LOG_ROOT" "$CACHE_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
    local rc="${1:-120}"
    local reason="${2:-UNKNOWN}"
    echo "STAGE_120F30E_R9E_R1_STATUS=FAIL"
    echo "REASON=$reason"
    echo "RC=$rc"
    echo "LOG=$LOG"
    [ -f "$REPORT" ] && echo "REPORT=$REPORT"
    [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
    exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
 "$PROJECT" "$R9D_R1" "$R5" "$R6" "$ROOT_ID" "$CONTEXT_ID" "$GEN3_SHA" \
 "$MODULE_SHA" "$TRAINER_SHA" "$MODEL_SHA" "$HIST_REPLAY_SHA" \
 "$CONTEXT" "$VERIFIED" "$PACKING_ROOTS" "$PACKING_FEATURES" "$FIELD" "$SCAFFOLD_ROOT" \
 "$CACHE_ROOT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import copy
import hashlib
import json
import math
import sys
from pathlib import Path
from typing import Any

import torch

project = Path(sys.argv[1]).resolve()
r9d_r1_path = Path(sys.argv[2]).resolve()
r5_path = Path(sys.argv[3]).resolve()
r6_path = Path(sys.argv[4]).resolve()
root_id = sys.argv[5]
expected_context_id = sys.argv[6]
gen3_sha = sys.argv[7]
module_sha = sys.argv[8]
trainer_sha = sys.argv[9]
model_sha = sys.argv[10]
hist_replay_sha = sys.argv[11]
context_path = Path(sys.argv[12]).resolve()
verified_path = Path(sys.argv[13]).resolve()
packing_roots_path = Path(sys.argv[14]).resolve()
packing_features_path = Path(sys.argv[15]).resolve()
field_path = Path(sys.argv[16]).resolve()
scaffold_root = Path(sys.argv[17]).resolve()
cache_root = Path(sys.argv[18]).resolve()
report_path = Path(sys.argv[19]).resolve()
details_path = Path(sys.argv[20]).resolve()

from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork,
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.packing_feasibility_supervision import (
    PACKING_FEASIBILITY_SUPERVISION_DATASET_CONTRACT,
    PACKING_FEASIBILITY_TARGET_SOURCE,
    bootstrap_zero_packing_action_branch_,
    packing_action_branch_has_zero_weight_serial_path,
    packing_feasibility_auxiliary_loss,
    validate_packing_feasibility_supervision_dataset,
)

AA20 = "ACDEFGHIKLMNPQRSTVWY"
AA_TO_INDEX = {aa: i for i, aa in enumerate(AA20)}


def sha_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def canonical(obj: Any) -> bytes:
    return (
        json.dumps(
            obj,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        ) + "\n"
    ).encode("utf-8")


def semantic_sha(obj: Any) -> str:
    return hashlib.sha256(canonical(obj)).hexdigest()


def is_sha(value: Any) -> bool:
    if not isinstance(value, str) or len(value) != 64:
        return False
    try:
        int(value, 16)
        return True
    except ValueError:
        return False


def walk(obj: Any, path=()):
    yield path, obj
    if isinstance(obj, dict):
        for key, value in obj.items():
            yield from walk(value, path + (str(key),))
    elif isinstance(obj, list):
        for index, value in enumerate(obj):
            yield from walk(value, path + (str(index),))


def find_first_sha_by_key(
    obj: Any,
    required_terms: tuple[str, ...],
) -> str | None:
    for path, value in walk(obj):
        if not path or not is_sha(value):
            continue
        key = path[-1].lower()
        if all(term in key for term in required_terms):
            return value
    return None


# ------------------------------------------------------------------
# Exact installed-state preflight.
# ------------------------------------------------------------------
for label, path in (
    ("R9D_R1", r9d_r1_path),
    ("R5", r5_path),
    ("R6", r6_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_REPORT_MISSING:{path}")

r9d = json.loads(r9d_r1_path.read_text(encoding="utf-8"))
r5 = json.loads(r5_path.read_text(encoding="utf-8"))
r6 = json.loads(r6_path.read_text(encoding="utf-8"))

if r9d.get("status") != "PASS":
    raise SystemExit("R9D_R1_NOT_PASS")
if r5.get("status") != "PASS":
    raise SystemExit("R5_NOT_PASS")
if r6.get("status") != "PASS":
    raise SystemExit("R6_NOT_PASS")

if r9d.get("classification") != (
    "GEN3_TINY_BIAS_NO_LONGER_BYPASSES_ZERO_WEIGHT_SERIAL_PATH_BOOTSTRAP"
):
    raise SystemExit("R9D_R1_CLASSIFICATION_DIFFERS")

if r5.get("classification") != (
    "SECOND_STATIC_SUPPORT_ACTION_IS_EXACT_DYNAMIC_FEASIBLE_"
    "POLICY_TOP8_MISSED_FEASIBLE_SUPPORT_CONTROL"
):
    raise SystemExit("R5_CLASSIFICATION_DIFFERS")

if r5.get("root_id") != root_id:
    raise SystemExit("R5_ROOT_DIFFERS")
if r5.get("context_id") != expected_context_id:
    raise SystemExit("R5_CONTEXT_DIFFERS")
if r5.get("two_q_exact_dynamic_feasible") is not True:
    raise SystemExit("R5_2Q_FEASIBILITY_DIFFERS")
if r5.get("two_q_exact_dynamic_reason") != (
    "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
):
    raise SystemExit("R5_2Q_REASON_DIFFERS")
if r5.get("six_r_rejection_reproduced") is not True:
    raise SystemExit("R5_6R_REJECTION_NOT_REPRODUCED")
if r5.get("provider_called") is not True:
    raise SystemExit("R5_PROVIDER_WAS_NOT_CALLED")
if r5.get("gpu_used") is not False:
    raise SystemExit("R5_GPU_STATUS_DIFFERS")
if r5.get("production_code_modified") is not False:
    raise SystemExit("R5_PRODUCTION_CODE_STATUS_DIFFERS")

provider_config = r5.get("provider_config")
if provider_config != {
    "cumulative_probability": 0.95,
    "maximum_candidates_per_amino_acid": 8,
}:
    raise SystemExit("R5_PROVIDER_CONFIG_DIFFERS")

module_path = (
    project / "src/foldbindrl/training/packing_feasibility_supervision.py"
)
trainer_path = project / "scripts/run/train_mcts_policy_value_gpu3.py"
model_path = project / "src/foldbindrl/model/packing_aware_policy_value.py"
gen3_path = project / "checkpoints/mcts_policy_value" / f"{gen3_sha}.pt"
hist_replay = (
    project
    / "cache/cumulative_mcts_rl_replay_datasets"
    / f"{hist_replay_sha}.json"
)

for label, path, expected in (
    ("R9D_MODULE", module_path, module_sha),
    ("TRAINER", trainer_path, trainer_sha),
    ("MODEL", model_path, model_sha),
    ("GEN3", gen3_path, gen3_sha),
    ("HISTORICAL_REPLAY", hist_replay, hist_replay_sha),
):
    if not path.is_file() or sha_file(path) != expected:
        raise SystemExit(f"{label}_SHA_DIFFERS")

for label, path in (
    ("CONTEXT", context_path),
    ("VERIFIED", verified_path),
    ("PACKING_ROOTS", packing_roots_path),
    ("PACKING_FEATURES", packing_features_path),
    ("FIELD", field_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
if not scaffold_root.is_dir():
    raise SystemExit("SCAFFOLD_ROOT_MISSING")


# ------------------------------------------------------------------
# Bind directly to exact R5 provider decision records.
# No sidecar action rediscovery.
# ------------------------------------------------------------------
actions = r5.get("actions")
if not isinstance(actions, list) or len(actions) != 2:
    raise SystemExit("R5_ACTION_INVENTORY_DIFFERS")

by_action = {}
for action in actions:
    if not isinstance(action, dict):
        raise SystemExit("R5_ACTION_IS_NOT_MAPPING")
    action_name = action.get("action")
    if not isinstance(action_name, str) or action_name in by_action:
        raise SystemExit("R5_ACTION_IDENTITY_INVALID")
    by_action[action_name] = action

if set(by_action) != {"2:Q", "6:R"}:
    raise SystemExit("R5_CONTROL_ACTION_SET_DIFFERS")

two_q = copy.deepcopy(by_action["2:Q"])
six_r = copy.deepcopy(by_action["6:R"])

expected_provider_id = (
    "bbdep2010-on-demand-packing-provider-v1:"
    "dea025ce2dc74fd5cb8486d8b5f7265106cc5e7856f4ccb728a9f4493f62e2b1"
)

for name, row, pos, aa, feasible, reason in (
    (
        "2:Q",
        two_q,
        2,
        "Q",
        True,
        "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING",
    ),
    (
        "6:R",
        six_r,
        6,
        "R",
        False,
        "REJECT_PROPOSED_ROTAMER_GEOMETRY",
    ),
):
    if row.get("position") != pos:
        raise SystemExit(f"{name}_POSITION_DIFFERS")
    if row.get("amino_acid") != aa:
        raise SystemExit(f"{name}_AMINO_ACID_DIFFERS")
    if row.get("feasible") is not feasible:
        raise SystemExit(f"{name}_FEASIBLE_FLAG_DIFFERS")
    if row.get("reason") != reason:
        raise SystemExit(f"{name}_REASON_DIFFERS")
    if row.get("provider_id") != expected_provider_id:
        raise SystemExit(f"{name}_PROVIDER_ID_DIFFERS")
    if not is_sha(row.get("decision_fingerprint")):
        raise SystemExit(f"{name}_DECISION_FINGERPRINT_INVALID")
    if not is_sha(row.get("request_fingerprint")):
        raise SystemExit(f"{name}_REQUEST_FINGERPRINT_INVALID")
    if int(row.get("evaluated_candidate_count", -1)) != 40:
        raise SystemExit(f"{name}_EVALUATED_CANDIDATE_COUNT_DIFFERS")

if two_q.get("packing_fingerprints") != [
    "7179fb9fdef7ffb1c6f212c58c35e5d9dc59a49feeabeee911680e59ac2d6536",
    "fc35545f74c10d3fdeaaeafad904c5bc6c62ed7779e6a8240e174c1d77ca62de",
]:
    raise SystemExit("2Q_PACKING_FINGERPRINTS_DIFFER")
if six_r.get("packing_fingerprints") != []:
    raise SystemExit("6R_REJECTED_PACKING_FINGERPRINTS_DIFFER")

# R5 explicitly states that this canary wrote one new provider-evidence sidecar.
# It is supplemental provenance. The action truth itself is the exact R5
# decision record above, which also covers the 6:R persistent-cache hit.
sidecar_rows = []
for value in r5.get("new_provider_evidence_files", []):
    path = Path(value)
    sidecar_rows.append({
        "path": str(path),
        "exists": path.is_file(),
        "sha256": sha_file(path) if path.is_file() else None,
    })

if int(r5.get("new_provider_evidence_file_count", -1)) != 1:
    raise SystemExit("R5_PROVIDER_EVIDENCE_FILE_COUNT_DIFFERS")
if len(sidecar_rows) != 1:
    raise SystemExit("R5_PROVIDER_EVIDENCE_PATH_INVENTORY_DIFFERS")
if not sidecar_rows[0]["exists"]:
    raise SystemExit("R5_PROVIDER_EVIDENCE_SIDECAR_MISSING")


# ------------------------------------------------------------------
# Load exact real root tensors.
# ------------------------------------------------------------------
samples = load_real_packing_policy_value_samples(
    context_artifact=context_path,
    verified_context_artifact=verified_path,
    packing_seed_root_artifact=packing_roots_path,
    packing_feature_artifact=packing_features_path,
    field_artifact=field_path,
    scaffold_root=scaffold_root,
)
sample_by_root = {str(value.base.root_id): value for value in samples}
sample = sample_by_root.get(root_id)
if sample is None:
    raise SystemExit("EXACT_ROOT_SAMPLE_NOT_RESOLVABLE")

sample_context_id = str(sample.base.context_id)
if sample_context_id != expected_context_id:
    raise SystemExit("REAL_SAMPLE_CONTEXT_DIFFERS")

packing_fp = str(sample.packing_feature_fingerprint)
if not is_sha(packing_fp):
    raise SystemExit("REAL_SAMPLE_PACKING_FINGERPRINT_INVALID")

# R6 already successfully bound exact Gen3 inference to this root. Use its
# action-view fingerprint if present; otherwise use the sample's explicit
# record-level action-view fingerprint. If both exist, require agreement.
r6_policy_view_fp = find_first_sha_by_key(
    r6, ("policy", "action", "view", "fingerprint")
)
if r6_policy_view_fp is None:
    r6_policy_view_fp = find_first_sha_by_key(
        r6, ("action", "view", "fingerprint")
    )

sample_policy_view_fp = getattr(
    sample, "policy_action_view_fingerprint", None
)
if sample_policy_view_fp is not None:
    sample_policy_view_fp = str(sample_policy_view_fp)
    if not is_sha(sample_policy_view_fp):
        raise SystemExit("SAMPLE_POLICY_ACTION_VIEW_FINGERPRINT_INVALID")

if r6_policy_view_fp is not None and sample_policy_view_fp is not None:
    if r6_policy_view_fp != sample_policy_view_fp:
        raise SystemExit("R6_AND_SAMPLE_POLICY_ACTION_VIEW_FINGERPRINT_DIFFER")

policy_view_fp = r6_policy_view_fp or sample_policy_view_fp
if not is_sha(policy_view_fp):
    raise SystemExit("POLICY_ACTION_VIEW_FINGERPRINT_NOT_RESOLVED")


# ------------------------------------------------------------------
# Build future-only content-addressed dataset.
#
# provider_evidence_fingerprint is intentionally bound to the exact R5
# decision_fingerprint. The request_fingerprint/provider_id/R5 report SHA are
# also persisted, so this is not pretending the R5 decision is a sidecar SHA.
# ------------------------------------------------------------------
labels = []
for row in (two_q, six_r):
    aa = row["amino_acid"]
    labels.append({
        "position": int(row["position"]),
        "amino_acid_index": int(AA_TO_INDEX[aa]),
        "amino_acid": aa,
        "feasible": bool(row["feasible"]),
        "reason": str(row["reason"]),
        "provider_evidence_fingerprint": str(
            row["decision_fingerprint"]
        ),
        "provider_decision_fingerprint": str(
            row["decision_fingerprint"]
        ),
        "provider_request_fingerprint": str(
            row["request_fingerprint"]
        ),
        "provider_id": str(row["provider_id"]),
        "evaluated_candidate_count": int(
            row["evaluated_candidate_count"]
        ),
        "packing_fingerprints": list(
            row["packing_fingerprints"]
        ),
        "target_source": PACKING_FEASIBILITY_TARGET_SOURCE,
        "provenance_authority": (
            "120F30E_R5_EXACT_REAL_TARGETED_PROVIDER_DECISION_RECORD"
        ),
    })

record_core = {
    "root_id": root_id,
    "context_id": expected_context_id,
    "packing_feature_fingerprint": packing_fp,
    "policy_action_view_fingerprint": policy_view_fp,
    "labels": labels,
}
record = {
    **record_core,
    "record_fingerprint": semantic_sha({
        "contract": "packing-feasibility-supervision-record-v1",
        **record_core,
    }),
}

r5_sha = sha_file(r5_path)
r6_sha = sha_file(r6_path)

dataset = {
    "contract": PACKING_FEASIBILITY_SUPERVISION_DATASET_CONTRACT,
    "status": "PASS",
    "target_id": "pdl1_generic_v1",
    "record_count": 1,
    "label_count": 2,
    "positive_label_count": 1,
    "negative_label_count": 1,
    "records": [record],
    "config": {
        "seed": 20260815,
        "source_stage": "120F30E_R9E_R1",
        "provider_evidence_policy": (
            "R5_REAL_EVALUATED_PROVIDER_DECISIONS_ONLY_"
            "NO_UNEVALUATED_NEGATIVES"
        ),
        "action_control_set": ["2:Q", "6:R"],
        "maximum_candidates_per_amino_acid": 8,
        "cumulative_probability": 0.95,
    },
    "source_artifacts": {
        "r5_report_sha256": r5_sha,
        "r6_report_sha256": r6_sha,
        "r5_provider_evidence_sidecars": sidecar_rows,
        "gen3_checkpoint_sha256": gen3_sha,
        "packing_feature_artifact_sha256": packing_features_path.stem,
        "packing_root_artifact_sha256": packing_roots_path.stem,
        "context_artifact_sha256": context_path.stem,
        "verified_context_artifact_sha256": verified_path.stem,
        "field_artifact_sha256": field_path.stem,
    },
}

validate_packing_feasibility_supervision_dataset(dataset)
dataset_bytes = canonical(dataset)
dataset_sha = hashlib.sha256(dataset_bytes).hexdigest()
dataset_path = cache_root / f"{dataset_sha}.json"

if dataset_path.exists():
    if dataset_path.read_bytes() != dataset_bytes:
        raise SystemExit("FEASIBILITY_DATASET_CONTENT_ADDRESS_COLLISION")
else:
    dataset_path.write_bytes(dataset_bytes)

if sha_file(dataset_path) != dataset_sha:
    raise SystemExit("FEASIBILITY_DATASET_ROUNDTRIP_SHA_DIFFERS")


# ------------------------------------------------------------------
# CPU-only exact-root gradient smoke.
# ------------------------------------------------------------------
payload = torch.load(gen3_path, map_location="cpu")
model = PackingAwarePolicyValueNetwork()
model.load_state_dict(payload["model_state_dict"], strict=True)

if not packing_action_branch_has_zero_weight_serial_path(model):
    raise SystemExit("GEN3_ZERO_WEIGHT_SERIAL_PATH_NOT_FOUND")

bootstrap = bootstrap_zero_packing_action_branch_(
    model,
    seed=20260815,
    output_scale=1.0e-3,
)
if bootstrap["status"] != (
    "BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH"
):
    raise SystemExit("SAFE_BOOTSTRAP_DID_NOT_TRIGGER")
if packing_action_branch_has_zero_weight_serial_path(model):
    raise SystemExit("SAFE_BOOTSTRAP_DID_NOT_BREAK_DEAD_PATH")

batch = collate_packing_policy_value_inputs([sample]).to(
    torch.device("cpu")
)
output_before = model(batch)

two_q_index = AA_TO_INDEX["Q"]
six_r_index = AA_TO_INDEX["R"]
controls = ((2, two_q_index, "2:Q"), (6, six_r_index, "6:R"))

for position, aa_index, name in controls:
    if not bool(
        output_before["effective_action_mask"][
            0, position, aa_index
        ].item()
    ):
        raise SystemExit(f"CONTROL_OUTSIDE_EFFECTIVE_MASK:{name}")

row_for_loss = [{
    "root_id": root_id,
    "packing_feature_fingerprint": packing_fp,
}]
supervision_by_root = {root_id: record}

loss, label_count, positive_count, negative_count = (
    packing_feasibility_auxiliary_loss(
        output_before,
        row_for_loss,
        supervision_by_root,
    )
)

if (label_count, positive_count, negative_count) != (2, 1, 1):
    raise SystemExit("AUXILIARY_LABEL_COUNTS_DIFFER")

model.zero_grad(set_to_none=True)
loss.backward()

gradient_rows = []
useful_weight_gradient_count = 0
for name, parameter in model.named_parameters():
    if "packing_action" not in name.lower():
        continue
    gradient = parameter.grad
    grad_l2 = (
        0.0
        if gradient is None
        else float(torch.linalg.vector_norm(gradient).item())
    )
    nonzero_count = (
        0
        if gradient is None
        else int(torch.count_nonzero(gradient).item())
    )
    gradient_rows.append({
        "name": name,
        "requires_grad": bool(parameter.requires_grad),
        "gradient_l2": grad_l2,
        "gradient_nonzero_count": nonzero_count,
    })
    if name.endswith(".weight") and nonzero_count > 0:
        useful_weight_gradient_count += 1

if useful_weight_gradient_count < 1:
    raise SystemExit(
        "NO_USEFUL_PACKING_ACTION_WEIGHT_RECEIVED_GRADIENT"
    )

feasible_before = float(
    output_before["raw_packing_policy_delta"][
        0, 2, two_q_index
    ].detach().item()
)
rejected_before = float(
    output_before["raw_packing_policy_delta"][
        0, 6, six_r_index
    ].detach().item()
)
margin_before = feasible_before - rejected_before

parameters = [
    parameter
    for name, parameter in model.named_parameters()
    if "packing_action" in name.lower()
    and parameter.requires_grad
]
optimizer = torch.optim.SGD(parameters, lr=1.0e-2)
optimizer.step()

with torch.no_grad():
    output_after = model(batch)

feasible_after = float(
    output_after["raw_packing_policy_delta"][
        0, 2, two_q_index
    ].item()
)
rejected_after = float(
    output_after["raw_packing_policy_delta"][
        0, 6, six_r_index
    ].item()
)
margin_after = feasible_after - rejected_after

if not math.isfinite(margin_before) or not math.isfinite(margin_after):
    raise SystemExit("NONFINITE_CONTROL_MARGIN")
if margin_after <= margin_before:
    raise SystemExit(
        "FEASIBILITY_MARGIN_DID_NOT_IMPROVE:"
        f"{margin_before}:{margin_after}"
    )


# ------------------------------------------------------------------
# Frozen-state verification.
# ------------------------------------------------------------------
for label, path, expected in (
    ("R9D_MODULE", module_path, module_sha),
    ("TRAINER", trainer_path, trainer_sha),
    ("MODEL", model_path, model_sha),
    ("GEN3", gen3_path, gen3_sha),
    ("HISTORICAL_REPLAY", hist_replay, hist_replay_sha),
):
    if sha_file(path) != expected:
        raise SystemExit(f"{label}_CHANGED_DURING_R9E_R1")

report = {
    "stage": "120F30E_R9E_R1",
    "status": "PASS",
    "classification": (
        "R5_REAL_PROVIDER_DECISIONS_BOUND_TO_FUTURE_ONLY_FEASIBILITY_"
        "DATASET_AND_PACKING_ACTION_GRADIENT_DIRECTION_CONFIRMED"
    ),
    "root_id": root_id,
    "context_id": expected_context_id,
    "dataset_sha256": dataset_sha,
    "dataset_path": str(dataset_path),
    "dataset_record_count": 1,
    "dataset_label_count": 2,
    "positive_label_count": 1,
    "negative_label_count": 1,
    "r5_report_sha256": r5_sha,
    "r6_report_sha256": r6_sha,
    "provider_id": expected_provider_id,
    "provider_config": provider_config,
    "feasible_control": two_q,
    "rejected_control": six_r,
    "provider_evidence_sidecars": sidecar_rows,
    "packing_feature_fingerprint": packing_fp,
    "policy_action_view_fingerprint": policy_view_fp,
    "bootstrap": bootstrap,
    "auxiliary_loss": float(loss.detach().item()),
    "useful_packing_action_weight_nonzero_gradient_count":
        useful_weight_gradient_count,
    "gradient_rows": gradient_rows,
    "feasible_logit_before": feasible_before,
    "rejected_logit_before": rejected_before,
    "feasible_minus_rejected_margin_before": margin_before,
    "feasible_logit_after_one_step": feasible_after,
    "rejected_logit_after_one_step": rejected_after,
    "feasible_minus_rejected_margin_after_one_step": margin_after,
    "margin_improvement": margin_after - margin_before,
    "source_modified": False,
    "checkpoint_modified": False,
    "historical_replay_modified": False,
    "gpu_used": False,
    "provider_called": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "next_stage": (
        "120F30E_R9F_BUILD_BOUNDED_MULTIROOT_FEASIBILITY_CORPUS_"
        "AND_GPU3_PACKING_ACTION_WARMUP_CANARY"
    ),
}
report_path.write_text(
    json.dumps(
        report,
        ensure_ascii=False,
        sort_keys=True,
        indent=2,
    ) + "\n",
    encoding="utf-8",
)

details = [
    "F30E_R9E_R1 R5-BOUND REAL FEASIBILITY DATASET + CPU GRADIENT SMOKE",
    "=" * 118,
    f"ROOT_ID={root_id}",
    f"CONTEXT_ID={expected_context_id}",
    f"R5_SHA256={r5_sha}",
    f"R6_SHA256={r6_sha}",
    f"DATASET_SHA256={dataset_sha}",
    f"DATASET_PATH={dataset_path}",
    f"PACKING_FEATURE_FINGERPRINT={packing_fp}",
    f"POLICY_ACTION_VIEW_FINGERPRINT={policy_view_fp}",
    "",
    "EXACT R5 PROVIDER DECISIONS",
    "-" * 118,
    json.dumps(
        {"2:Q": two_q, "6:R": six_r},
        ensure_ascii=False,
        sort_keys=True,
        indent=2,
    ),
    "",
    "SUPPLEMENTAL R5 PROVIDER-EVIDENCE SIDECAR",
    "-" * 118,
    json.dumps(sidecar_rows, sort_keys=True, indent=2),
    "",
    "BOOTSTRAP",
    "-" * 118,
    json.dumps(bootstrap, sort_keys=True, indent=2),
    "",
    "GRADIENTS",
    "-" * 118,
    json.dumps(gradient_rows, sort_keys=True, indent=2),
    "",
    "DIRECTIONAL ONE-STEP SMOKE",
    "-" * 118,
    f"FEASIBLE_2Q_BEFORE={feasible_before:.12g}",
    f"REJECTED_6R_BEFORE={rejected_before:.12g}",
    f"MARGIN_BEFORE={margin_before:.12g}",
    f"FEASIBLE_2Q_AFTER={feasible_after:.12g}",
    f"REJECTED_6R_AFTER={rejected_after:.12g}",
    f"MARGIN_AFTER={margin_after:.12g}",
    f"MARGIN_IMPROVEMENT={margin_after-margin_before:.12g}",
]
details_path.write_text(
    "\n".join(details) + "\n",
    encoding="utf-8",
)

print("R5_EXACT_PROVIDER_DECISIONS_BOUND=true")
print("FEASIBILITY_DATASET_SHA256=" + dataset_sha)
print("FEASIBILITY_DATASET_PATH=" + str(dataset_path))
print("FEASIBLE_CONTROL=2:Q")
print("FEASIBLE_CONTROL_REASON=" + two_q["reason"])
print("REJECTED_CONTROL=6:R")
print("REJECTED_CONTROL_REASON=" + six_r["reason"])
print("BOOTSTRAP_STATUS=" + bootstrap["status"])
print("AUXILIARY_LOSS=" + str(float(loss.detach().item())))
print(
    "USEFUL_PACKING_ACTION_WEIGHT_NONZERO_GRADIENT_COUNT="
    + str(useful_weight_gradient_count)
)
print(
    "FEASIBLE_MINUS_REJECTED_MARGIN_BEFORE="
    + str(margin_before)
)
print(
    "FEASIBLE_MINUS_REJECTED_MARGIN_AFTER_ONE_STEP="
    + str(margin_after)
)
print(
    "MARGIN_IMPROVEMENT="
    + str(margin_after - margin_before)
)
PY

if [ "$rc" -ne 0 ]; then
    fail 120 "R9E_R1_BUILD_OR_CPU_GRADIENT_SMOKE_FAILED"
fi

getf() {
    "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d[sys.argv[2]])
PY
}

echo 'STAGE_120F30E_R9E_R1_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo 'R5_EXACT_PROVIDER_DECISIONS_BOUND=true'
echo "FEASIBILITY_DATASET_SHA256=$(getf dataset_sha256)"
echo "FEASIBILITY_DATASET_PATH=$(getf dataset_path)"
echo "DATASET_RECORD_COUNT=$(getf dataset_record_count)"
echo "DATASET_LABEL_COUNT=$(getf dataset_label_count)"
echo "POSITIVE_LABEL_COUNT=$(getf positive_label_count)"
echo "NEGATIVE_LABEL_COUNT=$(getf negative_label_count)"
echo "AUXILIARY_LOSS=$(getf auxiliary_loss)"
echo "USEFUL_PACKING_ACTION_WEIGHT_NONZERO_GRADIENT_COUNT=$(getf useful_packing_action_weight_nonzero_gradient_count)"
echo "FEASIBLE_MINUS_REJECTED_MARGIN_BEFORE=$(getf feasible_minus_rejected_margin_before)"
echo "FEASIBLE_MINUS_REJECTED_MARGIN_AFTER_ONE_STEP=$(getf feasible_minus_rejected_margin_after_one_step)"
echo "MARGIN_IMPROVEMENT=$(getf margin_improvement)"
echo 'GEN3_CHECKPOINT_UNCHANGED=true'
echo 'HISTORICAL_REPLAY_MODIFIED=false'
echo 'SOURCE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'MCTS_USED=false'
echo 'TERMINAL_EVALUATION_STARTED=false'
echo 'NATIVE_BACKUP_STARTED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
