#!/usr/bin/env bash
# FoldBindRL_next Stage 3A / Phase 0A：Scaffold Library Raw Audit
#
# 本阶段建立 Cao/通用单体骨架原始资源的只读审计能力，不做规范化、不生成 MCTS 输入：
#   1. 递归盘点 PDB/mmCIF 文件；
#   2. 计算 SHA256、文件大小和稳定相对路径；
#   3. 解析第一个 model，记录链、序列、长度和结构格式；
#   4. 标记可能暗示 target-specific design / complex 的路径关键词；
#   5. 默认 source_category=UNKNOWN，绝不因启发式规则自动晋升为 GENERIC_MONOMER；
#   6. 显式命令才原子写入 resources/scaffold_library/MANIFEST.json。
#
# 部署只运行小型 fixture 单元测试，不扫描也不修改真实 scaffold raw 数据。
# 完整日志写 /tmp/a_3a；终端仅输出 PASS/FAIL 摘要。

stage_3a_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_3a}"
    local log_file="${log_root}/11_initialize_scaffold_library_audit.log"
    local payload="${log_root}/payload"
    local rc=0
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_3A_STATUS=FAIL\nRC=40\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 40
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_3A_STATUS=FAIL\nRC=41\nREASON=PROJECT_OR_PYPROJECT_MISSING\nPROJECT=%s\nLOG=%s\n' "$project" "$log_file"
        return 41
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_3A_STATUS=FAIL\nRC=42\nREASON=PYTHON_NOT_EXECUTABLE\nPYTHON=%s\nLOG=%s\n' "$python_bin" "$log_file"
        return 42
    fi
    if [ ! -f "$project/src/foldbindrl/runtime/paths.py" ] || \
       [ ! -f "$project/src/foldbindrl/schema/scaffold_record.py" ]; then
        printf 'STAGE_3A_STATUS=FAIL\nRC=43\nREASON=STAGE_1_OR_2A_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 43
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import Bio, pytest; from foldbindrl.runtime import ProjectPaths' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_3A_STATUS=FAIL\nRC=44\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 44
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/scaffold_library" \
        "$payload/scripts/data" \
        "$payload/tests/unit/scaffold_library" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=45
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_3A_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/scaffold_library/__init__.py" <<'PY'
"""只读 scaffold library 审计与后续规范化入口。"""

from .audit import (
    SCAFFOLD_AUDIT_VERSION,
    ScaffoldAuditError,
    ScaffoldFileAudit,
    ScaffoldLibraryAudit,
    audit_scaffold_library,
    write_audit_manifest,
)

__all__ = [
    "SCAFFOLD_AUDIT_VERSION",
    "ScaffoldAuditError",
    "ScaffoldFileAudit",
    "ScaffoldLibraryAudit",
    "audit_scaffold_library",
    "write_audit_manifest",
]
PY

    cat >"$payload/src/foldbindrl/scaffold_library/audit.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/audit_scaffold_library.py" <<'PY'
#!/usr/bin/env python3
"""Scaffold raw library 只读审计 CLI；写 manifest 必须显式提供 --write。"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.runtime import ProjectPaths
from foldbindrl.scaffold_library import (
    ScaffoldAuditError,
    audit_scaffold_library,
    write_audit_manifest,
)


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--raw-root", type=Path, help="默认 resources/scaffold_library/raw")
    parser.add_argument("--manifest", type=Path, help="默认 resources/scaffold_library/MANIFEST.json")
    parser.add_argument("--write", action="store_true", help="显式写入 manifest；默认只检查")
    parser.add_argument("--overwrite", action="store_true", help="显式允许替换已有 manifest")
    parser.add_argument("--require-nonempty", action="store_true", help="空 raw library 返回失败")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        raw_root = args.raw_root or paths.resource_root / "scaffold_library" / "raw"
        manifest = args.manifest or paths.resource_root / "scaffold_library" / "MANIFEST.json"
        audit = audit_scaffold_library(raw_root)
        if args.require_nonempty and audit.structure_file_count == 0:
            raise ScaffoldAuditError(f"no PDB/mmCIF files found under {raw_root}")
        output = None
        if args.write:
            output = write_audit_manifest(audit, manifest, overwrite=args.overwrite)
        summary = {
            "status": "PASS" if audit.parse_fail_count == 0 else "REVIEW_REQUIRED",
            "structure_file_count": audit.structure_file_count,
            "parse_pass_count": audit.parse_pass_count,
            "parse_fail_count": audit.parse_fail_count,
            "unknown_source_count": audit.unknown_source_count,
            "leakage_signal_count": audit.leakage_signal_count,
            "inventory_sha256": audit.inventory_sha256,
            "manifest": str(output) if output else None,
        }
        print(json.dumps(summary, sort_keys=True))
        return 0 if audit.parse_fail_count == 0 else 2
    except ScaffoldAuditError as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/scaffold_library/test_audit.py" <<'PY'
import json
from pathlib import Path

import pytest

from foldbindrl.scaffold_library import (
    ScaffoldAuditError,
    audit_scaffold_library,
    write_audit_manifest,
)


PDB = """\
ATOM      1  N   ALA A   1      11.104  13.207  14.099  1.00 20.00           N
ATOM      2  CA  ALA A   1      12.000  12.200  13.500  1.00 20.00           C
ATOM      3  C   ALA A   1      13.200  12.800  12.800  1.00 20.00           C
ATOM      4  N   GLY A   2      14.104  13.207  14.099  1.00 20.00           N
ATOM      5  CA  GLY A   2      15.000  12.200  13.500  1.00 20.00           C
ATOM      6  C   GLY A   2      16.200  12.800  12.800  1.00 20.00           C
TER
END
"""


def test_audit_is_sorted_hashed_and_unknown_by_default(tmp_path: Path) -> None:
    raw = tmp_path / "raw"
    (raw / "z").mkdir(parents=True)
    (raw / "a.pdb").write_text(PDB, encoding="ascii")
    (raw / "z" / "target_design.pdb").write_text(PDB, encoding="ascii")
    audit = audit_scaffold_library(raw)
    assert [entry.relative_path for entry in audit.entries] == ["a.pdb", "z/target_design.pdb"]
    assert audit.parse_pass_count == 2
    assert audit.parse_fail_count == 0
    assert audit.unknown_source_count == 2
    assert audit.entries[0].chain_lengths == {"A": 2}
    assert audit.entries[0].chain_sequences == {"A": "AG"}
    assert audit.entries[1].source_category == "UNKNOWN"
    assert set(audit.entries[1].leakage_signals) == {"design", "target"}
    assert len(audit.inventory_sha256) == 64


def test_broken_file_is_recorded_without_aborting_inventory(tmp_path: Path) -> None:
    raw = tmp_path / "raw"
    raw.mkdir()
    (raw / "broken.pdb").write_text("not a structure\n", encoding="ascii")
    audit = audit_scaffold_library(raw)
    assert audit.structure_file_count == 1
    assert audit.parse_fail_count == 1
    assert audit.entries[0].parse_status == "FAIL"
    assert audit.entries[0].parse_error


def test_manifest_write_is_atomic_and_overwrite_is_explicit(tmp_path: Path) -> None:
    raw = tmp_path / "raw"
    raw.mkdir()
    (raw / "one.pdb").write_text(PDB, encoding="ascii")
    audit = audit_scaffold_library(raw)
    destination = tmp_path / "library" / "MANIFEST.json"
    assert write_audit_manifest(audit, destination) == destination
    document = json.loads(destination.read_text(encoding="utf-8"))
    assert document["inventory_sha256"] == audit.inventory_sha256
    with pytest.raises(ScaffoldAuditError, match="already exists"):
        write_audit_manifest(audit, destination)
    write_audit_manifest(audit, destination, overwrite=True)


def test_missing_raw_root_is_rejected(tmp_path: Path) -> None:
    with pytest.raises(ScaffoldAuditError, match="not a directory"):
        audit_scaffold_library(tmp_path / "missing")
PY

    cat >"$payload/docs/architecture/scaffold_library_raw_audit.md" <<'MD'
# Scaffold Library Raw Audit（Stage 3A / Phase 0A）

本阶段只建立原始骨架资源的事实清单，不把 raw 文件直接转成正式 `ScaffoldRecord`。

```text
resources/scaffold_library/raw/（只读）
        │
        ├─ stable relative path
        ├─ SHA256 / size / format
        ├─ PDB/mmCIF parse status
        ├─ first-model chain / sequence / length
        └─ provenance leakage signals
        │
        ▼
resources/scaffold_library/MANIFEST.json（显式写入）
```

## 为什么全部默认 UNKNOWN

`GENERIC_MONOMER` 是正式检索准入条件，而文件名启发式不能证明来源。路径包含 `target`、`binder`、
`design`、`complex`、`AF3` 或 `Boltz` 只产生待人工/元数据复核的 leakage signal；不会自动判为
`TARGET_SPECIFIC_DESIGN`，更不会自动晋升为 `GENERIC_MONOMER`。

## 当前阶段与后续阶段边界

Stage 3A 记录原始事实与资源 fingerprint。后续规范化阶段才会：

1. 选择规范链并处理多链/多 model；
2. 运行 DSSP，解析 SSE 和可变长度 HHH topology；
3. 标注 core/surface、结构质量和 cluster；
4. 结合来源元数据冻结 source category；
5. 生成 normalized structures 和 `index/scaffold_index.parquet`。

因此当前 `MANIFEST.json` 不是 MCTS 检索索引，不能绕过 provenance gate 直接进入 scaffold–pose retrieval。
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)

    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_3A_STATUS=FAIL\nRC=46\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 46
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)

    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_3A_STATUS=FAIL\nRC=47\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 47
    fi

    chmod 750 "$project/scripts/data/audit_scaffold_library.py" >>"$log_file" 2>&1 || true
    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/scaffold_library \
                tests/unit/input \
                tests/unit/runtime \
                tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?

    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_3A_STATUS=FAIL\nRC=48\nTEST_RC=%s\nREASON=SCAFFOLD_AUDIT_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 48
    fi

    printf 'STAGE_3A_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nSCAFFOLD_AUDIT_READY=true\nREAL_RAW_DATA_TOUCHED=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_3a_main "$@"
STAGE_3A_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_3A_RC"
fi
return "$STAGE_3A_RC"
