#!/usr/bin/env bash
set -uo pipefail

# Stage 121R0M -- contract foundation for adaptive two-tier on-demand packing.
# No runtime provider, production MCTS, model input, checkpoint, or training is changed.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
R0L_RESULT="${R0L_RESULT:-$OUT_ROOT/121R0L_stratified_calibration_and_adaptive_query_readiness.json}"
MODULE="$PROJECT/src/foldbindrl/mcts/adaptive_on_demand_query.py"
TEST="$PROJECT/tests/unit/mcts/test_adaptive_on_demand_query.py"
DOC="$PROJECT/docs/architecture/adaptive_two_tier_on_demand_query_contract.md"
DIAGNOSTIC="$PROJECT/scripts/diagnostics/audit_adaptive_two_tier_query_contract.py"
RESULT="$OUT_ROOT/121R0M_adaptive_two_tier_query_contract.json"
STDERR="$OUT_ROOT/121R0M_adaptive_two_tier_query_contract.stderr"
SUMMARY="$OUT_ROOT/121R0M_SUMMARY.txt"
LOG="$OUT_ROOT/121R0M_design_adaptive_two_tier_on_demand_query_contract.log"

mkdir -p "$OUT_ROOT"
report="$OUT_ROOT/foldbindrl_stage121r0m_$(date -u +%Y%m%dT%H%M%SZ)_$$"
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
    echo "STAGE_121R0M_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "IMPLEMENTATION_SCOPE=CONTRACT_FOUNDATION_ONLY"
    echo "ADAPTIVE_QUERY_RUNTIME_WIRED=false"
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
test -f "$R0L_RESULT" || fail 121 "R0L_RESULT_MISSING"

"$PYTHON" - "$R0L_RESULT" <<'PY' >>"$LOG" 2>&1
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
if value.get("status") != "PASS":
    raise RuntimeError("R0L result is not PASS")
if value.get("adaptive_two_tier_query_contract_ready") is not True:
    raise RuntimeError("R0L did not authorize adaptive contract design")
if value.get("adaptive_runtime_implementation_ready") is not False:
    raise RuntimeError("R0L runtime readiness boundary differs")
if value.get("model_feature_wiring_ready") is not False:
    raise RuntimeError("R0L model wiring boundary differs")
print("R0L_CONTRACT_DESIGN_PREFLIGHT=PASS")
PY
PREFLIGHT_RC=$?
test "$PREFLIGHT_RC" -eq 0 || fail 121 "R0L_CONTRACT_DESIGN_PREFLIGHT_FAILED"

for pair in \
  "$MODULE:adaptive_on_demand_query.py" \
  "$TEST:test_adaptive_on_demand_query.py" \
  "$DOC:adaptive_two_tier_on_demand_query_contract.md" \
  "$DIAGNOSTIC:audit_adaptive_two_tier_query_contract.py"; do
  destination="${pair%%:*}"
  name="${pair#*:}"
  if test -f "$destination"; then
    cp -p "$destination" "$backup/$name"
  fi
done

rollback() {
  local destination name
  for pair in \
    "$MODULE:adaptive_on_demand_query.py" \
    "$TEST:test_adaptive_on_demand_query.py" \
    "$DOC:adaptive_two_tier_on_demand_query_contract.md" \
    "$DIAGNOSTIC:audit_adaptive_two_tier_query_contract.py"; do
    destination="${pair%%:*}"
    name="${pair#*:}"
    if test -f "$backup/$name"; then
      install -m 750 "$backup/$name" "$destination"
    else
      rm -f "$destination"
    fi
  done
}

cat >"$staged/src/foldbindrl/mcts/adaptive_on_demand_query.py" <<'PY'
"""Contracts for selective escalation of on-demand rotamer queries."""
from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from enum import Enum
from typing import Any, Iterable


CONTRACT = "adaptive-two-tier-on-demand-query-v1"
TRACE_CONTRACT = "initial-on-demand-query-trace-summary-v1"
CACHE_IDENTITY_CONTRACT = "adaptive-query-decision-cache-identity-v1"
PROVIDER_IDENTITY_CONTRACT = "adaptive-on-demand-provider-identity-v1"
TERMINAL_INFORMATION_FIELDS = frozenset({
    "terminal_reward", "boltz_confidence", "esmfold_plddt", "af3_result",
    "mcts_backup_value", "future_terminal_status",
})


class AdaptiveQueryContractError(ValueError):
    pass


class EscalationClass(str, Enum):
    TIER_A_SIMULTANEOUS = "TIER_A_SIMULTANEOUS"
    TIER_A_NEAR_ANCHOR = "TIER_A_NEAR_ANCHOR"
    TIER_A_ALL_TOP_CANDIDATES_CLASH = "TIER_A_ALL_TOP_CANDIDATES_CLASH"
    TIER_B_MODERATE_ANCHOR = "TIER_B_MODERATE_ANCHOR"
    TIER_C_FAR_ANCHOR_CONTROL = "TIER_C_FAR_ANCHOR_CONTROL"
    NOT_ELIGIBLE_INCOMPLETE_TRACE = "NOT_ELIGIBLE_INCOMPLETE_TRACE"


def _canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
    ).encode("utf-8")


def _fingerprint(value: object) -> str:
    return hashlib.sha256(_canonical(value)).hexdigest()


def _sha(value: str, name: str) -> str:
    converted = str(value)
    if len(converted) != 64 or any(item not in "0123456789abcdef" for item in converted):
        raise AdaptiveQueryContractError(f"{name} must be lowercase SHA256")
    return converted


@dataclass(frozen=True, slots=True)
class QueryTierConfig:
    maximum_candidates_per_amino_acid: int
    cumulative_probability: float
    maximum_active_positions: int

    def __post_init__(self) -> None:
        if isinstance(self.maximum_candidates_per_amino_acid, bool) \
                or self.maximum_candidates_per_amino_acid < 1:
            raise AdaptiveQueryContractError("candidate limit must be positive")
        if not math.isfinite(self.cumulative_probability) \
                or not 0.0 < self.cumulative_probability <= 1.0:
            raise AdaptiveQueryContractError("cumulative probability is invalid")
        if isinstance(self.maximum_active_positions, bool) \
                or self.maximum_active_positions < 1:
            raise AdaptiveQueryContractError("active-position limit must be positive")

    @property
    def config_fingerprint(self) -> str:
        return _fingerprint(asdict(self))


DEFAULT_FIRST_TIER = QueryTierConfig(8, 0.95, 16)
DEFAULT_SECOND_TIER = QueryTierConfig(32, 0.995, 16)


@dataclass(frozen=True, slots=True)
class InitialQueryTraceSummary:
    contract: str
    request_fingerprint: str
    geometry_fingerprint: str
    provider_id: str
    provider_config_fingerprint: str
    retained_candidate_count: int
    hard_clash_candidate_count: int
    coarse_pass_count: int
    directional_pass_count: int
    best_nonclashing_anchor_excess_angstrom: float | None
    all_top_candidates_clash: bool
    trace_fingerprint: str

    @classmethod
    def create(
        cls, *, request_fingerprint: str, geometry_fingerprint: str,
        provider_id: str, provider_config_fingerprint: str,
        retained_candidate_count: int, hard_clash_candidate_count: int,
        coarse_pass_count: int, directional_pass_count: int,
        best_nonclashing_anchor_excess_angstrom: float | None,
        all_top_candidates_clash: bool,
    ) -> "InitialQueryTraceSummary":
        retained = int(retained_candidate_count)
        clash = int(hard_clash_candidate_count)
        coarse = int(coarse_pass_count)
        directional = int(directional_pass_count)
        if retained < 0 or not 0 <= clash <= retained \
                or not 0 <= coarse <= retained or not 0 <= directional <= coarse:
            raise AdaptiveQueryContractError("initial trace counts are inconsistent")
        all_clash = bool(all_top_candidates_clash)
        if all_clash != (retained > 0 and clash == retained):
            raise AdaptiveQueryContractError("all-clash flag differs from candidate counts")
        excess = best_nonclashing_anchor_excess_angstrom
        if excess is not None:
            excess = float(excess)
            if not math.isfinite(excess):
                raise AdaptiveQueryContractError("anchor excess must be finite")
        if all_clash and excess is not None:
            raise AdaptiveQueryContractError("all-clash trace cannot have nonclashing excess")
        body = {
            "contract": TRACE_CONTRACT,
            "request_fingerprint": _sha(request_fingerprint, "request_fingerprint"),
            "geometry_fingerprint": _sha(geometry_fingerprint, "geometry_fingerprint"),
            "provider_id": str(provider_id),
            "provider_config_fingerprint": _sha(
                provider_config_fingerprint, "provider_config_fingerprint"
            ),
            "retained_candidate_count": retained,
            "hard_clash_candidate_count": clash,
            "coarse_pass_count": coarse,
            "directional_pass_count": directional,
            "best_nonclashing_anchor_excess_angstrom": excess,
            "all_top_candidates_clash": all_clash,
        }
        if not body["provider_id"]:
            raise AdaptiveQueryContractError("provider identity is empty")
        return cls(**body, trace_fingerprint=_fingerprint(body))

    def to_document(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True, slots=True)
class AdaptiveEscalationPolicy:
    near_anchor_maximum_excess_angstrom: float = 1.0
    moderate_anchor_maximum_excess_angstrom: float = 3.0
    escalate_classes: tuple[EscalationClass, ...] = (
        EscalationClass.TIER_A_SIMULTANEOUS,
        EscalationClass.TIER_A_NEAR_ANCHOR,
        EscalationClass.TIER_A_ALL_TOP_CANDIDATES_CLASH,
        EscalationClass.TIER_B_MODERATE_ANCHOR,
    )

    def __post_init__(self) -> None:
        near = float(self.near_anchor_maximum_excess_angstrom)
        moderate = float(self.moderate_anchor_maximum_excess_angstrom)
        if not math.isfinite(near) or not math.isfinite(moderate) \
                or near < 0.0 or moderate <= near:
            raise AdaptiveQueryContractError("anchor escalation boundaries are invalid")
        if len(set(self.escalate_classes)) != len(self.escalate_classes):
            raise AdaptiveQueryContractError("escalation classes contain duplicates")
        forbidden = {
            EscalationClass.TIER_C_FAR_ANCHOR_CONTROL,
            EscalationClass.NOT_ELIGIBLE_INCOMPLETE_TRACE,
        }
        if any(item in forbidden for item in self.escalate_classes):
            raise AdaptiveQueryContractError("control/incomplete class cannot escalate")

    @property
    def policy_fingerprint(self) -> str:
        return _fingerprint({
            "contract": CONTRACT,
            "near_anchor_maximum_excess_angstrom": self.near_anchor_maximum_excess_angstrom,
            "moderate_anchor_maximum_excess_angstrom": self.moderate_anchor_maximum_excess_angstrom,
            "escalate_classes": [item.value for item in self.escalate_classes],
        })

    def classify(self, trace: InitialQueryTraceSummary) -> EscalationClass:
        if trace.directional_pass_count > 0:
            return EscalationClass.TIER_A_SIMULTANEOUS
        if trace.all_top_candidates_clash:
            return EscalationClass.TIER_A_ALL_TOP_CANDIDATES_CLASH
        excess = trace.best_nonclashing_anchor_excess_angstrom
        if excess is None:
            return EscalationClass.NOT_ELIGIBLE_INCOMPLETE_TRACE
        if excess <= self.near_anchor_maximum_excess_angstrom:
            return EscalationClass.TIER_A_NEAR_ANCHOR
        if excess <= self.moderate_anchor_maximum_excess_angstrom:
            return EscalationClass.TIER_B_MODERATE_ANCHOR
        return EscalationClass.TIER_C_FAR_ANCHOR_CONTROL

    def should_escalate(self, trace: InitialQueryTraceSummary) -> bool:
        return self.classify(trace) in self.escalate_classes


DEFAULT_ESCALATION_POLICY = AdaptiveEscalationPolicy()


@dataclass(frozen=True, slots=True)
class AdaptiveProviderIdentity:
    contract: str
    first_tier_provider_id: str
    second_tier_provider_id: str
    escalation_policy_fingerprint: str
    provider_id: str

    @classmethod
    def create(
        cls, *, first_tier_provider_id: str, second_tier_provider_id: str,
        escalation_policy: AdaptiveEscalationPolicy,
    ) -> "AdaptiveProviderIdentity":
        body = {
            "contract": PROVIDER_IDENTITY_CONTRACT,
            "first_tier_provider_id": str(first_tier_provider_id),
            "second_tier_provider_id": str(second_tier_provider_id),
            "escalation_policy_fingerprint": escalation_policy.policy_fingerprint,
        }
        if not body["first_tier_provider_id"] or not body["second_tier_provider_id"]:
            raise AdaptiveQueryContractError("tier provider identity is empty")
        return cls(**body, provider_id=f"adaptive-on-demand-v1:{_fingerprint(body)}")


@dataclass(frozen=True, slots=True)
class AdaptiveDecisionCacheIdentity:
    contract: str
    request_fingerprint: str
    geometry_fingerprint: str
    initial_decision_fingerprint: str
    initial_trace_fingerprint: str
    first_tier_config_fingerprint: str
    second_tier_config_fingerprint: str
    escalation_policy_fingerprint: str
    adaptive_provider_id: str
    cache_key: str

    @classmethod
    def create(
        cls, *, request_fingerprint: str, geometry_fingerprint: str,
        initial_decision_fingerprint: str, initial_trace_fingerprint: str,
        first_tier_config: QueryTierConfig, second_tier_config: QueryTierConfig,
        escalation_policy: AdaptiveEscalationPolicy,
        adaptive_provider: AdaptiveProviderIdentity,
    ) -> "AdaptiveDecisionCacheIdentity":
        if second_tier_config.maximum_candidates_per_amino_acid \
                <= first_tier_config.maximum_candidates_per_amino_acid:
            raise AdaptiveQueryContractError("second tier must expand candidate inventory")
        body = {
            "contract": CACHE_IDENTITY_CONTRACT,
            "request_fingerprint": _sha(request_fingerprint, "request_fingerprint"),
            "geometry_fingerprint": _sha(geometry_fingerprint, "geometry_fingerprint"),
            "initial_decision_fingerprint": _sha(
                initial_decision_fingerprint, "initial_decision_fingerprint"
            ),
            "initial_trace_fingerprint": _sha(
                initial_trace_fingerprint, "initial_trace_fingerprint"
            ),
            "first_tier_config_fingerprint": first_tier_config.config_fingerprint,
            "second_tier_config_fingerprint": second_tier_config.config_fingerprint,
            "escalation_policy_fingerprint": escalation_policy.policy_fingerprint,
            "adaptive_provider_id": adaptive_provider.provider_id,
        }
        return cls(**body, cache_key=_fingerprint(body))


def assert_no_terminal_information(fields: Iterable[str]) -> None:
    overlap = TERMINAL_INFORMATION_FIELDS.intersection(str(item) for item in fields)
    if overlap:
        raise AdaptiveQueryContractError(
            "adaptive query input contains forbidden terminal information: "
            + ",".join(sorted(overlap))
        )
PY

cat >"$staged/tests/unit/mcts/test_adaptive_on_demand_query.py" <<'PY'
import pytest

from foldbindrl.mcts.adaptive_on_demand_query import (
    AdaptiveDecisionCacheIdentity,
    AdaptiveEscalationPolicy,
    AdaptiveProviderIdentity,
    AdaptiveQueryContractError,
    DEFAULT_FIRST_TIER,
    DEFAULT_SECOND_TIER,
    EscalationClass,
    InitialQueryTraceSummary,
    assert_no_terminal_information,
)


SHA = "a" * 64


def trace(*, excess=0.5, directional=0, clash=0, retained=8):
    return InitialQueryTraceSummary.create(
        request_fingerprint=SHA, geometry_fingerprint="b" * 64,
        provider_id="first:provider", provider_config_fingerprint="c" * 64,
        retained_candidate_count=retained, hard_clash_candidate_count=clash,
        coarse_pass_count=max(directional, 1 if excess is not None else 0),
        directional_pass_count=directional,
        best_nonclashing_anchor_excess_angstrom=excess,
        all_top_candidates_clash=retained > 0 and clash == retained,
    )


def test_policy_escalates_a_and_b_but_not_c() -> None:
    policy = AdaptiveEscalationPolicy()
    assert policy.classify(trace(excess=0.8)) is EscalationClass.TIER_A_NEAR_ANCHOR
    assert policy.classify(trace(excess=2.5)) is EscalationClass.TIER_B_MODERATE_ANCHOR
    assert policy.classify(trace(excess=4.0)) is EscalationClass.TIER_C_FAR_ANCHOR_CONTROL
    assert policy.should_escalate(trace(excess=0.8)) is True
    assert policy.should_escalate(trace(excess=2.5)) is True
    assert policy.should_escalate(trace(excess=4.0)) is False


def test_directional_and_all_clash_are_tier_a() -> None:
    policy = AdaptiveEscalationPolicy()
    assert policy.classify(trace(excess=-0.2, directional=1)) \
        is EscalationClass.TIER_A_SIMULTANEOUS
    all_clash = trace(excess=None, clash=8, retained=8)
    assert policy.classify(all_clash) \
        is EscalationClass.TIER_A_ALL_TOP_CANDIDATES_CLASH
    assert policy.should_escalate(all_clash) is True


def test_cache_identity_binds_initial_trace_and_both_tiers() -> None:
    policy = AdaptiveEscalationPolicy()
    provider = AdaptiveProviderIdentity.create(
        first_tier_provider_id="first:provider",
        second_tier_provider_id="second:provider",
        escalation_policy=policy,
    )
    first = trace(excess=0.5)
    identity = AdaptiveDecisionCacheIdentity.create(
        request_fingerprint=SHA, geometry_fingerprint="b" * 64,
        initial_decision_fingerprint="d" * 64,
        initial_trace_fingerprint=first.trace_fingerprint,
        first_tier_config=DEFAULT_FIRST_TIER,
        second_tier_config=DEFAULT_SECOND_TIER,
        escalation_policy=policy, adaptive_provider=provider,
    )
    changed = trace(excess=2.0)
    other = AdaptiveDecisionCacheIdentity.create(
        request_fingerprint=SHA, geometry_fingerprint="b" * 64,
        initial_decision_fingerprint="d" * 64,
        initial_trace_fingerprint=changed.trace_fingerprint,
        first_tier_config=DEFAULT_FIRST_TIER,
        second_tier_config=DEFAULT_SECOND_TIER,
        escalation_policy=policy, adaptive_provider=provider,
    )
    assert identity.cache_key != other.cache_key


def test_terminal_information_is_rejected() -> None:
    assert_no_terminal_information(("context_id", "coarse_pass_count"))
    with pytest.raises(AdaptiveQueryContractError):
        assert_no_terminal_information(("context_id", "terminal_reward"))
PY

cat >"$staged/docs/architecture/adaptive_two_tier_on_demand_query_contract.md" <<'MD'
# Adaptive Two-tier On-demand Query Contract

Stage 121R0M defines a deterministic two-tier query boundary. The first tier retains the historical 8-candidate,
0.95-probability query. A trace summary derived only from current-state atom-level geometry assigns Tier A, B, C, or
incomplete status. Tier A and B may escalate to 32 candidates and 0.995 probability; Tier C and incomplete traces do
not escalate. This routing decision cannot consume terminal predictions, rewards, future backups, or AF3 evidence.

The adaptive provider identity binds both concrete provider identities and the escalation-policy fingerprint. Its
decision-cache identity additionally binds the native request, static geometry, first-tier decision, trace summary,
and both query configurations. A bounded rejection remains soft evidence and cannot become a hard action mask.

This stage installs contracts only. It does not wrap the production provider or change MCTS/model behavior.
MD

cat >"$staged/scripts/diagnostics/audit_adaptive_two_tier_query_contract.py" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

from foldbindrl.mcts.adaptive_on_demand_query import (
    AdaptiveDecisionCacheIdentity,
    AdaptiveProviderIdentity,
    DEFAULT_ESCALATION_POLICY,
    DEFAULT_FIRST_TIER,
    DEFAULT_SECOND_TIER,
    EscalationClass,
    InitialQueryTraceSummary,
    TERMINAL_INFORMATION_FIELDS,
    assert_no_terminal_information,
)


def trace(*, excess, directional=0, clash=0):
    retained = 8
    return InitialQueryTraceSummary.create(
        request_fingerprint="a" * 64, geometry_fingerprint="b" * 64,
        provider_id="first-tier:test", provider_config_fingerprint="c" * 64,
        retained_candidate_count=retained, hard_clash_candidate_count=clash,
        coarse_pass_count=max(directional, 0 if excess is None else 1),
        directional_pass_count=directional,
        best_nonclashing_anchor_excess_angstrom=excess,
        all_top_candidates_clash=clash == retained,
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0l-result", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    raw = args.r0l_result.resolve().read_bytes()
    r0l = json.loads(raw)
    if r0l.get("status") != "PASS" \
            or r0l.get("adaptive_two_tier_query_contract_ready") is not True:
        raise RuntimeError("R0L contract authorization differs")
    policy = DEFAULT_ESCALATION_POLICY
    examples = {
        "tier_a_near": trace(excess=0.5),
        "tier_a_directional": trace(excess=-0.1, directional=1),
        "tier_a_all_clash": trace(excess=None, clash=8),
        "tier_b": trace(excess=2.0),
        "tier_c": trace(excess=4.0),
        "incomplete": trace(excess=None, clash=0),
    }
    classifications = {name: policy.classify(value).value for name, value in examples.items()}
    escalation = {name: policy.should_escalate(value) for name, value in examples.items()}
    expected = {
        "tier_a_near": EscalationClass.TIER_A_NEAR_ANCHOR.value,
        "tier_a_directional": EscalationClass.TIER_A_SIMULTANEOUS.value,
        "tier_a_all_clash": EscalationClass.TIER_A_ALL_TOP_CANDIDATES_CLASH.value,
        "tier_b": EscalationClass.TIER_B_MODERATE_ANCHOR.value,
        "tier_c": EscalationClass.TIER_C_FAR_ANCHOR_CONTROL.value,
        "incomplete": EscalationClass.NOT_ELIGIBLE_INCOMPLETE_TRACE.value,
    }
    if classifications != expected:
        raise RuntimeError("adaptive classification boundary differs")
    if not all(escalation[name] for name in ("tier_a_near", "tier_a_directional", "tier_a_all_clash", "tier_b")):
        raise RuntimeError("eligible escalation boundary differs")
    if escalation["tier_c"] or escalation["incomplete"]:
        raise RuntimeError("control/incomplete trace escalated")
    provider = AdaptiveProviderIdentity.create(
        first_tier_provider_id="first-tier:test",
        second_tier_provider_id="second-tier:test",
        escalation_policy=policy,
    )
    identity = AdaptiveDecisionCacheIdentity.create(
        request_fingerprint="a" * 64, geometry_fingerprint="b" * 64,
        initial_decision_fingerprint="d" * 64,
        initial_trace_fingerprint=examples["tier_a_near"].trace_fingerprint,
        first_tier_config=DEFAULT_FIRST_TIER,
        second_tier_config=DEFAULT_SECOND_TIER,
        escalation_policy=policy, adaptive_provider=provider,
    )
    assert_no_terminal_information(examples["tier_a_near"].to_document().keys())
    result = {
        "contract": "stage121r0m-adaptive-two-tier-query-contract-audit-v1",
        "status": "PASS",
        "source_r0l_sha256": hashlib.sha256(raw).hexdigest(),
        "first_tier_config": {
            "maximum_candidates_per_amino_acid": DEFAULT_FIRST_TIER.maximum_candidates_per_amino_acid,
            "cumulative_probability": DEFAULT_FIRST_TIER.cumulative_probability,
            "maximum_active_positions": DEFAULT_FIRST_TIER.maximum_active_positions,
        },
        "second_tier_config": {
            "maximum_candidates_per_amino_acid": DEFAULT_SECOND_TIER.maximum_candidates_per_amino_acid,
            "cumulative_probability": DEFAULT_SECOND_TIER.cumulative_probability,
            "maximum_active_positions": DEFAULT_SECOND_TIER.maximum_active_positions,
        },
        "classifications": classifications,
        "escalation": escalation,
        "adaptive_provider_id": provider.provider_id,
        "decision_cache_key": identity.cache_key,
        "terminal_information_forbidden_fields": sorted(TERMINAL_INFORMATION_FIELDS),
        "bounded_negative_is_soft_evidence": True,
        "hard_mask_behavior_changed": False,
        "adaptive_query_runtime_wired": False,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "gpu_required": False,
        "next_stage": "121R0N_IMPLEMENT_ADAPTIVE_PROVIDER_WRAPPER_IN_SHADOW_MODE",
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
install -m 640 "$staged/src/foldbindrl/mcts/adaptive_on_demand_query.py" "$MODULE" || PATCH_RC=$?
install -m 640 "$staged/tests/unit/mcts/test_adaptive_on_demand_query.py" "$TEST" || PATCH_RC=$?
install -m 640 "$staged/docs/architecture/adaptive_two_tier_on_demand_query_contract.md" "$DOC" || PATCH_RC=$?
install -m 750 "$staged/scripts/diagnostics/audit_adaptive_two_tier_query_contract.py" "$DIAGNOSTIC" || PATCH_RC=$?

SYNTAX_RC=0
"$PYTHON" -m py_compile "$MODULE" "$TEST" "$DIAGNOSTIC" || SYNTAX_RC=$?

IMPORT_RC=0
PYTHONPATH="$PROJECT/src" "$PYTHON" -c \
  'from foldbindrl.mcts.adaptive_on_demand_query import DEFAULT_ESCALATION_POLICY; print(DEFAULT_ESCALATION_POLICY.policy_fingerprint)' \
  >>"$LOG" 2>&1 || IMPORT_RC=$?

TEST_RC=1
if test "$PATCH_RC" -eq 0 && test "$SYNTAX_RC" -eq 0 && test "$IMPORT_RC" -eq 0; then
  PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q "$TEST" >>"$LOG" 2>&1
  TEST_RC=$?
fi

AUDIT_RUN_RC=1
if test "$TEST_RC" -eq 0; then
  PYTHONPATH="$PROJECT/src" "$PYTHON" "$DIAGNOSTIC" \
    --r0l-result "$R0L_RESULT" --output "$RESULT" \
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
    raise RuntimeError("R0M audit is not PASS")
if value.get("adaptive_query_runtime_wired") is not False:
    raise RuntimeError("adaptive runtime was prematurely wired")
print("STAGE_121R0M_STATUS=PASS")
print("IMPLEMENTATION_SCOPE=CONTRACT_FOUNDATION_ONLY")
print("ADAPTIVE_TWO_TIER_QUERY_CONTRACT_READY=true")
print("INITIAL_QUERY_TRACE_SUMMARY_CONTRACT_READY=true")
print("TIER_A_AND_TIER_B_ESCALATION_READY=true")
print("TIER_C_AND_INCOMPLETE_NO_ESCALATION_READY=true")
print("ADAPTIVE_PROVIDER_IDENTITY_CONTRACT_READY=true")
print("ADAPTIVE_DECISION_CACHE_IDENTITY_CONTRACT_READY=true")
print("TERMINAL_INFORMATION_LEAKAGE_FORBIDDEN=true")
print("BOUNDED_NEGATIVE_IS_SOFT_EVIDENCE=true")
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
print("RESULT=/tmp/a_x/121R0M_adaptive_two_tier_query_contract.json")
print("STDERR=/tmp/a_x/121R0M_adaptive_two_tier_query_contract.stderr")
print("LOG=/tmp/a_x/121R0M_design_adaptive_two_tier_on_demand_query_contract.log")
PY
  AUDIT_RC=$?
fi

if test "$PATCH_RC" -ne 0 || test "$SYNTAX_RC" -ne 0 || test "$IMPORT_RC" -ne 0 \
    || test "$TEST_RC" -ne 0 || test "$AUDIT_RUN_RC" -ne 0 || test "$AUDIT_RC" -ne 0; then
  rollback
  {
    echo "STAGE_121R0M_STATUS=FAIL"
    echo "RC=12149"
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
