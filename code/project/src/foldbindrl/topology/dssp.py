"""Bridge structure coordinates to normalized DSSP assignments for topology adapters."""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Protocol, runtime_checkable

from Bio.PDB import MMCIFParser, PDBParser
from Bio.PDB.DSSP import DSSP


class DsspAnnotationError(ValueError):
    """DSSP executable, structure input, parsing, or chain selection failed."""


@dataclass(frozen=True, order=True, slots=True)
class DsspResidue:
    """Normalized per-residue DSSP record with an unambiguous structure identifier."""

    dssp_index: int
    chain_id: str
    sequence_number: int
    insertion_code: str
    amino_acid: str
    secondary_structure: str
    relative_accessibility: float | None
    phi: float | None
    psi: float | None

    def __post_init__(self) -> None:
        code = self.insertion_code.strip()
        if len(code) > 1:
            raise ValueError("insertion_code must contain at most one character")
        object.__setattr__(self, "insertion_code", code)
        if len(self.amino_acid) != 1:
            raise ValueError("amino_acid must be one character")
        if len(self.secondary_structure) != 1:
            raise ValueError("secondary_structure must be one character")


@dataclass(frozen=True, slots=True)
class DsspAnnotation:
    """Immutable structure annotation and provenance used by topology normalization."""

    structure_path: Path
    structure_sha256: str
    model_index: int
    executable_path: Path
    executable_version: str
    residues: tuple[DsspResidue, ...]
    annotation_sha256: str

    @property
    def chain_ids(self) -> tuple[str, ...]:
        return tuple(dict.fromkeys(residue.chain_id for residue in self.residues))

    def for_chain(self, chain_id: str) -> tuple[DsspResidue, ...]:
        selected = tuple(residue for residue in self.residues if residue.chain_id == chain_id)
        if not selected:
            raise DsspAnnotationError(
                f"DSSP chain {chain_id!r} not found; available chains: {self.chain_ids}"
            )
        return selected

    def sequence_for_chain(self, chain_id: str) -> str:
        return "".join(residue.amino_acid for residue in self.for_chain(chain_id))

    def secondary_structure_for_chain(self, chain_id: str) -> str:
        return "".join(residue.secondary_structure for residue in self.for_chain(chain_id))


@runtime_checkable
class DsspProvider(Protocol):
    """Dependency boundary allowing cached or resident implementations later."""

    def annotate(self, structure_path: str | Path, *, model_index: int = 0) -> DsspAnnotation: ...


def _file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _optional_float(value: Any) -> float | None:
    if value is None or str(value).upper() in {"NA", "NAN", "NONE"}:
        return None
    return float(value)


def _normalize_records(dssp: Mapping[Any, Any]) -> tuple[DsspResidue, ...]:
    records: list[DsspResidue] = []
    for key in dssp.keys():
        chain_id, residue_id = key
        value = dssp[key]
        secondary = str(value[2]).strip().upper() or "-"
        records.append(
            DsspResidue(
                dssp_index=int(value[0]),
                chain_id=str(chain_id),
                sequence_number=int(residue_id[1]),
                insertion_code=str(residue_id[2]).strip(),
                amino_acid=str(value[1]).upper(),
                secondary_structure=secondary,
                relative_accessibility=_optional_float(value[3]),
                phi=_optional_float(value[4]),
                psi=_optional_float(value[5]),
            )
        )
    records.sort(key=lambda record: record.dssp_index)
    if not records:
        raise DsspAnnotationError("DSSP returned no residues")
    if len({record.dssp_index for record in records}) != len(records):
        raise DsspAnnotationError("DSSP returned duplicate residue indices")
    return tuple(records)


def _annotation_hash(
    structure_hash: str,
    model_index: int,
    executable_version: str,
    residues: tuple[DsspResidue, ...],
) -> str:
    document = {
        "contract": "foldbindrl-dssp-v1",
        "structure_sha256": structure_hash,
        "model_index": model_index,
        "executable_version": executable_version,
        "residues": [
            {
                "dssp_index": item.dssp_index,
                "chain_id": item.chain_id,
                "sequence_number": item.sequence_number,
                "insertion_code": item.insertion_code,
                "amino_acid": item.amino_acid,
                "secondary_structure": item.secondary_structure,
                "relative_accessibility": item.relative_accessibility,
                "phi": item.phi,
                "psi": item.psi,
            }
            for item in residues
        ],
    }
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


class DsspRunner:
    """Single-structure mkdssp adapter; executable location is injected at runtime."""

    _PDB_SUFFIXES = frozenset({".pdb", ".ent"})
    _MMCIF_SUFFIXES = frozenset({".cif", ".mmcif"})

    def __init__(self, executable: str | Path) -> None:
        path = Path(executable).expanduser()
        if not path.is_absolute():
            raise DsspAnnotationError(f"mkdssp executable must be an absolute path: {path}")
        self.executable = path.resolve(strict=False)

    def _validate_executable(self) -> None:
        if not self.executable.is_file() or not os.access(self.executable, os.X_OK):
            raise DsspAnnotationError(f"mkdssp executable is not executable: {self.executable}")

    def _executable_version(self) -> str:
        try:
            completed = subprocess.run(
                [str(self.executable), "--version"],
                capture_output=True,
                text=True,
                timeout=10,
                check=False,
            )
        except (OSError, subprocess.SubprocessError) as error:
            raise DsspAnnotationError(f"cannot query mkdssp version: {error}") from error
        text = (completed.stdout or completed.stderr).strip().splitlines()
        if completed.returncode != 0 or not text:
            raise DsspAnnotationError(
                f"mkdssp --version failed with return code {completed.returncode}"
            )
        return text[0]

    @classmethod
    def _load_model(cls, source: Path, model_index: int) -> Any:
        suffix = source.suffix.lower()
        if suffix in cls._PDB_SUFFIXES:
            parser = PDBParser(QUIET=True)
        elif suffix in cls._MMCIF_SUFFIXES:
            parser = MMCIFParser(QUIET=True)
        else:
            raise DsspAnnotationError(f"unsupported structure format: {source.suffix}")
        try:
            structure = parser.get_structure(source.stem, str(source))
            models = list(structure.get_models())
        except (OSError, KeyError, ValueError) as error:
            raise DsspAnnotationError(f"cannot parse structure {source}: {error}") from error
        if model_index < 0 or model_index >= len(models):
            raise DsspAnnotationError(
                f"model_index {model_index} outside available range [0, {len(models)})"
            )
        return models[model_index]

    def annotate(self, structure_path: str | Path, *, model_index: int = 0) -> DsspAnnotation:
        source = Path(structure_path).expanduser().resolve(strict=False)
        if not source.is_file():
            raise DsspAnnotationError(f"structure file does not exist: {source}")
        self._validate_executable()
        structure_hash = _file_sha256(source)
        version = self._executable_version()
        model = self._load_model(source, model_index)
        try:
            dssp = DSSP(model, str(source), dssp=str(self.executable))
            residues = _normalize_records(dssp)
        except DsspAnnotationError:
            raise
        except Exception as error:
            raise DsspAnnotationError(f"mkdssp annotation failed for {source}: {error}") from error
        return DsspAnnotation(
            structure_path=source,
            structure_sha256=structure_hash,
            model_index=model_index,
            executable_path=self.executable,
            executable_version=version,
            residues=residues,
            annotation_sha256=_annotation_hash(structure_hash, model_index, version, residues),
        )
