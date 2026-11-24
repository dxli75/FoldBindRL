"""用 Biopython 读取 receptor PDB/mmCIF，并建立稳定的链与残基索引。"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any

from Bio.PDB import MMCIFParser, PDBParser
from Bio.PDB.Polypeptide import is_aa


class StructureLoadError(ValueError):
    """结构文件不可读、格式不支持或不含有效模型。"""


@dataclass(frozen=True, order=True, slots=True)
class ResidueKey:
    """PDB/mmCIF 残基身份；保留 insertion code，避免 42 与 42A 混淆。"""

    sequence_number: int
    insertion_code: str = ""

    def __post_init__(self) -> None:
        code = self.insertion_code.strip()
        if len(code) > 1:
            raise ValueError("insertion_code must contain at most one character")
        object.__setattr__(self, "insertion_code", code)

    def label(self) -> str:
        return f"{self.sequence_number}{self.insertion_code}"


@dataclass(frozen=True, slots=True)
class LoadedStructure:
    """已加载 receptor 以及供校验使用的不可变索引。"""

    source_path: Path
    structure_format: str
    structure: Any
    first_model: Any
    chain_residues: dict[str, frozenset[ResidueKey]]

    @property
    def chain_ids(self) -> tuple[str, ...]:
        return tuple(sorted(self.chain_residues))


class StructureLoader:
    """读取 PDB/mmCIF；当前输入层只索引第一个 model 的标准氨基酸。"""

    _PDB_SUFFIXES = frozenset({".pdb", ".ent"})
    _MMCIF_SUFFIXES = frozenset({".cif", ".mmcif"})

    def load(self, source: str | Path) -> LoadedStructure:
        path = Path(source).expanduser().resolve(strict=False)
        if not path.is_file():
            raise StructureLoadError(f"structure file does not exist: {path}")
        suffix = path.suffix.lower()
        if suffix in self._PDB_SUFFIXES:
            parser, structure_format = PDBParser(QUIET=True), "pdb"
        elif suffix in self._MMCIF_SUFFIXES:
            parser, structure_format = MMCIFParser(QUIET=True), "mmcif"
        else:
            raise StructureLoadError(f"unsupported structure format: {path.suffix}")
        try:
            structure = parser.get_structure(path.stem, str(path))
            first_model = next(structure.get_models())
        except (OSError, KeyError, StopIteration, ValueError) as error:
            raise StructureLoadError(f"cannot parse structure {path}: {error}") from error

        chain_residues: dict[str, frozenset[ResidueKey]] = {}
        for chain in first_model:
            residues = frozenset(
                ResidueKey(int(residue.id[1]), str(residue.id[2]).strip())
                for residue in chain
                if is_aa(residue, standard=False) and str(residue.id[0]).strip() in {"", " "}
            )
            if residues:
                chain_residues[str(chain.id)] = residues
        if not chain_residues:
            raise StructureLoadError(f"no standard polymer amino-acid chains found: {path}")
        return LoadedStructure(path, structure_format, structure, first_model, chain_residues)
