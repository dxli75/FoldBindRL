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
        # Deployment location is derived from project_root and the verified digest.
        # index_path in historical manifests is provenance, not a runtime location.
        # The database SHA256 check above remains mandatory.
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
