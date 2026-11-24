#!/usr/bin/env bash
# FoldBindRL_next Stage 3B：Cao 2021 release catalog（发布包完整性目录）
#
# 本阶段新增：
#   - 验证 all_scaffolds.list 与真实 PDB 集合完全一致；
#   - 验证 all_scaffolds.seq 的 scaffold 名称与 PDB stem 一致；
#   - 验证 recommended_scaffolds.list 是全集的真子集；
#   - 统计 topology 目录和推荐数量；
#   - 显式写入 manifests/cao_2021_source_catalog.json。
#
# 部署过程只使用临时 fixture 测试，不读取或修改服务器真实 Cao raw 数据。
# “发布来源已验证”不等于“已进入检索库”；正式 admission 仍需 DSSP、质量、来源和泄漏门控。

stage_3b_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_3b}"
    local log_file="${log_root}/12_initialize_cao_release_catalog.log"
    local payload="${log_root}/payload"
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_3B_STATUS=FAIL\nRC=50\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 50
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_3B_STATUS=FAIL\nRC=51\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 51
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_3B_STATUS=FAIL\nRC=52\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 52
    fi
    if [ ! -f "$project/src/foldbindrl/scaffold_library/audit.py" ] || \
       [ ! -f "$project/src/foldbindrl/runtime/paths.py" ]; then
        printf 'STAGE_3B_STATUS=FAIL\nRC=53\nREASON=STAGE_3A_OR_RUNTIME_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 53
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.scaffold_library.audit import SCAFFOLD_AUDIT_VERSION' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_3B_STATUS=FAIL\nRC=54\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 54
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/scaffold_library" \
        "$payload/scripts/data" \
        "$payload/tests/unit/scaffold_library" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=55
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_3B_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/scaffold_library/cao_release.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/validate_cao_release.py" <<'PY'
#!/usr/bin/env python3
"""验证 Cao 2021 scaffold 发布包；默认只读检查，--write 才生成 catalog。"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.runtime import ProjectPaths
from foldbindrl.scaffold_library.cao_release import (
    CaoReleaseError,
    validate_cao_release,
    write_cao_release_catalog,
)


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--scaffold-root", type=Path)
    parser.add_argument("--catalog", type=Path)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--overwrite", action="store_true")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        scaffold_root = args.scaffold_root or (
            paths.resource_root / "scaffold_library" / "raw" / "cao_2021" / "scaffolds"
        )
        catalog_path = args.catalog or (
            paths.resource_root
            / "scaffold_library"
            / "manifests"
            / "cao_2021_source_catalog.json"
        )
        catalog = validate_cao_release(scaffold_root)
        output = None
        if args.write:
            if catalog.status != "PASS":
                raise CaoReleaseError("refusing to write catalog because release validation failed")
            output = write_cao_release_catalog(catalog, catalog_path, overwrite=args.overwrite)
        print(
            json.dumps(
                {
                    "status": catalog.status,
                    "structure_count": catalog.structure_count,
                    "listed_count": catalog.listed_count,
                    "sequence_count": catalog.sequence_count,
                    "recommended_count": catalog.recommended_count,
                    "topology_counts": catalog.topology_counts,
                    "recommended_topology_counts": catalog.recommended_topology_counts,
                    "provenance_status": catalog.provenance_status,
                    "retrieval_admission": catalog.retrieval_admission,
                    "release_fingerprint": catalog.release_fingerprint,
                    "errors": catalog.errors,
                    "catalog": str(output) if output else None,
                },
                sort_keys=True,
            )
        )
        return 0 if catalog.status == "PASS" else 2
    except CaoReleaseError as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/scaffold_library/test_cao_release.py" <<'PY'
import json
from pathlib import Path

import pytest

from foldbindrl.scaffold_library.cao_release import (
    CaoReleaseError,
    validate_cao_release,
    write_cao_release_catalog,
)


PDB = """\
ATOM      1  N   ALA A   1      11.104  13.207  14.099  1.00 20.00           N
ATOM      2  CA  ALA A   1      12.000  12.200  13.500  1.00 20.00           C
ATOM      3  C   ALA A   1      13.200  12.800  12.800  1.00 20.00           C
TER
END
"""


def _release(tmp_path: Path) -> Path:
    root = tmp_path / "scaffolds"
    (root / "HHH_bc").mkdir(parents=True)
    (root / "ferr_ems").mkdir()
    (root / "HHH_bc" / "HHH_bc_00001.pdb").write_text(PDB, encoding="ascii")
    (root / "ferr_ems" / "ferr_ems_00001.pdb").write_text(PDB, encoding="ascii")
    (root / "all_scaffolds.list").write_text(
        "HHH_bc/HHH_bc_00001.pdb\nferr_ems/ferr_ems_00001.pdb\n", encoding="utf-8"
    )
    (root / "recommended_scaffolds.list").write_text(
        "HHH_bc/HHH_bc_00001.pdb\n", encoding="utf-8"
    )
    (root / "all_scaffolds.seq").write_text(
        "scaffold_sequence scaffold_name\nA HHH_bc_00001\nA ferr_ems_00001\n",
        encoding="utf-8",
    )
    (root / "historic_names.list").write_text(
        "new_name historic_name\nHHH_bc_00001 old_hhh\n", encoding="utf-8"
    )
    (root / "README").write_text("fixture release\n", encoding="utf-8")
    return root


def test_valid_release_catalog_separates_provenance_from_admission(tmp_path: Path) -> None:
    catalog = validate_cao_release(_release(tmp_path))
    assert catalog.status == "PASS"
    assert catalog.structure_count == 2
    assert catalog.recommended_count == 1
    assert catalog.topology_counts == {"HHH_bc": 1, "ferr_ems": 1}
    assert catalog.provenance_status == "UPSTREAM_RELEASE_VERIFIED"
    assert catalog.retrieval_admission == "NOT_YET_ADMITTED"


def test_missing_pdb_and_non_subset_recommendation_fail(tmp_path: Path) -> None:
    root = _release(tmp_path)
    (root / "HHH_bc" / "HHH_bc_00001.pdb").unlink()
    (root / "recommended_scaffolds.list").write_text("missing/missing.pdb\n", encoding="utf-8")
    catalog = validate_cao_release(root)
    assert catalog.status == "FAIL"
    assert any("PDB/list mismatch" in error for error in catalog.errors)
    assert any("outside all_scaffolds" in error for error in catalog.errors)


def test_catalog_write_requires_explicit_overwrite(tmp_path: Path) -> None:
    catalog = validate_cao_release(_release(tmp_path))
    output = tmp_path / "manifests" / "catalog.json"
    write_cao_release_catalog(catalog, output)
    document = json.loads(output.read_text(encoding="utf-8"))
    assert document["release_fingerprint"] == catalog.release_fingerprint
    with pytest.raises(CaoReleaseError, match="already exists"):
        write_cao_release_catalog(catalog, output)


def test_missing_metadata_is_rejected(tmp_path: Path) -> None:
    root = tmp_path / "scaffolds"
    root.mkdir()
    with pytest.raises(CaoReleaseError, match="metadata missing"):
        validate_cao_release(root)
PY

    cat >"$payload/docs/architecture/cao_release_catalog.md" <<'MD'
# Cao 2021 Release Catalog（发布包完整性目录）

Stage 3B 验证上传到服务器的 Cao 发布包是否完整，不重复 Stage 3A 的逐结构 SHA256 和坐标解析。

```text
raw/cao_2021/scaffolds/
├── <topology>/*.pdb
├── all_scaffolds.list
├── all_scaffolds.seq
├── historic_names.list
├── recommended_scaffolds.list
└── README
          │
          ▼
集合一致性、序列对应、推荐子集、topology 统计
          │
          ▼
manifests/cao_2021_source_catalog.json
```

## Provenance 与 admission 不等价

- `provenance_status=UPSTREAM_RELEASE_VERIFIED`：文件集合与上游发布元数据一致。
- `retrieval_admission=NOT_YET_ADMITTED`：尚未经过 DSSP、结构质量、HHH topology、聚类和泄漏门控。

因此发布包验证通过后，骨架仍不能直接进入 MCTS。后续先建立规范化索引，再由固定 gate 将合格的
`GENERIC_MONOMER` scaffold–pose pair 放入设计候选。
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_3B_STATUS=FAIL\nRC=56\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 56
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_3B_STATUS=FAIL\nRC=57\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 57
    fi

    chmod 750 "$project/scripts/data/validate_cao_release.py" >>"$log_file" 2>&1 || true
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
        printf 'STAGE_3B_STATUS=FAIL\nRC=58\nTEST_RC=%s\nREASON=CATALOG_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 58
    fi

    printf 'STAGE_3B_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nCAO_CATALOG_READY=true\nREAL_RAW_DATA_TOUCHED=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_3b_main "$@"
STAGE_3B_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_3B_RC"
fi
return "$STAGE_3B_RC"
