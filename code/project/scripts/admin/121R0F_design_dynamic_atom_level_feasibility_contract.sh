#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
R0E_RESULT="${R0E_RESULT:-/tmp/a_x/121R0E_opportunity_generation_and_atom_reachability.json}"
SUMMARY=/tmp/a_x/121R0F_SUMMARY.txt
RESULT=/tmp/a_x/121R0F_dynamic_atom_level_feasibility_contract.json
STDERR=/tmp/a_x/121R0F_dynamic_atom_level_feasibility_contract.stderr
LOG=/tmp/a_x/121R0F_design_dynamic_atom_level_feasibility_contract.log
REPORT="/tmp/a_x/foldbindrl_stage121r0f_$(date -u +%Y%m%d_%H%M%S)_$$"
PAYLOAD="$REPORT/payload"
BACKUP="$REPORT/backup"

mkdir -p /tmp/a_x "$PAYLOAD/src/foldbindrl/mcts" "$PAYLOAD/scripts/diagnostics" \
  "$PAYLOAD/tests/unit/mcts" "$PAYLOAD/docs/architecture" "$BACKUP"
: >"$LOG"

fail() {
  local rc="$1"
  local reason="$2"
  {
    echo "STAGE_121R0F_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "PRODUCTION_MCTS_WIRED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "ACTION_MASK_CHANGED=false"
    echo "PHYSICAL_THRESHOLDS_CHANGED=false"
    echo "TERMINAL_REWARD_CHANGED=false"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -x "$PYTHON" || fail 121 "PYTHON_NOT_EXECUTABLE"
test -f "$PROJECT/pyproject.toml" || fail 121 "PROJECT_ROOT_INVALID"
test -f "$R0E_RESULT" || fail 121 "R0E_RESULT_MISSING"

cat >"$PAYLOAD/src/foldbindrl/mcts/dynamic_atom_feasibility.py" <<'PY'
"""State-conditioned atom-level feasibility evidence for MCTS actions.

This module defines contracts only.  It does not call a packing provider, alter
the production action mask, or change model inputs until a later wiring stage.
"""
from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from enum import Enum
from typing import Any, Iterable, Mapping


CONTRACT = "dynamic-atom-level-feasibility-evidence-v1"
VIEW_CONTRACT = "sparse-dynamic-atom-feasibility-lx20-view-v1"
AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"
FEATURE_NAMES = (
    "evidence_present",
    "feasible_support",
    "authoritative_negative",
    "candidate_coverage",
    "clash_free_fraction",
    "anchor_reachable_fraction",
    "directional_pass_fraction",
    "simultaneous_support_fraction",
    "best_anchor_margin_score",
    "minimum_clearance_margin_score",
)


class DynamicFeasibilityError(ValueError):
    pass


class EvidenceState(str, Enum):
    NOT_EVALUATED = "NOT_EVALUATED"
    FEASIBLE = "FEASIBLE"
    INFEASIBLE_BOUNDED = "INFEASIBLE_BOUNDED"
    INFEASIBLE_AUTHORITATIVE = "INFEASIBLE_AUTHORITATIVE"


def canonical_bytes(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("utf-8")


def fingerprint(value: Any) -> str:
    return hashlib.sha256(canonical_bytes(value)).hexdigest()


def _unit(value: float, name: str) -> float:
    converted = float(value)
    if not math.isfinite(converted) or not 0.0 <= converted <= 1.0:
        raise DynamicFeasibilityError(f"{name} must be finite in [0,1]")
    return converted


def _sha(value: str, name: str) -> str:
    converted = str(value)
    if len(converted) != 64 or any(item not in "0123456789abcdef" for item in converted):
        raise DynamicFeasibilityError(f"{name} must be lowercase SHA256")
    return converted


@dataclass(frozen=True, slots=True)
class DynamicAtomFeasibilityEvidence:
    contract: str
    context_id: str
    current_sequence_sha256: str
    position: int
    target_amino_acid: str
    geometry_fingerprint: str
    provider_id: str
    provider_config_fingerprint: str
    request_fingerprint: str
    state: EvidenceState
    reason: str
    evaluated_candidate_count: int
    available_candidate_count: int | None
    clash_free_fraction: float
    anchor_reachable_fraction: float
    directional_pass_fraction: float
    simultaneous_support_fraction: float
    best_anchor_margin_score: float
    minimum_clearance_margin_score: float
    authoritative_exhaustion: bool
    evidence_fingerprint: str

    @classmethod
    def create(
        cls,
        *,
        context_id: str,
        current_sequence: str,
        position: int,
        target_amino_acid: str,
        geometry_fingerprint: str,
        provider_id: str,
        provider_config_fingerprint: str,
        state: EvidenceState | str,
        reason: str,
        evaluated_candidate_count: int,
        available_candidate_count: int | None,
        clash_free_fraction: float,
        anchor_reachable_fraction: float,
        directional_pass_fraction: float,
        simultaneous_support_fraction: float,
        best_anchor_margin_score: float,
        minimum_clearance_margin_score: float,
        authoritative_exhaustion: bool = False,
    ) -> "DynamicAtomFeasibilityEvidence":
        sequence = str(current_sequence)
        if not sequence or any(item not in AMINO_ACID_ORDER for item in sequence):
            raise DynamicFeasibilityError("current sequence is invalid")
        if not 0 <= int(position) < len(sequence):
            raise DynamicFeasibilityError("position is outside current sequence")
        amino_acid = str(target_amino_acid)
        if amino_acid not in AMINO_ACID_ORDER:
            raise DynamicFeasibilityError("target amino acid is invalid")
        state_value = EvidenceState(state)
        evaluated = int(evaluated_candidate_count)
        available = None if available_candidate_count is None else int(available_candidate_count)
        if evaluated < 0 or (available is not None and (available < 0 or evaluated > available)):
            raise DynamicFeasibilityError("candidate counts are invalid")
        exhaustive = bool(authoritative_exhaustion)
        if state_value is EvidenceState.INFEASIBLE_AUTHORITATIVE and not exhaustive:
            raise DynamicFeasibilityError("authoritative negative requires authoritative exhaustion")
        if exhaustive and available is None:
            raise DynamicFeasibilityError("authoritative exhaustion requires available candidate count")
        if state_value is EvidenceState.INFEASIBLE_BOUNDED and exhaustive:
            raise DynamicFeasibilityError("bounded negative cannot claim authoritative exhaustion")
        sequence_sha = hashlib.sha256(sequence.encode("ascii")).hexdigest()
        identity = {
            "contract": CONTRACT,
            "context_id": str(context_id),
            "current_sequence_sha256": sequence_sha,
            "position": int(position),
            "target_amino_acid": amino_acid,
            "geometry_fingerprint": _sha(geometry_fingerprint, "geometry_fingerprint"),
            "provider_id": str(provider_id),
            "provider_config_fingerprint": _sha(
                provider_config_fingerprint, "provider_config_fingerprint"
            ),
        }
        request_fingerprint = fingerprint(identity)
        body = {
            **identity,
            "request_fingerprint": request_fingerprint,
            "state": state_value.value,
            "reason": str(reason),
            "evaluated_candidate_count": evaluated,
            "available_candidate_count": available,
            "clash_free_fraction": _unit(clash_free_fraction, "clash_free_fraction"),
            "anchor_reachable_fraction": _unit(anchor_reachable_fraction, "anchor_reachable_fraction"),
            "directional_pass_fraction": _unit(directional_pass_fraction, "directional_pass_fraction"),
            "simultaneous_support_fraction": _unit(
                simultaneous_support_fraction, "simultaneous_support_fraction"
            ),
            "best_anchor_margin_score": _unit(best_anchor_margin_score, "best_anchor_margin_score"),
            "minimum_clearance_margin_score": _unit(
                minimum_clearance_margin_score, "minimum_clearance_margin_score"
            ),
            "authoritative_exhaustion": exhaustive,
        }
        constructor = dict(body)
        constructor["state"] = state_value
        return cls(**constructor, evidence_fingerprint=fingerprint(body))

    @property
    def hard_mask_eligible(self) -> bool:
        """Only an authoritative exhausted negative may become a physical hard mask."""
        return (
            self.state is EvidenceState.INFEASIBLE_AUTHORITATIVE
            and self.authoritative_exhaustion
        )

    @property
    def candidate_coverage(self) -> float:
        if self.available_candidate_count in (None, 0):
            return 0.0
        return min(1.0, self.evaluated_candidate_count / self.available_candidate_count)

    def feature_vector(self) -> tuple[float, ...]:
        return (
            1.0,
            1.0 if self.state is EvidenceState.FEASIBLE else 0.0,
            1.0 if self.hard_mask_eligible else 0.0,
            self.candidate_coverage,
            self.clash_free_fraction,
            self.anchor_reachable_fraction,
            self.directional_pass_fraction,
            self.simultaneous_support_fraction,
            self.best_anchor_margin_score,
            self.minimum_clearance_margin_score,
        )

    def to_document(self) -> dict[str, Any]:
        value = asdict(self)
        value["state"] = self.state.value
        value["feature_names"] = list(FEATURE_NAMES)
        value["feature_vector"] = list(self.feature_vector())
        value["hard_mask_eligible"] = self.hard_mask_eligible
        return value


UNKNOWN_FEATURE_VECTOR = (0.0,) * len(FEATURE_NAMES)


class SparseDynamicAtomFeasibilityView:
    """Sparse Lx20 state-action view; unevaluated actions remain explicitly unknown."""

    def __init__(self, *, length: int, evidence: Iterable[DynamicAtomFeasibilityEvidence]) -> None:
        self.length = int(length)
        if self.length < 1:
            raise DynamicFeasibilityError("view length must be positive")
        mapped: dict[tuple[int, str], DynamicAtomFeasibilityEvidence] = {}
        sequence_sha = None
        context_id = None
        geometry_fingerprint = None
        for item in evidence:
            if not 0 <= item.position < self.length:
                raise DynamicFeasibilityError("evidence position is outside view")
            key = (item.position, item.target_amino_acid)
            if key in mapped:
                raise DynamicFeasibilityError("duplicate action evidence")
            mapped[key] = item
            for current, incoming, label in (
                (sequence_sha, item.current_sequence_sha256, "sequence"),
                (context_id, item.context_id, "context"),
                (geometry_fingerprint, item.geometry_fingerprint, "geometry"),
            ):
                if current is not None and current != incoming:
                    raise DynamicFeasibilityError(f"mixed {label} authority in one view")
            sequence_sha = item.current_sequence_sha256
            context_id = item.context_id
            geometry_fingerprint = item.geometry_fingerprint
        self._mapped = mapped
        self.current_sequence_sha256 = sequence_sha
        self.context_id = context_id
        self.geometry_fingerprint = geometry_fingerprint

    def feature(self, position: int, amino_acid: str) -> tuple[float, ...]:
        item = self._mapped.get((int(position), str(amino_acid)))
        return UNKNOWN_FEATURE_VECTOR if item is None else item.feature_vector()

    def hard_mask(self, topology_legal_mask: Iterable[Iterable[bool]]) -> tuple[tuple[bool, ...], ...]:
        rows = tuple(tuple(bool(value) for value in row) for row in topology_legal_mask)
        if len(rows) != self.length or any(len(row) != len(AMINO_ACID_ORDER) for row in rows):
            raise DynamicFeasibilityError("topology mask is not Lx20")
        output = []
        for position, row in enumerate(rows):
            converted = []
            for column, legal in enumerate(row):
                item = self._mapped.get((position, AMINO_ACID_ORDER[column]))
                converted.append(legal and not (item is not None and item.hard_mask_eligible))
            output.append(tuple(converted))
        return tuple(output)

    def to_document(self) -> dict[str, Any]:
        identity = {
            "contract": VIEW_CONTRACT,
            "length": self.length,
            "amino_acid_order": AMINO_ACID_ORDER,
            "feature_names": list(FEATURE_NAMES),
            "unknown_feature_vector": list(UNKNOWN_FEATURE_VECTOR),
            "evidence_fingerprints": sorted(
                item.evidence_fingerprint for item in self._mapped.values()
            ),
        }
        return {**identity, "view_fingerprint": fingerprint(identity)}
PY

cat >"$PAYLOAD/scripts/diagnostics/audit_dynamic_atom_feasibility_contract.py" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

from foldbindrl.mcts.dynamic_atom_feasibility import FEATURE_NAMES, UNKNOWN_FEATURE_VECTOR


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0e-result", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    source_path = Path(args.r0e_result).resolve()
    source_bytes = source_path.read_bytes()
    source = json.loads(source_bytes)
    classification = source.get("classification", {})
    if source.get("status") != "PASS":
        raise RuntimeError("R0E source status is not PASS")
    if int(source.get("formula_reproduction_count", -1)) != 80:
        raise RuntimeError("R0E formula reproduction is incomplete")
    if not classification.get("feature_semantics_mismatch_confirmed"):
        raise RuntimeError("R0E feature semantics mismatch is not confirmed")
    if classification.get("coordinate_transform_mismatch_demonstrated"):
        raise RuntimeError("R0E unexpectedly reports a coordinate transform mismatch")

    result = {
        "contract": "stage121r0f-dynamic-atom-feasibility-contract-audit-v1",
        "status": "PASS",
        "source_r0e_sha256": hashlib.sha256(source_bytes).hexdigest(),
        "feature_count": len(FEATURE_NAMES),
        "feature_names": list(FEATURE_NAMES),
        "unknown_feature_vector": list(UNKNOWN_FEATURE_VECTOR),
        "static_opportunity_role": "SOFT_CA_RADIAL_HOSTABILITY_PRIOR_ONLY",
        "dynamic_evidence_role": "STATE_CONDITIONED_ATOM_LEVEL_FEASIBILITY_FEATURE",
        "bounded_negative_mask_semantics": "NEVER_HARD_MASK",
        "authoritative_exhaustive_negative_mask_semantics": "HARD_MASK_ELIGIBLE",
        "cache_identity": [
            "context_id", "current_sequence_sha256", "position", "target_amino_acid",
            "geometry_fingerprint", "provider_id", "provider_config_fingerprint",
        ],
        "terminal_model_evidence_allowed": False,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "model_and_checkpoint_changed": False,
        "action_mask_changed": False,
        "physical_thresholds_changed": False,
        "terminal_reward_changed": False,
        "gpu_required": False,
        "next_stage": "121R0G_IMPLEMENT_PROVIDER_EVIDENCE_ADAPTER_AND_SHADOW_VIEW",
    }
    identity = dict(result)
    result["audit_fingerprint"] = hashlib.sha256(
        json.dumps(identity, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).hexdigest()
    Path(args.output).write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps(result, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
PY

cat >"$PAYLOAD/tests/unit/mcts/test_dynamic_atom_feasibility.py" <<'PY'
from foldbindrl.mcts.dynamic_atom_feasibility import (
    AMINO_ACID_ORDER,
    DynamicAtomFeasibilityEvidence,
    EvidenceState,
    SparseDynamicAtomFeasibilityView,
    UNKNOWN_FEATURE_VECTOR,
)


SHA_A = "a" * 64
SHA_B = "b" * 64


def evidence(state=EvidenceState.INFEASIBLE_BOUNDED, exhaustive=False, sequence="AAAA"):
    return DynamicAtomFeasibilityEvidence.create(
        context_id="context", current_sequence=sequence, position=1,
        target_amino_acid="R", geometry_fingerprint=SHA_A,
        provider_id="provider", provider_config_fingerprint=SHA_B,
        state=state, reason="test", evaluated_candidate_count=8,
        available_candidate_count=8 if exhaustive else 16,
        clash_free_fraction=0.5, anchor_reachable_fraction=0.25,
        directional_pass_fraction=0.125, simultaneous_support_fraction=0.0,
        best_anchor_margin_score=0.4, minimum_clearance_margin_score=0.3,
        authoritative_exhaustion=exhaustive,
    )


def test_bounded_negative_never_hard_masks() -> None:
    item = evidence()
    assert item.hard_mask_eligible is False
    view = SparseDynamicAtomFeasibilityView(length=4, evidence=(item,))
    legal = [[True] * 20 for _ in range(4)]
    assert view.hard_mask(legal)[1][AMINO_ACID_ORDER.index("R")] is True


def test_authoritative_exhausted_negative_can_hard_mask() -> None:
    item = evidence(EvidenceState.INFEASIBLE_AUTHORITATIVE, True)
    assert item.hard_mask_eligible is True
    view = SparseDynamicAtomFeasibilityView(length=4, evidence=(item,))
    legal = [[True] * 20 for _ in range(4)]
    assert view.hard_mask(legal)[1][AMINO_ACID_ORDER.index("R")] is False


def test_unevaluated_action_is_unknown_not_negative() -> None:
    view = SparseDynamicAtomFeasibilityView(length=4, evidence=(evidence(),))
    assert view.feature(2, "W") == UNKNOWN_FEATURE_VECTOR


def test_sequence_changes_request_and_evidence_identity() -> None:
    first = evidence(sequence="AAAA")
    second = evidence(sequence="ARAA")
    assert first.request_fingerprint != second.request_fingerprint
    assert first.evidence_fingerprint != second.evidence_fingerprint


def test_roundtrip_document_binds_feature_vector() -> None:
    item = evidence(EvidenceState.FEASIBLE)
    document = item.to_document()
    assert len(document["feature_vector"]) == 10
    assert document["feature_vector"][0] == 1.0
    assert document["feature_vector"][1] == 1.0
    assert document["hard_mask_eligible"] is False
PY

cat >"$PAYLOAD/docs/architecture/dynamic_atom_level_feasibility.md" <<'MD'
# Dynamic Atom-level Feasibility

`interaction_opportunity[L,20]` remains a soft, static CA-radial hostability prior. It is not a physical feasibility
label and must not be treated as an action mask.

The new sparse dynamic evidence is conditioned on context, current sequence, mutation action, exact static geometry,
packing provider and provider configuration. Unevaluated actions are `UNKNOWN`, not negative. A bounded BBDep search that
finds no feasible rotamer is `INFEASIBLE_BOUNDED`; it may down-rank or trigger a broader retry but may never hard-mask the
action. Only an explicitly exhaustive, provenance-bound negative is hard-mask eligible.

The ten frozen features separate evidence presence, positive support, authoritative negatives, candidate coverage,
clash-free support, anchor reachability, directional geometry, simultaneous packing, anchor margin and clearance margin.
Terminal ESMFold/Boltz/AF3 evidence is excluded from pre-action features to prevent leakage.

Stage 121R0F installs only contracts, tests and this document. It does not wire production MCTS or change a checkpoint.
MD

FILES=(
  src/foldbindrl/mcts/dynamic_atom_feasibility.py
  scripts/diagnostics/audit_dynamic_atom_feasibility_contract.py
  tests/unit/mcts/test_dynamic_atom_feasibility.py
  docs/architecture/dynamic_atom_level_feasibility.md
)

rollback() {
  local relative
  for relative in "${FILES[@]}"; do
    if test -f "$BACKUP/$relative"; then
      mkdir -p "$(dirname "$PROJECT/$relative")"
      cp -p "$BACKUP/$relative" "$PROJECT/$relative"
    else
      rm -f "$PROJECT/$relative"
    fi
  done
}

for relative in "${FILES[@]}"; do
  if test -f "$PROJECT/$relative"; then
    mkdir -p "$(dirname "$BACKUP/$relative")"
    cp -p "$PROJECT/$relative" "$BACKUP/$relative" || fail 121 "BACKUP_FAILED:$relative"
  fi
  mkdir -p "$(dirname "$PROJECT/$relative")"
  install -m 640 "$PAYLOAD/$relative" "$PROJECT/$relative" || {
    rollback
    fail 121 "INSTALL_FAILED:$relative"
  }
done
chmod 750 "$PROJECT/scripts/diagnostics/audit_dynamic_atom_feasibility_contract.py"

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile \
  "$PROJECT/src/foldbindrl/mcts/dynamic_atom_feasibility.py" \
  "$PROJECT/scripts/diagnostics/audit_dynamic_atom_feasibility_contract.py" \
  "$PROJECT/tests/unit/mcts/test_dynamic_atom_feasibility.py" >>"$LOG" 2>&1
SYNTAX_RC=$?
if test "$SYNTAX_RC" -ne 0; then rollback; fail 121 "SYNTAX_FAILED"; fi

cd "$PROJECT" || { rollback; fail 121 "PROJECT_CD_FAILED"; }
PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q \
  tests/unit/mcts/test_dynamic_atom_feasibility.py >>"$LOG" 2>&1
TEST_RC=$?
if test "$TEST_RC" -ne 0; then rollback; fail 121 "CONTRACT_TEST_FAILED"; fi

PYTHONPATH="$PROJECT/src" "$PYTHON" \
  "$PROJECT/scripts/diagnostics/audit_dynamic_atom_feasibility_contract.py" \
  --r0e-result "$R0E_RESULT" \
  --output "$RESULT" \
  >"$REPORT/audit.stdout" 2>"$STDERR"
AUDIT_RC=$?
cat "$REPORT/audit.stdout" >>"$LOG"
cat "$STDERR" >>"$LOG"
if test "$AUDIT_RC" -ne 0; then rollback; fail 121 "CONTRACT_AUDIT_FAILED"; fi

"$PYTHON" - "$RESULT" "$SYNTAX_RC" "$TEST_RC" "$AUDIT_RC" >"$SUMMARY" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
print("STAGE_121R0F_STATUS=PASS")
print("IMPLEMENTATION_SCOPE=CONTRACT_FOUNDATION_ONLY")
print("DYNAMIC_ATOM_LEVEL_FEASIBILITY_CONTRACT_READY=true")
print("SPARSE_LX20X10_FEATURE_VIEW_READY=true")
print("UNKNOWN_ACTION_IS_NOT_NEGATIVE=true")
print("BOUNDED_INFEASIBLE_NEVER_HARD_MASKS=true")
print("AUTHORITATIVE_EXHAUSTIVE_NEGATIVE_HARD_MASK_ELIGIBLE=true")
print("CURRENT_SEQUENCE_CACHE_IDENTITY_READY=true")
print("STATIC_OPPORTUNITY_ROLE=SOFT_CA_RADIAL_HOSTABILITY_PRIOR_ONLY")
print("TERMINAL_INFORMATION_LEAKAGE_FORBIDDEN=true")
print("PROVIDER_EVIDENCE_ADAPTER_PENDING=true")
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_INPUT_WIRED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("ACTION_MASK_CHANGED=false")
print("PHYSICAL_THRESHOLDS_CHANGED=false")
print("TERMINAL_REWARD_CHANGED=false")
print("TRAINING_RESUMED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=" + value["next_stage"])
print("SYNTAX_RC=" + sys.argv[2])
print("TEST_RC=" + sys.argv[3])
print("AUDIT_RC=" + sys.argv[4])
print("RESULT=/tmp/a_x/121R0F_dynamic_atom_level_feasibility_contract.json")
print("LOG=/tmp/a_x/121R0F_design_dynamic_atom_level_feasibility_contract.log")
PY

cat "$SUMMARY"
exit 0
