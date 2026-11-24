#!/usr/bin/env bash
# FoldBindRL_next Stage 5D：Target Resource Registry + Curated Patch
#
# 冻结已经人工核验的 PD-L1 资源：
#   - 4ZQK source complex SHA256；
#   - receptor-only normalized PD-L1 SHA256；
#   - chain A / residue range；
#   - 4.5 Å PD-1 contact-derived target patch；
#   - patch/manifest validation and stable fingerprint。
#
# Patch 只定义搜索区域，native_contact_pattern_required=false，不要求模仿天然 PD-1 接触图。

stage_5d_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_5d}"
    local log_file="${log_root}/19_initialize_pdl1_target_registry.log"
    local payload="${log_root}/payload"
    local source_pdb="$project/resources/targets/pdl1/source/4ZQK.pdb"
    local normalized_pdb="$project/resources/targets/pdl1/normalized/clean_pdl1.pdb"
    local dependency_rc=0
    local resource_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_5D_STATUS=FAIL\nRC=120\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 120
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_5D_STATUS=FAIL\nRC=121\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 121
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_5D_STATUS=FAIL\nRC=122\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 122
    fi
    if [ ! -f "$project/src/foldbindrl/input/target_patch_validator.py" ] || \
       [ ! -f "$project/src/foldbindrl/runtime/paths.py" ]; then
        printf 'STAGE_5D_STATUS=FAIL\nRC=123\nREASON=STAGE_2A_OR_2B_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 123
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import Bio, yaml, pytest; from foldbindrl.input import StructureLoader; from foldbindrl.runtime import ProjectPaths' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_5D_STATUS=FAIL\nRC=124\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 124
    fi

    "$python_bin" - "$source_pdb" "$normalized_pdb" >>"$log_file" 2>&1 <<'PY'
from pathlib import Path
import hashlib
import sys

expected = {
    Path(sys.argv[1]): "e0514bc4c74cd1a2fbcb22e023893bf0d69e7b3bab796dbb7fa0acb7b96fa8ad",
    Path(sys.argv[2]): "af5566953217c5f2326a4d750b6ac8f8a5779338b0f5b28b10d6035bb29edb85",
}
for path, wanted in expected.items():
    if not path.is_file():
        raise SystemExit(f"required PD-L1 resource missing: {path}")
    observed = hashlib.sha256(path.read_bytes()).hexdigest()
    if observed != wanted:
        raise SystemExit(f"PD-L1 resource SHA256 mismatch: {path}: {observed} != {wanted}")
    print(f"[RESOURCE_PASS] {path} {observed}")
PY
    resource_rc=$?
    if [ "$resource_rc" -ne 0 ]; then
        printf 'STAGE_5D_STATUS=FAIL\nRC=125\nREASON=PDL1_RESOURCE_HASH_OR_PATH_MISMATCH\nVERIFY_RC=%s\nLOG=%s\n' \
            "$resource_rc" "$log_file"
        return 125
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/input" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/input" \
        "$payload/docs/architecture" \
        "$payload/resources/targets/pdl1/manifests" \
        "$payload/resources/target_patches/pdl1" >>"$log_file" 2>&1 || rc=126
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_5D_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/resources/targets/pdl1/manifests/target_manifest.json" <<'JSON'
{
  "manifest_version": "1.0.0-dev0",
  "target_id": "pdl1",
  "display_name": "Human programmed death-ligand 1 (PD-L1)",
  "source_structure": {
    "resource_id": "pdl1_4zqk_source_complex",
    "path": "targets/pdl1/source/4ZQK.pdb",
    "sha256": "e0514bc4c74cd1a2fbcb22e023893bf0d69e7b3bab796dbb7fa0acb7b96fa8ad",
    "pdb_id": "4ZQK",
    "receptor_chain": "A",
    "partner_chain": "B"
  },
  "normalized_receptor": {
    "resource_id": "pdl1_4zqk_receptor_only_v1",
    "path": "targets/pdl1/normalized/clean_pdl1.pdb",
    "sha256": "af5566953217c5f2326a4d750b6ac8f8a5779338b0f5b28b10d6035bb29edb85",
    "chain_id": "A",
    "first_residue": 18,
    "last_residue": 132,
    "residue_count": 115,
    "normalization": [
      "isolated PD-L1 chain A from 4ZQK",
      "removed PD-1 chain B",
      "removed crystallographic waters",
      "added explicit hydrogen atoms",
      "retained one sodium ion"
    ]
  }
}
JSON

    cat >"$payload/resources/target_patches/pdl1/pd1_interface_4zqk_4p5a.yaml" <<'YAML'
patch_version: 1.0.0-dev0
patch_id: pdl1_pd1_interface_4zqk_4p5a
target_id: pdl1
receptor_resource_id: pdl1_4zqk_receptor_only_v1
chain_id: A
residues:
  - 19
  - 23
  - 26
  - 54
  - 56
  - 58
  - 66
  - 76
  - 113
  - 115
  - 117
  - 119
  - 120
  - 121
  - 122
  - 123
  - 124
  - 125
provenance:
  source_structure_resource_id: pdl1_4zqk_source_complex
  method: inter_chain_heavy_atom_distance
  receptor_chain: A
  partner_chain: B
  cutoff_angstrom: 4.5
  contact_residue_count: 18
intended_use:
  - interaction_field_smoke
  - target_region_reference
native_contact_pattern_required: false
YAML

    cat >"$payload/src/foldbindrl/input/target_registry.py" <<'PY'
"""Load and verify versioned target manifests and curated target-patch definitions."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

import yaml

from foldbindrl.runtime import ProjectPaths

from .structure_loader import LoadedStructure, ResidueKey, StructureLoader
from .target_patch_validator import TargetPatchValidator


class TargetRegistryError(ValueError):
    """Target manifest, resource hash, safe path, or patch contract is invalid."""


@dataclass(frozen=True, slots=True)
class TargetStructureResource:
    resource_id: str
    path: Path
    sha256: str
    chain_id: str


@dataclass(frozen=True, slots=True)
class TargetPatchResource:
    patch_id: str
    target_id: str
    receptor_resource_id: str
    chain_id: str
    residues: tuple[ResidueKey, ...]
    native_contact_pattern_required: bool
    patch_fingerprint: str


@dataclass(frozen=True, slots=True)
class ValidatedTargetResource:
    target_id: str
    receptor: TargetStructureResource
    loaded_structure: LoadedStructure
    patch: TargetPatchResource
    registry_fingerprint: str


def _read_json(path: Path) -> Mapping[str, Any]:
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise TargetRegistryError(f"cannot read target manifest {path}: {error}") from error
    if not isinstance(document, Mapping):
        raise TargetRegistryError("target manifest root must be a mapping")
    return document


def _read_yaml(path: Path) -> Mapping[str, Any]:
    try:
        document = yaml.safe_load(path.read_text(encoding="utf-8"))
    except (OSError, yaml.YAMLError) as error:
        raise TargetRegistryError(f"cannot read target patch {path}: {error}") from error
    if not isinstance(document, Mapping):
        raise TargetRegistryError("target patch root must be a mapping")
    return document


def _safe_resource_path(resource_root: Path, relative: Any) -> Path:
    candidate_text = str(relative)
    candidate = Path(candidate_text)
    if candidate.is_absolute():
        raise TargetRegistryError(f"resource manifest path must be relative: {candidate}")
    resolved = (resource_root / candidate).resolve(strict=False)
    if not resolved.is_relative_to(resource_root):
        raise TargetRegistryError(f"resource path escapes resource root: {candidate}")
    return resolved


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _fingerprint(document: Mapping[str, Any]) -> str:
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


class TargetRegistryLoader:
    def __init__(self, project_paths: ProjectPaths) -> None:
        self.paths = project_paths

    def load(
        self,
        *,
        manifest_path: str | Path,
        patch_path: str | Path,
    ) -> ValidatedTargetResource:
        manifest_source = Path(manifest_path).expanduser().resolve(strict=False)
        patch_source = Path(patch_path).expanduser().resolve(strict=False)
        manifest = _read_json(manifest_source)
        patch_document = _read_yaml(patch_source)
        try:
            target_id = str(manifest["target_id"])
            normalized = manifest["normalized_receptor"]
            receptor = TargetStructureResource(
                resource_id=str(normalized["resource_id"]),
                path=_safe_resource_path(self.paths.resource_root, normalized["path"]),
                sha256=str(normalized["sha256"]),
                chain_id=str(normalized["chain_id"]),
            )
            patch_target_id = str(patch_document["target_id"])
            patch_resource_id = str(patch_document["receptor_resource_id"])
            patch_chain = str(patch_document["chain_id"])
            residue_values = patch_document["residues"]
        except (KeyError, TypeError) as error:
            raise TargetRegistryError(f"target registry field missing or invalid: {error}") from error
        if target_id != patch_target_id:
            raise TargetRegistryError("target manifest and patch target_id do not match")
        if receptor.resource_id != patch_resource_id:
            raise TargetRegistryError("patch references a different receptor resource")
        if receptor.chain_id != patch_chain:
            raise TargetRegistryError("patch chain differs from normalized receptor chain")
        if not receptor.path.is_file():
            raise TargetRegistryError(f"normalized receptor does not exist: {receptor.path}")
        observed_hash = _sha256(receptor.path)
        if observed_hash != receptor.sha256:
            raise TargetRegistryError(
                f"normalized receptor SHA256 mismatch: {observed_hash} != {receptor.sha256}"
            )
        if not isinstance(residue_values, list):
            raise TargetRegistryError("patch residues must be a list")
        residues = tuple(ResidueKey(int(value)) for value in residue_values)
        loaded = StructureLoader().load(receptor.path)
        normalized_residues = TargetPatchValidator().validate(
            loaded, chain_id=patch_chain, target_patch=residues
        )
        patch_unsigned = {
            key: value for key, value in patch_document.items() if key != "patch_fingerprint"
        }
        patch = TargetPatchResource(
            patch_id=str(patch_document["patch_id"]),
            target_id=target_id,
            receptor_resource_id=receptor.resource_id,
            chain_id=patch_chain,
            residues=normalized_residues,
            native_contact_pattern_required=bool(
                patch_document.get("native_contact_pattern_required", False)
            ),
            patch_fingerprint=_fingerprint(patch_unsigned),
        )
        registry_document = {
            "target_id": target_id,
            "manifest": manifest,
            "patch_fingerprint": patch.patch_fingerprint,
            "observed_receptor_sha256": observed_hash,
        }
        return ValidatedTargetResource(
            target_id=target_id,
            receptor=receptor,
            loaded_structure=loaded,
            patch=patch,
            registry_fingerprint=_fingerprint(registry_document),
        )
PY

    cat >"$payload/scripts/diagnostics/validate_target_registry.py" <<'PY'
#!/usr/bin/env python3
"""Validate one target manifest/patch pair against actual structure content."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.runtime import ProjectPaths


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        validated = TargetRegistryLoader(
            ProjectPaths.from_project_root(args.project_root)
        ).load(manifest_path=args.manifest, patch_path=args.patch)
        print(json.dumps({
            "status": "PASS",
            "target_id": validated.target_id,
            "receptor_resource_id": validated.receptor.resource_id,
            "receptor_path": str(validated.receptor.path),
            "receptor_sha256": validated.receptor.sha256,
            "chain_id": validated.patch.chain_id,
            "residue_count": len(validated.patch.residues),
            "residues": [value.label() for value in validated.patch.residues],
            "native_contact_pattern_required": validated.patch.native_contact_pattern_required,
            "patch_fingerprint": validated.patch.patch_fingerprint,
            "registry_fingerprint": validated.registry_fingerprint,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/input/test_target_registry.py" <<'PY'
import hashlib
import json
from pathlib import Path

import pytest
import yaml

from foldbindrl.input.target_registry import TargetRegistryError, TargetRegistryLoader
from foldbindrl.runtime import ProjectPaths


PDB = """\
ATOM      1  N   ASP A  19       0.000   0.000   0.000  1.00 20.00           N
ATOM      2  CA  ASP A  19       1.500   0.000   0.000  1.00 20.00           C
ATOM      3  C   ASP A  19       2.000   1.400   0.000  1.00 20.00           C
ATOM      4  O   ASP A  19       1.300   2.300   0.000  1.00 20.00           O
ATOM      5  CB  ASP A  19       2.000  -0.800  -1.200  1.00 20.00           C
TER
END
"""


def _registry(tmp_path: Path):
    project = tmp_path / "project"
    receptor = project / "resources" / "targets" / "fixture" / "normalized" / "receptor.pdb"
    receptor.parent.mkdir(parents=True)
    receptor.write_text(PDB, encoding="ascii")
    digest = hashlib.sha256(receptor.read_bytes()).hexdigest()
    manifest = project / "resources" / "targets" / "fixture" / "manifest.json"
    manifest.write_text(json.dumps({
        "target_id": "fixture",
        "normalized_receptor": {
            "resource_id": "fixture_v1",
            "path": "targets/fixture/normalized/receptor.pdb",
            "sha256": digest,
            "chain_id": "A",
        },
    }), encoding="utf-8")
    patch = project / "resources" / "target_patches" / "fixture.yaml"
    patch.parent.mkdir(parents=True)
    patch.write_text(yaml.safe_dump({
        "patch_id": "fixture_patch",
        "target_id": "fixture",
        "receptor_resource_id": "fixture_v1",
        "chain_id": "A",
        "residues": [19],
        "native_contact_pattern_required": False,
    }), encoding="utf-8")
    return project, receptor, manifest, patch


def test_registry_verifies_structure_patch_and_fingerprints(tmp_path: Path) -> None:
    project, _, manifest, patch = _registry(tmp_path)
    result = TargetRegistryLoader(ProjectPaths.from_project_root(project)).load(
        manifest_path=manifest, patch_path=patch
    )
    assert result.target_id == "fixture"
    assert result.patch.residues[0].label() == "19"
    assert not result.patch.native_contact_pattern_required
    assert len(result.patch.patch_fingerprint) == 64
    assert len(result.registry_fingerprint) == 64


def test_changed_receptor_content_is_rejected(tmp_path: Path) -> None:
    project, receptor, manifest, patch = _registry(tmp_path)
    receptor.write_text(PDB + "REMARK changed\n", encoding="ascii")
    with pytest.raises(TargetRegistryError, match="SHA256 mismatch"):
        TargetRegistryLoader(ProjectPaths.from_project_root(project)).load(
            manifest_path=manifest, patch_path=patch
        )


def test_patch_receptor_identity_must_match(tmp_path: Path) -> None:
    project, _, manifest, patch = _registry(tmp_path)
    document = yaml.safe_load(patch.read_text(encoding="utf-8"))
    document["receptor_resource_id"] = "wrong"
    patch.write_text(yaml.safe_dump(document), encoding="utf-8")
    with pytest.raises(TargetRegistryError, match="different receptor"):
        TargetRegistryLoader(ProjectPaths.from_project_root(project)).load(
            manifest_path=manifest, patch_path=patch
        )
PY

    cat >"$payload/docs/architecture/target_resource_registry.md" <<'MD'
# Target Resource Registry

Stage 5D turns ad-hoc structure paths and residue flags into versioned target resources.

```text
resources/targets/pdl1/
├── source/4ZQK.pdb
├── normalized/clean_pdl1.pdb
└── manifests/target_manifest.json

resources/target_patches/pdl1/
└── pd1_interface_4zqk_4p5a.yaml
                     │
                     ▼
             TargetRegistryLoader
      path safety + SHA256 + chain/residue validation
                     │
                     ▼
            ValidatedTargetResource
```

The target manifest identifies immutable structure resources. The patch definition identifies a design/search region and
its provenance. `native_contact_pattern_required=false` means new binders are not required to reproduce PD-1 residue-by-
residue contacts. The 4.5 Å contact patch is a target-region reference and smoke input, not terminal truth or training
labels.

`targets/` is now the authoritative per-target bundle. `target_patches/` stores reusable YAML patch definitions.
`receptors/` remains an empty reserved/legacy placeholder and must not duplicate the PD-L1 files.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_5D_STATUS=FAIL\nRC=127\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 127
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_5D_STATUS=FAIL\nRC=128\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 128
    fi

    chmod 750 "$project/scripts/diagnostics/validate_target_registry.py" >>"$log_file" 2>&1 || true
    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/input \
                tests/unit/interaction_field \
                tests/unit/topology \
                tests/unit/scaffold_library \
                tests/unit/runtime \
                tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_5D_STATUS=FAIL\nRC=129\nTEST_RC=%s\nREASON=TARGET_REGISTRY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 129
    fi

    printf 'STAGE_5D_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nTARGET_REGISTRY_READY=true\nPDL1_PATCH_READY=true\nRESOURCE_HASHES_VERIFIED=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_5d_main "$@"
STAGE_5D_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_5D_RC"
fi
return "$STAGE_5D_RC"
