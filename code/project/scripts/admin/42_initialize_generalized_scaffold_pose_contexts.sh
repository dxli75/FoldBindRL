#!/usr/bin/env bash
# FoldBindRL_next Stage 9K: generalized multi-scaffold pose contexts for deferred dry-run MCTS.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/42_initialize_generalized_scaffold_pose_contexts.log"
    local payload="${log_root}/payload.42.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9K_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9K_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/provider.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/multi_scaffold_opportunity.py" ] || \
       [ ! -f "$project/src/foldbindrl/scaffold_library/target_conditioned_query.py" ] || \
       [ ! -f "$project/src/foldbindrl/topology/hhh_roles.py" ]; then
        printf 'STAGE_9K_STATUS=FAIL\nRC=321\nREASON=STAGE_9D_9H_OR_9J_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 321
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.rotamer_library.provider import DeferredRotamerFeasibilityProvider; from foldbindrl.topology.dssp import DsspRunner' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9K_STATUS=FAIL\nRC=322\nREASON=DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 322
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/context" "$payload/scripts/data" \
        "$payload/tests/unit/context" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 323

    cat >"$payload/src/foldbindrl/context/generalized_multi_scaffold.py" <<'PY'
"""Content-addressed generalized scaffold-pose contexts with explicit eligibility state."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping


class GeneralizedContextError(ValueError):
    pass


def canonical(document: Any) -> bytes:
    return json.dumps(
        document, sort_keys=True, separators=(",", ":"), allow_nan=False,
    ).encode("utf-8")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_content_addressed(source: str | Path, contract: str) -> tuple[Path, Mapping[str, Any]]:
    path = Path(source).resolve()
    if not path.is_file() or len(path.stem) != 64 or path.stem != sha256_file(path):
        raise GeneralizedContextError("artifact is absent or not named by its SHA256 content")
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise GeneralizedContextError(f"cannot read artifact: {error}") from error
    if document.get("contract") != contract:
        raise GeneralizedContextError(f"unsupported artifact contract: {document.get('contract')!r}")
    return path, document


def validate_eligibility(document: Mapping[str, Any]) -> None:
    eligibility = document.get("eligibility")
    if not isinstance(eligibility, Mapping):
        raise GeneralizedContextError("context eligibility is absent")
    readiness = eligibility.get("rotamer_provider_readiness")
    production_mcts = eligibility.get("production_mcts_eligible")
    production_rl = eligibility.get("production_rl_training_eligible")
    if readiness == "DEFERRED" and (production_mcts is not False or production_rl is not False):
        raise GeneralizedContextError("deferred rotamers cannot be production MCTS/RL eligible")
    if eligibility.get("dry_run_mcts_context_ready") is not True:
        raise GeneralizedContextError("context artifact must be ready for deterministic dry-run initialization")


@dataclass(frozen=True, slots=True)
class StoredGeneralizedContexts:
    artifact_sha256: str
    cache_path: Path
    collection_fingerprint: str
    roundtrip_verified: bool


class GeneralizedContextStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "generalized_scaffold_pose_contexts"

    def write(self, document: Mapping[str, Any]) -> StoredGeneralizedContexts:
        if document.get("contract") != "generalized-multi-scaffold-pose-context-collection-v1":
            raise GeneralizedContextError("unsupported generalized context contract")
        validate_eligibility(document)
        scaffolds = document.get("scaffolds")
        contexts = document.get("contexts")
        if not isinstance(scaffolds, list) or not isinstance(contexts, list) or not scaffolds or not contexts:
            raise GeneralizedContextError("generalized context inventory is empty")
        if len(scaffolds) != int(document.get("scaffold_count", -1)):
            raise GeneralizedContextError("scaffold inventory count mismatch")
        if len(contexts) != int(document.get("context_count", -1)):
            raise GeneralizedContextError("context inventory count mismatch")
        scaffold_ids = {str(item.get("scaffold_static_id", "")) for item in scaffolds}
        context_ids = [str(item.get("context_id", "")) for item in contexts]
        if "" in scaffold_ids or len(scaffold_ids) != len(scaffolds):
            raise GeneralizedContextError("empty or duplicate static scaffold identity")
        if "" in context_ids or len(set(context_ids)) != len(context_ids):
            raise GeneralizedContextError("empty or duplicate context identity")
        if any(str(item.get("scaffold_static_id", "")) not in scaffold_ids for item in contexts):
            raise GeneralizedContextError("context refers to an unknown static scaffold")
        core = dict(document)
        supplied = str(core.pop("collection_fingerprint", ""))
        fingerprint = hashlib.sha256(canonical(core)).hexdigest()
        if supplied and supplied != fingerprint:
            raise GeneralizedContextError("collection fingerprint is inconsistent")
        core["collection_fingerprint"] = fingerprint
        payload = canonical(core)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise GeneralizedContextError("content-addressed context collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        verified = sha256_file(output) == digest
        if not verified:
            raise GeneralizedContextError("context artifact roundtrip failed")
        return StoredGeneralizedContexts(digest, output, fingerprint, True)


@dataclass(frozen=True, slots=True)
class LoadedGeneralizedContexts:
    artifact_sha256: str
    target_id: str
    context_count: int
    scaffold_count: int
    rotamer_provider_readiness: str
    dry_run_mcts_context_ready: bool
    production_mcts_eligible: bool
    production_rl_training_eligible: bool
    collection_fingerprint: str


class GeneralizedContextReader:
    def load(self, source: str | Path) -> LoadedGeneralizedContexts:
        path, document = load_content_addressed(
            source, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        validate_eligibility(document)
        if len(document.get("contexts", [])) != int(document.get("context_count", -1)):
            raise GeneralizedContextError("context inventory mismatch")
        eligibility = document["eligibility"]
        return LoadedGeneralizedContexts(
            path.stem, str(document["target_id"]), int(document["context_count"]),
            int(document["scaffold_count"]), str(eligibility["rotamer_provider_readiness"]),
            bool(eligibility["dry_run_mcts_context_ready"]),
            bool(eligibility["production_mcts_eligible"]),
            bool(eligibility["production_rl_training_eligible"]),
            str(document["collection_fingerprint"]),
        )
PY

    cat >"$payload/scripts/data/cache_generalized_scaffold_pose_contexts.py" <<'PY'
#!/usr/bin/env python3
"""Assemble selected poses, Lx20 opportunities, HHH static features, and deferred gates."""

from __future__ import annotations

import argparse
import hashlib
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import (
    GeneralizedContextError, GeneralizedContextStore, canonical, load_content_addressed, sha256_file,
)
from foldbindrl.rotamer_library.provider import DeferredRotamerFeasibilityProvider
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.topology.hhh_roles import assign_hhh_roles
from foldbindrl.topology.legal_mask import build_hhh_legal_action_mask


def _identity(document) -> str:
    return hashlib.sha256(canonical(document)).hexdigest()


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-query-artifact", required=True, type=Path)
    parser.add_argument("--selection-artifact", required=True, type=Path)
    parser.add_argument("--opportunity-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        query_path, query = load_content_addressed(
            args.target_query_artifact, "target-conditioned-hhh-query-v1",
        )
        selection_path, selection = load_content_addressed(
            args.selection_artifact, "global-pose-refine-selection-v1",
        )
        opportunity_path, opportunity = load_content_addressed(
            args.opportunity_artifact,
            "multi-scaffold-interaction-opportunity-collection-v1",
        )
        common = ("target_id", "spec_fingerprint", "target_frame_fingerprint", "receptor_sha256")
        if any(query.get(key) != selection.get(key) for key in common):
            raise GeneralizedContextError("target query and refine selection provenance differ")
        if any(opportunity.get(key) != selection.get(key) for key in common):
            raise GeneralizedContextError("opportunity collection and refine selection provenance differ")
        if opportunity.get("selection_artifact_sha256") != selection_path.stem:
            raise GeneralizedContextError("opportunity collection does not bind the selection artifact")
        if opportunity.get("selection_fingerprint") != selection.get("selection_fingerprint"):
            raise GeneralizedContextError("opportunity/selection fingerprint mismatch")
        selected_poses = selection.get("selected_poses")
        maps = opportunity.get("maps")
        if not isinstance(selected_poses, list) or not isinstance(maps, list):
            raise GeneralizedContextError("selected pose or opportunity inventory is absent")
        if len(selected_poses) != int(selection.get("selected_pose_count", -1)) or len(maps) != len(selected_poses):
            raise GeneralizedContextError("selected pose/opportunity count mismatch")
        candidates = query.get("selected")
        if not isinstance(candidates, list):
            raise GeneralizedContextError("target-conditioned scaffold inventory is absent")
        by_scaffold = {str(item["scaffold_id"]): item for item in candidates}
        required_scaffolds = sorted({str(item["scaffold_id"]) for item in selected_poses})
        if any(scaffold_id not in by_scaffold for scaffold_id in required_scaffolds):
            raise GeneralizedContextError("selected pose refers to scaffold outside target query")
        root = args.scaffold_root.resolve()
        if not root.is_dir() or not args.mkdssp.is_file():
            raise GeneralizedContextError("scaffold root or mkdssp executable is absent")
        dssp = DsspRunner(args.mkdssp)
        adapter = HHHAdapter()
        static_records = []
        static_by_scaffold = {}
        lengths = []
        for scaffold_id in required_scaffolds:
            candidate = by_scaffold[scaffold_id]
            structure = (root / str(candidate["relative_path"])).resolve()
            if not structure.is_relative_to(root) or not structure.is_file():
                raise GeneralizedContextError(f"unsafe or absent scaffold: {scaffold_id}")
            if sha256_file(structure) != str(candidate["structure_sha256"]):
                raise GeneralizedContextError(f"scaffold SHA256 mismatch: {scaffold_id}")
            chain_id = str(candidate["chain_id"])
            annotation = dssp.annotate(structure)
            sequence = annotation.sequence_for_chain(chain_id)
            if sequence != str(candidate["sequence"]):
                raise GeneralizedContextError(f"DSSP/query sequence mismatch: {scaffold_id}")
            topology = adapter.parse(sequence, annotation.secondary_structure_for_chain(chain_id))
            if topology.fingerprint != str(candidate["topology_fingerprint"]):
                raise GeneralizedContextError(f"DSSP topology fingerprint mismatch: {scaffold_id}")
            if annotation.annotation_sha256 != str(candidate["dssp_annotation_sha256"]):
                raise GeneralizedContextError(f"DSSP annotation fingerprint mismatch: {scaffold_id}")
            roles = assign_hhh_roles(annotation, chain_id=chain_id, topology=topology)
            mask = build_hhh_legal_action_mask(roles)
            static_identity = {
                "contract": "generalized-hhh-static-context-v1",
                "scaffold_id": scaffold_id, "structure_sha256": candidate["structure_sha256"],
                "chain_id": chain_id, "sequence": sequence,
                "topology_fingerprint": topology.fingerprint,
                "role_fingerprint": roles.role_fingerprint,
                "legal_mask_fingerprint": mask.mask_fingerprint,
            }
            static_id = _identity(static_identity)
            record = {
                "scaffold_static_id": static_id, "scaffold_id": scaffold_id,
                "source_family": candidate["source_family"],
                "relative_path": candidate["relative_path"],
                "structure_sha256": candidate["structure_sha256"], "chain_id": chain_id,
                "sequence": sequence, "length": len(sequence),
                "secondary_structure": annotation.secondary_structure_for_chain(chain_id),
                "topology_fingerprint": topology.fingerprint,
                "dssp_annotation_sha256": annotation.annotation_sha256,
                "residue_roles": [role.value for role in roles.roles],
                "role_fingerprint": roles.role_fingerprint,
                "amino_acid_order": mask.amino_acid_order,
                "legal_action_mask": [list(row) for row in mask.rows],
                "legal_mask_fingerprint": mask.mask_fingerprint,
            }
            static_records.append(record)
            static_by_scaffold[scaffold_id] = record
            lengths.append(len(sequence))
        contexts = []
        active_counts = []
        for expected_rank, (pose, opportunity_map) in enumerate(zip(selected_poses, maps, strict=True), 1):
            pose_key = (str(pose["scaffold_id"]), str(pose["pose_id"]))
            map_key = (str(opportunity_map["scaffold_id"]), str(opportunity_map["pose_id"]))
            if pose_key != map_key or int(pose["global_refine_rank"]) != expected_rank \
                    or int(opportunity_map["global_refine_rank"]) != expected_rank:
                raise GeneralizedContextError("pose/opportunity rank alignment mismatch")
            static = static_by_scaffold[pose_key[0]]
            values = opportunity_map.get("values")
            labels = opportunity_map.get("residue_labels")
            if not isinstance(values, list) or len(values) != static["length"]:
                raise GeneralizedContextError("opportunity length differs from scaffold sequence")
            if not isinstance(labels, list) or len(labels) != static["length"]:
                raise GeneralizedContextError("opportunity residue labels differ from scaffold sequence")
            if opportunity_map.get("amino_acid_order") != static["amino_acid_order"] \
                    or any(not isinstance(row, list) or len(row) != 20 for row in values):
                raise GeneralizedContextError("opportunity amino-acid axis is not Lx20 aligned")
            identity = {
                "contract": "generalized-scaffold-pose-context-v1",
                "target_id": selection["target_id"],
                "scaffold_static_id": static["scaffold_static_id"],
                "pose_id": pose["pose_id"],
                "map_fingerprint": opportunity_map["map_fingerprint"],
                "selection_artifact_sha256": selection_path.stem,
                "opportunity_artifact_sha256": opportunity_path.stem,
            }
            contexts.append({
                "context_id": _identity(identity), "global_refine_rank": expected_rank,
                "scaffold_static_id": static["scaffold_static_id"],
                "scaffold_id": pose["scaffold_id"], "pose_id": pose["pose_id"],
                "face_id": pose["face_id"], "task_id": pose["task_id"],
                "rigid_body_transform": {"rotation": pose["rotation"], "translation": pose["translation"]},
                "interface_separation": pose["interface_separation"],
                "minimum_distance": pose["minimum_distance"],
                "contacting_scaffold_atom_count": pose["contacting_scaffold_atom_count"],
                "normalized_coarse_score": pose["normalized_coarse_score"],
                "residue_labels": labels, "interaction_opportunity": values,
                "opportunity_map_fingerprint": opportunity_map["map_fingerprint"],
                "active_residue_count": opportunity_map["active_residue_count"],
                "total_opportunity": opportunity_map["total_opportunity"],
                "rotamer_feasibility_status": "DEFERRED_NOT_EVALUATED",
            })
            active_counts.append(int(opportunity_map["active_residue_count"]))
        provider = DeferredRotamerFeasibilityProvider()
        document = {
            "contract": "generalized-multi-scaffold-pose-context-collection-v1",
            "target_id": selection["target_id"], "spec_fingerprint": selection["spec_fingerprint"],
            "receptor_sha256": selection["receptor_sha256"],
            "target_frame_fingerprint": selection["target_frame_fingerprint"],
            "source_artifacts": {
                "target_query_sha256": query_path.stem,
                "refine_selection_sha256": selection_path.stem,
                "opportunity_collection_sha256": opportunity_path.stem,
                "interaction_field_sha256": opportunity["field_artifact_sha256"],
            },
            "storage_contract": {
                "static_scaffold_saved_once": True,
                "pose_context_references_static_id": True,
                "mcts_state_reference_field": "context_id",
                "mcts_state_must_not_embed_static_context": True,
                "fixed_backbone": True,
            },
            "eligibility": {
                "rotamer_provider_id": provider.provider_id,
                "rotamer_provider_readiness": provider.readiness.value,
                "rotamer_feasibility_status": "DEFERRED_NOT_EVALUATED",
                "monomer_prescreen_status": "PENDING",
                "dry_run_mcts_context_ready": True,
                "production_mcts_eligible": False,
                "rl_tensorization_ready": True,
                "production_rl_training_eligible": False,
                "blocking_gates": [
                    "REAL_ROTAMER_FEASIBILITY_DEFERRED",
                    "MONOMER_PRESCREEN_PENDING",
                    "GENERALIZED_SEED_GENERATION_PENDING",
                ],
            },
            "scaffold_count": len(static_records), "context_count": len(contexts),
            "scaffolds": static_records, "contexts": contexts,
        }
        stored = GeneralizedContextStore(args.project_root).write(document) if args.write else None
        print(json.dumps({
            "status": "PASS", "target_id": selection["target_id"],
            "scaffold_count": len(static_records), "context_count": len(contexts),
            "sequence_length_minimum": min(lengths),
            "sequence_length_median": statistics.median(lengths),
            "sequence_length_maximum": max(lengths),
            "active_residue_count_minimum": min(active_counts),
            "active_residue_count_median": statistics.median(active_counts),
            "active_residue_count_maximum": max(active_counts),
            "real_mkdssp_scaffold_call_count": len(static_records),
            "rotamer_provider_readiness": provider.readiness.value,
            "rotamer_feasibility_status": "DEFERRED_NOT_EVALUATED",
            "monomer_prescreen_status": "PENDING",
            "dry_run_mcts_context_ready": True,
            "production_mcts_eligible": False,
            "rl_tensorization_ready": True,
            "production_rl_training_eligible": False,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "collection_fingerprint": stored.collection_fingerprint if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True)); return 0
    except (GeneralizedContextError, OSError, TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/context/test_generalized_multi_scaffold.py" <<'PY'
import pytest

from foldbindrl.context.generalized_multi_scaffold import GeneralizedContextError, validate_eligibility


def test_deferred_context_is_dry_run_only() -> None:
    document = {"eligibility": {
        "rotamer_provider_readiness": "DEFERRED",
        "dry_run_mcts_context_ready": True,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }}
    validate_eligibility(document)


@pytest.mark.parametrize("field", ["production_mcts_eligible", "production_rl_training_eligible"])
def test_deferred_context_cannot_claim_production_eligibility(field: str) -> None:
    eligibility = {
        "rotamer_provider_readiness": "DEFERRED",
        "dry_run_mcts_context_ready": True,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }
    eligibility[field] = True
    with pytest.raises(GeneralizedContextError, match="cannot be production"):
        validate_eligibility({"eligibility": eligibility})


def test_dry_run_readiness_is_explicit() -> None:
    with pytest.raises(GeneralizedContextError, match="dry-run"):
        validate_eligibility({"eligibility": {
            "rotamer_provider_readiness": "DEFERRED",
            "dry_run_mcts_context_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }})
PY

    cat >"$payload/docs/architecture/generalized_multi_scaffold_contexts.md" <<'MD'
# Generalized Multi-Scaffold Pose Contexts

Stage 9K normalizes 192 static HHH scaffolds and 512 selected target-relative poses into one content-addressed context
collection. Real DSSP is rerun once per unique scaffold to reconstruct sequence-aligned HHH roles and topology legal masks.

```text
target-conditioned HHH query ── sequence, DSSP/topology provenance ─┐
global refine selection ─────── 512 pose transforms/ranks ─────────┼─> Stage 9K
multi-scaffold opportunity maps ── 512 Lx20 soft opportunity maps ─┘
                                                                    |
                                192 static scaffold records + 512 pose contexts
                                                                    |
                           context_id referenced by later MCTS roots
```

The Lx20 topology mask is a hard constraint. The Lx20 opportunity map is a soft target-conditioned prior and never
widens the hard mask. Static sequence, roles, and masks are stored once per scaffold; pose contexts reference them by
`scaffold_static_id`.

With a deferred rotamer provider, these contexts are valid for deterministic tensorization, seed/MCTS interface work,
and dry-run search. They are not eligible for production MCTS or scientifically meaningful RL experience generation.
Those gates require an audited real rotamer provider and monomer prescreen.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9K_STATUS=FAIL\nRC=324\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 324
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9K_STATUS=FAIL\nRC=325\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 325
    fi
    chmod 750 "$project/scripts/data/cache_generalized_scaffold_pose_contexts.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9K_STATUS=FAIL\nRC=326\nTEST_RC=%s\nREASON=GENERALIZED_CONTEXT_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 326
    fi
    printf 'STAGE_9K_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nGENERALIZED_STATIC_SCAFFOLD_CONTEXT_READY=true\nMULTI_SCAFFOLD_POSE_CONTEXT_READY=true\nCONTEXT_ID_REFERENCE_CONTRACT_READY=true\nDEFERRED_DRY_RUN_MCTS_CONTEXT_READY=true\nRL_TENSORIZATION_CONTRACT_READY=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nREAL_CONTEXT_BUILD_PENDING=true\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
