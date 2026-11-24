#!/usr/bin/env bash
# FoldBindRL_next Stage 7C: intersect Lx20 soft opportunities with HHH hard legal mask.

stage_7c_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_7c}"
    local log_file="${log_root}/28_initialize_pose_design_priors.log"
    local payload="${log_root}/payload.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root" || return 210
    : >"$log_file"
    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_7C_STATUS=FAIL\nRC=211\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"; return 211
    fi
    if [ ! -f "$project/src/foldbindrl/interaction_field/opportunity_artifact.py" ] || \
       [ ! -f "$project/src/foldbindrl/topology/legal_mask.py" ]; then
        printf 'STAGE_7C_STATUS=FAIL\nRC=212\nREASON=STAGE_4C_OR_7B_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 212
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.topology.legal_mask import build_hhh_legal_action_mask; from foldbindrl.interaction_field.opportunity_map import AMINO_ACID_ORDER' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    [ "$dependency_rc" -eq 0 ] || return 213
    mkdir -p "$payload/src/foldbindrl/interaction_field" "$payload/src/foldbindrl/prior" \
        "$payload/scripts/diagnostics" "$payload/tests/unit/prior" \
        "$payload/docs/architecture" || return 214

    cat >"$payload/src/foldbindrl/interaction_field/opportunity_artifact_reader.py" <<'PY'
"""Strict reader for content-addressed Stage 7B opportunity-map collections."""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping


_SHA256 = re.compile(r"^[0-9a-f]{64}$")


class OpportunityArtifactReadError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class LoadedOpportunityMap:
    pose_id: str
    residue_labels: tuple[str, ...]
    amino_acid_order: str
    values: tuple[tuple[float, ...], ...]
    nonzero_count: int
    active_residue_count: int
    total_opportunity: float
    map_fingerprint: str


@dataclass(frozen=True, slots=True)
class LoadedOpportunityArtifact:
    artifact_sha256: str
    target_id: str
    scaffold_sha256: str
    pose_catalog_artifact_sha256: str
    pose_catalog_fingerprint: str
    field_artifact_sha256: str
    observed_field_fingerprint: str
    config: Mapping[str, Any]
    maps: tuple[LoadedOpportunityMap, ...]
    collection_fingerprint: str


def _hash(document: Mapping[str, Any]) -> str:
    return hashlib.sha256(json.dumps(
        document, sort_keys=True, separators=(",", ":")
    ).encode("utf-8")).hexdigest()


class OpportunityArtifactReader:
    def load(self, source: str | Path) -> LoadedOpportunityArtifact:
        path = Path(source).expanduser().resolve(strict=False)
        if not path.is_file() or not _SHA256.fullmatch(path.stem):
            raise OpportunityArtifactReadError("opportunity artifact must be SHA256-named JSON")
        payload = path.read_bytes()
        artifact_sha = hashlib.sha256(payload).hexdigest()
        if artifact_sha != path.stem:
            raise OpportunityArtifactReadError("opportunity artifact filename/content mismatch")
        try:
            document = json.loads(payload)
            if document["contract"] != "interaction-opportunity-map-collection-v1":
                raise OpportunityArtifactReadError("unsupported opportunity artifact contract")
            config = document["config"]
            maps = tuple(LoadedOpportunityMap(
                pose_id=str(item["pose_id"]),
                residue_labels=tuple(str(value) for value in item["residue_labels"]),
                amino_acid_order=str(item["amino_acid_order"]),
                values=tuple(tuple(float(value) for value in row) for row in item["values"]),
                nonzero_count=int(item["nonzero_count"]),
                active_residue_count=int(item["active_residue_count"]),
                total_opportunity=float(item["total_opportunity"]),
                map_fingerprint=str(item["map_fingerprint"]),
            ) for item in document["maps"])
        except (KeyError, TypeError, ValueError, json.JSONDecodeError) as error:
            if isinstance(error, OpportunityArtifactReadError): raise
            raise OpportunityArtifactReadError(f"invalid opportunity artifact: {error}") from error
        if len(maps) != int(document["map_count"]):
            raise OpportunityArtifactReadError("opportunity map count mismatch")
        if tuple(item.pose_id for item in maps) != tuple(sorted({item.pose_id for item in maps})):
            raise OpportunityArtifactReadError("opportunity maps are not sorted and pose-unique")
        for item in maps:
            map_document = {
                "contract": "interaction-opportunity-map-v1", "pose_id": item.pose_id,
                "residue_labels": list(item.residue_labels),
                "amino_acid_order": item.amino_acid_order, "values": item.values,
                "config": config,
            }
            if _hash(map_document) != item.map_fingerprint:
                raise OpportunityArtifactReadError(f"map fingerprint mismatch: {item.pose_id}")
            if any(value < 0.0 or value > 1.0 for row in item.values for value in row):
                raise OpportunityArtifactReadError("opportunity values must remain in [0,1]")
        core = {
            "contract": "interaction-opportunity-map-collection-v1",
            "target_id": document["target_id"], "scaffold_sha256": document["scaffold_sha256"],
            "pose_catalog_artifact_sha256": document["pose_catalog_artifact_sha256"],
            "pose_catalog_fingerprint": document["pose_catalog_fingerprint"],
            "field_artifact_sha256": document["field_artifact_sha256"],
            "observed_field_fingerprint": document["observed_field_fingerprint"],
            "config": config, "map_fingerprints": [item.map_fingerprint for item in maps],
        }
        fingerprint = _hash(core)
        if fingerprint != document["collection_fingerprint"]:
            raise OpportunityArtifactReadError("collection fingerprint mismatch")
        return LoadedOpportunityArtifact(
            artifact_sha, str(document["target_id"]), str(document["scaffold_sha256"]),
            str(document["pose_catalog_artifact_sha256"]),
            str(document["pose_catalog_fingerprint"]), str(document["field_artifact_sha256"]),
            str(document["observed_field_fingerprint"]), config, maps, fingerprint,
        )
PY

    cat >"$payload/src/foldbindrl/prior/pose_design_prior.py" <<'PY'
"""Pose-aware soft design priors constrained by an immutable hard legal-action mask."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path

from foldbindrl.interaction_field.opportunity_artifact_reader import LoadedOpportunityMap
from foldbindrl.topology.legal_mask import LegalActionMask


class PoseDesignPriorError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class PoseDesignPrior:
    pose_id: str
    amino_acid_order: str
    values: tuple[tuple[float, ...], ...]
    source_map_fingerprint: str
    legal_mask_fingerprint: str
    illegal_nonzero_removed_count: int
    nonzero_count: int
    active_residue_count: int
    total_prior: float
    prior_fingerprint: str


class PoseDesignPriorBuilder:
    def build(self, opportunity: LoadedOpportunityMap, mask: LegalActionMask) -> PoseDesignPrior:
        if opportunity.amino_acid_order != mask.amino_acid_order:
            raise PoseDesignPriorError("opportunity/legal-mask amino-acid orders differ")
        if len(opportunity.values) != mask.length:
            raise PoseDesignPriorError("opportunity/legal-mask lengths differ")
        removed = 0
        rows = []
        for values, allowed in zip(opportunity.values, mask.rows, strict=True):
            removed += sum(value > 0.0 and not legal for value, legal in zip(values, allowed, strict=True))
            rows.append(tuple(value if legal else 0.0 for value, legal in zip(values, allowed, strict=True)))
        matrix = tuple(rows)
        if any(value > 0.0 and not legal for row, legal_row in zip(matrix, mask.rows, strict=True)
               for value, legal in zip(row, legal_row, strict=True)):
            raise PoseDesignPriorError("hard legal mask was widened")
        nonzero = sum(value > 0.0 for row in matrix for value in row)
        active = sum(any(value > 0.0 for value in row) for row in matrix)
        total = round(sum(value for row in matrix for value in row), 8)
        document = {
            "contract": "pose-design-prior-v1", "pose_id": opportunity.pose_id,
            "amino_acid_order": opportunity.amino_acid_order, "values": matrix,
            "source_map_fingerprint": opportunity.map_fingerprint,
            "legal_mask_fingerprint": mask.mask_fingerprint,
        }
        fingerprint = hashlib.sha256(json.dumps(
            document, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")).hexdigest()
        return PoseDesignPrior(opportunity.pose_id, opportunity.amino_acid_order, matrix,
                               opportunity.map_fingerprint, mask.mask_fingerprint, removed,
                               nonzero, active, total, fingerprint)


@dataclass(frozen=True, slots=True)
class StoredPriorArtifact:
    artifact_sha256: str
    cache_path: Path
    roundtrip_verified: bool


class PoseDesignPriorStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "pose_design_priors"

    def write(self, *, target_id: str, scaffold_sha256: str,
              opportunity_artifact_sha256: str, collection_fingerprint: str,
              topology_fingerprint: str, role_fingerprint: str,
              mask: LegalActionMask, priors: tuple[PoseDesignPrior, ...]) -> StoredPriorArtifact:
        document = {
            "contract": "pose-design-prior-collection-v1", "target_id": target_id,
            "scaffold_sha256": scaffold_sha256,
            "opportunity_artifact_sha256": opportunity_artifact_sha256,
            "opportunity_collection_fingerprint": collection_fingerprint,
            "topology_fingerprint": topology_fingerprint,
            "role_fingerprint": role_fingerprint,
            "legal_mask_fingerprint": mask.mask_fingerprint,
            "amino_acid_order": mask.amino_acid_order,
            "legal_mask_rows": [[int(value) for value in row] for row in mask.rows],
            "prior_count": len(priors),
            "priors": [{
                "pose_id": item.pose_id, "values": [list(row) for row in item.values],
                "source_map_fingerprint": item.source_map_fingerprint,
                "illegal_nonzero_removed_count": item.illegal_nonzero_removed_count,
                "nonzero_count": item.nonzero_count,
                "active_residue_count": item.active_residue_count,
                "total_prior": item.total_prior, "prior_fingerprint": item.prior_fingerprint,
            } for item in priors],
        }
        payload = json.dumps(document, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"; temporary = self.root / f".{digest}.{os.getpid()}.tmp"
        try:
            temporary.write_bytes(payload)
            try: os.link(temporary, output)
            except FileExistsError: pass
        finally: temporary.unlink(missing_ok=True)
        observed = output.read_bytes(); verified = observed == payload and hashlib.sha256(observed).hexdigest() == digest
        if not verified: raise PoseDesignPriorError("pose-design-prior artifact roundtrip failed")
        return StoredPriorArtifact(digest, output, True)
PY

    cat >"$payload/scripts/diagnostics/cache_pose_design_priors.py" <<'PY'
#!/usr/bin/env python3
"""Build DSSP/HHH hard mask, intersect all opportunity maps, and cache pose-aware priors."""

from __future__ import annotations
import argparse, hashlib, json, statistics, sys
from pathlib import Path
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.interaction_field.opportunity_artifact_reader import OpportunityArtifactReader
from foldbindrl.pose.admission_catalog_reader import AdmissionCatalogReader
from foldbindrl.prior.pose_design_prior import PoseDesignPriorBuilder, PoseDesignPriorStore
from foldbindrl.runtime import ProjectPaths
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.topology.hhh_roles import assign_hhh_roles
from foldbindrl.topology.legal_mask import build_hhh_legal_action_mask


def _sha(path):
    digest=hashlib.sha256()
    with Path(path).open("rb") as stream:
        while chunk:=stream.read(1024*1024): digest.update(chunk)
    return digest.hexdigest()


def main(argv=None):
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--project-root",required=True,type=Path); p.add_argument("--manifest",required=True,type=Path)
    p.add_argument("--patch",required=True,type=Path); p.add_argument("--scaffold",required=True,type=Path)
    p.add_argument("--chain",required=True); p.add_argument("--mkdssp",required=True,type=Path)
    p.add_argument("--pose-catalog",required=True,type=Path); p.add_argument("--opportunity-artifact",required=True,type=Path)
    p.add_argument("--write",action="store_true"); args=p.parse_args(argv)
    try:
        paths=ProjectPaths.from_project_root(args.project_root)
        target=TargetRegistryLoader(paths).load(manifest_path=args.manifest,patch_path=args.patch)
        catalog=AdmissionCatalogReader().load(args.pose_catalog)
        opportunity=OpportunityArtifactReader().load(args.opportunity_artifact)
        annotation=DsspRunner(args.mkdssp).annotate(args.scaffold)
        topology=HHHAdapter().parse(annotation.sequence_for_chain(args.chain),annotation.secondary_structure_for_chain(args.chain))
        roles=assign_hhh_roles(annotation,chain_id=args.chain,topology=topology)
        mask=build_hhh_legal_action_mask(roles)
        scaffold_sha=_sha(args.scaffold)
        if opportunity.target_id!=target.target_id or opportunity.scaffold_sha256!=scaffold_sha:
            raise ValueError("opportunity target/scaffold provenance mismatch")
        if opportunity.pose_catalog_artifact_sha256!=catalog.artifact_sha256:
            raise ValueError("opportunity/pose-catalog artifact mismatch")
        if catalog.topology_fingerprint!=topology.fingerprint:
            raise ValueError("pose catalog/DSSP topology mismatch")
        if tuple(item.pose_id for item in opportunity.maps)!=tuple(item.pose_id for item in catalog.entries):
            raise ValueError("opportunity maps and pose catalog are not index-aligned")
        builder=PoseDesignPriorBuilder(); priors=tuple(builder.build(item,mask) for item in opportunity.maps)
        stored=PoseDesignPriorStore(args.project_root).write(
            target_id=target.target_id,scaffold_sha256=scaffold_sha,
            opportunity_artifact_sha256=opportunity.artifact_sha256,
            collection_fingerprint=opportunity.collection_fingerprint,
            topology_fingerprint=topology.fingerprint,role_fingerprint=roles.role_fingerprint,
            mask=mask,priors=priors) if args.write else None
        active=[x for x in priors if x.nonzero_count]; ranked=sorted(priors,key=lambda x:(-x.total_prior,x.pose_id))
        print(json.dumps({"status":"PASS","target_id":target.target_id,"prior_count":len(priors),
            "prior_shape":[mask.length,20],"amino_acid_order":mask.amino_acid_order,
            "active_prior_count":len(active),"zero_prior_count":len(priors)-len(active),
            "illegal_nonzero_removed_total":sum(x.illegal_nonzero_removed_count for x in priors),
            "legal_cell_count_per_pose":sum(sum(row) for row in mask.rows),
            "legal_actions_min":min(sum(row) for row in mask.rows),"legal_actions_max":max(sum(row) for row in mask.rows),
            "role_counts":roles.role_counts,"role_fingerprint":roles.role_fingerprint,
            "legal_mask_fingerprint":mask.mask_fingerprint,
            "total_prior_median":statistics.median(x.total_prior for x in priors),
            "total_prior_maximum":max(x.total_prior for x in priors),
            "top_prior_summaries":[{"pose_id":x.pose_id,"nonzero_count":x.nonzero_count,
                "active_residue_count":x.active_residue_count,"total_prior":x.total_prior,
                "prior_fingerprint":x.prior_fingerprint} for x in ranked[:12]],
            "opportunity_artifact_sha256":opportunity.artifact_sha256,
            "artifact_sha256":stored.artifact_sha256 if stored else None,
            "cache_path":str(stored.cache_path) if stored else None,
            "roundtrip_verified":stored.roundtrip_verified if stored else False},sort_keys=True)); return 0
    except (OSError,TypeError,ValueError) as error:
        print(json.dumps({"status":"FAIL","reason":str(error)},sort_keys=True)); return 1
if __name__=="__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/prior/test_pose_design_prior.py" <<'PY'
from foldbindrl.interaction_field.opportunity_artifact_reader import LoadedOpportunityMap
from foldbindrl.prior.pose_design_prior import PoseDesignPriorBuilder
from foldbindrl.topology.legal_mask import AMINO_ACID_ORDER, LegalActionMask


def test_hard_mask_only_removes_and_never_widens() -> None:
    values=(tuple(0.5 for _ in AMINO_ACID_ORDER),)
    opportunity=LoadedOpportunityMap("a"*64,("1",),AMINO_ACID_ORDER,values,20,1,10.0,"b"*64)
    allowed=tuple(index%2==0 for index in range(20))
    mask=LegalActionMask(AMINO_ACID_ORDER,(allowed,),"c"*64,"d"*64)
    prior=PoseDesignPriorBuilder().build(opportunity,mask)
    assert prior.illegal_nonzero_removed_count==10
    assert all((value==0.5 if legal else value==0.0) for value,legal in zip(prior.values[0],allowed,strict=True))
    assert len(prior.prior_fingerprint)==64


def test_zero_opportunity_remains_zero() -> None:
    values=(tuple(0.0 for _ in AMINO_ACID_ORDER),)
    opportunity=LoadedOpportunityMap("a"*64,("1",),AMINO_ACID_ORDER,values,0,0,0.0,"b"*64)
    mask=LegalActionMask(AMINO_ACID_ORDER,(tuple(True for _ in range(20)),),"c"*64,"d"*64)
    prior=PoseDesignPriorBuilder().build(opportunity,mask)
    assert prior.nonzero_count==0 and prior.total_prior==0.0
PY

    cat >"$payload/docs/architecture/pose_design_priors.md" <<'MD'
# Pose-aware Design Priors

Stage 7C intersects each soft `Lx20` interaction opportunity map with the single topology-derived hard legal mask.
`prior[i,a] = opportunity[i,a]` only when `legal_mask[i,a]` is true; otherwise it is exactly zero. This operation can only
remove actions and never widen topology constraints. The parent residue remains legal through the Stage 4C mask contract.

The cached collection binds DSSP/topology roles, the hard-mask fingerprint, source opportunity artifact, all 691 pose IDs,
and every masked matrix. A zero prior does not make the legal action set empty: later generic/topology priors provide
fallback probability over legal actions. Stage 8 will package these immutable objects into ScaffoldPoseContext.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            conflict_count=$((conflict_count+1)); printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    [ "$conflict_count" -eq 0 ] || return 215
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    [ "$install_rc" -eq 0 ] || return 216
    chmod 750 "$project/scripts/diagnostics/cache_pose_design_priors.py" || true
    (cd "$project" && PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" "$python_bin" -m pytest -q \
        tests/unit/pose tests/unit/input tests/unit/interaction_field tests/unit/prior \
        tests/unit/topology tests/unit/scaffold_library tests/unit/runtime tests/unit/schema) >>"$log_file" 2>&1
    test_rc=$?
    [ "$test_rc" -eq 0 ] || { printf 'STAGE_7C_STATUS=FAIL\nRC=217\nTEST_RC=%s\nLOG=%s\n' "$test_rc" "$log_file"; return 217; }
    printf 'STAGE_7C_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nOPPORTUNITY_READER_READY=true\nHARD_MASK_INTERSECTION_READY=true\nPOSE_DESIGN_PRIOR_CACHE_READY=true\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}
stage_7c_main "$@"; STAGE_7C_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exit "$STAGE_7C_RC"; fi
return "$STAGE_7C_RC"
