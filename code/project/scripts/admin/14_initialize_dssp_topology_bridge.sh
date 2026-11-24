#!/usr/bin/env bash
# FoldBindRL_next Stage 4B：DSSP Topology Bridge（二级结构拓扑桥接器）
#
# 把真实 PDB/mmCIF 坐标转换为逐残基 DSSP annotation，并提供：
#   sequence_for_chain(chain_id)
#   secondary_structure_for_chain(chain_id)
# 供 Stage 4A 的 HHHAdapter 直接消费。
#
# 核心代码不硬编码 /public/ldx/... 或 mkdssp 路径；可执行文件由 runtime 注入。
# 部署测试使用 fake DSSP，不调用真实二进制，不批量处理 66,808 个骨架。

stage_4b_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_4b}"
    local log_file="${log_root}/14_initialize_dssp_topology_bridge.log"
    local payload="${log_root}/payload"
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_4B_STATUS=FAIL\nRC=70\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 70
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_4B_STATUS=FAIL\nRC=71\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 71
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_4B_STATUS=FAIL\nRC=72\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 72
    fi
    if [ ! -f "$project/src/foldbindrl/topology/hhh.py" ] || \
       [ ! -f "$project/resources/scaffold_library/MANIFEST.json" ]; then
        printf 'STAGE_4B_STATUS=FAIL\nRC=73\nREASON=STAGE_3A_OR_4A_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 73
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import Bio, pytest; from foldbindrl.topology import HHHAdapter' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_4B_STATUS=FAIL\nRC=74\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 74
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/topology" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/topology" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=75
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_4B_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/topology/dssp.py" <<'PY'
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
PY

    cat >"$payload/scripts/diagnostics/smoke_dssp_hhh.py" <<'PY'
#!/usr/bin/env python3
"""Run one real scaffold through mkdssp and the variable-length HHH adapter."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.topology import HHHAdapter, HHHAdapterConfig, TopologyParseError
from foldbindrl.topology.dssp import DsspAnnotationError, DsspRunner


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--structure", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--min-helix-length", type=int, default=5)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        annotation = DsspRunner(args.mkdssp).annotate(args.structure)
        sequence = annotation.sequence_for_chain(args.chain)
        secondary = annotation.secondary_structure_for_chain(args.chain)
        parsed = HHHAdapter(
            HHHAdapterConfig(min_helix_length=args.min_helix_length)
        ).parse(sequence, secondary)
        print(
            json.dumps(
                {
                    "status": "PASS",
                    "structure": str(annotation.structure_path),
                    "chain": args.chain,
                    "sequence_length": len(sequence),
                    "helix_intervals": [
                        [segment.start, segment.end] for segment in parsed.helix_segments
                    ],
                    "linker_intervals": [
                        [segment.start, segment.end] for segment in parsed.linker_segments
                    ],
                    "topology_fingerprint": parsed.fingerprint,
                    "dssp_annotation_sha256": annotation.annotation_sha256,
                    "mkdssp_version": annotation.executable_version,
                },
                sort_keys=True,
            )
        )
        return 0
    except (DsspAnnotationError, TopologyParseError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/topology/test_dssp_bridge.py" <<'PY'
from pathlib import Path

import pytest

from foldbindrl.topology import HHHAdapter, HHHAdapterConfig
from foldbindrl.topology import dssp as dssp_module
from foldbindrl.topology.dssp import DsspAnnotationError, DsspProvider, DsspRunner


PDB = """\
ATOM      1  N   ALA A   1      11.104  13.207  14.099  1.00 20.00           N
ATOM      2  CA  ALA A   1      12.000  12.200  13.500  1.00 20.00           C
ATOM      3  C   ALA A   1      13.200  12.800  12.800  1.00 20.00           C
TER
END
"""


def _fake_dssp_records(dssp_string: str):
    return {
        ("A", (" ", index + 1, " ")): (
            index,
            "A",
            code,
            0.20,
            -60.0,
            -40.0,
            0,
            0.0,
            0,
            0.0,
            0,
            0.0,
            0,
            0.0,
        )
        for index, code in enumerate(dssp_string)
    }


def test_fake_dssp_flows_directly_into_hhh_adapter(tmp_path: Path, monkeypatch) -> None:
    structure = tmp_path / "scaffold.pdb"
    structure.write_text(PDB, encoding="ascii")
    executable = tmp_path / "mkdssp"
    executable.write_text("fixture", encoding="ascii")
    executable.chmod(0o755)
    dssp_string = "--HHHH--HHHH---HHHH--"

    class FakeDSSP(dict):
        def __init__(self, model, source, dssp):
            super().__init__(_fake_dssp_records(dssp_string))

    monkeypatch.setattr(dssp_module, "DSSP", FakeDSSP)
    monkeypatch.setattr(DsspRunner, "_load_model", classmethod(lambda cls, source, index: object()))
    monkeypatch.setattr(DsspRunner, "_executable_version", lambda self: "mkdssp fixture 1.0")

    runner = DsspRunner(executable.resolve())
    assert isinstance(runner, DsspProvider)
    annotation = runner.annotate(structure)
    sequence = annotation.sequence_for_chain("A")
    secondary = annotation.secondary_structure_for_chain("A")
    parsed = HHHAdapter(HHHAdapterConfig(min_helix_length=4)).parse(sequence, secondary)
    assert len(parsed.helix_segments) == 3
    assert annotation.chain_ids == ("A",)
    assert len(annotation.annotation_sha256) == 64


def test_missing_chain_is_rejected(tmp_path: Path, monkeypatch) -> None:
    structure = tmp_path / "scaffold.pdb"
    structure.write_text(PDB, encoding="ascii")
    executable = tmp_path / "mkdssp"
    executable.write_text("fixture", encoding="ascii")
    executable.chmod(0o755)

    class FakeDSSP(dict):
        def __init__(self, model, source, dssp):
            super().__init__(_fake_dssp_records("HHHH"))

    monkeypatch.setattr(dssp_module, "DSSP", FakeDSSP)
    monkeypatch.setattr(DsspRunner, "_load_model", classmethod(lambda cls, source, index: object()))
    monkeypatch.setattr(DsspRunner, "_executable_version", lambda self: "fixture")
    annotation = DsspRunner(executable.resolve()).annotate(structure)
    with pytest.raises(DsspAnnotationError, match="not found"):
        annotation.for_chain("Z")


def test_relative_executable_and_missing_structure_are_rejected(tmp_path: Path) -> None:
    with pytest.raises(DsspAnnotationError, match="absolute"):
        DsspRunner("mkdssp")
    executable = tmp_path / "mkdssp"
    executable.write_text("fixture", encoding="ascii")
    executable.chmod(0o755)
    with pytest.raises(DsspAnnotationError, match="does not exist"):
        DsspRunner(executable.resolve()).annotate(tmp_path / "missing.pdb")
PY

    cat >"$payload/docs/architecture/dssp_topology_bridge.md" <<'MD'
# DSSP Topology Bridge

Stage 4B connects structure coordinates to topology-specific interpretation while preserving environment boundaries.

```text
PDB/mmCIF + injected mkdssp path
               │
               ▼
           DsspRunner
               │
    per-residue DSSP annotation
    sequence / H,G,I,E,B,T,S,- codes
    accessibility / phi / psi
               │
               ▼
           HHHAdapter
               │
     HHH boundaries + fingerprint
```

## Responsibilities

- `DsspProvider` is a dependency boundary: later it may be replaced by cached/batched implementation.
- `DsspRunner` performs one explicit structure annotation and records executable version and input SHA256.
- `DsspAnnotation` preserves residue numbering and insertion code and exposes chain-specific strings.
- `annotation_sha256` binds structure content, model, DSSP version and normalized assignments.

The bridge does not classify core/surface/interface roles, does not admit scaffolds, and does not construct an MCTS
mask. Those steps require geometry thresholds and frozen manifests. The real smoke command processes one scaffold only;
bulk normalization will be a separate auditable data stage with cache/resume semantics.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_4B_STATUS=FAIL\nRC=76\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 76
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_4B_STATUS=FAIL\nRC=77\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 77
    fi

    chmod 750 "$project/scripts/diagnostics/smoke_dssp_hhh.py" >>"$log_file" 2>&1 || true
    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/topology \
                tests/unit/scaffold_library \
                tests/unit/input \
                tests/unit/runtime \
                tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_4B_STATUS=FAIL\nRC=78\nTEST_RC=%s\nREASON=DSSP_BRIDGE_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 78
    fi

    printf 'STAGE_4B_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nDSSP_BRIDGE_READY=true\nREAL_MKDSSP_CALLED=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_4b_main "$@"
STAGE_4B_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_4B_RC"
fi
return "$STAGE_4B_RC"
