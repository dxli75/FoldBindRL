def audit_attempt(result):
    records=result['trajectory'];accepted=0;previous=None;positions=set();rejected=False;history=[]
    for step,row in enumerate(records):
        req=row['request'];decision=row['decision']
        if row['step']!=step or rejected:raise ValueError('Noncontiguous trajectory or retry after rejection')
        sequence=req['current_sequence'];position=req['position'];aa=req['target_amino_acid']
        if row['sequence_before']!=sequence or (previous is not None and previous!=sequence):
            raise ValueError('Sequence transition mismatch')
        if req['remaining_budget']!=result['budget']-accepted or req['mutation_history']!=history:
            raise ValueError('Budget/history mismatch')
        if position in positions or sequence[position]==aa:raise ValueError('Repeated/no-op action')
        if decision['request_fingerprint']!=req['request_fingerprint']:raise ValueError('Wrong decision source')
        if type(decision['feasible']) is not bool:raise ValueError('Missing feasibility')
        if decision['feasible']:
            if not decision['packing_fingerprints']:raise ValueError('Accepted action lacks physical evidence')
            previous=sequence[:position]+aa+sequence[position+1:];positions.add(position);accepted+=1
            history.append([position,sequence[position],aa])
        else:
            rejected=True;previous=sequence
    if not records and result['status']=='NO_LEGAL_ACTION':
        previous=result['initial_sequence']
    if previous is None or previous!=result['sequence'] or accepted!=result['accepted_mutations']:
        raise ValueError('Final state mismatch')
    status=result['status']
    if rejected and status!='PACKING_REJECTED':raise ValueError('Rejection status mismatch')
    if not rejected and status not in ('BUDGET_REACHED','NO_LEGAL_ACTION'):raise ValueError('Unknown terminal status')
    if status=='BUDGET_REACHED' and accepted!=result['budget']:raise ValueError('Budget not reached')
    eligible=not rejected and accepted>0
    return {'model':result['model'],'status':status,'accepted_mutations':accepted,
            'evaluation_eligible':eligible,'partial_sequence_salvaged':False,
            'physical_evidence_verified_by_this_function':False}

