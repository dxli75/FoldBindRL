"""骨架库原始结构文件的确定性、只读审计。

这里产生的是事实清单和风险信号，不是可用于检索的 ScaffoldRecord。尤其不能仅凭文件名
把条目认定为 GENERIC_MONOMER；来源分类必须在后续 provenance gate 中显式审核。
"""

from __future__ import annotations

import hashlib
import json
import os
import tempfile
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable

from Bio.Data.PDBData import protein_letters_3to1_extended
from Bio.PDB import MMCIFParser, PDBParser
from Bio.PDB.Polypeptide import is_aa


SCAFFOLD_AUDIT_VERSION = "1.0.0-dev0"
_STRUCTURE_SUFFIXES = frozenset({".pdb", ".ent", ".cif", ".mmcif"})
_LEAKAGE_TERMS = (
    "binder",
    "bound",
    "complex",
    "design",
    "docked",
    "target",
    "af3",
    "alphafold3",
    "boltz",
)


class ScaffoldAuditError(ValueError):
    """审计根目录、输出目标或原子写入不满足安全要求。"""


@dataclass(frozen=True, slots=True)
class ScaffoldFileAudit:
    """单个原始结构文件的事实审计记录。"""

    relative_path: str
    structure_format: str
    file_size_bytes: int
    sha256: str
    parse_status: str
    model_count: int
    protein_chain_count: int
    chain_lengths: dict[str, int]
    chain_sequences: dict[str, str]
    total_protein_residues: int
    source_category: str
    leakage_signals: tuple[str, ...]
    parse_error: str | None = None


@dataclass(frozen=True, slots=True)
class ScaffoldLibraryAudit:
    """完整 raw inventory；entries 按 POSIX 相对路径稳定排序。"""

    audit_version: str
    raw_root: str
    generated_at_utc: str
    inventory_sha256: str
    structure_file_count: int
    parse_pass_count: int
    parse_fail_count: int
    unknown_source_count: int
    leakage_signal_count: int
    entries: tuple[ScaffoldFileAudit, ...]

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _sha256(path: Path, chunk_size: int = 1024 * 1024) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(chunk_size):
            digest.update(chunk)
    return digest.hexdigest()


def _format_for(path: Path) -> str:
    return "pdb" if path.suffix.lower() in {".pdb", ".ent"} else "mmcif"


def _leakage_signals(relative_path: str) -> tuple[str, ...]:
    lowered = relative_path.lower()
    return tuple(term for term in _LEAKAGE_TERMS if term in lowered)


def _protein_residues(chain: Any) -> Iterable[Any]:
    return (
        residue
        for residue in chain
        if is_aa(residue, standard=False) and str(residue.id[0]).strip() in {"", " "}
    )


def _sequence(residues: list[Any]) -> str:
    return "".join(
        protein_letters_3to1_extended.get(str(residue.get_resname()).upper(), "X")
        for residue in residues
    )


def _audit_file(path: Path, raw_root: Path) -> ScaffoldFileAudit:
    relative = path.relative_to(raw_root).as_posix()
    structure_format = _format_for(path)
    file_hash = _sha256(path)
    file_size = path.stat().st_size
    signals = _leakage_signals(relative)
    try:
        parser = PDBParser(QUIET=True) if structure_format == "pdb" else MMCIFParser(QUIET=True)
        structure = parser.get_structure(path.stem, str(path))
        models = list(structure.get_models())
        if not models:
            raise ValueError("structure contains no models")
        chain_lengths: dict[str, int] = {}
        chain_sequences: dict[str, str] = {}
        for chain in models[0]:
            residues = list(_protein_residues(chain))
            if residues:
                chain_id = str(chain.id)
                chain_lengths[chain_id] = len(residues)
                chain_sequences[chain_id] = _sequence(residues)
        if not chain_lengths:
            raise ValueError("first model contains no polymer amino-acid chains")
        return ScaffoldFileAudit(
            relative_path=relative,
            structure_format=structure_format,
            file_size_bytes=file_size,
            sha256=file_hash,
            parse_status="PASS",
            model_count=len(models),
            protein_chain_count=len(chain_lengths),
            chain_lengths=chain_lengths,
            chain_sequences=chain_sequences,
            total_protein_residues=sum(chain_lengths.values()),
            source_category="UNKNOWN",
            leakage_signals=signals,
        )
    except Exception as error:  # 文件级失败必须进入报告，不能中止整个大型资源审计。
        return ScaffoldFileAudit(
            relative_path=relative,
            structure_format=structure_format,
            file_size_bytes=file_size,
            sha256=file_hash,
            parse_status="FAIL",
            model_count=0,
            protein_chain_count=0,
            chain_lengths={},
            chain_sequences={},
            total_protein_residues=0,
            source_category="UNKNOWN",
            leakage_signals=signals,
            parse_error=f"{type(error).__name__}: {error}",
        )


def _inventory_hash(entries: tuple[ScaffoldFileAudit, ...]) -> str:
    """仅绑定相对路径和文件哈希；生成时间不影响稳定资源身份。"""
    digest = hashlib.sha256()
    for entry in entries:
        digest.update(entry.relative_path.encode("utf-8"))
        digest.update(b"\0")
        digest.update(entry.sha256.encode("ascii"))
        digest.update(b"\n")
    return digest.hexdigest()


def audit_scaffold_library(raw_root: str | Path) -> ScaffoldLibraryAudit:
    """只读扫描 raw_root，不创建或修改任何资源文件。"""
    root = Path(raw_root).expanduser().resolve(strict=False)
    if not root.is_dir():
        raise ScaffoldAuditError(f"scaffold raw root is not a directory: {root}")
    paths = sorted(
        (
            path
            for path in root.rglob("*")
            if path.is_file() and path.suffix.lower() in _STRUCTURE_SUFFIXES
        ),
        key=lambda item: item.relative_to(root).as_posix(),
    )
    entries = tuple(_audit_file(path, root) for path in paths)
    pass_count = sum(entry.parse_status == "PASS" for entry in entries)
    fail_count = len(entries) - pass_count
    return ScaffoldLibraryAudit(
        audit_version=SCAFFOLD_AUDIT_VERSION,
        raw_root=str(root),
        generated_at_utc=datetime.now(timezone.utc).isoformat(),
        inventory_sha256=_inventory_hash(entries),
        structure_file_count=len(entries),
        parse_pass_count=pass_count,
        parse_fail_count=fail_count,
        unknown_source_count=len(entries),
        leakage_signal_count=sum(bool(entry.leakage_signals) for entry in entries),
        entries=entries,
    )


def write_audit_manifest(
    audit: ScaffoldLibraryAudit,
    destination: str | Path,
    *,
    overwrite: bool = False,
) -> Path:
    """在目标目录内临时写入并 os.replace，避免产生半截 JSON。"""
    output = Path(destination).expanduser().resolve(strict=False)
    if output.exists() and not overwrite:
        raise ScaffoldAuditError(f"manifest already exists (use explicit overwrite): {output}")
    output.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary_name = tempfile.mkstemp(
        prefix=f".{output.name}.", suffix=".tmp", dir=output.parent
    )
    temporary = Path(temporary_name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
            json.dump(audit.to_dict(), stream, ensure_ascii=False, indent=2, sort_keys=True)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, output)
    except Exception:
        temporary.unlink(missing_ok=True)
        raise
    return output
