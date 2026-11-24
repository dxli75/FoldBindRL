#!/usr/bin/env bash
set -uo pipefail

# Stage 121R0N -- implement a non-interfering adaptive provider wrapper.
# The effective decision is always the first-tier decision in this stage.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
R0M_RESULT="${R0M_RESULT:-$OUT_ROOT/121R0M_adaptive_two_tier_query_contract.json}"
MODULE="$PROJECT/src/foldbindrl/mcts/adaptive_on_demand_provider.py"
TEST="$PROJECT/tests/unit/mcts/test_adaptive_on_demand_provider.py"
DOC="$PROJECT/docs/architecture/adaptive_on_demand_provider_shadow_mode.md"
DIAGNOSTIC="$PROJECT/scripts/diagnostics/audit_adaptive_provider_shadow_wrapper.py"
RESULT="$OUT_ROOT/121R0N_adaptive_provider_shadow_wrapper.json"
STDERR="$OUT_ROOT/121R0N_adaptive_provider_shadow_wrapper.stderr"
SUMMARY="$OUT_ROOT/121R0N_SUMMARY.txt"
LOG="$OUT_ROOT/121R0N_implement_adaptive_provider_wrapper_in_shadow_mode.log"

mkdir -p "$OUT_ROOT"
report="$OUT_ROOT/foldbindrl_stage121r0n_$(date -u +%Y%m%dT%H%M%SZ)_$$"
staged="$report/staged"
backup="$report/backup"
mkdir -p \
  "$staged/src/foldbindrl/mcts" \
  "$staged/tests/unit/mcts" \
  "$staged/docs/architecture" \
  "$staged/scripts/diagnostics" \
  "$backup"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R0N_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "IMPLEMENTATION_SCOPE=SHADOW_WRAPPER_ONLY"
    echo "EFFECTIVE_DECISION_BEHAVIOR_CHANGED=false"
    echo "PRODUCTION_MCTS_WIRED=false"
    echo "MODEL_INPUT_WIRED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "ROLLBACK_APPLIED=${ROLLBACK_APPLIED:-false}"
    echo "REPORT=$report"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -x "$PYTHON" || fail 121 "PYTHON_NOT_EXECUTABLE"
test -f "$R0M_RESULT" || fail 121 "R0M_RESULT_MISSING"
test -f "$PROJECT/src/foldbindrl/mcts/adaptive_on_demand_query.py" \
  || fail 121 "R0M_CONTRACT_MODULE_MISSING"

"$PYTHON" - "$R0M_RESULT" <<'PY' >>"$LOG" 2>&1
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
if value.get("status") != "PASS":
    raise RuntimeError("R0M result is not PASS")
if value.get("adaptive_query_runtime_wired") is not False:
    raise RuntimeError("R0M runtime boundary differs")
if value.get("next_stage") != "121R0N_IMPLEMENT_ADAPTIVE_PROVIDER_WRAPPER_IN_SHADOW_MODE":
    raise RuntimeError("R0M next-stage identity differs")
print("R0M_SHADOW_WRAPPER_PREFLIGHT=PASS")
PY
PREFLIGHT_RC=$?
test "$PREFLIGHT_RC" -eq 0 || fail 121 "R0M_SHADOW_WRAPPER_PREFLIGHT_FAILED"

for pair in \
  "$MODULE:adaptive_on_demand_provider.py" \
  "$TEST:test_adaptive_on_demand_provider.py" \
  "$DOC:adaptive_on_demand_provider_shadow_mode.md" \
  "$DIAGNOSTIC:audit_adaptive_provider_shadow_wrapper.py"; do
  destination="${pair%%:*}"
  name="${pair#*:}"
  if test -f "$destination"; then
    cp -p "$destination" "$backup/$name"
  fi
done

rollback() {
  local destination name
  for pair in \
    "$MODULE:adaptive_on_demand_provider.py" \
    "$TEST:test_adaptive_on_demand_provider.py" \
    "$DOC:adaptive_on_demand_provider_shadow_mode.md" \
    "$DIAGNOSTIC:audit_adaptive_provider_shadow_wrapper.py"; do
    destination="${pair%%:*}"
    name="${pair#*:}"
    if test -f "$backup/$name"; then
      install -m 750 "$backup/$name" "$destination"
    else
      rm -f "$destination"
    fi
  done
}

cat >"$staged/src/foldbindrl/mcts/adaptive_on_demand_provider.py" <<'PY'
"""Non-interfering shadow wrapper for adaptive on-demand packing queries."""
from __future__ import annotations

import hashlib
import json
import threading
from dataclasses import asdict, dataclass
from typing import Any, Protocol, runtime_checkable

from .adaptive_on_demand_query import (
    AdaptiveDecisionCacheIdentity,
    AdaptiveEscalationPolicy,
    AdaptiveProviderIdentity,
    AdaptiveQueryContractError,
    DEFAULT_ESCALATION_POLICY,
    DEFAULT_FIRST_TIER,
    DEFAULT_SECOND_TIER,
    InitialQueryTraceSummary,
    QueryTierConfig,
    assert_no_terminal_information,
)


SHADOW_OBSERVATION_CONTRACT = "adaptive-on-demand-shadow-observation-v1"
SHADOW_PROVIDER_CONTRACT = "adaptive-on-demand-shadow-provider-v1"


def _canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
    ).encode("utf-8")


def _fingerprint(value: object) -> str:
    return hashlib.sha256(_canonical(value)).hexdigest()


@runtime_checkable
class PackingDecisionProvider(Protocol):
    @property
    def provider_id(self) -> str: ...

    def evaluate(self, request: Any, geometry: Any) -> Any: ...


@runtime_checkable
class InitialQueryTraceSource(Protocol):
    def summarize(
        self, *, request: Any, geometry: Any, initial_decision: Any,
    ) -> InitialQueryTraceSummary: ...


@dataclass(frozen=True, slots=True)
class AdaptiveShadowObservation:
    contract: str
    request_fingerprint: str
    geometry_fingerprint: str
    adaptive_provider_id: str
    escalation_class: str
    escalation_requested: bool
    second_tier_called: bool
    initial_decision_fingerprint: str
    second_tier_decision_fingerprint: str | None
    effective_decision_fingerprint: str
    rescued_feasible_in_shadow: bool
    cache_key: str | None
    trace_fingerprint: str
    observation_fingerprint: str

    @classmethod
    def create(
        cls, *, request_fingerprint: str, geometry_fingerprint: str,
        adaptive_provider_id: str, escalation_class: str,
        escalation_requested: bool, second_tier_called: bool,
        initial_decision_fingerprint: str,
        second_tier_decision_fingerprint: str | None,
        effective_decision_fingerprint: str,
        rescued_feasible_in_shadow: bool, cache_key: str | None,
        trace_fingerprint: str,
    ) -> "AdaptiveShadowObservation":
        if bool(escalation_requested) != bool(second_tier_called):
            raise AdaptiveQueryContractError(
                "shadow escalation request/call state differs"
            )
        if second_tier_called != (second_tier_decision_fingerprint is not None):
            raise AdaptiveQueryContractError("second-tier decision presence differs")
        if second_tier_called != (cache_key is not None):
            raise AdaptiveQueryContractError("adaptive cache identity presence differs")
        if effective_decision_fingerprint != initial_decision_fingerprint:
            raise AdaptiveQueryContractError(
                "shadow effective decision must remain the initial decision"
            )
        if rescued_feasible_in_shadow and not second_tier_called:
            raise AdaptiveQueryContractError("shadow rescue requires second-tier call")
        body = {
            "contract": SHADOW_OBSERVATION_CONTRACT,
            "request_fingerprint": str(request_fingerprint),
            "geometry_fingerprint": str(geometry_fingerprint),
            "adaptive_provider_id": str(adaptive_provider_id),
            "escalation_class": str(escalation_class),
            "escalation_requested": bool(escalation_requested),
            "second_tier_called": bool(second_tier_called),
            "initial_decision_fingerprint": str(initial_decision_fingerprint),
            "second_tier_decision_fingerprint": second_tier_decision_fingerprint,
            "effective_decision_fingerprint": str(effective_decision_fingerprint),
            "rescued_feasible_in_shadow": bool(rescued_feasible_in_shadow),
            "cache_key": cache_key,
            "trace_fingerprint": str(trace_fingerprint),
        }
        return cls(**body, observation_fingerprint=_fingerprint(body))

    def to_document(self) -> dict[str, Any]:
        return asdict(self)


class ShadowAdaptiveOnDemandProvider:
    """Evaluate a second tier when eligible while returning tier one unchanged."""

    contract = SHADOW_PROVIDER_CONTRACT
    shadow_mode = True

    def __init__(
        self, *, first_tier_provider: PackingDecisionProvider,
        second_tier_provider: PackingDecisionProvider,
        trace_source: InitialQueryTraceSource,
        first_tier_config: QueryTierConfig = DEFAULT_FIRST_TIER,
        second_tier_config: QueryTierConfig = DEFAULT_SECOND_TIER,
        escalation_policy: AdaptiveEscalationPolicy = DEFAULT_ESCALATION_POLICY,
    ) -> None:
        if not isinstance(first_tier_provider, PackingDecisionProvider):
            raise TypeError("first-tier provider contract differs")
        if not isinstance(second_tier_provider, PackingDecisionProvider):
            raise TypeError("second-tier provider contract differs")
        if not isinstance(trace_source, InitialQueryTraceSource):
            raise TypeError("initial trace source contract differs")
        if second_tier_config.maximum_candidates_per_amino_acid \
                <= first_tier_config.maximum_candidates_per_amino_acid:
            raise AdaptiveQueryContractError("second tier does not expand inventory")
        self.first_tier_provider = first_tier_provider
        self.second_tier_provider = second_tier_provider
        self.trace_source = trace_source
        self.first_tier_config = first_tier_config
        self.second_tier_config = second_tier_config
        self.escalation_policy = escalation_policy
        self.identity = AdaptiveProviderIdentity.create(
            first_tier_provider_id=first_tier_provider.provider_id,
            second_tier_provider_id=second_tier_provider.provider_id,
            escalation_policy=escalation_policy,
        )
        self._observations: dict[str, AdaptiveShadowObservation] = {}
        self._lock = threading.RLock()

    @property
    def provider_id(self) -> str:
        return self.identity.provider_id

    @property
    def observations(self) -> tuple[AdaptiveShadowObservation, ...]:
        with self._lock:
            return tuple(
                self._observations[key] for key in sorted(self._observations)
            )

    def evaluate(self, request: Any, geometry: Any) -> Any:
        effective, _ = self.evaluate_with_observation(request, geometry)
        return effective

    def evaluate_with_observation(
        self, request: Any, geometry: Any,
    ) -> tuple[Any, AdaptiveShadowObservation]:
        request_fingerprint = str(request.request_fingerprint)
        geometry_fingerprint = str(geometry.geometry_fingerprint)
        initial = self.first_tier_provider.evaluate(request, geometry)
        self._validate_decision(initial, request_fingerprint, "initial")
        trace = self.trace_source.summarize(
            request=request, geometry=geometry, initial_decision=initial,
        )
        if not isinstance(trace, InitialQueryTraceSummary):
            raise AdaptiveQueryContractError("trace source returned wrong contract")
        assert_no_terminal_information(trace.to_document().keys())
        if trace.request_fingerprint != request_fingerprint \
                or trace.geometry_fingerprint != geometry_fingerprint:
            raise AdaptiveQueryContractError("trace request/geometry identity differs")
        if trace.provider_id != self.first_tier_provider.provider_id \
                or trace.provider_config_fingerprint \
                != self.first_tier_config.config_fingerprint:
            raise AdaptiveQueryContractError("trace first-tier provider binding differs")

        escalation_class = self.escalation_policy.classify(trace)
        should_escalate = (
            not bool(initial.feasible)
            and self.escalation_policy.should_escalate(trace)
        )
        second = None
        cache_identity = None
        rescued = False
        if should_escalate:
            cache_identity = AdaptiveDecisionCacheIdentity.create(
                request_fingerprint=request_fingerprint,
                geometry_fingerprint=geometry_fingerprint,
                initial_decision_fingerprint=str(initial.decision_fingerprint),
                initial_trace_fingerprint=trace.trace_fingerprint,
                first_tier_config=self.first_tier_config,
                second_tier_config=self.second_tier_config,
                escalation_policy=self.escalation_policy,
                adaptive_provider=self.identity,
            )
            second = self.second_tier_provider.evaluate(request, geometry)
            self._validate_decision(second, request_fingerprint, "second-tier")
            rescued = bool(second.feasible) and not bool(initial.feasible)

        observation = AdaptiveShadowObservation.create(
            request_fingerprint=request_fingerprint,
            geometry_fingerprint=geometry_fingerprint,
            adaptive_provider_id=self.provider_id,
            escalation_class=escalation_class.value,
            escalation_requested=should_escalate,
            second_tier_called=second is not None,
            initial_decision_fingerprint=str(initial.decision_fingerprint),
            second_tier_decision_fingerprint=(
                None if second is None else str(second.decision_fingerprint)
            ),
            effective_decision_fingerprint=str(initial.decision_fingerprint),
            rescued_feasible_in_shadow=rescued,
            cache_key=None if cache_identity is None else cache_identity.cache_key,
            trace_fingerprint=trace.trace_fingerprint,
        )
        with self._lock:
            incumbent = self._observations.get(observation.observation_fingerprint)
            if incumbent is not None and incumbent != observation:
                raise AdaptiveQueryContractError("conflicting shadow observation")
            self._observations[observation.observation_fingerprint] = observation
        # Critical shadow boundary: never substitute the second-tier decision.
        return initial, observation

    @staticmethod
    def _validate_decision(decision: Any, request_fingerprint: str, name: str) -> None:
        required = (
            "request_fingerprint", "provider_id", "feasible",
            "decision_fingerprint",
        )
        if any(not hasattr(decision, field) for field in required):
            raise AdaptiveQueryContractError(f"{name} decision contract differs")
        if str(decision.request_fingerprint) != request_fingerprint:
            raise AdaptiveQueryContractError(f"{name} decision request differs")

    def close(self) -> None:
        seen: set[int] = set()
        for provider in (self.first_tier_provider, self.second_tier_provider):
            if id(provider) in seen:
                continue
            seen.add(id(provider))
            close = getattr(provider, "close", None)
            if callable(close):
                close()
PY

cat >"$staged/tests/unit/mcts/test_adaptive_on_demand_provider.py" <<'PY'
from types import SimpleNamespace

from foldbindrl.mcts.adaptive_on_demand_provider import (
    ShadowAdaptiveOnDemandProvider,
)
from foldbindrl.mcts.adaptive_on_demand_query import (
    DEFAULT_FIRST_TIER,
    InitialQueryTraceSummary,
)


class Provider:
    def __init__(self, name, feasible):
        self.provider_id = name
        self.feasible = feasible
        self.calls = 0

    def evaluate(self, request, geometry):
        self.calls += 1
        marker = "f" if self.feasible else "e"
        return SimpleNamespace(
            request_fingerprint=request.request_fingerprint,
            provider_id=self.provider_id,
            feasible=self.feasible,
            decision_fingerprint=marker * 64,
        )


class TraceSource:
    def __init__(self, *, excess=0.5, directional=0, all_clash=False):
        self.excess = excess
        self.directional = directional
        self.all_clash = all_clash

    def summarize(self, *, request, geometry, initial_decision):
        retained = 8
        return InitialQueryTraceSummary.create(
            request_fingerprint=request.request_fingerprint,
            geometry_fingerprint=geometry.geometry_fingerprint,
            provider_id=initial_decision.provider_id,
            provider_config_fingerprint=DEFAULT_FIRST_TIER.config_fingerprint,
            retained_candidate_count=retained,
            hard_clash_candidate_count=retained if self.all_clash else 0,
            coarse_pass_count=max(self.directional, 0 if self.excess is None else 1),
            directional_pass_count=self.directional,
            best_nonclashing_anchor_excess_angstrom=self.excess,
            all_top_candidates_clash=self.all_clash,
        )


def inputs():
    return SimpleNamespace(request_fingerprint="a" * 64), \
        SimpleNamespace(geometry_fingerprint="b" * 64)


def test_shadow_rescue_never_changes_effective_decision() -> None:
    first = Provider("first", False)
    second = Provider("second", True)
    wrapper = ShadowAdaptiveOnDemandProvider(
        first_tier_provider=first, second_tier_provider=second,
        trace_source=TraceSource(excess=0.5),
    )
    request, geometry = inputs()
    effective, observation = wrapper.evaluate_with_observation(request, geometry)
    assert effective.provider_id == "first"
    assert effective.feasible is False
    assert observation.rescued_feasible_in_shadow is True
    assert observation.second_tier_called is True
    assert observation.effective_decision_fingerprint == effective.decision_fingerprint
    assert first.calls == 1 and second.calls == 1


def test_tier_c_does_not_call_second_tier() -> None:
    first = Provider("first", False)
    second = Provider("second", True)
    wrapper = ShadowAdaptiveOnDemandProvider(
        first_tier_provider=first, second_tier_provider=second,
        trace_source=TraceSource(excess=4.0),
    )
    request, geometry = inputs()
    effective, observation = wrapper.evaluate_with_observation(request, geometry)
    assert effective.provider_id == "first"
    assert observation.second_tier_called is False
    assert observation.cache_key is None
    assert second.calls == 0


def test_initial_feasible_never_escalates() -> None:
    first = Provider("first", True)
    second = Provider("second", True)
    wrapper = ShadowAdaptiveOnDemandProvider(
        first_tier_provider=first, second_tier_provider=second,
        trace_source=TraceSource(excess=0.2),
    )
    request, geometry = inputs()
    effective, observation = wrapper.evaluate_with_observation(request, geometry)
    assert effective.feasible is True
    assert observation.escalation_requested is False
    assert second.calls == 0


def test_repeated_deterministic_observation_is_deduplicated() -> None:
    wrapper = ShadowAdaptiveOnDemandProvider(
        first_tier_provider=Provider("first", False),
        second_tier_provider=Provider("second", False),
        trace_source=TraceSource(excess=2.0),
    )
    request, geometry = inputs()
    wrapper.evaluate(request, geometry)
    wrapper.evaluate(request, geometry)
    assert len(wrapper.observations) == 1
PY

cat >"$staged/docs/architecture/adaptive_on_demand_provider_shadow_mode.md" <<'MD'
# Adaptive On-demand Provider Shadow Mode

Stage 121R0N introduces a wrapper around independent first-tier and second-tier providers. It classifies a
current-state trace using the Stage 121R0M contract. An eligible rejected first-tier decision may invoke the second
tier, but the wrapper always returns the original first-tier decision. The second result is recorded only as an
in-memory shadow observation. Consequently MCTS actions, tree statistics, terminal requests, backup values, replay,
and model inputs remain unchanged.

Each escalated observation binds the native request, geometry, initial decision, initial trace, both query configs,
policy fingerprint, and adaptive provider identity. Tier C, incomplete traces, and initially feasible decisions do
not invoke the second tier. No persistent cache is written in this stage.
MD

cat >"$staged/scripts/diagnostics/audit_adaptive_provider_shadow_wrapper.py" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
from types import SimpleNamespace

from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider
from foldbindrl.mcts.adaptive_on_demand_query import DEFAULT_FIRST_TIER, InitialQueryTraceSummary


class Provider:
    def __init__(self, provider_id, feasible, marker):
        self.provider_id = provider_id
        self.feasible = feasible
        self.marker = marker
        self.calls = 0

    def evaluate(self, request, geometry):
        self.calls += 1
        return SimpleNamespace(
            request_fingerprint=request.request_fingerprint,
            provider_id=self.provider_id,
            feasible=self.feasible,
            decision_fingerprint=self.marker * 64,
        )


class TraceSource:
    def __init__(self, excess):
        self.excess = excess

    def summarize(self, *, request, geometry, initial_decision):
        return InitialQueryTraceSummary.create(
            request_fingerprint=request.request_fingerprint,
            geometry_fingerprint=geometry.geometry_fingerprint,
            provider_id=initial_decision.provider_id,
            provider_config_fingerprint=DEFAULT_FIRST_TIER.config_fingerprint,
            retained_candidate_count=8, hard_clash_candidate_count=0,
            coarse_pass_count=1, directional_pass_count=0,
            best_nonclashing_anchor_excess_angstrom=self.excess,
            all_top_candidates_clash=False,
        )


def scenario(excess, second_feasible):
    first = Provider("first-tier:audit", False, "e")
    second = Provider("second-tier:audit", second_feasible, "f" if second_feasible else "d")
    wrapper = ShadowAdaptiveOnDemandProvider(
        first_tier_provider=first, second_tier_provider=second,
        trace_source=TraceSource(excess),
    )
    request = SimpleNamespace(request_fingerprint="a" * 64)
    geometry = SimpleNamespace(geometry_fingerprint="b" * 64)
    effective, observation = wrapper.evaluate_with_observation(request, geometry)
    return effective, observation, first.calls, second.calls


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0m-result", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    raw = args.r0m_result.resolve().read_bytes()
    r0m = json.loads(raw)
    if r0m.get("status") != "PASS" or r0m.get("adaptive_query_runtime_wired") is not False:
        raise RuntimeError("R0M shadow boundary differs")
    rescued_effective, rescued_observation, first_calls, second_calls = scenario(0.5, True)
    control_effective, control_observation, control_first, control_second = scenario(4.0, True)
    if rescued_effective.feasible or not rescued_observation.rescued_feasible_in_shadow:
        raise RuntimeError("shadow rescue non-interference differs")
    if not rescued_observation.second_tier_called or (first_calls, second_calls) != (1, 1):
        raise RuntimeError("eligible second-tier routing differs")
    if control_observation.second_tier_called or (control_first, control_second) != (1, 0):
        raise RuntimeError("Tier-C no-escalation boundary differs")
    if control_effective.decision_fingerprint != control_observation.effective_decision_fingerprint:
        raise RuntimeError("control effective decision binding differs")
    result = {
        "contract": "stage121r0n-adaptive-provider-shadow-wrapper-audit-v1",
        "status": "PASS",
        "source_r0m_sha256": hashlib.sha256(raw).hexdigest(),
        "synthetic_scenario_count": 2,
        "eligible_second_tier_call_count": 1,
        "tier_c_second_tier_call_count": 0,
        "shadow_rescued_feasible_count": 1,
        "effective_decision_change_count": 0,
        "adaptive_provider_identity_ready": True,
        "adaptive_cache_identity_ready": True,
        "in_memory_observation_ledger_ready": True,
        "persistent_cache_written": False,
        "real_bbdep_shadow_canary_executed": False,
        "adaptive_query_runtime_wired": False,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "gpu_required": False,
        "next_stage": "121R0O_EXECUTE_REAL_BBDEP_ADAPTIVE_SHADOW_CANARY",
        "rescued_observation": rescued_observation.to_document(),
        "control_observation": control_observation.to_document(),
    }
    args.output.resolve().write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({"status": "PASS", "output": str(args.output.resolve())}, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
PY

mkdir -p \
  "$PROJECT/src/foldbindrl/mcts" \
  "$PROJECT/tests/unit/mcts" \
  "$PROJECT/docs/architecture" \
  "$PROJECT/scripts/diagnostics"

PATCH_RC=0
install -m 640 "$staged/src/foldbindrl/mcts/adaptive_on_demand_provider.py" "$MODULE" || PATCH_RC=$?
install -m 640 "$staged/tests/unit/mcts/test_adaptive_on_demand_provider.py" "$TEST" || PATCH_RC=$?
install -m 640 "$staged/docs/architecture/adaptive_on_demand_provider_shadow_mode.md" "$DOC" || PATCH_RC=$?
install -m 750 "$staged/scripts/diagnostics/audit_adaptive_provider_shadow_wrapper.py" "$DIAGNOSTIC" || PATCH_RC=$?

SYNTAX_RC=0
"$PYTHON" -m py_compile "$MODULE" "$TEST" "$DIAGNOSTIC" || SYNTAX_RC=$?

IMPORT_RC=0
PYTHONPATH="$PROJECT/src" "$PYTHON" -c \
  'from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider; print(ShadowAdaptiveOnDemandProvider.contract)' \
  >>"$LOG" 2>&1 || IMPORT_RC=$?

TEST_RC=1
if test "$PATCH_RC" -eq 0 && test "$SYNTAX_RC" -eq 0 && test "$IMPORT_RC" -eq 0; then
  PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q "$TEST" >>"$LOG" 2>&1
  TEST_RC=$?
fi

AUDIT_RUN_RC=1
if test "$TEST_RC" -eq 0; then
  PYTHONPATH="$PROJECT/src" "$PYTHON" "$DIAGNOSTIC" \
    --r0m-result "$R0M_RESULT" --output "$RESULT" \
    >"$report/audit.stdout" 2>"$STDERR"
  AUDIT_RUN_RC=$?
fi
cat "$report/audit.stdout" >>"$LOG" 2>/dev/null || true
cat "$STDERR" >>"$LOG" 2>/dev/null || true

AUDIT_RC=1
if test "$AUDIT_RUN_RC" -eq 0; then
  "$PYTHON" - "$RESULT" "$PREFLIGHT_RC" "$PATCH_RC" "$SYNTAX_RC" "$IMPORT_RC" "$TEST_RC" "$AUDIT_RUN_RC" \
    >"$SUMMARY" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
if value.get("status") != "PASS":
    raise RuntimeError("R0N audit is not PASS")
if value.get("effective_decision_change_count") != 0:
    raise RuntimeError("shadow wrapper changed effective decision")
if value.get("real_bbdep_shadow_canary_executed") is not False:
    raise RuntimeError("real canary boundary differs")
print("STAGE_121R0N_STATUS=PASS")
print("IMPLEMENTATION_SCOPE=SHADOW_WRAPPER_ONLY")
print("ADAPTIVE_PROVIDER_SHADOW_WRAPPER_READY=true")
print("FIRST_TIER_EFFECTIVE_DECISION_PRESERVED=true")
print("ELIGIBLE_SECOND_TIER_SHADOW_CALL_READY=true")
print("TIER_C_NO_ESCALATION_READY=true")
print("SHADOW_RESCUE_OBSERVATION_READY=true")
print("ADAPTIVE_PROVIDER_IDENTITY_READY=true")
print("ADAPTIVE_CACHE_IDENTITY_READY=true")
print("IN_MEMORY_OBSERVATION_LEDGER_READY=true")
print("PERSISTENT_CACHE_WRITTEN=false")
print("REAL_BBDEP_SHADOW_CANARY_EXECUTED=false")
print("EFFECTIVE_DECISION_BEHAVIOR_CHANGED=false")
print("ADAPTIVE_QUERY_RUNTIME_WIRED=false")
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_INPUT_WIRED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=" + value["next_stage"])
print("PREFLIGHT_RC=" + sys.argv[2])
print("PATCH_RC=" + sys.argv[3])
print("SYNTAX_RC=" + sys.argv[4])
print("IMPORT_RC=" + sys.argv[5])
print("TEST_RC=" + sys.argv[6])
print("AUDIT_RUN_RC=" + sys.argv[7])
print("RESULT=/tmp/a_x/121R0N_adaptive_provider_shadow_wrapper.json")
print("STDERR=/tmp/a_x/121R0N_adaptive_provider_shadow_wrapper.stderr")
print("LOG=/tmp/a_x/121R0N_implement_adaptive_provider_wrapper_in_shadow_mode.log")
PY
  AUDIT_RC=$?
fi

if test "$PATCH_RC" -ne 0 || test "$SYNTAX_RC" -ne 0 || test "$IMPORT_RC" -ne 0 \
    || test "$TEST_RC" -ne 0 || test "$AUDIT_RUN_RC" -ne 0 || test "$AUDIT_RC" -ne 0; then
  rollback
  {
    echo "STAGE_121R0N_STATUS=FAIL"
    echo "RC=12159"
    echo "PREFLIGHT_RC=$PREFLIGHT_RC"
    echo "PATCH_RC=$PATCH_RC"
    echo "SYNTAX_RC=$SYNTAX_RC"
    echo "IMPORT_RC=$IMPORT_RC"
    echo "TEST_RC=$TEST_RC"
    echo "AUDIT_RUN_RC=$AUDIT_RUN_RC"
    echo "AUDIT_RC=$AUDIT_RC"
    echo "ROLLBACK_APPLIED=true"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$report"
    echo "RESULT=$RESULT"
    echo "STDERR=$STDERR"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit 121
fi

cat "$SUMMARY"
exit 0
