#!/usr/bin/env python3
"""Resolve real Stage 03 contexts into the Stage 117F1 run-scoped runtime."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

from foldbindrl.runtime import StaticGeometryRuntime
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def _load(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError("artifact must contain one JSON object")
    return value


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", type=Path)
    parser.add_argument("--context-limit", default=0, type=int)
    args = parser.parse_args(argv)
    try:
        verified = _load(args.verified_context_artifact.resolve())
        context_ids = [str(value["context_id"]) for value in verified["contexts"]]
        if args.context_limit < 0:
            raise ValueError("context limit must be non-negative")
        if args.context_limit:
            context_ids = context_ids[:args.context_limit]
        resolver = StaticGeometryResolver(
            project_root=args.project_root,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        with StaticGeometryRuntime("stage117f2-real-smoke") as runtime:
            values = resolver.populate(runtime, context_ids)
            bundles = [resolver.resolve_bundle(value.context_id) for value in values]
            fingerprints = [value.geometry_fingerprint for value in values]
            result = {
                "status": "PASS",
                "resolver_contract": resolver.contract,
                "requested_context_count": len(context_ids),
                "resolved_context_count": len(values),
                "runtime_resident_context_count": len(runtime.contexts),
                "unique_geometry_fingerprint_count": len(set(fingerprints)),
                "scaffold_count": len({value.scaffold_id for value in values}),
                "receptor_heavy_atom_count": len(values[0].receptor_atoms),
                "target_anchor_count": len(values[0].target_anchors),
                "scaffold_residue_count_minimum": min(len(value.scaffold_backbone) for value in values),
                "scaffold_residue_count_maximum": max(len(value.scaffold_backbone) for value in values),
                "scaffold_backbone_heavy_atom_count_minimum": min(
                    len(value.scaffold_backbone_atoms) for value in bundles
                ),
                "scaffold_backbone_heavy_atom_count_maximum": max(
                    len(value.scaffold_backbone_atoms) for value in bundles
                ),
                "collection_fingerprint": hashlib.sha256(
                    ("\n".join(sorted(fingerprints)) + "\n").encode()
                ).hexdigest(),
                "production_mcts_wired": False,
                "packing_action_mask_behavior_changed": False,
            }
        print(json.dumps(result, ensure_ascii=False, sort_keys=True))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, ensure_ascii=False))
        return 1


if __name__ == "__main__":
    sys.exit(main())
