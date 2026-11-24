"""Immutable Generation4 terminal-event-expanded, sequence-balanced training view."""
from __future__ import annotations
from collections import Counter
from typing import Any, Mapping, Sequence

CONTRACT="generation4-terminal-event-expanded-sequence-balanced-replay-v1"

def build(*, replay_records: Sequence[Mapping[str,Any]], events: Mapping[str,Mapping[str,Any]], sequences: Mapping[str,str]) -> dict[str,Any]:
    rows=[]
    for source in replay_records:
        for event_id in source.get("terminal_event_ids",[]):
            eid=str(event_id); event=events.get(eid); sequence=sequences.get(eid)
            if event is None or not sequence: raise ValueError(f"terminal event sequence authority absent: {eid}")
            core={k:v for k,v in source.items() if k not in {"replay_record_id","value_target","terminal_event_ids"}}
            core.update({"source_replay_record_id":str(source["replay_record_id"]),"terminal_event_id":eid,"terminal_sequence":sequence,"value_target":float(event["terminal_reward"]),"reward_mapping_fingerprint":str(event.get("reward_mapping_fingerprint",""))})
            rows.append(core)
    counts=Counter(x["terminal_sequence"] for x in rows); groups=len(counts)
    if not rows or not groups: raise ValueError("event-expanded replay is empty")
    for row in rows: row["sample_weight"]=1.0/(groups*counts[row["terminal_sequence"]])
    if abs(sum(x["sample_weight"] for x in rows)-1.0)>1e-10: raise ValueError("sequence weights differ")
    return {"contract":CONTRACT,"status":"PASS","records":rows,"record_count":len(rows),"unique_sequence_count":groups,"sample_weight_sum":sum(x["sample_weight"] for x in rows),"sequence_balanced":True,"historical_rewards_preserved":True,"production_rl_training_eligible":True,"training_executed":False}
