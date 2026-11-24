#!/usr/bin/env python3
from __future__ import annotations
import argparse, hashlib, json
from pathlib import Path

def canonical(v): return json.dumps(v, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()
def load(p): return json.loads(Path(p).read_text(encoding="utf-8"))

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--project",type=Path,required=True); p.add_argument("--portfolio",type=Path,required=True)
    p.add_argument("--source-contexts",type=Path,required=True); p.add_argument("--base-verified",type=Path,required=True)
    p.add_argument("--output",type=Path,required=True); a=p.parse_args(); project=a.project.resolve()
    portfolio=load(a.portfolio); source=load(a.source_contexts); base=load(a.base_verified)
    if int(portfolio.get("selected_candidate_count",-1))<1 or int(portfolio.get("selected_candidate_count",-1))!=len(portfolio.get("candidates",[])): raise RuntimeError("Generation4 terminal portfolio differs")
    if base.get("contract")!="rotamer-verified-mcts-context-collection-v1": raise RuntimeError("base verified context contract differs")
    if base.get("source_context_artifact_sha256")!=a.source_contexts.stem: raise RuntimeError("base verified/source authority differs")
    source_by_id={str(x["context_id"]):dict(x) for x in source["contexts"]}; source_ids=set(source_by_id); required={str(x["context_id"]) for x in portfolio["candidates"]}
    if not required.issubset(source_ids): raise RuntimeError("candidate source context is absent")
    by_source={}
    for item in base["contexts"]:
        by_source.setdefault(str(item.get("source_context_id",item["context_id"])),[]).append(dict(item))
    rows=[]; queryable=0; verified_provenance=0; declared_fingerprints=set(); resolved_fingerprints=set()
    raw_root=project/"cache/on_demand_raw_packing_evidence"
    for candidate in portfolio["candidates"]:
        declared_fingerprints.update(str(x) for x in candidate.get("terminal_compatible_packing_fingerprints",[]))
    for fingerprint in sorted(declared_fingerprints):
        evidence_path=raw_root/(fingerprint+".json")
        if not evidence_path.is_file(): raise RuntimeError("declared raw packing evidence is absent")
        wrapper=load(evidence_path); raw=wrapper.get("raw_evidence",{})
        if wrapper.get("packing_fingerprint") != fingerprint or not raw.get("assignments") or not raw.get("nodes"):
            raise RuntimeError("declared raw packing evidence is incomplete")
        resolved_fingerprints.add(fingerprint)
    for cid in sorted(required):
        src=source_by_id[cid]
        exact=[x for x in by_source.get(cid,[]) if x.get("pose_id")==src.get("pose_id") and x.get("scaffold_id")==src.get("scaffold_id") and x.get("scaffold_static_id")==src.get("scaffold_static_id")]
        if exact: verified_provenance+=1
        # Candidate context IDs belong to the Generation4 source-context namespace;
        # legacy verified-context IDs do not.  Build an explicit read alias keyed by
        # the candidate ID while copying geometry only from the immutable source.
        rows.append({
            "context_id":cid,
            "source_context_id":cid,
            "pose_id":src["pose_id"],
            "scaffold_id":src["scaffold_id"],
            "scaffold_static_id":src["scaffold_static_id"],
            "packing_alternatives":[],
            "runtime_queryable_only":True,
            "legacy_verified_provenance_context_ids":sorted(str(x["context_id"]) for x in exact),
            "monomer_reference_binding_kind":"SOURCE_GEOMETRY_READ_ALIAS_NOT_PACKING_VERIFICATION",
        }); queryable+=1
    row_by_id={str(x["context_id"]):x for x in rows}
    for candidate in portfolio["candidates"]:
        row=row_by_id.get(str(candidate["context_id"]))
        if row is None or row.get("pose_id") != candidate.get("pose_id") or row.get("scaffold_id") != candidate.get("scaffold_id"):
            raise RuntimeError("candidate/reference geometry identity differs")
    core={**{k:v for k,v in base.items() if k not in {"contexts","verified_context_count","artifact_sha256","cache_path","collection_fingerprint"}},"contexts":rows,"verified_context_count":len(rows),"generation4_monomer_reference_binding_scope":"MONOMER_REFERENCE_ONLY_NOT_PACKING_VERIFICATION","source_geometry_alias_count":len(rows),"source_context_with_legacy_verified_provenance_count":verified_provenance,"runtime_queryable_reference_binding_count":queryable,"declared_raw_packing_fingerprint_count":len(declared_fingerprints),"resolved_raw_packing_fingerprint_count":len(resolved_fingerprints),"physical_packing_labels_fabricated":False}
    payload=canonical(core); digest=hashlib.sha256(payload).hexdigest(); path=project/"cache/generation4_monomer_reference_context_bindings"/(digest+".json"); path.parent.mkdir(parents=True,exist_ok=True); path.write_bytes(payload)
    result={"contract":"stage121r3g-b-b-r28-r3-audited-monomer-reference-bindings-v1","status":"PASS","artifact":str(path),"artifact_sha256":digest,"candidate_context_count":len(rows),"source_geometry_alias_count":len(rows),"source_context_with_legacy_verified_provenance_count":verified_provenance,"runtime_queryable_reference_binding_count":queryable,"declared_raw_packing_fingerprint_count":len(declared_fingerprints),"resolved_raw_packing_fingerprint_count":len(resolved_fingerprints),"physical_packing_labels_fabricated":False,"scope":"MONOMER_REFERENCE_ONLY_NOT_PACKING_VERIFICATION"}
    a.output.write_text(json.dumps(result,sort_keys=True)+"\n",encoding="utf-8"); print(json.dumps(result,sort_keys=True))

if __name__=="__main__": main()
