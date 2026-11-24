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
