#!/usr/bin/env bash
# FoldBindRL_next Stage 9L: deterministic generalized seeds and dry-run MCTS roots.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/43_initialize_generalized_seed_mcts_roots.log"
    local payload="${log_root}/payload.43.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9L_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9L_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/context/generalized_multi_scaffold.py" ] || \
       [ ! -f "$project/src/foldbindrl/seed/sequence_seed.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/provider.py" ]; then
        printf 'STAGE_9L_STATUS=FAIL\nRC=331\nREASON=STAGE_8B_9J_OR_9K_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 331
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.context.generalized_multi_scaffold import load_content_addressed; from foldbindrl.seed.sequence_seed import SeedScheme' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9L_STATUS=FAIL\nRC=332\nREASON=DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 332
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/seed" "$payload/scripts/data" \
        "$payload/tests/unit/seed" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 333

    cat >"$payload/src/foldbindrl/seed/generalized_seed_roots.py" <<'PY'
"""Deterministic multi-scaffold seeds and dynamic-only dry-run MCTS root records."""

from __future__ import annotations

import hashlib
import json
import math
import os
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import (
    canonical, load_content_addressed, sha256_file, validate_eligibility,
)
from foldbindrl.seed.sequence_seed import SeedScheme


class GeneralizedSeedError(ValueError):
    pass


SCHEME_ORDER = tuple(SeedScheme)
POLAR = frozenset("DEHKNQRSTY")
HYDROPHOBIC = frozenset("AFILMVWY")
CHARGED = frozenset("DEHKR")


@dataclass(frozen=True, slots=True)
class GeneralizedSeedConfig:
    seed_mutation_limit: int = 6
    initial_mcts_mutation_budget: int = 12
    chemistry_boost: float = 1.20

    def __post_init__(self) -> None:
        if self.seed_mutation_limit < 0:
            raise GeneralizedSeedError("seed mutation limit must be non-negative")
        if self.initial_mcts_mutation_budget < 1:
            raise GeneralizedSeedError("MCTS mutation budget must be positive")
        if not math.isfinite(self.chemistry_boost) or self.chemistry_boost < 1.0:
            raise GeneralizedSeedError("chemistry boost must be finite and at least one")


def _weights(scheme: SeedScheme, amino_acid_order: str, boost: float) -> tuple[float, ...]:
    preferred = {
        SeedScheme.PARENT: frozenset(),
        SeedScheme.ANCHOR_BALANCED: frozenset(),
        SeedScheme.POLAR_NETWORK: POLAR,
        SeedScheme.HYDROPHOBIC_PACKING: HYDROPHOBIC,
        SeedScheme.ELECTROSTATIC_COMPLEMENT: CHARGED,
    }[scheme]
    return tuple(boost if amino_acid in preferred else 1.0 for amino_acid in amino_acid_order)


def _candidate(
    *, parent: str, amino_acid_order: str, legal_mask: Sequence[Sequence[bool]],
    opportunity: Sequence[Sequence[float]], scheme: SeedScheme, config: GeneralizedSeedConfig,
) -> str:
    if scheme is SeedScheme.PARENT or config.seed_mutation_limit == 0:
        return parent
    weights = _weights(scheme, amino_acid_order, config.chemistry_boost)
    proposals = []
    for position, (parent_amino_acid, legal_row, opportunity_row) in enumerate(zip(
        parent, legal_mask, opportunity, strict=True,
    )):
        parent_index = amino_acid_order.index(parent_amino_acid)
        parent_score = float(opportunity_row[parent_index]) * weights[parent_index]
        choices = [
            (float(opportunity_row[index]) * weights[index], -index, amino_acid)
            for index, (amino_acid, allowed) in enumerate(zip(
                amino_acid_order, legal_row, strict=True,
            )) if allowed
        ]
        best_score, _, best_amino_acid = max(choices)
        best_index = amino_acid_order.index(best_amino_acid)
        if (
            best_amino_acid != parent_amino_acid
            and float(opportunity_row[best_index]) > 0.0
            and best_score > parent_score
        ):
            proposals.append((best_score - parent_score, position, best_amino_acid))
    proposals.sort(key=lambda item: (-item[0], item[1], item[2]))
    sequence = list(parent)
    for _, position, amino_acid in proposals[:config.seed_mutation_limit]:
        sequence[position] = amino_acid
    return "".join(sequence)


class GeneralizedSeedRootBuilder:
    def __init__(self, config: GeneralizedSeedConfig | None = None) -> None:
        self.config = config or GeneralizedSeedConfig()

    def build(self, source_sha256: str, context_document: Mapping[str, Any]) -> dict[str, Any]:
        if context_document.get("contract") != "generalized-multi-scaffold-pose-context-collection-v1":
            raise GeneralizedSeedError("unsupported generalized context contract")
        validate_eligibility(context_document)
        eligibility = context_document["eligibility"]
        if eligibility.get("rotamer_provider_readiness") != "DEFERRED":
            raise GeneralizedSeedError("Stage 9L deferred builder requires DEFERRED provider state")
        scaffolds = context_document.get("scaffolds")
        contexts = context_document.get("contexts")
        if not isinstance(scaffolds, list) or not isinstance(contexts, list) or not scaffolds or not contexts:
            raise GeneralizedSeedError("generalized context inventory is empty")
        static_by_id = {str(item["scaffold_static_id"]): item for item in scaffolds}
        if len(static_by_id) != len(scaffolds):
            raise GeneralizedSeedError("duplicate static scaffold identity")
        roots = []
        scheme_index = {scheme.value: index for index, scheme in enumerate(SCHEME_ORDER)}
        for context in contexts:
            context_id = str(context["context_id"])
            static = static_by_id.get(str(context["scaffold_static_id"]))
            if static is None:
                raise GeneralizedSeedError("context refers to an unknown static scaffold")
            parent = str(static["sequence"])
            amino_acid_order = str(static["amino_acid_order"])
            legal_mask = tuple(tuple(bool(value) for value in row) for row in static["legal_action_mask"])
            opportunity = tuple(tuple(float(value) for value in row) for row in context["interaction_opportunity"])
            if amino_acid_order != "ACDEFGHIKLMNPQRSTVWY":
                raise GeneralizedSeedError("amino-acid order is not the frozen L20 contract")
            if len(parent) != len(legal_mask) or len(parent) != len(opportunity):
                raise GeneralizedSeedError("sequence, legal mask, and opportunity lengths differ")
            if any(len(row) != 20 or not any(row) for row in legal_mask):
                raise GeneralizedSeedError("hard legal action mask is not non-empty Lx20")
            if any(len(row) != 20 or any(not math.isfinite(value) or value < 0.0 for value in row)
                   for row in opportunity):
                raise GeneralizedSeedError("interaction opportunity is not finite non-negative Lx20")
            if any(not legal_mask[index][amino_acid_order.index(amino_acid)]
                   for index, amino_acid in enumerate(parent)):
                raise GeneralizedSeedError("parent sequence violates its hard legal mask")
            by_sequence: dict[str, set[str]] = defaultdict(set)
            for scheme in SCHEME_ORDER:
                sequence = _candidate(
                    parent=parent, amino_acid_order=amino_acid_order,
                    legal_mask=legal_mask, opportunity=opportunity,
                    scheme=scheme, config=self.config,
                )
                by_sequence[sequence].add(scheme.value)
            for sequence, schemes in by_sequence.items():
                if len(sequence) != len(parent):
                    raise GeneralizedSeedError("seed changed binder length")
                mutations = tuple(index for index, pair in enumerate(zip(parent, sequence, strict=True))
                                  if pair[0] != pair[1])
                if len(mutations) > self.config.seed_mutation_limit:
                    raise GeneralizedSeedError("seed exceeds initialization mutation limit")
                if any(not legal_mask[index][amino_acid_order.index(sequence[index])]
                       for index in range(len(sequence))):
                    raise GeneralizedSeedError("seed violates hard legal action mask")
                root_identity = {
                    "contract": "generalized-mcts-root-v1",
                    "source_context_artifact_sha256": source_sha256,
                    "context_id": context_id, "sequence": sequence,
                }
                root_id = hashlib.sha256(canonical(root_identity)).hexdigest()
                roots.append({
                    "root_id": root_id, "seed_id": root_id,
                    "context_id": context_id,
                    "scaffold_static_id": static["scaffold_static_id"],
                    "scaffold_id": static["scaffold_id"],
                    "pose_id": context["pose_id"],
                    "global_refine_rank": context["global_refine_rank"],
                    "parent_sequence": parent, "sequence": sequence,
                    "schemes": sorted(schemes, key=scheme_index.__getitem__),
                    "seed_mutation_positions": list(mutations),
                    "seed_mutation_count": len(mutations),
                    "selected_opportunity": round(sum(
                        opportunity[index][amino_acid_order.index(amino_acid)]
                        for index, amino_acid in enumerate(sequence)
                    ), 8),
                    "mutation_opportunity": round(sum(
                        opportunity[index][amino_acid_order.index(sequence[index])]
                        for index in mutations
                    ), 8),
                    "initial_mcts_state": {
                        "context_id": context_id, "sequence": sequence,
                        "mutation_history": [],
                        "remaining_budget": self.config.initial_mcts_mutation_budget,
                    },
                    "search_mode": "DEFERRED_DRY_RUN_ONLY",
                    "production_mcts_eligible": False,
                    "rl_experience_eligible": False,
                })
        roots.sort(key=lambda item: (item["context_id"], item["root_id"]))
        if len({item["root_id"] for item in roots}) != len(roots):
            raise GeneralizedSeedError("root identity collision")
        counts = Counter(item["context_id"] for item in roots)
        if set(counts) != {str(item["context_id"]) for item in contexts}:
            raise GeneralizedSeedError("one or more contexts received no MCTS root")
        inherited_blockers = [
            str(value) for value in eligibility["blocking_gates"]
            if str(value) != "GENERALIZED_SEED_GENERATION_PENDING"
        ]
        if "MCTS_SEARCH_ENGINE_PENDING" not in inherited_blockers:
            inherited_blockers.append("MCTS_SEARCH_ENGINE_PENDING")
        document = {
            "contract": "generalized-multi-scaffold-seed-root-collection-v1",
            "source_context_artifact_sha256": source_sha256,
            "source_context_collection_fingerprint": context_document["collection_fingerprint"],
            "target_id": context_document["target_id"],
            "spec_fingerprint": context_document["spec_fingerprint"],
            "config": {
                "seed_mutation_limit": self.config.seed_mutation_limit,
                "initial_mcts_mutation_budget": self.config.initial_mcts_mutation_budget,
                "chemistry_boost": self.config.chemistry_boost,
            },
            "mcts_root_contract": {
                "dynamic_fields_only": True,
                "fields": ["context_id", "sequence", "mutation_history", "remaining_budget"],
                "static_context_embedded": False,
                "fixed_backbone": True, "fixed_length": True,
                "fixed_topology": True, "fixed_initial_pose": True,
                "substitution_only": True,
                "seed_mutations_are_initialization_not_search_history": True,
            },
            "eligibility": {
                "rotamer_provider_readiness": "DEFERRED",
                "monomer_prescreen_status": "PENDING",
                "dry_run_mcts_roots_ready": True,
                "production_mcts_eligible": False,
                "rl_tensorization_ready": True,
                "rl_experience_eligible": False,
                "production_rl_training_eligible": False,
                "blocking_gates": inherited_blockers,
            },
            "scaffold_count": len(scaffolds), "context_count": len(contexts),
            "root_count": len(roots), "roots": roots,
        }
        fingerprint_core = dict(document)
        document["collection_fingerprint"] = hashlib.sha256(canonical(fingerprint_core)).hexdigest()
        return document


@dataclass(frozen=True, slots=True)
class StoredGeneralizedSeedRoots:
    artifact_sha256: str
    cache_path: Path
    collection_fingerprint: str
    roundtrip_verified: bool


class GeneralizedSeedRootStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "generalized_seed_roots"

    def write(self, document: Mapping[str, Any]) -> StoredGeneralizedSeedRoots:
        if document.get("contract") != "generalized-multi-scaffold-seed-root-collection-v1":
            raise GeneralizedSeedError("unsupported generalized seed-root contract")
        eligibility = document.get("eligibility")
        if not isinstance(eligibility, Mapping):
            raise GeneralizedSeedError("seed-root eligibility is absent")
        if eligibility.get("rotamer_provider_readiness") == "DEFERRED" and (
            eligibility.get("production_mcts_eligible") is not False
            or eligibility.get("rl_experience_eligible") is not False
            or eligibility.get("production_rl_training_eligible") is not False
        ):
            raise GeneralizedSeedError("deferred roots cannot be production MCTS/RL eligible")
        roots = document.get("roots")
        if not isinstance(roots, list) or len(roots) != int(document.get("root_count", -1)):
            raise GeneralizedSeedError("seed-root inventory mismatch")
        if len({str(item.get("root_id", "")) for item in roots}) != len(roots):
            raise GeneralizedSeedError("duplicate root identity")
        fingerprint_core = dict(document)
        supplied_fingerprint = str(fingerprint_core.pop("collection_fingerprint", ""))
        expected_fingerprint = hashlib.sha256(canonical(fingerprint_core)).hexdigest()
        if supplied_fingerprint != expected_fingerprint:
            raise GeneralizedSeedError("seed-root collection fingerprint mismatch")
        payload = canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise GeneralizedSeedError("content-addressed seed-root collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        if sha256_file(output) != digest:
            raise GeneralizedSeedError("seed-root artifact roundtrip failed")
        return StoredGeneralizedSeedRoots(
            digest, output, str(document["collection_fingerprint"]), True,
        )


@dataclass(frozen=True, slots=True)
class LoadedGeneralizedSeedRoots:
    artifact_sha256: str
    target_id: str
    scaffold_count: int
    context_count: int
    root_count: int
    collection_fingerprint: str
    dry_run_mcts_roots_ready: bool
    production_mcts_eligible: bool


class GeneralizedSeedRootReader:
    def load(self, source: str | Path) -> LoadedGeneralizedSeedRoots:
        path, document = load_content_addressed(
            source, "generalized-multi-scaffold-seed-root-collection-v1",
        )
        roots = document.get("roots")
        if not isinstance(roots, list) or len(roots) != int(document.get("root_count", -1)):
            raise GeneralizedSeedError("seed-root inventory mismatch")
        eligibility = document["eligibility"]
        if eligibility.get("rotamer_provider_readiness") == "DEFERRED" \
                and eligibility.get("production_mcts_eligible") is not False:
            raise GeneralizedSeedError("deferred seed roots cannot enter production MCTS")
        return LoadedGeneralizedSeedRoots(
            path.stem, str(document["target_id"]), int(document["scaffold_count"]),
            int(document["context_count"]), int(document["root_count"]),
            str(document["collection_fingerprint"]),
            bool(eligibility["dry_run_mcts_roots_ready"]),
            bool(eligibility["production_mcts_eligible"]),
        )
PY

    cat >"$payload/scripts/data/cache_generalized_seed_mcts_roots.py" <<'PY'
#!/usr/bin/env python3
"""Generate legal deterministic seeds and dynamic-only dry-run MCTS roots."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.seed.generalized_seed_roots import (
    GeneralizedSeedConfig, GeneralizedSeedError, GeneralizedSeedRootBuilder,
    GeneralizedSeedRootStore,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-mutation-limit", type=int, default=6)
    parser.add_argument("--mcts-mutation-budget", type=int, default=12)
    parser.add_argument("--chemistry-boost", type=float, default=1.20)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        context_path, context_document = load_content_addressed(
            args.context_artifact,
            "generalized-multi-scaffold-pose-context-collection-v1",
        )
        config = GeneralizedSeedConfig(
            args.seed_mutation_limit, args.mcts_mutation_budget, args.chemistry_boost,
        )
        document = GeneralizedSeedRootBuilder(config).build(context_path.stem, context_document)
        stored = GeneralizedSeedRootStore(args.project_root).write(document) if args.write else None
        roots = document["roots"]
        mutations = [int(item["seed_mutation_count"]) for item in roots]
        affiliation = Counter(scheme for item in roots for scheme in item["schemes"])
        per_context = Counter(str(item["context_id"]) for item in roots)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "source_context_artifact_sha256": context_path.stem,
            "scaffold_count": document["scaffold_count"],
            "context_count": document["context_count"], "root_count": len(roots),
            "unique_root_id_count": len({item["root_id"] for item in roots}),
            "roots_per_context_minimum": min(per_context.values()),
            "roots_per_context_median": statistics.median(per_context.values()),
            "roots_per_context_maximum": max(per_context.values()),
            "mutation_count_minimum": min(mutations),
            "mutation_count_median": statistics.median(mutations),
            "mutation_count_maximum": max(mutations),
            "parent_root_count": sum(value == 0 for value in mutations),
            "mutated_root_count": sum(value > 0 for value in mutations),
            "scheme_affiliation_counts": dict(sorted(affiliation.items())),
            "initial_mcts_mutation_budget": config.initial_mcts_mutation_budget,
            "mcts_root_dynamic_fields": [
                "context_id", "sequence", "mutation_history", "remaining_budget",
            ],
            "rotamer_provider_readiness": "DEFERRED",
            "monomer_prescreen_status": "PENDING",
            "dry_run_mcts_roots_ready": True,
            "production_mcts_eligible": False,
            "rl_tensorization_ready": True,
            "rl_experience_eligible": False,
            "production_rl_training_eligible": False,
            "collection_fingerprint": document["collection_fingerprint"],
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True)); return 0
    except (GeneralizedSeedError, OSError, TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/seed/test_generalized_seed_roots.py" <<'PY'
from foldbindrl.seed.generalized_seed_roots import (
    GeneralizedSeedConfig, GeneralizedSeedRootBuilder,
)


def _context():
    amino_acids = "ACDEFGHIKLMNPQRSTVWY"
    legal = [[False] * 20 for _ in range(3)]
    for position, parent in enumerate("AAA"):
        legal[position][amino_acids.index(parent)] = True
    legal[1][amino_acids.index("K")] = True
    opportunity = [[0.0] * 20 for _ in range(3)]
    opportunity[1][amino_acids.index("K")] = 1.0
    return {
        "contract": "generalized-multi-scaffold-pose-context-collection-v1",
        "target_id": "target", "spec_fingerprint": "a" * 64,
        "collection_fingerprint": "b" * 64,
        "eligibility": {
            "rotamer_provider_readiness": "DEFERRED",
            "dry_run_mcts_context_ready": True,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "blocking_gates": ["REAL_ROTAMER_FEASIBILITY_DEFERRED"],
        },
        "scaffolds": [{
            "scaffold_static_id": "static", "scaffold_id": "scaffold",
            "sequence": "AAA", "amino_acid_order": amino_acids,
            "legal_action_mask": legal,
        }],
        "contexts": [{
            "context_id": "context", "scaffold_static_id": "static",
            "pose_id": "pose", "global_refine_rank": 1,
            "interaction_opportunity": opportunity,
        }],
    }


def test_generalized_roots_are_deterministic_legal_and_fixed_length() -> None:
    builder = GeneralizedSeedRootBuilder(GeneralizedSeedConfig(seed_mutation_limit=2))
    first = builder.build("c" * 64, _context())
    second = builder.build("c" * 64, _context())
    assert first == second
    assert first["context_count"] == 1 and first["root_count"] >= 1
    assert all(len(root["sequence"]) == 3 for root in first["roots"])
    assert any(root["sequence"] == "AKA" for root in first["roots"])


def test_deferred_roots_never_claim_production_or_rl_experience() -> None:
    document = GeneralizedSeedRootBuilder().build("c" * 64, _context())
    assert document["eligibility"]["dry_run_mcts_roots_ready"]
    assert not document["eligibility"]["production_mcts_eligible"]
    assert not document["eligibility"]["rl_experience_eligible"]
    assert all(not root["production_mcts_eligible"] for root in document["roots"])


def test_seed_mutations_do_not_consume_search_budget() -> None:
    document = GeneralizedSeedRootBuilder(
        GeneralizedSeedConfig(seed_mutation_limit=2, initial_mcts_mutation_budget=7),
    ).build("c" * 64, _context())
    assert all(root["initial_mcts_state"]["remaining_budget"] == 7 for root in document["roots"])
    assert all(root["initial_mcts_state"]["mutation_history"] == [] for root in document["roots"])
PY

    cat >"$payload/docs/architecture/generalized_seed_mcts_roots.md" <<'MD'
# Generalized Seed Sequences and Dry-Run MCTS Roots

Stage 9L converts every Stage 9K context into one or more deterministic, legal, fixed-length sequence roots.

```text
192 static HHH scaffolds + 512 pose contexts
                  |
       parent sequence + hard Lx20 mask
       target-conditioned soft Lx20 opportunity
                  |
     five deterministic chemistry schemes
                  |
        deduplicate identical sequences
                  |
 dynamic-only MCTS root: context_id, sequence,
 mutation_history, remaining_budget
```

The schemes are `PARENT`, `ANCHOR_BALANCED`, `POLAR_NETWORK`, `HYDROPHOBIC_PACKING`, and
`ELECTROSTATIC_COMPLEMENT`. Chemistry weighting can only choose an amino acid already allowed by the hard topology
mask and supported by positive target-conditioned opportunity. It cannot widen the mask or invent an interaction.

Seed mutations establish diverse initial conditions and do not consume the later MCTS search mutation budget. With the
rotamer provider deferred, roots are valid for deterministic search plumbing and tensorization only. They cannot produce
production MCTS decisions or RL replay experience until the real rotamer and monomer gates pass.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9L_STATUS=FAIL\nRC=334\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 334
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9L_STATUS=FAIL\nRC=335\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 335
    fi
    chmod 750 "$project/scripts/data/cache_generalized_seed_mcts_roots.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9L_STATUS=FAIL\nRC=336\nTEST_RC=%s\nREASON=GENERALIZED_SEED_ROOT_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 336
    fi
    printf 'STAGE_9L_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nGENERALIZED_MULTI_SCAFFOLD_SEEDS_READY=true\nDYNAMIC_ONLY_MCTS_ROOTS_READY=true\nLEGAL_MASK_SEED_GATE_READY=true\nDETERMINISTIC_CHEMISTRY_DIVERSITY_READY=true\nDEFERRED_DRY_RUN_MCTS_ROOTS_READY=true\nRL_TENSORIZATION_READY=true\nRL_EXPERIENCE_ELIGIBLE=false\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
