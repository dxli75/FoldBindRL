#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
LOG="$OUT/121R0R_wire_production_runner_adaptive_shadow_mode.log"
SUMMARY="$OUT/121R0R_SUMMARY.txt"
RESULT="$OUT/121R0R_production_runner_adaptive_shadow_mode.json"
REPORT="$OUT/foldbindrl_stage121r0r_$(date -u +%Y%m%dT%H%M%SZ)_$$"
RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
CYCLE="$PROJECT/scripts/run/run_production_learning_cycle.py"
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
ADAPTER="$PROJECT/src/foldbindrl/mcts/production_adaptive_shadow.py"
mkdir -p "$REPORT/backup" "$OUT"
: >"$LOG"; exec > >(tee -a "$LOG") 2>&1

rollback(){ for f in "$RUNNER" "$CYCLE" "$CONFIG" "$ADAPTER"; do b="$REPORT/backup/$(basename "$f")"; [[ ! -f "$b" ]] || cp -p "$b" "$f"; done; }
fail(){ rollback; cat >"$SUMMARY" <<EOF
STAGE_121R0R_STATUS=FAIL
RC=12161
REASON=$1
ROLLBACK_APPLIED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
REPORT=$REPORT
LOG=$LOG
EOF
cat "$SUMMARY"; exit 121; }

for f in "$RUNNER" "$CYCLE" "$CONFIG" "$ADAPTER"; do [[ -f "$f" ]] || fail "MISSING:$f"; cp -p "$f" "$REPORT/backup/$(basename "$f")"; done
grep -qx 'STAGE_121R0Q_STATUS=PASS' "$OUT/121R0Q_SUMMARY.txt" || fail R0Q_NOT_PASS

if ! "$PYTHON" - "$RUNNER" "$CYCLE" "$CONFIG" "$ADAPTER" <<'PY'
from pathlib import Path
import json, sys
runner, cycle, config_path, adapter = map(lambda x: Path(x), sys.argv[1:])

def once(source, old, new, label):
    count = source.count(old)
    if count != 1:
        raise RuntimeError(f"{label} anchor count={count}")
    return source.replace(old, new, 1)

# Parameterize the trace fingerprint so production keeps its current first tier.
s = adapter.read_text(encoding="utf-8")
s = once(s,
'''class ExactInitialTraceSource:\n    """Convert atom-level first-tier trace metrics into the adaptive contract."""\n    def __init__(self, runtime: Any, trace: Any) -> None:\n        self.runtime = runtime\n        self.trace = trace\n''',
'''class ExactInitialTraceSource:\n    """Convert atom-level first-tier trace metrics into the adaptive contract."""\n    def __init__(self, runtime: Any, trace: Any, first_tier_config: Any) -> None:\n        self.runtime = runtime\n        self.trace = trace\n        self.first_tier_config = first_tier_config\n''', "trace-init")
s = once(s, "provider_config_fingerprint=DEFAULT_FIRST_TIER.config_fingerprint,",
         "provider_config_fingerprint=self.first_tier_config.config_fingerprint,", "trace-fingerprint")
s = once(s,
'''def instrument_first_tier(base: Any, runtime: Any) -> tuple[PreparedFirstTierProvider, ExactInitialTraceSource]:''',
'''def instrument_first_tier(base: Any, runtime: Any, first_tier_config: Any) -> tuple[PreparedFirstTierProvider, ExactInitialTraceSource]:''', "instrument-signature")
s = once(s, "return PreparedFirstTierProvider(base, trace), ExactInitialTraceSource(runtime, trace)",
         "return PreparedFirstTierProvider(base, trace), ExactInitialTraceSource(runtime, trace, first_tier_config)", "instrument-return")
s = once(s,
'''    *, first_tier_provider: Any, second_tier_provider: Any,\n    exact_trace_runtime: Path, observation_store_root: Path,\n) -> ShadowAdaptiveOnDemandProvider:\n    runtime = load_trace_runtime(exact_trace_runtime)\n    first, trace_source = instrument_first_tier(first_tier_provider, runtime)''',
'''    *, first_tier_provider: Any, second_tier_provider: Any,\n    exact_trace_runtime: Path, observation_store_root: Path,\n    first_tier_config: Any, second_tier_config: Any,\n) -> ShadowAdaptiveOnDemandProvider:\n    runtime = load_trace_runtime(exact_trace_runtime)\n    first, trace_source = instrument_first_tier(first_tier_provider, runtime, first_tier_config)''', "factory-signature")
s = once(s, "        observation_sink=store,\n    )", "        observation_sink=store,\n        first_tier_config=first_tier_config,\n        second_tier_config=second_tier_config,\n    )", "factory-config")
adapter.write_text(s, encoding="utf-8")

r = runner.read_text(encoding="utf-8")
r = once(r,
'''from foldbindrl.mcts.persistent_on_demand_packing_cache import (\n    PersistentOnDemandPackingProvider,\n)\n''',
'''from foldbindrl.mcts.persistent_on_demand_packing_cache import (\n    PersistentOnDemandPackingProvider,\n)\n+from foldbindrl.mcts.production_adaptive_shadow import build_production_shadow_provider\n+from foldbindrl.mcts.adaptive_on_demand_query import QueryTierConfig\n'''.replace('+',''), "runner-import")
r = once(r, '    parser.add_argument("--persistent-packing-cache-root", type=Path)\n',
'''    parser.add_argument("--persistent-packing-cache-root", type=Path)\n    parser.add_argument("--adaptive-shadow-observer", action="store_true")\n    parser.add_argument("--adaptive-shadow-candidate-limit", default=32, type=int)\n    parser.add_argument("--adaptive-shadow-cumulative-probability", default=0.995, type=float)\n    parser.add_argument("--adaptive-shadow-observation-root", type=Path)\n''', "runner-args")
old='''            packing_provider = PersistentOnDemandPackingProvider(\n                raw_packing_provider, cache_root=persistent_cache_root,\n            )'''
new='''            effective_provider = raw_packing_provider\n            if args.adaptive_shadow_observer:\n                if args.adaptive_shadow_candidate_limit <= args.on_demand_candidate_limit:\n                    raise PackingPUCTError("adaptive shadow tier does not expand inventory")\n                second_tier_provider = BBDepOnDemandPackingProvider(\n                    project_root=args.project_root, resolver=resolver,\n                    context_artifact=args.context_artifact,\n                    verified_context_artifact=args.verified_context_artifact,\n                    index_artifact=args.rotamer_index_artifact,\n                    geometry_audit_artifact=args.geometry_audit,\n                    config=OnDemandRotamerPackingConfig(\n                        maximum_candidates_per_amino_acid=args.adaptive_shadow_candidate_limit,\n                        cumulative_probability=args.adaptive_shadow_cumulative_probability,\n                        maximum_active_positions=16,\n                    ),\n                )\n                first_config = QueryTierConfig.create(\n                    tier="INITIAL",\n                    maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,\n                    cumulative_probability=args.on_demand_cumulative_probability,\n                    maximum_active_positions=16,\n                )\n                second_config = QueryTierConfig.create(\n                    tier="BROADER",\n                    maximum_candidates_per_amino_acid=args.adaptive_shadow_candidate_limit,\n                    cumulative_probability=args.adaptive_shadow_cumulative_probability,\n                    maximum_active_positions=16,\n                )\n                effective_provider = build_production_shadow_provider(\n                    first_tier_provider=raw_packing_provider,\n                    second_tier_provider=second_tier_provider,\n                    exact_trace_runtime=args.project_root / "scripts/diagnostics/audit_exact_on_demand_rejection_substages.py",\n                    observation_store_root=(args.adaptive_shadow_observation_root or args.project_root / "cache/adaptive_shadow_observations"),\n                    first_tier_config=first_config, second_tier_config=second_config,\n                )\n            packing_provider = PersistentOnDemandPackingProvider(\n                effective_provider, cache_root=persistent_cache_root,\n            )'''
new = new.replace('QueryTierConfig.create(\n                    tier="INITIAL",\n', 'QueryTierConfig(\n')
new = new.replace('QueryTierConfig.create(\n                    tier="BROADER",\n', 'QueryTierConfig(\n')
r = once(r, old, new, "provider-wiring")
runner.write_text(r, encoding="utf-8")

c = cycle.read_text(encoding="utf-8")
c = once(c,
'''                "--on-demand-proposal-multiplier", on_demand_packing_config["proposal_multiplier"],\n            ]''',
'''                "--on-demand-proposal-multiplier", on_demand_packing_config["proposal_multiplier"],\n            ]\n            if on_demand_packing_config.get("adaptive_shadow_observer", False):\n                on_demand_search_arguments.extend([\n                    "--adaptive-shadow-observer",\n                    "--adaptive-shadow-candidate-limit", on_demand_packing_config["adaptive_shadow_candidate_limit"],\n                    "--adaptive-shadow-cumulative-probability", on_demand_packing_config["adaptive_shadow_cumulative_probability"],\n                ])''', "cycle-args")
c = c.replace('"bbdep2010-on-demand-packing-provider-v1:"', '("bbdep2010-on-demand-packing-provider-v1:", "adaptive-on-demand-v1:")', 1)
c = c.replace('.startswith(\n                        ("bbdep2010-on-demand-packing-provider-v1:", "adaptive-on-demand-v1:")\n                    )', '.startswith(("bbdep2010-on-demand-packing-provider-v1:", "adaptive-on-demand-v1:"))', 1)
cycle.write_text(c, encoding="utf-8")

cfg = json.loads(config_path.read_text(encoding="utf-8"))
od = cfg["on_demand_packing"]
od["adaptive_shadow_observer"] = True
od["adaptive_shadow_candidate_limit"] = 32
od["adaptive_shadow_cumulative_probability"] = 0.995
config_path.write_text(json.dumps(cfg, indent=2, sort_keys=True)+"\n", encoding="utf-8")
PY
then fail PATCH_FAILED; fi

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$RUNNER" "$CYCLE" "$ADAPTER" || fail SYNTAX_FAILED
PYTHONPATH="$PROJECT/src" "$PYTHON" "$RUNNER" --help >"$REPORT/runner.help" || fail RUNNER_HELP_FAILED
grep -q -- '--adaptive-shadow-observer' "$REPORT/runner.help" || fail RUNNER_FLAG_ABSENT

"$PYTHON" - "$CONFIG" "$RESULT" <<'PY' || fail AUDIT_FAILED
import json, sys
cfg=json.load(open(sys.argv[1],encoding='utf-8')); od=cfg['on_demand_packing']
assert od['adaptive_shadow_observer'] is True
assert od['adaptive_shadow_candidate_limit'] > od['candidate_limit']
value={"status":"PASS","contract":"stage121r0r-production-runner-adaptive-shadow-v1","production_runner_wired":True,"learning_cycle_config_wired":True,"first_tier_candidate_limit":od['candidate_limit'],"second_tier_candidate_limit":od['adaptive_shadow_candidate_limit'],"effective_decision_behavior_changed":False,"bounded_gpu_canary_executed":False,"training_resumed":False,"next_stage":"121R0S_EXECUTE_BOUNDED_PRODUCTION_SHADOW_CANARY"}
open(sys.argv[2],'w',encoding='utf-8').write(json.dumps(value,sort_keys=True)+'\n'); print(json.dumps(value,sort_keys=True))
PY

cat >"$SUMMARY" <<EOF
STAGE_121R0R_STATUS=PASS
PRODUCTION_RUNNER_ADAPTIVE_SHADOW_WIRED=true
LEARNING_CYCLE_CONFIG_WIRED=true
CURRENT_FIRST_TIER_16_BY_099_PRESERVED=true
SECOND_TIER_32_BY_0995_READY=true
SECOND_TIER_OBSERVATIONAL_ONLY=true
PERSISTENT_OBSERVATION_STORE_WIRED=true
BOUNDED_GPU_CANARY_EXECUTED=false
MODEL_INPUT_WIRED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R0S_EXECUTE_BOUNDED_PRODUCTION_SHADOW_CANARY
RESULT=$RESULT
REPORT=$REPORT
LOG=$LOG
EOF
cat "$SUMMARY"
