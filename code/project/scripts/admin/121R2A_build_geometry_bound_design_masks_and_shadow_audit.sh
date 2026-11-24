#!/usr/bin/env bash
set -u

PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
TMP_ROOT=${TMP_ROOT:-/tmp/a_x}
STAGE=121R2A
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
LOG="$TMP_ROOT/${STAGE}_build_geometry_bound_design_masks_and_shadow_audit.log"
REPORT="$TMP_ROOT/foldbindrl_stage121r2a_$(date -u +%Y%m%dT%H%M%SZ)_$$"
TARGET="$PROJECT/scripts/data/build_geometry_bound_design_masks.py"
BACKUP="$REPORT/backup"

mkdir -p "$TMP_ROOT" "$REPORT" "$BACKUP"
exec > >(tee "$LOG") 2>&1

fail() {
  rc=$1
  reason=$2
  rollback=false
  if [ -f "$BACKUP/build_geometry_bound_design_masks.py" ]; then
    cp "$BACKUP/build_geometry_bound_design_masks.py" "$TARGET"
    rollback=true
  elif [ -f "$TARGET" ]; then
    rm -f "$TARGET"
    rollback=true
  fi
  {
    echo "STAGE_121R2A_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "ROLLBACK_APPLIED=$rollback"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "PRODUCTION_MCTS_WIRED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

[ -f "$PROJECT/pyproject.toml" ] || fail 124 "PROJECT_INVALID"
[ -x "$PYTHON" ] || fail 124 "PYTHON_INVALID"
mkdir -p "$(dirname "$TARGET")"
[ ! -f "$TARGET" ] || cp "$TARGET" "$BACKUP/build_geometry_bound_design_masks.py"

cat > "$TARGET" <<'PY'
#!/usr/bin/env python3
"""Build a read-only geometry-bound design mask shadow artifact.

The classifier deliberately uses only initial receptor/scaffold-pose geometry.
It never consumes terminal ESMFold, Boltz2, reward or AF3 information.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
from collections import Counter
from pathlib import Path

from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

CONTRACT = "geometry-bound-design-position-mask-collection-v1"
ROW_CONTRACT = "geometry-bound-design-position-mask-row-v1"


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()


def fingerprint(value):
    return hashlib.sha256(canonical(value)).hexdigest()


def distance(a, b):
    return math.sqrt(sum((float(x) - float(y)) ** 2 for x, y in zip(a, b)))


def sub(a, b):
    return tuple(float(x) - float(y) for x, y in zip(a, b))


def add(a, b):
    return tuple(float(x) + float(y) for x, y in zip(a, b))


def scale(a, k):
    return tuple(float(x) * float(k) for x in a)


def norm(a):
    return math.sqrt(sum(float(x) ** 2 for x in a))


def unit(a):
    length = norm(a)
    return tuple(float(x) / length for x in a) if length > 1e-10 else (0.0, 0.0, 0.0)


def cross(a, b):
    return (
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    )


def pseudo_cb(n, ca, c):
    # Standard tetrahedral pseudo-CB construction from backbone N/CA/C.
    b = unit(sub(n, ca))
    d = unit(sub(c, ca))
    a = unit(cross(b, d))
    direction = add(add(scale(b, -0.58273431), scale(d, -0.56802827)), scale(a, 0.54067466))
    return add(ca, scale(unit(direction), 1.53))


def nearest(point, points):
    return min(distance(point, value) for value in points)


def classify(*, ca_distance, pcb_distance, anchor_distance, neighbor_count, args):
    facing_margin = ca_distance - pcb_distance
    interface_geometry = (
        pcb_distance <= args.design_receptor_distance
        and anchor_distance <= args.design_anchor_distance
        and facing_margin >= args.minimum_facing_margin
        and neighbor_count <= args.maximum_design_neighbors
    )
    if interface_geometry:
        return "DESIGNABLE_INTERFACE", "ATOM_PROXIMAL_ANCHOR_REACHABLE_OUTWARD_FACING"
    if pcb_distance <= args.repack_receptor_distance or anchor_distance <= args.repack_anchor_distance:
        return "REPACK_ONLY", "NEAR_INTERFACE_BUT_NOT_DESIGN_QUALIFIED"
    return "FROZEN", "OUTSIDE_INTERFACE_GEOMETRY"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--output-root", required=True, type=Path)
    parser.add_argument("--csv-output", required=True, type=Path)
    parser.add_argument("--design-receptor-distance", type=float, default=10.0)
    parser.add_argument("--design-anchor-distance", type=float, default=12.0)
    parser.add_argument("--repack-receptor-distance", type=float, default=14.0)
    parser.add_argument("--repack-anchor-distance", type=float, default=15.0)
    parser.add_argument("--minimum-facing-margin", type=float, default=-0.25)
    parser.add_argument("--neighbor-radius", type=float, default=10.0)
    parser.add_argument("--maximum-design-neighbors", type=int, default=20)
    args = parser.parse_args()

    context_doc = json.loads(args.context_artifact.read_text(encoding="utf-8"))
    contexts = context_doc.get("contexts")
    if not isinstance(contexts, list) or not contexts:
        raise RuntimeError("context inventory is absent")
    resolver = StaticGeometryResolver(
        project_root=args.project_root,
        context_artifact=args.context_artifact,
        field_artifact=args.field_artifact,
        scaffold_root=args.scaffold_root,
        receptor_path=args.receptor,
    )
    rows = []
    records = []
    counts = Counter()
    contexts_with_design = 0
    for item in contexts:
        context_id = str(item["context_id"])
        bundle = resolver.resolve_bundle(context_id)
        receptor_xyz = [atom.xyz for atom in bundle.context.receptor_atoms]
        anchor_xyz = [anchor.xyz for anchor in bundle.context.target_anchors]
        ca_xyz = [frame.ca_xyz for frame in bundle.context.scaffold_backbone]
        position_rows = []
        for frame in bundle.context.scaffold_backbone:
            pcb = pseudo_cb(frame.n_xyz, frame.ca_xyz, frame.c_xyz)
            ca_receptor = nearest(frame.ca_xyz, receptor_xyz)
            pcb_receptor = nearest(pcb, receptor_xyz)
            anchor = nearest(pcb, anchor_xyz)
            neighbors = sum(
                1 for other_index, other in enumerate(ca_xyz)
                if other_index != frame.position and distance(frame.ca_xyz, other) <= args.neighbor_radius
            )
            position_class, reason = classify(
                ca_distance=ca_receptor,
                pcb_distance=pcb_receptor,
                anchor_distance=anchor,
                neighbor_count=neighbors,
                args=args,
            )
            counts[position_class] += 1
            row = {
                "contract": ROW_CONTRACT,
                "context_id": context_id,
                "scaffold_id": bundle.context.scaffold_id,
                "pose_id": bundle.context.pose_id,
                "position": frame.position,
                "residue_label": frame.residue_label,
                "ca_receptor_distance_angstrom": round(ca_receptor, 6),
                "pseudo_cb_receptor_distance_angstrom": round(pcb_receptor, 6),
                "pseudo_cb_anchor_distance_angstrom": round(anchor, 6),
                "pseudo_cb_facing_margin_angstrom": round(ca_receptor - pcb_receptor, 6),
                "ca_neighbor_count_10a": neighbors,
                "position_class": position_class,
                "designable": position_class == "DESIGNABLE_INTERFACE",
                "repack_only": position_class == "REPACK_ONLY",
                "frozen": position_class == "FROZEN",
                "classification_reason": reason,
            }
            rows.append(row)
            position_rows.append(row)
        designable = [row["position"] for row in position_rows if row["designable"]]
        repack = [row["position"] for row in position_rows if row["repack_only"]]
        frozen = [row["position"] for row in position_rows if row["frozen"]]
        contexts_with_design += bool(designable)
        record_body = {
            "context_id": context_id,
            "scaffold_id": bundle.context.scaffold_id,
            "pose_id": bundle.context.pose_id,
            "sequence_length": len(position_rows),
            "designable_interface_positions": designable,
            "repack_only_positions": repack,
            "frozen_positions": frozen,
        }
        record_body["mask_fingerprint"] = fingerprint(record_body)
        records.append(record_body)

    thresholds = {
        "design_receptor_distance_angstrom": args.design_receptor_distance,
        "design_anchor_distance_angstrom": args.design_anchor_distance,
        "repack_receptor_distance_angstrom": args.repack_receptor_distance,
        "repack_anchor_distance_angstrom": args.repack_anchor_distance,
        "minimum_facing_margin_angstrom": args.minimum_facing_margin,
        "neighbor_radius_angstrom": args.neighbor_radius,
        "maximum_design_neighbors": args.maximum_design_neighbors,
    }
    document = {
        "contract": CONTRACT,
        "status": "PASS",
        "target_id": str(context_doc.get("target_id")),
        "source_context_artifact_sha256": args.context_artifact.stem,
        "source_field_artifact_sha256": args.field_artifact.stem,
        "classification_mode": "INITIAL_GEOMETRY_ONLY_SHADOW",
        "terminal_information_used": False,
        "production_mcts_wired": False,
        "thresholds": thresholds,
        "context_count": len(records),
        "residue_record_count": len(rows),
        "contexts_with_designable_positions": contexts_with_design,
        "position_class_counts": dict(sorted(counts.items())),
        "records": records,
    }
    artifact_sha = fingerprint(document)
    document["artifact_sha256"] = artifact_sha
    args.output_root.mkdir(parents=True, exist_ok=True)
    artifact_path = args.output_root / f"{artifact_sha}.json"
    artifact_path.write_text(json.dumps(document, sort_keys=True, separators=(",", ":")), encoding="utf-8")
    args.csv_output.parent.mkdir(parents=True, exist_ok=True)
    with args.csv_output.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    result = {
        "status": "PASS",
        "artifact_sha256": artifact_sha,
        "artifact_path": str(artifact_path),
        "csv_path": str(args.csv_output),
        "context_count": len(records),
        "residue_record_count": len(rows),
        "contexts_with_designable_positions": contexts_with_design,
        "position_class_counts": dict(sorted(counts.items())),
        "production_mcts_wired": False,
        "model_and_checkpoint_changed": False,
    }
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
PY

chmod 750 "$TARGET"

CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"
RECEPTOR="$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"
RESULT="$TMP_ROOT/${STAGE}_geometry_bound_design_masks.json"
STDERR="$TMP_ROOT/${STAGE}_geometry_bound_design_masks.stderr"
CSV="$PROJECT/runs/data_processing/pdl1_generic_v1/generation4_geometry_masks.csv"

"$PYTHON" -m py_compile "$TARGET" || fail 124 "SYNTAX_FAILED"

set +e
PYTHONPATH="$PROJECT/src" "$PYTHON" "$TARGET" \
  --project-root "$PROJECT" \
  --context-artifact "$CONTEXT" \
  --field-artifact "$FIELD" \
  --scaffold-root "$SCAFFOLD_ROOT" \
  --receptor "$RECEPTOR" \
  --output-root "$PROJECT/cache/geometry_bound_design_position_masks" \
  --csv-output "$CSV" \
  > "$RESULT" 2> "$STDERR"
RUN_RC=$?
set -e
[ "$RUN_RC" -eq 0 ] || fail 124 "MASK_BUILD_FAILED"

set +e
AUDIT_OUTPUT=$("$PYTHON" - "$RESULT" <<'PY'
import json, pathlib, sys
r=json.loads(pathlib.Path(sys.argv[1]).read_text())
assert r["status"] == "PASS"
assert r["context_count"] == 512, r["context_count"]
assert r["residue_record_count"] > 0
assert r["contexts_with_designable_positions"] > 0
assert r["position_class_counts"].get("DESIGNABLE_INTERFACE", 0) > 0
assert r["position_class_counts"].get("FROZEN", 0) > 0
assert r["production_mcts_wired"] is False
assert r["model_and_checkpoint_changed"] is False
print("GEOMETRY_BOUND_MASK_SHADOW_AUDIT=PASS")
PY
)
AUDIT_RC=$?
set -e
[ "$AUDIT_RC" -eq 0 ] || fail 124 "SHADOW_AUDIT_FAILED"
echo "$AUDIT_OUTPUT"

"$PYTHON" - "$RESULT" "$SUMMARY" "$REPORT" "$LOG" <<'PY'
import json, pathlib, sys
r=json.loads(pathlib.Path(sys.argv[1]).read_text())
lines=[
"STAGE_121R2A_STATUS=PASS",
"GEOMETRY_BOUND_DESIGN_MASK_READY=true",
"INITIAL_POSE_CONTEXT_COUNT="+str(r["context_count"]),
"RESIDUE_RECORD_COUNT="+str(r["residue_record_count"]),
"CONTEXTS_WITH_DESIGNABLE_POSITIONS="+str(r["contexts_with_designable_positions"]),
"POSITION_CLASS_COUNTS="+json.dumps(r["position_class_counts"], sort_keys=True, separators=(",",":")),
"CLASSIFICATION_MODE=INITIAL_GEOMETRY_ONLY_SHADOW",
"TERMINAL_INFORMATION_USED=false",
"PRODUCTION_MCTS_WIRED=false",
"MODEL_AND_CHECKPOINT_CHANGED=false",
"TRAINING_RESUMED=false",
"NEXT_STAGE=121R2B_AUDIT_AND_WIRE_GEOMETRY_MASK_INTO_FRESH_PUCT",
"ARTIFACT="+r["artifact_path"],
"ARTIFACT_SHA256="+r["artifact_sha256"],
"CSV="+r["csv_path"],
"RESULT="+sys.argv[1],
"REPORT="+sys.argv[3],
"LOG="+sys.argv[4],
]
pathlib.Path(sys.argv[2]).write_text("\n".join(lines)+"\n")
PY

cat "$SUMMARY"
exit 0
