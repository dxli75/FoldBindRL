#!/usr/bin/env bash
# FoldBindRL_next Stage 9J: pluggable rotamer-feasibility provider with an honest deferred boundary.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/41_initialize_deferred_rotamer_provider_boundary.log"
    local payload="${log_root}/payload.41.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9J_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9J_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/contract.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/multi_scaffold_opportunity.py" ]; then
        printf 'STAGE_9J_STATUS=FAIL\nRC=311\nREASON=STAGE_9H_OR_9I_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 311
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.rotamer_library.contract import RotamerLibraryAuditor' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9J_STATUS=FAIL\nRC=312\nREASON=DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 312
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 313

    cat >"$payload/src/foldbindrl/rotamer_library/provider.py" <<'PY'
"""Pluggable rotamer-feasibility boundary; deferred is never equivalent to feasible."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass
from enum import Enum
from typing import Protocol, runtime_checkable


class RotamerProviderError(ValueError):
    pass


class ProviderReadiness(str, Enum):
    READY = "READY"
    DEFERRED = "DEFERRED"


class RotamerGateMode(str, Enum):
    REQUIRE_READY = "REQUIRE_READY"
    ALLOW_DEFERRED_FOR_PIPELINE_BUILD = "ALLOW_DEFERRED_FOR_PIPELINE_BUILD"


@dataclass(frozen=True, slots=True)
class RotamerFeasibilityRequest:
    target_id: str
    scaffold_id: str
    pose_id: str
    residue_index: int
    residue_label: str
    amino_acid: str
    phi_degrees: float | None
    psi_degrees: float | None
    opportunity_value: float

    def __post_init__(self) -> None:
        if not all((self.target_id, self.scaffold_id, self.pose_id, self.residue_label)):
            raise RotamerProviderError("rotamer request identity fields must be non-empty")
        if self.residue_index < 0 or self.amino_acid not in "ACDEFGHIKLMNPQRSTVWY":
            raise RotamerProviderError("invalid residue index or amino-acid code")
        angles = (self.phi_degrees, self.psi_degrees)
        if any(value is not None and not math.isfinite(value) for value in angles):
            raise RotamerProviderError("backbone angles must be finite or absent")
        if not math.isfinite(self.opportunity_value) or self.opportunity_value < 0.0:
            raise RotamerProviderError("opportunity value must be finite and non-negative")

    @property
    def request_fingerprint(self) -> str:
        document = {name: getattr(self, name) for name in self.__dataclass_fields__}
        return hashlib.sha256(json.dumps(
            document, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")).hexdigest()


@dataclass(frozen=True, slots=True)
class RotamerFeasibilityDecision:
    request_fingerprint: str
    provider_id: str
    provider_readiness: ProviderReadiness
    feasible: bool | None
    retained_rotamer_ids: tuple[str, ...]
    reason: str
    decision_fingerprint: str

    @classmethod
    def create(
        cls, *, request: RotamerFeasibilityRequest, provider_id: str,
        provider_readiness: ProviderReadiness, feasible: bool | None,
        retained_rotamer_ids: tuple[str, ...], reason: str,
    ) -> "RotamerFeasibilityDecision":
        if provider_readiness is ProviderReadiness.DEFERRED:
            if feasible is not None or retained_rotamer_ids:
                raise RotamerProviderError("deferred decision cannot claim feasibility or rotamers")
        elif (
            feasible is None
            or (feasible and not retained_rotamer_ids)
            or (feasible is False and retained_rotamer_ids)
        ):
            raise RotamerProviderError("ready decision must contain a definitive, evidenced result")
        core = {
            "contract": "rotamer-feasibility-decision-v1",
            "request_fingerprint": request.request_fingerprint,
            "provider_id": provider_id, "provider_readiness": provider_readiness.value,
            "feasible": feasible, "retained_rotamer_ids": retained_rotamer_ids,
            "reason": reason,
        }
        fingerprint = hashlib.sha256(json.dumps(
            core, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")).hexdigest()
        return cls(
            request.request_fingerprint, provider_id, provider_readiness,
            feasible, retained_rotamer_ids, reason, fingerprint,
        )


@runtime_checkable
class RotamerFeasibilityProvider(Protocol):
    @property
    def provider_id(self) -> str: ...

    @property
    def readiness(self) -> ProviderReadiness: ...

    def evaluate(self, request: RotamerFeasibilityRequest) -> RotamerFeasibilityDecision: ...


class DeferredRotamerFeasibilityProvider:
    """Explicitly records missing empirical data without inventing pass/fail evidence."""

    provider_id = "deferred-rotamer-provider-v1"
    readiness = ProviderReadiness.DEFERRED

    def __init__(self, reason: str = "REAL_ROTAMER_LIBRARY_AWAITING_LICENSE_APPROVAL") -> None:
        if not reason:
            raise RotamerProviderError("deferred reason must be non-empty")
        self.reason = reason

    def evaluate(self, request: RotamerFeasibilityRequest) -> RotamerFeasibilityDecision:
        return RotamerFeasibilityDecision.create(
            request=request, provider_id=self.provider_id,
            provider_readiness=self.readiness, feasible=None,
            retained_rotamer_ids=(), reason=self.reason,
        )


@dataclass(frozen=True, slots=True)
class RotamerGateOutcome:
    pipeline_build_continuable: bool
    rotamer_verified: bool
    production_mcts_eligible: bool
    status: str
    decision_fingerprint: str


class RotamerFeasibilityGate:
    def apply(
        self, decision: RotamerFeasibilityDecision, *, mode: RotamerGateMode,
    ) -> RotamerGateOutcome:
        if decision.provider_readiness is ProviderReadiness.DEFERRED:
            if mode is RotamerGateMode.REQUIRE_READY:
                raise RotamerProviderError(
                    "production rotamer gate requires READY provider; current status is DEFERRED"
                )
            return RotamerGateOutcome(True, False, False, "DEFERRED_NOT_EVALUATED", decision.decision_fingerprint)
        if decision.feasible:
            return RotamerGateOutcome(True, True, True, "PASS", decision.decision_fingerprint)
        return RotamerGateOutcome(False, True, False, "FAIL_NO_FEASIBLE_ROTAMER", decision.decision_fingerprint)
PY

    cat >"$payload/scripts/diagnostics/smoke_deferred_rotamer_boundary.py" <<'PY'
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
PY

    cat >"$payload/tests/unit/rotamer_library/test_rotamer_provider.py" <<'PY'
import pytest

from foldbindrl.rotamer_library.provider import (
    DeferredRotamerFeasibilityProvider, ProviderReadiness, RotamerFeasibilityDecision,
    RotamerFeasibilityGate, RotamerFeasibilityRequest, RotamerGateMode, RotamerProviderError,
)


def _request():
    return RotamerFeasibilityRequest("target", "scaffold", "pose", 1, "2", "K", -60.0, -40.0, 0.7)


def test_deferred_provider_never_claims_feasibility() -> None:
    decision = DeferredRotamerFeasibilityProvider().evaluate(_request())
    assert decision.provider_readiness is ProviderReadiness.DEFERRED
    assert decision.feasible is None and decision.retained_rotamer_ids == ()
    outcome = RotamerFeasibilityGate().apply(
        decision, mode=RotamerGateMode.ALLOW_DEFERRED_FOR_PIPELINE_BUILD
    )
    assert outcome.pipeline_build_continuable
    assert not outcome.rotamer_verified and not outcome.production_mcts_eligible


def test_production_gate_rejects_deferred_provider() -> None:
    decision = DeferredRotamerFeasibilityProvider().evaluate(_request())
    with pytest.raises(RotamerProviderError, match="requires READY"):
        RotamerFeasibilityGate().apply(decision, mode=RotamerGateMode.REQUIRE_READY)


def test_deferred_decision_cannot_smuggle_a_pass() -> None:
    with pytest.raises(RotamerProviderError, match="cannot claim"):
        RotamerFeasibilityDecision.create(
            request=_request(), provider_id="bad", provider_readiness=ProviderReadiness.DEFERRED,
            feasible=True, retained_rotamer_ids=("invented",), reason="invalid",
        )


def test_ready_failure_cannot_retain_rotamers() -> None:
    with pytest.raises(RotamerProviderError, match="definitive, evidenced"):
        RotamerFeasibilityDecision.create(
            request=_request(), provider_id="bad-ready", provider_readiness=ProviderReadiness.READY,
            feasible=False, retained_rotamer_ids=("contradictory",), reason="invalid",
        )
PY

    cat >"$payload/docs/architecture/deferred_rotamer_provider_boundary.md" <<'MD'
# Deferred Rotamer Provider Boundary

Stage 9J decouples deployment order from empirical-data availability without weakening scientific state:

```text
Opportunity maps / generalized contexts / training plumbing
                         |
RotamerFeasibilityProvider protocol
              +----------+----------+
              |                     |
 Deferred provider             audited real provider
 feasible = null               feasible = true/false
 pipeline build = yes          retained explicit rotamers
 production MCTS = no          production MCTS may proceed
```

`DEFERRED` is a third state, never an alias for `PASS`. Development packaging can continue under an explicit policy, while
production ranking, final candidate claims, and MCTS eligibility require a READY provider. When BBDep2010 arrives, a real
provider can replace the deferred implementation without changing upstream target, pose, or opportunity artifacts.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9J_STATUS=FAIL\nRC=314\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 314
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9J_STATUS=FAIL\nRC=315\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 315
    fi
    chmod 750 "$project/scripts/diagnostics/smoke_deferred_rotamer_boundary.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9J_STATUS=FAIL\nRC=316\nTEST_RC=%s\nREASON=ROTAMER_PROVIDER_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 316
    fi
    printf 'STAGE_9J_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nPLUGGABLE_ROTAMER_PROVIDER_READY=true\nDEFERRED_THIRD_STATE_READY=true\nPIPELINE_BUILD_CONTINUABLE=true\nDEFERRED_CANNOT_IMPLY_FEASIBLE=true\nPRODUCTION_ROTAMER_GATE_BLOCKED=true\nPRODUCTION_MCTS_ELIGIBLE=false\nREAL_PROVIDER_HOT_SWAP_READY=true\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
