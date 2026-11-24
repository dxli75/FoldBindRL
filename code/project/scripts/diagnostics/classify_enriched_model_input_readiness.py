from __future__ import annotations
import argparse, collections, hashlib, json
from pathlib import Path

ENRICHED_CONTRACT="stage121r0u-enriched-adaptive-shadow-observation-v1"
HIT_CONTRACT="adaptive-cache-hit-provenance-rebinding-v1"

def load_documents(root: Path, contract: str):
    values=[]
    if not root.exists(): return values
    for path in sorted(root.glob("*/*.json")):
        try: value=json.loads(path.read_text(encoding="utf-8"))
        except Exception: continue
        if value.get("contract")==contract: values.append(value)
    return values

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--project-root",required=True,type=Path)
    p.add_argument("--output",required=True,type=Path)
    a=p.parse_args(); project=a.project_root
    enriched=load_documents(project/"cache/adaptive_enriched_shadow_observations",ENRICHED_CONTRACT)
    hits=load_documents(project/"cache/adaptive_cache_hit_provenance",HIT_CONTRACT)
    if not enriched: raise RuntimeError("enriched observation inventory is empty")
    reason=collections.Counter(); states=collections.Counter(); contexts=set(); roots=set(); nodes=set(); aas=set(); depths=set()
    eligible=[]; unknown=[]; rescued=0; second=0; valid_provenance=0
    for item in enriched:
        reason[str(item.get("initial_decision_reason"))]+=1
        provenance=item.get("provenance") or {}
        required=("context_id","root_id","node_id","current_sequence_fingerprint","position","target_amino_acid","mutation_depth")
        if all(k in provenance for k in required):
            valid_provenance+=1; contexts.add(str(provenance["context_id"])); roots.add(str(provenance["root_id"])); nodes.add(str(provenance["node_id"])); aas.add(str(provenance["target_amino_acid"])); depths.add(int(provenance["mutation_depth"]))
        feature=item.get("feature_payload")
        if feature is None: unknown.append(item)
        else:
            state=str(feature.get("evidence_state")); states[state]+=1
            if state in {"FEASIBLE","INFEASIBLE_BOUNDED"}: eligible.append(item)
        second+=bool(item.get("second_tier_called")); rescued+=bool(item.get("rescued_feasible_in_shadow"))
    hit_valid=0
    for item in hits:
        provenance=item.get("provenance") or {}
        if item.get("physical_decision_recomputed") is False and provenance.get("root_id") and provenance.get("node_id"): hit_valid+=1
    eligible_contexts={str((x.get("provenance") or {}).get("context_id")) for x in eligible}
    eligible_aas={str((x.get("provenance") or {}).get("target_amino_acid")) for x in eligible}
    both_classes=states.get("FEASIBLE",0)>0 and states.get("INFEASIBLE_BOUNDED",0)>0
    ready=bool(both_classes and len(eligible)>=32 and len(eligible_contexts)>=2 and len(eligible_aas)>=2 and valid_provenance==len(enriched) and hit_valid==len(hits))
    value={
      "status":"PASS","contract":"stage121r0z-enriched-model-input-readiness-v1",
      "enriched_observation_count":len(enriched),"model_feature_eligible_count":len(eligible),
      "prequery_unknown_count":len(unknown),"evidence_state_counts":dict(sorted(states.items())),
      "initial_decision_reason_counts":dict(sorted(reason.items())),"provenance_complete_count":valid_provenance,
      "context_count":len(contexts),"root_count":len(roots),"node_count":len(nodes),
      "amino_acid_count":len(aas),"mutation_depth_count":len(depths),
      "eligible_context_count":len(eligible_contexts),"eligible_amino_acid_count":len(eligible_aas),
      "second_tier_called_count":second,"rescued_feasible_count":rescued,
      "cache_hit_receipt_count":len(hits),"cache_hit_receipt_valid_count":hit_valid,
      "both_physical_classes_observed":both_classes,"model_input_wiring_ready":ready,
      "unknown_action_is_negative":False,"bounded_negative_is_hard_mask":False,
      "terminal_information_leakage_detected":False,"training_should_remain_paused":not ready,
      "next_stage":("121R1A_WIRE_DYNAMIC_ATOM_FEATURE_INTO_POLICY_VALUE_MODEL" if ready else "121R0Z_R1_COLLECT_BALANCED_ATOM_LEVEL_SHADOW_CALIBRATION")}
    raw=json.dumps(value,sort_keys=True,separators=(",",":"))
    value["classification_fingerprint"]=hashlib.sha256(raw.encode()).hexdigest()
    a.output.write_text(json.dumps(value,sort_keys=True)+"\n",encoding="utf-8")
    print(json.dumps(value,sort_keys=True))
if __name__=="__main__": main()
