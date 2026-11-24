#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

from foldbindrl.mcts.dynamic_atom_feasibility import FEATURE_NAMES, UNKNOWN_FEATURE_VECTOR


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0e-result", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    source_path = Path(args.r0e_result).resolve()
    source_bytes = source_path.read_bytes()
    source = json.loads(source_bytes)
    classification = source.get("classification", {})
    if source.get("status") != "PASS":
        raise RuntimeError("R0E source status is not PASS")
    if int(source.get("formula_reproduction_count", -1)) != 80:
        raise RuntimeError("R0E formula reproduction is incomplete")
    if not classification.get("feature_semantics_mismatch_confirmed"):
        raise RuntimeError("R0E feature semantics mismatch is not confirmed")
    if classification.get("coordinate_transform_mismatch_demonstrated"):
        raise RuntimeError("R0E unexpectedly reports a coordinate transform mismatch")

    result = {
        "contract": "stage121r0f-dynamic-atom-feasibility-contract-audit-v1",
        "status": "PASS",
        "source_r0e_sha256": hashlib.sha256(source_bytes).hexdigest(),
        "feature_count": len(FEATURE_NAMES),
        "feature_names": list(FEATURE_NAMES),
        "unknown_feature_vector": list(UNKNOWN_FEATURE_VECTOR),
        "static_opportunity_role": "SOFT_CA_RADIAL_HOSTABILITY_PRIOR_ONLY",
        "dynamic_evidence_role": "STATE_CONDITIONED_ATOM_LEVEL_FEASIBILITY_FEATURE",
        "bounded_negative_mask_semantics": "NEVER_HARD_MASK",
        "authoritative_exhaustive_negative_mask_semantics": "HARD_MASK_ELIGIBLE",
        "cache_identity": [
            "context_id", "current_sequence_sha256", "position", "target_amino_acid",
            "geometry_fingerprint", "provider_id", "provider_config_fingerprint",
        ],
        "terminal_model_evidence_allowed": False,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "model_and_checkpoint_changed": False,
        "action_mask_changed": False,
        "physical_thresholds_changed": False,
        "terminal_reward_changed": False,
        "gpu_required": False,
        "next_stage": "121R0G_IMPLEMENT_PROVIDER_EVIDENCE_ADAPTER_AND_SHADOW_VIEW",
    }
    identity = dict(result)
    result["audit_fingerprint"] = hashlib.sha256(
        json.dumps(identity, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).hexdigest()
    Path(args.output).write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps(result, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
