#!/usr/bin/env bash
# FoldBindRL_next Stage 117F1: Static Geometry Runtime + On-demand Packing Contract.
# Contract foundation only. Production MCTS behavior is intentionally unchanged.
set -uo pipefail

main() {
    local script_dir project python_bin log_root report staged backup summary
    local syntax_rc=0 import_rc=0 test_rc=0 install_rc=0 rollback_applied=false
    script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)
    project="${PROJECT:-$(cd "$script_dir/../.." 2>/dev/null && pwd -P)}"
    python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    log_root=/tmp/a_x
    report="$log_root/foldbindrl_stage117f1_$(date +%Y%m%d_%H%M%S)_$$"
    staged="$report/staged"
    backup="$report/backup"
    summary="$log_root/117F1_SUMMARY.txt"

    mkdir -p "$staged/src/foldbindrl/runtime" "$staged/src/foldbindrl/mcts" \
        "$staged/tests/unit/runtime" "$staged/tests/unit/mcts" \
        "$staged/docs/architecture" "$backup" "$log_root"
    : >"$report/install.log"

    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F1_STATUS=FAIL'
            echo 'REASON=PROJECT_OR_PYTHON_MISSING'
            echo "PROJECT=$project"
            echo "PYTHON=$python_bin"
            echo "REPORT=$report"
        } | tee "$summary"
        return 1171
    fi

    cat >"$staged/src/foldbindrl/runtime/static_geometry.py" <<'PY'
"""Immutable, run-scoped geometry contracts for on-demand MCTS packing.

This module owns no PDB/mmCIF parsing policy.  A later concrete resolver creates
``StaticGeometryContext`` values from already-audited FoldBindRL artifacts.
"""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from types import MappingProxyType
from typing import Iterable, Mapping, Sequence


STATIC_GEOMETRY_CONTEXT_CONTRACT = "static-geometry-context-v1"
STATIC_GEOMETRY_RUNTIME_CONTRACT = "run-scoped-static-geometry-runtime-v1"
Vector3 = tuple[float, float, float]


class StaticGeometryError(ValueError):
    """Raised when immutable geometry provenance or coordinates are invalid."""


def _vector3(value: Sequence[float], label: str) -> Vector3:
    if len(value) != 3:
        raise StaticGeometryError(f"{label} must contain exactly three coordinates")
    result = tuple(float(item) for item in value)
    if not all(math.isfinite(item) for item in result):
        raise StaticGeometryError(f"{label} contains a non-finite coordinate")
    return result  # type: ignore[return-value]


def _sha(value: object) -> str:
    payload = (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode()
    return hashlib.sha256(payload).hexdigest()


def _digest(value: str, label: str) -> str:
    normalized = str(value).lower()
    if len(normalized) != 64 or any(char not in "0123456789abcdef" for char in normalized):
        raise StaticGeometryError(f"{label} must be a lowercase SHA256 digest")
    return normalized


@dataclass(frozen=True, slots=True)
class HeavyAtomGeometry:
    chain_id: str
    residue_label: str
    atom_name: str
    element: str
    xyz: Vector3

    def __post_init__(self) -> None:
        for value, label in (
            (self.chain_id, "chain_id"), (self.residue_label, "residue_label"),
            (self.atom_name, "atom_name"), (self.element, "element"),
        ):
            if not str(value).strip():
                raise StaticGeometryError(f"{label} must not be empty")
        object.__setattr__(self, "xyz", _vector3(self.xyz, "heavy-atom xyz"))


@dataclass(frozen=True, slots=True)
class BackboneFrame:
    position: int
    residue_label: str
    n_xyz: Vector3
    ca_xyz: Vector3
    c_xyz: Vector3

    def __post_init__(self) -> None:
        if isinstance(self.position, bool) or self.position < 0:
            raise StaticGeometryError("backbone position must be a non-negative integer")
        if not str(self.residue_label).strip():
            raise StaticGeometryError("backbone residue_label must not be empty")
        object.__setattr__(self, "n_xyz", _vector3(self.n_xyz, "N xyz"))
        object.__setattr__(self, "ca_xyz", _vector3(self.ca_xyz, "CA xyz"))
        object.__setattr__(self, "c_xyz", _vector3(self.c_xyz, "C xyz"))
        if self.n_xyz == self.ca_xyz or self.ca_xyz == self.c_xyz:
            raise StaticGeometryError("backbone N/CA/C coordinates are degenerate")


@dataclass(frozen=True, slots=True)
class TargetAnchorGeometry:
    anchor_id: str
    interaction_kind: str
    xyz: Vector3
    direction: Vector3 | None = None

    def __post_init__(self) -> None:
        if not str(self.anchor_id).strip() or not str(self.interaction_kind).strip():
            raise StaticGeometryError("target anchor identity and kind must not be empty")
        object.__setattr__(self, "xyz", _vector3(self.xyz, "target-anchor xyz"))
        if self.direction is not None:
            direction = _vector3(self.direction, "target-anchor direction")
            norm = math.sqrt(sum(value * value for value in direction))
            if norm <= 1e-12:
                raise StaticGeometryError("target-anchor direction must be non-zero")
            object.__setattr__(self, "direction", tuple(value / norm for value in direction))


@dataclass(frozen=True, slots=True)
class StaticGeometryContext:
    contract: str
    context_id: str
    scaffold_id: str
    pose_id: str
    receptor_sha256: str
    scaffold_sha256: str
    receptor_atoms: tuple[HeavyAtomGeometry, ...]
    scaffold_backbone: tuple[BackboneFrame, ...]
    target_anchors: tuple[TargetAnchorGeometry, ...]
    geometry_fingerprint: str

    @classmethod
    def create(
        cls, *, context_id: str, scaffold_id: str, pose_id: str,
        receptor_sha256: str, scaffold_sha256: str,
        receptor_atoms: Iterable[HeavyAtomGeometry],
        scaffold_backbone: Iterable[BackboneFrame],
        target_anchors: Iterable[TargetAnchorGeometry],
    ) -> "StaticGeometryContext":
        atoms = tuple(receptor_atoms)
        backbone = tuple(scaffold_backbone)
        anchors = tuple(target_anchors)
        if not all(str(value).strip() for value in (context_id, scaffold_id, pose_id)):
            raise StaticGeometryError("context, scaffold and pose identities must not be empty")
        if not atoms or not backbone or not anchors:
            raise StaticGeometryError("static geometry inventories must be non-empty")
        positions = [value.position for value in backbone]
        if positions != sorted(positions) or len(positions) != len(set(positions)):
            raise StaticGeometryError("backbone positions must be unique and sorted")
        receptor_digest = _digest(receptor_sha256, "receptor_sha256")
        scaffold_digest = _digest(scaffold_sha256, "scaffold_sha256")
        identity = {
            "contract": STATIC_GEOMETRY_CONTEXT_CONTRACT,
            "context_id": context_id, "scaffold_id": scaffold_id, "pose_id": pose_id,
            "receptor_sha256": receptor_digest, "scaffold_sha256": scaffold_digest,
            "receptor_atoms": [asdict(value) for value in atoms],
            "scaffold_backbone": [asdict(value) for value in backbone],
            "target_anchors": [asdict(value) for value in anchors],
        }
        return cls(
            STATIC_GEOMETRY_CONTEXT_CONTRACT, context_id, scaffold_id, pose_id,
            receptor_digest, scaffold_digest, atoms, backbone, anchors, _sha(identity),
        )

    def __post_init__(self) -> None:
        if self.contract != STATIC_GEOMETRY_CONTEXT_CONTRACT:
            raise StaticGeometryError("static geometry context contract differs")
        if len(self.geometry_fingerprint) != 64:
            raise StaticGeometryError("static geometry fingerprint is invalid")


class StaticGeometryRuntime:
    """One-run resident context cache; immutable entries, explicit close boundary."""

    def __init__(self, run_id: str) -> None:
        if not str(run_id).strip():
            raise StaticGeometryError("run_id must not be empty")
        self._run_id = str(run_id)
        self._contexts: dict[str, StaticGeometryContext] = {}
        self._closed = False

    @property
    def contract(self) -> str:
        return STATIC_GEOMETRY_RUNTIME_CONTRACT

    @property
    def run_id(self) -> str:
        return self._run_id

    @property
    def contexts(self) -> Mapping[str, StaticGeometryContext]:
        return MappingProxyType(self._contexts)

    @property
    def closed(self) -> bool:
        return self._closed

    def register(self, context: StaticGeometryContext) -> StaticGeometryContext:
        if self._closed:
            raise StaticGeometryError("static geometry runtime is closed")
        incumbent = self._contexts.get(context.context_id)
        if incumbent is not None and incumbent.geometry_fingerprint != context.geometry_fingerprint:
            raise StaticGeometryError("context_id collision with different static geometry")
        self._contexts.setdefault(context.context_id, context)
        return self._contexts[context.context_id]

    def require(self, context_id: str) -> StaticGeometryContext:
        if self._closed:
            raise StaticGeometryError("static geometry runtime is closed")
        try:
            return self._contexts[str(context_id)]
        except KeyError as error:
            raise StaticGeometryError("static geometry context is not resident") from error

    def close(self) -> None:
        self._contexts.clear()
        self._closed = True

    def __enter__(self) -> "StaticGeometryRuntime":
        if self._closed:
            raise StaticGeometryError("closed runtime cannot be re-entered")
        return self

    def __exit__(self, *_: object) -> None:
        self.close()


__all__ = [
    "STATIC_GEOMETRY_CONTEXT_CONTRACT", "STATIC_GEOMETRY_RUNTIME_CONTRACT",
    "HeavyAtomGeometry", "BackboneFrame", "TargetAnchorGeometry",
    "StaticGeometryContext", "StaticGeometryRuntime", "StaticGeometryError",
]
PY

    cat >"$staged/src/foldbindrl/mcts/on_demand_packing_contract.py" <<'PY'
"""Mutation-scoped contract for physical rotamer/packing feasibility.

Packing validates a bounded proposal emitted by policy/PUCT.  It never defines the
legal action universe and never creates terminal truth or native-backup evidence.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import asdict, dataclass
from typing import Protocol, Sequence, runtime_checkable

from foldbindrl.runtime.static_geometry import StaticGeometryContext


ON_DEMAND_PACKING_REQUEST_CONTRACT = "on-demand-packing-request-v1"
ON_DEMAND_PACKING_DECISION_CONTRACT = "on-demand-packing-decision-v1"
PACKING_ROLE = "PHYSICAL_FEASIBILITY_VALIDATOR_NOT_ACTION_UNIVERSE"
AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"


class OnDemandPackingError(ValueError):
    pass


def _sha(value: object) -> str:
    payload = (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode()
    return hashlib.sha256(payload).hexdigest()


@dataclass(frozen=True, slots=True)
class OnDemandPackingRequest:
    contract: str
    context_id: str
    scaffold_id: str
    pose_id: str
    current_sequence: str
    position: int
    target_amino_acid: str
    remaining_budget: int
    mutation_history: tuple[tuple[int, str, str], ...]
    request_fingerprint: str

    @classmethod
    def create(
        cls, *, context_id: str, scaffold_id: str, pose_id: str,
        current_sequence: str, position: int, target_amino_acid: str,
        remaining_budget: int,
        mutation_history: Sequence[Sequence[object]] = (),
    ) -> "OnDemandPackingRequest":
        sequence = str(current_sequence).upper()
        amino_acid = str(target_amino_acid).upper()
        if not all(str(value).strip() for value in (context_id, scaffold_id, pose_id)):
            raise OnDemandPackingError("context, scaffold and pose identities must not be empty")
        if not sequence or any(value not in AMINO_ACID_ORDER for value in sequence):
            raise OnDemandPackingError("current sequence contains a non-canonical amino acid")
        if isinstance(position, bool) or not 0 <= position < len(sequence):
            raise OnDemandPackingError("mutation position is outside the current sequence")
        if amino_acid not in AMINO_ACID_ORDER or amino_acid == sequence[position]:
            raise OnDemandPackingError("target amino acid must be a canonical substitution")
        if isinstance(remaining_budget, bool) or remaining_budget < 1:
            raise OnDemandPackingError("remaining mutation budget must be positive")
        history = tuple((int(value[0]), str(value[1]), str(value[2])) for value in mutation_history)
        identity = {
            "contract": ON_DEMAND_PACKING_REQUEST_CONTRACT,
            "context_id": context_id, "scaffold_id": scaffold_id, "pose_id": pose_id,
            "current_sequence": sequence, "position": position,
            "target_amino_acid": amino_acid, "remaining_budget": remaining_budget,
            "mutation_history": [list(value) for value in history],
        }
        return cls(
            ON_DEMAND_PACKING_REQUEST_CONTRACT, context_id, scaffold_id, pose_id,
            sequence, position, amino_acid, remaining_budget, history, _sha(identity),
        )

    def __post_init__(self) -> None:
        if self.contract != ON_DEMAND_PACKING_REQUEST_CONTRACT \
                or len(self.request_fingerprint) != 64:
            raise OnDemandPackingError("on-demand packing request contract differs")


@dataclass(frozen=True, slots=True)
class OnDemandPackingDecision:
    contract: str
    request_fingerprint: str
    provider_id: str
    feasible: bool
    reason: str
    packing_fingerprints: tuple[str, ...]
    evaluated_candidate_count: int
    decision_fingerprint: str

    @classmethod
    def create(
        cls, *, request: OnDemandPackingRequest, provider_id: str,
        feasible: bool, reason: str, packing_fingerprints: Sequence[str] = (),
        evaluated_candidate_count: int,
    ) -> "OnDemandPackingDecision":
        packings = tuple(sorted(set(str(value) for value in packing_fingerprints)))
        if not str(provider_id).strip() or not str(reason).strip():
            raise OnDemandPackingError("provider identity and decision reason must not be empty")
        if isinstance(evaluated_candidate_count, bool) or evaluated_candidate_count < 0:
            raise OnDemandPackingError("evaluated candidate count must be non-negative")
        if any(len(value) != 64 for value in packings):
            raise OnDemandPackingError("packing fingerprints must be SHA256 identities")
        if feasible and not packings:
            raise OnDemandPackingError("feasible decision requires a real packing fingerprint")
        if not feasible and packings:
            raise OnDemandPackingError("rejected proposal cannot create a fake packing fingerprint")
        identity = {
            "contract": ON_DEMAND_PACKING_DECISION_CONTRACT,
            "request_fingerprint": request.request_fingerprint,
            "provider_id": provider_id, "feasible": bool(feasible), "reason": reason,
            "packing_fingerprints": list(packings),
            "evaluated_candidate_count": evaluated_candidate_count,
        }
        return cls(
            ON_DEMAND_PACKING_DECISION_CONTRACT, request.request_fingerprint,
            provider_id, bool(feasible), reason, packings,
            evaluated_candidate_count, _sha(identity),
        )


@runtime_checkable
class OnDemandPackingProvider(Protocol):
    @property
    def provider_id(self) -> str: ...

    def evaluate(
        self, request: OnDemandPackingRequest, geometry: StaticGeometryContext,
    ) -> OnDemandPackingDecision: ...


class OnDemandPackingDecisionCache:
    """Run-local cache keyed by full sequence-state mutation identity."""

    def __init__(self) -> None:
        self._values: dict[str, OnDemandPackingDecision] = {}

    def get(self, request: OnDemandPackingRequest) -> OnDemandPackingDecision | None:
        return self._values.get(request.request_fingerprint)

    def put(
        self, request: OnDemandPackingRequest, decision: OnDemandPackingDecision,
    ) -> OnDemandPackingDecision:
        if decision.request_fingerprint != request.request_fingerprint:
            raise OnDemandPackingError("packing decision/request identity differs")
        incumbent = self._values.get(request.request_fingerprint)
        if incumbent is not None and incumbent.decision_fingerprint != decision.decision_fingerprint:
            raise OnDemandPackingError("non-deterministic packing decision for one request")
        self._values.setdefault(request.request_fingerprint, decision)
        return self._values[request.request_fingerprint]

    def __len__(self) -> int:
        return len(self._values)


__all__ = [
    "ON_DEMAND_PACKING_REQUEST_CONTRACT", "ON_DEMAND_PACKING_DECISION_CONTRACT",
    "PACKING_ROLE", "OnDemandPackingRequest", "OnDemandPackingDecision",
    "OnDemandPackingProvider", "OnDemandPackingDecisionCache", "OnDemandPackingError",
]
PY

    cat >"$staged/tests/unit/runtime/test_static_geometry_runtime.py" <<'PY'
import pytest

from foldbindrl.runtime.static_geometry import (
    BackboneFrame, HeavyAtomGeometry, StaticGeometryContext,
    StaticGeometryError, StaticGeometryRuntime, TargetAnchorGeometry,
)


def context(context_id="ctx"):
    return StaticGeometryContext.create(
        context_id=context_id, scaffold_id="HHH_1", pose_id="pose1",
        receptor_sha256="a" * 64, scaffold_sha256="b" * 64,
        receptor_atoms=[HeavyAtomGeometry("A", "1", "CA", "C", (0, 0, 0))],
        scaffold_backbone=[BackboneFrame(0, "1", (0, 0, 0), (1, 0, 0), (1, 1, 0))],
        target_anchors=[TargetAnchorGeometry("anchor1", "DONOR", (0, 2, 0), (1, 0, 0))],
    )


def test_runtime_reuses_immutable_context_and_closes_explicitly():
    value = context()
    runtime = StaticGeometryRuntime("run1")
    assert runtime.register(value) is value
    assert runtime.register(value) is value
    assert runtime.require("ctx").geometry_fingerprint == value.geometry_fingerprint
    runtime.close()
    with pytest.raises(StaticGeometryError):
        runtime.require("ctx")


def test_context_id_collision_rejects_different_geometry():
    runtime = StaticGeometryRuntime("run1")
    runtime.register(context())
    other = StaticGeometryContext.create(
        context_id="ctx", scaffold_id="HHH_1", pose_id="pose1",
        receptor_sha256="a" * 64, scaffold_sha256="b" * 64,
        receptor_atoms=[HeavyAtomGeometry("A", "1", "CA", "C", (9, 0, 0))],
        scaffold_backbone=[BackboneFrame(0, "1", (0, 0, 0), (1, 0, 0), (1, 1, 0))],
        target_anchors=[TargetAnchorGeometry("anchor1", "DONOR", (0, 2, 0))],
    )
    with pytest.raises(StaticGeometryError):
        runtime.register(other)
PY

    cat >"$staged/tests/unit/mcts/test_on_demand_packing_contract.py" <<'PY'
import pytest

from foldbindrl.mcts.on_demand_packing_contract import (
    OnDemandPackingDecision, OnDemandPackingDecisionCache,
    OnDemandPackingError, OnDemandPackingRequest, PACKING_ROLE,
)


def request(sequence="AAAA"):
    return OnDemandPackingRequest.create(
        context_id="ctx", scaffold_id="HHH_1", pose_id="pose1",
        current_sequence=sequence, position=1, target_amino_acid="K",
        remaining_budget=4,
    )


def test_request_identity_depends_on_full_current_sequence():
    assert request("AAAA").request_fingerprint != request("AEAA").request_fingerprint
    assert PACKING_ROLE == "PHYSICAL_FEASIBILITY_VALIDATOR_NOT_ACTION_UNIVERSE"


def test_rejection_cannot_create_fake_packing_identity():
    with pytest.raises(OnDemandPackingError):
        OnDemandPackingDecision.create(
            request=request(), provider_id="p", feasible=False, reason="clash",
            packing_fingerprints=("f" * 64,), evaluated_candidate_count=1,
        )


def test_decision_cache_rejects_conflicting_second_decision():
    query = request()
    cache = OnDemandPackingDecisionCache()
    rejected = OnDemandPackingDecision.create(
        request=query, provider_id="p", feasible=False, reason="clash",
        evaluated_candidate_count=3,
    )
    cache.put(query, rejected)
    conflicting = OnDemandPackingDecision.create(
        request=query, provider_id="p", feasible=False, reason="no-candidate",
        evaluated_candidate_count=3,
    )
    with pytest.raises(OnDemandPackingError):
        cache.put(query, conflicting)
PY

    cat >"$staged/docs/architecture/on_demand_rotamer_packing_runtime_v1.md" <<'MD'
# On-demand rotamer/packing runtime v1

Stage 117F1 establishes contracts only. `StaticGeometryRuntime` owns immutable,
run-scoped receptor heavy atoms, transformed scaffold N/CA/C frames and interaction
anchors. A later concrete resolver will build these values once from the Stage03
artifact provenance and reuse them for all mutation queries in that MCTS run.

`OnDemandPackingRequest` binds context, scaffold, pose, the full current sequence,
mutation position, target amino acid, remaining mutation budget and mutation history.
Consequently, two identical position/amino-acid proposals from different sequence
states are not cache-equivalent.

Packing is a physical feasibility validator for a bounded proposal set. It is not the
legal action generator. An infeasible decision can only reject a proposal; it cannot
manufacture a packing fingerprint, terminal value or native backup. This stage does
not alter `packing_puct_executor.py`, `run_gpu3_packing_puct_search.py`, the existing
packing action mask, terminal reward, training loss or promotion gates.
MD

    for relative in \
        src/foldbindrl/runtime/static_geometry.py \
        src/foldbindrl/mcts/on_demand_packing_contract.py \
        tests/unit/runtime/test_static_geometry_runtime.py \
        tests/unit/mcts/test_on_demand_packing_contract.py \
        docs/architecture/on_demand_rotamer_packing_runtime_v1.md; do
        local target="$project/$relative"
        mkdir -p "$(dirname "$target")"
        if [ -f "$target" ]; then
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || install_rc=1
        else
            echo "$relative" >>"$backup/CREATED_FILES.txt"
        fi
        install -m 0644 "$staged/$relative" "$target" >>"$report/install.log" 2>&1 || install_rc=1
    done

    cat >"$report/activate_exports.py" <<'PY'
from pathlib import Path
import shutil
import sys

project = Path(sys.argv[1]).resolve()
backup = Path(sys.argv[2]).resolve()
changes = {
    "src/foldbindrl/runtime/__init__.py": '''
# Stage 117F1 static-geometry runtime exports.
from .static_geometry import (
    BackboneFrame,
    HeavyAtomGeometry,
    StaticGeometryContext,
    StaticGeometryRuntime,
    TargetAnchorGeometry,
)
''',
    "src/foldbindrl/mcts/__init__.py": '''
# Stage 117F1 on-demand physical-feasibility contract exports.
from .on_demand_packing_contract import (
    OnDemandPackingDecision,
    OnDemandPackingDecisionCache,
    OnDemandPackingProvider,
    OnDemandPackingRequest,
)
''',
}
for relative, addition in changes.items():
    path = project / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    text = path.read_text(encoding="utf-8") if path.exists() else ""
    marker = addition.strip().splitlines()[0]
    if marker in text:
        continue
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
            "$project/src/foldbindrl/runtime/static_geometry.py" \
            "$project/src/foldbindrl/mcts/on_demand_packing_contract.py" \
            "$project/tests/unit/runtime/test_static_geometry_runtime.py" \
            "$project/tests/unit/mcts/test_on_demand_packing_contract.py" \
            >"$report/syntax.log" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >"$report/import.log" 2>&1 || import_rc=$?
from foldbindrl.runtime import StaticGeometryRuntime
from foldbindrl.mcts import OnDemandPackingRequest
assert StaticGeometryRuntime("smoke").contract == "run-scoped-static-geometry-runtime-v1"
assert OnDemandPackingRequest.create(
    context_id="c", scaffold_id="s", pose_id="p", current_sequence="AAAA",
    position=1, target_amino_acid="K", remaining_budget=1,
).request_fingerprint
PY
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$project/tests/unit/runtime/test_static_geometry_runtime.py" \
            "$project/tests/unit/mcts/test_on_demand_packing_contract.py" \
            >"$report/tests.log" 2>&1 || test_rc=$?
    fi

    if [ "$install_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done <"$backup/CREATED_FILES.txt"
        fi
        while IFS= read -r saved; do
            relative=${saved#"$backup/"}
            [ "$relative" = "CREATED_FILES.txt" ] && continue
            mkdir -p "$(dirname "$project/$relative")"
            cp -p "$saved" "$project/$relative"
        done < <(find "$backup" -type f -print)
        rollback_applied=true
        {
            echo 'STAGE_117F1_STATUS=FAIL'
            echo 'IMPLEMENTATION_SCOPE=CONTRACT_FOUNDATION_ONLY'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
        } | tee "$summary"
        return 1172
    fi

    {
        echo 'STAGE_117F1_STATUS=PASS'
        echo 'IMPLEMENTATION_SCOPE=CONTRACT_FOUNDATION_ONLY'
        echo 'STATIC_GEOMETRY_RUNTIME_READY=true'
        echo 'ON_DEMAND_PACKING_CONTRACT_READY=true'
        echo 'PACKING_ROLE=PHYSICAL_FEASIBILITY_VALIDATOR_NOT_ACTION_UNIVERSE'
        echo 'RUNTIME_GEOMETRY_SCOPE=RUN_SCOPED_IMMUTABLE_CONTEXT_CACHE'
        echo 'DECISION_CACHE_IDENTITY=CONTEXT_PLUS_CURRENT_SEQUENCE_PLUS_MUTATION'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'PACKING_ACTION_MASK_BEHAVIOR_UNCHANGED=true'
        echo 'EXPLORE02_RESUMED=false'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
        echo 'TRAINING_LOSS_UNCHANGED=true'
        echo 'PROMOTION_THRESHOLDS_UNCHANGED=true'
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
