"""Pinned paths shared by the recovered generation/evaluation scripts."""
import json
import os
from pathlib import Path

PACKAGE=Path(__file__).resolve().parent
RUN=Path(os.environ['EXPANSION_ROOT']).resolve()
D=json.loads((RUN/'RUN.json').read_text())
PROJECT=Path(D['project'])
CONFIG=RUN/'runtime_config.json'
CFG=json.loads(CONFIG.read_text())
TOTAL=len(D['root_ids'])*len(D['attempt_indices'])*len(D['models'])
MODEL_NAMES=tuple(D['models'])
