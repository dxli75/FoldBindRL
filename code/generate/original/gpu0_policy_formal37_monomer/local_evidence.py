"""Verify stored local packing provenance; never assert global compatibility."""
import hashlib
import json

def audit_local(result, read_bytes):
    steps=[]
    for step in result['trajectory']:
        req=step['request']; dec=step['decision']
        if not dec['feasible']:
            continue
        seq=req['current_sequence']; pos=req['position']; aa=req['target_amino_acid']
        proposed=seq[:pos]+aa+seq[pos+1:]
        evidence=[]
        for fp in dec['packing_fingerprints']:
            if len(fp)!=64 or any(c not in '0123456789abcdef' for c in fp):
                raise ValueError('Invalid packing fingerprint')
            name='raw_packing_evidence/'+fp+'.json'
            data=read_bytes(name); wrapper=json.loads(data); raw=wrapper['raw_evidence']
            digest=hashlib.sha256(json.dumps(raw,sort_keys=True,separators=(',',':'),ensure_ascii=True).encode()).hexdigest()
            if digest!=wrapper['raw_evidence_sha256'] or wrapper['packing_fingerprint']!=fp or raw['packing_fingerprint']!=fp:
                raise ValueError('Physical evidence hash mismatch')
            if raw['contract']!='on-demand-terminal-packing-evidence-v1' or raw['context_id']!=req['context_id'] or raw['provider_id']!=dec['provider_id']:
                raise ValueError('Local evidence identity mismatch')
            if len(raw['sequence'])!=len(proposed):raise ValueError('Evidence sequence length differs')
            differences=[i for i,(a,b) in enumerate(zip(raw['sequence'],proposed)) if a!=b]
            assignments=raw['assignments']; positions=[a['residue_index_zero_based'] for a in assignments]
            if len(set(positions))!=len(positions) or len(positions)!=raw['packed_position_count']:
                raise ValueError('Invalid local assignment count')
            if set(differences)&set(positions):raise ValueError('Sequence alias changes assigned positions')
            if any(not 0<=a['residue_index_zero_based']<len(proposed) or proposed[a['residue_index_zero_based']]!=a['amino_acid'] for a in assignments):
                raise ValueError('Local assignment sequence mismatch')
            if (pos,aa) not in {(a['residue_index_zero_based'],a['amino_acid']) for a in assignments}:
                raise ValueError('Proposed mutation lacks local assignment')
            evidence.append({'relative_path':name,'sha256':hashlib.sha256(data).hexdigest(),'packing_fingerprint':fp,'assigned_positions':positions,
                             'sequence_alias_reused':bool(differences),'unassigned_sequence_difference_positions':differences,
                             'stored_sequence':raw['sequence'],'requested_sequence':proposed,
                             'reuse_basis':'RECORDED_DECISION_FINGERPRINT_AND_COMPATIBLE_LOCAL_ASSIGNMENTS',
                             'full_sequence_physics_verified':False})
        if not evidence:raise ValueError('Missing local packing evidence')
        steps.append({'step':step['step'],'evidence':evidence})
    return {'packing_evidence_scope':'PER_STEP_LOCAL_SIMULTANEOUS_PACKING',
            'global_joint_packing_verified':False,'local_evidence_steps':steps}

