#!/usr/bin/env python3
from __future__ import annotations

import argparse
from pathlib import Path


REPLACEMENTS = (
    (
        '            if request_id in request_ids or node_id in node_ids or key in keys:\n'
        '                raise ResumableSearchWaveError(\n'
        '                    "terminal candidate ledger received an already-issued candidate"\n'
        '                )\n',
        '            if request_id in request_ids or node_id in node_ids:\n'
        '                raise ResumableSearchWaveError(\n'
        '                    "terminal candidate ledger received an already-issued search path"\n'
        '                )\n',
    ),
    (
        '        if node.node_id in ledger.issued_node_ids \\\n'
        '                or context_sequence_key in ledger.issued_context_sequence_keys:\n'
        '            continue\n',
        '        if node.node_id in ledger.issued_node_ids:\n'
        '            continue\n',
    ),
    (
        '    selected_context_sequence_keys = set(ledger.issued_context_sequence_keys)\n',
        '',
    ),
    (
        '                if request_id in selected_request_ids \\\n'
        '                        or context_sequence_key in selected_context_sequence_keys:\n'
        '                    continue\n'
        '                selected.append(candidate)\n'
        '                selected_request_ids.add(request_id)\n'
        '                selected_context_sequence_keys.add(context_sequence_key)\n',
        '                if request_id in selected_request_ids:\n'
        '                    continue\n'
        '                selected.append(candidate)\n'
        '                selected_request_ids.add(request_id)\n',
    ),
    (
        '    if len({value["request_id"] for value in selected}) != len(selected) \\\n'
        '            or len({value["context_sequence_key"] for value in selected}) != len(selected):\n'
        '        raise ResumableSearchWaveError("fresh terminal candidate identity collision")\n',
        '    if len({value["request_id"] for value in selected}) != len(selected) \\\n'
        '            or len({value["node_id"] for value in selected}) != len(selected):\n'
        '        raise ResumableSearchWaveError("fresh terminal search-path identity collision")\n',
    ),
)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()
    path = args.project.resolve() / "src/foldbindrl/mcts/resumable_search_wave.py"
    text = path.read_text(encoding="utf-8")
    changed = 0
    for old, new in REPLACEMENTS:
        if new in text:
            continue
        if text.count(old) != 1:
            raise RuntimeError("resumable search semantic patch anchor differs")
        text = text.replace(old, new)
        changed += 1
    path.write_text(text, encoding="utf-8")
    if "context_sequence_key in selected_context_sequence_keys" in text:
        raise RuntimeError("physical identity still suppresses a distinct search path")
    print(f"patched_resumable_search_path_identity={changed}")


if __name__ == "__main__":
    main()
