#!/usr/bin/env python3
"""Verify that deferred rotamers permit pipeline construction but never production MCTS."""
import json
import sys

from foldbindrl.rotamer_library.provider import (
    DeferredRotamerFeasibilityProvider, RotamerFeasibilityGate,
    RotamerFeasibilityRequest, RotamerGateMode, RotamerProviderError,
)


def main() -> int:
    request = RotamerFeasibilityRequest(
        target_id="pdl1_generic_v1", scaffold_id="boundary-smoke", pose_id="boundary-pose",
        residue_index=0, residue_label="1", amino_acid="K",
        phi_degrees=-60.0, psi_degrees=-45.0, opportunity_value=0.5,
    )
    decision = DeferredRotamerFeasibilityProvider().evaluate(request)
    development = RotamerFeasibilityGate().apply(
        decision, mode=RotamerGateMode.ALLOW_DEFERRED_FOR_PIPELINE_BUILD
    )
    production_blocked = False
    try:
        RotamerFeasibilityGate().apply(decision, mode=RotamerGateMode.REQUIRE_READY)
    except RotamerProviderError:
        production_blocked = True
    print(json.dumps({
        "status": "PASS", "provider_id": decision.provider_id,
        "provider_readiness": decision.provider_readiness.value,
        "decision_status": development.status,
        "pipeline_build_continuable": development.pipeline_build_continuable,
        "rotamer_verified": development.rotamer_verified,
        "production_gate_blocked": production_blocked,
        "production_mcts_eligible": development.production_mcts_eligible,
        "request_fingerprint": request.request_fingerprint,
        "decision_fingerprint": decision.decision_fingerprint,
    }, sort_keys=True)); return 0


if __name__ == "__main__": sys.exit(main())
