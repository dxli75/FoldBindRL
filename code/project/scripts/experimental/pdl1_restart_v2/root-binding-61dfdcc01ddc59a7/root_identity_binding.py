"""Distinguish non-repeating source roots from per-cycle runtime aliases."""
def bind_roots(window,tasks,cycle_id):
    if len(window)!=32 or len(set(window))!=32 or len(tasks)!=32:
        raise ValueError('Expected 32 unique source roots and tasks')
    mapping={};sources=[]
    for task in tasks:
        if task.get('cycle_id')!=cycle_id:raise ValueError('Task cycle differs')
        runtime=task['root_id'];source=task.get('source_root_id')
        if not runtime or runtime in mapping or source not in window:
            raise ValueError('Runtime/source root mapping differs')
        mapping[runtime]=source;sources.append(source)
    if len(set(sources))!=32 or set(sources)!=set(window):raise ValueError('Source coverage differs')
    return mapping
