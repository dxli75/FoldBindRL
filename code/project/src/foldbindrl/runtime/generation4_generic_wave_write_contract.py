from __future__ import annotations
from collections.abc import Mapping, Sequence
from typing import Any

CONTRACT = "generation4-generic-atomic-replay-coverage-contract-v1"
class GenericWaveWriteContractError(RuntimeError): pass

def qualify(*, wave_index:int, search:Mapping[str,Any], terminal:Mapping[str,Any], fanout:Mapping[str,Any], atomic_commit:Mapping[str,Any], coverage:Mapping[str,Any], replay_pool:Mapping[str,Any], tasks:Sequence[Mapping[str,Any]], tier_b_qualification:Mapping[str,Any]) -> dict[str,Any]:
    if wave_index < 0 or int(search.get('wave_index',-1)) != wave_index: raise GenericWaveWriteContractError('search wave identity differs')
    upstream={'search':search,'terminal':terminal,'fanout':fanout,'atomic_commit':atomic_commit,'replay_pool':replay_pool,'tier_b_qualification':tier_b_qualification}
    failed={name:doc.get('status') for name,doc in upstream.items() if doc.get('status') not in (None,'PASS')}
    if failed: raise GenericWaveWriteContractError('upstream authority explicitly failed: '+repr(failed))
    if replay_pool.get('contract')!='generation4-multi-wave-policy-value-replay-pool-v1': raise GenericWaveWriteContractError('replay pool contract differs')
    trees=search.get('tree_snapshots',[]);requests=search.get('terminal_requests',[]);decisions=terminal.get('decisions',[]);records=fanout.get('records',[])
    if len(trees)!=len(tasks) or len(records)!=len(requests): raise GenericWaveWriteContractError('dynamic tree/path cardinality differs')
    if int(fanout.get('physical_candidate_count',-1))!=len(decisions): raise GenericWaveWriteContractError('dynamic physical candidate cardinality differs')
    if int(atomic_commit.get('wave_index',-1))!=wave_index or int(atomic_commit.get('native_backup_applied_count',-1))!=len(requests): raise GenericWaveWriteContractError('atomic commit cardinality differs')
    outputs=atomic_commit.get('output_snapshots_by_tree',{});task_trees={str(x['tree_id']) for x in tasks}
    if set(outputs)!=task_trees: raise GenericWaveWriteContractError('rewarded snapshot coverage differs')
    if int(coverage.get('next_wave_index',-1))!=wave_index+1 or str(wave_index) not in coverage.get('replay_by_wave',{}): raise GenericWaveWriteContractError('coverage/replay pointer differs')
    source_waves=sorted(int(x) for x in coverage.get('replay_by_wave',{}))
    if source_waves!=list(range(wave_index+1)): raise GenericWaveWriteContractError('multi-wave replay sequence is not contiguous')
    pool_waves=replay_pool.get('committed_wave_indices')
    if pool_waves is None: pool_waves=[int(x['wave_index']) for x in replay_pool.get('source_wave_replays',[])]
    pool_waves=sorted(set(int(x) for x in pool_waves))
    if pool_waves!=list(range(wave_index+1)): raise GenericWaveWriteContractError('replay pool wave count differs')
    tier_b_tasks=sum(str(x.get('root_tier','')).startswith('TIER_B') for x in tasks);tier_b_terminal=int(tier_b_qualification.get('feasible_action_count',0))
    if tier_b_tasks and tier_b_terminal==0 and tier_b_qualification.get('disposition')!='PHYSICALLY_EVALUATED_ZERO_HIT_BATCH_CONTINUE_COVERAGE': raise GenericWaveWriteContractError('Tier B zero-hit disposition absent')
    return {'contract':CONTRACT,'status':'PASS','wave_index':wave_index,'dynamic_tree_count':len(trees),'dynamic_physical_candidate_count':len(decisions),'dynamic_search_path_count':len(requests),'native_backup_count':len(requests),'rewarded_snapshot_count':len(outputs),'replay_source_wave_count':wave_index+1,'next_wave_index':wave_index+1,'tier_b_task_count':tier_b_tasks,'tier_b_zero_hit_batch':bool(tier_b_tasks and tier_b_terminal==0),'terminal_candidates_fabricated':False,'arbitrary_wave_write_contract_ready':True}

__all__=['CONTRACT','GenericWaveWriteContractError','qualify']
