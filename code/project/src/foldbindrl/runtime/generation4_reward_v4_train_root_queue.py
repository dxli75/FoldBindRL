from __future__ import annotations
import hashlib,json

def adaptive_interface_mutation_budget(designable_positions):
    positions=tuple(sorted({int(x) for x in designable_positions}))
    count=len(positions)
    if count<1: raise RuntimeError("root has no receptor-interface designable position")
    return min(count,6,max(1,max(2,(count+1)//2)))

def queue_identity(root_id,source_context_id,scaffold_static_id,mutation_budget):
    doc={"root_id":str(root_id),"source_context_id":str(source_context_id),"scaffold_static_id":str(scaffold_static_id),"mutation_budget":int(mutation_budget)}
    return hashlib.sha256(json.dumps(doc,sort_keys=True,separators=(",",":")).encode()).hexdigest()

def validate_train_queue(document):
    if document.get("contract")!="generation4-reward-v4-no-anchor-exhaustion-safe-train-root-queue-v1": raise RuntimeError("queue contract differs")
    roots=document.get("roots",[])
    declared=int(document.get("root_count",-1))
    if declared<1 or len(roots)!=declared or len({x["root_id"] for x in roots})!=declared: raise RuntimeError("train queue cardinality differs")
    if any(x.get("split")!="TRAIN" for x in roots): raise RuntimeError("non-training root entered queue")
    for row in roots:
        expected=adaptive_interface_mutation_budget(row["designable_interface_positions"])
        if int(row["mutation_budget"])!=expected: raise RuntimeError("per-root mutation budget differs")
    return True
