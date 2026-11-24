#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F2
# Concrete, provenance-checked static geometry resolver for the Stage 117F1 contract.
# This stage deliberately does not wire Production MCTS or change packing masks.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stamp report staged backup summary
    local install_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f2_${stamp}"
    staged="$report/staged"
    backup="$report/backup"
    summary="$log_root/117F2_SUMMARY.txt"

    mkdir -p \
        "$staged/src/foldbindrl/runtime" \
        "$staged/scripts/diagnostics" \
        "$staged/tests/unit/runtime" \
        "$staged/docs/architecture" \
        "$backup" "$log_root"
    : >"$report/install.log"

    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F2_STATUS=FAIL'
            echo 'REASON=PROJECT_OR_PYTHON_INVALID'
            echo "PROJECT=$project"
            echo "PYTHON=$python_bin"
            echo "REPORT=$report"
        } | tee "$summary"
        return 11721
    fi
    if [ ! -f "$project/src/foldbindrl/runtime/static_geometry.py" ] \
            || [ ! -f "$project/src/foldbindrl/mcts/on_demand_packing_contract.py" ]; then
        {
            echo 'STAGE_117F2_STATUS=FAIL'
            echo 'REASON=STAGE_117F1_CONTRACTS_MISSING'
            echo "PROJECT=$project"
            echo "REPORT=$report"
        } | tee "$summary"
        return 11722
    fi

    cat >"$staged/src/foldbindrl/runtime/static_geometry_resolver.py" <<'PY'
"""Resolve immutable MCTS static geometry from hash-bound Stage 03 artifacts.

The resolver accepts either a generalized source-context identity or a derived
rotamer-verified context identity.  Every structure path, content digest, chain,
residue label, pose transform and interaction-field receptor is checked before a
context becomes resident.  No MCTS action or terminal value is created here.
"""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass
from pathlib import Path
from types import MappingProxyType
from typing import Any, Iterable, Mapping

from Bio.PDB.Polypeptide import is_aa
from Bio.PDB.vectors import calc_dihedral

from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose import Matrix3, RigidTransform

from .static_geometry import (
    BackboneFrame,
    HeavyAtomGeometry,
    StaticGeometryContext,
    StaticGeometryError,
    StaticGeometryRuntime,
    TargetAnchorGeometry,
)


def _load_structure(path: Path):
    """Load a structure after package initialization has completed.

    Importing through ``foldbindrl.input`` at module import time creates the
    cycle input -> runtime -> static_geometry_resolver -> input. The concrete
    submodule is intentionally resolved only at the I/O boundary.
    """
    from foldbindrl.input.structure_loader import StructureLoader

    return StructureLoader().load(path)


STATIC_GEOMETRY_RESOLVER_CONTRACT = "stage03-static-geometry-resolver-v1"
GENERALIZED_CONTEXT_CONTRACT = "generalized-multi-scaffold-pose-context-collection-v1"
VERIFIED_CONTEXT_CONTRACT = "rotamer-verified-mcts-context-collection-v1"


class StaticGeometryResolutionError(StaticGeometryError):
    """A Stage 03 artifact or structure cannot prove the requested geometry."""


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _load_json(path: str | Path, label: str) -> tuple[Path, Mapping[str, Any]]:
    source = Path(path).expanduser().resolve(strict=False)
    if not source.is_file():
        raise StaticGeometryResolutionError(f"{label} does not exist: {source}")
    try:
        document = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise StaticGeometryResolutionError(f"cannot read {label}: {error}") from error
    if not isinstance(document, dict):
        raise StaticGeometryResolutionError(f"{label} must contain one JSON object")
    if len(source.stem) == 64 and _sha256_file(source) != source.stem:
        raise StaticGeometryResolutionError(f"{label} filename/content SHA256 differs")
    return source, document


def _safe_child(root: Path, relative: object) -> Path:
    value = Path(str(relative))
    if value.is_absolute():
        raise StaticGeometryResolutionError("scaffold relative_path must not be absolute")
    candidate = (root / value).resolve(strict=False)
    try:
        safe = candidate.is_relative_to(root)
    except AttributeError:  # pragma: no cover - Python < 3.9 compatibility
        safe = str(candidate).startswith(str(root))
    if not safe or not candidate.is_file():
        raise StaticGeometryResolutionError("scaffold path escapes root or does not exist")
    return candidate


def _residue_label(residue: Any) -> str:
    return f"{int(residue.id[1])}{str(residue.id[2]).strip()}"


def _polymer_residues(chain: Any) -> list[Any]:
    return [
        residue for residue in chain
        if str(residue.id[0]).strip() in {"", " "}
        and is_aa(residue, standard=False)
        and all(atom in residue for atom in ("N", "CA", "C"))
    ]


def _element(atom: Any) -> str:
    value = str(getattr(atom, "element", "") or "").strip().upper()
    if not value:
        value = str(atom.get_name()).strip()[0].upper()
    return value


def _transform_xyz(transform: RigidTransform, xyz: Iterable[float]) -> tuple[float, float, float]:
    return transform.apply_position(Vector3(*(float(value) for value in xyz))).as_tuple()


def _torsions(residues: list[Any], index: int) -> tuple[float | None, float | None]:
    phi = psi = None
    current = residues[index]
    if index > 0:
        phi = math.degrees(float(calc_dihedral(
            residues[index - 1]["C"].get_vector(), current["N"].get_vector(),
            current["CA"].get_vector(), current["C"].get_vector(),
        )))
    if index + 1 < len(residues):
        psi = math.degrees(float(calc_dihedral(
            current["N"].get_vector(), current["CA"].get_vector(),
            current["C"].get_vector(), residues[index + 1]["N"].get_vector(),
        )))
    return phi, psi


@dataclass(frozen=True, slots=True)
class ResidueStaticGeometry:
    position: int
    residue_label: str
    phi_degrees: float | None
    psi_degrees: float | None


@dataclass(frozen=True, slots=True)
class ResolvedStaticGeometry:
    """F1 context plus the full transformed scaffold backbone needed by F3."""

    context: StaticGeometryContext
    source_context_id: str
    scaffold_chain_id: str
    receptor_chain_id: str
    scaffold_backbone_atoms: tuple[HeavyAtomGeometry, ...]
    residues: tuple[ResidueStaticGeometry, ...]

    def __post_init__(self) -> None:
        if len(self.residues) != len(self.context.scaffold_backbone):
            raise StaticGeometryResolutionError("resolved residue/frame inventories differ")
        if not self.scaffold_backbone_atoms:
            raise StaticGeometryResolutionError("resolved scaffold backbone atoms are empty")


class StaticGeometryResolver:
    """Run-scoped, deterministic Stage 03 artifact resolver.

    `resolve()` returns the Stage 117F1 public contract. `resolve_bundle()` additionally
    returns O atoms and backbone torsions needed by the future on-demand provider.
    """

    def __init__(
        self,
        *,
        project_root: str | Path,
        context_artifact: str | Path,
        field_artifact: str | Path,
        scaffold_root: str | Path,
        verified_context_artifact: str | Path | None = None,
        receptor_path: str | Path | None = None,
    ) -> None:
        self.project_root = Path(project_root).expanduser().resolve(strict=False)
        if not (self.project_root / "pyproject.toml").is_file():
            raise StaticGeometryResolutionError("project root is invalid")

        self.context_path, context_doc = _load_json(context_artifact, "context artifact")
        if context_doc.get("contract") != GENERALIZED_CONTEXT_CONTRACT:
            raise StaticGeometryResolutionError("unsupported generalized context contract")
        self._context_doc = context_doc
        contexts = context_doc.get("contexts")
        scaffolds = context_doc.get("scaffolds")
        if not isinstance(contexts, list) or not isinstance(scaffolds, list):
            raise StaticGeometryResolutionError("generalized context inventories are absent")
        self._contexts = MappingProxyType({str(value["context_id"]): value for value in contexts})
        self._scaffolds = MappingProxyType({str(value["scaffold_static_id"]): value for value in scaffolds})
        if len(self._contexts) != len(contexts) or len(self._scaffolds) != len(scaffolds):
            raise StaticGeometryResolutionError("generalized context identities are duplicated")

        self._verified: Mapping[str, Mapping[str, Any]] = MappingProxyType({})
        if verified_context_artifact is not None:
            _, verified_doc = _load_json(verified_context_artifact, "verified-context artifact")
            if verified_doc.get("contract") != VERIFIED_CONTEXT_CONTRACT:
                raise StaticGeometryResolutionError("unsupported verified-context contract")
            if verified_doc.get("source_context_artifact_sha256") != self.context_path.stem:
                raise StaticGeometryResolutionError("verified/source context artifact provenance differs")
            verified = verified_doc.get("contexts")
            if not isinstance(verified, list):
                raise StaticGeometryResolutionError("verified context inventory is absent")
            mapped = {str(value["context_id"]): value for value in verified}
            if len(mapped) != len(verified):
                raise StaticGeometryResolutionError("verified context identities are duplicated")
            self._verified = MappingProxyType(mapped)

        self.scaffold_root = Path(scaffold_root).expanduser().resolve(strict=False)
        if not self.scaffold_root.is_dir():
            raise StaticGeometryResolutionError("scaffold root does not exist")

        field_path = Path(field_artifact).expanduser().resolve(strict=False)
        if not field_path.is_file() or len(field_path.stem) != 64:
            raise StaticGeometryResolutionError("field artifact path is invalid")
        self.field = FieldCache(field_path.parent).load(field_path.stem)
        if context_doc.get("receptor_sha256") != self.field.receptor_sha256:
            raise StaticGeometryResolutionError("context/field receptor SHA256 differs")
        field_source = Path(self.field.receptor_path).expanduser().resolve(strict=False)
        self.receptor_path = (
            Path(receptor_path).expanduser().resolve(strict=False)
            if receptor_path is not None else field_source
        )
        if not self.receptor_path.is_file() or _sha256_file(self.receptor_path) != self.field.receptor_sha256:
            raise StaticGeometryResolutionError("receptor path/content differs from interaction field")

        loaded_receptor = _load_structure(self.receptor_path)
        if self.field.chain_id not in loaded_receptor.chain_ids:
            raise StaticGeometryResolutionError("interaction-field receptor chain is absent")
        receptor_atoms = []
        for atom in loaded_receptor.first_model.get_atoms():
            element = _element(atom)
            if element in {"H", "D"}:
                continue
            residue = atom.get_parent()
            chain = residue.get_parent()
            receptor_atoms.append(HeavyAtomGeometry(
                str(chain.id), _residue_label(residue), str(atom.get_name()), element,
                tuple(float(value) for value in atom.coord),
            ))
        if not receptor_atoms:
            raise StaticGeometryResolutionError("receptor has no heavy atoms")
        self._receptor_atoms = tuple(receptor_atoms)
        self._anchors = tuple(TargetAnchorGeometry(
            str(anchor.candidate_id), str(anchor.interaction_kind.value),
            anchor.position.as_tuple(),
            anchor.direction.as_tuple() if anchor.direction is not None else None,
        ) for anchor in self.field.anchors)
        if not self._anchors:
            raise StaticGeometryResolutionError("interaction field has no anchors")
        self._bundles: dict[str, ResolvedStaticGeometry] = {}

    @property
    def contract(self) -> str:
        return STATIC_GEOMETRY_RESOLVER_CONTRACT

    @property
    def available_context_ids(self) -> tuple[str, ...]:
        return tuple(sorted(set(self._contexts) | set(self._verified)))

    @property
    def cached_context_count(self) -> int:
        return len(self._bundles)

    def _source(self, requested_context_id: str) -> tuple[str, Mapping[str, Any], Mapping[str, Any] | None]:
        if requested_context_id in self._contexts:
            return requested_context_id, self._contexts[requested_context_id], None
        derived = self._verified.get(requested_context_id)
        if derived is None:
            raise StaticGeometryResolutionError("requested context identity is unavailable")
        source_id = str(derived.get("source_context_id", ""))
        source = self._contexts.get(source_id)
        if source is None:
            raise StaticGeometryResolutionError("verified context source identity is unavailable")
        for key in ("scaffold_static_id", "scaffold_id", "pose_id"):
            if str(derived.get(key)) != str(source.get(key)):
                raise StaticGeometryResolutionError(f"verified/source {key} differs")
        return source_id, source, derived

    def resolve_bundle(self, context_id: str) -> ResolvedStaticGeometry:
        requested = str(context_id)
        incumbent = self._bundles.get(requested)
        if incumbent is not None:
            return incumbent
        source_id, source, _ = self._source(requested)
        static_id = str(source.get("scaffold_static_id", ""))
        static = self._scaffolds.get(static_id)
        if static is None:
            raise StaticGeometryResolutionError("context scaffold-static identity is unavailable")
        if str(source.get("scaffold_id")) != str(static.get("scaffold_id")):
            raise StaticGeometryResolutionError("context/static scaffold identity differs")

        scaffold_path = _safe_child(self.scaffold_root, static.get("relative_path"))
        scaffold_sha = _sha256_file(scaffold_path)
        if scaffold_sha != str(static.get("structure_sha256")):
            raise StaticGeometryResolutionError("scaffold content SHA256 differs")
        loaded = _load_structure(scaffold_path)
        chain_id = str(static.get("chain_id", ""))
        if chain_id not in loaded.chain_ids:
            raise StaticGeometryResolutionError("scaffold chain is absent")
        residues = _polymer_residues(loaded.first_model[chain_id])
        labels = [_residue_label(value) for value in residues]
        if labels != [str(value) for value in source.get("residue_labels", ())]:
            raise StaticGeometryResolutionError("context/scaffold residue labels differ")
        if str(static.get("sequence", "")) and len(str(static["sequence"])) != len(residues):
            raise StaticGeometryResolutionError("static scaffold sequence length differs")

        transform_doc = source.get("rigid_body_transform")
        if not isinstance(transform_doc, dict):
            raise StaticGeometryResolutionError("context rigid-body transform is absent")
        try:
            transform = RigidTransform(
                Matrix3(tuple(tuple(float(value) for value in row)
                              for row in transform_doc["rotation"])),
                Vector3(*(float(value) for value in transform_doc["translation"])),
            )
        except (KeyError, TypeError, ValueError) as error:
            raise StaticGeometryResolutionError(f"context rigid-body transform is invalid: {error}") from error

        frames = []
        backbone_atoms = []
        residue_geometry = []
        for index, residue in enumerate(residues):
            label = labels[index]
            frames.append(BackboneFrame(
                index, label,
                _transform_xyz(transform, residue["N"].coord),
                _transform_xyz(transform, residue["CA"].coord),
                _transform_xyz(transform, residue["C"].coord),
            ))
            phi, psi = _torsions(residues, index)
            residue_geometry.append(ResidueStaticGeometry(index, label, phi, psi))
            for atom_name in ("N", "CA", "C", "O"):
                if atom_name not in residue:
                    continue
                atom = residue[atom_name]
                backbone_atoms.append(HeavyAtomGeometry(
                    chain_id, label, atom_name, _element(atom),
                    _transform_xyz(transform, atom.coord),
                ))

        context = StaticGeometryContext.create(
            context_id=requested,
            scaffold_id=str(source["scaffold_id"]),
            pose_id=str(source["pose_id"]),
            receptor_sha256=self.field.receptor_sha256,
            scaffold_sha256=scaffold_sha,
            receptor_atoms=self._receptor_atoms,
            scaffold_backbone=frames,
            target_anchors=self._anchors,
        )
        result = ResolvedStaticGeometry(
            context=context,
            source_context_id=source_id,
            scaffold_chain_id=chain_id,
            receptor_chain_id=str(self.field.chain_id),
            scaffold_backbone_atoms=tuple(backbone_atoms),
            residues=tuple(residue_geometry),
        )
        self._bundles[requested] = result
        return result

    def resolve(self, context_id: str) -> StaticGeometryContext:
        return self.resolve_bundle(context_id).context

    def populate(
        self, runtime: StaticGeometryRuntime, context_ids: Iterable[str],
    ) -> tuple[StaticGeometryContext, ...]:
        values = tuple(self.resolve(value) for value in context_ids)
        for value in values:
            runtime.register(value)
        return values


__all__ = [
    "STATIC_GEOMETRY_RESOLVER_CONTRACT", "StaticGeometryResolutionError",
    "ResidueStaticGeometry", "ResolvedStaticGeometry", "StaticGeometryResolver",
]
PY

    cat >"$staged/scripts/diagnostics/smoke_static_geometry_runtime.py" <<'PY'
#!/usr/bin/env python3
"""Resolve real Stage 03 contexts into the Stage 117F1 run-scoped runtime."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

from foldbindrl.runtime import StaticGeometryRuntime
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def _load(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError("artifact must contain one JSON object")
    return value


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", type=Path)
    parser.add_argument("--context-limit", default=0, type=int)
    args = parser.parse_args(argv)
    try:
        verified = _load(args.verified_context_artifact.resolve())
        context_ids = [str(value["context_id"]) for value in verified["contexts"]]
        if args.context_limit < 0:
            raise ValueError("context limit must be non-negative")
        if args.context_limit:
            context_ids = context_ids[:args.context_limit]
        resolver = StaticGeometryResolver(
            project_root=args.project_root,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        with StaticGeometryRuntime("stage117f2-real-smoke") as runtime:
            values = resolver.populate(runtime, context_ids)
            bundles = [resolver.resolve_bundle(value.context_id) for value in values]
            fingerprints = [value.geometry_fingerprint for value in values]
            result = {
                "status": "PASS",
                "resolver_contract": resolver.contract,
                "requested_context_count": len(context_ids),
                "resolved_context_count": len(values),
                "runtime_resident_context_count": len(runtime.contexts),
                "unique_geometry_fingerprint_count": len(set(fingerprints)),
                "scaffold_count": len({value.scaffold_id for value in values}),
                "receptor_heavy_atom_count": len(values[0].receptor_atoms),
                "target_anchor_count": len(values[0].target_anchors),
                "scaffold_residue_count_minimum": min(len(value.scaffold_backbone) for value in values),
                "scaffold_residue_count_maximum": max(len(value.scaffold_backbone) for value in values),
                "scaffold_backbone_heavy_atom_count_minimum": min(
                    len(value.scaffold_backbone_atoms) for value in bundles
                ),
                "scaffold_backbone_heavy_atom_count_maximum": max(
                    len(value.scaffold_backbone_atoms) for value in bundles
                ),
                "collection_fingerprint": hashlib.sha256(
                    ("\n".join(sorted(fingerprints)) + "\n").encode()
                ).hexdigest(),
                "production_mcts_wired": False,
                "packing_action_mask_behavior_changed": False,
            }
        print(json.dumps(result, ensure_ascii=False, sort_keys=True))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, ensure_ascii=False))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$staged/tests/unit/runtime/test_static_geometry_resolver.py" <<'PY'
import hashlib
import json
from pathlib import Path
from types import SimpleNamespace

import pytest

from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.runtime.static_geometry_resolver import (
    StaticGeometryResolutionError, StaticGeometryResolver,
)


def _sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _atom(serial, name, residue, x, y, z, element):
    return (
        f"ATOM  {serial:5d} {name:^4s} ALA A{residue:4d}    "
        f"{x:8.3f}{y:8.3f}{z:8.3f}  1.00 20.00          {element:>2s}\n"
    )


def _pdb(path: Path, residues: int) -> None:
    lines = []
    serial = 1
    for residue in range(1, residues + 1):
        base = float((residue - 1) * 3.8)
        for name, dx, dy, element in (
            ("N", 0.0, 0.0, "N"), ("CA", 1.3, 0.5, "C"),
            ("C", 2.6, 0.0, "C"), ("O", 3.1, -1.0, "O"),
        ):
            lines.append(_atom(serial, name, residue, base + dx, dy, 0.0, element))
            serial += 1
    path.write_text("".join(lines) + "TER\nEND\n", encoding="ascii")


def _json_artifact(root: Path, document: dict) -> Path:
    payload = (json.dumps(document, sort_keys=True, separators=(",", ":")) + "\n").encode()
    path = root / f"{hashlib.sha256(payload).hexdigest()}.json"
    path.write_bytes(payload)
    return path


def _fixture(tmp_path, monkeypatch):
    (tmp_path / "pyproject.toml").write_text("[project]\nname='x'\nversion='0'\n")
    scaffold_root = tmp_path / "scaffolds"
    scaffold_root.mkdir()
    scaffold = scaffold_root / "s.pdb"
    receptor = tmp_path / "r.pdb"
    _pdb(scaffold, 3)
    _pdb(receptor, 2)
    receptor_sha = _sha(receptor)
    context = {
        "contract": "generalized-multi-scaffold-pose-context-collection-v1",
        "target_id": "t", "receptor_sha256": receptor_sha,
        "scaffolds": [{
            "scaffold_static_id": "static", "scaffold_id": "HHH_1",
            "relative_path": "s.pdb", "structure_sha256": _sha(scaffold),
            "chain_id": "A", "sequence": "AAA",
        }],
        "contexts": [{
            "context_id": "source", "scaffold_static_id": "static",
            "scaffold_id": "HHH_1", "pose_id": "pose",
            "residue_labels": ["1", "2", "3"],
            "rigid_body_transform": {
                "rotation": [[1, 0, 0], [0, 1, 0], [0, 0, 1]],
                "translation": [10, 0, 0],
            },
        }],
    }
    context_path = _json_artifact(tmp_path, context)
    verified = {
        "contract": "rotamer-verified-mcts-context-collection-v1",
        "source_context_artifact_sha256": context_path.stem,
        "contexts": [{
            "context_id": "verified", "source_context_id": "source",
            "scaffold_static_id": "static", "scaffold_id": "HHH_1", "pose_id": "pose",
        }],
    }
    verified_path = _json_artifact(tmp_path, verified)
    field_path = tmp_path / ("f" * 64 + ".json")
    field_path.write_text("{}\n")
    anchor = SimpleNamespace(
        candidate_id="anchor", interaction_kind=SimpleNamespace(value="HYDROPHOBIC"),
        position=Vector3(0, 0, 0), direction=None,
    )
    fake_field = SimpleNamespace(
        receptor_path=str(receptor), receptor_sha256=receptor_sha,
        chain_id="A", anchors=(anchor,),
    )
    monkeypatch.setattr(
        "foldbindrl.runtime.static_geometry_resolver.FieldCache.load",
        lambda self, key: fake_field,
    )
    return context_path, verified_path, field_path, scaffold_root, receptor, scaffold


def test_resolves_verified_identity_and_caches_bundle(tmp_path, monkeypatch):
    context, verified, field, scaffold_root, receptor, _ = _fixture(tmp_path, monkeypatch)
    resolver = StaticGeometryResolver(
        project_root=tmp_path, context_artifact=context,
        verified_context_artifact=verified, field_artifact=field,
        scaffold_root=scaffold_root, receptor_path=receptor,
    )
    first = resolver.resolve_bundle("verified")
    second = resolver.resolve_bundle("verified")
    assert first is second
    assert first.source_context_id == "source"
    assert first.context.context_id == "verified"
    assert first.context.scaffold_backbone[0].n_xyz[0] == pytest.approx(10.0)
    assert len(first.scaffold_backbone_atoms) == 12
    assert resolver.cached_context_count == 1


def test_rejects_tampered_scaffold_content(tmp_path, monkeypatch):
    context, verified, field, scaffold_root, receptor, scaffold = _fixture(tmp_path, monkeypatch)
    scaffold.write_text(scaffold.read_text() + "REMARK tampered\n")
    resolver = StaticGeometryResolver(
        project_root=tmp_path, context_artifact=context,
        verified_context_artifact=verified, field_artifact=field,
        scaffold_root=scaffold_root, receptor_path=receptor,
    )
    with pytest.raises(StaticGeometryResolutionError, match="SHA256"):
        resolver.resolve("verified")
PY

    cat >"$staged/docs/architecture/static_geometry_resolver_v1.md" <<'MD'
# Static Geometry Resolver v1

Stage 117F2 realizes the Stage 117F1 immutable geometry contract from the exact
artifacts already supplied to Production MCTS Stage 03. It accepts both generalized
source context IDs and derived rotamer-verified context IDs.

The resolver verifies the generalized and verified context contracts, source-context
binding, receptor SHA256, scaffold-root containment, scaffold SHA256, chain identity,
residue-label order and rigid transform. It loads the observed interaction anchors and
transforms scaffold N/CA/C/O backbone coordinates into the receptor global frame.

`StaticGeometryContext` remains the public F1 contract. `ResolvedStaticGeometry` adds
full backbone heavy atoms and backbone phi/psi values for Stage 117F3. The resolver is
run-scoped and in-memory; it does not persist mutable geometry, change the legal action
mask, call the packer, alter terminal truth, resume Explore02 or wire Production MCTS.
MD

    local relative target
    for relative in \
        src/foldbindrl/runtime/static_geometry_resolver.py \
        scripts/diagnostics/smoke_static_geometry_runtime.py \
        tests/unit/runtime/test_static_geometry_resolver.py \
        docs/architecture/static_geometry_resolver_v1.md; do
        target="$project/$relative"
        mkdir -p "$(dirname "$target")"
        if [ -f "$target" ]; then
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || install_rc=1
        else
            echo "$relative" >>"$backup/CREATED_FILES.txt"
        fi
        install -m 0644 "$staged/$relative" "$target" >>"$report/install.log" 2>&1 || install_rc=1
    done
    chmod 750 "$project/scripts/diagnostics/smoke_static_geometry_runtime.py" \
        >>"$report/install.log" 2>&1 || install_rc=1

    cat >"$report/activate_exports.py" <<'PY'
from pathlib import Path
import shutil
import sys

project = Path(sys.argv[1]).resolve()
backup = Path(sys.argv[2]).resolve()
relative = "src/foldbindrl/runtime/__init__.py"
path = project / relative
addition = '''
# Stage 117F2 concrete static-geometry resolver exports.
from .static_geometry_resolver import (
    ResolvedStaticGeometry,
    ResidueStaticGeometry,
    StaticGeometryResolutionError,
    StaticGeometryResolver,
)
'''
text = path.read_text(encoding="utf-8") if path.exists() else ""
marker = addition.strip().splitlines()[0]
if marker not in text:
    destination = backup / relative
    destination.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        shutil.copy2(path, destination)
    else:
        (backup / "CREATED_FILES.txt").open("a", encoding="utf-8").write(relative + "\n")
    path.write_text(text.rstrip() + "\n\n" + addition.strip() + "\n", encoding="utf-8", newline="\n")
PY
    "$python_bin" "$report/activate_exports.py" "$project" "$backup" \
        >>"$report/install.log" 2>&1 || install_rc=1

    if [ "$install_rc" -eq 0 ]; then
        "$python_bin" -m py_compile \
            "$project/src/foldbindrl/runtime/static_geometry_resolver.py" \
            "$project/scripts/diagnostics/smoke_static_geometry_runtime.py" \
            "$project/tests/unit/runtime/test_static_geometry_resolver.py" \
            >"$report/syntax.log" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >"$report/import.log" 2>&1 || import_rc=$?
from foldbindrl.runtime import StaticGeometryResolver, ResolvedStaticGeometry
print("STATIC_GEOMETRY_RESOLVER_IMPORT=PASS")
PY
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$project/tests/unit/runtime/test_static_geometry_runtime.py" \
            "$project/tests/unit/runtime/test_static_geometry_resolver.py" \
            "$project/tests/unit/mcts/test_on_demand_packing_contract.py" \
            >"$report/tests.log" 2>&1 || test_rc=$?
    fi

    if [ "$install_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done <"$backup/CREATED_FILES.txt"
        fi
        if [ -d "$backup" ]; then
            while IFS= read -r -d '' target; do
                relative="${target#"$backup/"}"
                [ "$relative" = "CREATED_FILES.txt" ] && continue
                mkdir -p "$(dirname "$project/$relative")"
                cp -p "$target" "$project/$relative"
            done < <(find "$backup" -type f -print0)
        fi
        {
            echo 'STAGE_117F2_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "PROJECT=$project"
            echo "REPORT=$report"
            echo "SUMMARY=$summary"
        } | tee "$summary"
        return 11723
    fi

    {
        echo 'STAGE_117F2_STATUS=PASS'
        echo 'CONCRETE_STATIC_GEOMETRY_RESOLVER_READY=true'
        echo 'GENERALIZED_AND_VERIFIED_CONTEXT_IDENTITY_READY=true'
        echo 'RECEPTOR_AND_SCAFFOLD_SHA256_ENFORCED=true'
        echo 'SCAFFOLD_POSE_TRANSFORM_READY=true'
        echo 'N_CA_C_O_AND_PHI_PSI_READY=true'
        echo 'TARGET_INTERACTION_ANCHORS_READY=true'
        echo 'REAL_CONTEXT_SMOKE_PENDING=true'
        echo 'ON_DEMAND_PACKING_PROVIDER_WIRED=false'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'PACKING_ACTION_MASK_BEHAVIOR_UNCHANGED=true'
        echo 'EXPLORE02_RESUMED=false'
        echo 'GPU_REQUIRED=false'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
    } | tee "$summary"
}

main "$@"
exit $?
