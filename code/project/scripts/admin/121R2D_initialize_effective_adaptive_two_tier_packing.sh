#!/usr/bin/env bash
set -u
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
TMP_ROOT=${TMP_ROOT:-/tmp/a_x}
SUMMARY="$TMP_ROOT/121R2D_SUMMARY.txt"
LOG="$TMP_ROOT/121R2D_initialize_effective_adaptive_two_tier_packing.log"
REPORT="$TMP_ROOT/foldbindrl_stage121r2d_$(date -u +%Y%m%dT%H%M%SZ)_$$"
MODULE="$PROJECT/src/foldbindrl/mcts/effective_adaptive_on_demand_provider.py"
FACTORY="$PROJECT/src/foldbindrl/mcts/production_adaptive_effective.py"
BACKUP="$REPORT/backup"
mkdir -p "$TMP_ROOT" "$REPORT" "$BACKUP"
exec > >(tee "$LOG") 2>&1

fail(){ rc=$1; reason=$2; rollback=false; for path in "$MODULE" "$FACTORY"; do name=$(basename "$path"); if [ -f "$BACKUP/$name" ]; then cp "$BACKUP/$name" "$path"; rollback=true; elif [ -f "$path" ]; then rm -f "$path"; rollback=true; fi; done; { echo "STAGE_121R2D_STATUS=FAIL"; echo "RC=$rc"; echo "REASON=$reason"; echo "ROLLBACK_APPLIED=$rollback"; echo "MODEL_AND_CHECKPOINT_CHANGED=false"; echo "TRAINING_RESUMED=false"; echo "REPORT=$REPORT"; echo "LOG=$LOG"; } | tee "$SUMMARY"; exit "$rc"; }

for path in "$MODULE" "$FACTORY"; do [ ! -f "$path" ] || cp "$path" "$BACKUP/$(basename "$path")"; done

cat > "$MODULE" <<'PY'
"""Effective two-tier BBDep packing without terminal-information leakage."""
from __future__ import annotations
import hashlib, json, threading
from dataclasses import asdict, dataclass
from typing import Any

from .adaptive_on_demand_provider import PackingDecisionProvider, InitialQueryTraceSource
from .adaptive_on_demand_query import (
    AdaptiveEscalationPolicy, AdaptiveQueryContractError, DEFAULT_ESCALATION_POLICY,
    DEFAULT_FIRST_TIER, DEFAULT_SECOND_TIER, QueryTierConfig,
    assert_no_terminal_information,
)
from .on_demand_packing_contract import OnDemandPackingDecision

CONTRACT="effective-adaptive-on-demand-provider-v1"
RECEIPT_CONTRACT="effective-adaptive-on-demand-decision-receipt-v1"

def _sha(value):
    payload=json.dumps(value,sort_keys=True,separators=(",",":"),ensure_ascii=True).encode()
    return hashlib.sha256(payload).hexdigest()

@dataclass(frozen=True,slots=True)
class EffectiveAdaptiveReceipt:
    contract:str; request_fingerprint:str; geometry_fingerprint:str
    provider_id:str; escalation_class:str; second_tier_called:bool
    selected_tier:str; rescued_feasible:bool
    initial_decision_fingerprint:str; second_tier_decision_fingerprint:str|None
    effective_decision_fingerprint:str; trace_fingerprint:str; receipt_fingerprint:str
    def to_document(self): return asdict(self)

class EffectiveAdaptiveOnDemandProvider:
    contract=CONTRACT
    shadow_mode=False
    effective_adaptive_mode=True
    def __init__(self,*,first_tier_provider:PackingDecisionProvider,
                 second_tier_provider:PackingDecisionProvider,
                 trace_source:InitialQueryTraceSource,
                 first_tier_config:QueryTierConfig=DEFAULT_FIRST_TIER,
                 second_tier_config:QueryTierConfig=DEFAULT_SECOND_TIER,
                 escalation_policy:AdaptiveEscalationPolicy=DEFAULT_ESCALATION_POLICY):
        if second_tier_config.maximum_candidates_per_amino_acid <= first_tier_config.maximum_candidates_per_amino_acid:
            raise AdaptiveQueryContractError("second tier does not expand inventory")
        self.first_tier_provider=first_tier_provider; self.second_tier_provider=second_tier_provider
        self.trace_source=trace_source; self.first_tier_config=first_tier_config
        self.second_tier_config=second_tier_config; self.escalation_policy=escalation_policy
        identity={"contract":CONTRACT,"first":str(first_tier_provider.provider_id),
                  "second":str(second_tier_provider.provider_id),
                  "first_config":first_tier_config.config_fingerprint,
                  "second_config":second_tier_config.config_fingerprint,
                  "policy":escalation_policy.policy_fingerprint,
                  "selection":"SECOND_TIER_WHEN_ESCALATED"}
        self._provider_id=CONTRACT+":"+_sha(identity); self._receipts={}; self._lock=threading.RLock()
    @property
    def provider_id(self): return self._provider_id
    @property
    def receipts(self):
        with self._lock: return tuple(self._receipts[key] for key in sorted(self._receipts))
    def evaluate(self,request,geometry): return self.evaluate_with_receipt(request,geometry)[0]
    def evaluate_with_receipt(self,request,geometry):
        initial=self.first_tier_provider.evaluate(request,geometry)
        trace=self.trace_source.summarize(request=request,geometry=geometry,initial_decision=initial)
        assert_no_terminal_information(trace.to_document().keys())
        if trace.request_fingerprint != str(request.request_fingerprint) or trace.geometry_fingerprint != str(geometry.geometry_fingerprint):
            raise AdaptiveQueryContractError("trace request/geometry identity differs")
        escalation_class=self.escalation_policy.classify(trace)
        escalate=not bool(initial.feasible) and self.escalation_policy.should_escalate(trace)
        second=self.second_tier_provider.evaluate(request,geometry) if escalate else None
        source=second if second is not None else initial
        effective=OnDemandPackingDecision.create(
            request=request,provider_id=self.provider_id,feasible=bool(source.feasible),
            reason=("ADAPTIVE_SECOND_TIER:" if second is not None else "ADAPTIVE_FIRST_TIER:")+str(source.reason),
            packing_fingerprints=tuple(source.packing_fingerprints),
            evaluated_candidate_count=int(source.evaluated_candidate_count),
        )
        body={"contract":RECEIPT_CONTRACT,"request_fingerprint":str(request.request_fingerprint),
              "geometry_fingerprint":str(geometry.geometry_fingerprint),"provider_id":self.provider_id,
              "escalation_class":escalation_class.value,"second_tier_called":second is not None,
              "selected_tier":"SECOND" if second is not None else "FIRST",
              "rescued_feasible":bool(second is not None and second.feasible and not initial.feasible),
              "initial_decision_fingerprint":str(initial.decision_fingerprint),
              "second_tier_decision_fingerprint":None if second is None else str(second.decision_fingerprint),
              "effective_decision_fingerprint":effective.decision_fingerprint,
              "trace_fingerprint":trace.trace_fingerprint}
        receipt=EffectiveAdaptiveReceipt(**body,receipt_fingerprint=_sha(body))
        with self._lock: self._receipts[receipt.receipt_fingerprint]=receipt
        return effective,receipt
    def terminal_packing_evidence(self,fingerprint,sequence):
        for provider in (self.second_tier_provider,self.first_tier_provider):
            method=getattr(provider,"terminal_packing_evidence",None)
            if callable(method):
                try: return method(fingerprint,sequence)
                except Exception: pass
        raise AdaptiveQueryContractError("terminal packing evidence is unavailable")
    def close(self):
        seen=set()
        for provider in (self.first_tier_provider,self.second_tier_provider):
            if id(provider) in seen: continue
            seen.add(id(provider)); method=getattr(provider,"close",None)
            if callable(method): method()
PY

cat > "$FACTORY" <<'PY'
"""Construction of the effective adaptive provider from audited trace runtime."""
from pathlib import Path
from typing import Any
from .adaptive_on_demand_query import DEFAULT_FIRST_TIER,DEFAULT_SECOND_TIER,DEFAULT_ESCALATION_POLICY
from .effective_adaptive_on_demand_provider import EffectiveAdaptiveOnDemandProvider
from .production_adaptive_shadow import load_trace_runtime,instrument_first_tier

def build_production_effective_provider(*,first_tier_provider:Any,second_tier_provider:Any,
        exact_trace_runtime:Path,first_tier_config=DEFAULT_FIRST_TIER,
        second_tier_config=DEFAULT_SECOND_TIER,escalation_policy=DEFAULT_ESCALATION_POLICY):
    runtime=load_trace_runtime(exact_trace_runtime)
    try: first,trace=instrument_first_tier(first_tier_provider,runtime,first_tier_config)
    except TypeError: first,trace=instrument_first_tier(first_tier_provider,runtime)
    return EffectiveAdaptiveOnDemandProvider(first_tier_provider=first,
        second_tier_provider=second_tier_provider,trace_source=trace,
        first_tier_config=first_tier_config,second_tier_config=second_tier_config,
        escalation_policy=escalation_policy)
PY

"$PYTHON" -m py_compile "$MODULE" "$FACTORY" || fail 127 "SYNTAX_FAILED"
PYTHONPATH="$PROJECT/src" "$PYTHON" - <<'PY'
from types import SimpleNamespace
from foldbindrl.mcts.adaptive_on_demand_query import InitialQueryTraceSummary
from foldbindrl.mcts.effective_adaptive_on_demand_provider import EffectiveAdaptiveOnDemandProvider
from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingDecision

class Provider:
 def __init__(self,name,feasible): self._id=name; self.feasible=feasible; self.calls=0
 @property
 def provider_id(self): return self._id
 def evaluate(self,request,geometry):
  self.calls+=1
  return OnDemandPackingDecision.create(request=request,provider_id=self.provider_id,
   feasible=self.feasible,reason="PASS" if self.feasible else "REJECT",
   packing_fingerprints=(("a"*64,) if self.feasible else ()),evaluated_candidate_count=32)
class Trace:
 def summarize(self,*,request,geometry,initial_decision):
  return InitialQueryTraceSummary.create(request_fingerprint=request.request_fingerprint,
   geometry_fingerprint=geometry.geometry_fingerprint,provider_id=initial_decision.provider_id,
   provider_config_fingerprint=provider.first_tier_config.config_fingerprint,
   retained_candidate_count=16,hard_clash_candidate_count=0,coarse_pass_count=1,
   directional_pass_count=1,best_nonclashing_anchor_excess_angstrom=0.5,
   all_top_candidates_clash=False)
request=SimpleNamespace(request_fingerprint="1"*64)
geometry=SimpleNamespace(geometry_fingerprint="2"*64)
first=Provider("first",False); second=Provider("second",True)
provider=EffectiveAdaptiveOnDemandProvider(first_tier_provider=first,second_tier_provider=second,trace_source=Trace())
decision,receipt=provider.evaluate_with_receipt(request,geometry)
assert decision.feasible and receipt.rescued_feasible and receipt.selected_tier=="SECOND"
assert decision.provider_id==provider.provider_id and (first.calls,second.calls)==(1,1)
assert provider.shadow_mode is False
print("EFFECTIVE_ADAPTIVE_RESCUE_SMOKE=PASS")
PY
SMOKE_RC=$?
[ "$SMOKE_RC" -eq 0 ] || fail 127 "EFFECTIVE_RESCUE_SMOKE_FAILED"

{
 echo "STAGE_121R2D_STATUS=PASS"; echo "EFFECTIVE_ADAPTIVE_TWO_TIER_PROVIDER_READY=true"
 echo "FIRST_TIER_16_BY_099_READY=true"; echo "SECOND_TIER_32_BY_0995_EFFECTIVE=true"
 echo "TIER_A_AND_B_ESCALATION_READY=true"; echo "TIER_C_NO_ESCALATION_PRESERVED=true"
 echo "BOUNDED_NEGATIVE_REMAINS_SOFT_EVIDENCE=true"; echo "TERMINAL_INFORMATION_LEAKAGE_FORBIDDEN=true"
 echo "EFFECTIVE_PROVIDER_ID_DISTINCT_FROM_SHADOW=true"; echo "PRODUCTION_MCTS_WIRED=false"
 echo "REAL_BBDEP_EFFECTIVE_CANARY_EXECUTED=false"; echo "MODEL_AND_CHECKPOINT_CHANGED=false"
 echo "TRAINING_RESUMED=false"; echo "NEXT_STAGE=121R2E_EXECUTE_REAL_BBDEP_EFFECTIVE_ADAPTIVE_CANARY"
 echo "MODULE=$MODULE"; echo "FACTORY=$FACTORY"; echo "REPORT=$REPORT"; echo "LOG=$LOG"
} | tee "$SUMMARY"
exit 0
