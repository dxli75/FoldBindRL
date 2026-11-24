from __future__ import annotations
import hashlib,json
from collections.abc import Mapping,Sequence
from typing import Any

CONTRACT="generation4-multi-wave-policy-value-replay-pool-v1"
RECORD_CONTRACT="generation4-wave-policy-value-replay-record-v1"

class ReplayPoolError(RuntimeError): pass
def _bytes(v): return json.dumps(v,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()
def _sha(v): return hashlib.sha256(_bytes(v)).hexdigest()

def build_replay_pool(*, wave_replays: Sequence[tuple[str,Mapping[str,Any]]]) -> dict[str,Any]:
    if not wave_replays: raise ReplayPoolError("wave replay inventory is empty")
    records={}; sources=[]
    for artifact_sha,replay in wave_replays:
        if replay.get("status")!="PASS" or replay.get("contract")!="generation4-wave-policy-value-replay-dataset-v1":
            raise ReplayPoolError("wave replay contract/status differs")
        if _sha({k:v for k,v in replay.items() if k!="dataset_fingerprint"})!=replay.get("dataset_fingerprint"):
            raise ReplayPoolError("wave replay dataset fingerprint differs")
        wave=int(replay["wave_index"]); rows=list(replay.get("records",[]))
        if len(rows)!=int(replay.get("rl_replay_record_count",-1)): raise ReplayPoolError("wave replay count differs")
        sources.append({"wave_index":wave,"replay_artifact_sha256":artifact_sha,"record_count":len(rows)})
        for row in rows:
            if row.get("contract")!=RECORD_CONTRACT or not row.get("rl_replay_eligible"):
                raise ReplayPoolError("ineligible replay record entered pool")
            rid=str(row.get("replay_record_id",""))
            if len(rid)!=64: raise ReplayPoolError("replay record identity is invalid")
            prior=records.get(rid)
            if prior is not None and prior!=row: raise ReplayPoolError("replay record identity collision")
            records[rid]=dict(row)
    ordered=[records[k] for k in sorted(records)]
    wave_indices=sorted({x["wave_index"] for x in sources})
    core={"contract":CONTRACT,"status":"PASS","source_wave_replays":sorted(sources,key=lambda x:x["wave_index"]),
          "committed_wave_indices":wave_indices,"records":ordered,"record_count":len(ordered),
          "unique_tree_count":len({x["tree_id"] for x in ordered}),"unique_root_count":len({x["root_id"] for x in ordered}),
          "unique_scaffold_count":len({x["scaffold_id"] for x in ordered}),
          "policy_training_records_complete":all(bool(x.get("policy_target")) for x in ordered),
          "value_training_records_complete":all(isinstance(x.get("value_target"),(int,float)) for x in ordered),
          "multi_wave_training_eligible":len(wave_indices)>=2 and len(ordered)>=2,
          "training_executed":False}
    return {**core,"pool_fingerprint":_sha(core)}

__all__=["CONTRACT","ReplayPoolError","build_replay_pool"]
