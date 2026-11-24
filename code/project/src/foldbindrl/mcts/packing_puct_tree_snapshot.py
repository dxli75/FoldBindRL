"""Lossless content-addressed snapshots for concrete PackingPUCTTree objects."""
from __future__ import annotations
import hashlib
import math
import re
from typing import Any, Mapping, Sequence
from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.packing_puct_executor import PackingPUCTError, PackingPUCTTree, SearchAction, SearchNode
PACKING_PUCT_TREE_SNAPSHOT_CONTRACT = 'packing-puct-tree-snapshot-v1'
PACKING_PUCT_TREE_NODE_CONTRACT = 'packing-puct-tree-snapshot-node-v1'
_HEX64 = re.compile('^[0-9a-f]{64}$')

class PackingPUCTSnapshotError(ValueError):
    """Raised when a tree snapshot is incomplete or identity-inconsistent."""

def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()

def _hash(value: object, label: str, *, optional: bool=False) -> str | None:
    if value is None and optional:
        return None
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise PackingPUCTSnapshotError(f'{label} must be 64 lowercase hexadecimal characters')
    return result

def _text(value: object, label: str) -> str:
    result = str(value).strip()
    if not result:
        raise PackingPUCTSnapshotError(f'{label} must be non-empty')
    return result

def _count(value: object, label: str) -> int:
    if isinstance(value, bool):
        raise PackingPUCTSnapshotError(f'{label} must be a non-negative integer')
    result = int(value)
    if result < 0:
        raise PackingPUCTSnapshotError(f'{label} must be a non-negative integer')
    return result

def _finite(value: object, label: str) -> float:
    result = float(value)
    if not math.isfinite(result):
        raise PackingPUCTSnapshotError(f'{label} must be finite')
    return result

def _node_record(node: SearchNode) -> dict[str, Any]:
    action = None
    if node.action_from_parent is not None:
        action = {'position': int(node.action_from_parent.position), 'amino_acid': str(node.action_from_parent.amino_acid), 'prior': float(node.action_from_parent.prior), 'key': node.action_from_parent.key}
    core = {'contract': PACKING_PUCT_TREE_NODE_CONTRACT, 'node_id': node.node_id, 'parent_node_id': node.parent.node_id if node.parent is not None else None, 'action_from_parent': action, 'context_id': node.context_id, 'sequence': node.sequence, 'mutation_history': [list(value) for value in node.mutation_history], 'remaining_budget': int(node.remaining_budget), 'viable_packing_fingerprints': list(node.viable_packing_fingerprints), 'rotamer_assignments': [list(value) for value in node.rotamer_assignments], 'prior': float(node.prior), 'visits': int(node.visits), 'value_sum': float(node.value_sum), 'cached_value': node.cached_value, 'expanded': bool(node.expanded), 'terminal_compatible_packing_fingerprints': list(node.terminal_compatible_packing_fingerprints), 'child_action_keys': sorted(node.children)}
    if node.provider_rejected_actions:
        core['provider_rejected_actions'] = [[int(position), str(amino_acid)] for (position, amino_acid) in node.provider_rejected_actions]
    if node.packing_frontier_exhausted:
        core['packing_frontier_exhausted'] = True
    return {**core, 'node_record_fingerprint': _sha(core)}

def _snapshot_tree_identity_persistence_v1_legacy(*, tree: PackingPUCTTree, target_id: str, cycle_id: str, run_id: str, wave_index: int, search_workplan_sha256: str, checkpoint_sha256: str) -> dict[str, Any]:
    if isinstance(wave_index, bool) or wave_index < 0:
        raise PackingPUCTSnapshotError('wave_index must be a non-negative integer')
    if tree.root.node_id not in tree.nodes or tree.nodes[tree.root.node_id] is not tree.root:
        raise PackingPUCTSnapshotError('tree root is absent from node inventory')
    if len(tree.nodes) != len({node.node_id for node in tree.nodes.values()}):
        raise PackingPUCTSnapshotError('tree node identities are not unique')
    for (key, node) in tree.nodes.items():
        if key != node.node_id:
            raise PackingPUCTSnapshotError('tree node dictionary key differs from node identity')
        if node.parent is None and node is not tree.root:
            raise PackingPUCTSnapshotError('non-root tree node has no parent')
        for (action_key, child) in node.children.items():
            if child.parent is not node or child.action_from_parent is None or child.action_from_parent.key != action_key:
                raise PackingPUCTSnapshotError('tree child edge identity differs')
    records = [_node_record(tree.nodes[key]) for key in sorted(tree.nodes)]
    provider = getattr(tree, 'packing_provider', None)
    provider_id = str(provider.provider_id) if provider is not None else None
    counters = {'total_leaf_backup_count': _count(tree.total_leaf_backup_count, 'total backups'), 'neural_forward_backup_count': _count(tree.neural_forward_backup_count, 'neural backups'), 'inherited_terminal_fallback_backup_count': _count(tree.inherited_terminal_fallback_backup_count, 'fallback backups'), 'native_terminal_backup_count': _count(getattr(tree, 'native_terminal_backup_count', 0), 'native backups'), 'on_demand_request_count': _count(getattr(tree, 'on_demand_request_count', 0), 'on-demand requests'), 'on_demand_feasible_count': _count(getattr(tree, 'on_demand_feasible_count', 0), 'on-demand feasible'), 'on_demand_rejection_count': _count(getattr(tree, 'on_demand_rejection_count', 0), 'on-demand rejections')}
    if counters['neural_forward_backup_count'] + counters['inherited_terminal_fallback_backup_count'] > counters['total_leaf_backup_count']:
        raise PackingPUCTSnapshotError('bootstrap backup counter decomposition differs')
    core = {'contract': PACKING_PUCT_TREE_SNAPSHOT_CONTRACT, 'target_id': _text(target_id, 'target_id'), 'cycle_id': _text(cycle_id, 'cycle_id'), 'run_id': _text(run_id, 'run_id'), 'wave_index': int(wave_index), 'search_workplan_sha256': _hash(search_workplan_sha256, 'search workplan'), 'checkpoint_sha256': _hash(checkpoint_sha256, 'checkpoint'), 'task_id': _text(tree.task['task_id'], 'task_id'), 'root_id': _text(tree.task['root_id'], 'root_id'), 'context_id': tree.root.context_id, 'root_node_id': tree.root.node_id, 'maximum_branching': int(tree.maximum_branching), 'c_puct': float(tree.c_puct), 'packing_runtime_mode': 'ON_DEMAND' if getattr(tree, 'on_demand_mode', False) else 'PRECOMPUTED', 'packing_provider_id': provider_id, 'maximum_on_demand_proposals': int(getattr(tree, 'maximum_on_demand_proposals', tree.maximum_branching)), 'geometry_design_mask_sha256': getattr(tree, 'geometry_design_mask_sha256', None), 'geometry_designable_positions': None if getattr(tree, 'geometry_designable_positions', None) is None else list(tree.geometry_designable_positions), 'applied_terminal_event_ids': sorted((str(value) for value in getattr(tree, 'applied_terminal_event_ids', set()))), 'counters': counters, 'node_count': len(records), 'nodes': records}
    if provider_id is not None:
        geometry_fingerprint = getattr(getattr(tree, 'static_geometry', None), 'geometry_fingerprint', None)
        if geometry_fingerprint is None:
            raise PackingPUCTSnapshotError('on-demand tree snapshot lacks static geometry fingerprint')
        core['static_geometry_fingerprint'] = str(geometry_fingerprint)
    return {**core, 'snapshot_fingerprint': _sha(core)}

def _validated_document(document: Mapping[str, Any]) -> Mapping[str, Any]:
    if document.get('contract') != PACKING_PUCT_TREE_SNAPSHOT_CONTRACT:
        raise PackingPUCTSnapshotError('tree snapshot contract differs')
    fingerprint = _hash(document.get('snapshot_fingerprint'), 'snapshot fingerprint')
    core = {key: value for (key, value) in document.items() if key != 'snapshot_fingerprint'}
    if fingerprint != _sha(core):
        raise PackingPUCTSnapshotError('tree snapshot fingerprint differs')
    rows = document.get('nodes')
    if not isinstance(rows, list) or int(document.get('node_count', -1)) != len(rows) or (not rows):
        raise PackingPUCTSnapshotError('tree snapshot node inventory differs')
    return document

def _restore_tree_identity_persistence_v1_legacy(document: Mapping[str, Any], *, task: Mapping[str, Any], root_record: Mapping[str, Any], verified_context: Mapping[str, Any], expected_search_workplan_sha256: str, expected_checkpoint_sha256: str, packing_provider: Any | None=None, static_geometry: Any | None=None) -> PackingPUCTTree:
    value = _validated_document(document)
    if value['search_workplan_sha256'] != _hash(expected_search_workplan_sha256, 'expected workplan') or value['checkpoint_sha256'] != _hash(expected_checkpoint_sha256, 'expected checkpoint'):
        raise PackingPUCTSnapshotError('tree snapshot workplan/checkpoint binding differs')
    if str(task.get('task_id')) != value['task_id'] or str(task.get('root_id')) != value['root_id']:
        raise PackingPUCTSnapshotError('tree snapshot task identity differs')
    on_demand = value['packing_runtime_mode'] == 'ON_DEMAND'
    if on_demand:
        if packing_provider is None or static_geometry is None:
            raise PackingPUCTSnapshotError('on-demand tree restoration requires physical provider')
        if str(packing_provider.provider_id) != value['packing_provider_id']:
            raise PackingPUCTSnapshotError('tree snapshot packing provider identity differs')
        snapshot_geometry_fingerprint = value.get('static_geometry_fingerprint')
        if snapshot_geometry_fingerprint is not None:
            observed_geometry_fingerprint = getattr(static_geometry, 'geometry_fingerprint', None)
            if str(observed_geometry_fingerprint) != str(snapshot_geometry_fingerprint):
                raise PackingPUCTSnapshotError('tree snapshot static geometry binding differs')
    elif packing_provider is not None or value.get('packing_provider_id') is not None:
        raise PackingPUCTSnapshotError('precomputed snapshot cannot bind an on-demand provider')
    tree = PackingPUCTTree(task=task, root_record=root_record, verified_context=verified_context, maximum_branching=int(value['maximum_branching']), c_puct=_finite(value['c_puct'], 'c_puct'), packing_provider=packing_provider, static_geometry=static_geometry, maximum_on_demand_proposals=int(value['maximum_on_demand_proposals']), geometry_designable_positions=None if value.get('geometry_designable_positions') is None else tuple((int(item) for item in value['geometry_designable_positions'])), geometry_design_mask_sha256=value.get('geometry_design_mask_sha256'))
    nodes: dict[str, SearchNode] = {}
    rows_by_id: dict[str, Mapping[str, Any]] = {}
    for row in value['nodes']:
        if not isinstance(row, Mapping) or row.get('contract') != PACKING_PUCT_TREE_NODE_CONTRACT:
            raise PackingPUCTSnapshotError('tree snapshot node contract differs')
        row_core = {key: item for (key, item) in row.items() if key != 'node_record_fingerprint'}
        if row.get('node_record_fingerprint') != _sha(row_core):
            raise PackingPUCTSnapshotError('tree snapshot node fingerprint differs')
        cached = row.get('cached_value')
        node = SearchNode(context_id=str(row['context_id']), sequence=str(row['sequence']), mutation_history=tuple((tuple(item) for item in row['mutation_history'])), remaining_budget=int(row['remaining_budget']), viable_packing_fingerprints=tuple(row['viable_packing_fingerprints']), rotamer_assignments=tuple((tuple(item) for item in row['rotamer_assignments'])), prior=_finite(row['prior'], 'node prior'), visits=_count(row['visits'], 'node visits'), value_sum=_finite(row['value_sum'], 'node value sum'), cached_value=None if cached is None else _finite(cached, 'cached value'), expanded=bool(row['expanded']), terminal_compatible_packing_fingerprints=tuple(row['terminal_compatible_packing_fingerprints']), provider_rejected_actions=tuple(((int(item[0]), str(item[1])) for item in row.get('provider_rejected_actions', []))), packing_frontier_exhausted=bool(row.get('packing_frontier_exhausted', False)))
        node_id = _hash(row.get('node_id'), 'node id')
        if node.node_id != node_id or node_id in nodes:
            raise PackingPUCTSnapshotError('restored node identity differs or is duplicated')
        nodes[node_id] = node
        rows_by_id[node_id] = row
    root_node_id = _hash(value.get('root_node_id'), 'root node id')
    if root_node_id not in nodes:
        raise PackingPUCTSnapshotError('snapshot root node is absent')
    for (node_id, row) in rows_by_id.items():
        parent_id = row.get('parent_node_id')
        action_value = row.get('action_from_parent')
        node = nodes[node_id]
        if parent_id is None:
            if node_id != root_node_id or action_value is not None:
                raise PackingPUCTSnapshotError('snapshot root edge identity differs')
            continue
        parent_key = _hash(parent_id, 'parent node id')
        if parent_key not in nodes or not isinstance(action_value, Mapping):
            raise PackingPUCTSnapshotError('snapshot parent/action edge is incomplete')
        action = SearchAction(int(action_value['position']), str(action_value['amino_acid']), _finite(action_value['prior'], 'action prior'))
        if action.key != action_value.get('key'):
            raise PackingPUCTSnapshotError('snapshot action key differs')
        parent = nodes[parent_key]
        if action.key in parent.children:
            raise PackingPUCTSnapshotError('snapshot parent has duplicate action edges')
        node.parent = parent
        node.action_from_parent = action
        parent.children[action.key] = node
    for (node_id, row) in rows_by_id.items():
        if sorted(nodes[node_id].children) != sorted(row.get('child_action_keys', [])):
            raise PackingPUCTSnapshotError('snapshot child action inventory differs')
    reachable: set[str] = set()
    pending = [nodes[root_node_id]]
    while pending:
        node = pending.pop()
        if node.node_id in reachable:
            raise PackingPUCTSnapshotError('restored tree contains a cycle')
        reachable.add(node.node_id)
        pending.extend(node.children.values())
    if reachable != set(nodes):
        raise PackingPUCTSnapshotError('restored tree contains unreachable nodes')
    counters = value['counters']
    tree.root = nodes[root_node_id]
    tree.nodes = nodes
    tree.total_leaf_backup_count = _count(counters['total_leaf_backup_count'], 'total backups')
    tree.neural_forward_backup_count = _count(counters['neural_forward_backup_count'], 'neural backups')
    tree.inherited_terminal_fallback_backup_count = _count(counters['inherited_terminal_fallback_backup_count'], 'fallback backups')
    tree.native_terminal_backup_count = _count(counters['native_terminal_backup_count'], 'native backups')
    tree.on_demand_request_count = _count(counters['on_demand_request_count'], 'requests')
    tree.on_demand_feasible_count = _count(counters['on_demand_feasible_count'], 'feasible')
    tree.on_demand_rejection_count = _count(counters['on_demand_rejection_count'], 'rejections')
    event_ids = {_hash(item, 'terminal event id') for item in value['applied_terminal_event_ids']}
    if len(event_ids) != len(value['applied_terminal_event_ids']):
        raise PackingPUCTSnapshotError('snapshot applied terminal event ids are duplicated')
    tree.applied_terminal_event_ids = event_ids
    reproduced_snapshot = snapshot_tree(tree=tree, target_id=value['target_id'], cycle_id=value['cycle_id'], run_id=value['run_id'], wave_index=int(value['wave_index']), search_workplan_sha256=value['search_workplan_sha256'], checkpoint_sha256=value['checkpoint_sha256'])
    if 'static_geometry_fingerprint' not in value:
        reproduced_core = {key: item for (key, item) in reproduced_snapshot.items() if key not in ('snapshot_fingerprint', 'static_geometry_fingerprint')}
        reproduced_fingerprint = _sha(reproduced_core)
    else:
        reproduced_fingerprint = reproduced_snapshot['snapshot_fingerprint']
    if reproduced_fingerprint != value['snapshot_fingerprint']:
        raise PackingPUCTSnapshotError('restored tree does not reproduce snapshot fingerprint')
    return tree

def snapshot_tree(*args, **kwargs):
    import hashlib as _identity_hashlib
    import json as _identity_json
    tree = kwargs.get('tree') if 'tree' in kwargs else args[0]
    tree_id = str(tree.task.get('tree_id', ''))
    source_context_id = str(tree.root_record.get('source_context_id', ''))
    if not tree_id or not source_context_id:
        import inspect as _identity_inspect
        if any((frame.function == '_restore_tree_identity_persistence_v1_legacy' for frame in _identity_inspect.stack()[1:4])):
            return _snapshot_tree_identity_persistence_v1_legacy(*args, **kwargs)
        raise PackingPUCTSnapshotError('snapshot root/tree/source identity is incomplete')
    document = _snapshot_tree_identity_persistence_v1_legacy(*args, **kwargs)
    document['tree_id'] = tree_id
    document['source_context_id'] = source_context_id
    document['applied_terminal_event_ids'] = sorted(set(map(str, getattr(tree, 'applied_terminal_event_ids', ()))))
    document.pop('snapshot_fingerprint', None)
    canonical = _identity_json.dumps(document, sort_keys=True, separators=(',', ':'))
    document['snapshot_fingerprint'] = _identity_hashlib.sha256(canonical.encode()).hexdigest()
    return document

def restore_tree(document, *args, **kwargs):
    tree = _restore_tree_identity_persistence_v1_legacy(document, *args, **kwargs)
    tree_id = str(document.get('tree_id', ''))
    source_context_id = str(document.get('source_context_id', ''))
    if tree_id or source_context_id:
        if not tree_id or not source_context_id:
            raise PackingPUCTSnapshotError('snapshot identity fields are partially present')
        existing_tree_id = str(tree.task.get('tree_id', ''))
        existing_source = str(tree.root_record.get('source_context_id', ''))
        if existing_tree_id and existing_tree_id != tree_id:
            raise PackingPUCTSnapshotError('snapshot tree identity differs')
        if existing_source and existing_source != source_context_id:
            raise PackingPUCTSnapshotError('snapshot source context identity differs')
        tree.task['tree_id'] = tree_id
        tree.root_record['source_context_id'] = source_context_id
    tree.applied_terminal_event_ids = sorted(set(map(str, document.get('applied_terminal_event_ids', ()))))
    return tree
__all__ = ['PACKING_PUCT_TREE_NODE_CONTRACT', 'PACKING_PUCT_TREE_SNAPSHOT_CONTRACT', 'PackingPUCTSnapshotError', 'restore_tree', 'snapshot_tree']
