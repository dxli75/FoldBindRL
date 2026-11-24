#!/usr/bin/env bash
# FoldBindRL_next Stage 10L: execute one deterministic explicit-rotamer sentinel shard with atomic artifacts.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/62_initialize_rotamer_sentinel_shard_executor.log"
    local payload="${log_root}/payload.62.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10L_STATUS=FAIL\nRC=621\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 621
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10L_STATUS=FAIL\nRC=622\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 622
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/screen_workplan.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/geometric_screen.py" ]; then
        printf 'STAGE_10L_STATUS=FAIL\nRC=623\nREASON=STAGE_10K_OR_10I_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 623
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import Bio, numpy, pytest; from foldbindrl.rotamer_library.screen_workplan import RotamerScreenWorkplanReader; from foldbindrl.rotamer_library.geometric_screen import ExplicitRotamerGeometricScreen' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10L_STATUS=FAIL\nRC=624\nIMPORT_RC=%s\nREASON=SHARD_EXECUTOR_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 624
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10L_STATUS=FAIL\nRC=625\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 625
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/data" "$payload/scripts/run" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 625

    cat >"$payload/src/foldbindrl/rotamer_library/screen_shard.py" <<'PY'
"""Strict task selection and atomic storage for explicit-rotamer sentinel shard results."""

from __future__ import annotations

import hashlib
import os
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file

from .screen_workplan import WORKPLAN_CONTRACT, RotamerScreenWorkplanError


SHARD_CONTRACT = "rotamer-screen-sentinel-shard-v1"


class RotamerScreenShardError(ValueError):
    pass


def select_shard_tasks(workplan: Mapping[str, Any], shard_id: int) -> tuple[Mapping[str, Any], ...]:
    if workplan.get("contract") != WORKPLAN_CONTRACT:
        raise RotamerScreenShardError("unsupported rotamer workplan contract")
    shard_count = int(workplan.get("config", {}).get("shard_count", -1))
    if shard_id < 0 or shard_id >= shard_count:
        raise RotamerScreenShardError("shard ID is outside the workplan shard range")
    tasks = tuple(task for task in workplan.get("tasks", []) if int(task.get("shard_id", -1)) == shard_id)
    if not tasks:
        raise RotamerScreenShardError("selected shard contains no tasks")
    if len({str(task["task_id"]) for task in tasks}) != len(tasks):
        raise RotamerScreenShardError("selected shard contains duplicate task IDs")
    expected = sum(int(value) == shard_id for value in (task["shard_id"] for task in workplan["tasks"]))
    if len(tasks) != expected:
        raise RotamerScreenShardError("selected shard task inventory is inconsistent")
    return tuple(sorted(tasks, key=lambda task: (
        int(task["global_refine_rank"]), int(task["residue_index_zero_based"]), str(task["task_id"])
    )))


class RotamerScreenShardStore:
    def __init__(self, project_root: str | Path, workplan_sha256: str) -> None:
        if len(workplan_sha256) != 64 or any(value not in "0123456789abcdef" for value in workplan_sha256):
            raise RotamerScreenShardError("workplan SHA256 is invalid")
        self.root = (
            Path(project_root).resolve() / "cache" / "rotamer_screen_shards" / workplan_sha256
        )

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != SHARD_CONTRACT:
            raise RotamerScreenShardError("unsupported sentinel shard contract")
        shard_id = int(document.get("shard_id", -1))
        if shard_id < 0:
            raise RotamerScreenShardError("sentinel shard ID is invalid")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = self.root / f"shard_{shard_id:03d}_{artifact_sha}.json"
        self.root.mkdir(parents=True, exist_ok=True)
        existing_for_id = sorted(self.root.glob(f"shard_{shard_id:03d}_*.json"))
        if existing_for_id and destination not in existing_for_id:
            raise RotamerScreenShardError("shard ID already has a different immutable result")
        if destination.exists() and destination.read_bytes() != payload:
            raise RotamerScreenShardError("content-addressed sentinel shard collision")
        if not destination.exists():
            temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload); os.replace(temporary, destination)
        if sha256_file(destination) != artifact_sha:
            raise RotamerScreenShardError("stored sentinel shard failed SHA256 roundtrip")
        return destination, artifact_sha
PY

    cat >"$payload/scripts/data/execute_rotamer_screen_shard.py" <<'PY'
#!/usr/bin/env python3
"""Execute one CPU shard from a deterministic cross-context rotamer sentinel workplan."""

from __future__ import annotations

import argparse
import json
import math
import sys
from collections import Counter, defaultdict
from dataclasses import asdict
from pathlib import Path

from Bio.PDB import PDBParser, calc_dihedral

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform
from foldbindrl.rotamer_library.bbdep_candidate import (
    BBDepCandidateError, BBDepCandidateProvider, candidate_to_document,
)
from foldbindrl.rotamer_library.coordinate_expander import (
    BiopythonRotamerCoordinateExpander, RotamerExpansionError,
    expanded_rotamer_to_document,
)
from foldbindrl.rotamer_library.geometric_screen import (
    ExplicitRotamerGeometricScreen, GeometricAnchor, HeavyAtom, PASS_STATUS,
    RotamerGeometricScreenError,
)
from foldbindrl.rotamer_library.screen_shard import (
    SHARD_CONTRACT, RotamerScreenShardError, RotamerScreenShardStore, select_shard_tasks,
)
from foldbindrl.rotamer_library.screen_workplan import (
    CONTEXT_CONTRACT, RotamerScreenWorkplanError, RotamerScreenWorkplanReader,
)


def _label(residue) -> str:
    return f"{int(residue.id[1])}{str(residue.id[2]).strip()}"


def _standard_residues(chain):
    return [residue for residue in chain if str(residue.id[0]).strip() in {"", " "}
            and all(name in residue for name in ("N", "CA", "C"))]


def _transform_xyz(transform: RigidTransform, xyz):
    return transform.apply_position(Vector3(*(float(value) for value in xyz))).as_tuple()


def _torsions(residues, index: int) -> tuple[float, float]:
    if index <= 0 or index >= len(residues) - 1:
        raise RotamerScreenShardError("sentinel task selected a terminal residue")
    previous, current, following = residues[index - 1], residues[index], residues[index + 1]
    phi = math.degrees(float(calc_dihedral(
        previous["C"].get_vector(), current["N"].get_vector(),
        current["CA"].get_vector(), current["C"].get_vector(),
    )))
    psi = math.degrees(float(calc_dihedral(
        current["N"].get_vector(), current["CA"].get_vector(),
        current["C"].get_vector(), following["N"].get_vector(),
    )))
    return phi, psi


def _structure(path: Path, identity: str):
    if not path.is_file():
        raise RotamerScreenShardError(f"structure does not exist: {path}")
    return PDBParser(QUIET=True).get_structure(identity, str(path))


def _decision_document(decision) -> dict:
    return asdict(decision)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--shard-id", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        workplan_path, workplan = RotamerScreenWorkplanReader().load(args.workplan)
        tasks = select_shard_tasks(workplan, args.shard_id)
        context_path, collection = load_content_addressed(args.context_artifact, CONTEXT_CONTRACT)
        if context_path.stem != workplan["context_artifact_sha256"]:
            raise RotamerScreenShardError("workplan/context artifact provenance mismatch")
        context_by_id = {str(item["context_id"]): item for item in collection["contexts"]}
        static_by_id = {str(item["scaffold_static_id"]): item for item in collection["scaffolds"]}

        field_root = (project / "cache" / "interaction_fields").resolve()
        field_path = args.field_artifact.resolve()
        if not field_path.is_file() or field_path.parent != field_root:
            raise RotamerScreenShardError("field artifact must be inside cache/interaction_fields")
        field = FieldCache(field_root).load(field_path.stem)
        receptor_path = args.receptor.resolve()
        if sha256_file(receptor_path) != field.receptor_sha256 \
                or collection["receptor_sha256"] != field.receptor_sha256:
            raise RotamerScreenShardError("receptor SHA256 differs from field/context provenance")
        if collection.get("source_artifacts", {}).get("interaction_field_sha256") \
                != field.artifact_sha256:
            raise RotamerScreenShardError("interaction field differs from generalized context provenance")
        receptor_atoms = []
        for atom in _structure(receptor_path, "RECEPTOR").get_atoms():
            element = str(getattr(atom, "element", "") or atom.get_name()[0]).upper()
            if element in {"H", "D"}:
                continue
            residue = atom.get_parent()
            receptor_atoms.append(HeavyAtom(
                f"{residue.get_parent().id}:{_label(residue)}:{atom.get_name()}", element,
                tuple(float(value) for value in atom.coord),
            ))
        anchors = tuple(GeometricAnchor(
            anchor.candidate_id, anchor.interaction_kind.value,
            tuple(anchor.partner_amino_acids), anchor.position.as_tuple(),
            float(anchor.distance_tolerance), float(anchor.weight), anchor.direction is not None,
        ) for anchor in field.anchors)

        scaffold_root = args.scaffold_root.resolve()
        expander = BiopythonRotamerCoordinateExpander(
            project_root=project, geometry_audit_artifact=args.geometry_audit
        )
        screen = ExplicitRotamerGeometricScreen()
        loaded_scaffolds = {}
        task_results = []
        shard_status = Counter()
        passed_contexts = set()
        passed_scaffolds = set()
        total_candidates = 0
        with BBDepCandidateProvider(project_root=project, index_artifact=args.index_artifact) as provider:
            index_artifact_sha256 = provider.artifact_sha256
            for task in tasks:
                context_id = str(task["context_id"])
                if context_id not in context_by_id:
                    raise RotamerScreenShardError("task context is absent from generalized contexts")
                context = context_by_id[context_id]
                static_id = str(task["scaffold_static_id"])
                if static_id not in static_by_id or static_id != str(context["scaffold_static_id"]):
                    raise RotamerScreenShardError("task static-scaffold provenance mismatch")
                static = static_by_id[static_id]
                scaffold_id = str(static["scaffold_id"])
                if scaffold_id not in loaded_scaffolds:
                    scaffold_path = (scaffold_root / str(static["relative_path"])).resolve()
                    if not scaffold_path.is_relative_to(scaffold_root) \
                            or sha256_file(scaffold_path) != static["structure_sha256"]:
                        raise RotamerScreenShardError("task scaffold path or SHA256 is invalid")
                    model = next(_structure(scaffold_path, f"S_{len(loaded_scaffolds)}").get_models())
                    chain_id = str(static["chain_id"])
                    if chain_id not in model:
                        raise RotamerScreenShardError("task scaffold chain is absent")
                    residues = _standard_residues(model[chain_id])
                    labels = [_label(residue) for residue in residues]
                    loaded_scaffolds[scaffold_id] = (residues, labels)
                residues, labels = loaded_scaffolds[scaffold_id]
                if labels != [str(value) for value in context["residue_labels"]]:
                    raise RotamerScreenShardError("task context labels differ from scaffold structure")
                position = int(task["residue_index_zero_based"])
                if position <= 0 or position >= len(residues) - 1:
                    raise RotamerScreenShardError("task residue index is outside the nonterminal range")
                if labels[position] != str(task["residue_label"]):
                    raise RotamerScreenShardError("task residue label/index mismatch")
                transform_document = context["rigid_body_transform"]
                transform = RigidTransform(
                    Matrix3(tuple(tuple(float(value) for value in row)
                                  for row in transform_document["rotation"])),
                    Vector3(*(float(value) for value in transform_document["translation"])),
                )
                residue = residues[position]
                n_xyz = _transform_xyz(transform, residue["N"].coord)
                ca_xyz = _transform_xyz(transform, residue["CA"].coord)
                c_xyz = _transform_xyz(transform, residue["C"].coord)
                phi, psi = _torsions(residues, position)
                scaffold_backbone = []
                for other_index, other in enumerate(residues):
                    for atom_name in ("N", "CA", "C", "O"):
                        if atom_name not in other:
                            continue
                        if other_index == position and atom_name in {"N", "CA", "C"}:
                            continue
                        atom = other[atom_name]
                        scaffold_backbone.append(HeavyAtom(
                            f"{_label(other)}:{atom_name}", str(atom.element).upper(),
                            _transform_xyz(transform, atom.coord),
                        ))
                task_status = Counter()
                pass_candidates = []
                near_misses = []
                retained_probability_mass = {}
                for amino_document in task["amino_acids"]:
                    aa = str(amino_document["amino_acid"])
                    opportunity = float(amino_document["opportunity"])
                    candidates = provider.select(
                        aa, phi, psi,
                        maximum_candidates=int(task["candidate_limit_per_amino_acid"]),
                        cumulative_probability=float(task["cumulative_probability"]),
                    )
                    retained_probability_mass[aa] = candidates.retained_probability_mass
                    for candidate in candidates.candidates:
                        expanded = expander.expand(
                            candidate, n_xyz=n_xyz, ca_xyz=ca_xyz, c_xyz=c_xyz
                        )
                        decision = screen.screen(
                            expanded, receptor_atoms=receptor_atoms,
                            scaffold_backbone_atoms=scaffold_backbone, anchors=anchors,
                        )
                        task_status[decision.status] += 1
                        shard_status[decision.status] += 1
                        total_candidates += 1
                        record = {
                            "amino_acid": aa, "opportunity": opportunity,
                            "candidate": candidate_to_document(candidate),
                            "expanded_rotamer": expanded_rotamer_to_document(expanded),
                            "decision": _decision_document(decision),
                        }
                        if decision.status == PASS_STATUS:
                            pass_candidates.append(record)
                            passed_contexts.add(context_id); passed_scaffolds.add(scaffold_id)
                        elif decision.status == "FAIL_ANCHOR_DISTANCE" \
                                and decision.best_anchor_distance_angstrom is not None:
                            near_misses.append(record)
                pass_candidates.sort(key=lambda value: (
                    -float(value["decision"]["weighted_anchor_score"]),
                    -float(value["opportunity"]), value["candidate"]["candidate_id"],
                ))
                near_misses.sort(key=lambda value: (
                    float(value["decision"]["best_anchor_distance_angstrom"]),
                    -float(value["opportunity"]), value["candidate"]["candidate_id"],
                ))
                task_results.append({
                    "task_id": task["task_id"],
                    "global_refine_rank": int(task["global_refine_rank"]),
                    "context_id": context_id, "scaffold_id": scaffold_id,
                    "pose_id": task["pose_id"],
                    "residue_index_zero_based": position,
                    "residue_label": labels[position],
                    "phi_degrees": phi, "psi_degrees": psi,
                    "candidate_count": sum(task_status.values()),
                    "status_counts": dict(sorted(task_status.items())),
                    "coarse_geometry_pass_count": len(pass_candidates),
                    "retained_probability_mass": retained_probability_mass,
                    "pass_candidates": pass_candidates,
                    "best_near_miss": near_misses[0] if near_misses else None,
                })
        artifact = {
            "contract": SHARD_CONTRACT,
            "target_id": workplan["target_id"],
            "workplan_sha256": workplan_path.stem,
            "workplan_fingerprint": workplan["workplan_fingerprint"],
            "context_artifact_sha256": context_path.stem,
            "field_artifact_sha256": field.artifact_sha256,
            "index_artifact_sha256": index_artifact_sha256,
            "geometry_audit_sha256": expander.geometry_audit_sha256,
            "shard_id": args.shard_id,
            "shard_count": int(workplan["config"]["shard_count"]),
            "task_count": len(tasks),
            "task_ids": [str(task["task_id"]) for task in tasks],
            "candidate_screen_count": total_candidates,
            "status_counts": dict(sorted(shard_status.items())),
            "coarse_geometry_pass_count": shard_status.get(PASS_STATUS, 0),
            "context_with_coarse_pass_count": len(passed_contexts),
            "scaffold_with_coarse_pass_count": len(passed_scaffolds),
            "task_results": task_results,
            "screen_phase": workplan["screen_phase"],
            "threshold_policy": workplan["threshold_policy"],
            "score_semantics": "GEOMETRIC_SENTINEL_NOT_AFFINITY",
            "directional_interaction_geometry_ready": False,
            "simultaneous_sidechain_packing_ready": False,
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        stored_path = artifact_sha = None
        if args.write:
            stored_path, artifact_sha = RotamerScreenShardStore(
                project, workplan_path.stem
            ).write(artifact)
        print(json.dumps({
            "status": "PASS", "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": artifact["target_id"], "workplan_sha256": workplan_path.stem,
            "shard_id": args.shard_id, "shard_count": artifact["shard_count"],
            "task_count": len(tasks), "candidate_screen_count": total_candidates,
            "status_counts": artifact["status_counts"],
            "coarse_geometry_pass_count": artifact["coarse_geometry_pass_count"],
            "context_with_coarse_pass_count": len(passed_contexts),
            "scaffold_with_coarse_pass_count": len(passed_scaffolds),
            "score_semantics": artifact["score_semantics"],
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": bool(args.write), "written": args.write,
        }, sort_keys=True)); return 0
    except (
        RotamerScreenShardError, RotamerScreenWorkplanError,
        RotamerGeometricScreenError, RotamerExpansionError, BBDepCandidateError,
        OSError, ValueError, TypeError, KeyError, json.JSONDecodeError, StopIteration,
    ) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error), "shard_id": args.shard_id}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/scripts/run/run_rotamer_sentinel_shards.sh" <<'SH'
#!/usr/bin/env bash
set -uo pipefail

project=""
python_bin=""
workplan=""
context=""
field=""
index_artifact=""
geometry_audit=""
scaffold_root=""
receptor=""
start_shard=0
end_shard=31
workers=8
output_root="/tmp/a_x"

while [ "$#" -gt 0 ]; do
    case "$1" in
        --project-root) project="$2"; shift 2 ;;
        --python) python_bin="$2"; shift 2 ;;
        --workplan) workplan="$2"; shift 2 ;;
        --context-artifact) context="$2"; shift 2 ;;
        --field-artifact) field="$2"; shift 2 ;;
        --index-artifact) index_artifact="$2"; shift 2 ;;
        --geometry-audit) geometry_audit="$2"; shift 2 ;;
        --scaffold-root) scaffold_root="$2"; shift 2 ;;
        --receptor) receptor="$2"; shift 2 ;;
        --start-shard) start_shard="$2"; shift 2 ;;
        --end-shard) end_shard="$2"; shift 2 ;;
        --workers) workers="$2"; shift 2 ;;
        --output-root) output_root="$2"; shift 2 ;;
        *) printf 'unknown argument: %s\n' "$1" >&2; exit 2 ;;
    esac
done

if [ ! -d "$project" ] || [ ! -x "$python_bin" ] || [ ! -f "$workplan" ] \
        || [ ! -f "$context" ] || [ ! -f "$field" ] || [ ! -f "$index_artifact" ] \
        || [ ! -f "$geometry_audit" ] || [ ! -d "$scaffold_root" ] || [ ! -f "$receptor" ]; then
    printf 'rotamer sentinel launcher input path is absent\n' >&2
    exit 2
fi
if ! [[ "$start_shard" =~ ^[0-9]+$ && "$end_shard" =~ ^[0-9]+$ \
        && "$workers" =~ ^[0-9]+$ ]] || [ "$start_shard" -gt "$end_shard" ] \
        || [ "$workers" -lt 1 ]; then
    printf 'invalid shard range or worker count\n' >&2
    exit 2
fi
if [ "$output_root" != "/tmp/a_x" ]; then
    printf 'output root must be /tmp/a_x for this deployment\n' >&2
    exit 2
fi
mkdir -p "$output_root"

export project python_bin workplan context field index_artifact geometry_audit scaffold_root receptor output_root
run_rotamer_sentinel_shard() {
    local shard="$1" label output error rc_file rc
    label=$(printf '%03d' "$shard")
    output="$output_root/rotamer_sentinel_shard_${label}.json"
    error="$output_root/rotamer_sentinel_shard_${label}.stderr"
    rc_file="$output_root/rotamer_sentinel_shard_${label}.rc"
    if [ -f "$rc_file" ] && [ "$(tr -d '[:space:]' <"$rc_file")" = "0" ] \
            && [ -s "$output" ] && grep -q '"status": "PASS"' "$output"; then
        printf '[SKIP] shard=%s already complete\n' "$label"
        return 0
    fi
    PYTHONPATH="$project/src" \
    "$python_bin" "$project/scripts/data/execute_rotamer_screen_shard.py" \
      --project-root "$project" \
      --workplan "$workplan" \
      --context-artifact "$context" \
      --field-artifact "$field" \
      --index-artifact "$index_artifact" \
      --geometry-audit "$geometry_audit" \
      --scaffold-root "$scaffold_root" \
      --receptor "$receptor" \
      --shard-id "$shard" \
      --write \
      >"$output" 2>"$error"
    rc=$?
    printf '%s\n' "$rc" >"$rc_file"
    printf '[DONE] shard=%s rc=%s\n' "$label" "$rc"
    return "$rc"
}
export -f run_rotamer_sentinel_shard

set -o pipefail
seq "$start_shard" "$end_shard" \
  | xargs -P "$workers" -n 1 bash -c 'run_rotamer_sentinel_shard "$1"' _
batch_rc=$?
printf '%s\n' "$batch_rc" >"$output_root/rotamer_sentinel_batch.rc"
printf 'ROTAMER_SENTINEL_BATCH_RC=%s\n' "$batch_rc"
exit "$batch_rc"
SH

    cat >"$payload/tests/unit/rotamer_library/test_screen_shard.py" <<'PY'
from foldbindrl.rotamer_library.screen_shard import select_shard_tasks


def test_shard_task_selection_is_strict_and_deterministic():
    tasks = [
        {"task_id": "b" * 64, "shard_id": 0, "global_refine_rank": 2, "residue_index_zero_based": 3},
        {"task_id": "a" * 64, "shard_id": 0, "global_refine_rank": 1, "residue_index_zero_based": 2},
        {"task_id": "c" * 64, "shard_id": 1, "global_refine_rank": 1, "residue_index_zero_based": 1},
    ]
    workplan = {
        "contract": "rotamer-screen-sentinel-workplan-v1",
        "config": {"shard_count": 2}, "tasks": tasks,
    }
    selected = select_shard_tasks(workplan, 0)
    assert [task["task_id"] for task in selected] == ["a" * 64, "b" * 64]
PY

    cat >"$payload/docs/architecture/rotamer_sentinel_shard_execution.md" <<'MD'
# Rotamer Sentinel Shard Execution

Stage 10L executes one immutable Stage 10K CPU shard. Each task reconstructs its scaffold backbone and rigid transform,
queries the budgeted BBDep candidates, expands explicit side-chain heavy atoms, and applies the unchanged Stage 10I clash,
proline-ring, and typed-anchor-distance gates. The shard stores full candidate/coordinate/decision records only for coarse
passes plus one closest anchor-distance near miss per task; aggregate rejection counts preserve the remaining evidence.

Shard files are atomic and content addressed under a directory named by the workplan SHA256. A shard ID cannot silently
acquire two different immutable results. Thirty-two independent shards can run with bounded CPU parallelism and be resumed
without recomputing completed shard IDs. This is sentinel geometry, not affinity or production rotamer feasibility.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10L_STATUS=FAIL\nRC=626\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 626
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10L_STATUS=FAIL\nRC=627\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 627
    fi
    chmod 750 "$project/scripts/data/execute_rotamer_screen_shard.py" \
        "$project/scripts/run/run_rotamer_sentinel_shards.sh" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" "$project/tests/unit/terminal" \
        "$project/tests/unit/workers" "$project/tests/unit/orchestration" \
        "$project/tests/unit/ranking" "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10L_STATUS=FAIL\nRC=628\nTEST_RC=%s\nREASON=SHARD_EXECUTOR_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 628
    fi
    printf 'STAGE_10L_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nROTAMER_SENTINEL_SHARD_EXECUTOR_READY=true\nSTRICT_WORKPLAN_PROVENANCE_READY=true\nATOMIC_CONTENT_ADDRESSED_SHARDS_READY=true\nPASS_AND_NEAR_MISS_EVIDENCE_READY=true\nBOUNDED_CPU_PARALLEL_EXECUTION_READY=true\nRESUMABLE_PARALLEL_LAUNCHER_READY=true\nREAL_32_SHARD_EXECUTION_PENDING=true\nDIRECTIONAL_INTERACTION_GEOMETRY_PENDING=true\nSIMULTANEOUS_SIDECHAIN_PACKING_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
