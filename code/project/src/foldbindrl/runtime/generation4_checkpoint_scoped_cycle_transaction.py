from __future__ import annotations
class CycleTransactionError(RuntimeError): pass
REQUIRED_IDENTITY=("cycle_id","cycle_wave_index","root_id","tree_id","node_id","initial_sequence","terminal_sequence")
def qualify(*,cycle_id,cycle_wave_index,search,terminal):
 if search.get("status")!="PASS" or terminal.get("status")!="PASS": raise CycleTransactionError("upstream is not PASS")
 if search.get("cycle_id")!=cycle_id or int(search.get("cycle_wave_index",-1))!=cycle_wave_index: raise CycleTransactionError("search cycle identity differs")
 records=terminal.get("records",terminal.get("terminal_requests",[]))
 for row in records:
  missing=[k for k in REQUIRED_IDENTITY if row.get(k) is None]
  if missing: raise CycleTransactionError("terminal lineage incomplete: "+",".join(missing))
 return {"contract":"generation4-checkpoint-scoped-cycle-terminal-transaction-v1","status":"PASS","cycle_id":cycle_id,"cycle_wave_index":cycle_wave_index,"terminal_record_count":len(records)}
