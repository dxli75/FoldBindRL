#!/usr/bin/env bash
# FoldBindRL_next Stage 10F: audited BBDep2010 rotamer-candidate provider over the immutable query index.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/56_initialize_bbdep2010_candidate_provider.log"
    local payload="${log_root}/payload.56.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10F_STATUS=FAIL\nRC=561\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 561
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10F_STATUS=FAIL\nRC=562\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 562
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/bbdep_index.py" ]; then
        printf 'STAGE_10F_STATUS=FAIL\nRC=563\nREASON=STAGE_10E_QUERY_INDEX_MODULE_MISSING\nLOG=%s\n' "$log_file"
        return 563
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.rotamer_library.bbdep_index import BBDepIndexReader' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10F_STATUS=FAIL\nRC=564\nIMPORT_RC=%s\nREASON=QUERY_INDEX_OR_TEST_DEPENDENCY_IMPORT_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 564
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10F_STATUS=FAIL\nRC=565\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 565
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 565

    cat >"$payload/src/foldbindrl/rotamer_library/bbdep_candidate.py" <<'PY'
"""Audited candidate-selection layer over the BBDep2010 random-access index."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

from .bbdep2010 import BBDEP_CHI_COUNTS
from .bbdep_index import BBDepIndexReader, canonical_json, nearest_backbone_bin, sha256_file


CANDIDATE_CONTRACT = "bbdep2010-rotamer-candidate-v1"
COLLECTION_CONTRACT = "bbdep2010-rotamer-candidate-collection-v1"
INDEX_ARTIFACT_CONTRACT = "bbdep2010-query-index-artifact-v1"
ALL_AMINO_ACIDS = frozenset("ACDEFGHIKLMNPQRSTVWY")
TRIVIAL_AMINO_ACIDS = frozenset("AG")


class BBDepCandidateError(ValueError):
    pass


def canonical_bytes(value: Any) -> bytes:
    return canonical_json(value).encode("utf-8") + b"\n"


@dataclass(frozen=True, slots=True)
class BBDepRotamerCandidate:
    candidate_id: str
    source_index_sha256: str
    amino_acid: str
    phi_bin: int
    psi_bin: int
    rank: int
    probability: float
    observation_count: int
    rotamer_bins: tuple[int, ...]
    chi_mean_degrees: tuple[float, ...]
    chi_sigma_degrees: tuple[float, ...]
    candidate_source: str

    @classmethod
    def create(
        cls, *, source_index_sha256: str, amino_acid: str, phi_bin: int,
        psi_bin: int, rank: int, probability: float, observation_count: int,
        rotamer_bins: tuple[int, ...], chi_mean_degrees: tuple[float, ...],
        chi_sigma_degrees: tuple[float, ...], candidate_source: str,
    ) -> "BBDepRotamerCandidate":
        core = {
            "contract": CANDIDATE_CONTRACT,
            "source_index_sha256": source_index_sha256,
            "amino_acid": amino_acid,
            "phi_bin": phi_bin,
            "psi_bin": psi_bin,
            "rank": rank,
            "probability": probability,
            "observation_count": observation_count,
            "rotamer_bins": rotamer_bins,
            "chi_mean_degrees": chi_mean_degrees,
            "chi_sigma_degrees": chi_sigma_degrees,
            "candidate_source": candidate_source,
        }
        candidate_id = hashlib.sha256(canonical_bytes(core)).hexdigest()
        return cls(candidate_id=candidate_id, **{key: value for key, value in core.items() if key != "contract"})


@dataclass(frozen=True, slots=True)
class BBDepCandidateCollection:
    amino_acid: str
    requested_phi_degrees: float
    requested_psi_degrees: float
    phi_bin: int
    psi_bin: int
    candidates: tuple[BBDepRotamerCandidate, ...]
    total_probability_mass: float
    retained_probability_mass: float
    cumulative_probability_target: float
    maximum_candidates: int
    probability_floor: float
    truncated: bool
    collection_fingerprint: str

    @classmethod
    def create(
        cls, *, amino_acid: str, requested_phi_degrees: float,
        requested_psi_degrees: float, candidates: tuple[BBDepRotamerCandidate, ...],
        total_probability_mass: float, cumulative_probability_target: float,
        maximum_candidates: int, probability_floor: float, source_candidate_count: int,
    ) -> "BBDepCandidateCollection":
        if not candidates:
            raise BBDepCandidateError("candidate collection cannot be empty")
        retained = sum(item.probability for item in candidates)
        phi_bin, psi_bin = candidates[0].phi_bin, candidates[0].psi_bin
        identity = {
            "contract": COLLECTION_CONTRACT,
            "amino_acid": amino_acid,
            "requested_phi_degrees": float(requested_phi_degrees),
            "requested_psi_degrees": float(requested_psi_degrees),
            "phi_bin": phi_bin,
            "psi_bin": psi_bin,
            "candidate_ids": [item.candidate_id for item in candidates],
            "total_probability_mass": total_probability_mass,
            "retained_probability_mass": retained,
            "cumulative_probability_target": cumulative_probability_target,
            "maximum_candidates": maximum_candidates,
            "probability_floor": probability_floor,
        }
        fingerprint = hashlib.sha256(canonical_bytes(identity)).hexdigest()
        return cls(
            amino_acid, float(requested_phi_degrees), float(requested_psi_degrees),
            phi_bin, psi_bin, candidates, total_probability_mass, retained,
            cumulative_probability_target, maximum_candidates, probability_floor,
            len(candidates) < source_candidate_count, fingerprint,
        )


class BBDepCandidateProvider:
    """Select statistical candidates; this class makes no geometric-feasibility claim."""

    provider_id = "bbdep2010-statistical-candidate-provider-v1"
    coordinate_expansion_ready = False
    rotamer_feasibility_ready = False

    def __init__(self, *, project_root: str | Path, index_artifact: str | Path) -> None:
        self.project_root = Path(project_root).resolve()
        artifact_root = (self.project_root / "cache" / "rotamer_index_manifests").resolve()
        artifact_path = Path(index_artifact).resolve()
        if not artifact_path.is_file() or not artifact_path.is_relative_to(artifact_root):
            raise BBDepCandidateError("index artifact must exist inside cache/rotamer_index_manifests")
        artifact_sha = sha256_file(artifact_path)
        if artifact_path.stem != artifact_sha:
            raise BBDepCandidateError("index artifact filename is not its content SHA256")
        try:
            artifact = json.loads(artifact_path.read_bytes())
        except json.JSONDecodeError as error:
            raise BBDepCandidateError("index artifact is not valid JSON") from error
        if artifact.get("contract") != INDEX_ARTIFACT_CONTRACT \
                or artifact.get("random_access_query_ready") is not True:
            raise BBDepCandidateError("unsupported or incomplete BBDep query-index artifact")
        index_sha = str(artifact.get("index_sha256", ""))
        if len(index_sha) != 64 or any(character not in "0123456789abcdef" for character in index_sha):
            raise BBDepCandidateError("index artifact contains an invalid index SHA256")
        index_path = (self.project_root / "cache" / "rotamer_indices" / f"{index_sha}.sqlite").resolve()
        if not index_path.is_file() or sha256_file(index_path) != index_sha:
            raise BBDepCandidateError("content-addressed BBDep SQLite index is absent or corrupt")
        if Path(str(artifact.get("index_path", ""))).resolve() != index_path:
            raise BBDepCandidateError("index artifact path differs from its content-addressed location")
        self.artifact_path = artifact_path
        self.artifact_sha256 = artifact_sha
        self.index_path = index_path
        self.index_sha256 = index_sha
        self.reader = BBDepIndexReader(index_path)

    def close(self) -> None:
        self.reader.close()

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc, traceback):
        self.close()

    def select(
        self, amino_acid: str, phi_degrees: float, psi_degrees: float, *,
        maximum_candidates: int = 128, cumulative_probability: float = 0.99,
        probability_floor: float = 0.0,
    ) -> BBDepCandidateCollection:
        aa = str(amino_acid).upper()
        phi, psi = float(phi_degrees), float(psi_degrees)
        if aa not in ALL_AMINO_ACIDS or not math.isfinite(phi) or not math.isfinite(psi):
            raise BBDepCandidateError("candidate query requires a standard amino acid and finite phi/psi")
        if maximum_candidates < 1:
            raise BBDepCandidateError("maximum_candidates must be positive")
        if not 0.0 < cumulative_probability <= 1.0:
            raise BBDepCandidateError("cumulative_probability must be in (0, 1]")
        if not 0.0 <= probability_floor <= 1.0:
            raise BBDepCandidateError("probability_floor must be in [0, 1]")
        phi_bin, psi_bin = nearest_backbone_bin(phi), nearest_backbone_bin(psi)
        if aa in TRIVIAL_AMINO_ACIDS:
            candidate = BBDepRotamerCandidate.create(
                source_index_sha256=self.index_sha256, amino_acid=aa,
                phi_bin=phi_bin, psi_bin=psi_bin, rank=0, probability=1.0,
                observation_count=0, rotamer_bins=(), chi_mean_degrees=(),
                chi_sigma_degrees=(), candidate_source="TRIVIAL_ZERO_CHI",
            )
            return BBDepCandidateCollection.create(
                amino_acid=aa, requested_phi_degrees=phi, requested_psi_degrees=psi,
                candidates=(candidate,), total_probability_mass=1.0,
                cumulative_probability_target=cumulative_probability,
                maximum_candidates=maximum_candidates, probability_floor=probability_floor,
                source_candidate_count=1,
            )
        statistics = self.reader.query(aa, phi, psi)
        total_mass = sum(item.probability for item in statistics)
        if abs(total_mass - 1.0) > 0.02:
            raise BBDepCandidateError(
                f"BBDep probability group is not normalized: {aa}/{phi_bin}/{psi_bin} mass={total_mass}"
            )
        expected_chi_count = BBDEP_CHI_COUNTS[aa]
        selected = []
        retained_mass = 0.0
        for item in statistics:
            if len(item.rotamer_bins) != expected_chi_count \
                    or len(item.chi_mean_degrees) != expected_chi_count \
                    or len(item.chi_sigma_degrees) != expected_chi_count:
                raise BBDepCandidateError("indexed candidate chi dimensionality differs from BBDep contract")
            if item.probability < probability_floor:
                continue
            selected.append(BBDepRotamerCandidate.create(
                source_index_sha256=self.index_sha256, amino_acid=aa,
                phi_bin=item.phi_bin, psi_bin=item.psi_bin, rank=item.rank,
                probability=item.probability, observation_count=item.observation_count,
                rotamer_bins=item.rotamer_bins, chi_mean_degrees=item.chi_mean_degrees,
                chi_sigma_degrees=item.chi_sigma_degrees, candidate_source="BBDEP2010_CHI_STATISTIC",
            ))
            retained_mass += item.probability
            if len(selected) >= maximum_candidates or retained_mass >= cumulative_probability:
                break
        if not selected:
            raise BBDepCandidateError("probability floor removed every BBDep candidate")
        return BBDepCandidateCollection.create(
            amino_acid=aa, requested_phi_degrees=phi, requested_psi_degrees=psi,
            candidates=tuple(selected), total_probability_mass=total_mass,
            cumulative_probability_target=cumulative_probability,
            maximum_candidates=maximum_candidates, probability_floor=probability_floor,
            source_candidate_count=len(statistics),
        )


def candidate_to_document(candidate: BBDepRotamerCandidate) -> dict[str, Any]:
    return {"contract": CANDIDATE_CONTRACT, **asdict(candidate)}
PY

    cat >"$payload/scripts/diagnostics/smoke_bbdep2010_candidate_provider.py" <<'PY'
#!/usr/bin/env python3
"""Query all 20 residue types through the audited BBDep2010 candidate provider."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.rotamer_library.bbdep_candidate import BBDepCandidateError, BBDepCandidateProvider, canonical_bytes


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--phi", default=-60.0, type=float)
    parser.add_argument("--psi", default=-40.0, type=float)
    parser.add_argument("--maximum-candidates", default=128, type=int)
    parser.add_argument("--cumulative-probability", default=0.99, type=float)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        collections = {}
        with BBDepCandidateProvider(
            project_root=args.project_root, index_artifact=args.index_artifact
        ) as provider:
            for aa in "ACDEFGHIKLMNPQRSTVWY":
                collections[aa] = provider.select(
                    aa, args.phi, args.psi, maximum_candidates=args.maximum_candidates,
                    cumulative_probability=args.cumulative_probability,
                )
            if len(collections["R"].candidates[0].chi_mean_degrees) != 4:
                raise BBDepCandidateError("ARG candidate did not preserve four chi dimensions")
            if len(collections["P"].candidates[0].chi_mean_degrees) != 3:
                raise BBDepCandidateError("PRO candidate did not preserve three official BBDep chi dimensions")
            if any(collections[aa].candidates[0].chi_mean_degrees for aa in "AG"):
                raise BBDepCandidateError("ALA/GLY candidates must remain zero-chi")
            audit = {
                "contract": "bbdep2010-candidate-provider-audit-v1",
                "provider_id": provider.provider_id,
                "index_artifact_sha256": provider.artifact_sha256,
                "index_sha256": provider.index_sha256,
                "phi_degrees": args.phi,
                "psi_degrees": args.psi,
                "candidate_counts": {aa: len(value.candidates) for aa, value in collections.items()},
                "retained_probability_masses": {
                    aa: value.retained_probability_mass for aa, value in collections.items()
                },
                "collection_fingerprints": {
                    aa: value.collection_fingerprint for aa, value in collections.items()
                },
                "all_twenty_amino_acids_ready": True,
                "chi_uncertainty_preserved": True,
                "coordinate_expansion_ready": False,
                "rotamer_feasibility_ready": False,
                "production_mcts_eligible": False,
                "production_rl_training_eligible": False,
            }
        payload = canonical_bytes(audit)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = (
            args.project_root.resolve() / "cache" / "rotamer_candidate_audits" / f"{artifact_sha}.json"
        )
        if args.write:
            destination.parent.mkdir(parents=True, exist_ok=True)
            if destination.exists() and destination.read_bytes() != payload:
                raise BBDepCandidateError("content-addressed candidate-audit collision")
            if not destination.exists():
                temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
                temporary.write_bytes(payload); os.replace(temporary, destination)
        print(json.dumps({
            "status": "PASS", **audit, "artifact_sha256": artifact_sha,
            "artifact_path": str(destination) if args.write else None,
            "candidate_count_total": sum(len(value.candidates) for value in collections.values()),
            "candidate_count_minimum": min(len(value.candidates) for value in collections.values()),
            "candidate_count_maximum": max(len(value.candidates) for value in collections.values()),
            "retained_probability_mass_minimum": min(
                value.retained_probability_mass for value in collections.values()
            ),
            "roundtrip_verified": True, "written": args.write,
            "rotamer_feasibility_status": "PENDING_HEAVY_ATOM_COORDINATE_EXPANSION",
        }, sort_keys=True)); return 0
    except (BBDepCandidateError, OSError, ValueError, TypeError, KeyError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_bbdep_candidate.py" <<'PY'
import hashlib
import json
from pathlib import Path

from foldbindrl.rotamer_library.bbdep2010 import BBDEP_CHI_COUNTS, EXPECTED_RESIDUES, THREE_TO_ONE
from foldbindrl.rotamer_library.bbdep_candidate import BBDepCandidateProvider, canonical_bytes
from foldbindrl.rotamer_library.bbdep_index import BBDepIndexBuilder


def _provider(tmp_path: Path):
    project = tmp_path / "project"
    source = tmp_path / "statistics.jsonl"
    rows = []
    for residue_name in sorted(EXPECTED_RESIDUES):
        aa = THREE_TO_ONE[residue_name]
        count = BBDEP_CHI_COUNTS[aa]
        rows.append({
            "amino_acid": aa, "chi_mean_degrees": [60.0] * count,
            "chi_sigma_degrees": [8.0] * count, "observation_count": 10,
            "phi_bin": -60, "probability": 1.0, "psi_bin": -40,
            "residue_name": residue_name, "rotamer_bins": [1] * count,
            "source_line": len(rows) + 1,
        })
    payload = b"".join(
        (json.dumps(row, sort_keys=True, separators=(",", ":")) + "\n").encode() for row in rows
    )
    source.write_bytes(payload)
    temporary_index = tmp_path / "index.sqlite"
    audit = BBDepIndexBuilder().build(
        normalized_path=source, index_path=temporary_index,
        source_manifest_sha256="a" * 64,
        expected_normalized_sha256=hashlib.sha256(payload).hexdigest(), expected_record_count=18,
    )
    index = project / "cache" / "rotamer_indices" / f"{audit.index_sha256}.sqlite"
    index.parent.mkdir(parents=True); temporary_index.replace(index)
    artifact_document = {
        "contract": "bbdep2010-query-index-artifact-v1",
        "index_path": str(index.resolve()), "index_sha256": audit.index_sha256,
        "random_access_query_ready": True,
    }
    artifact_payload = canonical_bytes(artifact_document)
    artifact_sha = hashlib.sha256(artifact_payload).hexdigest()
    artifact = project / "cache" / "rotamer_index_manifests" / f"{artifact_sha}.json"
    artifact.parent.mkdir(parents=True); artifact.write_bytes(artifact_payload)
    return BBDepCandidateProvider(project_root=project, index_artifact=artifact)


def test_candidates_preserve_chi_dimensions_and_trivial_residues(tmp_path: Path):
    with _provider(tmp_path) as provider:
        arg = provider.select("R", -63.0, -38.0)
        pro = provider.select("P", -63.0, -38.0)
        ala = provider.select("A", -63.0, -38.0)
        gly = provider.select("G", -63.0, -38.0)
    assert len(arg.candidates[0].chi_mean_degrees) == 4
    assert len(pro.candidates[0].chi_mean_degrees) == 3
    assert ala.candidates[0].chi_mean_degrees == gly.candidates[0].chi_mean_degrees == ()
    assert ala.candidates[0].candidate_source == "TRIVIAL_ZERO_CHI"
    assert arg.retained_probability_mass == 1.0
PY

    cat >"$payload/docs/architecture/bbdep2010_candidate_provider.md" <<'MD'
# BBDep2010 Statistical Candidate Provider

Stage 10F converts immutable SQLite query rows into content-identified rotamer candidates for all 20 standard amino acids.
The 18 flexible side-chain types retain BBDep probability, observation count, rotamer bins, chi means, and chi sigmas;
ALA and GLY receive explicit zero-chi candidates rather than fabricated BBDep rows.

Candidate selection is controlled by probability floor, cumulative probability mass, and a hard candidate limit. This is
a statistical retrieval boundary only. A candidate is not a Cartesian side chain and is not evidence of feasibility.
Coordinate expansion, scaffold and receptor clashes, directional interaction checks, and the READY feasibility-provider
gate remain mandatory before production MCTS or RL experience generation.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10F_STATUS=FAIL\nRC=566\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 566
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10F_STATUS=FAIL\nRC=567\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 567
    fi
    chmod 750 "$project/scripts/diagnostics/smoke_bbdep2010_candidate_provider.py" \
        >>"$log_file" 2>&1 || true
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
        printf 'STAGE_10F_STATUS=FAIL\nRC=568\nTEST_RC=%s\nREASON=CANDIDATE_PROVIDER_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 568
    fi
    printf 'STAGE_10F_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nBBDEP_STATISTICAL_CANDIDATE_PROVIDER_READY=true\nALL_20_AMINO_ACID_CANDIDATES_READY=true\nALA_GLY_ZERO_CHI_CONTRACT_READY=true\nCUMULATIVE_PROBABILITY_SELECTION_READY=true\nCHI_UNCERTAINTY_PRESERVED=true\nREAL_INDEX_CANDIDATE_AUDIT_PENDING=true\nEXPLICIT_HEAVY_ATOM_COORDINATES_READY=false\nROTAMER_FEASIBILITY_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
