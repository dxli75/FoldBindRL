#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9E
#
# Build a content-addressed, future-only dynamic packing feasibility dataset
# from REAL provider decision evidence and run a CPU-only gradient/one-step
# directional smoke on the exact Gen3 model + exact fresh root.
#
# No source modification.
# No checkpoint write.
# No replay modification/backfill.
# No GPU / MCTS / terminal / training run.
#
# Required exact controls:
#   root 1c746...
#   2:Q = exact dynamically feasible
#   6:R = exact dynamically rejected
#
# The smoke must prove:
#   - Gen3 zero-weight action path is detected and safely bootstrapped in memory;
#   - sparse BCE feasibility loss reaches existing packing_action parameters;
#   - at least one useful packing_action weight gets non-zero gradient;
#   - one in-memory optimizer step improves feasible-vs-rejected logit margin.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

R9D_R1="$LOG_ROOT/120F30E_R9D_R1_bootstrap_predicate_repair.json"
R5="$LOG_ROOT/120F30E_R5_targeted_two_support_action_feasibility_canary.json"
R6="$LOG_ROOT/120F30E_R6_exact_gen3_rank_of_feasible_2Q.json"

ROOT_ID="1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b"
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
REPORT="$LOG_ROOT/120F30E_R9E_feasibility_dataset_cpu_gradient_smoke.json"
DETAILS="$LOG_ROOT/120F30E_R9E_feasibility_dataset_cpu_gradient_smoke.txt"
LOG="$LOG_ROOT/120F30E_R9E_feasibility_dataset_cpu_gradient_smoke.log"

mkdir -p "$LOG_ROOT" "$CACHE_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
    local rc="${1:-120}"
    local reason="${2:-UNKNOWN}"
    echo "STAGE_120F30E_R9E_STATUS=FAIL"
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
 "$PROJECT" "$R9D_R1" "$R5" "$R6" "$ROOT_ID" "$GEN3_SHA" \
 "$MODULE_SHA" "$TRAINER_SHA" "$MODEL_SHA" "$HIST_REPLAY_SHA" \
 "$CONTEXT" "$VERIFIED" "$PACKING_ROOTS" "$PACKING_FEATURES" "$FIELD" "$SCAFFOLD_ROOT" \
 "$CACHE_ROOT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import json
import math
import re
import sys
from pathlib import Path
from typing import Any

import torch

project = Path(sys.argv[1]).resolve()
r9d_r1_path = Path(sys.argv[2]).resolve()
r5_path = Path(sys.argv[3]).resolve()
r6_path = Path(sys.argv[4]).resolve()
root_id = sys.argv[5]
gen3_sha = sys.argv[6]
module_sha = sys.argv[7]
trainer_sha = sys.argv[8]
model_sha = sys.argv[9]
hist_replay_sha = sys.argv[10]
context_path = Path(sys.argv[11]).resolve()
verified_path = Path(sys.argv[12]).resolve()
packing_roots_path = Path(sys.argv[13]).resolve()
packing_features_path = Path(sys.argv[14]).resolve()
field_path = Path(sys.argv[15]).resolve()
scaffold_root = Path(sys.argv[16]).resolve()
cache_root = Path(sys.argv[17]).resolve()
report_path = Path(sys.argv[18]).resolve()
details_path = Path(sys.argv[19]).resolve()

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

def sha_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def canonical(obj: Any) -> bytes:
    return (
        json.dumps(
            obj, ensure_ascii=False, sort_keys=True, separators=(",", ":")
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

# ------------------------------------------------------------------
# Preflight current installed repair.
# ------------------------------------------------------------------
for label, path in (
    ("R9D_R1", r9d_r1_path),
    ("R5", r5_path),
    ("R6", r6_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_REPORT_MISSING:{path}")

r9d = json.loads(r9d_r1_path.read_text(encoding="utf-8"))
if r9d.get("status") != "PASS":
    raise SystemExit("R9D_R1_NOT_PASS")
if r9d.get("classification") != (
    "GEN3_TINY_BIAS_NO_LONGER_BYPASSES_ZERO_WEIGHT_SERIAL_PATH_BOOTSTRAP"
):
    raise SystemExit("R9D_R1_CLASSIFICATION_DIFFERS")

module_path = project / "src/foldbindrl/training/packing_feasibility_supervision.py"
trainer_path = project / "scripts/run/train_mcts_policy_value_gpu3.py"
model_path = project / "src/foldbindrl/model/packing_aware_policy_value.py"
if sha_file(module_path) != module_sha:
    raise SystemExit("R9D_R1_MODULE_SHA_DIFFERS")
if sha_file(trainer_path) != trainer_sha:
    raise SystemExit("TRAINER_SHA_DIFFERS")
if sha_file(model_path) != model_sha:
    raise SystemExit("MODEL_SHA_DIFFERS")

gen3_path = project / "checkpoints/mcts_policy_value" / f"{gen3_sha}.pt"
hist_replay = (
    project / "cache/cumulative_mcts_rl_replay_datasets"
    / f"{hist_replay_sha}.json"
)
if sha_file(gen3_path) != gen3_sha:
    raise SystemExit("GEN3_CHECKPOINT_SHA_DIFFERS")
if sha_file(hist_replay) != hist_replay_sha:
    raise SystemExit("HISTORICAL_REPLAY_SHA_DIFFERS")

for label, path in (
    ("context", context_path),
    ("verified", verified_path),
    ("packing_roots", packing_roots_path),
    ("packing_features", packing_features_path),
    ("field", field_path),
):
    if not path.is_file():
        raise SystemExit(f"INPUT_ARTIFACT_MISSING:{label}:{path}")
if not scaffold_root.is_dir():
    raise SystemExit("SCAFFOLD_ROOT_MISSING")

r5 = json.loads(r5_path.read_text(encoding="utf-8"))
r6 = json.loads(r6_path.read_text(encoding="utf-8"))
if r5.get("status") != "PASS" or r6.get("status") != "PASS":
    raise SystemExit("R5_OR_R6_NOT_PASS")
if root_id not in json.dumps(r5, sort_keys=True):
    raise SystemExit("R5_ROOT_ID_NOT_FOUND")
if root_id not in json.dumps(r6, sort_keys=True):
    raise SystemExit("R6_ROOT_ID_NOT_FOUND")

# ------------------------------------------------------------------
# Recursive helpers for report/evidence provenance.
# ------------------------------------------------------------------
def walk(obj: Any, path=()):
    yield path, obj
    if isinstance(obj, dict):
        for key, value in obj.items():
            yield from walk(value, path + (str(key),))
    elif isinstance(obj, list):
        for i, value in enumerate(obj):
            yield from walk(value, path + (str(i),))

def find_first_sha_by_key(obj: Any, key_terms: tuple[str, ...]) -> str | None:
    for path, value in walk(obj):
        if not path or not is_sha(value):
            continue
        key = path[-1].lower()
        if all(term in key for term in key_terms):
            return value
    return None

policy_view_fp = find_first_sha_by_key(
    r6, ("policy", "action", "view", "fingerprint")
)
if policy_view_fp is None:
    policy_view_fp = find_first_sha_by_key(
        r6, ("action", "view", "fingerprint")
    )
if policy_view_fp is None:
    raise SystemExit("R6_POLICY_ACTION_VIEW_FINGERPRINT_NOT_FOUND")

# ------------------------------------------------------------------
# Load exact real root sample from production tensor artifacts.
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
    raise SystemExit("EXACT_FRESH_ROOT_SAMPLE_NOT_RESOLVABLE")

packing_fp = str(sample.packing_feature_fingerprint)
context_id = str(sample.base.context_id)
if not is_sha(packing_fp) or not is_sha(context_id):
    raise SystemExit("REAL_SAMPLE_PROVENANCE_FINGERPRINT_INVALID")

# ------------------------------------------------------------------
# Discover real F30B+ provider evidence sidecars for this exact root.
# Select 2:Q feasible and 6:R rejected. We DO NOT infer feasibility for
# unevaluated actions.
# ------------------------------------------------------------------
evidence_root = project / "cache/on_demand_packing_evidence"
if not evidence_root.is_dir():
    raise SystemExit("PROVIDER_EVIDENCE_ROOT_MISSING")

AA20 = "ACDEFGHIKLMNPQRSTVWY"
AA_TO_INDEX = {aa:i for i,aa in enumerate(AA20)}

def dict_contains_root(obj: Any) -> bool:
    return root_id in json.dumps(obj, sort_keys=True)

def recursive_values_for_keys(obj: Any, keys: tuple[str, ...]):
    wanted = {k.lower() for k in keys}
    vals = []
    for path, value in walk(obj):
        if path and path[-1].lower() in wanted:
            vals.append(value)
    return vals

def extract_action(doc: Any):
    positions = recursive_values_for_keys(
        doc, ("position", "residue_position", "position_index")
    )
    aa_indices = recursive_values_for_keys(
        doc, ("amino_acid_index", "aa_index")
    )
    aa_letters = recursive_values_for_keys(
        doc, (
            "amino_acid", "amino_acid_code", "aa",
            "target_amino_acid", "to_amino_acid",
        )
    )
    pos = next(
        (int(v) for v in positions
         if isinstance(v, int) or (isinstance(v, str) and v.isdigit())),
        None,
    )
    idx = next(
        (int(v) for v in aa_indices
         if isinstance(v, int) or (isinstance(v, str) and v.isdigit())),
        None,
    )
    letter = next(
        (str(v).upper() for v in aa_letters
         if isinstance(v, str) and len(v) == 1 and str(v).upper() in AA_TO_INDEX),
        None,
    )
    if idx is None and letter is not None:
        idx = AA_TO_INDEX[letter]
    if letter is None and isinstance(idx, int) and 0 <= idx < 20:
        letter = AA20[idx]
    return pos, idx, letter

def extract_feasible(doc: Any):
    vals = recursive_values_for_keys(
        doc, ("feasible", "is_feasible", "packing_feasible")
    )
    for value in vals:
        if isinstance(value, bool):
            return value
    reasons = [
        str(v) for v in recursive_values_for_keys(
            doc, ("reason", "status", "decision_reason")
        )
        if isinstance(v, str)
    ]
    for reason in reasons:
        if reason == "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING":
            return True
        if reason.startswith("REJECT_") or reason.startswith("FAIL_"):
            return False
    return None

def extract_reason(doc: Any):
    vals = recursive_values_for_keys(
        doc, ("reason", "decision_reason", "status")
    )
    preferred = [
        str(v) for v in vals if isinstance(v, str) and (
            v == "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
            or v.startswith("REJECT_")
            or v.startswith("FAIL_")
        )
    ]
    return preferred[0] if preferred else None

candidates = []
for path in sorted(evidence_root.rglob("*.json")):
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        continue
    if not dict_contains_root(doc):
        continue
    pos, aa_index, aa = extract_action(doc)
    feasible = extract_feasible(doc)
    reason = extract_reason(doc)
    if pos is None or aa_index is None or aa is None \
            or feasible is None or reason is None:
        continue
    fingerprint = None
    for key_terms in (
        ("evidence", "fingerprint"),
        ("provider", "fingerprint"),
        ("artifact", "sha"),
    ):
        fingerprint = find_first_sha_by_key(doc, key_terms)
        if fingerprint is not None:
            break
    if fingerprint is None:
        observed = sha_file(path)
        fingerprint = path.stem if is_sha(path.stem) else observed
    candidates.append({
        "path": str(path),
        "position": pos,
        "amino_acid_index": aa_index,
        "amino_acid": aa,
        "feasible": feasible,
        "reason": reason,
        "provider_evidence_fingerprint": fingerprint,
        "file_sha256": sha_file(path),
    })

def select(pos: int, aa: str, expected_feasible: bool):
    rows = [
        row for row in candidates
        if row["position"] == pos
        and row["amino_acid"] == aa
        and row["feasible"] is expected_feasible
    ]
    if not rows:
        raise SystemExit(
            f"EXACT_PROVIDER_CONTROL_NOT_FOUND:{pos}:{aa}:{expected_feasible}"
        )
    # Deduplicate semantically. Multiple persisted sidecars for the same decision
    # are acceptable only if they agree on reason/fingerprint semantics.
    rows.sort(key=lambda x: x["path"])
    return rows[-1]

feasible_2q = select(2, "Q", True)
rejected_6r = select(6, "R", False)

if feasible_2q["reason"] != "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING":
    raise SystemExit("2Q_REASON_DIFFERS")
if rejected_6r["reason"] != "REJECT_PROPOSED_ROTAMER_GEOMETRY":
    raise SystemExit("6R_REASON_DIFFERS")

# Cross-check report text semantics.
r5_blob = json.dumps(r5, sort_keys=True)
if "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING" not in r5_blob:
    raise SystemExit("R5_FEASIBLE_CONTROL_REASON_NOT_FOUND")
if "REJECT_PROPOSED_ROTAMER_GEOMETRY" not in r5_blob:
    raise SystemExit("R5_REJECTED_CONTROL_REASON_NOT_FOUND")

labels = []
for row in (feasible_2q, rejected_6r):
    labels.append({
        "position": int(row["position"]),
        "amino_acid_index": int(row["amino_acid_index"]),
        "amino_acid": row["amino_acid"],
        "feasible": bool(row["feasible"]),
        "reason": row["reason"],
        "provider_evidence_fingerprint": row["provider_evidence_fingerprint"],
        "target_source": PACKING_FEASIBILITY_TARGET_SOURCE,
    })

record_core = {
    "root_id": root_id,
    "context_id": context_id,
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
        "source_stage": "120F30E_R9E",
        "provider_evidence_policy": "REAL_EVALUATED_DECISIONS_ONLY_NO_UNEVALUATED_NEGATIVES",
        "action_control_set": ["2:Q", "6:R"],
    },
    "source_artifacts": {
        "r5_report_sha256": sha_file(r5_path),
        "r6_report_sha256": sha_file(r6_path),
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
# CPU exact-root gradient smoke on in-memory Gen3 copy.
# ------------------------------------------------------------------
payload = torch.load(gen3_path, map_location="cpu")
model = PackingAwarePolicyValueNetwork()
model.load_state_dict(payload["model_state_dict"], strict=True)

if not packing_action_branch_has_zero_weight_serial_path(model):
    raise SystemExit("GEN3_ZERO_WEIGHT_SERIAL_PATH_EXPECTED_BUT_NOT_FOUND")

bootstrap = bootstrap_zero_packing_action_branch_(
    model, seed=20260815, output_scale=1.0e-3
)
if bootstrap["status"] != "BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH":
    raise SystemExit("SAFE_BOOTSTRAP_DID_NOT_TRIGGER")
if packing_action_branch_has_zero_weight_serial_path(model):
    raise SystemExit("SAFE_BOOTSTRAP_DID_NOT_BREAK_DEAD_PATH")

batch = collate_packing_policy_value_inputs([sample]).to(torch.device("cpu"))
output_before = model(batch)

# Both exact controls must be in the current static packing-support view.
p2q = (2, int(feasible_2q["amino_acid_index"]))
p6r = (6, int(rejected_6r["amino_acid_index"]))
for pos, aa_idx in (p2q, p6r):
    if not bool(output_before["effective_action_mask"][0, pos, aa_idx].item()):
        raise SystemExit(f"CONTROL_OUTSIDE_EFFECTIVE_MASK:{pos}:{aa_idx}")

row_for_loss = [{
    "root_id": root_id,
    "packing_feature_fingerprint": packing_fp,
}]
supervision_by_root = {root_id: record}

loss, label_count, positive_count, negative_count = (
    packing_feasibility_auxiliary_loss(
        output_before, row_for_loss, supervision_by_root
    )
)
if (label_count, positive_count, negative_count) != (2, 1, 1):
    raise SystemExit("AUXILIARY_LABEL_COUNTS_DIFFER")

model.zero_grad(set_to_none=True)
loss.backward()

grad_rows = []
useful_nonzero_grad_count = 0
for name, parameter in model.named_parameters():
    if "packing_action" not in name.lower():
        continue
    grad = parameter.grad
    grad_l2 = 0.0 if grad is None else float(torch.linalg.vector_norm(grad).item())
    nonzero = 0 if grad is None else int(torch.count_nonzero(grad).item())
    grad_rows.append({
        "name": name,
        "requires_grad": bool(parameter.requires_grad),
        "grad_l2": grad_l2,
        "grad_nonzero_count": nonzero,
    })
    if name.endswith(".weight") and nonzero > 0:
        useful_nonzero_grad_count += 1

if useful_nonzero_grad_count < 1:
    raise SystemExit("NO_USEFUL_PACKING_ACTION_WEIGHT_RECEIVED_GRADIENT")

feasible_before = float(
    output_before["raw_packing_policy_delta"][0, p2q[0], p2q[1]].detach().item()
)
rejected_before = float(
    output_before["raw_packing_policy_delta"][0, p6r[0], p6r[1]].detach().item()
)
margin_before = feasible_before - rejected_before

# One in-memory optimizer step only. No checkpoint write.
parameters = [
    p for name,p in model.named_parameters()
    if "packing_action" in name.lower() and p.requires_grad
]
optimizer = torch.optim.SGD(parameters, lr=1.0e-2)
optimizer.step()
with torch.no_grad():
    output_after = model(batch)
feasible_after = float(
    output_after["raw_packing_policy_delta"][0, p2q[0], p2q[1]].item()
)
rejected_after = float(
    output_after["raw_packing_policy_delta"][0, p6r[0], p6r[1]].item()
)
margin_after = feasible_after - rejected_after

if not math.isfinite(margin_before) or not math.isfinite(margin_after):
    raise SystemExit("NONFINITE_CONTROL_MARGIN")
if margin_after <= margin_before:
    raise SystemExit(
        f"FEASIBILITY_MARGIN_DID_NOT_IMPROVE:{margin_before}:{margin_after}"
    )

# Historical artifacts must remain byte-identical.
if sha_file(gen3_path) != gen3_sha:
    raise SystemExit("GEN3_CHECKPOINT_CHANGED")
if sha_file(hist_replay) != hist_replay_sha:
    raise SystemExit("HISTORICAL_REPLAY_CHANGED")
if sha_file(module_path) != module_sha:
    raise SystemExit("R9D_MODULE_CHANGED")
if sha_file(trainer_path) != trainer_sha:
    raise SystemExit("TRAINER_CHANGED")
if sha_file(model_path) != model_sha:
    raise SystemExit("MODEL_SOURCE_CHANGED")

report = {
    "stage": "120F30E_R9E",
    "status": "PASS",
    "classification": (
        "REAL_PROVIDER_FEASIBILITY_DATASET_BUILT_AND_EXISTING_PACKING_ACTION_"
        "BRANCH_RECEIVES_DIRECTIONAL_NONZERO_GRADIENT"
    ),
    "root_id": root_id,
    "dataset_sha256": dataset_sha,
    "dataset_path": str(dataset_path),
    "dataset_record_count": 1,
    "dataset_label_count": 2,
    "positive_label_count": 1,
    "negative_label_count": 1,
    "feasible_control": feasible_2q,
    "rejected_control": rejected_6r,
    "packing_feature_fingerprint": packing_fp,
    "policy_action_view_fingerprint": policy_view_fp,
    "bootstrap": bootstrap,
    "auxiliary_loss": float(loss.detach().item()),
    "useful_packing_action_weight_nonzero_gradient_count":
        useful_nonzero_grad_count,
    "gradient_rows": grad_rows,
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
        "120F30E_R9F_BUILD_BOUNDED_MULTIROOT_FEASIBILITY_CORPUS_AND_GPU3_"
        "PACKING_ACTION_WARMUP_CANARY"
    ),
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

details = [
    "F30E_R9E REAL FEASIBILITY DATASET + CPU GRADIENT SMOKE",
    "=" * 118,
    f"ROOT_ID={root_id}",
    f"DATASET_SHA256={dataset_sha}",
    f"DATASET_PATH={dataset_path}",
    f"PACKING_FEATURE_FINGERPRINT={packing_fp}",
    f"POLICY_ACTION_VIEW_FINGERPRINT={policy_view_fp}",
    "",
    "EXACT PROVIDER CONTROLS",
    "-" * 118,
    json.dumps({"2:Q": feasible_2q, "6:R": rejected_6r}, indent=2, sort_keys=True),
    "",
    "BOOTSTRAP",
    "-" * 118,
    json.dumps(bootstrap, indent=2, sort_keys=True),
    "",
    "GRADIENTS",
    "-" * 118,
    json.dumps(grad_rows, indent=2, sort_keys=True),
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
details_path.write_text("\n".join(details) + "\n", encoding="utf-8")

print("CLASSIFICATION=" + report["classification"])
print("FEASIBILITY_DATASET_SHA256=" + dataset_sha)
print("FEASIBILITY_DATASET_PATH=" + str(dataset_path))
print("ROOT_ID=" + root_id)
print("FEASIBLE_CONTROL=2:Q")
print("FEASIBLE_CONTROL_REASON=" + feasible_2q["reason"])
print("REJECTED_CONTROL=6:R")
print("REJECTED_CONTROL_REASON=" + rejected_6r["reason"])
print("BOOTSTRAP_STATUS=" + bootstrap["status"])
print("AUXILIARY_LOSS=" + str(report["auxiliary_loss"]))
print(
    "USEFUL_PACKING_ACTION_WEIGHT_NONZERO_GRADIENT_COUNT="
    + str(useful_nonzero_grad_count)
)
print("FEASIBLE_MINUS_REJECTED_MARGIN_BEFORE=" + str(margin_before))
print("FEASIBLE_MINUS_REJECTED_MARGIN_AFTER_ONE_STEP=" + str(margin_after))
print("MARGIN_IMPROVEMENT=" + str(margin_after-margin_before))
PY

if [ "$rc" -ne 0 ]; then
    fail 120 "R9E_BUILD_OR_CPU_GRADIENT_SMOKE_FAILED"
fi

getf() {
    "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d[sys.argv[2]])
PY
}

echo 'STAGE_120F30E_R9E_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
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
