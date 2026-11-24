"""验证 Cao 2021 scaffold release 的文件集合与官方元数据是否自洽。"""

from __future__ import annotations

import hashlib
import json
import os
import tempfile
from collections import Counter
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


CAO_RELEASE_CATALOG_VERSION = "1.0.0-dev0"
_REQUIRED_METADATA = (
    "all_scaffolds.list",
    "all_scaffolds.seq",
    "historic_names.list",
    "recommended_scaffolds.list",
    "README",
)


class CaoReleaseError(ValueError):
    """发布包目录缺失、元数据不一致或输出目标不安全。"""


@dataclass(frozen=True, slots=True)
class CaoReleaseCatalog:
    """Cao 发布包的完整性与 provenance（来源沿袭）目录。"""

    catalog_version: str
    release_name: str
    scaffold_root: str
    generated_at_utc: str
    status: str
    provenance_status: str
    retrieval_admission: str
    structure_count: int
    listed_count: int
    sequence_count: int
    recommended_count: int
    historic_mapping_count: int
    topology_counts: dict[str, int]
    recommended_topology_counts: dict[str, int]
    metadata_sha256: dict[str, str]
    release_fingerprint: str
    errors: tuple[str, ...]

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _nonempty_lines(path: Path) -> list[str]:
    with path.open("r", encoding="utf-8") as stream:
        return [line.strip() for line in stream if line.strip()]


def _duplicates(values: list[str]) -> list[str]:
    return sorted(value for value, count in Counter(values).items() if count > 1)


def _path_topology(relative_path: str) -> str:
    parts = Path(relative_path).parts
    return parts[0] if len(parts) > 1 else "UNSCOPED"


def _counter_dict(values: list[str]) -> dict[str, int]:
    return dict(sorted(Counter(values).items()))


def _release_fingerprint(metadata_hashes: dict[str, str], pdb_paths: list[str]) -> str:
    """绑定官方元数据和稳定 PDB 路径集合；逐文件内容哈希由 Stage 3A manifest 负责。"""
    digest = hashlib.sha256()
    for name, value in sorted(metadata_hashes.items()):
        digest.update(f"META\0{name}\0{value}\n".encode("utf-8"))
    for relative in pdb_paths:
        digest.update(f"PDB\0{relative}\n".encode("utf-8"))
    return digest.hexdigest()


def validate_cao_release(scaffold_root: str | Path) -> CaoReleaseCatalog:
    """只读验证解压后的 supplemental_files/scaffolds 目录。"""
    root = Path(scaffold_root).expanduser().resolve(strict=False)
    if not root.is_dir():
        raise CaoReleaseError(f"Cao scaffold root is not a directory: {root}")
    missing_metadata = [name for name in _REQUIRED_METADATA if not (root / name).is_file()]
    if missing_metadata:
        raise CaoReleaseError(f"required Cao metadata missing: {missing_metadata}")

    errors: list[str] = []
    metadata_hashes = {name: _sha256(root / name) for name in _REQUIRED_METADATA}
    actual_paths = sorted(
        path.relative_to(root).as_posix()
        for path in root.rglob("*.pdb")
        if path.is_file()
    )
    listed_paths = _nonempty_lines(root / "all_scaffolds.list")
    recommended_paths = _nonempty_lines(root / "recommended_scaffolds.list")

    sequence_lines = _nonempty_lines(root / "all_scaffolds.seq")
    if not sequence_lines or sequence_lines[0].split()[:2] != ["scaffold_sequence", "scaffold_name"]:
        errors.append("all_scaffolds.seq header is invalid")
        sequence_records: list[tuple[str, str]] = []
    else:
        sequence_records = []
        for line_number, line in enumerate(sequence_lines[1:], start=2):
            fields = line.split()
            if len(fields) != 2:
                errors.append(f"all_scaffolds.seq malformed line {line_number}")
                continue
            sequence_records.append((fields[0], fields[1]))

    historic_lines = _nonempty_lines(root / "historic_names.list")
    historic_count = 0
    if not historic_lines or historic_lines[0].split()[:2] != ["new_name", "historic_name"]:
        errors.append("historic_names.list header is invalid")
    else:
        historic_count = len(historic_lines) - 1

    duplicate_listed = _duplicates(listed_paths)
    duplicate_recommended = _duplicates(recommended_paths)
    sequence_names = [name for _, name in sequence_records]
    duplicate_sequence_names = _duplicates(sequence_names)
    if duplicate_listed:
        errors.append(f"duplicate paths in all_scaffolds.list: {len(duplicate_listed)}")
    if duplicate_recommended:
        errors.append(f"duplicate paths in recommended_scaffolds.list: {len(duplicate_recommended)}")
    if duplicate_sequence_names:
        errors.append(f"duplicate names in all_scaffolds.seq: {len(duplicate_sequence_names)}")

    actual_set, listed_set = set(actual_paths), set(listed_paths)
    if actual_set != listed_set:
        errors.append(
            "PDB/list mismatch: "
            f"unlisted_files={len(actual_set - listed_set)}, missing_files={len(listed_set - actual_set)}"
        )
    if not set(recommended_paths).issubset(listed_set):
        errors.append(
            f"recommended entries outside all_scaffolds.list: {len(set(recommended_paths) - listed_set)}"
        )
    actual_stems = {Path(path).stem for path in actual_paths}
    if set(sequence_names) != actual_stems:
        errors.append(
            "sequence/PDB mismatch: "
            f"sequences_without_pdb={len(set(sequence_names) - actual_stems)}, "
            f"pdb_without_sequence={len(actual_stems - set(sequence_names))}"
        )
    invalid_sequences = sum(
        not sequence or any(residue not in "ACDEFGHIKLMNPQRSTVWY" for residue in sequence)
        for sequence, _ in sequence_records
    )
    if invalid_sequences:
        errors.append(f"non-canonical or empty sequences: {invalid_sequences}")

    status = "PASS" if not errors else "FAIL"
    return CaoReleaseCatalog(
        catalog_version=CAO_RELEASE_CATALOG_VERSION,
        release_name="cao_2021_robust_de_novo_design_minibinders",
        scaffold_root=str(root),
        generated_at_utc=datetime.now(timezone.utc).isoformat(),
        status=status,
        provenance_status="UPSTREAM_RELEASE_VERIFIED" if status == "PASS" else "UNVERIFIED",
        retrieval_admission="NOT_YET_ADMITTED",
        structure_count=len(actual_paths),
        listed_count=len(listed_paths),
        sequence_count=len(sequence_records),
        recommended_count=len(recommended_paths),
        historic_mapping_count=historic_count,
        topology_counts=_counter_dict([_path_topology(path) for path in actual_paths]),
        recommended_topology_counts=_counter_dict(
            [_path_topology(path) for path in recommended_paths]
        ),
        metadata_sha256=metadata_hashes,
        release_fingerprint=_release_fingerprint(metadata_hashes, actual_paths),
        errors=tuple(errors),
    )


def write_cao_release_catalog(
    catalog: CaoReleaseCatalog,
    destination: str | Path,
    *,
    overwrite: bool = False,
) -> Path:
    """原子写 catalog；失败的 catalog 只允许显式写，CLI 默认禁止。"""
    output = Path(destination).expanduser().resolve(strict=False)
    if output.exists() and not overwrite:
        raise CaoReleaseError(f"catalog already exists (use explicit overwrite): {output}")
    output.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=f".{output.name}.", suffix=".tmp", dir=output.parent
    )
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            json.dump(catalog.to_dict(), stream, ensure_ascii=False, indent=2, sort_keys=True)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, output)
    except Exception:
        temporary.unlink(missing_ok=True)
        raise
    return output
