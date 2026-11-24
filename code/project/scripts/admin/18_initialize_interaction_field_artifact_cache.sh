#!/usr/bin/env bash
# FoldBindRL_next Stage 5C：Interaction Field Provenance Artifact + Cache
#
# 把 Stage 5B ObservedInteractionField 封装为可审计 artifact：
#   - 绑定 receptor structure SHA256，而不只依赖文件路径；
#   - 保存 target chain/residues、candidate details 和 field fingerprint；
#   - 原子写入 project cache/interaction_fields/<artifact_sha256>.json；
#   - load 时重新计算 candidate ID 与 artifact hash，拒绝损坏/篡改 cache。
#
# resources 保存版本化输入；cache 保存可重建派生产物，两者不得混用。

stage_5c_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_5c}"
    local log_file="${log_root}/18_initialize_interaction_field_artifact_cache.log"
    local payload="${log_root}/payload"
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_5C_STATUS=FAIL\nRC=110\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 110
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_5C_STATUS=FAIL\nRC=111\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 111
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_5C_STATUS=FAIL\nRC=112\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 112
    fi
    if [ ! -f "$project/src/foldbindrl/interaction_field/observed_field_builder.py" ] || \
       [ ! -f "$project/src/foldbindrl/runtime/paths.py" ]; then
        printf 'STAGE_5C_STATUS=FAIL\nRC=113\nREASON=STAGE_2A_OR_5B_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 113
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.interaction_field.observed_field_builder import ObservedInteractionField; from foldbindrl.runtime import ProjectPaths' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_5C_STATUS=FAIL\nRC=114\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 114
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/interaction_field" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/interaction_field" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=115
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_5C_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/interaction_field/field_artifact.py" <<'PY'
"""Content-addressed, provenance-complete artifacts for target interaction fields."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

from .candidates import AnchorCandidate, InteractionKind
from .geometry import Vector3
from .observed_field_builder import ObservedInteractionField


FIELD_ARTIFACT_VERSION = "1.0.0-dev0"


class FieldArtifactError(ValueError):
    """Artifact version, receptor provenance, candidate identity, or hash is invalid."""


def _file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _candidate_document(candidate: AnchorCandidate) -> dict[str, Any]:
    return {
        "candidate_id": candidate.candidate_id,
        "interaction_kind": candidate.interaction_kind.value,
        "receptor_residue_id": candidate.receptor_residue_id,
        "partner_amino_acids": list(candidate.partner_amino_acids),
        "position": list(candidate.position.as_tuple()),
        "direction": list(candidate.direction.as_tuple()) if candidate.direction else None,
        "weight": candidate.weight,
        "distance_tolerance": candidate.distance_tolerance,
        "angular_tolerance_degrees": candidate.angular_tolerance_degrees,
        "source": candidate.source,
    }


def _candidate_from_document(document: Mapping[str, Any]) -> AnchorCandidate:
    direction_value = document.get("direction")
    generated = AnchorCandidate(
        interaction_kind=InteractionKind(str(document["interaction_kind"])),
        receptor_residue_id=str(document["receptor_residue_id"]),
        partner_amino_acids=tuple(str(value) for value in document["partner_amino_acids"]),
        position=Vector3(*(float(value) for value in document["position"])),
        direction=(
            Vector3(*(float(value) for value in direction_value))
            if direction_value is not None
            else None
        ),
        weight=float(document["weight"]),
        distance_tolerance=float(document["distance_tolerance"]),
        angular_tolerance_degrees=(
            float(document["angular_tolerance_degrees"])
            if document.get("angular_tolerance_degrees") is not None
            else None
        ),
        source=str(document["source"]),
    )
    if generated.candidate_id != document.get("candidate_id"):
        raise FieldArtifactError("cached anchor candidate ID does not match its content")
    return generated


def _hash_document(document: Mapping[str, Any]) -> str:
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


@dataclass(frozen=True, slots=True)
class InteractionFieldArtifact:
    artifact_version: str
    receptor_path: str
    receptor_sha256: str
    chain_id: str
    target_residue_labels: tuple[str, ...]
    raw_candidate_count: int
    clash_removed_count: int
    observed_field_fingerprint: str
    anchors: tuple[AnchorCandidate, ...]
    artifact_sha256: str

    def unsigned_document(self) -> dict[str, Any]:
        return {
            "artifact_version": self.artifact_version,
            "receptor_path": self.receptor_path,
            "receptor_sha256": self.receptor_sha256,
            "chain_id": self.chain_id,
            "target_residue_labels": list(self.target_residue_labels),
            "raw_candidate_count": self.raw_candidate_count,
            "clash_removed_count": self.clash_removed_count,
            "observed_field_fingerprint": self.observed_field_fingerprint,
            "anchors": [_candidate_document(anchor) for anchor in self.anchors],
        }

    def to_dict(self) -> dict[str, Any]:
        return {**self.unsigned_document(), "artifact_sha256": self.artifact_sha256}

    def verify(self) -> None:
        if self.artifact_version != FIELD_ARTIFACT_VERSION:
            raise FieldArtifactError(f"unsupported field artifact version: {self.artifact_version}")
        if _hash_document(self.unsigned_document()) != self.artifact_sha256:
            raise FieldArtifactError("field artifact SHA256 does not match its content")
        if len(self.receptor_sha256) != 64 or len(self.observed_field_fingerprint) != 64:
            raise FieldArtifactError("invalid receptor or observed-field fingerprint")

    @classmethod
    def create(
        cls,
        field: ObservedInteractionField,
        receptor_path: str | Path,
    ) -> "InteractionFieldArtifact":
        path = Path(receptor_path).expanduser().resolve(strict=False)
        if not path.is_file():
            raise FieldArtifactError(f"receptor structure does not exist: {path}")
        unsigned = {
            "artifact_version": FIELD_ARTIFACT_VERSION,
            "receptor_path": str(path),
            "receptor_sha256": _file_sha256(path),
            "chain_id": field.chain_id,
            "target_residue_labels": [residue.label() for residue in field.target_residues],
            "raw_candidate_count": field.raw_candidate_count,
            "clash_removed_count": field.clash_removed_count,
            "observed_field_fingerprint": field.field_fingerprint,
            "anchors": [_candidate_document(anchor) for anchor in field.anchors],
        }
        artifact = cls(
            artifact_version=FIELD_ARTIFACT_VERSION,
            receptor_path=str(path),
            receptor_sha256=str(unsigned["receptor_sha256"]),
            chain_id=field.chain_id,
            target_residue_labels=tuple(str(value) for value in unsigned["target_residue_labels"]),
            raw_candidate_count=field.raw_candidate_count,
            clash_removed_count=field.clash_removed_count,
            observed_field_fingerprint=field.field_fingerprint,
            anchors=field.anchors,
            artifact_sha256=_hash_document(unsigned),
        )
        artifact.verify()
        return artifact

    @classmethod
    def from_dict(cls, document: Mapping[str, Any]) -> "InteractionFieldArtifact":
        try:
            artifact = cls(
                artifact_version=str(document["artifact_version"]),
                receptor_path=str(document["receptor_path"]),
                receptor_sha256=str(document["receptor_sha256"]),
                chain_id=str(document["chain_id"]),
                target_residue_labels=tuple(str(value) for value in document["target_residue_labels"]),
                raw_candidate_count=int(document["raw_candidate_count"]),
                clash_removed_count=int(document["clash_removed_count"]),
                observed_field_fingerprint=str(document["observed_field_fingerprint"]),
                anchors=tuple(_candidate_from_document(value) for value in document["anchors"]),
                artifact_sha256=str(document["artifact_sha256"]),
            )
        except (KeyError, TypeError, ValueError) as error:
            if isinstance(error, FieldArtifactError):
                raise
            raise FieldArtifactError(f"invalid field artifact document: {error}") from error
        artifact.verify()
        return artifact
PY

    cat >"$payload/src/foldbindrl/interaction_field/field_cache.py" <<'PY'
"""Atomic content-addressed JSON cache for InteractionFieldArtifact."""

from __future__ import annotations

import json
import os
import re
import tempfile
from pathlib import Path

from .field_artifact import FieldArtifactError, InteractionFieldArtifact


_SHA256 = re.compile(r"^[0-9a-f]{64}$")


class FieldCache:
    """Construction is side-effect free; store() explicitly materializes the cache directory."""

    def __init__(self, cache_root: str | Path) -> None:
        root = Path(cache_root).expanduser()
        if not root.is_absolute():
            raise FieldArtifactError(f"field cache root must be absolute: {root}")
        self.root = root.resolve(strict=False)

    def entry_path(self, artifact_sha256: str) -> Path:
        if not _SHA256.fullmatch(artifact_sha256):
            raise FieldArtifactError("cache key must be a lowercase SHA256")
        return self.root / f"{artifact_sha256}.json"

    def store(
        self,
        artifact: InteractionFieldArtifact,
        *,
        overwrite: bool = False,
    ) -> Path:
        artifact.verify()
        output = self.entry_path(artifact.artifact_sha256)
        if output.exists() and not overwrite:
            existing = self.load(artifact.artifact_sha256)
            if existing == artifact:
                return output
            raise FieldArtifactError(f"cache key collision at {output}")
        output.parent.mkdir(parents=True, exist_ok=True)
        descriptor, temporary_name = tempfile.mkstemp(
            prefix=f".{output.name}.", suffix=".tmp", dir=output.parent
        )
        temporary = Path(temporary_name)
        try:
            with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
                json.dump(artifact.to_dict(), stream, ensure_ascii=False, indent=2, sort_keys=True)
                stream.write("\n")
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(temporary, output)
        except Exception:
            temporary.unlink(missing_ok=True)
            raise
        return output

    def load(self, artifact_sha256: str) -> InteractionFieldArtifact:
        source = self.entry_path(artifact_sha256)
        if not source.is_file():
            raise FieldArtifactError(f"field cache entry does not exist: {source}")
        try:
            with source.open("r", encoding="utf-8") as stream:
                document = json.load(stream)
        except (OSError, json.JSONDecodeError) as error:
            raise FieldArtifactError(f"cannot read field cache entry {source}: {error}") from error
        artifact = InteractionFieldArtifact.from_dict(document)
        if artifact.artifact_sha256 != artifact_sha256:
            raise FieldArtifactError("cache filename key does not match artifact SHA256")
        return artifact
PY

    cat >"$payload/scripts/diagnostics/cache_observed_interaction_field.py" <<'PY'
#!/usr/bin/env python3
"""Build one observed target field, bind receptor provenance, and atomically cache it."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input import ResidueKey, StructureLoader
from foldbindrl.interaction_field.field_artifact import InteractionFieldArtifact
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.observed_field_builder import ObservedFieldBuilder
from foldbindrl.runtime import ProjectPaths


def _residue(value: str) -> ResidueKey:
    text = value.strip()
    split = len(text)
    while split > 0 and text[split - 1].isalpha():
        split -= 1
    try:
        return ResidueKey(int(text[:split]), text[split:])
    except ValueError as error:
        raise argparse.ArgumentTypeError(f"invalid residue selector: {value!r}") from error


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--structure", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--residue", required=True, action="append", type=_residue)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        structure = StructureLoader().load(args.structure)
        field = ObservedFieldBuilder().build(
            structure, chain_id=args.chain, target_residues=tuple(args.residue)
        )
        artifact = InteractionFieldArtifact.create(field, structure.source_path)
        cache = FieldCache(paths.cache_root / "interaction_fields")
        output = cache.store(artifact)
        reloaded = cache.load(artifact.artifact_sha256)
        print(json.dumps({
            "status": "PASS",
            "receptor_sha256": artifact.receptor_sha256,
            "observed_field_fingerprint": artifact.observed_field_fingerprint,
            "artifact_sha256": artifact.artifact_sha256,
            "anchor_count": len(artifact.anchors),
            "cache_path": str(output),
            "roundtrip_verified": reloaded == artifact,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/interaction_field/test_field_artifact_cache.py" <<'PY'
import json
from pathlib import Path

import pytest

from foldbindrl.input import ResidueKey
from foldbindrl.interaction_field import AnchorCandidate, InteractionKind, Vector3
from foldbindrl.interaction_field.field_artifact import (
    FieldArtifactError,
    InteractionFieldArtifact,
)
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.observed_field_builder import ObservedInteractionField


def _field() -> ObservedInteractionField:
    anchor = AnchorCandidate(
        interaction_kind=InteractionKind.NEGATIVE_CHARGE,
        receptor_residue_id="A:42:ASP",
        partner_amino_acids=("H", "K", "R"),
        position=Vector3(1.0, 2.0, 3.0),
        direction=None,
        weight=1.5,
        distance_tolerance=1.5,
        angular_tolerance_degrees=None,
        source="fixture",
    )
    return ObservedInteractionField(
        chain_id="A",
        target_residues=(ResidueKey(42),),
        raw_candidate_count=1,
        clash_removed_count=0,
        anchors=(anchor,),
        field_fingerprint="f" * 64,
    )


def test_artifact_binds_receptor_content_not_only_path(tmp_path: Path) -> None:
    receptor = tmp_path / "receptor.pdb"
    receptor.write_text("first\n", encoding="utf-8")
    first = InteractionFieldArtifact.create(_field(), receptor)
    receptor.write_text("second\n", encoding="utf-8")
    second = InteractionFieldArtifact.create(_field(), receptor)
    assert first.receptor_path == second.receptor_path
    assert first.receptor_sha256 != second.receptor_sha256
    assert first.artifact_sha256 != second.artifact_sha256


def test_cache_is_side_effect_free_until_store_and_roundtrips(tmp_path: Path) -> None:
    receptor = tmp_path / "receptor.pdb"
    receptor.write_text("fixture\n", encoding="utf-8")
    artifact = InteractionFieldArtifact.create(_field(), receptor)
    root = tmp_path / "cache" / "interaction_fields"
    cache = FieldCache(root)
    assert not root.exists()
    output = cache.store(artifact)
    assert output.name == f"{artifact.artifact_sha256}.json"
    assert cache.load(artifact.artifact_sha256) == artifact
    assert cache.store(artifact) == output


def test_modified_candidate_content_is_rejected(tmp_path: Path) -> None:
    receptor = tmp_path / "receptor.pdb"
    receptor.write_text("fixture\n", encoding="utf-8")
    artifact = InteractionFieldArtifact.create(_field(), receptor)
    cache = FieldCache(tmp_path / "cache")
    output = cache.store(artifact)
    document = json.loads(output.read_text(encoding="utf-8"))
    document["anchors"][0]["weight"] = 999.0
    output.write_text(json.dumps(document), encoding="utf-8")
    with pytest.raises(FieldArtifactError, match="candidate ID"):
        cache.load(artifact.artifact_sha256)


def test_relative_cache_root_is_rejected() -> None:
    with pytest.raises(FieldArtifactError, match="absolute"):
        FieldCache("cache/interaction_fields")
PY

    cat >"$payload/docs/architecture/interaction_field_artifact_cache.md" <<'MD'
# Interaction Field Provenance Artifact and Cache

Stage 5C separates immutable/versioned inputs from reproducible derived data.

```text
resources/targets/.../normalized/receptor.pdb  (versioned input)
                    │
                    ▼
          ObservedInteractionField
                    │ + receptor content SHA256
                    ▼
          InteractionFieldArtifact
                    │ atomic content-addressed write
                    ▼
cache/interaction_fields/<artifact_sha256>.json (rebuildable cache)
```

The artifact binds receptor content, chain, target residue labels, observed field fingerprint, counts, full anchor content,
and stable candidate IDs. Cache load re-derives every candidate ID and the artifact SHA256; corrupted or manually edited
entries are rejected.

`resources/` must not contain cache files. It contains source/normalized target structures, static scaffold/rotamer
libraries, topology registries, and curated target-patch definitions. `cache/` contains computations that can be deleted
and regenerated. `runs/` contains run-specific manifests/logs/staging/artifacts/workers and is the audit trail for an
individual design run.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_5C_STATUS=FAIL\nRC=116\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 116
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_5C_STATUS=FAIL\nRC=117\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 117
    fi

    chmod 750 "$project/scripts/diagnostics/cache_observed_interaction_field.py" >>"$log_file" 2>&1 || true
    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/interaction_field \
                tests/unit/topology \
                tests/unit/scaffold_library \
                tests/unit/input \
                tests/unit/runtime \
                tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_5C_STATUS=FAIL\nRC=118\nTEST_RC=%s\nREASON=FIELD_CACHE_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 118
    fi

    printf 'STAGE_5C_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nFIELD_ARTIFACT_READY=true\nCONTENT_ADDRESSED_CACHE_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_5c_main "$@"
STAGE_5C_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_5C_RC"
fi
return "$STAGE_5C_RC"
