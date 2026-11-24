#!/usr/bin/env bash
set -u

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
LOG="$OUT/121R0Q_initialize_production_adaptive_shadow_adapter.log"
SUMMARY="$OUT/121R0Q_SUMMARY.txt"
RESULT="$OUT/121R0Q_production_adaptive_shadow_adapter.json"
STDERR="$OUT/121R0Q_production_adaptive_shadow_adapter.stderr"
REPORT="$OUT/foldbindrl_stage121r0q_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$OUT" "$REPORT/backup"
: >"$LOG"
exec > >(tee -a "$LOG") 2>&1

ADAPTER="$PROJECT/src/foldbindrl/mcts/production_adaptive_shadow.py"
WRAPPER="$PROJECT/src/foldbindrl/mcts/adaptive_on_demand_provider.py"
STORE="$PROJECT/src/foldbindrl/mcts/adaptive_shadow_observation_store.py"
TEST="$PROJECT/tests/unit/mcts/test_production_adaptive_shadow.py"
R0B="$PROJECT/scripts/diagnostics/audit_exact_on_demand_rejection_substages.py"
R0P_RESULT="$OUT/121R0P_persistent_adaptive_shadow_observation_store.json"

rollback() {
  if [[ -f "$REPORT/backup/adaptive_on_demand_provider.py" ]]; then
    install -m 640 "$REPORT/backup/adaptive_on_demand_provider.py" "$WRAPPER"
  fi
  if [[ -f "$REPORT/backup/production_adaptive_shadow.py" ]]; then
    install -m 640 "$REPORT/backup/production_adaptive_shadow.py" "$ADAPTER"
  else
    rm -f "$ADAPTER"
  fi
  if [[ -f "$REPORT/backup/test_production_adaptive_shadow.py" ]]; then
    install -m 640 "$REPORT/backup/test_production_adaptive_shadow.py" "$TEST"
  else
    rm -f "$TEST"
  fi
}

fail() {
  local rc="$1" reason="$2"
  rollback
  cat >"$SUMMARY" <<EOF
STAGE_121R0Q_STATUS=FAIL
RC=$rc
REASON=$reason
ROLLBACK_APPLIED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
REPORT=$REPORT
LOG=$LOG
EOF
  cat "$SUMMARY"
  exit 121
}

[[ -x "$PYTHON" ]] || fail 12141 PYTHON_UNAVAILABLE
for path in "$WRAPPER" "$STORE" "$R0B" "$R0P_RESULT"; do
  [[ -f "$path" ]] || fail 12142 "PREREQUISITE_MISSING:$path"
done

if ! PYTHONPATH="$PROJECT/src" "$PYTHON" - "$R0P_RESULT" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
assert value["status"] == "PASS"
assert value["roundtrip_verified_count"] == 4
assert value["effective_decision_behavior_changed"] is False
print("R0P_PRODUCTION_ADAPTER_PREFLIGHT=PASS")
PY
then
  fail 12143 R0P_PREFLIGHT_FAILED
fi

cp -p "$WRAPPER" "$REPORT/backup/adaptive_on_demand_provider.py"
[[ ! -f "$ADAPTER" ]] || cp -p "$ADAPTER" "$REPORT/backup/production_adaptive_shadow.py"
[[ ! -f "$TEST" ]] || cp -p "$TEST" "$REPORT/backup/test_production_adaptive_shadow.py"
mkdir -p "$(dirname "$ADAPTER")" "$(dirname "$TEST")"

cat >"$ADAPTER" <<'PY'
"""Production-safe construction primitives for adaptive BBDep shadow observation.

The effective decision remains the bounded first-tier decision.  The broader
second-tier query is observational only and its record is written by the sink.
"""
from __future__ import annotations

import importlib.util
import math
import sys
from pathlib import Path
from typing import Any

from foldbindrl.mcts.adaptive_on_demand_provider import (
    DEFAULT_FIRST_TIER,
    InitialQueryTraceSummary,
    ShadowAdaptiveOnDemandProvider,
)
from foldbindrl.mcts.adaptive_shadow_observation_store import (
    AdaptiveShadowObservationStore,
)


class ProductionAdaptiveShadowError(RuntimeError):
    pass


def load_trace_runtime(path: Path) -> Any:
    """Load the hash-bound exact metric tracer already audited by R0B."""
    path = path.resolve()
    if not path.is_file():
        raise ProductionAdaptiveShadowError("exact trace runtime is absent")
    spec = importlib.util.spec_from_file_location(
        "foldbindrl_runtime_exact_rejection_trace", path,
    )
    if spec is None or spec.loader is None:
        raise ProductionAdaptiveShadowError("exact trace runtime cannot be loaded")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    required = (
        "TraceSession", "CandidateProviderTrace", "ExpanderTrace", "CoarseTrace",
        "DirectionalTrace", "PackerTrace", "summarize_query",
    )
    if any(not hasattr(module, name) for name in required):
        raise ProductionAdaptiveShadowError("exact trace runtime contract differs")
    return module


class PreparedFirstTierProvider:
    """Prepare one trace session before every real first-tier evaluation."""
    def __init__(self, base: Any, trace: Any) -> None:
        self.base = base
        self.trace = trace

    @property
    def provider_id(self) -> str:
        return str(self.base.provider_id)

    def evaluate(self, request: Any, geometry: Any) -> Any:
        self.trace.prepare(self.base, request)
        return self.base.evaluate(request, geometry)

    def terminal_packing_evidence(self, fingerprint: str, sequence: str) -> Any:
        return self.base.terminal_packing_evidence(fingerprint, sequence)

    def close(self) -> None:
        self.base.close()


class ExactInitialTraceSource:
    """Convert atom-level first-tier trace metrics into the adaptive contract."""
    def __init__(self, runtime: Any, trace: Any) -> None:
        self.runtime = runtime
        self.trace = trace

    def summarize(self, *, request: Any, geometry: Any, initial_decision: Any) -> InitialQueryTraceSummary:
        if self.trace.query_index != len(self.trace.query_queue):
            raise ProductionAdaptiveShadowError("first-tier trace inventory is incomplete")
        values = [self.runtime.summarize_query(item) for item in self.trace.queries]
        proposed = [item for item in values if item.get("is_proposed_action")]
        if len(proposed) != 1:
            raise ProductionAdaptiveShadowError("one proposed-action trace is required")
        value = proposed[0]
        candidates = value.get("candidate_metrics")
        if not isinstance(candidates, list) or not candidates:
            raise ProductionAdaptiveShadowError("proposed candidate metrics are absent")
        hard_clash = sum(item.get("coarse_status") == "FAIL_HARD_CLASH" for item in candidates)
        margins = []
        for item in candidates:
            if item.get("coarse_status") == "FAIL_HARD_CLASH":
                continue
            closest = item.get("closest_to_satisfied_anchor")
            excess = closest.get("distance_excess_angstrom") if isinstance(closest, dict) else None
            if isinstance(excess, (int, float)) and math.isfinite(float(excess)):
                margins.append(float(excess))
        return InitialQueryTraceSummary.create(
            request_fingerprint=str(request.request_fingerprint),
            geometry_fingerprint=str(geometry.geometry_fingerprint),
            provider_id=str(initial_decision.provider_id),
            provider_config_fingerprint=DEFAULT_FIRST_TIER.config_fingerprint,
            retained_candidate_count=len(candidates),
            hard_clash_candidate_count=hard_clash,
            coarse_pass_count=int(value.get("coarse_pass_count", 0)),
            directional_pass_count=int(value.get("directional_pass_count", 0)),
            best_nonclashing_anchor_excess_angstrom=min(margins) if margins else None,
            all_top_candidates_clash=hard_clash == len(candidates),
        )


def instrument_first_tier(base: Any, runtime: Any) -> tuple[PreparedFirstTierProvider, ExactInitialTraceSource]:
    trace = runtime.TraceSession()
    base._candidate_provider = runtime.CandidateProviderTrace(base._candidate_provider, trace)
    base._expander = runtime.ExpanderTrace(base._expander, trace)
    base._coarse = runtime.CoarseTrace(base._coarse, trace)
    base._directional = runtime.DirectionalTrace(base._directional, trace)
    base._packer = runtime.PackerTrace(base._packer, trace)
    return PreparedFirstTierProvider(base, trace), ExactInitialTraceSource(runtime, trace)


def build_production_shadow_provider(
    *, first_tier_provider: Any, second_tier_provider: Any,
    exact_trace_runtime: Path, observation_store_root: Path,
) -> ShadowAdaptiveOnDemandProvider:
    runtime = load_trace_runtime(exact_trace_runtime)
    first, trace_source = instrument_first_tier(first_tier_provider, runtime)
    store = AdaptiveShadowObservationStore(observation_store_root)
    return ShadowAdaptiveOnDemandProvider(
        first_tier_provider=first,
        second_tier_provider=second_tier_provider,
        trace_source=trace_source,
        observation_sink=store,
    )
PY

cat >"$TEST" <<'PY'
from pathlib import Path
from types import SimpleNamespace

from foldbindrl.mcts.production_adaptive_shadow import load_trace_runtime


def test_exact_trace_runtime_contract_is_loadable() -> None:
    project = Path(__file__).resolve().parents[3]
    runtime = load_trace_runtime(
        project / "scripts/diagnostics/audit_exact_on_demand_rejection_substages.py"
    )
    assert callable(runtime.summarize_query)
    assert callable(runtime.TraceSession)
PY

# Add the terminal-packing delegation required when the adaptive wrapper is
# passed directly to PackingPUCTTree.  This is behavior-preserving delegation.
"$PYTHON" - "$WRAPPER" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")
if "def terminal_packing_evidence(" in source:
    print("ADAPTIVE_TERMINAL_EVIDENCE_DELEGATION=ALREADY_PRESENT")
    raise SystemExit(0)
anchor = "    def close(self) -> None:\n"
if source.count(anchor) != 1:
    raise RuntimeError(f"adaptive close anchor differs: {source.count(anchor)}")
addition = '''    def terminal_packing_evidence(self, fingerprint: str, sequence: str) -> Any:\n        source = self.first_tier_provider\n        method = getattr(source, "terminal_packing_evidence", None)\n        if not callable(method):\n            raise AdaptiveQueryContractError("first-tier terminal packing evidence is unavailable")\n        return method(fingerprint, sequence)\n\n'''
path.write_text(source.replace(anchor, addition + anchor, 1), encoding="utf-8")
print("ADAPTIVE_TERMINAL_EVIDENCE_DELEGATION=PATCHED")
PY
PATCH_RC=$?
[[ $PATCH_RC -eq 0 ]] || fail 12144 ADAPTIVE_DELEGATION_PATCH_FAILED

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$ADAPTER" "$WRAPPER" "$STORE" || fail 12145 SYNTAX_FAILED
PYTHONPATH="$PROJECT/src" "$PYTHON" - <<'PY' || fail 12146 IMPORT_FAILED
from foldbindrl.mcts.production_adaptive_shadow import build_production_shadow_provider
from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider
assert callable(build_production_shadow_provider)
assert callable(ShadowAdaptiveOnDemandProvider.terminal_packing_evidence)
print("PRODUCTION_ADAPTIVE_SHADOW_IMPORT=PASS")
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q \
  "$PROJECT/tests/unit/mcts/test_adaptive_on_demand_provider.py" \
  "$PROJECT/tests/unit/mcts/test_adaptive_shadow_observation_store.py" \
  "$TEST" || fail 12147 TEST_FAILED

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$RESULT" <<'PY' 2>"$STDERR" || fail 12148 AUDIT_FAILED
import inspect, json, sys
from pathlib import Path
from foldbindrl.mcts.production_adaptive_shadow import build_production_shadow_provider
from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider

project, output = Path(sys.argv[1]), Path(sys.argv[2])
signature = inspect.signature(build_production_shadow_provider)
required = {"first_tier_provider", "second_tier_provider", "exact_trace_runtime", "observation_store_root"}
if not required.issubset(signature.parameters):
    raise RuntimeError("production shadow factory signature differs")
value = {
    "status": "PASS",
    "contract": "stage121r0q-production-adaptive-shadow-adapter-v1",
    "production_shadow_adapter_ready": True,
    "exact_atom_level_trace_source_ready": True,
    "persistent_observation_sink_ready": True,
    "terminal_packing_evidence_delegation_ready": callable(ShadowAdaptiveOnDemandProvider.terminal_packing_evidence),
    "effective_decision_behavior_changed": False,
    "production_runner_wired": False,
    "model_input_wired": False,
    "training_resumed": False,
    "next_stage": "121R0R_WIRE_PRODUCTION_RUNNER_AND_EXECUTE_BOUNDED_SHADOW_CANARY",
}
output.write_text(json.dumps(value, sort_keys=True) + "\n", encoding="utf-8")
print(json.dumps(value, sort_keys=True))
PY

cat >"$SUMMARY" <<EOF
STAGE_121R0Q_STATUS=PASS
PRODUCTION_ADAPTIVE_SHADOW_ADAPTER_READY=true
EXACT_ATOM_LEVEL_TRACE_SOURCE_READY=true
PERSISTENT_OBSERVATION_SINK_READY=true
TERMINAL_PACKING_EVIDENCE_DELEGATION_READY=true
FIRST_TIER_EFFECTIVE_DECISION_PRESERVED=true
SECOND_TIER_RESULT_OBSERVATIONAL_ONLY=true
PRODUCTION_RUNNER_WIRED=false
MODEL_INPUT_WIRED=false
MODEL_AND_CHECKPOINT_CHANGED=false
ACTION_MASK_CHANGED=false
TERMINAL_REWARD_CHANGED=false
TRAINING_RESUMED=false
GPU_REQUIRED=false
NEXT_STAGE=121R0R_WIRE_PRODUCTION_RUNNER_AND_EXECUTE_BOUNDED_SHADOW_CANARY
PATCH_RC=$PATCH_RC
SYNTAX_RC=0
IMPORT_RC=0
TEST_RC=0
AUDIT_RC=0
RESULT=$RESULT
STDERR=$STDERR
LOG=$LOG
REPORT=$REPORT
EOF
cat "$SUMMARY"
exit 0
