from __future__ import annotations
from pathlib import Path
from collections.abc import Mapping
from typing import Any
CONTRACT="generation4-full-wave-production-stage-plan-v1"
STAGES=("search","terminal_inventory","terminal_portfolio","esmfold","monomer_gate","boltz2","interface","validity","chemistry","anchor_reward_fanout","exactly_once_backup","rewarded_snapshots","wave_replay","replay_pool","coverage_commit")
class StagePlanError(RuntimeError):pass
def build_stage_plan(*,project_root:str,transaction_root:str,wave_index:int,search_output:str)->dict[str,Any]:
 if wave_index<0:raise StagePlanError("wave index is invalid")
 project=Path(project_root);tx=Path(transaction_root);search=Path(search_output)
 if not search.is_absolute() or not tx.is_absolute():raise StagePlanError("transaction paths must be absolute")
 outputs={name:str(tx/(f"{i:02d}_{name}.json")) for i,name in enumerate(STAGES)};outputs["search"]=str(search)
 required={
 "search":project/"scripts/run/run_generation4_formal_wave_search.py",
 "esmfold":project/"scripts/run/run_terminal_workplan_esmfold.py",
 "monomer_gate":project/"scripts/data/evaluate_production_monomer_gate.py",
 "boltz2":project/"scripts/run/run_boltz2_complex_workplan.py",
 "interface":project/"scripts/data/cache_boltz2_complex_interface_evidence.py",
 "validity":project/"scripts/data/cache_mcts_portfolio_complex_validity_gate.py",
 "chemistry":project/"scripts/data/cache_mcts_portfolio_interface_chemistry.py",
 "terminal_reward":project/"scripts/data/cache_mcts_portfolio_terminal_evaluations.py"}
 missing=[str(v) for v in required.values() if not v.is_file()]
 if missing:raise StagePlanError("production stage CLI is absent: "+",".join(missing))
 return {"contract":CONTRACT,"status":"PASS","wave_index":wave_index,"transaction_root":str(tx),"stage_order":list(STAGES),"outputs":outputs,"required_clis":{k:str(v) for k,v in required.items()},"candidate_counts_derived_from_upstream_artifacts":True,"wave0_wrapper_scripts_forbidden":True,"next_wave_activation_requires_all_stages":True}
__all__=["CONTRACT","STAGES","StagePlanError","build_stage_plan"]
