#!/usr/bin/env bash
# FoldBindRL_next Stage 10W: packing-bound two-tier production terminal-evaluation workplan.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/74_initialize_production_terminal_workplan.log"
    local payload="${log_root}/foldbindrl_stage10w_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10W_STATUS=FAIL\nRC=741\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 741
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10W_STATUS=FAIL\nRC=742\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 742
    fi
    if [ ! -f "$project/src/foldbindrl/terminal/structure_reward.py" ] || \
       [ ! -f "$project/src/foldbindrl/workers/esmfold_batch.py" ] || \
       [ ! -f "$project/src/foldbindrl/model/packing_policy_features.py" ]; then
        printf 'STAGE_10W_STATUS=FAIL\nRC=743\nREASON=STAGE_10A_10B_OR_10U_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 743
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10W_STATUS=FAIL\nRC=744\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 744
    fi
    mkdir -p "$payload/src/foldbindrl/terminal" "$payload/scripts/data" \
        "$payload/tests/unit/terminal" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 744

    cat >"$payload/src/foldbindrl/terminal/production_workplan.py" <<'PY'
"""Packing-bound, cache-first, two-tier structure terminal evaluation workplans."""

from __future__ import annotations

import hashlib
import json
import os
from collections import defaultdict
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.model.packing_policy_features import PACKING_POLICY_FEATURE_CONTRACT
from foldbindrl.terminal.structure_reward import (
    StructureRewardConfig,
    complex_cache_key,
)
from foldbindrl.workers.esmfold_batch import (
    ESMFoldRecordStore,
    esmfold_config_fingerprint,
)


TERMINAL_WORKPLAN_CONTRACT = "packing-bound-structure-terminal-workplan-v1"


class ProductionTerminalWorkplanError(ValueError):
    pass


def _fingerprint(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def monomer_evaluation_key(
    *, prediction_cache_key: str, scaffold_structure_sha256: str,
    evaluator_version: str, metric_config_fingerprint: str,
) -> str:
    if any(len(value) != 64 for value in (
        prediction_cache_key, scaffold_structure_sha256, metric_config_fingerprint,
    )) or not evaluator_version:
        raise ProductionTerminalWorkplanError("monomer evaluation identity is incomplete")
    return _fingerprint({
        "contract": "scaffold-conditioned-monomer-evaluation-key-v1",
        "prediction_cache_key": prediction_cache_key,
        "scaffold_structure_sha256": scaffold_structure_sha256,
        "evaluator_version": evaluator_version,
        "metric_config_fingerprint": metric_config_fingerprint,
    })


def pose_conditioned_complex_evaluation_key(
    *, prediction_cache_key: str, target_patch_sha256: str,
    scaffold_structure_sha256: str, pose_fingerprint: str,
    evaluator_version: str, metric_config_fingerprint: str,
) -> str:
    if any(len(value) != 64 for value in (
        prediction_cache_key, target_patch_sha256, scaffold_structure_sha256,
        pose_fingerprint, metric_config_fingerprint,
    )) or not evaluator_version:
        raise ProductionTerminalWorkplanError("pose-conditioned complex identity is incomplete")
    return _fingerprint({
        "contract": "pose-conditioned-complex-evaluation-key-v1",
        "prediction_cache_key": prediction_cache_key,
        "target_patch_sha256": target_patch_sha256,
        "scaffold_structure_sha256": scaffold_structure_sha256,
        "pose_fingerprint": pose_fingerprint,
        "evaluator_version": evaluator_version,
        "metric_config_fingerprint": metric_config_fingerprint,
    })


def terminal_evaluation_key(
    *, root_id: str, monomer_evaluation_key_value: str,
    complex_evaluation_key_value: str, packing_feature_fingerprint: str,
) -> str:
    if any(len(value) != 64 for value in (
        root_id, monomer_evaluation_key_value,
        complex_evaluation_key_value, packing_feature_fingerprint,
    )):
        raise ProductionTerminalWorkplanError("terminal evaluation identity is incomplete")
    return _fingerprint({
        "contract": "packing-bound-terminal-evaluation-key-v1",
        "root_id": root_id,
        "monomer_evaluation_key": monomer_evaluation_key_value,
        "complex_evaluation_key": complex_evaluation_key_value,
        "packing_feature_fingerprint": packing_feature_fingerprint,
    })


@dataclass(frozen=True, slots=True)
class ProductionTerminalWorkplanConfig:
    esmfold_num_recycles: int = 4
    esmfold_chunk_size: int = 128
    esmfold_max_tokens_per_batch: int = 1024
    boltz_provider_id: str = "boltz2-cli-complex-v1"
    boltz_model_version: str = "boltz2"
    boltz_recycling_steps: int = 3
    boltz_sampling_steps: int = 200
    boltz_diffusion_samples: int = 1
    monomer_evaluator_version: str = "hhh-full-monomer-gate-v1"
    complex_evaluator_version: str = "pose-patch-interface-evaluator-v1"

    def __post_init__(self) -> None:
        if min(
            self.esmfold_num_recycles, self.esmfold_chunk_size,
            self.esmfold_max_tokens_per_batch, self.boltz_recycling_steps,
            self.boltz_sampling_steps, self.boltz_diffusion_samples,
        ) < 1:
            raise ProductionTerminalWorkplanError("terminal worker limits must be positive")
        if not all((
            self.boltz_provider_id, self.boltz_model_version,
            self.monomer_evaluator_version, self.complex_evaluator_version,
        )):
            raise ProductionTerminalWorkplanError("terminal worker identity is incomplete")


class ProductionTerminalWorkplanBuilder:
    def __init__(self, config: ProductionTerminalWorkplanConfig | None = None) -> None:
        self.config = config or ProductionTerminalWorkplanConfig()

    def build(
        self,
        *,
        project_root: str | Path,
        source_contexts: Mapping[str, Any],
        source_context_sha256: str,
        verified_contexts: Mapping[str, Any],
        verified_context_sha256: str,
        packing_roots: Mapping[str, Any],
        packing_root_sha256: str,
        packing_features: Mapping[str, Any],
        packing_feature_sha256: str,
        target_manifest: str | Path,
        target_patch: str | Path,
    ) -> dict[str, Any]:
        if source_contexts.get("contract") != "generalized-multi-scaffold-pose-context-collection-v1":
            raise ProductionTerminalWorkplanError("source-context contract is unsupported")
        if verified_contexts.get("contract") != "rotamer-verified-mcts-context-collection-v1":
            raise ProductionTerminalWorkplanError("verified-context contract is unsupported")
        if packing_roots.get("contract") != "packing-bound-mcts-seed-root-collection-v1":
            raise ProductionTerminalWorkplanError("packing-root contract is unsupported")
        if packing_features.get("contract") != PACKING_POLICY_FEATURE_CONTRACT:
            raise ProductionTerminalWorkplanError("packing-feature contract is unsupported")
        if verified_contexts.get("source_context_artifact_sha256") != source_context_sha256:
            raise ProductionTerminalWorkplanError("verified contexts do not bind source contexts")
        if packing_roots.get("verified_context_artifact_sha256") != verified_context_sha256:
            raise ProductionTerminalWorkplanError("packing roots do not bind verified contexts")
        if packing_features.get("verified_context_artifact_sha256") != verified_context_sha256 \
                or packing_features.get("packing_seed_root_artifact_sha256") != packing_root_sha256:
            raise ProductionTerminalWorkplanError("packing features do not bind contexts and roots")
        if packing_features.get("policy_value_packing_feature_status") != "COMPLETE" \
                or packing_roots.get("packing_terminal_consistency_gate_ready") is not True:
            raise ProductionTerminalWorkplanError("packing or terminal-consistency gate is incomplete")
        target_ids = {
            source_contexts.get("target_id"), verified_contexts.get("target_id"),
            packing_roots.get("target_id"), packing_features.get("target_id"),
        }
        if len(target_ids) != 1:
            raise ProductionTerminalWorkplanError("source target IDs differ")
        manifest_path, patch_path = Path(target_manifest).resolve(), Path(target_patch).resolve()
        if not manifest_path.is_file() or not patch_path.is_file():
            raise ProductionTerminalWorkplanError("target manifest or patch is absent")
        manifest_sha, patch_sha = sha256_file(manifest_path), sha256_file(patch_path)
        receptor_sha = str(source_contexts["receptor_sha256"])
        if receptor_sha != str(verified_contexts["receptor_sha256"]):
            raise ProductionTerminalWorkplanError("source and verified receptor digests differ")
        static_by_id = {
            str(value["scaffold_static_id"]): value for value in source_contexts["scaffolds"]
        }
        source_by_id = {
            str(value["context_id"]): value for value in source_contexts["contexts"]
        }
        verified_by_id = {
            str(value["context_id"]): value for value in verified_contexts["contexts"]
        }
        feature_by_root = {
            str(value["root_id"]): value for value in packing_features["records"]
        }
        roots = packing_roots.get("roots")
        if not isinstance(roots, list) or not roots:
            raise ProductionTerminalWorkplanError("packing root collection is empty")
        if len(feature_by_root) != len(packing_features["records"]):
            raise ProductionTerminalWorkplanError("packing feature root IDs are not unique")
        reward_config = StructureRewardConfig()
        metric_config_fingerprint = _fingerprint({
            "contract": "interface-first-structure-metric-config-v1",
            "config": asdict(reward_config),
        })
        esmfold_config = esmfold_config_fingerprint(
            model_version="esmfold_v1",
            num_recycles=self.config.esmfold_num_recycles,
            chunk_size=self.config.esmfold_chunk_size,
            max_tokens=self.config.esmfold_max_tokens_per_batch,
        )
        boltz_config = _fingerprint({
            "contract": "boltz2-complex-cli-config-v1",
            "model_version": self.config.boltz_model_version,
            "recycling_steps": self.config.boltz_recycling_steps,
            "sampling_steps": self.config.boltz_sampling_steps,
            "diffusion_samples": self.config.boltz_diffusion_samples,
            "msa_policy": "LOCAL_OR_PRECOMPUTED_ONLY_NO_REMOTE_SERVER",
        })
        monomer_store = ESMFoldRecordStore(project_root)
        monomer_requests: dict[str, dict[str, Any]] = {}
        complex_requests: dict[str, dict[str, Any]] = {}
        monomer_request_roots: dict[str, list[str]] = defaultdict(list)
        complex_request_roots: dict[str, list[str]] = defaultdict(list)
        candidates = []
        monomer_cache_hit_count = 0
        for root in sorted(roots, key=lambda value: (
            int(value["packing_rank"]), -int(value["packing_assignment_count"]),
            str(value["root_id"]),
        )):
            root_id, verified_id = str(root["root_id"]), str(root["context_id"])
            verified_context, feature_record = verified_by_id.get(verified_id), feature_by_root.get(root_id)
            if verified_context is None or feature_record is None:
                raise ProductionTerminalWorkplanError("root lacks verified context or packing features")
            source_id = str(verified_context["source_context_id"])
            source_context = source_by_id.get(source_id)
            static_id = str(verified_context["scaffold_static_id"])
            static = static_by_id.get(static_id)
            if source_context is None or static is None \
                    or str(root["source_context_id"]) != source_id \
                    or str(root["scaffold_static_id"]) != static_id:
                raise ProductionTerminalWorkplanError("root source-context/scaffold references differ")
            sequence = str(root["initial_mcts_state"]["sequence"])
            if feature_record.get("sequence") != sequence \
                    or not feature_record.get("terminal_compatible_packing_fingerprints"):
                raise ProductionTerminalWorkplanError("root lacks terminal-compatible packing features")
            monomer_prediction_key = monomer_store.request_key(sequence, esmfold_config)
            monomer_cached = monomer_store.load(monomer_prediction_key) is not None
            monomer_cache_hit_count += int(monomer_cached)
            monomer_eval_key = monomer_evaluation_key(
                prediction_cache_key=monomer_prediction_key,
                scaffold_structure_sha256=str(static["structure_sha256"]),
                evaluator_version=self.config.monomer_evaluator_version,
                metric_config_fingerprint=metric_config_fingerprint,
            )
            complex_prediction_key = complex_cache_key(
                receptor_sha256=receptor_sha,
                binder_sequence=sequence,
                provider_id=self.config.boltz_provider_id,
                model_version=self.config.boltz_model_version,
                config_fingerprint=boltz_config,
            )
            pose_fingerprint = _fingerprint({
                "contract": "expected-scaffold-pose-v1",
                "source_context_id": source_id,
                "pose_id": source_context["pose_id"],
                "scaffold_structure_sha256": static["structure_sha256"],
                "rigid_body_transform": source_context["rigid_body_transform"],
            })
            complex_eval_key = pose_conditioned_complex_evaluation_key(
                prediction_cache_key=complex_prediction_key,
                target_patch_sha256=patch_sha,
                scaffold_structure_sha256=str(static["structure_sha256"]),
                pose_fingerprint=pose_fingerprint,
                evaluator_version=self.config.complex_evaluator_version,
                metric_config_fingerprint=metric_config_fingerprint,
            )
            terminal_key = terminal_evaluation_key(
                root_id=root_id,
                monomer_evaluation_key_value=monomer_eval_key,
                complex_evaluation_key_value=complex_eval_key,
                packing_feature_fingerprint=str(feature_record["dynamic_feature_fingerprint"]),
            )
            monomer_requests.setdefault(monomer_prediction_key, {
                "request_cache_key": monomer_prediction_key,
                "sequence": sequence,
                "sequence_length": len(sequence),
                "cache_status": "HIT_VERIFIED" if monomer_cached else "MISS",
                "provider_id": monomer_store.provider_id,
                "model_version": monomer_store.model_version,
                "config_fingerprint": esmfold_config,
            })
            complex_requests.setdefault(complex_prediction_key, {
                "request_cache_key": complex_prediction_key,
                "receptor_sha256": receptor_sha,
                "binder_sequence": sequence,
                "binder_sequence_length": len(sequence),
                "provider_id": self.config.boltz_provider_id,
                "model_version": self.config.boltz_model_version,
                "config_fingerprint": boltz_config,
                "submission_status": "BLOCKED_BY_MONOMER_GATE",
            })
            monomer_request_roots[monomer_prediction_key].append(root_id)
            complex_request_roots[complex_prediction_key].append(root_id)
            candidates.append({
                "terminal_key": terminal_key,
                "root_id": root_id,
                "context_id": verified_id,
                "source_context_id": source_id,
                "scaffold_static_id": static_id,
                "scaffold_id": root["scaffold_id"],
                "pose_id": source_context["pose_id"],
                "pose_fingerprint": pose_fingerprint,
                "sequence": sequence,
                "packing_feature_fingerprint": feature_record["dynamic_feature_fingerprint"],
                "terminal_compatible_packing_fingerprints": feature_record[
                    "terminal_compatible_packing_fingerprints"
                ],
                "monomer_prediction_cache_key": monomer_prediction_key,
                "monomer_prediction_cache_status": "HIT_VERIFIED" if monomer_cached else "MISS",
                "monomer_evaluation_key": monomer_eval_key,
                "monomer_stage_status": (
                    "EVALUATION_PENDING" if monomer_cached else "PREDICTION_PENDING"
                ),
                "complex_prediction_cache_key": complex_prediction_key,
                "complex_evaluation_key": complex_eval_key,
                "complex_stage_status": "BLOCKED_BY_MONOMER_GATE",
                "terminal_status": "PENDING_MONOMER_GATE",
                "mcts_backup_count": 0,
                "rl_replay_record_count": 0,
            })
        for key, request in monomer_requests.items():
            request["root_ids"] = sorted(monomer_request_roots[key])
        for key, request in complex_requests.items():
            request["root_ids"] = sorted(complex_request_roots[key])
        if len({value["terminal_key"] for value in candidates}) != len(candidates):
            raise ProductionTerminalWorkplanError("terminal evaluation key collision")
        core = {
            "contract": TERMINAL_WORKPLAN_CONTRACT,
            "target_id": next(iter(target_ids)),
            "receptor_sha256": receptor_sha,
            "source_context_artifact_sha256": source_context_sha256,
            "verified_context_artifact_sha256": verified_context_sha256,
            "packing_seed_root_artifact_sha256": packing_root_sha256,
            "packing_feature_artifact_sha256": packing_feature_sha256,
            "target_manifest_sha256": manifest_sha,
            "target_patch_sha256": patch_sha,
            "config": asdict(self.config),
            "metric_config": asdict(reward_config),
            "metric_config_fingerprint": metric_config_fingerprint,
            "esmfold_config_fingerprint": esmfold_config,
            "boltz_config_fingerprint": boltz_config,
            "candidate_count": len(candidates),
            "unique_sequence_count": len({value["sequence"] for value in candidates}),
            "monomer_prediction_request_count": len(monomer_requests),
            "monomer_prediction_cache_hit_count": monomer_cache_hit_count,
            "complex_prediction_request_count": len(complex_requests),
            "complex_evaluation_count": len(candidates),
            "monomer_requests": [monomer_requests[key] for key in sorted(monomer_requests)],
            "complex_requests": [complex_requests[key] for key in sorted(complex_requests)],
            "candidates": candidates,
            "evaluation_order": [
                "PACKING_TERMINAL_CONSISTENCY",
                "ESMFOLD_MONOMER_HHH_HARD_GATE",
                "BOLTZ_COMPLEX_VALIDITY_GATE",
                "POSE_PATCH_INTERFACE_REWARD",
                "EXACTLY_ONE_MCTS_BACKUP",
            ],
            "monomer_reward_contribution": False,
            "complex_interface_primary_reward": True,
            "boltz_submission_count": 0,
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_terminal_workplan_status": "READY",
            "real_esmfold_execution_status": "PENDING",
            "real_boltz_execution_status": "BLOCKED_BY_MONOMER_GATE",
            "production_terminal_evaluator_status": "PENDING_EVIDENCE",
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        return {**core, "workplan_fingerprint": _fingerprint(core)}


class ProductionTerminalWorkplanStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "terminal_workplans"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != TERMINAL_WORKPLAN_CONTRACT:
            raise ProductionTerminalWorkplanError("unsupported terminal workplan contract")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        path = self.root / f"{artifact_sha}.json"
        if path.exists() and path.read_bytes() != payload:
            raise ProductionTerminalWorkplanError("content-addressed workplan collision")
        if not path.exists():
            temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, path)
        if sha256_file(path) != artifact_sha:
            raise ProductionTerminalWorkplanError("terminal workplan round-trip digest mismatch")
        return path, artifact_sha
PY

    cat >"$payload/scripts/data/build_structure_terminal_workplan.py" <<'PY'
#!/usr/bin/env python3
"""Build a real packing-bound two-tier terminal-evaluation workplan."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.model.packing_policy_features import PACKING_POLICY_FEATURE_CONTRACT
from foldbindrl.terminal.production_workplan import (
    ProductionTerminalWorkplanBuilder,
    ProductionTerminalWorkplanConfig,
    ProductionTerminalWorkplanError,
    ProductionTerminalWorkplanStore,
)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-seed-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--target-patch", required=True, type=Path)
    parser.add_argument("--esmfold-num-recycles", type=int, default=4)
    parser.add_argument("--esmfold-chunk-size", type=int, default=128)
    parser.add_argument("--esmfold-max-tokens-per-batch", type=int, default=1024)
    parser.add_argument("--boltz-recycling-steps", type=int, default=3)
    parser.add_argument("--boltz-sampling-steps", type=int, default=200)
    parser.add_argument("--boltz-diffusion-samples", type=int, default=1)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    try:
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        verified_path, verified = load_content_addressed(
            args.verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
        )
        root_path, roots = load_content_addressed(
            args.packing_seed_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        feature_path, features = load_content_addressed(
            args.packing_feature_artifact, PACKING_POLICY_FEATURE_CONTRACT,
        )
        config = ProductionTerminalWorkplanConfig(
            esmfold_num_recycles=args.esmfold_num_recycles,
            esmfold_chunk_size=args.esmfold_chunk_size,
            esmfold_max_tokens_per_batch=args.esmfold_max_tokens_per_batch,
            boltz_recycling_steps=args.boltz_recycling_steps,
            boltz_sampling_steps=args.boltz_sampling_steps,
            boltz_diffusion_samples=args.boltz_diffusion_samples,
        )
        document = ProductionTerminalWorkplanBuilder(config).build(
            project_root=args.project_root,
            source_contexts=contexts,
            source_context_sha256=context_path.stem,
            verified_contexts=verified,
            verified_context_sha256=verified_path.stem,
            packing_roots=roots,
            packing_root_sha256=root_path.stem,
            packing_features=features,
            packing_feature_sha256=feature_path.stem,
            target_manifest=args.target_manifest,
            target_patch=args.target_patch,
        )
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha = ProductionTerminalWorkplanStore(args.project_root).write(document)
            roundtrip = cache_path.is_file() and cache_path.stem == artifact_sha
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "unique_sequence_count": document["unique_sequence_count"],
            "monomer_prediction_request_count": document["monomer_prediction_request_count"],
            "monomer_prediction_cache_hit_count": document["monomer_prediction_cache_hit_count"],
            "complex_prediction_request_count": document["complex_prediction_request_count"],
            "complex_evaluation_count": document["complex_evaluation_count"],
            "boltz_submission_count": document["boltz_submission_count"],
            "mcts_backup_count": document["mcts_backup_count"],
            "rl_replay_record_count": document["rl_replay_record_count"],
            "production_terminal_workplan_status": document[
                "production_terminal_workplan_status"
            ],
            "real_esmfold_execution_status": document["real_esmfold_execution_status"],
            "real_boltz_execution_status": document["real_boltz_execution_status"],
            "production_terminal_evaluator_status": document[
                "production_terminal_evaluator_status"
            ],
            "production_mcts_eligible": document["production_mcts_eligible"],
            "production_rl_training_eligible": document[
                "production_rl_training_eligible"
            ],
            "workplan_fingerprint": document["workplan_fingerprint"],
            "roundtrip_verified": roundtrip,
            "written": bool(args.write),
        }, sort_keys=True))
        return 0
    except (ProductionTerminalWorkplanError, OSError, TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/terminal/test_production_terminal_workplan.py" <<'PY'
from foldbindrl.terminal.production_workplan import (
    monomer_evaluation_key,
    pose_conditioned_complex_evaluation_key,
)


def test_pose_conditioned_complex_keys_do_not_alias_different_scaffold_poses():
    common = {
        "prediction_cache_key": "a" * 64,
        "target_patch_sha256": "b" * 64,
        "scaffold_structure_sha256": "c" * 64,
        "evaluator_version": "pose-v1",
        "metric_config_fingerprint": "d" * 64,
    }
    first = pose_conditioned_complex_evaluation_key(
        **common, pose_fingerprint="e" * 64,
    )
    second = pose_conditioned_complex_evaluation_key(
        **common, pose_fingerprint="f" * 64,
    )
    assert first != second


def test_monomer_evaluation_is_scaffold_conditioned_but_prediction_can_be_reused():
    common = {
        "prediction_cache_key": "a" * 64,
        "evaluator_version": "monomer-v1",
        "metric_config_fingerprint": "d" * 64,
    }
    first = monomer_evaluation_key(
        **common, scaffold_structure_sha256="b" * 64,
    )
    second = monomer_evaluation_key(
        **common, scaffold_structure_sha256="c" * 64,
    )
    assert first != second
PY

    cat >"$payload/docs/architecture/production_terminal_workplan.md" <<'MD'
# Packing-bound production terminal workplan

Stage 10W replaces the early generalized-root terminal boundary with a workplan bound to rotamer-verified contexts,
packing-bound roots and packing policy features. ESMFold predictions are deduplicated by sequence, but monomer
evaluation remains scaffold-conditioned. Boltz predictions are deduplicated by receptor/sequence, while complex
evaluation is conditioned on target patch, expected scaffold structure and expected rigid-body pose.

The execution order is non-compensatory: packing consistency, ESMFold HHH monomer hard gate, Boltz complex validity
gate, pose/patch interface reward, and exactly one MCTS backup. A monomer score never contributes positive reward and a
failed monomer cannot be rescued by a complex score. Boltz requests are planned but remain blocked until monomer gate
evidence exists. Workplan creation performs no model inference, MCTS backup or RL replay write.
MD

    install -m 0644 "$payload/src/foldbindrl/terminal/production_workplan.py" \
        "$project/src/foldbindrl/terminal/production_workplan.py" >>"$log_file" 2>&1 || return 745
    install -m 0750 "$payload/scripts/data/build_structure_terminal_workplan.py" \
        "$project/scripts/data/build_structure_terminal_workplan.py" >>"$log_file" 2>&1 || return 745
    install -m 0644 "$payload/tests/unit/terminal/test_production_terminal_workplan.py" \
        "$project/tests/unit/terminal/test_production_terminal_workplan.py" >>"$log_file" 2>&1 || return 745
    install -m 0644 "$payload/docs/architecture/production_terminal_workplan.md" \
        "$project/docs/architecture/production_terminal_workplan.md" >>"$log_file" 2>&1 || return 745

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" \
        "$project/tests/unit/input" "$project/tests/unit/scaffold_library" \
        "$project/tests/unit/topology" "$project/tests/unit/interaction_field" \
        "$project/tests/unit/pose" "$project/tests/unit/prior" \
        "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" \
        "$project/tests/unit/terminal" "$project/tests/unit/workers" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10W_STATUS=FAIL\nRC=746\nTEST_RC=%s\nREASON=TERMINAL_WORKPLAN_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 746
    fi
    rm -rf -- "$payload"
    printf 'STAGE_10W_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nPACKING_BOUND_TERMINAL_WORKPLAN_READY=true\nSEQUENCE_DEDUPLICATED_ESMFOLD_REQUESTS_READY=true\nSCAFFOLD_CONDITIONED_MONOMER_EVALUATION_KEYS_READY=true\nRECEPTOR_SEQUENCE_DEDUPLICATED_BOLTZ_REQUESTS_READY=true\nPOSE_PATCH_CONDITIONED_COMPLEX_EVALUATION_KEYS_READY=true\nNON_COMPENSATORY_TWO_TIER_ORDER_READY=true\nEXACTLY_ONE_BACKUP_CONTRACT_READY=true\nREAL_TERMINAL_WORKPLAN_BUILD_PENDING=true\nREAL_ESMFOLD_EXECUTION_PENDING=true\nREAL_BOLTZ_EXECUTION_BLOCKED_BY_MONOMER_GATE=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
