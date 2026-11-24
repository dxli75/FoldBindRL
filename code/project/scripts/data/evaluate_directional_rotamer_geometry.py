#!/usr/bin/env python3
"""Evaluate directional chemical geometry for deep-screen rotamer candidates."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.rotamer_library.deep_aggregate import DEEP_AGGREGATE_CONTRACT
from foldbindrl.rotamer_library.directional_geometry import (
    DirectionalGeometryCollectionBuilder,
    DirectionalGeometryError,
    DirectionalGeometryStore,
    receptor_aromatic_normals,
)
from foldbindrl.rotamer_library.screen_workplan import RotamerScreenWorkplanReader
from foldbindrl.rotamer_library.sentinel_aggregate import load_complete_shards


def _load_deep(source: Path):
    path = source.resolve()
    if not path.is_file() or sha256_file(path) != path.stem:
        raise DirectionalGeometryError("deep aggregate is absent or not content addressed")
    try:
        document = json.loads(path.read_bytes())
    except json.JSONDecodeError as error:
        raise DirectionalGeometryError("deep aggregate is not valid JSON") from error
    if document.get("contract") != DEEP_AGGREGATE_CONTRACT:
        raise DirectionalGeometryError("unsupported deep aggregate contract")
    return path, document


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--deep-aggregate", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--shard-root", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--minimum-interaction-positions", default=1, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        deep_path, deep = _load_deep(args.deep_aggregate)
        workplan_path, workplan = RotamerScreenWorkplanReader().load(args.workplan)
        expected_shard_root = (
            project / "cache" / "rotamer_screen_shards" / workplan_path.stem
        )
        if args.shard_root.resolve() != expected_shard_root:
            raise DirectionalGeometryError("shard root differs from deep workplan root")
        shards = load_complete_shards(expected_shard_root, workplan)
        field_root = (project / "cache" / "interaction_fields").resolve()
        field_path = args.field_artifact.resolve()
        if field_path.parent != field_root:
            raise DirectionalGeometryError("field artifact must be in cache/interaction_fields")
        field = FieldCache(field_root).load(field_path.stem)
        receptor = args.receptor.resolve()
        receptor_sha = sha256_file(receptor)
        if receptor_sha != field.receptor_sha256:
            raise DirectionalGeometryError("receptor SHA256 differs from interaction field")
        document = DirectionalGeometryCollectionBuilder().build(
            deep_aggregate=deep,
            deep_aggregate_sha256=deep_path.stem,
            workplan=workplan,
            workplan_sha256=workplan_path.stem,
            shards=shards,
            field=field,
            field_sha256=field.artifact_sha256,
            receptor_sha256=receptor_sha,
            target_aromatic_normals=receptor_aromatic_normals(receptor),
            minimum_interaction_positions=args.minimum_interaction_positions,
        )
        stored_path = artifact_sha = None
        roundtrip = False
        if args.write:
            stored_path, artifact_sha = DirectionalGeometryStore(project).write(document)
            roundtrip = stored_path.read_bytes() == canonical(document)
            if not roundtrip:
                raise DirectionalGeometryError("directional artifact failed semantic roundtrip")
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": document["target_id"],
            "source_shard_count": document["source_shard_count"],
            "source_selected_context_count": document["source_selected_context_count"],
            "coarse_pass_candidate_input_count": document["coarse_pass_candidate_input_count"],
            "evaluation_status_counts": document["evaluation_status_counts"],
            "interaction_ready_candidate_count": document["interaction_ready_candidate_count"],
            "interaction_ready_context_count": document["interaction_ready_context_count"],
            "interaction_ready_scaffold_count": document["interaction_ready_scaffold_count"],
            "interaction_kind_counts": document["interaction_kind_counts"],
            "selected_context_count": document["selection"]["selected_context_count"],
            "top_context": document["selected"][0] if document["selected"] else None,
            "score_semantics": document["score_semantics"],
            "directional_interaction_geometry_status": document[
                "directional_interaction_geometry_status"
            ],
            "simultaneous_sidechain_packing_status": document[
                "simultaneous_sidechain_packing_status"
            ],
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
            "written": args.write,
        }, sort_keys=True))
        return 0
    except (DirectionalGeometryError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
