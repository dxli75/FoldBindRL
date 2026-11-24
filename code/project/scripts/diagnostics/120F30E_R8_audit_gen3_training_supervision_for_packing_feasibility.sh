#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R8
#
# READ-ONLY audit of Generation-3 training supervision for dynamic packing
# feasibility after R7 proved that the learned packing branch has essentially
# zero rank-corrective effect on the exact feasible 2:Q / rejected 6:R control.
#
# Questions:
#   1) Which replay artifacts actually fed the Generation-3 training path?
#   2) What action-domain / packing-semantics fields are persisted there?
#   3) Is exact on-demand feasibility/provider evidence persisted as a trainable label?
#   4) Does the trainer/loss consume any explicit packing-feasibility supervision?
#   5) Do packing-related checkpoint parameters exist, and are they non-trivial?
#
# Safety:
#   - NO src modification
#   - NO GPU
#   - NO provider call
#   - NO MCTS
#   - NO ESMFold/Boltz/PyRosetta
#   - NO terminal evaluation/backup
#   - NO replay rewrite
#   - NO training/promotion
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F30E_R8_audit_gen3_training_supervision_for_packing_feasibility.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local r7_report="$log_root/120F30E_R7_packing_branch_policy_delta.json"
    local r6_report="$log_root/120F30E_R6_exact_gen3_rank_of_feasible_2Q.json"

    local report="$log_root/120F30E_R8_gen3_training_supervision_for_packing_feasibility.json"
    local details="$log_root/120F30E_R8_gen3_training_supervision_for_packing_feasibility.txt"
    local log_file="$log_root/120F30E_R8_gen3_training_supervision_for_packing_feasibility.log"
    local summary="$log_root/120F30E_R8_SUMMARY.txt"

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$details"
    : > "$summary"
    rm -f "$report"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30E_R8_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi

    cd "$project" || return 120

    local rc=0
    CUDA_VISIBLE_DEVICES="" \
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
    "$python_bin" - \
        "$project" "$r7_report" "$r6_report" "$report" "$details" \
        >>"$log_file" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import collections
import hashlib
import json
import math
import re
import sys
from pathlib import Path
from typing import Any

import torch

project = Path(sys.argv[1]).resolve()
r7_path = Path(sys.argv[2]).resolve()
r6_path = Path(sys.argv[3]).resolve()
report_path = Path(sys.argv[4]).resolve()
details_path = Path(sys.argv[5]).resolve()

for label, path in (("R7", r7_path), ("R6", r6_path)):
    if not path.is_file():
        raise SystemExit(f"F30E_R8_{label}_REPORT_MISSING:{path}")

r7 = json.loads(r7_path.read_text(encoding="utf-8"))
r6 = json.loads(r6_path.read_text(encoding="utf-8"))

if r7.get("status") != "PASS":
    raise SystemExit("F30E_R8_R7_NOT_PASS")
if r7.get("classification") != (
    "BASE_POLICY_DOMINATES_FEASIBILITY_MISORDERING_"
    "PACKING_BRANCH_NO_RANK_CORRECTION"
):
    raise SystemExit("F30E_R8_R7_CLASSIFICATION_DIFFERS")
if r6.get("status") != "PASS" \
        or r6.get("classification") \
            != "GEN3_RAW_POLICY_ALREADY_RANKS_EXACT_FEASIBLE_2Q_BELOW_TOP8":
    raise SystemExit("F30E_R8_R6_AUTHORITY_DIFFERS")

checkpoint_sha = str(r7["checkpoint_sha256"])
checkpoint_path = (
    project / "checkpoints/mcts_policy_value" / f"{checkpoint_sha}.pt"
).resolve()
if not checkpoint_path.is_file() \
        or hashlib.sha256(checkpoint_path.read_bytes()).hexdigest() != checkpoint_sha:
    raise SystemExit("F30E_R8_ACTIVE_CHECKPOINT_IDENTITY_DIFFERS")

# ----------------------------------------------------------------------
# 1) Find learning-cycle states related to the active checkpoint.
# ----------------------------------------------------------------------
state_root = project / "runs/learning_cycles/pdl1_generic_v1"
state_records = []
if state_root.is_dir():
    for state_path in sorted(state_root.glob("*/state.json")):
        try:
            state = json.loads(state_path.read_text(encoding="utf-8"))
        except Exception:
            continue
        text = json.dumps(state, sort_keys=True)
        checkpoint_hits = [
            key for key, value in state.items()
            if isinstance(value, str) and checkpoint_sha in value
        ]
        if checkpoint_sha in text:
            state_records.append({
                "path": str(state_path.resolve()),
                "status": state.get("status"),
                "cycle_id": state.get("cycle_id"),
                "run_id": state.get("run_id"),
                "starting_checkpoint_sha256":
                    state.get("starting_checkpoint_sha256"),
                "checkpoint_key_hits": checkpoint_hits,
                "state": state,
            })

# If the exact resulting checkpoint is not directly in state, retain the most
# recent PASS states whose starting checkpoint is Gen3 authority. This is still
# read-only evidence, and the report distinguishes direct vs contextual matches.
contextual_states = []
if state_root.is_dir():
    for state_path in sorted(state_root.glob("*/state.json")):
        try:
            state = json.loads(state_path.read_text(encoding="utf-8"))
        except Exception:
            continue
        if state.get("status") != "PASS":
            continue
        if state.get("starting_checkpoint_sha256") == checkpoint_sha:
            contextual_states.append({
                "path": str(state_path.resolve()),
                "status": state.get("status"),
                "cycle_id": state.get("cycle_id"),
                "run_id": state.get("run_id"),
                "state": state,
            })

# ----------------------------------------------------------------------
# 2) Discover replay artifacts referenced by matching/contextual states.
#    Also inspect known Generation-3/cumulative replay directories.
# ----------------------------------------------------------------------
candidate_paths = set()

def collect_existing_paths(obj: Any):
    if isinstance(obj, dict):
        for value in obj.values():
            collect_existing_paths(value)
    elif isinstance(obj, list):
        for value in obj:
            collect_existing_paths(value)
    elif isinstance(obj, str):
        if not any(token in obj.lower() for token in (
            "replay", "dataset", "training", "train", "valid"
        )):
            return
        p = Path(obj)
        if not p.is_absolute():
            p = project / p
        p = p.resolve()
        if p.exists() and p.is_file():
            candidate_paths.add(p)

for record in state_records + contextual_states:
    collect_existing_paths(record["state"])

# Conservative project-local fallback discovery. Only likely replay/training
# artifacts are inspected; no file is modified.
fallback_roots = (
    project / "cache",
    project / "runs/learning_cycles/pdl1_generic_v1",
)
for root in fallback_roots:
    if not root.exists():
        continue
    for pattern in ("*replay*.json", "*replay*.jsonl", "*dataset*.json", "*dataset*.jsonl"):
        for path in root.rglob(pattern):
            if path.is_file():
                candidate_paths.add(path.resolve())

def load_records(path: Path):
    try:
        if path.suffix == ".jsonl":
            rows = []
            with path.open("r", encoding="utf-8") as handle:
                for line in handle:
                    line = line.strip()
                    if line:
                        value = json.loads(line)
                        rows.append(value)
            return rows
        doc = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return None
    if isinstance(doc, list):
        return doc
    if isinstance(doc, dict):
        for key in (
            "records", "samples", "replay", "items",
            "train_records", "valid_records"
        ):
            value = doc.get(key)
            if isinstance(value, list):
                return value
    return None

replay_summaries = []
all_field_counts = collections.Counter()
semantic_counts = collections.Counter()
provider_evidence_record_count = 0
explicit_feasibility_label_record_count = 0
packing_features_current_record_count = 0
proposal_action_mask_record_count = 0
packing_action_mask_record_count = 0
policy_target_record_count = 0
value_target_record_count = 0
on_demand_record_count = 0
precomputed_record_count = 0

feasibility_field_names = {
    "feasible",
    "provider_feasible",
    "on_demand_feasible",
    "packing_feasible",
    "provider_decision",
    "provider_decision_label",
}
provider_evidence_field_names = {
    "provider_evidence",
    "provider_evidence_fingerprint",
    "provider_decisions",
    "on_demand_provider_evidence",
}

def flatten_keys(obj: Any, prefix=""):
    keys = set()
    if isinstance(obj, dict):
        for key, value in obj.items():
            kp = f"{prefix}.{key}" if prefix else str(key)
            keys.add(kp)
            keys.update(flatten_keys(value, kp))
    return keys

for path in sorted(candidate_paths):
    records = load_records(path)
    if not isinstance(records, list) or not records:
        continue
    sample_keys = collections.Counter()
    semantics = collections.Counter()
    file_provider_evidence = 0
    file_feasibility_labels = 0
    for record in records:
        if not isinstance(record, dict):
            continue
        keys = set(record.keys())
        for key in keys:
            sample_keys[key] += 1
            all_field_counts[key] += 1

        flattened = flatten_keys(record)
        lower_leafs = {key.split(".")[-1].lower() for key in flattened}

        semantic = (
            record.get("packing_semantics")
            or record.get("packing_mode")
            or record.get("action_mask_semantics")
            or record.get("sample_semantics")
            or record.get("mode")
            or "UNKNOWN"
        )
        semantic = str(semantic).upper()
        semantics[semantic] += 1
        semantic_counts[semantic] += 1
        if "ON_DEMAND" in semantic:
            on_demand_record_count += 1
        if "PRECOMPUTED" in semantic:
            precomputed_record_count += 1

        if "packing_features_current" in keys:
            packing_features_current_record_count += 1
        if "proposal_action_mask" in keys:
            proposal_action_mask_record_count += 1
        if "packing_action_mask" in keys:
            packing_action_mask_record_count += 1

        if any(
            key in keys for key in (
                "policy_target", "policy_targets", "mcts_policy_target",
                "visit_distribution", "policy_distribution"
            )
        ):
            policy_target_record_count += 1
        if any(
            key in keys for key in (
                "value_target", "value", "terminal_value", "target_value"
            )
        ):
            value_target_record_count += 1

        if lower_leafs & provider_evidence_field_names:
            provider_evidence_record_count += 1
            file_provider_evidence += 1
        if lower_leafs & feasibility_field_names:
            explicit_feasibility_label_record_count += 1
            file_feasibility_labels += 1

    replay_summaries.append({
        "path": str(path),
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        "record_count": len(records),
        "top_level_field_counts":
            dict(sorted(sample_keys.items())),
        "semantic_counts": dict(sorted(semantics.items())),
        "provider_evidence_record_count": file_provider_evidence,
        "explicit_feasibility_label_record_count":
            file_feasibility_labels,
    })

# ----------------------------------------------------------------------
# 3) Audit trainer/model source consumption of packing supervision.
# ----------------------------------------------------------------------
source_candidates = []
for root in (
    project / "src/foldbindrl/training",
    project / "src/foldbindrl/model",
    project / "scripts/train",
    project / "scripts/run",
    project / "scripts/data",
):
    if not root.exists():
        continue
    for path in root.rglob("*.py"):
        if path.is_file():
            source_candidates.append(path.resolve())

terms = {
    "packing_features_current",
    "packing_action_mask",
    "proposal_action_mask",
    "provider_evidence",
    "provider_evidence_fingerprint",
    "feasible",
    "on_demand",
    "policy_target",
    "value_target",
    "cross_entropy",
    "kl_div",
    "mse_loss",
    "binary_cross_entropy",
    "bce_with_logits",
    "aux",
    "packing",
}

source_hits = []
loss_function_candidates = []
for path in sorted(set(source_candidates)):
    try:
        text = path.read_text(encoding="utf-8")
    except Exception:
        continue
    lower = text.lower()
    hit_terms = sorted(term for term in terms if term.lower() in lower)
    if not hit_terms:
        continue

    try:
        tree = ast.parse(text)
    except Exception:
        tree = None

    functions = []
    if tree is not None:
        for node in ast.walk(tree):
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                segment = ast.get_source_segment(text, node) or ""
                segment_lower = segment.lower()
                function_hits = sorted(
                    term for term in terms
                    if term.lower() in segment_lower
                )
                if function_hits:
                    functions.append({
                        "name": node.name,
                        "lineno": node.lineno,
                        "hit_terms": function_hits,
                    })
                    if any(
                        token in segment_lower
                        for token in (
                            "loss", "cross_entropy", "kl_div",
                            "mse", "binary_cross_entropy", "bce"
                        )
                    ):
                        loss_function_candidates.append({
                            "path": str(path),
                            "function": node.name,
                            "lineno": node.lineno,
                            "hit_terms": function_hits,
                        })

    source_hits.append({
        "path": str(path),
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        "hit_terms": hit_terms,
        "functions": functions,
    })

# A stricter signal: source files/functions where explicit dynamic-feasibility
# terms and loss terms occur in the same function body.
explicit_feasibility_loss_functions = []
for row in loss_function_candidates:
    path = Path(row["path"])
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        if node.name != row["function"] or node.lineno != row["lineno"]:
            continue
        segment = (ast.get_source_segment(text, node) or "").lower()
        has_feasibility = any(
            term in segment for term in (
                "provider_evidence",
                "provider_feasible",
                "packing_feasible",
                "on_demand_feasible",
                "feasibility",
            )
        )
        has_loss = any(
            token in segment for token in (
                "loss", "cross_entropy", "kl_div",
                "mse", "binary_cross_entropy", "bce"
            )
        )
        if has_feasibility and has_loss:
            explicit_feasibility_loss_functions.append(row)

# ----------------------------------------------------------------------
# 4) Checkpoint parameter audit for packing-related learned parameters.
# ----------------------------------------------------------------------
checkpoint = torch.load(checkpoint_path, map_location="cpu")
state_dict = None
if isinstance(checkpoint, dict):
    for key in ("model_state_dict", "state_dict", "model"):
        value = checkpoint.get(key)
        if isinstance(value, dict) and value:
            state_dict = value
            break
    if state_dict is None and all(
        isinstance(key, str) for key in checkpoint.keys()
    ):
        tensor_values = {
            key: value for key, value in checkpoint.items()
            if torch.is_tensor(value)
        }
        if tensor_values:
            state_dict = tensor_values
if not isinstance(state_dict, dict):
    raise SystemExit("F30E_R8_CHECKPOINT_STATE_DICT_NOT_FOUND")

parameter_rows = []
packing_parameter_rows = []
for name, tensor in state_dict.items():
    if not torch.is_tensor(tensor):
        continue
    value = tensor.detach().float().cpu()
    row = {
        "name": str(name),
        "shape": list(value.shape),
        "numel": int(value.numel()),
        "l2_norm": float(torch.linalg.vector_norm(value).item())
            if value.numel() else 0.0,
        "max_abs": float(value.abs().max().item())
            if value.numel() else 0.0,
        "mean_abs": float(value.abs().mean().item())
            if value.numel() else 0.0,
    }
    parameter_rows.append(row)
    if "packing" in str(name).lower():
        packing_parameter_rows.append(row)

if not packing_parameter_rows:
    raise SystemExit("F30E_R8_NO_PACKING_RELATED_CHECKPOINT_PARAMETERS_FOUND")

packing_numel = sum(row["numel"] for row in packing_parameter_rows)
packing_nonzero_norm_count = sum(
    row["l2_norm"] > 0.0 for row in packing_parameter_rows
)
packing_max_norm = max(row["l2_norm"] for row in packing_parameter_rows)
packing_min_nonzero_norm = min(
    (row["l2_norm"] for row in packing_parameter_rows if row["l2_norm"] > 0),
    default=0.0,
)

# ----------------------------------------------------------------------
# 5) Conservative classification.
# ----------------------------------------------------------------------
has_explicit_replay_feasibility = explicit_feasibility_label_record_count > 0
has_provider_evidence_in_replay = provider_evidence_record_count > 0
has_explicit_feasibility_loss = bool(explicit_feasibility_loss_functions)

if not has_explicit_replay_feasibility \
        and not has_provider_evidence_in_replay \
        and not has_explicit_feasibility_loss:
    classification = (
        "GEN3_TRAINING_PATH_HAS_NO_EXPLICIT_DYNAMIC_PACKING_"
        "FEASIBILITY_SUPERVISION"
    )
    next_stage = (
        "120F30E_R9_DESIGN_FUTURE_ONLY_FEASIBILITY_SUPERVISION_"
        "WITHOUT_MUTATING_HISTORICAL_REPLAY"
    )
elif (has_explicit_replay_feasibility or has_provider_evidence_in_replay) \
        and not has_explicit_feasibility_loss:
    classification = (
        "DYNAMIC_PACKING_EVIDENCE_EXISTS_IN_REPLAY_BUT_IS_NOT_"
        "CONSUMED_BY_AN_EXPLICIT_FEASIBILITY_LOSS"
    )
    next_stage = (
        "120F30E_R9_AUDIT_REPLAY_FIELD_TO_TRAINER_CONSUMPTION_AND_"
        "DESIGN_AUXILIARY_FEASIBILITY_LOSS"
    )
elif has_explicit_feasibility_loss:
    classification = (
        "EXPLICIT_DYNAMIC_PACKING_FEASIBILITY_LOSS_PRESENT_"
        "BUT_LEARNED_BRANCH_HAS_NO_EFFECTIVE_RANK_CORRECTION"
    )
    next_stage = (
        "120F30E_R9_AUDIT_FEASIBILITY_LOSS_WEIGHT_TARGET_COVERAGE_"
        "AND_GRADIENT_MAGNITUDE"
    )
else:
    classification = (
        "MIXED_GEN3_PACKING_SUPERVISION_STATE_REQUIRES_TARGETED_AUDIT"
    )
    next_stage = "120F30E_R9_TARGETED_TRAINER_REPLAY_CONTRACT_AUDIT"

# Frozen authority/source checks.
frozen = {
    "checkpoint": (
        checkpoint_path,
        checkpoint_sha,
    ),
    "wave2": (
        project / "cache/interleaved_mcts_wave_runs"
        / "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json",
        "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99",
    ),
    "old_ledger": (
        project / "cache/interleaved_terminal_candidate_ledgers"
        / "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json",
        "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d",
    ),
}
frozen_status = {}
for label, (path, expected) in frozen.items():
    observed = (
        hashlib.sha256(path.read_bytes()).hexdigest()
        if path.is_file() else None
    )
    frozen_status[label] = {
        "path": str(path),
        "expected_sha256": expected,
        "observed_sha256": observed,
        "unchanged": observed == expected,
    }
if not all(row["unchanged"] for row in frozen_status.values()):
    raise SystemExit("F30E_R8_FROZEN_AUTHORITY_CHANGED")

source_expected = {
    "src/foldbindrl/model/packing_aware_policy_value.py":
        "e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60",
    "src/foldbindrl/mcts/packing_puct_executor.py":
        "e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664",
    "src/foldbindrl/mcts/gpu3_wave_runtime.py":
        "27bafed096bde56842931ebff1e2e6e7c3e8d66c93e78f4ffd8131855037623a",
    "src/foldbindrl/mcts/resumable_search_wave.py":
        "07f9a94910d71a3a853baba0da55fb694f4ae3ea179adee72096ee0790ee9d11",
    "src/foldbindrl/training/policy_action_mask_authority.py":
        "8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623",
}
source_status = {}
for relative, expected in source_expected.items():
    path = project / relative
    observed = (
        hashlib.sha256(path.read_bytes()).hexdigest()
        if path.is_file() else None
    )
    source_status[relative] = {
        "expected_sha256": expected,
        "observed_sha256": observed,
        "unchanged": observed == expected,
    }
if not all(row["unchanged"] for row in source_status.values()):
    raise SystemExit("F30E_R8_SOURCE_CHANGED")

report = {
    "stage": "120F30E_R8",
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "next_stage": next_stage,
    "checkpoint_sha256": checkpoint_sha,
    "r7_control": {
        "classification": r7["classification"],
        "feasible_2Q_full_rank":
            r7["feasible_control_2Q"]["full_rank"],
        "feasible_2Q_packing_gated_off_rank":
            r7["feasible_control_2Q"]["packing_gated_off_rank"],
        "rejected_6R_full_rank":
            r7["rejected_support_control_6R"]["full_rank"],
        "rejected_6R_packing_gated_off_rank":
            r7["rejected_support_control_6R"]["packing_gated_off_rank"],
        "full_vs_off_top8_overlap_count":
            r7["aggregate_policy_delta"]["full_vs_off_top8_overlap_count"],
    },
    "checkpoint_related_state_count": len(state_records),
    "contextual_gen3_start_state_count": len(contextual_states),
    "checkpoint_related_states": state_records,
    "contextual_gen3_start_states": contextual_states,
    "replay_artifact_count": len(replay_summaries),
    "replay_artifacts": replay_summaries,
    "replay_semantic_counts": dict(sorted(semantic_counts.items())),
    "replay_field_counts": dict(sorted(all_field_counts.items())),
    "replay_supervision_counts": {
        "provider_evidence_record_count":
            provider_evidence_record_count,
        "explicit_feasibility_label_record_count":
            explicit_feasibility_label_record_count,
        "packing_features_current_record_count":
            packing_features_current_record_count,
        "proposal_action_mask_record_count":
            proposal_action_mask_record_count,
        "packing_action_mask_record_count":
            packing_action_mask_record_count,
        "policy_target_record_count":
            policy_target_record_count,
        "value_target_record_count":
            value_target_record_count,
        "on_demand_record_count":
            on_demand_record_count,
        "precomputed_record_count":
            precomputed_record_count,
    },
    "training_source_hit_count": len(source_hits),
    "training_source_hits": source_hits,
    "loss_function_candidate_count": len(loss_function_candidates),
    "loss_function_candidates": loss_function_candidates,
    "explicit_dynamic_feasibility_loss_function_count":
        len(explicit_feasibility_loss_functions),
    "explicit_dynamic_feasibility_loss_functions":
        explicit_feasibility_loss_functions,
    "checkpoint_parameter_count": len(parameter_rows),
    "packing_parameter_count": len(packing_parameter_rows),
    "packing_parameter_numel": packing_numel,
    "packing_parameter_nonzero_norm_count":
        packing_nonzero_norm_count,
    "packing_parameter_max_l2_norm": packing_max_norm,
    "packing_parameter_min_nonzero_l2_norm":
        packing_min_nonzero_norm,
    "packing_parameters": packing_parameter_rows,
    "interpretation": {
        "packing_parameters_exist":
            len(packing_parameter_rows) > 0,
        "packing_parameters_nonzero":
            packing_nonzero_norm_count > 0,
        "r7_proves_effective_rank_correction":
            False,
        "explicit_dynamic_feasibility_label_found_in_replay":
            has_explicit_replay_feasibility,
        "provider_evidence_found_in_replay":
            has_provider_evidence_in_replay,
        "explicit_dynamic_feasibility_loss_found":
            has_explicit_feasibility_loss,
    },
    "frozen_authority": frozen_status,
    "source_status": source_status,
    "production_code_modified": False,
    "gpu_used": False,
    "provider_called": False,
    "mcts_expansion_used": False,
    "replay_modified": False,
    "training_started": False,
    "terminal_evaluation_started": False,
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

lines = [
    "F30E_R8 GEN3 TRAINING SUPERVISION FOR PACKING FEASIBILITY",
    "=" * 116,
    f"CLASSIFICATION={classification}",
    f"CHECKPOINT_SHA256={checkpoint_sha}",
    "",
    "R7 CONTROL",
    "-" * 116,
    json.dumps(report["r7_control"], sort_keys=True, indent=2),
    "",
    "REPLAY SUPERVISION COUNTS",
    "-" * 116,
    json.dumps(report["replay_supervision_counts"], sort_keys=True, indent=2),
    "",
    "REPLAY SEMANTICS",
    "-" * 116,
    json.dumps(report["replay_semantic_counts"], sort_keys=True, indent=2),
    "",
    "EXPLICIT FEASIBILITY LOSS FUNCTIONS",
    "-" * 116,
    json.dumps(
        explicit_feasibility_loss_functions,
        ensure_ascii=False,
        sort_keys=True,
        indent=2,
    ),
    "",
    "PACKING CHECKPOINT PARAMETERS",
    "-" * 116,
    f"COUNT={len(packing_parameter_rows)}",
    f"NUMEL={packing_numel}",
    f"NONZERO_NORM_COUNT={packing_nonzero_norm_count}",
    f"MAX_L2_NORM={packing_max_norm:.12g}",
    f"MIN_NONZERO_L2_NORM={packing_min_nonzero_norm:.12g}",
]
for row in packing_parameter_rows:
    lines.append(
        "PARAM={name} SHAPE={shape} NUMEL={numel} "
        "L2={l2:.12g} MAXABS={maxabs:.12g} MEANABS={meanabs:.12g}".format(
            name=row["name"],
            shape=row["shape"],
            numel=row["numel"],
            l2=row["l2_norm"],
            maxabs=row["max_abs"],
            meanabs=row["mean_abs"],
        )
    )
lines.extend([
    "",
    "REPLAY ARTIFACTS",
    "-" * 116,
])
for row in replay_summaries:
    lines.append(
        "PATH={path} RECORDS={records} PROVIDER_EVIDENCE={pe} "
        "FEASIBILITY_LABELS={fl} SEMANTICS={sem}".format(
            path=row["path"],
            records=row["record_count"],
            pe=row["provider_evidence_record_count"],
            fl=row["explicit_feasibility_label_record_count"],
            sem=json.dumps(row["semantic_counts"], sort_keys=True),
        )
    )
lines.extend([
    "",
    "LOSS FUNCTION CANDIDATES",
    "-" * 116,
])
for row in loss_function_candidates:
    lines.append(json.dumps(row, ensure_ascii=False, sort_keys=True))
details_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

print("CLASSIFICATION=" + classification)
print("NEXT_STAGE=" + next_stage)
print("REPLAY_ARTIFACT_COUNT=" + str(len(replay_summaries)))
print("ON_DEMAND_RECORD_COUNT=" + str(on_demand_record_count))
print("PRECOMPUTED_RECORD_COUNT=" + str(precomputed_record_count))
print("PROVIDER_EVIDENCE_RECORD_COUNT=" + str(provider_evidence_record_count))
print("EXPLICIT_FEASIBILITY_LABEL_RECORD_COUNT=" + str(explicit_feasibility_label_record_count))
print("EXPLICIT_FEASIBILITY_LOSS_FUNCTION_COUNT=" + str(len(explicit_feasibility_loss_functions)))
print("PACKING_PARAMETER_COUNT=" + str(len(packing_parameter_rows)))
print("PACKING_PARAMETER_NONZERO_NORM_COUNT=" + str(packing_nonzero_norm_count))
print("PACKING_PARAMETER_MAX_L2_NORM=" + f"{packing_max_norm:.12g}")
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30E_R8_STATUS=FAIL'
            echo "AUDIT_RC=$rc"
            echo 'AUDIT_MODE=READ_ONLY'
            echo 'PRODUCTION_CODE_MODIFIED=false'
            echo 'GPU_USED=false'
            echo 'PROVIDER_CALLED=false'
            echo 'MCTS_EXPANSION_USED=false'
            echo 'REPLAY_MODIFIED=false'
            echo 'TRAINING_STARTED=false'
            echo 'TERMINAL_EVALUATION_STARTED=false'
            echo "REPORT=$report"
            echo "DETAILS=$details"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    local classification next_stage replay_count on_demand precomputed provider_evidence feasibility_labels feasibility_loss packing_params nonzero max_norm
    classification="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["classification"])
PY
)"
    next_stage="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["next_stage"])
PY
)"
    replay_count="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["replay_artifact_count"])
PY
)"
    on_demand="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["replay_supervision_counts"]["on_demand_record_count"])
PY
)"
    precomputed="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["replay_supervision_counts"]["precomputed_record_count"])
PY
)"
    provider_evidence="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["replay_supervision_counts"]["provider_evidence_record_count"])
PY
)"
    feasibility_labels="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["replay_supervision_counts"]["explicit_feasibility_label_record_count"])
PY
)"
    feasibility_loss="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["explicit_dynamic_feasibility_loss_function_count"])
PY
)"
    packing_params="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["packing_parameter_count"])
PY
)"
    nonzero="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["packing_parameter_nonzero_norm_count"])
PY
)"
    max_norm="$("$python_bin" - "$report" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["packing_parameter_max_l2_norm"])
PY
)"

    {
        echo 'STAGE_120F30E_R8_STATUS=PASS'
        echo 'AUDIT_MODE=READ_ONLY'
        echo "CLASSIFICATION=$classification"
        echo "REPLAY_ARTIFACT_COUNT=$replay_count"
        echo "ON_DEMAND_RECORD_COUNT=$on_demand"
        echo "PRECOMPUTED_RECORD_COUNT=$precomputed"
        echo "PROVIDER_EVIDENCE_RECORD_COUNT=$provider_evidence"
        echo "EXPLICIT_FEASIBILITY_LABEL_RECORD_COUNT=$feasibility_labels"
        echo "EXPLICIT_FEASIBILITY_LOSS_FUNCTION_COUNT=$feasibility_loss"
        echo "PACKING_PARAMETER_COUNT=$packing_params"
        echo "PACKING_PARAMETER_NONZERO_NORM_COUNT=$nonzero"
        echo "PACKING_PARAMETER_MAX_L2_NORM=$max_norm"
        echo 'OLD_WAVE2_UNCHANGED=true'
        echo 'OLD_CANDIDATE_LEDGER_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'F30D_SOURCE_UNCHANGED=true'
        echo 'PRODUCTION_CODE_MODIFIED=false'
        echo 'GPU_USED=false'
        echo 'PROVIDER_CALLED=false'
        echo 'MCTS_EXPANSION_USED=false'
        echo 'REPLAY_MODIFIED=false'
        echo 'TRAINING_STARTED=false'
        echo 'TERMINAL_EVALUATION_STARTED=false'
        echo "REPORT=$report"
        echo "DETAILS=$details"
        echo "LOG=$log_file"
        echo "NEXT=$next_stage"
    } | tee "$summary"

    return 0
}

main "$@"
