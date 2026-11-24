"""Fail-closed output isolation for the restart trainer."""
from pathlib import Path

def validate_scope(project, run_root, output_paths):
    project = Path(project).resolve()
    root = Path(run_root).resolve()
    # A dedicated restart child is required, not the original project/cache.
    allowed = project / 'runs' / 'pdl1_restart_v2'
    root.relative_to(allowed)
    if root == allowed:
        raise ValueError('A unique restart run subdirectory is required')
    for path in output_paths:
        resolved = Path(path).resolve()
        resolved.relative_to(root)
        if resolved == root:
            raise ValueError('Output must be a file inside the run directory')
    return root
